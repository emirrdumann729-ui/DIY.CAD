"""mcp_test.py'nin kullandığı testler: gelişmiş parça komutları ve baştan sona robot kol montajı (OpenCASCADE)."""
import base64
import math
import os
import re

PI = math.pi


class Suite:
    GROUPS = ["bodies", "measuring", "parametric", "shapes", "pictures", "arm"]

    def __init__(self, mcp, work, check, shots, read_dir):
        self.m, self.work, self.check, self.shots, self.read_dir = mcp, work, check, shots, read_dir

    # ------------------------------------------------------------ yardımcılar

    def near(self, got, want, tol, label):
        good = isinstance(got, (int, float)) and abs(got - want) <= tol
        return self.check(good, "%s: %s (beklenen %.4f ±%g)" % (label, got, want, tol))

    def vec(self, got, want, tol, label):
        good = isinstance(got, list) and len(got) == 3 and all(abs(a - b) <= tol for a, b in zip(got, want))
        return self.check(good, "%s: %s (beklenen %s)" % (label, got, [round(v, 3) for v in want]))

    def ok(self, name, /, **args):
        return self.m.good(name, **args)

    def refused(self, label, name, /, *, has="", **args):
        err, text, _ = self.m.tool(name, **args)
        self.check(err and has.lower() in str(text).lower(), "%s reddedildi: %s" % (label, str(text)[:150]))

    def rev(self):
        return self.ok("get_state")["revision"]

    def box(self, plane="top", center=(0, 0), w=10.0, h=10.0, depth=10.0, op="add", **kw):
        sk = self.ok("create_sketch", plane=plane, entities=[{"type": "rectangle", "center": list(center), "width": w, "height": h}],
                     **({"offset": kw.pop("offset")} if "offset" in kw else {}))
        if "target_body_ids" in kw:      # taslak eklemek revision'ı artırır, gövde kimlikleri aynı kalır
            kw["revision"] = sk["revision"]
        return self.ok("extrude", sketch_id=sk["feature"]["id"], depth=depth, operation=op, **kw)

    def faces(self, **kw):
        g = self.ok("list_geometry", kind="faces", limit=300, **kw)
        return g["faces"], g["revision"]

    def edges(self, **kw):
        g = self.ok("list_geometry", kind="edges", limit=300, **kw)
        return g["edges"], g["revision"]

    def shot(self, name, **args):
        r = self.m.call("tools/call", {"name": "screenshot", "arguments": args})["result"]
        img = next((c for c in r["content"] if c["type"] == "image"), None)
        if self.check(img is not None, "görüntü: %s" % name):
            raw = base64.b64decode(img["data"])
            with open(os.path.join(self.shots, "%s.png" % name), "wb") as f:
                f.write(raw)
            return raw
        print("       ", r["content"])
        return b""

    # ------------------------------------------------------------ gövdeler

    def bodies(self):
        print("== Gövdeler: liste, hedef gövde, ad, malzeme, taşıma, birleştirme")
        self.ok("new_part", name="Govdeler", material="Aluminum 6061")
        a = self.box(w=40, h=40, depth=10)
        self.check(a.get("changed_body_ids") == [0], "ilk gövde eklendi: %s" % a.get("changed_body_ids"))
        self.box(center=(60, 0), w=20, h=20, depth=10, op="new_body")
        st = self.ok("get_state")
        self.check(len(st["bodies"]) == 2 and sorted(b["volume_mm3"] for b in st["bodies"]) == [4000, 16000], "get_state gövdeleri hacimleriyle listeler")
        big = next(b for b in st["bodies"] if b["volume_mm3"] == 16000)
        small = next(b for b in st["bodies"] if b["volume_mm3"] == 4000)
        self.vec(big["center_of_mass"], [0, 5, 0], 1e-3, "gövde merkezi")
        self.vec(small["min"], [50, 0, -10], 1e-2, "gövde kutusu")
        # Köprü iki gövdeye de değiyor (x 15..55); yalnız büyük gövdeye eklenir
        r = self.box(center=(35, 0), w=40, h=10, depth=10, target_body_ids=[big["id"]])
        self.check(len(r["bodies"]) == 2 and r.get("changed_body_ids") and len(r["changed_body_ids"]) == 1, "yalnız seçilen gövde değişti: %s" % r.get("changed_body_ids"))
        vols = sorted(b["volume_mm3"] for b in r["bodies"])
        self.near(vols[0], 4000, 0.01, "öbür gövde aynı")
        self.near(vols[1], 16000 + 35 * 10 * 10, 0.01, "hedef gövde büyüdü")
        chk = self.ok("check_interference")
        self.check(len(chk["overlaps"]) == 1, "parça içi çakışma bulundu")
        self.near(chk["overlaps"][0]["overlap_volume_mm3"], 5 * 10 * 10, 0.01, "çakışma hacmi")
        self.ok("undo")
        chk = self.ok("check_interference", gap=40)
        self.check(not chk["overlaps"] and len(chk["touching_or_within_gap"]) == 1, "geri alınca çakışma yok, boşluk listelendi")
        self.near(chk["touching_or_within_gap"][0]["distance"], 30, 1e-4, "gövdeler arası boşluk")
        self.refused("eski revision ile hedef gövde", "set_body", has="get_state", body_id=0, revision=1, name="x")
        # Hedefsiz kesme ile hedefli kesme
        st = self.ok("get_state")
        big = next(b for b in st["bodies"] if b["volume_mm3"] == 16000)
        small = next(b for b in st["bodies"] if b["volume_mm3"] == 4000)
        sk = self.ok("create_sketch", plane="top", offset=10, entities=[{"type": "rectangle", "center": [35, 0], "width": 100, "height": 4}])
        st = self.ok("get_state")
        r = self.ok("extrude", sketch_id=sk["feature"]["id"], depth=5, operation="cut", target_body_ids=[small["id"]], revision=st["revision"])
        self.near(r["volume_change_mm3"], -20 * 4 * 5, 0.01, "kesme yalnız küçük gövdede")
        self.ok("undo")
        self.ok("undo")
        # Ad ve malzeme
        st = self.ok("get_state")
        big = next(b for b in st["bodies"] if b["volume_mm3"] == 16000)
        r = self.ok("set_body", body_id=big["id"], revision=st["revision"], name="Taban plakası", material="PLA")
        want = 16000 * 1.24 / 1000 + 4000 * 2.7 / 1000
        self.near(r["part_mass_g"], want, 1e-3, "kütle gövde malzemelerine göre")
        st = self.ok("get_state")
        big = next(b for b in st["bodies"] if b["volume_mm3"] == 16000)
        self.check(big["name"] == "Taban plakası" and big["material"] == "PLA", "gövde adı ve malzemesi saklandı")
        cx = (16000 * 1.24 * 0 + 4000 * 2.7 * 60) / (16000 * 1.24 + 4000 * 2.7)
        self.vec(st["model"]["center_of_mass"], [cx, 5, 0], 1e-3, "ağırlık merkezi malzemelere göre")
        bom = self.ok("bill_of_materials")
        self.check([x["material"] for x in bom["rows"]].count("PLA") == 1 and abs(bom["total_mass_g"] - want) < 1e-3, "parça listesi gövdeleri gösterir")
        # Serbest eksen etrafında döndürme: (60, 5, 0) merkezli gövde, (50, 0, 0)'dan geçen Z ekseninde 90°
        small = next(b for b in st["bodies"] if b["volume_mm3"] == 4000)
        r = self.ok("move_body", body_id=small["id"], revision=st["revision"], angle=90, axis_point=[50, 0, 0], axis_direction=[0, 0, 1], translate=[0, 0, 7])
        st = self.ok("get_state")
        moved = next(b for b in st["bodies"] if b["volume_mm3"] == 4000)
        self.vec(moved["center_of_mass"], [50 - 5, 0 + 10, 7], 1e-3, "gövde serbest eksende döndü ve kaydı")
        named = next(b for b in st["bodies"] if b["volume_mm3"] == 16000)
        self.check(named["name"] == "Taban plakası", "değişiklikten sonra gövde adı korunur")
        self.ok("undo")
        # Boolean
        for op, want_v in [("add", 16000 + 1000), ("subtract", 16000 - 1000), ("intersect", 1000)]:
            self.ok("new_part", name="Boolean")
            self.box(w=40, h=40, depth=10)
            self.box(center=(0, 0), w=10, h=10, depth=20, op="new_body")
            st = self.ok("get_state")
            main = next(b for b in st["bodies"] if b["volume_mm3"] == 16000)
            tool = next(b for b in st["bodies"] if b["volume_mm3"] == 2000)
            r = self.ok("combine_bodies", operation=op, body_ids=[main["id"], tool["id"]], revision=st["revision"])
            self.near(r["volume_mm3"], want_v, 0.01, "boolean %s" % op)
        # Bölme ve aynı adlı yüzler
        self.ok("new_part", name="Bolme")
        self.box(w=40, h=20, depth=10)
        r = self.ok("split_body", plane="right", offset=5)
        self.check(sorted(b["volume_mm3"] for b in r["bodies"]) == [3000, 5000], "bölme: %s" % [b["volume_mm3"] for b in r["bodies"]])
        st = self.ok("get_state")
        left = next(b for b in st["bodies"] if b["volume_mm3"] == 5000)
        self.ok("set_body", body_id=left["id"], revision=st["revision"], name="Sol")
        st = self.ok("get_state")
        self.check({b["name"] for b in st["bodies"] if b["volume_mm3"] == 5000} == {"Sol"} and sum(b["name"] == "Sol" for b in st["bodies"]) == 1, "ortak yüz adına rağmen doğru gövde adlandırıldı")
        left = next(b for b in st["bodies"] if b["name"] == "Sol")
        self.ok("move_body", body_id=left["id"], revision=st["revision"], translate=[-10, 0, 0])
        st = self.ok("get_state")
        left = next(b for b in st["bodies"] if b["volume_mm3"] == 5000)
        self.near(left["max"][0], -5, 1e-2, "doğru yarım taşındı")
        r = self.ok("export_part", name="bolunmus", format="stl", separate=True)
        files = [f["file"] for f in r["files"]]
        self.check(len(files) == 2 and "bolunmus - Sol.stl" in files and all(os.path.getsize(os.path.join(self.work, f)) > 600 for f in files), "gövdeler ayrı STL: %s" % files)
        self.refused("aynı adla ayrı dışa aktarma", "export_part", has="already exists", name="bolunmus", format="stl", separate=True)
        for fmt in ["step", "3mf", "obj"]:
            r = self.ok("export_part", name="bolunmus", format=fmt, separate=True)
            self.check(len(r.get("files", [])) == 2, "gövdeler ayrı %s" % fmt)
        r = self.ok("export_part", name="yalniz sol", format="step", body_ids=[left["id"]], revision=st["revision"])
        self.check(len(r.get("files", [])) == 1, "tek gövde STEP")
        self.ok("new_part", name="Geri alinan")
        r = self.ok("import_model", name="yalniz sol.step")
        self.near(r["volume_mm3"], 5000, 0.01, "STEP içe aktarma")
        r = self.ok("import_model", name="bolunmus - Sol.stl", position=[0, 50, 0])
        self.near(r["volume_mm3"], 10000, 0.5, "STL içe aktarma")

    # ------------------------------------------------------------ ölçme

    def measuring(self):
        print("== Ölçme")
        r = self.ok("measure", **{"from": {"type": "point", "point": [0, 0, 0]}, "to": {"type": "point", "point": [3, 4, 12]}})
        self.near(r["distance"], 13, 1e-4, "iki nokta")
        self.ok("new_part", name="Olcme")
        self.ok("create_sketch", plane="top", entities=[
            {"type": "rectangle", "center": [0, 0], "width": 80, "height": 40},
            {"type": "circle", "center": [-25, 0], "radius": 5}, {"type": "circle", "center": [25, 10], "radius": 4}])
        sid = self.ok("get_state")["features"][-1]["id"]
        self.ok("extrude", sketch_id=sid, depth=12)
        f, rev = self.faces()
        top = next(x for x in f if x.get("normal") == [0, 1, 0])
        bottom = next(x for x in f if x.get("normal") == [0, -1, 0])
        side = next(x for x in f if x.get("normal") == [1, 0, 0])
        h5 = next(x for x in f if x.get("radius") == 5)
        h4 = next(x for x in f if x.get("radius") == 4)

        def face(x):
            return {"type": "face", "id": x["id"]}
        r = self.ok("measure", revision=rev, **{"from": face(top), "to": face(bottom)})
        self.near(r["distance"], 12, 1e-4, "kalınlık")
        self.near(r["angle"], 0, 1e-3, "paralel yüzler")
        r = self.ok("measure", revision=rev, **{"from": face(top), "to": face(side)})
        self.near(r["angle"], 90, 1e-3, "dik yüzler")
        r = self.ok("measure", revision=rev, **{"from": face(h5), "to": face(h4)})
        self.near(r["distance_between_axes"], math.hypot(50, 10), 1e-3, "delik eksenleri arası")
        self.near(r["distance"], math.hypot(50, 10) - 9, 1e-3, "delikler arası en kısa mesafe")
        r = self.ok("measure", revision=rev, **{"from": face(h5), "to": face(top)})
        self.near(r["angle"], 90, 1e-3, "eksen ile düzlem arası açı")
        e, rev = self.edges()
        c5 = next(x for x in e if x.get("radius") == 5)
        c4 = next(x for x in e if x.get("radius") == 4)
        r = self.ok("measure", revision=rev, **{"from": {"type": "edge", "id": c5["id"]}, "to": {"type": "edge", "id": c4["id"]}})
        dy = abs(c5["center"][1] - c4["center"][1])
        self.near(r["distance_between_centers"], math.sqrt(2600 + dy * dy), 1e-3, "daire merkezleri arası")
        straight = [x for x in e if x["type"] == "line"]
        for x in straight[:4]:
            r = self.ok("measure", revision=rev, **{"from": {"type": "edge", "id": x["id"]}, "to": {"type": "point", "point": x["middle"]}})
            self.near(r["distance"], 0, 1e-4, "kenar %d kimliği çekirdekte aynı kenar" % x["id"])
        self.refused("olmayan yüz", "measure", has="no face", **{"from": {"type": "face", "id": 999}, "to": {"type": "point", "point": [0, 0, 0]}})
        self.refused("parçada bileşen", "measure", has="assemblies", **{"from": {"type": "component", "component_id": 1}, "to": {"type": "point", "point": [0, 0, 0]}})

    # ------------------------------------------------------------ düzlem, eksen, denklem, taslak

    def parametric(self):
        print("== Düzlemler, eksenler, döndürme, taslak taşıma")
        self.ok("new_part", name="Duzlem")
        pl = self.ok("create_plane", type="angle", base="top", about="x", angle=30)
        n = pl["feature"]["plane"]["normal"]
        self.vec(n, [0, math.cos(math.radians(30)), math.sin(math.radians(30))], 1e-3, "30° eğik düzlem")
        off = self.ok("create_plane", type="offset", base_plane_id=pl["feature"]["id"], offset=20)
        self.vec(off["feature"]["plane"]["origin"], [20 * v for v in n], 1e-3, "eğik düzlemden 20 mm ofset")
        free = self.ok("create_plane", type="origin_normal", origin=[10, 20, 30], normal=[1, 1, 0], x_axis=[0, 0, 1])
        self.vec(free["feature"]["plane"]["origin"], [10, 20, 30], 1e-3, "serbest düzlem orijini")
        self.vec(free["feature"]["plane"]["x_axis"], [0, 0, 1], 1e-3, "serbest düzlem x ekseni")
        self.ok("create_plane", type="3_points", points=[[0, 0, 0], [10, 0, 0], [0, 0, 10]])
        self.refused("tek doğrudaki üç nokta", "create_plane", has="one line", type="3_points", points=[[0, 0, 0], [1, 0, 0], [2, 0, 0]])
        sk = self.ok("create_sketch", plane_id=free["feature"]["id"], entities=[{"type": "rectangle", "center": [0, 0], "width": 10, "height": 6, "rotation": 25}])
        self.check(sk["feature"].get("plane_id") == free["feature"]["id"], "taslak serbest düzleme bağlı")
        r = self.ok("extrude", sketch_id=sk["feature"]["id"], depth=8)
        self.near(r["volume_mm3"], 480, 0.01, "eğik düzlemde döndürülmüş dikdörtgenden katı")
        k = 4 / math.sqrt(2)
        self.vec(self.ok("get_state")["model"]["center_of_mass"], [10 + k, 20 + k, 30], 1e-2, "katının yeri")
        self.refused("sonraki düzleme taşıma", "move_sketch", has="after", sketch_id=sk["feature"]["id"],
                     plane_id=self.ok("create_plane", type="offset", base="front", offset=3)["feature"]["id"])
        r = self.ok("move_sketch", sketch_id=sk["feature"]["id"], plane="front", offset=-15, translate=[40, 5], rotate=20)
        self.vec(self.ok("get_state")["model"]["center_of_mass"], [40, 5, -15 + 4], 1e-2, "taslak başka düzleme taşındı, katı peşinden geldi")
        self.near(r["volume_mm3"], 480, 0.01, "taşınca hacim aynı")
        # Serbest eksende çoğaltma ve serbest düzlemde aynalama
        self.ok("new_part", name="Cogaltma")
        self.ok("create_sketch", plane="top", entities=[{"type": "rectangle", "center": [0, 0], "width": 200, "height": 200}])
        base = self.ok("get_state")["features"][-1]["id"]
        self.ok("extrude", sketch_id=base, depth=5)
        sk = self.ok("create_sketch", plane="top", offset=5, entities=[{"type": "circle", "center": [50, 0], "radius": 4}])
        pin = self.ok("extrude", sketch_id=sk["feature"]["id"], depth=10)["feature"]["id"]
        one = PI * 16 * 10
        r = self.ok("circular_pattern", feature_ids=[pin], count=4, axis_point=[30, 0, 20], axis_direction=[0, 1, 0])
        self.near(r["volume_change_mm3"], 3 * one, 0.5, "orijinden geçmeyen eksende dairesel çoğaltma")
        # Merkez (30, 20), pim (50, 0): 90° dönüşlerden biri (10, 40)'a düşer
        f, _ = self.faces()
        tops = [x["center"] for x in f if x.get("radius") == 4 and "center" in x]
        self.check(any(abs(c[0] - 10) < 0.01 and abs(c[2] - 40) < 0.01 for c in tops), "kopya doğru yerde")
        self.ok("undo")
        ax = self.ok("create_axis", type="2_points", point=[0, 0, 0], point2=[-1, 0, 1])
        r = self.ok("linear_pattern", feature_ids=[pin], axis_id=ax["feature"]["id"], spacing=20, count=3)
        self.near(r["volume_change_mm3"], 2 * one, 0.5, "çapraz eksende doğrusal çoğaltma")
        self.ok("undo")
        pm = self.ok("create_plane", type="origin_normal", origin=[20, 0, 0], normal=[1, 0, 0])
        r = self.ok("mirror", feature_ids=[pin], plane_id=pm["feature"]["id"])
        f, _ = self.faces()
        self.check(any(x.get("radius") == 4 and abs(x["center"][0] + 10) < 0.01 for x in f if "center" in x), "x = 20 düzleminde aynalama x = -10'a düşer")

        print("== Değişkenler, denklemler, taslak ölçüleri")
        self.ok("new_part", name="Denklem")
        self.ok("set_variable", name="width", value=40)
        self.ok("set_variable", name="thick", equation="width / 8")
        sk = self.ok("create_sketch", plane="front", entities=[{"type": "rectangle", "center": [0, 0], "width": 30, "height": 20}, {"type": "circle", "center": [0, 0], "radius": 4}])
        sid = sk["feature"]["id"]
        ext = self.ok("extrude", sketch_id=sid, depth=3)["feature"]["id"]
        r = self.ok("set_equation", feature_id=ext, value="depth", equation="thick * 2")
        self.check(r["feature"]["depth"] == 10 and r["feature"]["depth_equation"] == "thick * 2", "derinlik denkleme bağlandı")
        g = self.ok("get_sketch", sketch_id=sid)
        lines = [e for e in g["entities"] if e["type"] == "line"]
        circ = next(e for e in g["entities"] if e["type"] == "circle")
        at = {p["id"]: p["at"] for p in g["points"]}

        def is_h(e):
            a, b = [at[i] for i in e["point_ids"]]
            return abs(a[1] - b[1]) < 1e-6
        bottom = next(e for e in lines if is_h(e))
        side = next(e for e in lines if not is_h(e))
        r = self.ok("edit_constraints", sketch_id=sid, add=[
            {"type": "distance", "entity_ids": [bottom["id"]], "equation": "width"},
            {"type": "distance", "entity_ids": [side["id"]], "value": 24},
            {"type": "diameter", "entity_ids": [circ["id"]], "value": 10}])
        self.check(len(r.get("added_constraint_ids", [])) == 3, "üç ölçü eklendi")
        self.near(r["volume_mm3"], (40 * 24 - PI * 25) * 10, 0.5, "ölçüler ve denklem katıya yansıdı")
        self.ok("set_variable", name="width", value=80)
        self.near(self.ok("get_state")["model"]["volume_mm3"], (80 * 24 - PI * 25) * 20, 1, "değişken değişince genişlik ve kalınlık birlikte değişti")
        self.refused("denkleme bağlı değeri elle değiştirme", "edit_feature", has="equation", feature_id=ext, depth=5)
        self.refused("ölçülü taslağı yeniden çizme", "update_sketch", has="dimensions", sketch_id=sid, entities=[{"type": "circle", "center": [0, 0], "radius": 3}])
        dim = r["added_constraint_ids"][1]
        self.ok("edit_constraints", sketch_id=sid, set=[{"id": dim, "value": 30}])
        self.near(self.ok("get_state")["model"]["volume_mm3"], (80 * 30 - PI * 25) * 20, 1, "var olan ölçü değişti")
        self.refused("fazla ölçü", "edit_constraints", has="over-define", sketch_id=sid, add=[{"type": "vdistance", "entity_ids": [side["id"]], "value": 11}])
        self.refused("uyumsuz ilişki", "edit_constraints", sketch_id=sid, add=[{"type": "parallel", "entity_ids": [bottom["id"], side["id"]]}])
        self.refused("yanlış öğe türü", "edit_constraints", has="needs", sketch_id=sid, add=[{"type": "radius", "entity_ids": [bottom["id"]]}])
        self.refused("tehlikeli denklem", "set_equation", has="unknown name", feature_id=ext, value="depth", equation="OS.execute('calc')")
        self.refused("kendini kullanan değişken", "set_variable", name="width", equation="width + 1")
        self.refused("döngüsel değişken", "set_variable", has="undone", name="width", equation="thick * 2")
        self.check(self.ok("get_state")["variables"] == [
            {"name": "width", "equation": "80", "value": 80}, {"name": "thick", "equation": "width / 8", "value": 10}], "reddedilen değişiklikler iz bırakmadı")
        r = self.ok("set_equation", feature_id=ext, value="depth", equation="")
        self.check("depth_equation" not in r["feature"], "denklem kaldırıldı")
        # Teğet ve eşit ilişkileri
        sk = self.ok("create_sketch", plane="top", entities=[
            {"type": "line", "start": [100, 0], "end": [140, 0]}, {"type": "circle", "center": [120, 9], "radius": 6}, {"type": "circle", "center": [150, 20], "radius": 3}])
        g = self.ok("get_sketch", sketch_id=sk["feature"]["id"])
        ln = next(e for e in g["entities"] if e["type"] == "line")
        c1, c2 = [e for e in g["entities"] if e["type"] == "circle"]
        self.ok("edit_constraints", sketch_id=sk["feature"]["id"], add=[
            {"type": "horizontal", "entity_ids": [ln["id"]]}, {"type": "tangent", "entity_ids": [ln["id"], c1["id"]]},
            {"type": "equal", "entity_ids": [c1["id"], c2["id"]]}])
        g = self.ok("get_sketch", sketch_id=sk["feature"]["id"])
        at = {p["id"]: p["at"] for p in g["points"]}
        c1, c2 = [e for e in g["entities"] if e["type"] == "circle"]
        ln = next(e for e in g["entities"] if e["type"] == "line")
        gap = abs(at[c1["center_id"]][1] - at[ln["point_ids"][0]][1])
        self.check(abs(gap - c1["radius"]) < 1e-3 and abs(c1["radius"] - c2["radius"]) < 1e-3, "teğet ve eşit ilişkileri sağlandı")

    # ------------------------------------------------------------ süpürme, loft, diş...

    def shapes(self):
        print("== Süpürme, loft, helis, dış diş")
        self.ok("new_part", name="Boru")
        path = self.ok("create_sketch", plane="front", entities=[{"type": "path", "start": [0, 0], "closed": False, "segments": [
            {"type": "line", "to": [0, 40]}, {"type": "arc", "to": [20, 60], "center": [20, 40], "clockwise": True}, {"type": "line", "to": [60, 60]}]}])
        prof = self.ok("create_sketch", plane="top", entities=[{"type": "circle", "center": [0, 0], "radius": 5}, {"type": "circle", "center": [0, 0], "radius": 3}])
        r = self.ok("sweep", profile_sketch_id=prof["feature"]["id"], path_id=path["feature"]["id"])
        self.near(r["volume_mm3"], PI * 16 * (40 + 10 * PI + 40), 2, "kavisli boru (Pappus)")
        self.shot("boru_kesit", view="front", section={"plane": "front"})
        self.ok("new_part", name="3B yol")
        p3 = self.ok("create_path", points=[[0, 0, 0], [0, 50, 0], [40, 50, 0], [40, 50, 30]], corner_radius=12)
        prof = self.ok("create_sketch", plane="top", entities=[{"type": "circle", "center": [0, 0], "radius": 2}])
        r = self.ok("sweep", profile_sketch_id=prof["feature"]["id"], path_id=p3["feature"]["id"])
        length = 120 - 2 * (24 - 6 * PI)
        self.near(r["volume_mm3"], PI * 4 * length, PI * 4 * length * 0.01, "3B yolda kablo kanalı")
        self.refused("sığmayan köşe", "create_path", has="too large", points=[[0, 0, 0], [0, 10, 0], [10, 10, 0]], corner_radius=20)
        self.ok("new_part", name="Yay")
        hx = self.ok("create_helix", plane="top", radius=10, pitch=6, turns=4)
        self.vec([abs(v) for v in hx["axis_direction"]], [0, 1, 0], 1e-3, "helis ekseni")
        pl = self.ok("create_plane", type="origin_normal", origin=hx["start_point"], normal=hx["curve_direction_at_start"], x_axis=hx["radial_direction"])
        prof = self.ok("create_sketch", plane_id=pl["feature"]["id"], entities=[{"type": "circle", "center": [0, 0], "radius": 1.5}])
        r = self.ok("sweep", profile_sketch_id=prof["feature"]["id"], path_id=hx["feature"]["id"])
        wire = 4 * math.hypot(2 * PI * 10, 6)
        self.near(r["volume_mm3"], PI * 2.25 * wire, PI * 2.25 * wire * 0.01, "yay")
        self.shot("yay")
        self.ok("new_part", name="Loft")
        a = self.ok("create_sketch", plane="top", entities=[{"type": "circle", "center": [0, 0], "radius": 20}])
        b = self.ok("create_sketch", plane="top", offset=30, entities=[{"type": "circle", "center": [0, 0], "radius": 10}])
        r = self.ok("loft", sketch_ids=[a["feature"]["id"], b["feature"]["id"]])
        self.near(r["volume_mm3"], PI * 30 / 3 * (400 + 200 + 100), 30, "loft (kesik koni)")
        self.ok("new_part", name="Civata")
        sk = self.ok("create_sketch", plane="top", entities=[{"type": "circle", "center": [0, 0], "radius": 5}])
        self.ok("extrude", sketch_id=sk["feature"]["id"], depth=30)
        f, rev = self.faces()
        cyl = next(x for x in f if x["type"] == "cylinder")
        before = PI * 25 * 30
        r = self.ok("external_thread", face_id=cyl["id"], revision=rev, pitch=1.5, length=15)
        depth = 1.5 * 0.5413
        groove = (1.5 * 7 / 8 + 1.5 / 4) / 2 * depth          # diş boşluğunun kesiti
        turns = 15 / 1.5
        est = groove * 2 * PI * (5 - depth / 2) * turns
        self.check(r.get("thread", {}).get("major_diameter") == 10 and abs(-r["volume_change_mm3"] - est) < est * 0.12,
                   "M10x1.5 dış diş: %.1f mm³ kesildi (yaklaşık %.1f)" % (-r["volume_change_mm3"], est))
        self.near(r["volume_mm3"], before + r["volume_change_mm3"], 0.5, "hacim tutarlı")
        self.shot("dis", view="front", zoom_to=[0])
        f, rev = self.faces()
        self.refused("düz yüze diş", "external_thread", has="cylindrical", face_id=next(x for x in f if x["type"] == "plane")["id"], revision=rev, pitch=1, length=5)

        print("== Değişken yuvarlatma, asimetrik pah, kalıp açısı, kaburga")
        self.ok("new_part", name="Kenar")
        self.box(w=60, h=40, depth=20)
        e, rev = self.edges()
        long_top = next(x for x in e if abs(x["length"] - 60) < 1e-3 and abs(x["middle"][1] - 20) < 1e-3)
        r = self.ok("chamfer", edge_ids=[long_top["id"]], revision=rev, distance=4, distance2=2)
        self.near(r["volume_change_mm3"], -4 * 2 / 2 * 60, 0.01, "4 x 2 mm asimetrik pah")
        self.ok("undo")
        e, rev = self.edges()
        long_top = next(x for x in e if abs(x["length"] - 60) < 1e-3 and abs(x["middle"][1] - 20) < 1e-3)
        r = self.ok("chamfer", edge_ids=[long_top["id"]], revision=rev, distance=3, angle=30)
        self.near(r["volume_change_mm3"], -3 * 3 * math.tan(math.radians(30)) / 2 * 60, 0.01, "30° açılı pah")
        self.ok("undo")
        e, rev = self.edges()
        long_top = next(x for x in e if abs(x["length"] - 60) < 1e-3 and abs(x["middle"][1] - 20) < 1e-3)
        r = self.ok("fillet", edge_ids=[long_top["id"]], revision=rev, radius=2, end_radius=8)
        full = [(1 - PI / 4) * rr * rr * 60 for rr in (2, 8)]
        self.check(full[0] < -r["volume_change_mm3"] < full[1], "değişken yuvarlatma R2 → R8: %.1f (%.1f ile %.1f arası)" % (-r["volume_change_mm3"], full[0], full[1]))
        self.ok("edit_feature", feature_id=r["feature"]["id"], end_radius=4)
        self.ok("undo")
        self.ok("undo")
        f, rev = self.faces()
        sides = [x["id"] for x in f if x.get("normal") in ([1, 0, 0], [-1, 0, 0])]
        base = next(x for x in f if x.get("normal") == [0, -1, 0])
        r = self.ok("draft", face_ids=sides, neutral_face_id=base["id"], angle=5, revision=rev)
        lost = 2 * 0.5 * 20 * 20 * math.tan(math.radians(5)) * 40
        self.near(abs(r["volume_change_mm3"]), lost, 0.5, "5° kalıp açısı")
        self.ok("new_part", name="Kaburga")
        sk = self.ok("create_sketch", plane="front", entities=[{"type": "path", "start": [0, 0], "segments": [
            {"type": "line", "to": [50, 0]}, {"type": "line", "to": [50, 5]}, {"type": "line", "to": [5, 5]}, {"type": "line", "to": [5, 50]}, {"type": "line", "to": [0, 50]}]}])
        self.ok("extrude", sketch_id=sk["feature"]["id"], depth=40, end="midplane")
        line = self.ok("create_sketch", plane="front", entities=[{"type": "line", "start": [5, 35], "end": [35, 5]}])
        r = self.ok("rib", sketch_id=line["feature"]["id"], thickness=4)
        self.near(r["volume_change_mm3"], 30 * 30 / 2 * 4, 1, "kaburga")
        r = self.ok("extrude", sketch_id=sk["feature"]["id"], depth=3, operation="new_body", draft_angle=2)
        self.check(r["volume_change_mm3"] > 0, "açılı ekstrüzyon")

    # ------------------------------------------------------------ görüntü, klasörler

    def pictures(self):
        print("== Görüntü: kesit, vurgulama, yakınlaştırma; kullanıcının görünümü değişmez")
        self.ok("new_part", name="Goruntu", material="Brass")
        self.box(w=40, h=40, depth=20)
        f, rev = self.faces()
        top = next(x for x in f if x.get("normal") == [0, 1, 0])
        self.ok("shell", thickness=3, open_face_ids=[top["id"]], revision=rev)
        self.box(center=(50, 0), w=10, h=10, depth=30, op="new_body")
        a = self.shot("kullanici_once", view="current")
        self.shot("kesit", section={"plane": "front"})
        self.shot("kesit_ters", section={"plane": "front", "flip": True}, azimuth=200, elevation=30)
        st = self.ok("get_state")
        tall = next(b for b in st["bodies"] if b["volume_mm3"] == 3000)
        self.shot("vurgulu", highlight=[tall["id"]])
        self.shot("tek_govde", show_only=[tall["id"]])
        self.shot("yakin", center=[0, 20, 0], size=10)
        b = self.shot("kullanici_sonra", view="current")
        self.check(a == b, "görüntüler kullanıcının görünümünü değiştirmedi")
        self.refused("olmayan gövdeyi vurgulama", "screenshot", has="no body", highlight=[99])

        print("== Okuma izni verilen klasör (yalnız kullanıcı ekler)")
        with open(os.path.join(self.work, "plaka.dcad"), "rb") as fh:
            data = fh.read()
        with open(os.path.join(self.read_dir, "hazir parca.dcad"), "wb") as fh:
            fh.write(data)
        os.makedirs(os.path.join(self.read_dir, "alt"), exist_ok=True)
        with open(os.path.join(self.read_dir, "alt", "gizli.dcad"), "wb") as fh:
            fh.write(data)
        folders = {x["folder"]: x for x in self.ok("list_files")["folders"]}
        name = next((k for k in folders if k != "work"), "")
        self.check(name != "" and not folders[name]["can_write"] and [x["name"] for x in folders[name]["files"]] == ["hazir parca.dcad"],
                   "ek klasör listelenir, yazılamaz, alt klasörü görünmez")
        r = self.ok("open_part", name="hazir parca", folder=name)
        self.check(r.get("status") == "done", "ek klasörden parça açılır")
        r = self.ok("save_part", name="hazir kopya")
        with open(os.path.join(self.read_dir, "hazir parca.dcad"), "rb") as fh:
            same = fh.read() == data
        self.check(r.get("status") == "saved as a copy" and same and not os.path.exists(os.path.join(self.read_dir, "hazir kopya.dcad")), "kaydetme yalnız çalışma klasörüne, asıl dosya değişmedi")
        for bad in ["alt/gizli", "alt\\gizli", "..\\work\\plaka", "gizli"]:
            self.refused("ek klasörde %r" % bad, "open_part", name=bad, folder=name)
        for bad in ["..", "C:\\", "alt", "Work", self.read_dir]:
            self.refused("klasör adı %r" % bad[-20:], "open_part", has="unknown folder", name="plaka", folder=bad)

    # ------------------------------------------------------------ robot kol

    def arm_part(self, name, length, width, thick, color):
        """Pivot (0, 0, 0)'da ve (length, 0, 0)'da; kol XY düzleminde, kalınlık +Z yönünde"""
        self.ok("new_part", name=name, material=color)
        sk = self.ok("create_sketch", plane="front", entities=[
            {"type": "slot", "start": [0, 0], "end": [length, 0], "width": width},
            {"type": "circle", "center": [0, 0], "radius": 4}, {"type": "circle", "center": [length, 0], "radius": 4}])
        r = self.ok("extrude", sketch_id=sk["feature"]["id"], depth=thick)
        want = (length * width + PI * width * width / 4 - 2 * PI * 16) * thick
        self.near(r["volume_mm3"], want, 1, "%s hacmi" % name)
        self.ok("save_part", name=name, overwrite=True)
        return want

    def comp(self, st, cid):
        return next(c for c in st["components"] if c["id"] == cid)

    def arm(self):
        print("== ROBOT KOL: parçalar")
        self.ok("new_part", name="Taban", material="Aluminum 6061")
        sk = self.ok("create_sketch", plane="top", entities=[{"type": "circle", "center": [0, 0], "radius": 50}])
        self.ok("extrude", sketch_id=sk["feature"]["id"], depth=10)
        sk = self.ok("create_sketch", plane="top", offset=10, entities=[{"type": "circle", "center": [0, 0], "radius": 20}])
        self.ok("extrude", sketch_id=sk["feature"]["id"], depth=20)
        self.ok("save_part", name="Taban", overwrite=True)
        self.ok("new_part", name="Govde", material="PLA")
        # Omuz pivotu (0, 40, 15): kol bu gövdenin önünde (z = 15'ten başlar)
        sk = self.ok("create_sketch", plane="front", entities=[{"type": "rectangle", "center": [0, 20], "width": 30, "height": 40}, {"type": "circle", "center": [0, 40], "radius": 15}])
        self.ok("extrude", sketch_id=sk["feature"]["id"], depth=15) if "warning" not in sk else None
        st = self.ok("get_state")
        if not st["model"]:
            print("       ", sk)
        self.ok("save_part", name="Govde", overwrite=True)
        v1 = self.arm_part("Kol1", 100, 24, 8, "PETG")
        v2 = self.arm_part("Kol2", 80, 20, 8, "PETG")
        self.arm_part("Uc", 30, 16, 8, "ABS")
        self.check(v1 > v2, "kol parçaları kaydedildi")

        print("== ROBOT KOL: montaj ve mafsallar")
        self.refused("montaj yokken bileşen", "insert_component", has="no assembly", name="Taban")
        self.ok("new_assembly", name="Robot Kol")
        self.refused("montajda parça komutu", "extrude", has="assembly is open", sketch_id=1, depth=1)
        base = self.ok("insert_component", name="Taban.dcad")["component"]
        self.check(base["fixed"], "ilk bileşen sabit")
        body = self.ok("insert_component", name="Govde.dcad", position=[0, 30, 0])["component"]
        a1 = self.ok("insert_component", name="Kol1.dcad", position=[0, 70, 15])["component"]
        a2 = self.ok("insert_component", name="Kol2.dcad", position=[100, 70, 23], label="Önkol")["component"]
        tip = self.ok("insert_component", name="Uc.dcad", position=[180, 70, 31])["component"]
        self.check(a2["name"].startswith("Önkol"), "bileşene ad verildi")
        self.refused("olmayan dosya", "insert_component", has="not in the folder", name="yok.dcad")
        self.refused("klasör dışı dosya", "insert_component", has="plain file name", name="..\\..\\x.dcad")
        j0 = self.ok("add_joint", type="revolute", base_id=base["id"], moving_id=body["id"], point=[0, 30, 0], axis=[0, 1, 0], name="Taban dönüşü")["joint"]
        j1 = self.ok("add_joint", type="revolute", base_id=body["id"], moving_id=a1["id"], point=[0, 70, 15], axis=[0, 0, 1], min=-20, max=160, name="Omuz")["joint"]
        j2 = self.ok("add_joint", type="revolute", base_id=a1["id"], moving_id=a2["id"], point=[100, 70, 23], axis=[0, 0, 1], min=-150, max=150, name="Dirsek")["joint"]
        j3 = self.ok("add_joint", type="revolute", base_id=a2["id"], moving_id=tip["id"], point=[180, 70, 31], axis=[0, 0, 1], min=-90, max=90, name="Bilek")["joint"]
        self.check(j1["min"] == -20 and j1["max"] == 160 and abs(j1["value"]) < 1e-3, "omuz sınırları ve değeri")
        self.refused("kendisiyle mafsal", "add_joint", has="different", type="revolute", base_id=a1["id"], moving_id=a1["id"], point=[0, 0, 0], axis=[0, 0, 1])
        self.refused("sıfır eksen", "add_joint", has="zero", type="revolute", base_id=a1["id"], moving_id=tip["id"], point=[0, 0, 0], axis=[0, 0, 0])
        st = self.ok("get_state")
        self.check(st["document"] == "assembly" and len(st["joints"]) == 4 and self.comp(st, body["id"])["degrees_of_freedom"] == 1, "get_state montajı ve mafsalları gösterir (serbestlik %s)" % [c["degrees_of_freedom"] for c in st["components"]])

        def forward(q0, q1, q2, q3, end=30.0):
            """İleri kinematik: ucun (Uc parçasında (end, 0, 0)) montajdaki yeri"""
            x, y, ang = 0.0, 70.0, 0.0
            for q, length in ((q1, 100.0), (q2, 80.0), (q3, end)):
                ang += math.radians(q)
                x += length * math.cos(ang)
                y += length * math.sin(ang)
            z = 31.0
            c, s = math.cos(math.radians(q0)), math.sin(math.radians(q0))
            return [x * c + z * s, y, -x * s + z * c]

        def tip_point(st):
            c = self.comp(st, tip["id"])
            rx, ry, rz = [math.radians(v) for v in c["rotation"]]
            v = [30.0, 0.0, 0.0]
            v = [v[0], v[1] * math.cos(rx) - v[2] * math.sin(rx), v[1] * math.sin(rx) + v[2] * math.cos(rx)]
            v = [v[0] * math.cos(ry) + v[2] * math.sin(ry), v[1], -v[0] * math.sin(ry) + v[2] * math.cos(ry)]
            v = [v[0] * math.cos(rz) - v[1] * math.sin(rz), v[0] * math.sin(rz) + v[1] * math.cos(rz), v[2]]
            return [a + b for a, b in zip(c["position"], v)]

        for pose in [(0, 45, 0, 0), (0, 90, -60, 30), (90, 30, 45, -20), (-135, 120, -100, 80), (200, -20, 150, -90)]:
            r = self.ok("set_joints", values=[{"joint_id": j["id"], "value": q} for j, q in zip((j0, j1, j2, j3), pose)])
            got = {j["id"]: j["value"] for j in r.get("joints", [])}
            diffs = [abs((got.get(j["id"], 1e9) - q + 180) % 360 - 180) for j, q in zip((j0, j1, j2, j3), pose)]
            self.check(max(diffs) < 0.05, "mafsallar %s: %s" % (list(pose), [round(v, 3) for v in got.values()]))
            self.vec(tip_point(self.ok("get_state")), forward(*pose), 0.1, "ucun yeri (ileri kinematik)")
        self.ok("set_joints", values=[{"joint_id": j["id"], "value": q} for j, q in zip((j0, j1, j2, j3), (90, 30, 45, -20))])
        before = self.ok("get_state")
        self.check([c["degrees_of_freedom"] for c in before["components"]] == [0, 1, 2, 3, 4], "bükülü kolda serbestlik 0, 1, 2, 3, 4")
        box = self.comp(before, a2["id"])
        self.check(box["max"][1] - box["min"][1] < 98, "eğik duran kolun kutusu gerçek boyutta (%.2f mm)" % (box["max"][1] - box["min"][1]))
        self.refused("sınırı aşan açı", "set_joints", has="can only be set", values=[{"joint_id": j2["id"], "value": 10}, {"joint_id": j1["id"], "value": 161}])
        after = self.ok("get_state")
        self.check(before["components"] == after["components"], "sınır hatasında hiçbir şey değişmedi")
        self.refused("eşleştirmeyle tutulan bileşeni zorla taşıma", "place_component", component_id=a1["id"], position=[500, 500, 500])
        self.check(self.ok("get_state")["components"] == after["components"], "taşıma reddedilince konumlar aynı")
        self.refused("mafsalın eşleştirmesini silme", "remove_from_assembly", has="joint", mate_id=after["mates"][0]["id"])
        self.refused("iki tarafı sabit mafsal", "add_joint", has="fixed", type="revolute", base_id=base["id"],
                     moving_id=self.ok("insert_component", name="Uc.dcad", position=[300, 0, 0], fixed=True)["component"]["id"], point=[300, 0, 0], axis=[0, 0, 1])
        self.ok("undo")

        print("== ROBOT KOL: çakışma, ölçme, kayar mafsal, eşleştirme")
        self.ok("set_joints", values=[{"joint_id": j["id"], "value": q} for j, q in zip((j0, j1, j2, j3), (0, 30, 45, -20))])
        chk = self.ok("check_interference", gap=0.5)
        self.check(not chk["overlaps"], "kolun bu duruşunda çakışma yok: %s" % chk["overlaps"])
        self.check(any(p["touching"] for p in chk["touching_or_within_gap"]), "birbirine değen parçalar listelenir")
        r = self.ok("measure", **{"from": {"type": "component", "component_id": a1["id"]}, "to": {"type": "component", "component_id": tip["id"]}})
        self.check(r["distance"] > 8, "kol ile uç arasındaki mesafe: %s" % r["distance"])
        r = self.ok("measure", **{"from": {"type": "component", "component_id": a2["id"]}, "to": {"type": "component", "component_id": tip["id"]}})
        self.near(r["distance"], 0, 1e-3, "önkol ile uç birbirine değiyor")
        f, rev = self.faces(component_id=tip["id"])
        hole = next(x for x in f if x.get("radius") == 4)
        self.near(math.hypot(hole["axis"][0], hole["axis"][1]), 0, 1e-3, "bileşen geometrisi montaj koordinatında")
        pin = self.ok("insert_standard_part", type="pin", size="8", length=16, position=[0, 0, 200], rotation=[90, 0, 0])["component"]
        self.vec([round(v, 3) for v in pin["rotation"]], [90, 0, 0], 0.01, "pim 90° döndürülerek eklendi")
        pf, _ = self.faces(component_id=pin["id"])
        shaft = next(x for x in pf if x["type"] == "cylinder")
        hf, rev = self.faces(component_id=a1["id"])
        a1_hole = min((x for x in hf if x.get("radius") == 4), key=lambda x: math.dist(x["center"][:2], [0, 70]))
        mt = self.ok("add_mate", type="concentric", revision=rev, refs=[{"component_id": a1["id"], "face_id": a1_hole["id"]}, {"component_id": pin["id"], "face_id": shaft["id"]}])
        self.check(mt.get("mate", {}).get("type") == "concentric", "pim deliğe eş merkezli")
        self.check([c["id"] for c in mt["changed_components"]] == [pin["id"]], "yalnız pim hareket etti: %s" % [c["name"] for c in mt["changed_components"]])
        r = self.ok("measure", **{"from": {"type": "face", "id": shaft["id"], "component_id": pin["id"]}, "to": {"type": "face", "id": a1_hole["id"], "component_id": a1["id"]}})
        self.near(r.get("distance_between_axes", 99), 0, 1e-2, "pim ile deliğin eksenleri çakıştı")
        # Dirsekte iki kola birden geçen pim mafsalı kilitlememeli ve kolla birlikte gitmeli
        elbow = self.ok("insert_standard_part", type="pin", size="8", length=16, position=[0, 60, 200], rotation=[90, 0, 0])["component"]
        ep = next(x for x in self.faces(component_id=elbow["id"])[0] if x["type"] == "cylinder")

        def pivot_hole(comp):
            c = self.comp(self.ok("get_state"), comp)
            f, rv = self.faces(component_id=comp)
            return f, rv, c
        f2, rev, c2 = pivot_hole(a2["id"])
        h2 = min((x for x in f2 if x.get("radius") == 4), key=lambda x: math.dist(x["center"][:2], c2["position"][:2]))
        self.ok("add_mate", type="concentric", revision=rev, refs=[{"component_id": a2["id"], "face_id": h2["id"]}, {"component_id": elbow["id"], "face_id": ep["id"]}])
        f1, rev, _ = pivot_hole(a1["id"])
        h1 = min((x for x in f1 if x.get("radius") == 4), key=lambda x: math.dist(x["center"][:2], c2["position"][:2]))
        r = self.ok("add_mate", type="concentric", revision=rev, refs=[{"component_id": a1["id"], "face_id": h1["id"]}, {"component_id": elbow["id"], "face_id": ep["id"]}])
        self.check(r.get("status") == "done", "dirsek pimi iki kola da eş merkezli")
        r = self.ok("set_joints", values=[{"joint_id": j2["id"], "value": 80}])
        self.check(r.get("status") == "done" and abs(next(j["value"] for j in r["joints"] if j["id"] == j2["id"]) - 80) < 0.05, "pimli dirsek 80° döndü")
        r = self.ok("set_joints", values=[{"joint_id": j1["id"], "value": 70}, {"joint_id": j0["id"], "value": 35}])
        r = self.ok("measure", **{"from": {"type": "face", "id": ep["id"], "component_id": elbow["id"]}, "to": {"type": "face", "id": h2["id"], "component_id": a2["id"]}})
        self.near(r.get("distance_between_axes", 99), 0, 1e-2, "kol hareket edince pim deliğinde kaldı")
        self.vec(tip_point(self.ok("get_state")), forward(35, 70, 80, -20), 0.1, "pimli kolda ucun yeri")
        self.ok("remove_from_assembly", component_id=elbow["id"])
        self.ok("set_joints", values=[{"joint_id": j["id"], "value": q} for j, q in zip((j0, j1, j2, j3), (0, 30, 45, -20))])
        self.refused("yanlış geometriyle eşleştirme", "add_mate", has="must be", type="gear", refs=[{"component_id": a1["id"], "datum": "front"}, {"component_id": pin["id"], "datum": "axis_y"}])
        self.refused("eksik başvuru", "add_mate", has="needs 4", type="width", refs=[{"component_id": a1["id"], "datum": "front"}, {"component_id": pin["id"], "datum": "front"}])
        slide = self.ok("insert_component", name="Uc.dcad", position=[0, 200, 0], label="Kizak")["component"]
        js = self.ok("add_joint", type="prismatic", base_id=base["id"], moving_id=slide["id"], point=[0, 200, 0], axis=[1, 0, 0], min=0, max=50, value_now=10)["joint"]
        self.near(js["value"], 10, 1e-3, "kayar mafsal başlangıçta 10 mm")
        self.ok("set_joints", values=[{"joint_id": js["id"], "value": 45}])
        self.vec(self.comp(self.ok("get_state"), slide["id"])["position"], [35, 200, 0], 1e-2, "kızak 35 mm kaydı")
        # Kapalı döngü: kızak hem tabana hem gövdeye kilitliyse mafsal sürülemez
        self.ok("add_joint", type="fixed", base_id=slide["id"], moving_id=base["id"])
        self.refused("kapalı döngüde mafsal", "set_joints", has="loop", values=[{"joint_id": js["id"], "value": 20}])
        self.ok("undo")
        self.ok("remove_from_assembly", joint_id=js["id"])
        st = self.ok("get_state")
        self.check(all(j["id"] != js["id"] for j in st["joints"]) and not any(m.get("joint_id") == js["id"] for m in st["mates"]), "mafsal eşleştirmeleriyle birlikte silindi")
        self.ok("remove_from_assembly", component_id=slide["id"])
        self.ok("place_component", component_id=tip["id"], name="Tutucu")

        print("== ROBOT KOL: silindirik mafsal, sabit taraf, eşleştirme düzenleme, montajı montaja ekleme")
        self.ok("save_assembly", name="Robot Kol")
        self.ok("new_assembly", name="Dene")
        p1 = self.ok("insert_component", name="Uc.dcad")["component"]
        p2 = self.ok("insert_component", name="Uc.dcad", position=[0, 0, 20])["component"]
        jc = self.ok("add_joint", type="cylindrical", base_id=p2["id"], moving_id=p1["id"], point=[0, 0, 0], axis=[0, 0, 1])["joint"]
        self.ok("set_joints", values=[{"joint_id": jc["id"], "value": 90, "position_mm": -35}])
        st = self.ok("get_state")
        self.vec(self.comp(st, p1["id"])["position"], [0, 0, 0], 1e-3, "sabit parça yerinde kaldı")
        self.vec(self.comp(st, p2["id"])["position"], [0, 0, 55], 1e-2, "silindirik mafsal: öbür taraf 35 mm uzaklaştı")
        self.vec(self.comp(st, p2["id"])["rotation"], [0, 0, -90], 1e-2, "ve ters yönde 90° döndü")
        jv = next(j for j in st["joints"] if j["id"] == jc["id"])
        self.check(abs(jv["value"] - 90) < 1e-2 and abs(jv["position_mm"] + 35) < 1e-2, "mafsal değerleri: %s° / %s mm" % (jv["value"], jv["position_mm"]))
        self.ok("remove_from_assembly", joint_id=jc["id"])
        self.ok("place_component", component_id=p2["id"], position=[0, 0, 60], rotation=[0, 0, 0])
        self.ok("place_component", component_id=p2["id"], angle=90, axis_point=[0, 0, 0], axis_direction=[0, 1, 0])
        self.vec(self.comp(self.ok("get_state"), p2["id"])["position"], [60, 0, 0], 1e-3, "bileşen Y ekseni etrafında döndürüldü")
        self.ok("place_component", component_id=p2["id"], position=[0, 0, 60], rotation=[0, 0, 0])
        md = self.ok("add_mate", type="distance", value=25, refs=[{"component_id": p1["id"], "datum": "front"}, {"component_id": p2["id"], "datum": "front"}])["mate"]
        self.near(self.comp(self.ok("get_state"), p2["id"])["position"][2], 25, 1e-2, "mesafe eşleştirmesi 25 mm")
        self.ok("edit_mate", mate_id=md["id"], value=40)
        self.near(self.comp(self.ok("get_state"), p2["id"])["position"][2], 40, 1e-2, "mesafe 40 mm yapıldı")
        self.refused("başka türün değeri", "edit_mate", has="has no min", mate_id=md["id"], min=1)
        jb = self.ok("add_joint", type="ball", base_id=p1["id"], moving_id=p2["id"], point=[0, 0, 40])
        self.refused("küresel mafsala değer", "set_joints", has="cannot be set", values=[{"joint_id": jb["joint"]["id"], "value": 5}])
        sub = self.ok("insert_component", name="Robot Kol.dasm", position=[300, 0, 0])
        self.check(sub.get("component", {}).get("source") == "Robot Kol.dasm" and not sub["component"].get("error"), "montaj başka montaja eklendi")
        self.near(sub["component"]["max"][0], 300 + 124.5154 + 8, 0.1, "alt montajın boyutu")
        self.ok("save_assembly", name="Dene")
        self.refused("montajı kendi içine ekleme", "insert_component", has="itself", name="Dene.dasm")
        self.ok("open_assembly", name="Robot Kol")

        print("== ROBOT KOL: parça listesi, kaydetme, dışa aktarma, teknik resim")
        bom = self.ok("bill_of_materials", save_as="robot kol listesi")
        names = {x["name"]: x for x in bom["rows"]}
        self.check({"Taban", "Govde", "Kol1", "Kol2", "Uc"} <= set(names) and names["Kol1"]["quantity"] == 1, "parça listesi: %s" % sorted(names))
        self.near(names["Kol1"]["mass_each_g"], v1 * 1.27 / 1000, 0.02, "kol kütlesi (PETG)")
        with open(os.path.join(self.work, "robot kol listesi.csv"), encoding="utf-8-sig") as fh:
            self.check(len(fh.read().strip().splitlines()) == len(bom["rows"]) + 1, "CSV kaydedildi")
        st = self.ok("get_state")
        self.near(st["model"]["mass_g"], bom["total_mass_g"], 0.05, "montaj kütlesi = liste toplamı")
        r = self.ok("export_part", name="robot parcalar", format="stl", separate=True)
        self.check(len(r.get("files", [])) == len(bom["rows"]) and any(x["file"] == "robot parcalar - Kol1.stl" for x in r["files"]), "her parça ayrı STL: %s" % [x["file"] for x in r.get("files", [])])
        for fmt in ["step", "3mf", "glb"]:
            r = self.ok("export_part", name="robot kol", format=fmt)
            self.check(r.get("bytes", 0) > 500, "montaj %s (%s bayt)" % (fmt, r.get("bytes")))
        self.shot("robot_kol")
        self.shot("robot_kol_kesit", section={"point": [0, 0, 20], "normal": [0, 0, 1]}, highlight=[a1["id"]])
        r = self.ok("create_drawing", name="robot kol resmi", format="pdf", title="Robot Kol", number="RK-001", notes="Vidaları sıkmayın.")
        self.check(r.get("status") == "done" and r.get("balloons", 0) >= 5, "montaj resmi: %s balon, ölçek %s" % (r.get("balloons"), r.get("scale")))
        with open(os.path.join(self.work, "robot kol resmi.pdf"), "rb") as fh:
            self.check(fh.read(5) == b"%PDF-", "PDF dosyası")
        self.shot("robot_kol_resim", view="current")
        self.refused("var olan dosyanın üzerine izinsiz yazma", "save_assembly", has="already exists", name="Robot Kol")
        r = self.ok("save_assembly", name="Robot Kol", overwrite=True)
        self.check(r.get("status") == "saved" and os.path.isfile(os.path.join(self.work, "Robot Kol.dasm")), "montaj kaydedildi")
        with open(os.path.join(self.work, "Robot Kol.dasm"), encoding="utf-8") as fh:
            self.check(not re.search(r'"path"\s*:\s*"[A-Za-z]:', fh.read()), "montaj dosyasında tam klasör yolu yok")
        saved = self.ok("get_state")
        self.ok("new_part", name="Ara")
        self.ok("open_assembly", name="Robot Kol")
        st = self.ok("get_state")
        self.check(len(st["joints"]) == 4 and len(st["components"]) == len(saved["components"]), "yeniden açınca mafsallar duruyor")
        self.vec(tip_point(st), forward(0, 30, 45, -20), 0.1, "yeniden açınca kol aynı duruşta")
        r = self.ok("set_joints", values=[{"joint_id": j1["id"], "value": 60}])
        self.vec(tip_point(self.ok("get_state")), forward(0, 60, 45, -20), 0.1, "yeniden açılan montajda mafsal çalışıyor")
        self.refused("yeniden açılan montajda sınır", "set_joints", has="can only be set", values=[{"joint_id": j1["id"], "value": -30}])
        self.ok("undo")
        self.vec(tip_point(self.ok("get_state")), forward(0, 30, 45, -20), 0.1, "geri al mafsalı eski yerine getirir")

        print("== Parça teknik resmi")
        self.ok("open_part", name="Kol1")
        r = self.ok("create_drawing", name="kol1", format="pdf", section={"view": "front", "line": "horizontal"},
                    dimensions=[{"view": "front", "from": [0, 0, 0], "to": [100, 0, 0], "direction": "horizontal"}])
        dia = {x["diameter"]: x["count"] for x in r.get("hole_diameters", [])}
        self.check(r.get("status") == "done" and dia.get(8) == 2 and r.get("overall") == [124, 24, 8], "Ø8 (2x) bulundu, %s ölçü, kesin genel ölçüler %s" % (r.get("dimensions"), r.get("overall")))
        self.check(self.ok("get_state")["model"]["size"] == [124, 24, 8], "get_state boyutları da kesin")
        self.shot("kol1_resim", view="current")
        for fmt in ["dxf", "svg"]:
            r = self.ok("create_drawing", name="kol1", format=fmt, sheet="A4", projection="third")
            self.check(r.get("bytes", 0) > 1000, "teknik resim %s" % fmt)
        self.refused("görünüşte uzunluğu olmayan ölçü", "create_drawing", has="no length", name="hatali", dimensions=[
            {"view": "front", "from": [0, 0, 0], "to": [0, 0, 5]}])
        self.check(not os.path.exists(os.path.join(self.work, "hatali.pdf")), "reddedilen resimden dosya kalmadı")
        st = self.ok("get_state")
        self.check(st["can_edit"] and st["document"] == "part", "resimden sonra parça düzenlenebilir")

    def run(self):
        for name in self.GROUPS:
            try:
                getattr(self, name)()
            except Exception as exc:      # bir bölümün hatası diğerlerini durdurmasın
                self.check(False, "%s bölümü durdu: %s: %s" % (name, type(exc).__name__, exc))
                import traceback
                traceback.print_exc()
