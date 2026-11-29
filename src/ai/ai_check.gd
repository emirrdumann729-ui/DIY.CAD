class_name AiCheck
extends RefCounted
## Yapay zekâ komutları: geometri listesi, ölçme, çakışma / boşluk denetimi, görüntü ve dışa aktarma
## (parça ve montajda çalışır).

const EXPORTS := {"stl": "stl", "3mf": "3mf", "step": "step214", "step_ap203": "step203", "step_ap242": "step242", "iges": "iges", "brep": "brep",
	"obj": "obj", "glb": "glb", "gltf": "gltf", "html": "html", "amf": "amf", "ply": "ply", "off": "off", "fbx": "fbx", "vrml": "wrl", "xaml": "xaml",
	"ifc": "ifc", "xml_report": "xml", "zip_package": "zip", "sketch_dxf": "sk_dxf", "sketch_svg": "sk_svg", "part_template": "dcadt",
	"assembly_template": "dasmt", "library_part": "dclfp", "forming_tool": "dcftp", "drawing_file": "ddrw",
	"drawing_template": "ddrwt", "png": "png", "jpg": "jpg", "bmp": "bmp", "tiff": "tif", "psd": "psd"}
const NATIVE := ["part_template", "library_part", "forming_tool", "drawing_file", "drawing_template"]
const PIECES := ["stl", "3mf", "step", "step_ap203", "step_ap242", "iges", "brep", "obj", "glb", "gltf", "html", "amf", "ply", "off", "fbx", "vrml", "xaml", "ifc"]
const STEPS := ["step", "step_ap203", "step_ap242"]

const HANDLERS := {
	"list_geometry": ["_list_geometry", "read"], "measure": ["_measure", "read"],
	"check_interference": ["_check_interference", "read"], "screenshot": ["_screenshot", "read"],
	"export_part": ["_export_part", "both"], "mass_properties": ["_mass", "read"],
}

var t: AiTools
var app: Node
var _tag := 0


func _init(tools: AiTools) -> void:
	t = tools
	app = tools.app


## Çekirdeğe soru sorar ve yalnız bu sorunun yanıtını bekler. Hata: {ok: false, error}
func ask(cmd: String, data: Dictionary) -> Dictionary:
	var k: GeoKernel = app.viewport.kernel
	_tag += 1
	var tag := "ai%d" % _tag
	var got: Array = []
	var cb := func(res: Dictionary) -> void:
		if str(res.get("tag", "")) == tag:
			got.append(res)
	k.asm_done.connect(cb)
	if k.request_asm(cmd, data.merged({"tag": tag})):
		while got.is_empty() and t.left():
			await app.get_tree().process_frame
	k.asm_done.disconnect(cb)
	return got[0] if not got.is_empty() else {"ok": false, "error": "the geometry kernel did not answer in time"}


# ---------------------------------------------------------------- montaj yardımcıları

func comp(id: int) -> Dictionary:
	var c: Dictionary = app.asm_mode.asm.get_comp(id)
	if c.is_empty():
		t.errs.append("There is no component with id %d." % id)
	return c


func comp_part(c: Dictionary) -> Dictionary:
	return app.asm_mode.parts.get(app.asm_mode.asm.key_of(c), {})


## Geometri kaynağı: {model, xf, key, kind} (hata listesine yazar). Parçada component_id yok, montajda zorunlu.
func source(a: Dictionary) -> Dictionary:
	if not t.in_assembly():
		if a.get("component_id") != null:
			t.errs.append("component_id can only be used when an assembly is open.")
		return {"model": app.viewport.model, "xf": Transform3D.IDENTITY, "key": "", "kind": "part"}
	var id := t.integer(a, "component_id", 1, 1000000000)
	if not t.errs.is_empty():
		return {}
	var c := comp(id)
	if c.is_empty():
		return {}
	var p := comp_part(c)
	if p.get("model") == null:
		t.errs.append("Component %d has no geometry: %s" % [id, str(p.get("error", ""))])
		return {}
	return {"model": p["model"], "xf": c["xf"], "key": app.asm_mode.asm.key_of(c), "kind": str(p.get("kind", "part")), "comp": id}


# ---------------------------------------------------------------- geometri listesi

