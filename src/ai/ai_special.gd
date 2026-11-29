class_name AiSpecial
extends RefCounted
## Yapay zekâ komutları: sac metal, kaynaklı konstrüksiyon, yüzeyler, mukavemet ve eğim analizi, G-kod, konfigürasyonlar.
## Hepsi programdaki özelliklerin aynısını oluşturur; analizler ve takım yolları belgeyi değiştirmez.

const PATTERN_LIMIT := 200
const SURFACES := {"extrude": "srf_extrude", "revolve": "srf_revolve", "loft": "srf_loft", "planar": "srf_planar",
	"offset": "srf_offset", "knit": "srf_knit", "thicken": "srf_thicken", "trim": "srf_trim"}
const CAM_OPS := {"outside": "outside", "inside": "inside", "pocket": "pocket"}

const HANDLERS := {
	"sheet_metal": ["_sheet_metal", "part"], "weldment": ["_weldment", "part"], "surface": ["_surface", "part"],
	"stress_analysis": ["_stress", "read"], "draft_analysis": ["_draft", "read"], "create_gcode": ["_gcode", "part"],
	"configurations": ["_configs", "part"],
}

var t: AiTools
var app: Node


func _init(tools: AiTools) -> void:
	t = tools
	app = tools.app


func _part() -> AiPart:
	return t.modules[1]


func _check() -> AiCheck:
	return t.modules[2]


# ---------------------------------------------------------------- sac metal

func _flat_info() -> Dictionary:
	var fp := SheetMetal.flat_pattern(app.doc)
	if fp.has("error"):
		return {}
	var size: Vector2 = fp["size"]
	return {"flat_pattern": {"width": AiTools.r(size.x), "height": AiTools.r(size.y), "thickness": AiTools.r(float(fp["T"])),
		"bends": (fp["bends"] as Array).map(func(b: Dictionary) -> Dictionary: return {"allowance": AiTools.r(float(b["ba"])), "note": str(b["note"])})}}


func _with_flat(res: Dictionary) -> Dictionary:
	if bool(res["isError"]):
		return res
	return AiTools.ok((JSON.parse_string(res["content"][0]["text"]) as Dictionary).merged(_flat_info()))


