"""0.11.0 komutlarının uçtan uca testleri (OpenCASCADE): sonuçlar elle hesaplanan değerlerle karşılaştırılır."""
import base64
import math
import os
import re
import struct
import zlib

import mcp_tools

PI = math.pi


def png(path, w=64, h=32):
    """Küçük test görüntüsü (sol yarısı kırmızı, sağ yarısı mavi)"""
    rows = b"".join(b"\x00" + b"\xff\x20\x20" * (w // 2) + b"\x20\x40\xff" * (w - w // 2) for _ in range(h))

    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def brightness(path):
    """PNG'deki her pikselin parlaklığı (8 bit RGB / RGBA)"""
    with open(path, "rb") as f:
        raw = f.read()
    w, h, _, kind = struct.unpack(">IIBB", raw[16:26])
    bpp = {2: 3, 6: 4}[kind]
    data, at = b"", 8
    while at < len(raw):
        n = struct.unpack(">I", raw[at:at + 4])[0]
        if raw[at + 4:at + 8] == b"IDAT":
            data += raw[at + 8:at + 8 + n]
        at += n + 12
    data, prev, out = zlib.decompress(data), bytearray(w * bpp), []
    for y in range(h):
        kind, line = data[y * (w * bpp + 1)], bytearray(data[y * (w * bpp + 1) + 1:(y + 1) * (w * bpp + 1)])
        for i in range(w * bpp):
            a, b, c = line[i - bpp] if i >= bpp else 0, prev[i], prev[i - bpp] if i >= bpp else 0
            near = min((abs(b - c), 0, a), (abs(a - c), 1, b), (abs(a + b - 2 * c), 2, c))[2]
            line[i] = (line[i] + (0, a, b, (a + b) // 2, near)[kind]) & 255
        out.extend(sum(line[i:i + 3]) for i in range(0, w * bpp, bpp))
        prev = line
    return out


class More(mcp_tools.Suite):
    GROUPS = mcp_tools.Suite.GROUPS + ["sketching", "solids", "reference", "sheet", "surfaces", "analysis", "configs", "mechanism", "sheets", "output"]

    # ------------------------------------------------------------ yardımcılar

    def part(self, name="Deneme", **kw):
        self.ok("new_part", name=name, **kw)

    def sk(self, *entities, plane="top", **kw):
        return self.ok("create_sketch", plane=plane, entities=list(entities), **kw)["feature"]["id"]

    def vol(self):
        m = self.ok("get_state")["model"]
        return m["volume_mm3"] if m else 0.0

    def block(self, w=40, h=40, d=10, **kw):
        return self.box(w=w, h=h, depth=d, **kw)

    def face(self, normal=None, **kw):
        f, rev = self.faces()
        for x in f:
            if normal is not None and x.get("normal") != normal:
                continue
            if all(abs(x.get(k, 1e9) - v) < 1e-3 if isinstance(v, (int, float)) else x.get(k) == v for k, v in kw.items()):
                return x["id"], rev
        self.check(False, "yüz bulunamadı: %s %s" % (normal, kw))
        return 0, rev

    def get(self, sid):
        g = self.ok("get_sketch", sketch_id=sid)
        return g, {p["id"]: p["at"] for p in g["points"]}

    def steps(self, sid, *steps):
        return self.ok("edit_sketch", sketch_id=sid, steps=list(steps))

    def area_of(self, sid, want, label, depth=2, tol=0.05, **kw):
        """Taslağı geçici olarak uzatıp alanını ölçer"""
        r = self.ok("extrude", sketch_id=sid, depth=depth, operation="new_body", **kw)
        self.near(r.get("volume_change_mm3", -1) / depth, want, tol, label)
        self.ok("undo")

    def pic(self, name, /, **args):
        """Dönüş: (hata mı, veri ya da metin, görüntüler)"""
        err, data, content = self.m.tool(name, **args)
        return err, data, [base64.b64decode(c["data"]) for c in content if c["type"] == "image"]

    def save(self, name, pics):
        for raw in pics[:1]:
            with open(os.path.join(self.shots, name + ".png"), "wb") as f:
                f.write(raw)

    # ------------------------------------------------------------ taslak

    def sketching(self):
        print("== Taslak: elips, parabol, metin")
        self.part("Sekiller")
        self.area_of(self.sk({"type": "ellipse", "center": [0, 0], "radius_x": 20, "radius_y": 10}), PI * 200, "elips alanı")
        s = self.sk({"type": "ellipse", "center": [0, 0], "radius_x": 10, "radius_y": 25, "rotation": 0})
        r = self.ok("extrude", sketch_id=s, depth=3)
        size = self.ok("get_state")["model"]["size"]
        self.vec(size, [20, 3, 50], 0.01, "dik elipsin boyutları")
        self.ok("undo")
        s = self.sk({"type": "parabola", "vertex": [0, 0], "focus": [0, 5], "half_width": 20, "closed": True})
        self.area_of(s, 2 / 3 * 40 * 20, "parabol alanı (2/3 · genişlik · yükseklik)", tol=0.5)
        g, _ = self.get(s)
        self.check({e["type"] for e in g["entities"]} == {"parabola", "line"}, "kapalı parabol + kiriş")
        s = self.sk({"type": "text", "text": "İO 8", "height": 12, "position": [5, 5]})
        r = self.ok("extrude", sketch_id=s, depth=1)
        self.check(r["volume_change_mm3"] > 20, "metin katıya dönüştü (%.1f mm³)" % r["volume_change_mm3"])
        g, _ = self.get(s)
        self.check(g["entities"][0]["text"] == "İO 8" and g["entities"][0]["height"] == 12, "get_sketch metni gösterir")
        self.refused("boş metin", "create_sketch", has="text", plane="top", entities=[{"type": "text", "text": "  ", "height": 5}])
        self.refused("odaksız parabol", "create_sketch", has="parabola", plane="top", entities=[{"type": "parabola", "vertex": [0, 0], "half_width": 5}])

        print("== Taslak düzenleme")
        self.part("Duzenleme")
        s = self.sk({"type": "rectangle", "center": [0, 0], "width": 40, "height": 20})
        g, at = self.get(s)
        corner = [p for p, xy in at.items() if xy == [20, 10]]
        r = self.steps(s, {"do": "fillet", "point_ids": corner, "distance": 5})
        self.check(len(r["steps"][0]["new_entity_ids"]) == 1, "köşe yuvarlatma bir yay ekler")
        self.area_of(s, 800 - (1 - PI / 4) * 25, "köşesi R5 yuvarlatılmış dikdörtgen")
        g, at = self.get(s)
        other = [p for p, xy in at.items() if xy == [-20, -10]]
        self.steps(s, {"do": "chamfer", "point_ids": other, "distance": 4})
        self.area_of(s, 800 - (1 - PI / 4) * 25 - 8, "öbür köşesine 4 mm pah")

        s = self.sk({"type": "rectangle", "center": [20, 10], "width": 40, "height": 20}, {"type": "circle", "center": [40, 10], "radius": 5})
        g, at = self.get(s)
        right = next(e["id"] for e in g["entities"] if e["type"] == "line" and all(at[p][0] == 40 for p in e["point_ids"]))
        circ = next(e["id"] for e in g["entities"] if e["type"] == "circle")
        self.steps(s, {"do": "trim", "entity_id": right, "at": [40, 10]}, {"do": "trim", "entity_id": circ, "at": [45, 10]})
        self.area_of(s, 800 - PI * 25 / 2, "kırpınca kenarda yarım daire oyuk kaldı")

        s = self.sk({"type": "rectangle", "center": [0, 0], "width": 40, "height": 20})
        lines = [e["id"] for e in self.get(s)[0]["entities"]]
        self.steps(s, {"do": "offset", "entity_ids": lines, "distance": 3})
        self.area_of(s, 46 * 26 - 800, "dışa 3 mm ofset halka oluşturdu")
        s = self.sk({"type": "circle", "center": [0, 0], "radius": 10})
        c = self.get(s)[0]["entities"][0]["id"]
        self.steps(s, {"do": "offset", "entity_ids": [c], "distance": -2})
        self.area_of(s, PI * (100 - 64), "daireye içe 2 mm ofset")

        s = self.sk({"type": "line", "start": [0, -30], "end": [0, 30], "construction": True}, {"type": "rectangle", "center": [20, 0], "width": 10, "height": 10})
        g, _ = self.get(s)
        axis = next(e["id"] for e in g["entities"] if e.get("construction"))
        rect = [e["id"] for e in g["entities"] if not e.get("construction")]
        self.steps(s, {"do": "mirror", "entity_ids": rect, "axis_id": axis})
        self.area_of(s, 200, "merkez çizgisine göre aynalandı")

        s = self.sk({"type": "circle", "center": [20, 0], "radius": 2})
        c = self.get(s)[0]["entities"][0]["id"]
        self.steps(s, {"do": "circular_pattern", "entity_ids": [c], "center": [0, 0], "count": 6})
        self.area_of(s, 6 * PI * 4, "6 daireli dairesel dizi")
        self.ok("undo")
        self.steps(s, {"do": "linear_pattern", "entity_ids": [c], "translate": [0, 10], "count": 4})
        self.area_of(s, 4 * PI * 4, "4 daireli doğrusal dizi")
        self.steps(s, {"do": "move", "entity_ids": [c], "translate": [-40, 0], "scale": 3, "center": [20, 0], "copy": True})
        self.area_of(s, 4 * PI * 4 + PI * 36, "3 kat büyütülmüş kopya")

        s = self.sk({"type": "path", "start": [0, 0], "closed": False, "segments": [{"type": "line", "to": [30, 0]}, {"type": "line", "to": [30, 20]}, {"type": "line", "to": [0, 20]}]})
        self.steps(s, {"do": "add", "entities": [{"type": "line", "start": [0, 20], "end": [0, 0]}]})
        self.area_of(s, 600, "eklenen çizgi uçlara bağlandı, kontur kapandı")
        g, at = self.get(s)
        self.check(len(at) <= 5, "ortak uçlar paylaşılıyor (%d nokta)" % len(at))
        ids = [e["id"] for e in g["entities"]]
        self.steps(s, {"do": "block", "entity_ids": ids}, {"do": "move", "entity_ids": ids, "angle": 30, "translate": [5, 0]})
        g, at = self.get(s)
        self.check(all("block" in e for e in g["entities"]), "blok get_sketch'te görünür")
        self.area_of(s, 600, "dönen blokta alan aynı")
        want = [5 + 30 * math.cos(PI / 6), 30 * math.sin(PI / 6)]
        self.check(any(math.dist(p, want) < 1e-3 for p in at.values()), "blok 30° döndü ve 5 mm kaydı")
        self.steps(s, {"do": "explode_block", "entity_id": ids[0]}, {"do": "construction", "entity_ids": [ids[0]], "on": True})
        self.check(next(e for e in self.get(s)[0]["entities"] if e["id"] == ids[0]).get("construction") is True, "yapı çizgisine dönüştü")
        self.steps(s, {"do": "delete", "entity_ids": [ids[0]]})
        self.check(len(self.get(s)[0]["entities"]) == 3, "çizgi silindi")
        before = self.ok("get_sketch", sketch_id=s)
        self.refused("olmayan öğe", "edit_sketch", has="Nothing was changed", sketch_id=s,
                     steps=[{"do": "delete", "entity_ids": [ids[1]]}, {"do": "delete", "entity_ids": [9999]}])
        self.refused("çizgisiz köşe", "edit_sketch", has="steps[0]", sketch_id=s, steps=[{"do": "fillet", "point_ids": [0], "distance": 2}])
        self.check(self.ok("get_sketch", sketch_id=s) == before, "reddedilen adımlar hiçbir şeyi değiştirmedi")

        print("== Model kenarlarını taslağa alma")
        self.part("Izdusum")
        self.block(w=40, h=30, d=10)
        top, rev = self.face([0, 1, 0])
        s = self.ok("create_sketch", plane="top", offset=25, entities=[{"type": "circle", "center": [0, 0], "radius": 5}])["feature"]["id"]
        rev = self.rev()
        self.steps(s, {"do": "project", "face_id": top, "revision": rev})
        self.area_of(s, 1200 - PI * 25, "yüzün kenarları alındı (içinde delik var)")
        self.refused("eski revision ile kenar alma", "edit_sketch", has="get_state", sketch_id=s, steps=[{"do": "project", "face_id": top, "revision": 1}])

    # ------------------------------------------------------------ katı özellikler

    def solids(self):
        print("== Ekstrüzyon bitişleri, iki yön, ince, bölge")
        self.part("Bitis")
        self.block(w=40, h=40, d=10)
        s = self.sk({"type": "rectangle", "center": [0, 0], "width": 10, "height": 10}, offset=50)
        top, rev = self.face([0, 1, 0])
        r = self.ok("extrude", sketch_id=s, end="to_face", face_id=top, revision=rev, reverse=True)
        self.near(r["volume_change_mm3"], 100 * 40, 0.01, "yüzeye kadar (40 mm)")
        self.check(r["feature"]["end"] == "to_face" and "depth" not in r["feature"], "bitiş türü get_state'te doğru")
        self.ok("undo")
        r = self.ok("extrude", sketch_id=s, end="to_next", reverse=True)
        self.near(r["volume_change_mm3"], 100 * 40, 0.01, "sonrakine kadar")
        self.ok("undo")
        r = self.ok("extrude", sketch_id=s, end="to_vertex", vertex=[20, 10, 20], reverse=True)
        self.near(r["volume_change_mm3"], 100 * 40, 0.01, "köşeye kadar")
        self.ok("undo")
        top, rev = self.face([0, 1, 0])
        r = self.ok("extrude", sketch_id=s, end="offset_from_face", face_id=top, face_offset=5, revision=rev, reverse=True, operation="new_body")
        self.near(r["volume_change_mm3"], 3500, 0.01, "yüzeyden 5 mm önce durur")
        r = self.ok("edit_feature", feature_id=r["feature"]["id"], face_offset=-5)
        self.near(r["volume_change_mm3"], 1000, 0.01, "eksi ofset yüzeyi 5 mm geçer")
        self.ok("undo")
        self.ok("undo")
        r = self.ok("extrude", sketch_id=s, depth=10, end2="blind", depth2=5, operation="new_body")
        self.near(r["volume_change_mm3"], 1500, 0.01, "iki yönde 10 + 5 mm")
        r = self.ok("edit_feature", feature_id=r["feature"]["id"], depth2=8)
        self.near(r["volume_change_mm3"], 300, 0.01, "ikinci yönün derinliği değişti")
        self.refused("katı eklerken tümünden", "extrude", has="cut", sketch_id=s, end="through")
        self.refused("yüzsüz yüzeye kadar", "extrude", sketch_id=s, end="to_face")

        self.part("Ince")
        s = self.sk({"type": "line", "start": [0, 0], "end": [40, 0]})
        r = self.ok("extrude", sketch_id=s, depth=10, thin=2)
        self.near(r["volume_mm3"], 800, 0.01, "açık çizgiden ince duvar")
        z = self.ok("get_state")["model"]
        self.check(abs(z["min"][2] + 1) < 1e-3 and abs(z["max"][2] - 1) < 1e-3, "ince duvar çizginin iki yanında")
        self.ok("edit_feature", feature_id=r["feature"]["id"], thin=3)
        self.near(self.vol(), 1200, 0.01, "duvar kalınlığı değişti")
        s = self.sk({"type": "circle", "center": [100, 0], "radius": 10})
        r = self.ok("extrude", sketch_id=s, depth=5, thin=1, thin_side="middle", operation="new_body")
        self.near(r["volume_change_mm3"], PI * 20 * 1 * 5, 0.01, "daireden ince halka")
        s = self.sk({"type": "circle", "center": [200, 0], "radius": 10}, {"type": "circle", "center": [210, 0], "radius": 10})
        r = self.ok("extrude", sketch_id=s, depth=1, regions=[[205, 0]], operation="new_body")
        self.near(r["volume_change_mm3"], 200 * math.acos(0.5) - 5 * math.sqrt(300), 0.05, "yalnız kesişen bölge")
        self.refused("bölge dışı nokta", "extrude", has="no closed region", sketch_id=s, depth=1, regions=[[500, 500]])

        print("== Döndürme eksenleri, kılavuzlu süpürme")
        self.part("Dondurme")
        s = self.sk({"type": "line", "start": [0, -10], "end": [0, 10], "construction": True}, {"type": "rectangle", "center": [20, 0], "width": 4, "height": 4}, plane="front")
        line = next(e["id"] for e in self.get(s)[0]["entities"] if e.get("construction"))
        r = self.ok("revolve", sketch_id=s, axis_line_id=line)
        self.near(r["volume_mm3"], 2 * PI * 20 * 16, 0.05, "taslak çizgisi etrafında halka (Pappus)")
        ax = self.ok("create_axis", type="2_points", point=[50, 0, 0], point2=[50, 10, 0])["feature"]["id"]
        r = self.ok("revolve", sketch_id=s, axis_id=ax, operation="new_body")
        self.near(r["volume_change_mm3"], 2 * PI * 30 * 16, 0.05, "referans eksen etrafında halka")
        off = self.ok("create_axis", type="2_points", point=[0, 0, 5], point2=[0, 10, 5])["feature"]["id"]
        self.refused("taslak düzleminde olmayan eksen", "revolve", has="plane of the sketch", sketch_id=s, axis_id=off)
        self.part("Kilavuz")
        prof = self.sk({"type": "circle", "center": [0, 0], "radius": 5}, plane="front")
        path = self.ok("create_path", points=[[0, 0, 0], [0, 0, 40]])["feature"]["id"]
        guide = self.ok("create_path", points=[[5, 0, 0], [10, 0, 40]])["feature"]["id"]
        r = self.ok("sweep", profile_sketch_id=prof, path_id=path, guide_id=guide)
        self.near(r["volume_mm3"], PI * 40 / 3 * (25 + 50 + 100), 40, "kılavuz boyunca genişleyen süpürme")
        self.check(r["feature"]["guide_id"] == guide, "kılavuz get_state'te görünür")
        self.refused("kılavuz ve büküm birlikte", "sweep", has="not both", profile_sketch_id=prof, path_id=path, guide_id=guide, twist=90, operation="new_body")

        print("== Kubbe, kabartma, oyma, sarma, çizgi")
        self.part("Kabartma")
        self.block(w=40, h=40, d=10)
        s = self.sk({"type": "rectangle", "center": [0, 0], "width": 10, "height": 5}, offset=30)
        r = self.ok("shape_face", type="emboss", sketch_id=s, depth=1)
        self.near(r["volume_change_mm3"], 50, 0.1, "düz yüzde kabartma")
        self.ok("edit_feature", feature_id=r["feature"]["id"], depth=2)
        self.near(self.vol(), 16000 + 100, 0.2, "kabartma yüksekliği değişti")
        self.ok("undo")
        self.ok("undo")
        r = self.ok("shape_face", type="deboss", sketch_id=s, depth=1)
        self.near(r["volume_change_mm3"], -50, 0.1, "düz yüzde oyma")
        self.ok("undo")
        tx = self.sk({"type": "text", "text": "DİYO", "height": 10, "position": [-16, -4]}, offset=30)
        want = self.ok("extrude", sketch_id=tx, depth=1, operation="new_body")["volume_change_mm3"]
        self.ok("undo")
        r = self.ok("shape_face", type="deboss", sketch_id=tx, depth=0.5)
        self.near(r["volume_change_mm3"], -want / 2, 0.01, "yazı gravürü (bütün harfler, alan %.2f mm²)" % want)
        r = self.ok("edit_feature", feature_id=r["feature"]["id"], depth=1)
        self.near(r["volume_change_mm3"], -want / 2, 0.01, "gravür derinliği 1 mm oldu")
        self.shot("gravur", view="top")
        top, rev = self.face([1, 0, 0])
        r = self.ok("shape_face", type="dome", face_id=top, depth=6, revision=rev)
        self.check(r["volume_change_mm3"] > 0 and r["feature"]["height"] == 6, "kubbe eklendi (+%.1f mm³)" % r["volume_change_mm3"])
        self.part("Sarma")
        c = self.sk({"type": "circle", "center": [0, 0], "radius": 20})
        self.ok("extrude", sketch_id=c, depth=40)
        cyl, rev = self.face(type="cylinder")
        s = self.ok("create_sketch", plane="front", offset=20, entities=[{"type": "rectangle", "center": [0, 20], "width": 10, "height": 5}])["feature"]["id"]
        cyl, rev = self.face(type="cylinder")
        r = self.ok("shape_face", type="emboss", sketch_id=s, face_id=cyl, revision=rev, depth=1)
        self.near(r["volume_change_mm3"], (21 * 21 - 400) / 2 * (10 / 20) * 5, 0.3, "silindire sarılı kabartma")
        self.check(r["feature"]["type"] == "wrap" and r["feature"]["style"] == "emboss", "sarma özelliği")
        self.ok("undo")
        cyl, rev = self.face(type="cylinder")
        n = len(self.faces()[0])
        r = self.ok("shape_face", type="scribe", sketch_id=s, face_id=cyl, revision=rev)
        self.near(r["volume_change_mm3"], 0, 0.01, "çizgi hacmi değiştirmez")
        self.check(len(self.faces()[0]) > n, "çizgi yüzü böldü")
        flat, rev = self.face([0, 1, 0])
        self.refused("düz yüze sarma", "shape_face", has="cylindrical", type="emboss", sketch_id=s, face_id=flat, revision=rev, depth=1)

        print("== İnç delik, iki yönlü / eğri boyunca / tablo desenleri, gövde deseni")
        self.part("Desen")
        self.block(w=200, h=100, d=10)
        top, rev = self.face([0, 1, 0])
        r = self.ok("hole", face_id=top, revision=rev, positions=[[0, 10, 0]], size="1/4-20", type="tapped")
        d = 0.2010 * 25.4
        self.near(-r["volume_change_mm3"], PI / 4 * d * d * 10, 0.5, "1/4-20 UNC kılavuz deliği")
        s = self.sk({"type": "circle", "center": [-80, 30], "radius": 3}, offset=10)
        pin = self.ok("extrude", sketch_id=s, depth=5)["feature"]["id"]
        one = PI * 9 * 5
        r = self.ok("linear_pattern", feature_ids=[pin], direction="x", spacing=20, count=4, direction2="z", spacing2=15, count2=3)
        self.near(r["volume_change_mm3"], 11 * one, 0.5, "4 x 3 desen (11 kopya)")
        r = self.ok("edit_feature", feature_id=r["feature"]["id"], count2=2)
        self.near(r["volume_change_mm3"], -4 * one, 0.5, "ikinci yön 2'ye indi")
        self.ok("undo")
        self.ok("undo")
        r = self.ok("custom_pattern", feature_ids=[pin], offsets=[[20, 0, 5], [40, 0, 20], [90, 0, 0]])
        self.near(r["volume_change_mm3"], 3 * one, 0.5, "verilen konumlara kopyalar")
        self.ok("undo")
        path = self.ok("create_sketch", plane="top", offset=10, entities=[{"type": "line", "start": [-80, 30], "end": [80, 30]}])["feature"]["id"]
        r = self.ok("custom_pattern", feature_ids=[pin], path_id=path, count=5)
        self.near(r["volume_change_mm3"], 4 * one, 0.5, "çizgi boyunca eşit aralıklı 5 pim")
        tops = sorted(x["center"][0] for x in self.faces()[0] if x.get("radius") == 3)
        self.check(len(tops) == 5 and all(abs(a - b) < 0.01 for a, b in zip(tops, [-80, -40, 0, 40, 80])), "pimlerin yerleri: %s" % tops)
        self.refused("hem eğri hem konum", "custom_pattern", has="either", feature_ids=[pin], path_id=path, count=3, offsets=[[1, 0, 0]])
        self.part("Govde deseni")
        self.block(w=10, h=10, d=10)
        r = self.ok("linear_pattern", direction="x", spacing=30, count=3)
        self.near(r["volume_mm3"], 3000, 0.01, "bütün gövdeler çoğaltıldı")

    # ------------------------------------------------------------ referanslar, kütle, sıra, içe aktarma

    def reference(self):
        print("== Teğet düzlem, yüzden ofset düzlem, yüz ekseni, koordinat sistemi, kütle")
        self.part("Referans", material="Aluminum 6061")
        self.ok("extrude", sketch_id=self.sk({"type": "circle", "center": [30, 0], "radius": 10}), depth=40)
        cyl, rev = self.face(type="cylinder")
        q = [30 + 20 * math.cos(0.7), 12, 20 * math.sin(0.7)]
        r = self.ok("create_plane", type="tangent", face_id=cyl, point=q, revision=rev)
        pl = r["feature"]["plane"]
        self.vec(pl["normal"], [math.cos(0.7), 0, math.sin(0.7)], 1e-3, "teğet düzlemin normali dışa bakıyor")
        self.near(sum(a * b for a, b in zip(pl["origin"], pl["normal"])), 30 * math.cos(0.7) + 10, 5e-3, "teğet düzlem yüzeye değiyor")
        top, rev = self.face([0, 1, 0])
        r = self.ok("create_plane", type="offset", base_face_id=top, revision=rev, offset=5)
        self.near(r["feature"]["plane"]["origin"][1], 45, 1e-3, "yüzden 5 mm ofset düzlem")
        cyl, rev = self.face(type="cylinder")
        r = self.ok("create_axis", type="face_or_edge", face_id=cyl, revision=rev)
        self.check(abs(r["feature"]["axis"]["point"][0] - 30) < 1e-3 and abs(abs(r["feature"]["axis"]["direction"][1]) - 1) < 1e-4, "silindirin ekseni")
        flat, rev = self.face([0, 1, 0])
        self.refused("eksensiz yüz", "create_axis", has="no axis", type="face_or_edge", face_id=flat, revision=rev)
        r = self.ok("create_reference", type="point", point=[1, 2, 3])
        self.vec(r["feature"]["point"], [1, 2, 3], 1e-6, "referans nokta")

        self.part("Kutle", material="Aluminum 6061")
        self.ok("extrude", sketch_id=self.sk({"type": "rectangle", "center": [0, 0], "width": 40, "height": 20}), depth=10)
        m = self.ok("mass_properties")
        mass = 8000 * 2.7 / 1000
        self.near(m["mass_g"], mass, 1e-3, "kütle")
        ten = m["inertia_tensor_g_mm2"]
        for i, want in enumerate([mass / 12 * (10 ** 2 + 20 ** 2), mass / 12 * (40 ** 2 + 20 ** 2), mass / 12 * (40 ** 2 + 10 ** 2)]):
            self.near(ten[i][i], want, want * 1e-4, "kutunun atalet momenti %s" % "xyz"[i])
        cs = self.ok("create_reference", type="coordinate_system", point=[20, 0, 10], x_axis=[0, 0, 1], y_axis=[0, 1, 0])
        self.vec(cs["feature"]["z_axis"], [-1, 0, 0], 1e-6, "koordinat sisteminin z ekseni")
        m2 = self.ok("mass_properties", coordinate_system_id=cs["feature"]["id"])
        self.vec(m2["center_of_mass"], [-10, 5, 20], 1e-3, "ağırlık merkezi koordinat sistemine göre")
        self.near(m2["inertia_tensor_g_mm2"][0][0], ten[2][2], 1e-2, "atalet tensörü eksenlerle döndü")
        self.refused("paralel eksenler", "create_reference", has="parallel", type="coordinate_system", x_axis=[1, 0, 0], y_axis=[2, 0, 0])

        print("== Eğriyi yüze izdüşürme")
        self.part("Egri")
        self.ok("extrude", sketch_id=self.sk({"type": "circle", "center": [0, 0], "radius": 20}), depth=40)
        s = self.ok("create_sketch", plane="front", offset=40, entities=[{"type": "line", "start": [-10, 10], "end": [10, 30]}])["feature"]["id"]
        cyl, rev = self.face(type="cylinder")
        r = self.ok("create_path", project_sketch_id=s, face_id=cyl, revision=rev)
        self.check(r["feature"]["type"] == "projcurve" and r["feature"]["sketch_id"] == s, "çizgi silindire izdüşürüldü")

        print("== Özellik sırası, geri alma çubuğu, birimler")
        self.part("Sira")
        self.block(w=20, h=20, d=10)
        a = self.sk({"type": "circle", "center": [50, 0], "radius": 5})
        b = self.sk({"type": "circle", "center": [80, 0], "radius": 5})
        ea = self.ok("extrude", sketch_id=a, depth=10)["feature"]["id"]
        eb = self.ok("extrude", sketch_id=b, depth=10)["feature"]["id"]

        def order():
            return [f["id"] for f in self.ok("get_state")["features"]]
        self.ok("arrange_features", move_id=eb, after_id=b)
        o = order()
        self.check(o.index(eb) == o.index(b) + 1 and o.index(eb) < o.index(ea), "özellik taşındı: %s" % o)
        self.ok("arrange_features", move_id=b, after_id=0)
        self.check(order()[0] == b, "taslak listenin başına taşındı")
        self.refused("taslağından önceye taşıma", "arrange_features", has="cannot be there", move_id=ea, after_id=0)
        r = self.ok("arrange_features", roll_back_after_id=order()[-2])
        st = self.ok("get_state")
        self.check("rollback" in st and st["model"]["volume_mm3"] < 4000 + 2 * PI * 25 * 10 - 1, "geri alma çubuğu son özelliği kapattı")
        self.ok("arrange_features", roll_to_end=True)
        self.near(self.vol(), 4000 + 2 * PI * 250, 0.5, "çubuk sona alınınca her şey geri geldi")
        r = self.ok("set_units", system="IPS")
        self.check(r["units"] == "IPS" and abs(self.vol() - 4000 - 500 * PI) < 0.5, "birim değişti, model aynı")
        self.ok("set_variable", name="boy", value=1)
        self.ok("set_equation", feature_id=ea, value="depth", equation="boy * 2")
        dep = next(f for f in self.ok("get_state")["features"] if f["id"] == ea)["depth"]
        self.near(dep, 50.8, 1e-3, "denklem inç birimiyle hesaplandı (2 in)")
        self.ok("set_units", system="MMGS")

        print("== İçe aktarmada eksen ölçeği ve uzatma, şablonlar")
        self.part("Kutu")
        self.block(w=100, h=20, d=10)
        self.ok("export_part", name="uzat", format="stl", overwrite=True)
        self.part("Gelen")
        r = self.ok("import_model", name="uzat.stl", scale_xyz=[1, 2, 3])
        self.near(r["volume_mm3"], 100 * 20 * 10 * 6, 1, "eksen başına ölçek")
        self.part("Gelen2")
        r = self.ok("import_model", name="uzat.stl", stretch=[{"axis": "x", "from": -20, "to": 20, "add": 30}])
        self.near(r["volume_mm3"], 130 * 200, 1, "STL'de bölge 30 mm uzadı")
        self.near(self.ok("get_state")["model"]["size"][0], 130, 0.01, "uzayan boy")
        self.refused("STEP'te uzatma", "import_model", name="yok.step", stretch=[{"axis": "x", "from": 0, "to": 1, "add": 1}])
        self.part("Sablon", material="PLA")
        self.block(w=10, h=10, d=10)
        for fmt, ext in [("part_template", "dcadt"), ("library_part", "dclfp"), ("forming_tool", "dcftp")]:
            self.ok("export_part", name="ornek", format=fmt, overwrite=True)
            self.part("Bos")
            r = self.ok("open_part", name="ornek." + ext)
            st = self.ok("get_state")
            self.check(r.get("status") == "done" and abs(st["model"]["volume_mm3"] - 1000) < 1e-3 and (st["part"]["file"] == "") == (ext == "dcadt"), "%s açıldı (%s)" % (ext, st["part"]["file"] or "adsız"))
            self.check(st["part"]["material"] == "PLA", "%s malzemeyi taşıdı" % ext)
        with open(os.path.join(self.work, "bozuk.dcad"), "w") as f:
            f.write('{"format": "baska"}')
        self.refused("başka biçimde dosya", "open_part", has="not be a DIY.CAD part", name="bozuk.dcad")

    # ------------------------------------------------------------ sac metal, kaynak

    def sheet(self):
        print("== Sac metal")
        self.part("Sac")
        self.refused("tabansız flanş", "sheet_metal", has="no sheet metal base", operation="edge_flange", edge_ids=[0], revision=1, length=10)
        s = self.sk({"type": "rectangle", "center": [0, 0], "width": 100, "height": 60})
        r = self.ok("sheet_metal", operation="base", sketch_id=s, thickness=2, bend_radius=2)
        self.near(r["volume_mm3"], 12000, 0.01, "taban plaka")
        e, rev = self.edges()
        edge = next(x for x in e if abs(x["length"] - 100) < 1e-3 and abs(x["middle"][1] - 2) < 1e-3 and x["middle"][2] > 0)
        r = self.ok("sheet_metal", operation="edge_flange", edge_ids=[edge["id"]], revision=rev, length=20, angle=90)
        self.near(r["volume_change_mm3"], 100 * (PI / 4 * 12 + 40), 0.5, "90° kenar flanşı")
        ba = PI / 2 * (2 + 0.44 * 2)
        fp = r["flat_pattern"]
        self.near(max(fp["width"], fp["height"]), 100, 1e-3, "açınım boyu")
        self.near(min(fp["width"], fp["height"]), 60 + ba + 20, 1e-3, "açınım eni (büküm payı %.4f)" % ba)
        fl = r["feature"]["id"]
        r = self.ok("edit_feature", feature_id=fl, length=30)
        self.near(r["volume_change_mm3"], 100 * 20, 0.5, "flanş boyu 30 mm oldu")
        e, rev = self.edges()
        edge2 = next(x for x in e if abs(x["length"] - 60) < 1e-3 and abs(x["middle"][1] - 2) < 1e-3 and x["middle"][0] > 0)
        r = self.ok("sheet_metal", operation="hem", edge_ids=[edge2["id"]], revision=rev)
        self.near(r["volume_change_mm3"], 60 * (PI / 2 * (9 - 1) + 16), 1, "kıvırma (R 1, L 8)")
        self.shot("sac")
        r = self.ok("sheet_metal", operation="flat_pattern", show=True)
        self.check(self.ok("get_state")["model"]["size"][1] < 2.01, "açınım düz sac olarak gösterildi")
        self.refused("açınımdayken flanş", "sheet_metal", has="flat pattern", operation="edge_flange", edge_ids=[0], revision=self.rev(), length=5)
        r = self.ok("sheet_metal", operation="export_flat", name="acinim")
        with open(os.path.join(self.work, "acinim.dxf"), encoding="cp1254", errors="replace") as f:
            dxf = f.read()
        self.check(r["status"] == "saved" and "EOF" in dxf and "GORUNUR" in dxf and "EKSEN" in dxf, "açınım DXF (büküm çizgileriyle)")
        self.ok("sheet_metal", operation="flat_pattern", show=False)
        self.refused("ikinci taban", "sheet_metal", has="already", operation="base", sketch_id=s, thickness=1)
        self.part("Bukumlu sac")
        s = self.sk({"type": "path", "start": [0, 0], "closed": False, "segments": [{"type": "line", "to": [50, 0]}, {"type": "line", "to": [50, 30]}]}, plane="front")
        self.refused("derinliksiz açık profil", "sheet_metal", has="depth", operation="base", sketch_id=s, thickness=2, bend_radius=3)
        r = self.ok("sheet_metal", operation="base", sketch_id=s, thickness=2, bend_radius=3, depth=40)
        self.check(r["feature"]["bend_radius"] == 3 and len(r["flat_pattern"]["bends"]) == 1, "açık profilden bükümlü sac, 1 büküm")

        print("== Kaynaklı konstrüksiyon")
        self.part("Cerceve")
        s = self.sk({"type": "rectangle", "center": [200, 150], "width": 400, "height": 300}, plane="front")
        r = self.ok("weldment", operation="member", sketch_id=s, profile="shs", size="40x40x3")
        area = 1600 - 34 * 34
        self.near(r["volume_mm3"], area * 1400, 1, "gönyeli çerçeve hacmi")
        self.check(len(r["bodies"]) == 4, "dört gövde")
        rows = {round(x["length"]): x for x in r["cut_list"]}
        self.check(sum(x["quantity"] for x in r["cut_list"]) == 4 and all(x["end_angles"] == [45, 45] for x in r["cut_list"]), "kesim listesi: %s" % sorted(rows))
        self.shot("cerceve")
        r = self.ok("weldment", operation="cut_list", save_as="kesim")
        with open(os.path.join(self.work, "kesim.csv"), encoding="utf-8-sig") as f:
            self.check(len(f.read().strip().splitlines()) == len(r["cut_list"]) + 1, "kesim listesi CSV")
        self.refused("bilinmeyen profil ölçüsü", "weldment", has="20x20x2", operation="member", sketch_id=s, profile="shs", size="41x41x3")
        c = self.sk({"type": "circle", "center": [0, 0], "radius": 5})
        self.refused("çizgisiz taslak", "weldment", has="no straight lines", operation="member", sketch_id=c, profile="chs", size="21.3x2.3")

    # ------------------------------------------------------------ yüzeyler

    def surfaces(self):
        print("== Yüzeyler")
        self.part("Yuzey")
        self.refused("yüzeysiz kalınlaştırma", "surface", has="no surfaces", operation="thicken", thickness=1)
        s = self.sk({"type": "circle", "center": [0, 0], "radius": 10})
        r = self.ok("surface", operation="extrude", sketch_id=s, depth=20)
        self.near(r["total_area_mm2"], 2 * PI * 10 * 20, 0.05, "ekstrüde yüzey alanı")
        self.check(r["solid_bodies"] == 0 and r["surface_faces"] >= 1, "katı yok, yüzey var")
        self.ok("surface", operation="planar", sketch_id=s)
        s2 = self.sk({"type": "circle", "center": [0, 0], "radius": 10}, offset=20)
        self.ok("surface", operation="planar", sketch_id=s2)
        r = self.ok("surface", operation="knit", make_solid=True)
        self.check(r["solid_bodies"] == 1, "kapalı yüzeyler katıya dikildi")
        self.near(self.vol(), PI * 100 * 20, 0.5, "dikilen silindirin hacmi")
        self.part("Kalin")
        s = self.sk({"type": "line", "start": [0, 0], "end": [40, 0]})
        self.ok("surface", operation="extrude", sketch_id=s, depth=20)
        r = self.ok("surface", operation="thicken", thickness=2)
        self.near(self.vol(), 1600, 0.1, "kalınlaştırılmış yüzey")
        self.ok("edit_feature", feature_id=r["feature"]["id"], thickness=3)
        self.near(self.vol(), 2400, 0.1, "kalınlık değişti")
        self.part("Kirpma")
        s = self.sk({"type": "circle", "center": [0, 0], "radius": 10})
        self.ok("surface", operation="extrude", sketch_id=s, depth=20)
        r = self.ok("surface", operation="trim", plane="top", offset=5)
        self.check(min(abs(r["total_area_mm2"] - 20 * PI * h) for h in (5, 15)) < 0.1, "düzlemle kırpma: %.2f mm²" % r["total_area_mm2"])
        self.part("Diger yuzeyler")
        s = self.sk({"type": "line", "start": [10, 0], "end": [10, 20]}, plane="front")
        r = self.ok("surface", operation="revolve", sketch_id=s, angle=180)
        self.near(r["total_area_mm2"], PI * 10 * 20, 0.1, "180° döndürülmüş yüzey")
        a = self.sk({"type": "line", "start": [0, 50], "end": [30, 50]})
        b = self.sk({"type": "line", "start": [0, 50], "end": [30, 50]}, offset=20)
        r2 = self.ok("surface", operation="loft", sketch_ids=[a, b], ruled=True)
        self.near(r2["total_area_mm2"] - r["total_area_mm2"], 600, 0.5, "loft yüzey alanı")
        n = r2["surface_faces"]
        r3 = self.ok("surface", operation="offset", distance=2)
        self.check(r3["surface_faces"] > n, "ofset yüzeyler eklendi (%d → %d)" % (n, r3["surface_faces"]))

    # ------------------------------------------------------------ analiz, CAM

    def analysis(self):
        print("== Mukavemet analizi: ankastre kiriş")
        self.part("Kiris")
        s = self.sk({"type": "rectangle", "center": [0, 0], "width": 10, "height": 10}, plane="right")
        self.ok("extrude", sketch_id=s, depth=100)
        back, rev = self.face([-1, 0, 0])
        tip, _ = self.face([1, 0, 0])
        err, data, pics = self.pic("stress_analysis", fixed_face_ids=[back], revision=rev, loads=[{"face_id": tip, "force": [0, -100, 0]}],
                                      elements=8000, youngs_modulus_gpa=205, poisson_ratio=0.29, yield_strength_mpa=350)
        self.check(not err, "analiz tamamlandı" if not err else str(data)[:200])
        if not err:
            d = data
            want = 100 * 100 ** 3 / (3 * 205000 * 10 ** 4 / 12)
            self.near(d["max_displacement_mm"], want, want * 0.08, "uç çökmesi PL³/3EI")
            self.check(40 < d["max_von_mises_mpa"] < 100, "en yüksek gerilme %.1f MPa (kök ~60)" % d["max_von_mises_mpa"])
            self.vec(d["reaction_force_n"], [0, 100, 0], 0.5, "tepki kuvveti yükü dengeler")
            self.check(d["max_stress_at"][0] < 20, "gerilme tutulan uçta en yüksek: %s" % d["max_stress_at"])
            self.near(d["safety_factor"], 350 / d["max_von_mises_mpa"], 0.01, "emniyet katsayısı")
            self.check(len(pics) == 1, "renkli sonuç görüntüsü")
            self.save("gerilme", pics)
        r = self.ok("stress_analysis", fixed_face_ids=[back], revision=rev, loads=[{"face_id": tip, "push": 200}], elements=2000, picture=False)
        self.vec(r["reaction_force_n"], [200, 0, 0], 1.0, "yüze basma kuvveti (200 N, −X yönünde)")
        self.refused("yük ve sabit aynı yüz", "stress_analysis", has="also fixed", fixed_face_ids=[back], revision=rev, loads=[{"face_id": back, "push": 1}])
        self.refused("kuvvetsiz yük", "stress_analysis", has="force", fixed_face_ids=[back], revision=rev, loads=[{"face_id": tip}])
        self.box(center=(200, 0), w=10, h=10, depth=10, op="new_body")
        back, rev = self.face([-1, 0, 0])
        far = next(x["id"] for x in self.faces()[0] if x.get("normal") == [1, 0, 0] and x["point"][0] > 190)
        self.refused("tutulmayan gövdeye yük", "stress_analysis", fixed_face_ids=[back], revision=rev, loads=[{"face_id": far, "push": 10}], picture=False)
        before = self.ok("get_state")
        self.check(before["can_edit"], "analiz programı meşgul bırakmaz")

        print("== Eğim analizi")
        self.part("Kalip")
        self.block(w=20, h=20, d=10)
        err, d, pics = self.pic("draft_analysis", direction=[0, 1, 0], min_angle=1)
        total = 2 * 400 + 4 * 200
        self.near(d["positive_percent"], 400 / total * 100, 0.1, "üst yüz oranı")
        self.near(d["needs_draft_percent"], 800 / total * 100, 0.1, "dik duvar oranı")
        self.check(len(d["faces_that_need_draft"]) == 4 and len(pics) == 1, "eğim isteyen 4 yüz ve görüntü")
        self.save("egim", pics)
        up, rev = self.face([0, 1, 0])
        self.ok("draft", face_ids=d["faces_that_need_draft"], neutral_face_id=up, angle=3, revision=d["revision"])
        d = self.ok("draft_analysis", picture=False)
        self.check(d["needs_draft_percent"] < 0.01, "3° eğimden sonra dik duvar kalmadı")

        print("== G-kod")
        self.part("CAM) M3 S99999")
        s = self.sk({"type": "rectangle", "center": [0, 0], "width": 40, "height": 20}, {"type": "circle", "center": [0, 0], "radius": 6})
        common = {"sketch_id": s, "tool_diameter": 6, "depth": 5, "step_down": 1.5, "feed": 600, "plunge_feed": 200, "spindle_rpm": 12000}
        r = self.ok("create_gcode", name="dis", operation="outside", **common)
        self.near(r["cut_length_mm"], 4 * (120 + 2 * PI * 3), 0.1, "dış kontur: 4 paso × (çevre + 2πr)")
        self.check(r["passes"] == 4 and r["x_range"] == [-23, 23] and r["z_range"] == [-5, 5], "paso ve sınırlar: %s %s" % (r["x_range"], r["y_range"]))
        with open(os.path.join(self.work, "dis.nc"), encoding="ascii") as f:
            g = f.read()
        zs = [float(z) for z in re.findall(r"^G1 Z(-?[\d.]+)", g, re.M)]
        self.check("G21 G90" in g and "M3 S12000" in g and g.rstrip().endswith("M30") and min(zs) == -5, "G-kod geçerli, en derin Z %s" % min(zs))
        self.check(g.count("M3 ") == 1 + g.split("\n")[0].count("M3 ") and g.split("\n")[0].startswith("(") and g.split("\n")[0].endswith(")")
                   and g.split("\n")[0].count(")") == 1, "parça adı açıklamadan dışarı taşmaz: %s" % g.split("\n")[0])
        r = self.ok("create_gcode", name="ic", operation="inside", **common)
        self.near(r["cut_length_mm"], 4 * 2 * PI * 3, 0.5, "delik içi: r = 6 − 3")
        r = self.ok("create_gcode", name="cep", operation="pocket", **common)
        self.check(r["toolpaths"] > 1, "cep için %d takım yolu" % r["toolpaths"])
        self.refused("sığmayan takım", "create_gcode", has="No toolpath", name="yok", operation="inside", **dict(common, tool_diameter=20))
        self.refused("çok fazla paso", "create_gcode", has="500 passes", name="yok", operation="outside", **dict(common, step_down=0.01, depth=50))
        self.refused("G-kodun üstüne izinsiz yazma", "create_gcode", has="already exists", name="dis", operation="outside", **common)
        self.check(not os.path.exists(os.path.join(self.work, "yok.nc")), "reddedilen istekten dosya kalmadı")

    def configs(self):
        print("== Konfigürasyonlar ve tasarım tablosu")
        self.part("Konfig")
        s = self.sk({"type": "rectangle", "center": [0, 0], "width": 40, "height": 20})
        ex = self.ok("extrude", sketch_id=s, depth=10)["feature"]
        c = self.ok("create_sketch", plane="top", offset=10, entities=[{"type": "circle", "center": [0, 0], "radius": 4}])["feature"]["id"]
        pin = self.ok("extrude", sketch_id=c, depth=10)["feature"]["id"]
        full = 8000 + PI * 160
        r = self.ok("configurations", action="list")
        key = "D1@" + ex["name"]
        self.check(r["configurations"] == [] and r["available_values"].get(key) == 10, "değer adları listelenir: %s" % sorted(r["available_values"]))
        r = self.ok("configurations", action="add", name="Kalin", values={key: 25})
        st = self.ok("get_state")
        self.check(abs(next(f for f in st["features"] if f["id"] == ex["id"])["depth"] - 25) < 1e-6, "Kalin: 25 mm")
        self.check([x["name"] for x in r["configurations"]] == ["Varsayılan", "Kalin"] and r["configurations"][1]["active"], "iki konfigürasyon, Kalin etkin")
        self.ok("configurations", action="activate", name="Varsayılan")
        self.near(self.vol(), full, 0.5, "ilk konfigürasyona dönüldü")
        self.ok("configurations", action="add", name="Pimsiz", suppress_ids=[pin])
        self.near(self.vol(), 8000, 0.5, "bastırılmış özellikli konfigürasyon")
        r = self.ok("configurations", action="set", name="Kalin", values={key: 30})
        self.near(self.vol(), 8000, 0.5, "etkin olmayanı değiştirmek modeli değiştirmez")
        self.check(next(x for x in r["configurations"] if x["name"] == "Kalin")["values"][key] == 30, "Kalin 30 mm saklandı")
        r = self.ok("configurations", action="export_table", name="tablo")
        p = os.path.join(self.work, "tablo.csv")
        with open(p, encoding="utf-8-sig") as f:
            table = f.read()
        self.check("Kalin" in table and key in table, "tasarım tablosu yazıldı")
        head = table.splitlines()[0].split(";")
        rows = [ln.split(";") for ln in table.splitlines()[1:]]
        for row in rows:
            if row[0] == "Pimsiz":
                row[head.index(key)] = "12"
        with open(os.path.join(self.work, "tablo2.csv"), "w", encoding="utf-8") as f:
            f.write("\n".join([";".join(head)] + [";".join(x) for x in rows]) + "\n")
        r = self.ok("configurations", action="import_table", name="tablo2.csv")
        self.near(self.vol(), 40 * 20 * 12, 0.5, "içe alınan tablo etkin konfigürasyona uygulandı")
        self.ok("undo")
        self.near(self.vol(), 8000, 0.5, "tablo tek adımda geri alındı")
        self.refused("etkin konfigürasyonu silme", "configurations", has="active", action="delete", name="Pimsiz")
        self.refused("aynı ad", "configurations", has="already used", action="add", name="Kalin")
        self.refused("formül gibi ad", "configurations", has="cannot start", action="add", name="=1+1")
        self.refused("olmayan değer", "configurations", has="no value", action="set", name="Kalin", values={"D9@Yok": 5})
        self.ok("configurations", action="delete", name="Kalin")
        self.check(len(self.ok("configurations", action="list")["configurations"]) == 2, "konfigürasyon silindi")

    # ------------------------------------------------------------ montaj: desen, patlatma, hareket

    def mechanism(self):
        print("== Bileşen çoğaltma")
        self.arm_part("Cubuk", 60, 12, 5, "PLA")
        self.ok("new_assembly", name="Desenler")
        a = self.ok("insert_component", name="Cubuk.dcad")["component"]["id"]
        b = self.ok("insert_standard_part", type="pin", size="6", length=10, position=[50, 0, 0])["component"]["id"]
        r = self.ok("component_pattern", type="linear", component_ids=[b], axis="x", spacing=20, count=4)
        copies = r["pattern"]["copy_ids"]
        self.check(len(copies) == 3, "doğrusal desende 3 kopya")
        st = self.ok("get_state")
        self.check(sorted(round(self.comp(st, i)["position"][0], 3) for i in copies) == [70, 90, 110], "kopyaların yerleri")
        self.ok("place_component", component_id=b, translate=[0, 0, 15])
        st = self.ok("get_state")
        self.check(all(abs(self.comp(st, i)["position"][2] - 15) < 1e-3 for i in copies), "kopyalar aslıyla birlikte taşındı")
        self.refused("kopyayı silme", "remove_from_assembly", has="pattern copy", component_id=copies[0])
        self.ok("remove_from_assembly", pattern_id=r["pattern"]["id"])
        self.check(len(self.ok("get_state")["components"]) == 2, "desen kopyalarıyla silindi")
        f, rev = self.faces(component_id=a)
        hole = min((x for x in f if x.get("radius") == 4), key=lambda x: abs(x["center"][0]))
        r = self.ok("component_pattern", type="circular", component_ids=[b], count=4, axis_ref={"component_id": a, "face_id": hole["id"]}, revision=rev)
        st = self.ok("get_state")
        spots = sorted([round(v, 2) for v in self.comp(st, i)["position"][:2]] for i in r["pattern"]["copy_ids"])
        self.check(spots == [[-50, 0], [0, -50], [0, 50]], "delik ekseni etrafında dairesel desen: %s" % spots)
        self.refused("eksen kopyalanan parçada", "component_pattern", has="must not belong", type="circular", component_ids=[a], count=3,
                     axis_ref={"component_id": a, "datum": "axis_z"})

        print("== Patlatılmış görünüm")
        before = [c["position"] for c in self.ok("get_state")["components"]]
        r = self.ok("exploded_view", action="auto")
        self.check(r["steps"] >= 1 and r["shown"], "otomatik patlatma: %d adım" % r["steps"])
        self.ok("exploded_view", action="clear")
        self.refused("adımsız gösterme", "exploded_view", has="no exploded view", action="show")
        r = self.ok("exploded_view", action="add_step", component_ids=[b], direction=[0, 0, 1], distance=80)
        st = self.ok("get_state")
        self.check(st["exploded_view"]["steps"][0]["distance"] == 80 and [c["position"] for c in st["components"]] == before, "patlatma yerleri değiştirmez")
        self.shot("patlatilmis", exploded=True)
        self.shot("toplu")
        r = self.ok("exploded_view", action="hide")
        self.check(not r["shown"], "patlatma gizlendi")

        print("== Hareket etüdü: kol, dört çubuk mekanizması, çarpışma")
        self.ok("new_assembly", name="Kol")
        g = self.ok("insert_component", name="Cubuk.dcad")["component"]["id"]
        k = self.ok("insert_component", name="Cubuk.dcad", position=[60, 0, 5])["component"]["id"]
        j = self.ok("add_joint", type="revolute", base_id=g, moving_id=k, point=[60, 0, 5], axis=[0, 0, 1], min=-100, max=100)["joint"]["id"]
        before = self.ok("get_state")
        r = self.ok("motion_study", joint_id=j, travel=90, steps=6)
        vals = [x["joint_values"][str(j)] for x in r["steps"]]
        self.check(r["completed"] and all(abs(v - w) < 0.05 for v, w in zip(vals, [0, 15, 30, 45, 60, 75, 90])), "mafsal değerleri: %s" % vals)
        self.check(self.ok("get_state")["components"] == before["components"], "etüt sonunda her şey yerinde")
        self.refused("sınır dışı hareket", "motion_study", has="outside its limits", joint_id=j, travel=120, steps=6)
        wall = self.ok("insert_component", name="Cubuk.dcad", position=[60, 60, 5], rotation=[0, 0, 0], fixed=True)["component"]["id"]
        r = self.ok("motion_study", joint_id=j, travel=90, steps=6, check_interference=True)
        hits = [x["travel"] for x in r["steps"] if any({o["a"]["id"], o["b"]["id"]} == {k, wall} for o in x["overlaps"])]
        self.check(r["overlaps_found"] and 90 in hits and 0 not in hits, "kol engele %s dereceden sonra çarpıyor" % (hits[0] if hits else "?"))
        self.check(self.ok("get_state")["components"][:2] == before["components"], "çarpışmalı etütten sonra da yerinde")

        self.ok("new_assembly", name="Disli")
        g = self.ok("insert_component", name="Cubuk.dcad")["component"]["id"]
        turn = [self.ok("insert_component", name="Cubuk.dcad", position=[x, 0, z])["component"]["id"] for x, z in [(0, 5), (60, 10)]]
        js = [self.ok("add_joint", type="revolute", base_id=g, moving_id=c, point=[x, 0, 5], axis=[0, 0, 1])["joint"]["id"] for c, x in zip(turn, [0, 60])]
        self.ok("add_mate", type="gear", refs=[{"component_id": c, "datum": "axis_z"} for c in turn], ratio_a=20, ratio_b=40)
        before = self.ok("get_state")["components"]
        r = self.ok("motion_study", joint_id=js[0], travel=60, steps=6)
        vals = [(x["joint_values"][str(js[0])], x["joint_values"][str(js[1])]) for x in r["steps"]]
        self.check(r["completed"] and all(abs(a - 10 * i) < 0.1 and abs(abs(b) - 5 * i) < 0.1 for i, (a, b) in enumerate(vals)) and vals[-1][0] * vals[-1][1] < 0,
                   "20:40 dişli çiftinde ikinci mafsal yarı hızla ters döner: %s" % (vals[-1],))
        self.check(self.ok("get_state")["components"] == before, "dişli etüdünden sonra her şey yerinde")

        self.ok("new_assembly", name="Dort cubuk")
        # Zemin 60 mm, krank 60, biyel 60, sarkaç 60: paralelkenar
        c = [self.ok("insert_component", name="Cubuk.dcad", position=[0, 0, 0])["component"]["id"],
             self.ok("insert_component", name="Cubuk.dcad", position=[0, 0, 5], rotation=[0, 0, 60])["component"]["id"],
             self.ok("insert_component", name="Cubuk.dcad", position=[30, 60 * math.sin(PI / 3), 10])["component"]["id"],
             self.ok("insert_component", name="Cubuk.dcad", position=[60, 0, 5], rotation=[0, 0, 60])["component"]["id"]]
        top = [30, 60 * math.sin(PI / 3), 5]
        js = [self.ok("add_joint", type="revolute", base_id=x, moving_id=y, point=q, axis=[0, 0, 1])["joint"]["id"] for x, y, q in
              [(c[0], c[1], [0, 0, 0]), (c[1], c[2], top), (c[0], c[3], [60, 0, 0]), (c[3], c[2], [90, top[1], 5])]]
        st = self.ok("get_state")
        self.check([x["degrees_of_freedom"] for x in st["components"]] == [0, 1, 1, 1], "dört çubukta hepsi 1 serbestlik")
        self.refused("döngüde doğrudan ayar", "set_joints", has="closed loop", values=[{"joint_id": js[0], "value": 10}])
        r = self.ok("motion_study", joint_id=js[0], travel=-40, steps=8)
        last = r["steps"][-1]
        self.check(r["completed"] and abs(last["joint_values"][str(js[0])] + 40) < 0.1 and abs(last["joint_values"][str(js[2])] + 40) < 0.5,
                   "kapalı döngü hareket etti: krank ve sarkaç birlikte %s" % last["joint_values"])
        mid = last["moved_components"][str(c[2])]
        self.vec(mid["position"], [60 * math.cos(math.radians(20)), 60 * math.sin(math.radians(20)), 10], 0.1, "biyelin yeri (paralelkenar)")
        self.check(abs(mid["rotation"][2]) < 0.1, "biyel hep paralel kalıyor")
        self.vec(self.comp(self.ok("get_state"), c[2])["position"], [30, top[1], 10], 1e-3, "etütten sonra eski yerinde")

    # ------------------------------------------------------------ teknik resim düzenleme

    def sheets(self):
        print("== Teknik resim: okuma ve düzenleme")
        self.part("Resim")
        self.block(w=100, h=60, d=20)
        self.refused("resimsiz düzenleme", "edit_drawing", has="no drawing", actions=[{"do": "auto_balloons"}])
        s = self.sk({"type": "circle", "center": [-30, 0], "radius": 5}, {"type": "circle", "center": [30, 0], "radius": 5}, offset=20)
        self.ok("extrude", sketch_id=s, depth=20, operation="cut", end="through")
        r = self.ok("edit_drawing", new_sheet=True, actions=[{"do": "standard_views"}, {"do": "auto_dimensions"}])
        self.check(len(r["actions"][0]["view_ids"]) == 4 and r["actions"][1]["overall"] == [100, 20, 60], "yeni sayfa, 4 görünüş, genel ölçüler %s" % r["actions"][1]["overall"])
        g = self.ok("get_drawing")["shown_sheet"]
        v = {x.get("orientation", x.get("side")): x for x in g["views"]}
        front, top, iso = v["front"]["id"], (v.get("down") or v.get("up"))["id"], v["iso"]["id"]
        values = sorted(x["value"] for x in g["annotations"] if x["type"] == "dimension")
        self.check(values[-1] == 100 and 10 in values, "ölçüler okunur: %s" % values)
        acts = [
            {"do": "add_section", "view_id": top, "from": [-60, 0, 0], "to": [60, 0, 0]},
            {"do": "add_detail", "view_id": top, "center": [30, 20, 0], "radius": 10, "factor": 2},
            {"do": "add_view", "orientation": "bottom", "scale": 0.5, "hidden_lines": "removed"},
            {"do": "add_auxiliary", "view_id": front, "from": [-50, 0, 0], "to": [50, 20, 0]},
            {"do": "dimension", "view_id": top, "kind": "horizontal", "from": [-30, 20, 0], "to": [30, 20, 0],
             "tolerance": {"type": "deviation", "upper": -0.02, "lower": -0.05}},
            {"do": "dimension", "view_id": top, "kind": "diameter", "center": [30, 20, 0], "radius": 5, "tolerance": {"type": "fit", "fit": "H7"}},
            {"do": "dimension", "view_id": front, "kind": "angle", "line1": [[-50, 0, 0], [50, 0, 0]], "line2": [[-50, 0, 0], [-50, 20, 0]]},
            {"do": "center_marks", "view_id": top},
            {"do": "centerline", "view_id": top, "from": [-50, 20, 0], "to": [50, 20, 0]},
            {"do": "note", "text": "Keskin kenarları kır\nGenel tolerans ISO 2768-m", "position": [30, 40]},
            {"do": "surface_finish", "ra": "3.2", "process": "machined", "view_id": top, "target": [50, 20, 20]},
            {"do": "datum", "label": "A", "view_id": front, "target": [0, 0, 0]},
            {"do": "gdt", "characteristic": "position", "tolerance_value": "0.1", "diameter_zone": True, "modifier": "MMC", "datums": ["A"],
             "view_id": top, "target": [-30, 20, 0]},
            {"do": "weld", "weld_type": "fillet", "weld_size": "4", "all_around": True, "view_id": front, "target": [50, 0, 0]},
            {"do": "balloon", "text": "1", "view_id": iso, "target": [0, 20, 0]},
            {"do": "revision", "text": "İlk yayın", "by": "Deneme"},
            {"do": "set_sheet", "title": "Plaka", "number": "P-001", "drawn_by": "Deneme", "parts_list": True},
        ]
        r = self.ok("edit_drawing", actions=acts, save_as="plaka resmi")
        self.check(r.get("status") == "done" and len(r["actions"]) == len(acts) and r.get("file") == "plaka resmi.pdf", "%d işlem tek seferde uygulandı ve PDF yazıldı" % len(acts))
        with open(os.path.join(self.work, "plaka resmi.pdf"), "rb") as f:
            self.check(f.read(5) == b"%PDF-", "PDF geçerli")
        self.shot("cizim", view="current")
        g = self.ok("get_drawing")["shown_sheet"]
        kinds = {x["type"] for x in g["annotations"]}
        self.check({"dimension", "note", "surface_finish", "datum", "gdt", "weld", "balloon", "center_mark", "centerline"} <= kinds, "bütün açıklama türleri: %s" % sorted(kinds))
        self.check({x["type"] for x in g["views"]} >= {"model", "projected", "section", "detail", "aux"}, "bütün görünüş türleri")
        self.check(g["revisions"][0]["description"] == "İlk yayın" and g["title_block"]["number"] == "P-001", "revizyon ve antet")
        dims = {x["kind"]: x for x in g["annotations"] if x["type"] == "dimension" and "tolerance" in x}
        ang = next(x for x in g["annotations"] if x.get("kind") == "angle")
        self.check(dims["horizontal"]["value"] == 60 and dims["diameter"]["tolerance"] == "fit" and abs(ang["value"] - 90) < 1e-3, "ölçüler: 60, Ø10 H7, 90°")
        svg = self.ok("edit_drawing", save_as="plaka resmi", format="svg")
        with open(os.path.join(self.work, svg["file"]), encoding="utf-8") as f:
            t = f.read()
        self.check("-0.02" in t.replace("−", "-").replace(",", ".") and "+-" not in t, "negatif üst sapma doğru yazılır")

        print("== Teknik resim: değiştirme, silme, hata")
        gdt = next(x for x in g["annotations"] if x["type"] == "gdt")["id"]
        r = self.ok("edit_drawing", actions=[
            {"do": "set_annotation", "id": gdt, "tolerance_value": "0.05", "datums": ["A", "B"]},
            {"do": "set_view", "view_id": front, "position": [100, 200]},
            {"do": "set_view", "view_id": next(x["id"] for x in g["views"] if x["type"] == "detail"), "factor": 3},
            {"do": "set_view", "view_id": next(x["id"] for x in g["views"] if x["type"] == "section"), "flip": True, "label": "B"},
            {"do": "add_break", "view_id": next(x["id"] for x in g["views"] if x.get("orientation") == "bottom"), "direction": "horizontal", "from": [-10, 0, 0], "to": [10, 0, 0]}])
        g2 = self.ok("get_drawing")["shown_sheet"]
        v2 = {x["id"]: x for x in g2["views"]}
        self.check(math.dist(v2[front]["position"], [100, 200]) < 0.01, "görünüş taşındı")
        self.near(v2[top]["position"][0], 100, 0.01, "alttaki izdüşüm görünüşü hizalı kaldı")
        self.check(next(x for x in g2["annotations"] if x["id"] == gdt)["datums"] == ["A", "B"], "tolerans çerçevesi değişti")
        self.check(any(x.get("breaks") == 1 for x in g2["views"]) and any(x.get("label") == "B" for x in g2["views"]) and any(x.get("factor") == 3 for x in g2["views"]), "kırık, kesit harfi ve detay büyütmesi")
        for label, has, act in [("olmayan görünüş", "no view", {"do": "center_marks", "view_id": 999}),
                                ("boyu olmayan ölçü", "no length", {"do": "dimension", "view_id": front, "kind": "horizontal", "from": [0, 0, 0], "to": [0, 5, 0]}),
                                ("sayfa dışı yerleşim", "on the sheet", {"do": "note", "text": "x", "position": [5000, 10]}),
                                ("hedefsiz tolerans", "target", {"do": "gdt", "characteristic": "flatness", "tolerance_value": "0.1"}),
                                ("geçersiz datum", "letters", {"do": "gdt", "characteristic": "flatness", "tolerance_value": "0.1", "datums": ["A;"], "view_id": front, "target": [0, 0, 0]})]:
            self.refused(label, "edit_drawing", has=has, actions=[{"do": "note", "text": "önce", "position": [20, 20]}, act])
        self.check(self.ok("get_drawing")["shown_sheet"] == g2, "hatalı isteklerde resim hiç değişmedi")
        n = len(g2["views"])
        self.ok("edit_drawing", actions=[{"do": "delete", "id": top}])
        g3 = self.ok("get_drawing")["shown_sheet"]
        self.check(len(g3["views"]) < n - 1 and all(x.get("parent_id") != top for x in g3["views"]), "görünüş, ona bağlı kesit ve detayla silindi")
        self.ok("undo")
        self.check(len(self.ok("get_drawing")["shown_sheet"]["views"]) == n, "geri al görünüşleri getirdi")
        r = self.ok("edit_drawing", new_sheet=True, actions=[{"do": "set_sheet", "size": "A4", "portrait": True, "projection": "third", "name": "İkinci"},
                                                            {"do": "add_view", "orientation": "front", "scale": 0.5}])
        vid = r["actions"][1]["view_id"]
        r = self.ok("edit_drawing", sheet=2, actions=[{"do": "add_projected", "view_id": vid, "side": "right"}, {"do": "add_projected", "view_id": vid, "side": "up"}])
        d = self.ok("get_drawing", sheet=2)
        sh = d["shown_sheet"]
        pos = {x.get("side", "front"): x["position"] for x in sh["views"]}
        self.check(len(d["sheets"]) == 2 and [sh["width"], sh["height"]] == [210, 297] and sh["projection"] == "third", "ikinci sayfa: dikey A4, 3. açı")
        self.check(abs(pos["right"][1] - pos["front"][1]) < 0.6 and pos["right"][0] > pos["front"][0] and pos["up"][1] > pos["front"][1], "izdüşümler hizalı: %s" % pos)
        self.ok("edit_drawing", sheet=2, actions=[{"do": "delete_sheet"}])
        self.check(len(self.ok("get_drawing")["sheets"]) == 1, "ikinci sayfa silindi")
        self.refused("son sayfayı silme", "edit_drawing", has="only sheet", actions=[{"do": "delete_sheet"}])
        for fmt in ["dxf", "ai"]:
            r = self.ok("edit_drawing", save_as="plaka resmi", format=fmt)
            self.check(r.get("bytes", 0) > 1000, "çizim %s" % fmt)
        for fmt, ext in [("drawing_file", "ddrw"), ("drawing_template", "ddrwt")]:
            r = self.ok("export_part", name="plaka", format=fmt, overwrite=True)
            self.check(r.get("file") == "plaka." + ext, "%s kaydedildi" % ext)
        self.ok("open_part", name="plaka.ddrw")
        self.check(len(self.ok("get_drawing")["sheets"]) == 1, "çizim dosyası sayfasıyla açıldı")

    # ------------------------------------------------------------ çıktılar

    def output(self):
        print("== Bütün dışa aktarma biçimleri")
        self.part("Cikti", material="Brass")
        self.block(w=20, h=20, d=10)
        for fmt in ["stl", "3mf", "amf", "step", "step_ap203", "step_ap242", "iges", "brep", "obj", "glb", "gltf", "html", "ply", "off", "fbx", "vrml",
                    "xaml", "ifc", "png", "jpg", "bmp", "tiff", "psd", "xml_report", "zip_package"]:
            r = self.ok("export_part", name="cikti_" + fmt, format=fmt)
            self.check(r.get("bytes", 0) > 60, "%s: %s bayt" % (fmt, r.get("bytes")))
        for ap, word in [("step_ap203", "CONFIG_CONTROL_DESIGN"), ("step_ap242", "AP242")]:
            with open(os.path.join(self.work, "cikti_%s.step" % ap), encoding="ascii", errors="replace") as f:
                self.check(word in f.read(3000), "%s şeması doğru" % ap)
        s = self.sk({"type": "circle", "center": [0, 0], "radius": 5})
        for fmt in ["sketch_dxf", "sketch_svg"]:
            r = self.ok("export_part", name="taslak", format=fmt, sketch_id=s)
            self.check(r.get("bytes", 0) > 60, "%s: %s bayt" % (fmt, r.get("bytes")))
        self.refused("taslaksız taslak çıktısı", "export_part", has="sketch_id", name="x", format="sketch_dxf")
        self.refused("resimsiz çizim dosyası", "export_part", has="no drawing", name="x", format="drawing_file")
        self.refused("parçada montaj şablonu", "export_part", has="assemblies", name="x", format="assembly_template")
        self.box(center=(50, 0), w=10, h=10, depth=10, op="new_body")
        for fmt in ["step_ap242", "brep", "ply", "ifc"]:
            r = self.ok("export_part", name="ayri_" + fmt, format=fmt, separate=True)
            self.check(len(r.get("files", [])) == 2, "gövdeler ayrı %s" % fmt)
        self.refused("ayrı XML raporu", "export_part", has="separate", name="x", format="xml_report", separate=True)
        self.ok("save_part", name="Cikti", overwrite=True)
        self.ok("new_assembly", name="Cikti montaj")
        self.ok("insert_component", name="Cikti.dcad")
        for fmt in ["step_ap242", "fbx", "xml_report", "zip_package", "assembly_template"]:
            r = self.ok("export_part", name="montaj_" + fmt, format=fmt)
            self.check(r.get("bytes", 0) > 60, "montaj %s: %s bayt" % (fmt, r.get("bytes")))
        self.refused("montajdan IGES", "export_part", has="Use step", name="x", format="iges")
        r = self.ok("open_assembly", name="montaj_assembly_template.dasmt")
        st = self.ok("get_state")
        self.check(st["document"] == "assembly" and st["assembly"]["file"] == "" and len(st["components"]) == 1 and "error" not in st["components"][0], "montaj şablonu adsız montaj olarak açıldı")

        print("== Gerçekçi görüntü")
        self.ok("open_part", name="Cikti")
        png(os.path.join(self.read_dir, "logo.png"))
        png(os.path.join(self.read_dir, "gokyuzu.png"), 256, 128)
        folder = next(x["folder"] for x in self.ok("list_files")["folders"] if x["folder"] != "work")
        view = self.shot("gercek_once", view="current")
        for name, args in [("studyo", {}), ("gunduz", {"environment": "day", "finish": "gloss", "azimuth": 40, "elevation": 20}),
                           ("gece", {"environment": "night", "glow": True}), ("gokyuzu", {"environment": "image", "image": "gokyuzu.png", "folder": folder})]:
            err, text, pics = self.pic("render", width=640, **args)
            self.check(not err and len(pics) == 1, "görüntü: %s %s" % (name, text if err else ""))
            self.save("render_" + name, pics)
        for env in ["studio", "day"]:
            lit = []
            for shadows in [True, False]:
                self.ok("render", width=256, environment=env, shadows=shadows, save_as="golge", overwrite=True)
                lit.append(brightness(os.path.join(self.work, "golge.png")))
            darker = sum(a < b - 20 for a, b in zip(*lit))
            lighter = sum(a > b + 20 for a, b in zip(*lit))
            self.check(darker > 200 and lighter < 5, "gölge zeminden koyu (%s: %d koyu, %d açık piksel)" % (env, darker, lighter))
        err, r, pics = self.pic("render", width=1600, save_as="kapak", view="top", decals=[
            {"image": "logo.png", "folder": folder, "point": [0, 10, 0], "normal": [0, 1, 0], "up": [0, 0, -1], "width": 12}])
        self.check(not err and r["size"] == [1600, 1200] and os.path.getsize(os.path.join(self.work, "kapak.png")) > 5000, "çıkartmalı 1600 × 1200 PNG kaydedildi")
        self.save("render_cikartma", pics)
        self.check(self.shot("gercek_sonra", view="current") == view, "kullanıcının görünümü değişmedi")
        self.refused("olmayan görüntü", "render", has="not in the folder", environment="image", image="yok.png", folder=folder)
        self.refused("klasör dışı görüntü", "render", has="plain file name", environment="image", image="..\\..\\x.png")
        with open(os.path.join(self.read_dir, "bozuk.png"), "wb") as f:
            f.write(b"bu bir resim degil")
        self.refused("bozuk görüntü", "render", has="not a usable picture", environment="image", image="bozuk.png", folder=folder)
        self.check(self.ok("get_state")["can_edit"], "görüntülerden sonra parça düzenlenebilir")