func _list_geometry(a: Dictionary) -> Dictionary:
	var kind := t.choice(a, "kind", ["all", "faces", "edges"], "all")
	var start := t.integer(a, "start", 0, 1000000, 0)
	var limit := t.integer(a, "limit", 1, 300, 120)
	if not t.errs.is_empty():
		return t.bad_args()
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var src := source(a)
	if not t.errs.is_empty():
		return t.bad_args()
	var m: ModelMesh = src["model"]
	var xf: Transform3D = src["xf"]
	if m.is_empty() or not m.has_brep() or src["kind"] == "asm":
		return AiTools.fail("There is no solid model here (or the component is a sub-assembly).")
	var d := {"revision": t.revision}
	if src.has("comp"):
		d["component_id"] = src["comp"]
		d["note"] = "Coordinates are in the assembly, at the current position of the component."
	if kind != "edges":
		var faces: Array = []
		for i in range(start, mini(start + limit, m.brep_faces.size())):
			var info: Dictionary = m.brep_faces[i]
			var o := {"id": i, "type": str(info.get("type", "other")), "area": AiTools.r(float(info.get("area", 0.0))), "body_id": int(info.get("body", -1))}
			var p: Variant = BodyProps.face_point(m, i)
			if p != null:
				o["point"] = AiTools.a3(xf * (p as Vector3))
			if info.has("n"):
				o["normal"] = AiTools.a3(xf.basis * ModelMesh._v3(info["n"]))
			if info.has("axis"):
				o["axis"] = AiTools.a3(xf.basis * ModelMesh._v3(info["axis"]))
			if info.has("o"):
				o["center"] = AiTools.a3(xf * ModelMesh._v3(info["o"]))
			if info.has("r"):
				o["radius"] = AiTools.r(float(info["r"]))
			faces.append(o)
		d["faces"] = faces
		d["face_count"] = m.brep_faces.size()
	if kind != "faces":
		var edges: Array = []
		for i in range(start, mini(start + limit, m.brep_edges.size())):
			var e: Dictionary = m.brep_edges[i]
			var pts: PackedVector3Array = e["pts"]
			var o2 := {"id": i, "type": str(e.get("type", "other")), "length": AiTools.r(float(e.get("len", 0.0))),
				"middle": AiTools.a3(xf * ModelMesh._v3(e["m"])), "face_ids": e.get("f", [])}
			if pts.size() > 1:
				o2["start"] = AiTools.a3(xf * pts[0])
				o2["end"] = AiTools.a3(xf * pts[pts.size() - 1])
			if e.has("r"):
				o2["radius"] = AiTools.r(float(e["r"]))
			if str(e.get("type", "")) == "circle" and e.has("o"):
				o2["center"] = AiTools.a3(xf * ModelMesh._v3(e["o"]))
			edges.append(o2)
		d["edges"] = edges
		d["edge_count"] = m.brep_edges.size()
	return AiTools.ok(d)


# ---------------------------------------------------------------- ölçme

## Ölçülecek öğe: {items: [çekirdek öğesi], label, point?, dir?, kind? ("normal" | "axis"), line? {o, d}, center?}
func _target(spec: Variant, key: String) -> Dictionary:
	if not (spec is Dictionary):
		t.errs.append("'%s' must be an object with a type." % key)
		return {}
	var type := t.choice(spec, "type", ["point", "face", "edge", "body", "component"])
	if not t.errs.is_empty():
		return {}
	if type == "point":
		var p := t.point(spec, "point")
		return {"items": [{"kind": "point", "p": app._arr3(p)}], "point": p, "label": "point"}
	if type == "component" and not t.in_assembly():
		t.errs.append("Components only exist in assemblies. Use type body.")
		return {}
	var src := source(spec)
	if not t.errs.is_empty():
		return {}
	var m: ModelMesh = src["model"]
	var xf: Transform3D = src["xf"]
	if type == "component":
		return {"items": _component_items(int(src["comp"])), "label": "component %d" % int(src["comp"])}
	if src["kind"] == "asm":
		t.errs.append("This component is a sub-assembly. Measure it with type component.")
		return {}
	if t.integer(spec, "id", 0, 1000000) < 0 or not t.errs.is_empty():
		return {}
	var id := int(spec["id"])
	var item := {"kind": type, "index": id}
	if src["key"] != "":
		item.merge({"store": src["key"], "m": AssemblyMode._m34(xf)})
	var out := {"items": [item], "label": "%s %d" % [type, id]}
	match type:
		"face":
			if id >= m.brep_faces.size():
				t.errs.append("There is no face with id %d." % id)
				return {}
			var info: Dictionary = m.brep_faces[id]
			if info.has("n"):
				out.merge({"dir": (xf.basis * ModelMesh._v3(info["n"])).normalized(), "kind": "normal"})
			elif info.has("axis") and info.has("o"):
				out.merge({"dir": (xf.basis * ModelMesh._v3(info["axis"])).normalized(), "kind": "axis", "line": xf * ModelMesh._v3(info["o"])})
			elif info.has("o"):
				out["center"] = xf * ModelMesh._v3(info["o"])
		"edge":
			if id >= m.brep_edges.size():
				t.errs.append("There is no edge with id %d." % id)
				return {}
			var e: Dictionary = m.brep_edges[id]
			var pts: PackedVector3Array = e["pts"]
			if str(e.get("type", "")) == "circle" and e.has("o"):
				var ce: Vector3 = xf * ModelMesh._v3(e["o"])
				out.merge({"dir": (xf.basis * ModelMesh._v3(e["n"])).normalized(), "kind": "axis", "line": ce, "center": ce})
			elif str(e.get("type", "")) == "line" and pts.size() > 1:
				out.merge({"dir": (xf.basis * (pts[pts.size() - 1] - pts[0])).normalized(), "kind": "axis", "line": xf * pts[0]})
		"body":
			if id >= BodyProps.count(m):
				t.errs.append("There is no body with id %d." % id)
				return {}
	return out


