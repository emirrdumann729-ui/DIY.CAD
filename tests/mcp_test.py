"""Yapay zekâ bağlantısının uçtan uca testi: gerçek DIY.CAD penceresi + gerçek diycad-mcp.exe.

MCP istemcisi gibi davranır. Geçici bir klasör kullanır; kullanıcının ayarlarına ve dosyalarına dokunmaz.

  occ_env\\Scripts\\python.exe -X utf8 tests\\mcp_test.py                          (geliştirme sürümü)
  occ_env\\Scripts\\python.exe -X utf8 tests\\mcp_test.py --exe build\\DIY.CAD.exe  (dışa aktarılmış sürüm)

Önce: mcp\\build_mcp.bat
"""
import argparse
import base64
import json
import os
import queue
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

import mcp_tools

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HELPER = os.path.join(ROOT, "build", "diycad-mcp.exe")
GODOT = os.path.join(os.path.dirname(ROOT), "Godot", "Godot_v4.7.1-stable_win64_console.exe")
passes = fails = 0


def check(cond, label):
    global passes, fails
    if cond:
        passes += 1
        print("  OK   ", label)
    else:
        fails += 1
        print("  FAIL ", label)
    return cond


class Mcp:
    """diycad-mcp.exe'yi bir yapay zekâ uygulaması gibi başlatır"""

    def __init__(self, ai_dir, helper=None):
        env = dict(os.environ, DIYCAD_AI_DIR=ai_dir)
        self.p = subprocess.Popen([helper or HELPER], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
        self.q = queue.Queue()
        self.n = 0
        self.modern = False
        self.raw = []
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.p.stdout:
            self.raw.append(line)
            self.q.put(line)

    def send_raw(self, text):
        self.p.stdin.write(text.encode("utf-8") + b"\n")
        self.p.stdin.flush()

    def recv(self, timeout=150):
        return json.loads(self.q.get(timeout=timeout).decode("utf-8"))

    def request(self, method, params=None, rid=None):
        self.n += 1
        params = dict(params or {})
        if self.modern:
            params["_meta"] = {"io.modelcontextprotocol/protocolVersion": "2026-07-28",
                               "io.modelcontextprotocol/clientCapabilities": {},
                               "io.modelcontextprotocol/clientInfo": {"name": "modern-test", "version": "1"}}
        self.send_raw(json.dumps({"jsonrpc": "2.0", "id": rid if rid is not None else self.n, "method": method, "params": params},
                                 ensure_ascii=False))

    def call(self, method, params=None):
        self.request(method, params)
        r = self.recv()
        assert r["id"] == self.n, r
        return r

    def tool(self, name, /, **args):
        """Dönüş: (hata mı, veri ya da metin, tüm içerik)"""
        r = self.call("tools/call", {"name": name, "arguments": args})
        if "result" not in r:
            return True, r["error"]["message"], []
        res = r["result"]
        text = next((c["text"] for c in res["content"] if c["type"] == "text"), "")
        try:
            data = json.loads(text)
        except ValueError:
            data = text
        return res["isError"], data, res["content"]

    def good(self, name, /, **args):
        err, data, _ = self.tool(name, **args)
        if err:
            print("        ", name, args, "->", data)
        return {} if err or not isinstance(data, dict) else data

    def close(self):
        self.p.stdin.close()
        return self.p.wait(timeout=10)


def near(a, b, tol):
    return abs(a - b) <= tol


def bridge_info(ai_dir):
    for f in os.listdir(ai_dir) if os.path.isdir(ai_dir) else []:
        if f.startswith("bridge_") and f.endswith(".json"):
            with open(os.path.join(ai_dir, f), encoding="utf-8") as fh:
                return json.load(fh)
    return None


def raw_connect(port, data, timeout=8.0):
    """Veriyi gönderir; karşı taraf kapatana kadar gelenleri döndürür (kapatmazsa None)"""
    s = socket.create_connection(("127.0.0.1", port), timeout=timeout)
    s.settimeout(timeout)
    got = b""
    try:
        if data:
            s.sendall(data)
        while True:
            b = s.recv(4096)
            if not b:
                return got
            got += b
    except socket.timeout:
        return None
    except ConnectionError:
        return got
    finally:
        s.close()


# ---------------------------------------------------------------- testler

def test_protocol(tmp):
    print("== MCP protokolü (program kapalıyken)")
    ai = os.path.join(tmp, "empty_ai")
    m = Mcp(ai)
    r = m.call("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "test-ai", "version": "1"}})["result"]
    check(r["protocolVersion"] == "2025-06-18" and "tools" in r["capabilities"] and r["serverInfo"]["name"] == "diycad", "eski sürüm: initialize")
    check("resultType" not in r and len(r["instructions"]) > 200, "eski yanıtta yeni alan yok, yönergeler var")
    m.send_raw('{"jsonrpc":"2.0","method":"notifications/initialized"}')
    r = m.call("initialize", {"protocolVersion": "1999-01-01", "capabilities": {}, "clientInfo": {"name": "x", "version": "1"}})["result"]
    check(r["protocolVersion"] == "2025-11-25", "bilinmeyen eski sürüme en yeni eski sürüm önerilir")
    check(m.call("ping")["result"] == {}, "ping")
    tools = m.call("tools/list")["result"]["tools"]
    with open(os.path.join(ROOT, "mcp", "tools.json"), encoding="utf-8") as f:
        check(tools == json.load(f)["tools"], "tools/list = mcp/tools.json (%d araç)" % len(tools))
    check(m.call("server/discover")["error"]["code"] == -32602, "discover: _meta yoksa -32602")
    check(m.call("resources/list")["error"]["code"] == -32601, "bilinmeyen yöntem -32601")
    check(m.call("tools/call", {"name": "run_macro", "arguments": {}})["error"]["code"] == -32602, "olmayan araç -32602")
    check(m.call("tools/call", {"name": "undo", "arguments": [1]})["error"]["code"] == -32602, "arguments nesne değilse -32602")
    m.send_raw("{bozuk")
    r = m.recv()
    check(r["id"] is None and r["error"]["code"] == -32700, "bozuk JSON -32700")
    m.send_raw('[{"jsonrpc":"2.0","id":5,"method":"ping"}]')
    check(m.recv()["error"]["code"] == -32600, "toplu istek -32600")
    m.send_raw('{"jsonrpc":"2.0","id":"metin-kimlik","method":"ping"}')
    check(m.recv()["id"] == "metin-kimlik", "metin kimlik aynen döner")
    err, text, _ = m.tool("get_state")
    check(err and "turned off" in text, "izin kapalıyken program açılmaz, nedeni söylenir")

    m.modern = True
    r = m.call("server/discover")["result"]
    check(r["resultType"] == "complete" and r["supportedVersions"] == ["2026-07-28"] and r["cacheScope"] == "public" and r["ttlMs"] > 0, "yeni sürüm: server/discover")
    check(r["_meta"]["io.modelcontextprotocol/serverInfo"]["name"] == "diycad", "yeni yanıtta serverInfo")
    r = m.call("tools/list")["result"]
    check(r["resultType"] == "complete" and "ttlMs" in r and "cacheScope" in r and len(r["tools"]) == len(tools), "yeni sürüm: tools/list")
    check(m.call("ping")["error"]["code"] == -32601 and m.call("initialize")["error"]["code"] == -32601, "yeni sürümde ping ve initialize yok")
    m.modern = False
    meta = "io.modelcontextprotocol/"
    r = m.call("tools/list", {"_meta": {meta + "protocolVersion": "1900-01-01", meta + "clientCapabilities": {}}})["error"]
    check(r["code"] == -32022 and r["data"]["requested"] == "1900-01-01" and "2026-07-28" in r["data"]["supported"], "desteklenmeyen sürüm -32022")
    check(m.call("tools/list", {"_meta": {meta + "protocolVersion": "2026-07-28"}})["error"]["code"] == -32602, "clientCapabilities yoksa -32602")
    check(all(x.endswith(b"\n") and not x.endswith(b"\r\n") and x.count(b"\n") == 1 for x in m.raw) and not m.raw[0].startswith(b"\xef\xbb\xbf"),
          "stdout: satır başına bir mesaj, BOM ve CR yok")
    t0 = time.time()
    check(m.close() == 0 and time.time() - t0 < 3, "stdin kapanınca hemen çıkar")

    os.makedirs(ai, exist_ok=True)
    with open(os.path.join(ai, "state.json"), "w") as f:
        f.write('{"enabled": true}')
    alone = os.path.join(tmp, "alone")
    os.makedirs(alone, exist_ok=True)
    shutil.copy(HELPER, alone)
    with open(os.path.join(ai, "bridge_999999.json"), "w") as f:
        json.dump({"port": 9, "token": "x", "pid": 999999, "started": 1}, f)
    with open(os.path.join(ai, "bridge_1.json"), "w") as f:
        f.write("{yarım")
    m = Mcp(ai, os.path.join(alone, "diycad-mcp.exe"))
    err, text, _ = m.tool("get_state")
    check(err and "not running" in text, "izin açık ama yanında DIY.CAD.exe yok; eski ve bozuk bağlantı dosyaları atlanır")
    m.close()


def test_security(ai):
    print("== Güvenlik")
    info = bridge_info(ai)
    port, token = int(info["port"]), info["token"]
    check(len(token) == 64, "anahtar 256 bit")
    out = subprocess.run(["netstat", "-ano", "-p", "TCP"], capture_output=True, text=True, errors="replace").stdout
    mine = [ln.split()[1] for ln in out.splitlines() if len(ln.split()) >= 4 and ln.split()[1].endswith(":%d" % port) and ln.split()[2].endswith(":0")]
    check(mine == ["127.0.0.1:%d" % port], "yalnız 127.0.0.1 dinlenir %s" % mine)
    hello = {"hello": "diycad-ai-1", "token": token, "client": "x"}

    def line(d):
        return (json.dumps(d) + "\n").encode()
    check(raw_connect(port, line(dict(hello, token="0" * 64))) == b"", "yanlış anahtar: yanıtsız kapanır")
    check(raw_connect(port, line(dict(hello, token=token[:-1]))) == b"", "eksik anahtar reddedilir")
    check(raw_connect(port, line(dict(hello, token=[token]))) == b"", "metin olmayan anahtar reddedilir")
    check(raw_connect(port, line({"id": 1, "tool": "get_state", "args": {}})) == b"", "anahtarsız komut çalışmaz")
    check(raw_connect(port, b"POST / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n" + line(hello)) == b"", "tarayıcı (HTTP) isteği reddedilir")
    check(raw_connect(port, b"{" + b"x" * 20000) == b"", "anahtarsız uzun veri reddedilir")
    t0 = time.time()
    check(raw_connect(port, b"") == b"" and time.time() - t0 < 7.5, "sessiz bağlantı 5 sn sonra kapatılır")
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    s.sendall(line(dict(hello, client="kötü\u202e\x07ad" + "x" * 300)))
    f = s.makefile("rb")
    check(json.loads(f.readline())["ok"] is True, "doğru anahtar kabul edilir")
    s.sendall(line({"id": 7, "tool": "quit", "args": {}}))
    r = json.loads(f.readline())
    check(r["id"] == 7 and r["isError"], "listede olmayan komut reddedilir")
    s.close()


def test_files(m, work):
    print("== Dosyalar yalnız çalışma klasöründe")
    for bad in ["..\\kacak", "../kacak", "C:\\kacak", "alt/klasor", "nul", "COM1.x", "a:b", ".gizli", "x.", "%TEMP%", "a\u0000b", "CON "]:
        err, text, _ = m.tool("save_part", name=bad)
        check(err, "reddedildi: %r" % bad)
    err, _, _ = m.tool("export_part", name="..\\kacak", format="stl")
    check(err, "dışa aktarmada klasör dışı yol reddedildi")
    err, _, _ = m.tool("open_part", name="..\\..\\x.dcad")
    check(err, "açmada klasör dışı yol reddedildi")
    check(not any("kacak" in f for _, _, fs in os.walk(os.path.dirname(work)) for f in fs), "klasör dışına hiçbir dosya yazılmadı")


def png_size(b64):
    raw = base64.b64decode(b64)
    assert raw[:8] == b"\x89PNG\r\n\x1a\n"
    return struct.unpack(">II", raw[16:24]), raw


def test_modeling(m, work, brep, shot_path):
    print("== Parça çizme (%s)" % ("OpenCASCADE" if brep else "CSG"))
    st = m.good("get_state")
    check(st.get("can_edit") is True and st["kernel"].startswith("OpenCASCADE") == brep, "get_state: düzenlenebilir, çekirdek %s" % st.get("kernel"))
    mats = [x["name"] for x in m.good("list_materials")["materials"]]
    check("Aluminum 6061" in mats, "malzeme adları İngilizce")
    r = m.good("new_part", name="Test Plaka ğüş", material="aluminum 6061")
    check(r.get("status") == "done" and "unsaved_backups" not in r, "yeni parça")
    sk = m.good("create_sketch", plane="top", entities=[
        {"type": "rectangle", "center": [0, 0], "width": 80, "height": 50}, {"type": "circle", "center": [0, 0], "radius": 8}])
    sid = sk["feature"]["id"]
    check(sk["feature"]["closed_profiles"] == 2 and sk["feature"]["plane"]["normal"] == [0, 1, 0], "taslak: 2 kapalı profil, normal +Y")
    ex = m.good("extrude", sketch_id=sid, depth=5)
    vol = 80 * 50 * 5 - 3.141593 * 64 * 5
    check(near(ex["volume_mm3"], vol, 15) and ex["feature"]["depth"] == 5, "ekstrüzyon, delikli: %.1f mm³ (beklenen %.1f)" % (ex["volume_mm3"], vol))
    eid = ex["feature"]["id"]
    st = m.good("get_state")
    check(st["model"]["size"] == [80, 5, 50] and st["part"]["name"] == "Test Plaka ğüş" and st["part"]["unsaved_changes"], "boyutlar 80×5×50")
    check(near(st["model"]["mass_g"], ex["volume_mm3"] * 2.7 / 1000, 0.2), "kütle %.2f g" % st["model"]["mass_g"])

    r = m.good("edit_feature", feature_id=eid, depth=10, name="Gövde")
    check(near(r["volume_mm3"], vol * 2, 30) and r["feature"]["name"] == "Gövde", "ölçü ve ad değiştirme")
    r = m.good("undo")
    check(near(r["volume_mm3"], vol, 15), "geri al tek adım")
    r = m.good("redo")
    check(near(r["volume_mm3"], vol * 2, 30), "yinele")
    m.good("edit_feature", feature_id=eid, depth=5)

    print("== Hatalı istekler modele dokunmaz")
    before = m.good("get_state")
    bad = [("extrude", dict(sketch_id=sid, depth=-3)), ("extrude", dict(sketch_id=sid)), ("extrude", dict(sketch_id=9999, depth=3)),
           ("extrude", dict(sketch_id=eid, depth=3)), ("extrude", dict(sketch_id="1; quit", depth=3)), ("extrude", dict(sketch_id=sid, depth=1e300)),
           ("extrude", dict(sketch_id=sid, end="through")), ("revolve", dict(sketch_id=sid, angle=720)),
           ("create_sketch", dict(plane="top", entities=[])), ("create_sketch", dict(entities=[{"type": "circle", "center": [0, 0], "radius": 1}])),
           ("create_sketch", dict(plane="top", entities=[{"type": "circle", "center": [0], "radius": 1}])),
           ("create_sketch", dict(plane="top", entities=[{"type": "circle", "center": [0, 0], "radius": 0}])),
           ("create_sketch", dict(plane="top", entities=["x"])),
           ("create_sketch", dict(plane="top", entities=[{"type": "path", "start": [0, 0], "segments": [{"type": "arc", "to": [10, 0], "center": [2, 0]}]}])),
           ("edit_feature", dict(feature_id=eid, radius=3)), ("edit_feature", dict(feature_id=eid)), ("set_material", dict(material="Adamantium")),
           ("set_variable", dict(name="1 kötü", value=3)), ("set_variable", dict(name="a", value="OS.execute()")), ("delete_feature", dict(feature_id=sid))]
    for name, args in bad:
        err, text, _ = m.tool(name, **args)
        check(err and text, "%s %s -> %s" % (name, json.dumps(args, ensure_ascii=False)[:70], str(text)[:90]))
    after = m.good("get_state")
    check(before["features"] == after["features"] and before["model"] == after["model"] and "variables" not in after, "model aynı kaldı")

    print("== Taslak şekilleri")
    shapes = [{"type": "polygon", "center": [0, 0], "radius": 10, "sides": 6}, {"type": "slot", "start": [30, 0], "end": [50, 0], "width": 8},
              {"type": "path", "start": [70, -5], "segments": [{"type": "line", "to": [90, -5]}, {"type": "arc", "to": [90, 5], "center": [90, 0]},
                                                                {"type": "line", "to": [70, 5]}, {"type": "arc", "to": [70, -5], "center": [70, 0], "clockwise": False}]},
              {"type": "path", "start": [0, 30], "segments": [{"type": "line", "to": [20, 30]}, {"type": "line", "to": [0, 45]}]},
              {"type": "spline", "points": [[40, 30], [50, 25], [60, 35], [50, 45], [40, 30]]}]
    sh = m.good("create_sketch", plane="front", offset=60, entities=shapes)
    check(sh.get("feature", {}).get("closed_profiles") == 5, "çokgen, kanal, yaylı yol, üçgen, spline: %s kapalı profil" % sh.get("feature", {}).get("closed_profiles"))
    sh_id = sh["feature"]["id"]
    r = m.good("update_sketch", sketch_id=sh_id, entities=shapes[:2])
    check(r.get("feature", {}).get("closed_profiles") == 2, "taslağı yeniden çizme")
    r = m.good("extrude", sketch_id=sh_id, depth=4, operation="new_body")
    area = 1.5 * 3 ** 0.5 * 100 + 20 * 8 + 3.141593 * 16
    check(near(r["volume_change_mm3"], area * 4, 8), "ayrı gövde: %.1f mm³ (beklenen %.1f)" % (r["volume_change_mm3"], area * 4))
    err, text, _ = m.tool("delete_feature", feature_id=sh_id)
    check(err and "depend" in text, "bağlı özellik varken silme reddedilir")
    r = m.good("delete_feature", feature_id=sh_id, delete_dependents=True)
    check(len(r.get("deleted", [])) == 2 and near(r["volume_mm3"], vol, 15), "bağlılarla silme")
    op = m.good("create_sketch", plane="front", entities=[{"type": "path", "start": [0, 0], "closed": False, "segments": [{"type": "line", "to": [5, 5]}]}])
    check("warning" in op, "açık taslak uyarısı")
    err, _, _ = m.tool("extrude", sketch_id=op["feature"]["id"], depth=3)
    check(err, "açık taslak ekstrüzyonu reddedilir")
    m.good("undo")

    r = m.good("set_variable", name="kalinlik", value=12.5)
    check(m.good("get_state")["variables"] == [{"name": "kalinlik", "equation": "12.5", "value": 12.5}], "değişken eklendi")
    m.good("undo")
    r = m.good("suppress_feature", feature_id=eid, suppressed=True)
    check(near(r["volume_mm3"], 0, 1e-3), "bastırma")
    m.good("suppress_feature", feature_id=eid, suppressed=False)

    if brep:
        test_brep(m, vol)
    else:
        err, text, _ = m.tool("fillet", edge_ids=[0], revision=1, radius=1)
        check(err and "OpenCASCADE" in text, "CSG'de yuvarlatma: ne yapılacağı söylenir")
        err, text, _ = m.tool("list_geometry")
        check(err and "OpenCASCADE" in text, "CSG'de yüz listesi: açıklama")

    print("== Ekran görüntüsü")
    r = m.call("tools/call", {"name": "screenshot", "arguments": {"view": "iso"}})["result"]
    img = next((c for c in r["content"] if c["type"] == "image"), None)
    if check(img is not None and img["mimeType"] == "image/png", "görüntü döndü"):
        (w, h), raw = png_size(img["data"])
        check(0 < max(w, h) <= 1024 and len(raw) > 5000, "PNG %d×%d, %d KB" % (w, h, len(raw) // 1024))
        with open(shot_path, "wb") as f:
            f.write(raw)

    print("== Kaydetme ve dışa aktarma")
    r = m.good("save_part", name="plaka")
    check(r.get("status") == "saved" and os.path.getsize(os.path.join(work, "plaka.dcad")) > 500, "kaydedildi")
    check(m.good("get_state")["part"] == {"name": "plaka", "file": "plaka.dcad", "unsaved_changes": False, "material": m.good("get_state")["part"]["material"]},
          "kaydedilmemiş değişiklik yok, yalnız dosya adı gösterilir")
    err, text, _ = m.tool("save_part", name="plaka.dcad")
    check(err and "already exists" in text, "izinsiz üzerine yazılmaz")
    r = m.good("save_part", name="plaka", overwrite=True)
    check(r.get("old_file", "").startswith("Backups/") and os.path.isfile(os.path.join(work, r.get("old_file", "x"))), "eski dosya Backups'a taşındı")
    for fmt, ext in [("stl", "stl"), ("3mf", "3mf"), ("obj", "obj"), ("glb", "glb"), ("html", "html")] + ([("step", "step"), ("iges", "igs")] if brep else []):
        r = m.good("export_part", name="plaka çıktı", format=fmt)
        p = os.path.join(work, "plaka çıktı." + ext)
        check(r.get("bytes", 0) > 100 and os.path.isfile(p) and os.path.getsize(p) == r["bytes"], "%s (%s bayt)" % (fmt, r.get("bytes")))
    if not brep:
        err, text, _ = m.tool("export_part", name="x", format="step")
        check(err and "OpenCASCADE" in text and not os.path.exists(os.path.join(work, "x.step")), "CSG'de STEP: açıklama, dosya yok")
    names = [f["name"] for f in m.good("list_files")["folders"][0]["files"]]
    check("plaka.dcad" in names and "plaka çıktı.stl" in names, "list_files")

    m.good("edit_feature", feature_id=eid, name="Kaydedilmemiş")
    r = m.good("new_part", name="İkinci")
    b = (r.get("unsaved_backups") or [""])[0]
    ok = b.startswith("Backups/") and os.path.isfile(os.path.join(work, b))
    check(ok and "Kaydedilmemiş" in open(os.path.join(work, b), encoding="utf-8").read(), "kaydedilmemiş parça yedeklendi: " + b)
    check(m.good("get_state")["features"] == [] and m.good("get_state")["model"] is None, "yeni parça boş")
    r = m.good("open_part", name="plaka")
    st = m.good("get_state")
    check(r.get("status") == "done" and st["part"]["file"] == "plaka.dcad" and st["model"] is not None, "parça yeniden açıldı")
    err, text, _ = m.tool("open_part", name="yok")
    check(err, "olmayan dosya")


def test_brep(m, vol):
    print("== OpenCASCADE özellikleri")
    g = m.good("list_geometry")
    rev = g["revision"]
    top = [f for f in g["faces"] if f["type"] == "plane" and f.get("normal") == [0, 1, 0]]
    corner = [e for e in g["edges"] if near(e["length"], 5, 1e-3) and near(abs(e["middle"][0]), 40, 1e-3) and near(abs(e["middle"][2]), 25, 1e-3)]
    check(len(top) == 1 and top[0]["point"][1] == 5 and len(corner) == 4, "üst yüz ve 4 köşe kenarı bulundu")
    r = m.good("fillet", edge_ids=[e["id"] for e in corner], revision=rev, radius=6)
    loss = (4 - 3.141593) * 36 * 5
    check(near(r["volume_change_mm3"], -loss, 2), "köşe yuvarlatma %.2f mm³ (beklenen %.2f)" % (r["volume_change_mm3"], -loss))
    err, text, _ = m.tool("fillet", edge_ids=[0], revision=rev, radius=1)
    check(err and "list_geometry" in text, "eski kimlikler reddedilir")
    g = m.good("list_geometry")
    n0 = len(m.good("get_state")["features"])
    v0 = m.good("get_state")["model"]["volume_mm3"]
    err, text, _ = m.tool("fillet", edge_ids=[e["id"] for e in g["edges"][:3]], revision=g["revision"], radius=500)
    st = m.good("get_state")
    check(err and "undone" in text and len(st["features"]) == n0 and st["model"]["volume_mm3"] == v0 and not any("error" in f for f in st["features"]),
          "olmayan yuvarlatma kendiliğinden geri alındı")
    g = m.good("list_geometry", kind="faces")
    top = [f for f in g["faces"] if f["type"] == "plane" and f.get("normal") == [0, 1, 0]][0]
    r = m.good("hole", face_id=top["id"], revision=g["revision"], size="M5", positions=[[-32, 5, -17]])
    hole = 3.141593 * 2.75 ** 2 * 5
    check(near(r["volume_change_mm3"], -hole, 1), "M5 delik %.2f mm³ (beklenen %.2f)" % (r["volume_change_mm3"], -hole))
    hid = r["feature"]["id"]
    r = m.good("linear_pattern", feature_ids=[hid], direction="x", spacing=64, count=2)
    check(near(r["volume_change_mm3"], -hole, 1), "doğrusal çoğaltma")
    r = m.good("mirror", plane="front", feature_ids=[hid])
    check(near(r["volume_change_mm3"], -hole, 1), "aynalama")
    err, text, _ = m.tool("hole", face_id=top["id"], revision=m.good("list_geometry")["revision"], size="M5", positions=[[0, 50, 0]])
    check(err, "yüzün dışındaki konum reddedilir: " + str(text)[:70])
    g = m.good("list_geometry", kind="faces")
    top = [f for f in g["faces"] if f["type"] == "plane" and f.get("normal") == [0, 1, 0]][0]
    sk = m.good("create_sketch", face_id=top["id"], revision=g["revision"], entities=[{"type": "circle", "center": [22, 0], "radius": 4}])
    check(sk["feature"]["plane"]["origin"] == [0, 5, 0], "yüze taslak, düzlem y = 5")
    r = m.good("extrude", sketch_id=sk["feature"]["id"], depth=2, operation="cut")
    check(near(r["volume_change_mm3"], -3.141593 * 16 * 2, 1), "yüzden 2 mm kesme %.2f" % r["volume_change_mm3"])
    r = m.good("circular_pattern", feature_ids=[r["feature"]["id"]], axis="y", count=2)
    check(near(r["volume_change_mm3"], -3.141593 * 16 * 2, 1), "dairesel çoğaltma")
    g = m.good("list_geometry", kind="edges", limit=300)
    rim = [e for e in g["edges"] if near(e.get("radius", 0), 8, 1e-3) and near(e["middle"][1], 5, 1e-3)]
    r = m.good("chamfer", edge_ids=[e["id"] for e in rim], revision=g["revision"], distance=0.5)
    check(r.get("volume_change_mm3", 0) < -5, "deliğe pah %.2f" % r.get("volume_change_mm3", 0))
    m.good("set_material", material="PLA")
    check(m.good("get_state")["part"]["material"] == "PLA", "malzeme değişti")

    n = len(m.good("get_state")["features"])
    sk = m.good("create_sketch", plane="top", offset=100, entities=[{"type": "rectangle", "center": [0, 0], "width": 20, "height": 20}])
    m.good("extrude", sketch_id=sk["feature"]["id"], depth=20, operation="new_body")
    sk = m.good("create_sketch", plane="front", entities=[{"type": "rectangle", "center": [150, 0], "width": 10, "height": 10}])
    r = m.good("revolve", sketch_id=sk["feature"]["id"], axis="y", angle=90, operation="new_body")
    check(near(r["volume_change_mm3"], 2 * 3.141593 * 150 * 100 / 4, 30), "döndürme 90°: %.0f mm³" % r["volume_change_mm3"])
    while len(m.good("get_state")["features"]) > n:
        m.good("undo")
    r = m.good("new_part", name="Kutu")
    sk = m.good("create_sketch", plane="top", entities=[{"type": "rectangle", "center": [0, 0], "width": 40, "height": 30}])
    m.good("extrude", sketch_id=sk["feature"]["id"], depth=20)
    g = m.good("list_geometry", kind="faces")
    top = [f for f in g["faces"] if f.get("normal") == [0, 1, 0]][0]
    r = m.good("shell", thickness=2, open_face_ids=[top["id"]], revision=g["revision"])
    check(near(r["volume_mm3"], 40 * 30 * 20 - 36 * 26 * 18, 0.5), "kabuk: üstü açık kutu %.1f mm³" % r["volume_mm3"])
    m.good("set_material", material="PETG")


def test_parallel(m, ai):
    print("== Aynı anda birden çok istek ve iptal")
    m.request("tools/call", {"name": "screenshot", "arguments": {}}, rid="uzun")
    m.request("tools/call", {"name": "undo", "arguments": {}}, rid="iptal")
    m.send_raw('{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"iptal"}}')
    m.request("ping", rid="ping")
    ids = [m.recv()["id"] for _ in range(2)]
    check(ids == ["ping", "uzun"], "komut sürerken ping yanıtlanır %s" % ids)
    before = m.good("get_state")["features"]
    check(len(before) > 0 and all(b'"iptal"' not in x for x in m.raw), "iptal edilen komut çalışmadı ve yanıtlanmadı")
    m2 = Mcp(ai)
    m2.modern = True
    err, data, _ = m2.tool("get_state")
    check(not err and data["features"] == before, "ikinci uygulama (yeni MCP sürümü) aynı parçayı görür")
    m2.close()


def run_app(cmd, kernel, tmp):
    work_root = os.path.join(tmp, "app_" + kernel)
    read_dir = os.path.join(tmp, "izinli klasör " + kernel)
    os.makedirs(work_root)
    os.makedirs(read_dir)
    # Kullanıcının pencereden verdiği okuma izni (ConfigFile biçimi)
    with open(os.path.join(work_root, "settings.cfg"), "w", encoding="utf-8") as f:
        f.write('[ai]\n\nread_folders=[%s]\n' % json.dumps(read_dir.replace("\\", "/"), ensure_ascii=False))
    log = open(os.path.join(tmp, "app_%s.log" % kernel), "wb")
    p = subprocess.Popen(cmd + ["--", "--ai-test=" + work_root.replace("\\", "/"), "--kernel=" + kernel, "--lang=tr", "--no-plugins"],
                         cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
    ai = os.path.join(work_root, "ai")
    t0 = time.time()
    while bridge_info(ai) is None and time.time() - t0 < 60 and p.poll() is None:
        time.sleep(0.3)
    return p, ai, os.path.join(work_root, "work"), log, read_dir


def stop_app(p):
    """Godot'nun konsol sarmalayıcısı asıl pencereyi alt süreç olarak açar: ikisi birlikte kapatılır"""
    if p.poll() is None:
        subprocess.run(["taskkill", "/PID", str(p.pid), "/T", "/F"], capture_output=True)
        p.wait(timeout=20)


def main():
    global HELPER
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe", default="")
    ap.add_argument("--kernel", default="occ,csg")
    ap.add_argument("--only", default="", help="yalnız yeni araç testlerinin bu bölümü (ör. arm)")
    ap.add_argument("--keep", default="", help="ekran görüntüleri ve günlükler bu klasöre kopyalanır")
    a = ap.parse_args()
    cmd = [os.path.abspath(a.exe)] if a.exe else [GODOT, "--path", ROOT]
    if a.exe:      # zip / kurulumdaki gibi exe'nin yanındaki sunucu
        HELPER = os.path.join(os.path.dirname(cmd[0]), "diycad-mcp.exe")
    tmp = tempfile.mkdtemp(prefix="diycad_mcp_")
    try:
        if not a.only:
            test_protocol(tmp)
        for kernel in a.kernel.split(","):
            p, ai, work, log, read_dir = run_app(cmd, kernel, tmp)
            try:
                if not check(bridge_info(ai) is not None, "program açıldı ve bağlantı hazır (%s)" % kernel):
                    continue
                with open(os.path.join(ai, "state.json"), encoding="utf-8") as f:
                    check(json.load(f)["enabled"] is True, "state.json açık")
                m = Mcp(ai)
                m.call("initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "test-ai", "version": "1"}})
                if not a.only:
                    test_modeling(m, work, kernel == "occ", os.path.join(tmp, "shot_%s.png" % kernel))
                    test_files(m, work)
                if kernel == "occ":
                    suite = mcp_tools.Suite(m, work, check, tmp, read_dir)
                    if a.only:
                        m.good("save_part", name="plaka")
                        getattr(suite, a.only)()
                    else:
                        suite.run()
                if not a.only:
                    test_parallel(m, ai)
                    test_security(ai)
                    check(m.good("get_state").get("app") == "DIY.CAD", "saldırı denemelerinden sonra bağlantı sürüyor")
                # İzin kapalı görünsün: yoksa sunucu, program kapanınca kullanıcının gerçek DIY.CAD'ini açar
                with open(os.path.join(ai, "state.json"), "w") as f:
                    f.write('{"enabled": false}')
                stop_app(p)
                err, text, _ = m.tool("get_state")
                check(err and isinstance(text, str) and ("turned off" in text or "lost" in text), "program kapanınca anlaşılır hata, yeni pencere açılmaz: " + str(text)[:80])
                m.close()
            finally:
                stop_app(p)
                log.close()
            with open(log.name, encoding="utf-8", errors="replace") as f:
                bad = [ln.strip() for ln in f if "SCRIPT ERROR" in ln or "Parse Error" in ln]
            check(not bad, "program günlüğünde betik hatası yok %s" % bad[:3])
    finally:
        if a.keep:
            os.makedirs(a.keep, exist_ok=True)
            for f in os.listdir(tmp):
                if f.endswith((".png", ".log")):
                    shutil.copy(os.path.join(tmp, f), a.keep)
        shutil.rmtree(tmp, ignore_errors=True)
    print("\nMCP SONUÇ: %d başarılı, %d başarısız" % (passes, fails))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