func _sheet_metal(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var doc: CadDocument = app.doc
	var base := SheetMetal.base_of(doc)
	var op := t.choice(a, "operation", ["base", "edge_flange", "hem", "flat_pattern", "export_flat"])
	if t.errs.is_empty() and op != "base" and base == null:
		return AiTools.fail("There is no sheet metal base yet. Use operation base first.")
	match op:
		"base":
			if base != null:
				return AiTools.fail("This part already has a sheet metal base. Change it with edit_feature.")
			var f := _part()._sketch_of(a)
			var p: Dictionary = SheetMetal.DEFAULTS.duplicate()
			p.merge({"T": t.num(a, "thickness", 0.01, 1000.0), "R": t.num(a, "bend_radius", 0.01, 1000.0, 1.0), "K": t.num(a, "k_factor", 0.0, 1.0, 0.44),
				"reverse": t.boolean(a, "reverse", false), "flip": t.boolean(a, "flip", false)}, true)
			if not t.errs.is_empty():
				return t.bad_args()
			p["sketch"] = f.id
			if (f.sketch.extract_profiles()["loops"] as Array).is_empty():
				if SheetMetal.open_chain(f.sketch).is_empty():
					return AiTools.fail("The sketch needs a closed profile (a flat plate) or one open chain of straight lines (a bent sheet).")
				p.merge({"depth": t.num(a, "depth", 0.01, AiTools.MAX_COORD), "midplane": t.boolean(a, "midplane", false)}, true)
				if not t.errs.is_empty():
					return t.bad_args()
			return _with_flat(await t.add_feature("sm_base", SpecialUI.prefix("sm_base"), p, {"solid": true}))
		"edge_flange", "hem":
			if bool(base.params.get("flat", false)):
				return AiTools.fail("The flat pattern is shown. Use operation flat_pattern with show false first.")
			var edges := _part()._edges(a)
			var hem := op == "hem"
			var thick := float(SheetMetal.sheet(base)["T"])
			var q := {"L": t.num(a, "length", 0.0, AiTools.MAX_COORD, 8.0 if hem else null),
				"A": 180.0 if hem else t.num(a, "angle", 1.0, 180.0, 90.0),
				"R": maxf(0.1, thick * 0.5) if hem else -1.0, "flip": t.boolean(a, "flip", false),
				"off1": t.num(a, "start_gap", 0.0, AiTools.MAX_COORD, 0.0), "off2": t.num(a, "end_gap", 0.0, AiTools.MAX_COORD, 0.0)}
			if a.get("bend_radius") != null:
				q["R"] = t.num(a, "bend_radius", 0.01, 1000.0)
			if not t.errs.is_empty():
				return t.bad_args()
			for e in edges:
				if SheetMetal.edge_frame(doc, base, e).has("error"):
					return AiTools.fail("Flanges and hems can only be added to straight edges on the top or bottom of a flat base (a base made from a closed profile).")
			q["edges"] = edges
			return _with_flat(await t.add_feature("sm_edge", "Kıvırma" if hem else SpecialUI.prefix("sm_edge"), q, {"solid": true}))
		"flat_pattern":
			var show := t.boolean(a, "show", true)
			if not t.errs.is_empty():
				return t.bad_args()
			var change := func() -> int:
				base.params["flat"] = show
				return base.id
			return _with_flat(await t.apply(change))
		"export_flat":
			var n := t.file_arg(a, "dxf")
			var overwrite := t.boolean(a, "overwrite", false)
			if not t.errs.is_empty():
				return t.bad_args()
			var fp := SheetMetal.flat_pattern(doc)
			if fp.has("error"):
				return AiTools.fail("The flat pattern could not be calculated.")
			var out := t.output_file(n, overwrite)
			if out.has("error"):
				return AiTools.fail(out["error"])
			DrawingExport.write_dxf(str(out["path"]), SheetMetal.flat_prims(fp))
			return _saved(out, _flat_info())
	return t.bad_args()


func _saved(out: Dictionary, extra := {}) -> Dictionary:
	var res := t.written(out)
	if res.is_empty():
		return AiTools.fail("The file could not be written.")
	return AiTools.ok({"status": "saved"}.merged(res).merged(extra))


# ---------------------------------------------------------------- kaynaklı konstrüksiyon

func _weldment(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	if t.choice(a, "operation", ["member", "cut_list"]) == "cut_list":
		return _cut_list(a)
	var f := t.feature_of(a, "sketch_id")
	var type := t.choice(a, "profile", Weldment.TYPES.keys())
	var size := t.choice(a, "size", Weldment.SIZES[type])
	var p := {"ptype": type, "psize": size, "rot": t.num(a, "rotation", -360.0, 360.0, 0.0), "corner": t.choice(a, "corner", ["miter", "butt"], "miter")}
	if t.errs.is_empty() and not f.type in ["sketch", "sketch3d"]:
		t.errs.append("'sketch_id' must be a sketch made of straight lines, or a path made with create_path.")
	if not t.errs.is_empty():
		return t.bad_args()
	p["sketch"] = f.id
	var probe := CadFeature.new()
	probe.type = "weld"
	probe.params = p
	if Weldment.segments(app.doc, probe).is_empty():
		return AiTools.fail("This sketch has no straight lines.")
	var res := await t.add_feature("weld", SpecialUI.prefix("weld"), p, {"solid": true})
	if bool(res["isError"]):
		return res
	return AiTools.ok((JSON.parse_string(res["content"][0]["text"]) as Dictionary).merged({"cut_list": _cut_rows()}))


func _cut_rows() -> Array:
	var out: Array = []
	for r in Weldment.doc_cutlist(app.doc).slice(0, PATTERN_LIMIT):
		out.append({"profile": str(r["profile"]), "length": AiTools.r(float(r["length"])), "end_angles": r["angles"], "quantity": int(r["qty"]),
			"mass_each_g": AiTools.r(float(r["mass"]))})
	return out


func _cut_list(a: Dictionary) -> Dictionary:
	var rows := Weldment.doc_cutlist(app.doc)
	if rows.is_empty():
		return AiTools.fail("There are no weldment members yet.")
	if a.get("save_as") == null:
		return AiTools.ok({"cut_list": _cut_rows()})
	var n := t.file_arg(a, "csv", "save_as")
	var overwrite := t.boolean(a, "overwrite", false)
	if not t.errs.is_empty():
		return t.bad_args()
	var out := t.output_file(n, overwrite)
	if out.has("error"):
		return AiTools.fail(out["error"])
	Weldment.write_cutlist_csv(str(out["path"]), rows)
	return _saved(out, {"cut_list": _cut_rows()})


# ---------------------------------------------------------------- yüzeyler

func _surface(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var op := t.choice(a, "operation", SURFACES.keys())
	var type: String = SURFACES[op]
	var p := Surfaces.defaults(type)
	match op:
		"extrude", "revolve", "planar":
			var f := _part()._sketch_of(a) if op != "planar" else _part()._closed_sketch(a)
			if f != null:
				p["sketch"] = f.id
				if f.sketch.curve_chains().is_empty():
					t.errs.append("This sketch has no curve.")
			if op == "extrude":
				p.merge({"depth": t.num(a, "depth", 0.001, AiTools.MAX_COORD), "reverse": t.boolean(a, "reverse", false), "midplane": t.boolean(a, "midplane", false)}, true)
			elif op == "revolve":
				p["angle"] = t.num(a, "angle", 0.1, 360.0, 360.0)
		"loft":
			var list := t.ids(a, "sketch_ids", 2, 20)
			for id in list:
				_part()._sketch_of({"sketch_id": id})
			p.merge({"sketches": list, "ruled": t.boolean(a, "ruled", false)}, true)
		"offset":
			p["d"] = t.num(a, "distance", -AiTools.MAX_COORD, AiTools.MAX_COORD)
			if t.errs.is_empty() and absf(float(p["d"])) < 0.001:
				t.errs.append("'distance' must not be 0.")
		"knit":
			p.merge({"solid": t.boolean(a, "make_solid", true), "tol": t.num(a, "tolerance", 0.0001, 10.0, 0.01)}, true)
		"thicken":
			p.merge({"t": t.num(a, "thickness", 0.001, AiTools.MAX_COORD), "flip": t.boolean(a, "flip", false),
				"mid": t.boolean(a, "both_sides", false), "merge": t.boolean(a, "merge", true)}, true)
		"trim":
			p.merge({"plane": t.choice(a, "plane", SketchPlane.STANDARD_IDS), "off": t.num(a, "offset", -AiTools.MAX_COORD, AiTools.MAX_COORD, 0.0),
				"flip": t.boolean(a, "flip", false)}, true)
	if t.errs.is_empty() and op in ["offset", "knit", "thicken", "trim"]:
		var made: bool = (app.doc.features as Array).any(func(f: CadFeature) -> bool: return f.type.begins_with("srf_") and not f.suppressed)
		if not made:
			t.errs.append("There are no surfaces yet. Make one first, for example with operation extrude.")
	if not t.errs.is_empty():
		return t.bad_args()
	var res := await t.add_feature(type, str(Surfaces.LABELS[type]), p)
	if bool(res["isError"]):
		return res
	var m: ModelMesh = app.viewport.model
	var d: Dictionary = JSON.parse_string(res["content"][0]["text"])
	d["total_area_mm2"] = AiTools.r(float(BodyProps.mass(app.doc, m)["area"])) if not m.is_empty() else 0.0
	d["solid_bodies"] = BodyProps.count(m)
	d["surface_faces"] = m.brep_faces.filter(func(i: Dictionary) -> bool: return int(i.get("body", -1)) < 0).size()
	return AiTools.ok(d)


# ---------------------------------------------------------------- analizler

## Yanıt: JSON + (varsa) görüntü
func _with_picture(d: Dictionary, img: Image) -> Dictionary:
	var res := AiTools.ok(d)
	if img != null and not img.is_empty():
		img.convert(Image.FORMAT_RGB8)
		res["content"].append({"type": "image", "data": Marshalls.raw_to_base64(img.save_png_to_buffer()), "mimeType": "image/png"})
	return res


func _colored(a: Dictionary, mesh: ArrayMesh, lines: Array, box: AABB) -> Image:
	var basis := CadCamera.standard_basis("iso")
	if a.get("azimuth") != null or a.get("elevation") != null:
		basis = AiShot.direction_basis(t.num(a, "azimuth", -360.0, 360.0, 0.0), t.num(a, "elevation", -90.0, 90.0, 0.0))
	if not t.errs.is_empty():
		return null
	return await AiShot.render(app, [], {"basis": basis, "box": box.grow(0.5), "colored": mesh, "lines": lines})


func _stress(a: Dictionary) -> Dictionary:
	if t.in_assembly():
		return AiTools.fail("Stress analysis works with one part. Open the part first.")
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var m: ModelMesh = app.viewport.model
	if BodyProps.count(m) == 0:
		return AiTools.fail("There is no solid model yet.")
	t.check_revision(a)
	var fixed := t.ids(a, "fixed_face_ids", 1, 100)
	var raw: Variant = a.get("loads")
	if not (raw is Array) or (raw as Array).is_empty() or (raw as Array).size() > 50:
		t.errs.append("'loads' must be a list of 1 to 50 objects.")
	var mech := Fea.mech_of(app.doc.material)
	var st := {"E": t.num(a, "youngs_modulus_gpa", 0.0001, 10000.0, mech[0]), "nu": t.num(a, "poisson_ratio", 0.0, 0.49, mech[1]),
		"elements": t.integer(a, "elements", 200, 30000, 6000)}
	var limit := t.num(a, "yield_strength_mpa", 0.001, 100000.0, mech[2])
	var show := t.choice(a, "show", ["stress", "displacement"], "stress")
	if not t.errs.is_empty():
		return t.bad_args()
	var loads: Array = []
	for i in (raw as Array).size():
		var ld: Variant = raw[i]
		if not (ld is Dictionary) or (ld.get("force") == null) == (ld.get("push") == null):
			return AiTools.fail("loads[%d] needs face_id and either force [x, y, z] in newtons or push (newtons into the face)." % i)
		var fid := t.integer(ld, "face_id", 0, 1000000)
		if fid in fixed:
			t.errs.append("loads[%d]: this face is also fixed." % i)
		var ref := t.face_ref(fid, ld.get("push") != null) if t.errs.is_empty() else {}
		if not t.errs.is_empty():
			return t.bad_args()
		var v := Vector3.ZERO
		if ld.get("push") != null:
			v = -ModelMesh._v3(ref["n"]).normalized() * t.num(ld, "push", -1e9, 1e9)
		else:
			var q: Array = ld["force"] if ld["force"] is Array and (ld["force"] as Array).size() == 3 else []
			if q.is_empty() or not q.all(func(x: Variant) -> bool: return AiTools.is_num(x) and absf(float(x)) <= 1e9):
				t.errs.append("loads[%d]: force must be [x, y, z] in newtons." % i)
			else:
				v = ModelMesh._v3(q)
		if t.errs.is_empty() and v.length() < 1e-9:
			t.errs.append("loads[%d]: the force must not be 0." % i)
		if not t.errs.is_empty():
			return t.bad_args()
		loads.append({"face": ref, "force": [v.x, v.y, v.z]})
	var fix := t.face_refs(fixed)
	if not t.errs.is_empty():
		return t.bad_args()
	var res := await _check().ask("fea", {"E": float(st["E"]) * 1000.0, "nu": st["nu"], "elements": st["elements"], "fixtures": fix, "loads": loads})
	if not bool(res.get("ok", false)):
		return AiTools.fail("The analysis failed: " + str(res.get("error", "")))
	var r := Fea.parse(res)
	var vm := float(r["vm_max"])
	if float(r["u_max"]) > m.aabb.size.length() * 10.0:
		return AiTools.fail("The part is not held well enough (the result is unstable). Fix more faces, and make sure that all loaded bodies are connected to a fixed face.")
	var d := {"max_von_mises_mpa": AiTools.r(vm), "max_displacement_mm": snappedf(float(r["u_max"]), 1e-6), "elements": int(r["elements"]),
		"yield_strength_mpa": limit, "safety_factor": AiTools.r(limit / vm) if vm > 1e-9 else null,
		"youngs_modulus_gpa": st["E"], "poisson_ratio": st["nu"], "max_stress_at": AiTools.a3(r["vm_max_at"]),
		"reaction_force_n": AiTools.a3(r["reaction"]),
		"note": "Approximate linear static result on a block mesh: peaks at holes and sharp inner corners depend on the number of elements. Repeat with more elements to see if the result settles. This is for early sizing and does not replace an engineer's check."}
	if app.doc.material == "" and a.get("youngs_modulus_gpa") == null:
		d["warning"] = "No material is set, so AISI 1020 steel was used."
	elif BodyProps.has_materials(app.doc):
		d["warning"] = "One material is used for all bodies (%s), also where bodies have their own material." % AiTools.english(app.doc.material if app.doc.material != "" else "Düz Karbon Çelik (AISI 1020)")
	if vm > limit:
		d["result"] = "The highest stress is above the yield strength."
	if not t.boolean(a, "picture", true):
		return AiTools.ok(d)
	var size := m.aabb.size.length()
	var grow := size * 0.08 / float(r["u_max"]) if float(r["u_max"]) > 1e-12 else 0.0
	var cm := Fea.colored_mesh(m, r, "vm" if show == "stress" else "disp", grow)
	d["picture"] = "%s from blue (0) to red (%s %s); the deformation is enlarged %s times." % ["von Mises stress" if show == "stress" else "Displacement",
		str(snappedf(float(cm["max"]), 1e-6)), "MPa" if show == "stress" else "mm", str(snappedf(grow, 0.1))]
	return _with_picture(d, await _colored(a, cm["mesh"], [], m.aabb.grow(size * 0.08)))


func _draft(a: Dictionary) -> Dictionary:
	if t.in_assembly():
		return AiTools.fail("Draft analysis works with one part. Open the part first.")
	var pull := t.direction(a, "direction", Vector3.UP)
	var least := t.num(a, "min_angle", 0.0, 45.0, 1.0)
	if not t.errs.is_empty():
		return t.bad_args()
	var m: ModelMesh = app.viewport.model
	if m.is_empty():
		return AiTools.fail("There is no model yet.")
	var r := Fea.draft_analysis(m, pull, least)
	var need := {}
	for ti in m.tri_count():
		if ti < m.tri_face.size() and absf(rad_to_deg(asin(clampf(m.normals[ti].dot(pull), -1.0, 1.0)))) <= least:
			need[m.tri_face[ti]] = float(need.get(m.tri_face[ti], 0.0)) + m.areas[ti]
	var faces: Array = []
	for fid: int in need:
		if fid >= 0 and need[fid] > 1e-4:
			faces.append(fid)
	faces.sort()
	var d := {"direction": AiTools.a3(pull), "min_angle": least, "positive_percent": AiTools.r(float(r["pos"]) * 100.0),
		"negative_percent": AiTools.r(float(r["neg"]) * 100.0), "needs_draft_percent": AiTools.r(float(r["need"]) * 100.0),
		"faces_that_need_draft": faces.slice(0, 200), "revision": t.revision, "parting_line_edges": (r["lines"] as Array).size()}
	if not t.boolean(a, "picture", true):
		return AiTools.ok(d)
	d["picture"] = "Green: faces the pull direction. Red: faces the other way. Yellow: needs draft. Blue lines: possible parting line."
	var lines: Array = (r["lines"] as Array).map(func(s: Array) -> Array: return [s[0], s[1], Color(0.1, 0.2, 1.0)])
	return _with_picture(d, await _colored(a, Fea.tri_color_mesh(m, r["colors"]), lines, m.aabb))


# ---------------------------------------------------------------- G-kod

func _gcode(a: Dictionary) -> Dictionary:
	var f := _part()._closed_sketch(a)
	var n := t.file_arg(a, "nc")
	var overwrite := t.boolean(a, "overwrite", false)
	var tool := t.num(a, "tool_diameter", 0.05, 500.0)
	var p := {"op": t.choice(a, "operation", CAM_OPS.keys()), "tool": tool, "depth": t.num(a, "depth", 0.01, 1000.0),
		"step": t.num(a, "step_down", 0.01, 1000.0), "stepover": t.num(a, "stepover_percent", 5.0, 100.0, 45.0),
		"feed": t.num(a, "feed", 1.0, 100000.0), "plunge": t.num(a, "plunge_feed", 1.0, 100000.0), "rpm": t.num(a, "spindle_rpm", 1.0, 200000.0),
		"safe": t.num(a, "safe_height", 0.1, 1000.0, 5.0), "z0": t.choice(a, "z_zero", ["top", "sketch"], "top")}
	if t.errs.is_empty() and float(p["depth"]) / float(p["step"]) > 500.0:
		t.errs.append("That would be more than 500 passes. Use a larger step_down.")
	if not t.errs.is_empty():
		return t.bad_args()
	var tp := Cam.toolpaths(f.sketch, p)
	if tp.has("error"):
		return AiTools.fail("No toolpath was made: the tool may be too large, or the sketch has no contour for this operation (inside needs holes).")
	var points := 0
	for path in tp["paths"]:
		points += (path as PackedVector2Array).size()
	if points * ceilf(float(p["depth"]) / float(p["step"])) > 500000.0:
		return AiTools.fail("The G-code would be too large. Use a larger step_down or stepover_percent.")
	var res := Cam.gcode(tp["paths"], p, app.doc.part_name)
	var lo := Vector2(INF, INF)
	var hi := -lo
	for path in tp["paths"]:
		for q in path as PackedVector2Array:
			lo = lo.min(q)
			hi = hi.max(q)
	var out := t.output_file(n, overwrite)
	if out.has("error"):
		return AiTools.fail(out["error"])
	var fa := FileAccess.open(str(out["path"]), FileAccess.WRITE)
	if fa == null:
		AiTools.restore(out)
		return AiTools.fail("The file could not be written.")
	fa.store_string(str(res["gcode"]))
	fa.close()
	return _saved(out, {"toolpaths": (tp["paths"] as Array).size(), "passes": int(res["passes"]), "cut_length_mm": AiTools.r(float(res["length"])),
		"estimated_minutes": AiTools.r(float(res["time_min"])), "x_range": [AiTools.r(lo.x), AiTools.r(hi.x)], "y_range": [AiTools.r(lo.y), AiTools.r(hi.y)],
		"z_range": [AiTools.r(-float(p["depth"])), AiTools.r(float(p["safe"]))],
		"warning": "X and Y are the sketch axes and the path is the middle of the tool. There is no ramp, tool change or cutter compensation. The user must check the G-code in a simulator, and check the clamps, zero point and cutting values before running it on a machine."})


# ---------------------------------------------------------------- konfigürasyonlar

func _config_info(c: Dictionary) -> Dictionary:
	var vals := {}
	var sup: Array = []
	for k in c["params"]:
		if str(k).begins_with(Configs.SUP):
			if float(c["params"][k]) > 0.5:
				sup.append(str(k).trim_prefix(Configs.SUP))
		elif vals.size() < 200:
			vals[k] = AiTools.r(float(c["params"][k]))
	return {"name": str(c["name"]), "active": str(c["name"]) == app.doc.active_config, "values": vals, "suppressed_features": sup}


func _config_list() -> Dictionary:
	var doc: CadDocument = app.doc
	if doc.configs.is_empty():
		return {"configurations": [], "available_values": _config_info({"name": "", "params": Configs.capture(doc)})["values"],
			"note": "There are no configurations yet. add makes the first one (and keeps the current values as 'Varsayılan')."}
	# Etkin konfigürasyonun değerleri belgedekilerdir
	var out: Array = []
	for c in doc.configs.slice(0, 50):
		out.append(_config_info({"name": c["name"], "params": Configs.capture(doc) if str(c["name"]) == doc.active_config else c["params"]}))
	return {"configurations": out}


## values {ad: sayı} ve suppress {özellik kimliği: true/false} -> konfigürasyon parametreleri
func _config_params(a: Dictionary) -> Dictionary:
	var doc: CadDocument = app.doc
	var known := Configs.capture(doc)
	var out := {}
	var vals: Variant = a.get("values", {})
	if not (vals is Dictionary) or (vals as Dictionary).size() > 200:
		t.errs.append("'values' must be an object such as {\"D1@Taslak1\": 20}.")
		return out
	for k in vals:
		if not known.has(k) or str(k).begins_with(Configs.SUP):
			t.errs.append("There is no value '%s' (see action list)." % AiBridge.clean_name(str(k)))
			return out
		if not AiTools.is_num(vals[k]) or absf(float(vals[k])) < 0.001 or absf(float(vals[k])) > AiTools.MAX_COORD:
			t.errs.append("The value of '%s' must be a number." % AiBridge.clean_name(str(k)))
			return out
		out[str(k)] = float(vals[k])
	for key in ["suppress_ids", "unsuppress_ids"]:
		for id in t.ids(a, key, 0, 200):
			var f := doc.get_feature(id)
			if f == null or not known.has(Configs.SUP + f.name):
				t.errs.append("Feature %d cannot be suppressed in a configuration." % id)
				return out
			out[Configs.SUP + f.name] = 1.0 if key == "suppress_ids" else 0.0
	return out


func _config_name(a: Dictionary) -> String:
	var n := t.text(a, "name", 40)
	if t.errs.is_empty() and (n.left(1) in ["=", "+", "-", "@"] or n.contains(";") or n.contains("\"")):
		t.errs.append("A configuration name cannot start with =, +, - or @, or contain ; or quotation marks.")
	return n


func _configs(a: Dictionary) -> Dictionary:
	var doc: CadDocument = app.doc
	var act := t.choice(a, "action", ["list", "add", "set", "activate", "delete", "export_table", "import_table"])
	if not t.errs.is_empty():
		return t.bad_args()
	if act == "list":
		return AiTools.ok(_config_list())
	if act in ["export_table", "import_table"]:
		return await _config_table(a, act)
	var n := _config_name(a)
	var vals := _config_params(a) if act in ["add", "set"] else {}
	var exists := not Configs.find(doc, n).is_empty()
	if t.errs.is_empty():
		if act == "add" and (exists or (doc.configs.is_empty() and n == "Varsayılan")):
			t.errs.append("This name is already used.")
		elif act == "add" and doc.configs.size() >= 100:
			t.errs.append("There are already 100 configurations.")
		elif act != "add" and not exists:
			t.errs.append("There is no configuration with this name (see action list).")
		elif act == "delete" and (n == doc.active_config or doc.configs.size() < 2):
			t.errs.append("The active configuration cannot be deleted. Activate another one first.")
		elif act == "set" and vals.is_empty():
			t.errs.append("Give values, suppress_ids or unsuppress_ids.")
	if not t.errs.is_empty():
		return t.bad_args()
	var change := func() -> int:
		match act:
			"add":
				Configs.add(doc, n)
				(Configs.find(doc, n)["params"] as Dictionary).merge(vals, true)
				Configs.apply(doc, vals)
			"set":
				(Configs.find(doc, n)["params"] as Dictionary).merge(vals, true)
				if n == doc.active_config:
					Configs.apply(doc, vals)
			"activate":
				Configs.activate(doc, n)
			"delete":
				Configs.remove(doc, n)
		return 0
	var res := await t.apply(change)
	if bool(res["isError"]):
		return res
	return AiTools.ok((JSON.parse_string(res["content"][0]["text"]) as Dictionary).merged(_config_list()))


func _config_table(a: Dictionary, act: String) -> Dictionary:
	var doc: CadDocument = app.doc
	if act == "export_table":
		var n := t.file_arg(a, "csv")
		var overwrite := t.boolean(a, "overwrite", false)
		if not t.errs.is_empty():
			return t.bad_args()
		if doc.configs.is_empty():
			return AiTools.fail("There are no configurations yet.")
		var out := t.output_file(n, overwrite)
		if out.has("error"):
			return AiTools.fail(out["error"])
		Configs.write_csv(doc, str(out["path"]))
		return _saved(out, {"note": "The table uses the display units of the part."})
	var p := t.input_file(a, "name", ["csv"])
	if not t.errs.is_empty():
		return t.bad_args()
	var got := {}
	var change := func() -> int:
		got.merge(Configs.read_csv(doc, p), true)
		return 0
	var res := await t.apply(change)
	if bool(res["isError"]):
		return res
	if got.has("error"):
		doc.undo()
		doc._redo.pop_back()
		await t.settle()
		return AiTools.fail("This table could not be read. It needs a header line and one line for each configuration (see export_table).")
	return AiTools.ok((JSON.parse_string(res["content"][0]["text"]) as Dictionary).merged({"read_configurations": got["configs"]}).merged(_config_list()))