## Bileşenin çekirdek öğeleri (alt montajda bütün parçaları)
func _component_items(id: int) -> Array:
	var out: Array = []
	for c in app.asm_mode._occ_comps():
		if int(c["id"]) == id:
			out.append({"kind": "all", "store": c["key"], "m": c["m"]})
	if out.is_empty():
		t.errs.append("Component %d is hidden, suppressed or has no solid." % id)
	return out


func _measure(a: Dictionary) -> Dictionary:
	var pa := _target(a.get("from"), "from")
	var pb := _target(a.get("to"), "to") if t.errs.is_empty() else {}
	if not t.errs.is_empty():
		return t.bad_args()
	var d := {}
	if pa.has("point") and pb.has("point"):
		var v: Vector3 = (pb["point"] as Vector3) - (pa["point"] as Vector3)
		return AiTools.ok({"distance": AiTools.r(v.length()), "delta": AiTools.a3(v)})
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	if a.get("revision") != null:
		t.check_revision(a)
		if not t.errs.is_empty():
			return t.bad_args()
	var best := {}
	for x in pa["items"]:
		for y in pb["items"]:
			var res := await ask("measure", {"a": x, "b": y})
			if not bool(res.get("ok", false)):
				return AiTools.fail("The distance could not be measured: " + str(res.get("error", "")))
			if best.is_empty() or float(res["distance"]) < float(best["distance"]):
				best = res
	var qa := ModelMesh._v3(best["pa"])
	var qb := ModelMesh._v3(best["pb"])
	d = {"from": pa["label"], "to": pb["label"], "distance": AiTools.r(float(best["distance"])),
		"closest_point_from": AiTools.a3(qa), "closest_point_to": AiTools.a3(qb), "delta": AiTools.a3(qb - qa)}
	if float(best["distance"]) < 1e-6:
		d["note"] = "They touch or overlap. Use check_interference to see whether they overlap."
	if pa.has("dir") and pb.has("dir"):
		var dot := clampf(absf((pa["dir"] as Vector3).dot(pb["dir"])), 0.0, 1.0)
		var ang := rad_to_deg(acos(dot) if pa["kind"] == pb["kind"] else asin(dot))
		d["angle"] = AiTools.r(ang)
		if pa.has("line") and pb.has("line"):
			var da: Vector3 = pa["dir"]
			var w: Vector3 = (pb["line"] as Vector3) - (pa["line"] as Vector3)
			var n := da.cross(pb["dir"])
			d["distance_between_axes"] = AiTools.r(absf(w.dot(n.normalized())) if n.length() > 1e-4 else (w - da * w.dot(da)).length())
	if pa.has("center") and pb.has("center"):
		d["distance_between_centers"] = AiTools.r((pa["center"] as Vector3).distance_to(pb["center"]))
	return AiTools.ok(d)


func _check_interference(a: Dictionary) -> Dictionary:
	var gap := t.num(a, "gap", 0.0, 1000.0, 0.0)
	var only := t.ids(a, "component_ids" if t.in_assembly() else "body_ids", 0, 200)
	if not t.errs.is_empty():
		return t.bad_args()
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var items: Array = []
	var owner: Array = []
	var names := {}
	if t.in_assembly():
		for c in app.asm_mode._occ_comps():
			items.append({"kind": "all", "store": c["key"], "m": c["m"]})
			owner.append(int(c["id"]))
		for c in app.asm_mode.asm.comps:
			names[int(c["id"])] = str(c["name"])
	else:
		for b in t.bodies(false):
			items.append({"kind": "body", "index": b["id"]})
			owner.append(int(b["id"]))
			names[int(b["id"])] = b["name"]
	var count := {}
	for o in owner:
		count[o] = true
	for id in only:
		if not count.has(id):
			return AiTools.fail("There is no visible solid with id %d." % id)
	if count.size() < 2:
		return AiTools.fail("At least two bodies (in a part) or two visible components (in an assembly) are needed.")
	if items.size() > 200:
		return AiTools.fail("There are too many solids (%d). Give a few ids." % items.size())
	var skip: Array = []
	for i in items.size():
		for j in range(i + 1, items.size()):
			if owner[i] == owner[j] or (not only.is_empty() and not (only.has(owner[i]) or only.has(owner[j]))):
				skip.append([i, j])
	var res := await ask("clearance", {"items": items, "gap": gap, "skip": skip})
	if not bool(res.get("ok", false)):
		return AiTools.fail("The check could not be done: " + str(res.get("error", "")))
	var over: Array = []
	for p in res["overlaps"]:
		over.append({"a": _named(owner, names, p["a"]), "b": _named(owner, names, p["b"]), "overlap_volume_mm3": AiTools.r(float(p["volume"])), "center": AiTools.a3(p["center"])})
	var near: Array = []
	for p in res["gaps"]:
		near.append({"a": _named(owner, names, p["a"]), "b": _named(owner, names, p["b"]), "distance": AiTools.r(float(p["distance"])),
			"touching": float(p["distance"]) < 1e-5, "point_a": AiTools.a3(p["pa"]), "point_b": AiTools.a3(p["pb"])})
	var d := {"overlaps": over, "touching_or_within_gap": near, "gap": gap, "checked": count.size(),
		"result": "There are overlaps." if not over.is_empty() else "No overlaps."}
	if not (res["failed"] as Array).is_empty():
		var bad: Array = []
		for p in res["failed"]:
			bad.append([_named(owner, names, p[0]), _named(owner, names, p[1])])
		d["could_not_check"] = bad
		d["result"] = "Some pairs could not be checked. " + str(d["result"])
	return AiTools.ok(d)


static func _named(owner: Array, names: Dictionary, i: Variant) -> Dictionary:
	var id: int = owner[int(i)]
	return {"id": id, "name": names.get(id, "")}


# ---------------------------------------------------------------- kütle

func _mass(a: Dictionary) -> Dictionary:
	if t.in_assembly():
		if a.get("coordinate_system_id") != null:
			return AiTools.fail("coordinate_system_id can only be used with a part.")
		var mt: Dictionary = app.asm_mode.mass_totals()
		return AiTools.ok({"mass_g": AiTools.r(float(mt["mass"])), "volume_mm3": AiTools.r(float(mt["volume"])), "center_of_mass": AiTools.a3(mt["center"]),
			"note": "Moments of inertia are only available for parts."})
	var m: ModelMesh = app.viewport.model
	if m.is_empty():
		return AiTools.fail("There is no solid model yet.")
	var mp := BodyProps.mass(app.doc, m)
	var cs := {}
	if a.get("coordinate_system_id") != null:
		var f := t.feature_of(a, "coordinate_system_id")
		cs = RefGeom.csys_of(app.doc, f) if f != null and f.type == "refcsys" else {}
		if cs.is_empty():
			return AiTools.fail("coordinate_system_id must be a coordinate system made with create_reference.")
	var c: Vector3 = mp["center"]
	var ten: Array = mp["tensor"]
	if not cs.is_empty():
		var rows := [cs["x"], cs["y"], cs["z"]]
		var d0: Vector3 = c - (cs["o"] as Vector3)
		c = Vector3(d0.dot(rows[0]), d0.dot(rows[1]), d0.dot(rows[2]))
		var turned := [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
		for i in 3:
			for j in 3:
				for p in 3:
					for q in 3:
						turned[i][j] += float(rows[i][p]) * float(ten[p][q]) * float(rows[j][q])
		ten = turned
	var d := {"volume_mm3": AiTools.r(float(mp["volume"])), "area_mm2": AiTools.r(float(mp["area"])), "mass_g": AiTools.r(float(mp["mass"])),
		"center_of_mass": AiTools.a3(c), "inertia_tensor_g_mm2": ten.map(func(row: Array) -> Array: return row.map(func(v: Variant) -> float: return AiTools.r(float(v)))),
		"principal_moments_g_mm2": (mp["principal"] as Array).map(func(v: Variant) -> float: return AiTools.r(float(v))),
		"note": "The inertia tensor is at the center of mass%s." % (", along the axes of the coordinate system" if not cs.is_empty() else ", along the part axes")}
	if app.doc.material == "" and not BodyProps.has_materials(app.doc):
		d["warning"] = "No material is set, so the density is 1 g/cm3."
	return AiTools.ok(d)


# ---------------------------------------------------------------- görüntü

func _screenshot(a: Dictionary) -> Dictionary:
	var view := t.choice(a, "view", ["iso", "front", "back", "left", "right", "top", "bottom", "current"], "iso")
	if not t.errs.is_empty():
		return t.bad_args()
	if view == "current":
		await t.frames(2)
		return _picture(app._export_image(), "What the user sees now.")
	if app.mode == "feature":
		view = "iso"
	var basis := CadCamera.standard_basis(view)
	if a.get("azimuth") != null or a.get("elevation") != null:
		basis = AiShot.direction_basis(t.num(a, "azimuth", -360.0, 360.0, 0.0), t.num(a, "elevation", -90.0, 90.0, 0.0))
	var only := t.ids(a, "show_only", 0, 200)
	var marked := t.ids(a, "highlight", 0, 200)
	var zoom := t.ids(a, "zoom_to", 0, 200)
	var section := _section(a)
	if not t.errs.is_empty():
		return t.bad_args()
	var exploded := t.boolean(a, "exploded", false)
	if exploded and (not t.in_assembly() or app.asm_mode.asm.explode.is_empty()):
		t.errs.append("'exploded' needs an assembly with an exploded view (see exploded_view).")
	var off: Dictionary = (t.modules[3] as AiAssembly).explode_offsets() if exploded and t.errs.is_empty() else {}
	var items := _items(only, marked, off)
	var lines: Array = []
	if not t.in_assembly() and (items.is_empty() or t.boolean(a, "show_sketches", false)):
		lines = _sketch_lines()
	if not t.errs.is_empty():
		return t.bad_args()
	if items.is_empty() and lines.is_empty():
		return AiTools.fail("There is nothing to show yet.")
	var box := AABB()
	if a.get("center") != null:
		var size := t.num(a, "size", 0.1, AiTools.MAX_COORD, 50.0)
		var c := t.point(a, "center")
		box = AABB(c - Vector3.ONE * size * 0.5, Vector3.ONE * size)
	elif not zoom.is_empty():
		box = AiShot.bounds(_items(zoom, [], off))
	else:
		box = AiShot.bounds(items)
		for k in lines.size():
			box = AABB(lines[0][0], Vector3.ZERO) if items.is_empty() and k == 0 else box
			box = box.expand(lines[k][0]).expand(lines[k][1])
	if not t.errs.is_empty():
		return t.bad_args()
	var img: Image = await AiShot.render(app, items, {"basis": basis, "box": box.grow(0.5), "section": section, "lines": lines})
	var note := "View: %s." % ("azimuth %s, elevation %s" % [str(a.get("azimuth", 0)), str(a.get("elevation", 0))] if a.get("azimuth") != null or a.get("elevation") != null else view)
	if not section.is_empty():
		note += " Section: the hatched areas are cut material; the side that the plane normal points to was removed (use flip for the other side)."
	if not marked.is_empty():
		note += " Highlighted in orange: %s." % str(marked)
	return _picture(img, note)


func _picture(img: Image, note: String) -> Dictionary:
	if img == null or img.is_empty():
		return AiTools.fail("No picture is available because DIY.CAD is running without a window.")
	var k := 1024.0 / maxf(img.get_width(), img.get_height())
	if k < 1.0:
		img.resize(maxi(int(img.get_width() * k), 1), maxi(int(img.get_height() * k), 1), Image.INTERPOLATE_LANCZOS)
	img.convert(Image.FORMAT_RGB8)
	return {"content": [{"type": "text", "text": note},
		{"type": "image", "data": Marshalls.raw_to_base64(img.save_png_to_buffer()), "mimeType": "image/png"}], "isError": false}


## Kesit düzlemi {o, n}: section {plane | plane_id + offset} ya da {point, normal}; flip diğer tarafı kaldırır
func _section(a: Dictionary) -> Dictionary:
	var s: Variant = a.get("section")
	if s == null:
		return {}
	if not (s is Dictionary):
		t.errs.append("'section' must be an object.")
		return {}
	var flip := t.boolean(s, "flip", false)
	var o := Vector3.ZERO
	var n := Vector3.BACK
	if s.get("normal") != null:
		o = t.point(s, "point", Vector3.ZERO)
		n = t.direction(s, "normal")
	else:
		var off := t.num(s, "offset", -AiTools.MAX_COORD, AiTools.MAX_COORD, 0.0)
		var v := t.plane_value(s, "front" if s.get("plane_id") == null else null)
		var pl := RefGeom.resolve_plane(app.doc, v) if t.errs.is_empty() else null
		if pl == null:
			if t.errs.is_empty():
				t.errs.append("The section plane is not valid.")
			return {}
		n = pl.normal()
		o = pl.origin + n * off
	return {"o": o, "n": -n if flip else n}


## Çizilecek modeller. only / marked: parçada gövde, montajda bileşen kimlikleri.
func _items(only: Array, marked: Array, off := {}) -> Array:
	var out: Array = []
	if t.in_assembly():
		var am: AssemblyMode = app.asm_mode
		for id: int in only + marked:
			comp(id)
		var idx := -1
		for c in am.asm.comps:
			idx += 1
			var id := int(c["id"])
			var p := comp_part(c)
			if p.get("model") == null or (not only.is_empty() and not only.has(id)) or bool(c.get("suppressed", false)) or (bool(c.get("hidden", false)) and not only.has(id)):
				continue
			var col: Variant = p.get("color")
			out.append({"id": id, "material": str(p.get("material", "")), "model": p["model"], "xf": (c["xf"] as Transform3D).translated(off.get(id, Vector3.ZERO)), "color": AiShot.MARK if marked.has(id) else (col if col is Color else AssemblyView.PALETTE[idx % AssemblyView.PALETTE.size()])})
		return out
	var m: ModelMesh = app.viewport.model
	if m.is_empty():
		return out
	var n := BodyProps.count(m)
	for id: int in only + marked:
		if id >= n:
			t.errs.append("There is no body with id %d." % id)
	var sets: Array = []
	for lst: Array in [only, marked]:
		var d := {}
		for id in lst:
			d[id] = true
		sets.append(d)
	out.append({"model": m, "xf": Transform3D.IDENTITY, "color": Materials.color_of(app.doc.material), "only": sets[0], "marked": sets[1]})
	return out


func _sketch_lines() -> Array:
	var out: Array = []
	for f: CadFeature in app.doc.features:
		if f.suppressed:
			continue
		if f.is_sketch() and f.sketch != null and f.plane != null:
			for e in f.sketch.entities:
				var col := Color(0.5, 0.5, 0.55) if bool(e.get("construction", false)) else Color(0.1, 0.3, 0.85)
				for poly: PackedVector2Array in f.sketch.entity_polylines(e):
					for i in poly.size() - 1:
						out.append([f.plane.to_world(poly[i]), f.plane.to_world(poly[i + 1]), col])
		elif f.sketch3d != null:
			for l in f.sketch3d.lines:
				out.append([f.sketch3d.points[l[0]], f.sketch3d.points[l[1]], Color(0.1, 0.55, 0.3)])
		elif f.type == "helix":
			var h := RefGeom.helix_spec(app.doc, f)
			if not h.has("error"):
				var pts := RefGeom.helix_points(h)
				for i in pts.size() - 1:
					out.append([pts[i], pts[i + 1], Color(0.1, 0.55, 0.3)])
	return out


# ---------------------------------------------------------------- dışa aktarma

func _export_part(a: Dictionary) -> Dictionary:
	var fmt := t.choice(a, "format", EXPORTS.keys())
	var f := ExportFormats.by_id(str(EXPORTS[fmt]))
	var ext := str(f["ext"][0])
	var n := t.file_arg(a, ext)
	var overwrite := t.boolean(a, "overwrite", false)
	var separate := t.boolean(a, "separate", false)
	var only := t.ids(a, "body_ids", 0, 100)
	if not only.is_empty():
		if t.in_assembly():
			t.errs.append("body_ids can only be used with a part. In an assembly use separate.")
		else:
			t.check_revision(a)
	var sketch: CadFeature = null
	if fmt.begins_with("sketch_"):
		sketch = (t.modules[1] as AiPart)._sketch_of(a)
	if not t.errs.is_empty():
		return t.bad_args()
	if (separate or not only.is_empty()) and not fmt in PIECES:
		return AiTools.fail("This format cannot be written as separate bodies.")
	if fmt == "assembly_template" and not t.in_assembly() or (fmt in NATIVE or sketch != null) and t.in_assembly():
		return AiTools.fail("This format is for %s." % ("assemblies" if fmt == "assembly_template" else "parts"))
	if fmt in ["drawing_file", "drawing_template"] and (app.doc.drawings as Array).is_empty():
		return AiTools.fail("This part has no drawing yet. Use create_drawing first.")
	var image: bool = str(f["need"]) == "image"
	if image and DisplayServer.get_name() == "headless":
		return AiTools.fail("No picture is available because DIY.CAD is running without a window.")
	if sketch == null and not image and not fmt in NATIVE + ["assembly_template"] and not app._export_has_mesh():
		return AiTools.fail("There is no solid model to export.")
	var why := t.brep_problem()
	if why != "" and (str(f["need"]) == "brep" or separate or not only.is_empty()):
		return AiTools.fail(why)
	if separate or not only.is_empty():
		return await _export_pieces(n.get_basename(), fmt, ext, overwrite, separate, only)
	if t.in_assembly() and fmt in ["iges", "brep"]:
		return AiTools.fail("Assemblies cannot be exported in this format. Use step.")
	var out := t.output_file(n, overwrite)
	if out.has("error"):
		return AiTools.fail(out["error"])
	var p := str(out["path"])
	var k: GeoKernel = app.viewport.kernel
	if sketch != null:
		var err := Exporters.write_dxf(p, sketch.sketch) if fmt == "sketch_dxf" else Exporters.write_svg(p, sketch.sketch)
		var sres := t.written(out) if err == OK else {}
		return AiTools.ok({"status": "exported"}.merged(sres)) if not sres.is_empty() else AiTools.fail("The sketch could not be written.")
	var waits := why == "" and (fmt in STEPS + ["iges", "brep", "stl"] if not t.in_assembly() else fmt in STEPS)
	if waits:
		# OpenCASCADE arka planda yazar: sonucu bekle
		var results: Array = []
		var on_done := func(res: Dictionary) -> void:
			if str(res.get("cmd", "asm_export")) == "asm_export":
				results.append(res)
		var sig: Signal = k.asm_done if t.in_assembly() else k.export_done
		sig.connect(on_done)
		app._export_write(str(f["id"]), p)
		while results.is_empty() and t.left():
			await app.get_tree().process_frame
		sig.disconnect(on_done)
		if results.is_empty():
			return AiTools.ok({"status": "still writing", "file": n, "note": "Call list_files in a little while."})
		if not bool(results[0].get("ok", false)):
			AiTools.restore(out)
			return AiTools.fail("The export failed: " + str(results[0].get("error", "unknown error")))
	else:
		app._export_write(str(f["id"]), p)
	var res := t.written(out)
	if res.is_empty():
		return AiTools.fail("The export failed: the file could not be written.")
	return AiTools.ok({"status": "exported"}.merged(res))


## Gövdeleri (parçada) ya da farklı parçaları (montajda, parça koordinatlarında) ayrı dosyalara yazar
func _export_pieces(base: String, fmt: String, ext: String, overwrite: bool, separate: bool, only: Array) -> Dictionary:
	var jobs: Array = []      # {name, model, store, bodies, note}
	if t.in_assembly():
		for row in app.asm_mode.bom_rows():
			var p: Dictionary = app.asm_mode.parts.get(row["key"], {})
			if p.get("model") != null and bool(p.get("brep", false)) and p.get("kind", "") != "asm":
				jobs.append({"name": str(row["name"]), "model": p["model"], "store": row["key"], "bodies": [], "quantity": row["qty"]})
	else:
		var all := t.bodies(false)
		var chosen: Array = only if not only.is_empty() else all.map(func(b: Dictionary) -> int: return int(b["id"]))
		for id in chosen:
			if id >= all.size():
				return AiTools.fail("There is no body with id %d." % id)
		if separate:
			for id in chosen:
				jobs.append({"name": str(all[id]["name"]), "model": app.viewport.model, "store": "", "bodies": [id]})
		else:
			jobs.append({"name": "", "model": app.viewport.model, "store": "", "bodies": chosen})
	if jobs.is_empty() or jobs.size() > 100:
		return AiTools.fail("There is nothing to export separately." if jobs.is_empty() else "There are too many pieces (%d, at most 100)." % jobs.size())
	# Önce bütün adlar denetlenir: yarım kalan dışa aktarma olmasın
	var used := {}
	for j in jobs:
		var label := str(j["name"]).validate_filename().replace("%", "_").left(50).strip_edges()
		var nm := base if label == "" else "%s - %s" % [base.left(45), label]
		var file := AiTools.safe_file(nm, ext)
		var k := 2
		while used.has(file.to_lower()):
			file = AiTools.safe_file("%s %d" % [nm, k], ext)
			k += 1
		if file == "":
			return AiTools.fail("A file name could not be made for '%s'. Rename it with set_body." % AiBridge.clean_name(str(j["name"])))
		if not overwrite and FileAccess.file_exists(AiTools.folder().path_join(file)):
			return AiTools.fail("%s already exists. Use another name, or set overwrite to true if the user agrees. Nothing was written." % file)
		used[file.to_lower()] = true
		j["file"] = file
	var files: Array = []
	for j in jobs:
		if not t.left():
			return AiTools.ok({"status": "partly exported (it took too long)", "files": files, "total": jobs.size()})
		var out := t.output_file(j["file"], overwrite)
		if out.has("error"):
			return AiTools.fail(out["error"] + " Already written: %s" % str(files.map(func(x: Dictionary) -> String: return x["file"])))
		var err := await _write_piece(j, fmt, str(out["path"]))
		var res := t.written(out, {"quantity": j["quantity"]} if j.has("quantity") else {}) if err == "" else {}
		if res.is_empty():
			AiTools.restore(out)
			return AiTools.fail("%s could not be written%s. Already written: %s" % [j["file"], (": " + err) if err != "" else "", str(files.map(func(x: Dictionary) -> String: return x["file"]))])
		files.append(res)
	return AiTools.ok({"status": "exported", "files": files})


func _write_piece(j: Dictionary, fmt: String, path: String) -> String:
	if fmt in STEPS + ["stl", "iges", "brep"]:
		var k: GeoKernel = app.viewport.kernel
		var opts := {"bodies": j["bodies"]}
		if fmt in STEPS:
			opts["schema"] = str(ExportFormats.by_id(str(EXPORTS[fmt]))["schema"])
		if j["store"] != "":
			opts["store"] = j["store"]
		if fmt == "stl":
			var q: Array = app.STL_PRESETS[app._stl_quality]
			opts.merge({"lin": q[1], "ang_deg": q[2], "ascii": app._stl_ascii})
		var results: Array = []
		var on_done := func(res: Dictionary) -> void: results.append(res)
		k.export_done.connect(on_done)
		if k.request_export("step" if fmt in STEPS else fmt, path, opts):
			while results.is_empty() and t.left():
				await app.get_tree().process_frame
		k.export_done.disconnect(on_done)
		if results.is_empty():
			return "the geometry kernel did not answer in time"
		return "" if bool(results[0].get("ok", false)) else str(results[0].get("error", "unknown error"))
	var m: ModelMesh = j["model"]
	var all := m.ccw_triangles()
	var tris := PackedVector3Array()
	for ti in m.tri_count():
		if (j["bodies"] as Array).is_empty() or (j["bodies"] as Array).has(AiShot._body(m, ti)):
			tris.append_array(all.slice(ti * 3, ti * 3 + 3))
	var label := str(j["file"]).get_basename()
	if fmt == "obj":
		return "" if ExportFormats.write_obj_tris(path, tris, ExportFormats.one_group(tris, label)) == OK else "the file could not be written"
	return "" if ExportFormats.write_mesh(str(EXPORTS[fmt]), path, tris, ExportFormats.one_group(tris, label), label) == OK else "the file could not be written"
