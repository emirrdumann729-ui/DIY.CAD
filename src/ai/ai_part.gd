class_name AiPart
extends RefCounted
## Yapay zekâ komutları: parça modelleme (taslaklar, ölçüler ve kısıtlar, özellikler, gövdeler, düzlemler, denklemler).

const PATTERN_SEEDS := ["extrude", "revolve", "sweep", "loft", "hole"]
const HOLE_TYPES := {"clearance": "simple", "counterbore": "cbore", "countersink": "csink", "tapped": "tap"}
const PATH_TYPES := ["sketch", "sketch3d", "helix", "projcurve"]
const OPERATIONS := ["add", "cut", "new_body"]

## Özellik türü -> {araç parametresi: CadFeature.params anahtarı}. get_state gösterir, edit_feature ve set_equation kullanır.
const FIELDS := {
	"extrude": {"depth": "depth", "depth2": "depth2", "thin": "thin", "face_offset": "face_off", "reverse": "reverse"},
	"revolve": {"angle": "angle", "reverse": "reverse"},
	"fillet": {"radius": "r", "end_radius": "r2"},
	"chamfer": {"distance": "d", "distance2": "d2", "angle": "angle"},
	"shell": {"thickness": "t"},
	"hole": {"depth": "depth"},
	"lpattern": {"spacing": "spacing1", "count": "count1", "reverse": "rev1", "spacing2": "spacing2", "count2": "count2", "reverse2": "rev2"},
	"cpattern": {"count": "count", "angle": "angle"},
	"cvpattern": {"count": "count", "spacing": "spacing"},
	"dome": {"height": "height"},
	"wrap": {"depth": "depth"},
	"emboss": {"depth": "depth", "reverse": "reverse"},
	"sm_base": {"thickness": "T", "bend_radius": "R", "k_factor": "K", "depth": "depth", "reverse": "reverse", "flip": "flip"},
	"sm_edge": {"length": "L", "angle": "A", "bend_radius": "R", "start_gap": "off1", "end_gap": "off2", "flip": "flip"},
	"weld": {"rotation": "rot"},
	"srf_extrude": {"depth": "depth", "reverse": "reverse"},
	"srf_revolve": {"angle": "angle"},
	"srf_offset": {"offset": "d"},
	"srf_thicken": {"thickness": "t", "flip": "flip"},
	"srf_trim": {"offset": "off", "flip": "flip"},
	"refplane": {"offset": "dist", "angle": "angle"},
	"helix": {"pitch": "pitch", "turns": "turns", "height": "height"},
	"draft": {"angle": "angle", "reverse": "reverse"},
	"rib": {"thickness": "t"},
	"move_body": {"angle": "angle"},
	"split": {"offset": "offset"},
}

const RELATIONS := ["horizontal", "vertical", "parallel", "perpendicular", "collinear", "equal", "concentric", "tangent",
	"coincident", "midpoint", "symmetric", "fix"]

const ENDS := {"blind": "blind", "midplane": "midplane", "through": "through", "to_next": "next", "to_vertex": "vertex",
	"to_face": "face", "offset_from_face": "face_offset"}
const THIN_SIDES := {"middle": "mid", "side_1": "a", "side_2": "b"}

const HANDLERS := {
	"shape_face": ["_shape_face", "part"], "custom_pattern": ["_custom_pattern", "part"],
	"create_reference": ["_create_reference", "part"], "arrange_features": ["_arrange_features", "part"],
	"set_units": ["_set_units", "part"],
	"create_sketch": ["_create_sketch", "part"], "update_sketch": ["_update_sketch", "part"], "move_sketch": ["_move_sketch", "part"],
	"get_sketch": ["_get_sketch", "read"], "edit_constraints": ["_edit_constraints", "part"],
	"extrude": ["_extrude", "part"], "revolve": ["_revolve", "part"], "sweep": ["_sweep", "part"], "loft": ["_loft", "part"],
	"create_path": ["_create_path", "part"], "create_helix": ["_create_helix", "part"], "external_thread": ["_external_thread", "part"],
	"fillet": ["_fillet", "part"], "chamfer": ["_chamfer", "part"], "shell": ["_shell", "part"], "draft": ["_draft", "part"],
	"rib": ["_rib", "part"], "hole": ["_hole", "part"], "linear_pattern": ["_linear_pattern", "part"],
	"circular_pattern": ["_circular_pattern", "part"], "mirror": ["_mirror", "part"],
	"create_plane": ["_create_plane", "part"], "create_axis": ["_create_axis", "part"],
	"set_body": ["_set_body", "part"], "move_body": ["_move_body", "part"], "combine_bodies": ["_combine_bodies", "part"],
	"split_body": ["_split_body", "part"], "import_model": ["_import_model", "part"],
	"edit_feature": ["_edit_feature", "part"], "suppress_feature": ["_suppress_feature", "part"],
	"delete_feature": ["_delete_feature", "part"], "set_material": ["_set_material", "part"],
	"set_variable": ["_set_variable", "part"], "set_equation": ["_set_equation", "part"],
}

var t: AiTools
var app: Node


func _init(tools: AiTools) -> void:
	t = tools
	app = tools.app


# ---------------------------------------------------------------- bilgi

func feature_info(f: CadFeature) -> Dictionary:
	var d := {"id": f.id, "name": f.name, "type": f.type}
	if f.suppressed:
		d["suppressed"] = true
	if f.error != "":
		d["error"] = f.error
	if f.is_sketch() and f.sketch != null and f.plane != null:
		d.merge(_sketch_info(f))
		return d
	if f.type == "refplane" and f.plane != null:
		d["plane"] = plane_info(f.plane)
	if f.type == "refaxis":
		var ax := RefGeom.axis_of(app.doc, f)
		if not ax.is_empty():
			d["axis"] = {"point": AiTools.a3(ax["o"]), "direction": AiTools.a3(ax["d"])}
	if f.params.has("sketch"):
		d["sketch_id"] = f.sketch_ref()
	if f.params.get("sketches") is Array:
		d["sketch_ids"] = f.params["sketches"]
	if f.params.get("path") is Dictionary and (f.params["path"] as Dictionary).has("id"):
		d["path_id"] = int(f.params["path"]["id"])
	if f.params.get("features") is Array and not (f.params["features"] as Array).is_empty():
		d["feature_ids"] = f.params["features"]
	if f.type in ["extrude", "revolve", "sweep", "loft"]:
		d["operation"] = "cut" if f.is_cut() else ("add" if bool(f.params.get("merge", true)) else "new_body")
	if f.type in ["extrude", "hole"]:
		var end := str(f.params.get("end", "blind"))
		d["end"] = str(ENDS.find_key(end)) if ENDS.values().has(end) else end
	if f.type == "extrude" and bool(f.params.get("dir2", false)):
		d["end2"] = str(ENDS.find_key(str(f.params.get("end2", "blind"))))
	if f.params.get("guide") is Dictionary and (f.params["guide"] as Dictionary).has("id"):
		d["guide_id"] = int(f.params["guide"]["id"])
	if f.params.get("curve") is Dictionary and (f.params["curve"] as Dictionary).has("id"):
		d["path_id"] = int(f.params["curve"]["id"])
	for k in {"wtype": "style", "etype": "style", "ptype": "profile", "psize": "size", "corner": "corner"}:
		if f.params.has(k):
			d[{"wtype": "style", "etype": "style", "ptype": "profile", "psize": "size", "corner": "corner"}[k]] = str(f.params[k])
	if f.type == "sm_base" and bool(f.params.get("flat", false)):
		d["flat_pattern_shown"] = true
	if f.type == "refpoint":
		d["point"] = AiTools.a3(RefGeom.point_of(f))
	if f.type == "refcsys":
		var cs := RefGeom.csys_of(app.doc, f)
		if not cs.is_empty():
			d.merge({"origin": AiTools.a3(cs["o"]), "x_axis": AiTools.a3(cs["x"]), "y_axis": AiTools.a3(cs["y"]), "z_axis": AiTools.a3(cs["z"])})
	if f.type == "hole":
		d["size"] = str(f.params.get("size", ""))
	var exprs := Equations.feature_exprs(f)
	var fields := _fields(f)
	for key in fields:
		var pk := str(fields[key])
		if f.params.has(pk):
			var v: Variant = f.params[pk]
			d[key] = AiTools.r(float(v)) if v is float else v
			if exprs.has(pk):
				d[key + "_equation"] = exprs[pk]
	return d


## Bu özellikte gerçekten kullanılan alanlar
func _fields(f: CadFeature) -> Dictionary:
	var out: Dictionary = (FIELDS.get(f.type, {}) as Dictionary).duplicate()
	match f.type:
		"extrude":
			var end := str(f.params.get("end", "blind"))
			if not end in ["blind", "midplane"]:
				out.erase("depth")
			if end != "face_offset":
				out.erase("face_offset")
			if not bool(f.params.get("dir2", false)) or str(f.params.get("end2", "blind")) != "blind":
				out.erase("depth2")
			if float(f.params.get("thin", 0.0)) <= 0.0:
				out.erase("thin")
		"lpattern":
			if not bool(f.params.get("use2", false)):
				for k in ["spacing2", "count2", "reverse2"]:
					out.erase(k)
		"cvpattern":
			if bool(f.params.get("equal", true)):
				out.erase("spacing")
		"wrap":
			if str(f.params.get("wtype", "")) == "scribe":
				out.clear()
		"sm_edge":
			if float(f.params.get("R", -1.0)) <= 0.0:
				out.erase("bend_radius")
		"refplane":
			out.erase("angle" if str(f.params.get("mode", "offset")) != "angle" else "offset")
			if not str(f.params.get("mode", "offset")) in ["offset", "angle"]:
				out.clear()
		"fillet":
			if not bool(f.params.get("variable", false)):
				out.erase("end_radius")
		"chamfer":
			var md := str(f.params.get("mode", "equal"))
			if md != "dist2":
				out.erase("distance2")
			if md != "angle":
				out.erase("angle")
		"helix":
			match str(f.params.get("mode", "pitch_turns")):
				"pitch_turns":
					out.erase("height")
				"height_turns":
					out.erase("pitch")
				"height_pitch":
					out.erase("turns")
	return out


static func plane_info(pl: SketchPlane) -> Dictionary:
	return {"origin": AiTools.a3(pl.origin), "x_axis": AiTools.a3(pl.x_dir), "y_axis": AiTools.a3(pl.y_dir), "normal": AiTools.a3(pl.normal())}


func _sketch_info(f: CadFeature) -> Dictionary:
	var closed := 0
	if not f.sketch.is_empty():
		closed = (f.sketch.extract_profiles()["loops"] as Array).size()
	var d := {"entity_count": f.sketch.entities.size(), "closed_profiles": closed, "plane": plane_info(f.plane)}
	if f.plane.ref >= 0:
		d["plane_id"] = f.plane.ref
	var dims := 0
	for c in f.sketch.constraints:
		dims += int(Sketch.is_dimension(c))
	if dims > 0:
		d["dimensions"] = dims
	return d


# ---------------------------------------------------------------- taslaklar

func _sketch_of(a: Dictionary, key := "sketch_id") -> CadFeature:
	var f := t.feature_of(a, key)
	if f == null:
		return null
	if not f.is_sketch() or f.sketch == null:
		t.errs.append("There is no 2D sketch with id %d." % f.id)
		return null
	return f


func _closed_sketch(a: Dictionary, key := "sketch_id") -> CadFeature:
	var f := _sketch_of(a, key)
	if f != null and (f.sketch.is_empty() or (f.sketch.extract_profiles()["loops"] as Array).is_empty()):
		t.errs.append("Sketch %d has no closed profile." % f.id)
	return f


## plane + offset | plane_id | face_id + revision. required değilse ve hiçbiri verilmediyse null.
func _sketch_plane(a: Dictionary, required: bool) -> SketchPlane:
	var given := 0
	for k in ["plane", "plane_id", "face_id"]:
		given += int(a.get(k) != null)
	if given > 1:
		t.errs.append("Use only one of plane, plane_id and face_id.")
		return null
	if a.get("offset") != null and a.get("plane") == null:
		t.errs.append("'offset' can only be used with plane. For an offset from another plane, use create_plane.")
		return null
	if a.get("face_id") != null:
		var why := t.brep_problem()
		if why != "":
			t.errs.append(why)
			return null
		t.check_revision(a)
		var fid := t.integer(a, "face_id", 0, 1000000)
		if not t.errs.is_empty():
			return null
		var ref := t.face_ref(fid, true)
		if not t.errs.is_empty():
			return null
		var pf := SketchPlane.from_face(ModelMesh._v3(ref["p"]), ModelMesh._v3(ref["n"]), "Yüzey")
		pf.support = {"name": ref["name"], "p": ref["p"], "n": ref["n"]}
		return pf
	if a.get("plane_id") != null:
		var v := t.plane_value(a)
		var rp := RefGeom.resolve_plane(app.doc, v) if t.errs.is_empty() else null
		if rp == null:
			if t.errs.is_empty():
				t.errs.append("This plane is not valid.")
			return null
		var pr := SketchPlane.make(rp.name, rp.origin, rp.x_dir, rp.y_dir)
		pr.ref = int(v.substr(3))
		return pr
	if given == 0 and not required:
		return null
	var pl := SketchPlane.standard(t.choice(a, "plane", SketchPlane.STANDARD_IDS))
	var off := t.num(a, "offset", -AiTools.MAX_COORD, AiTools.MAX_COORD, 0.0)
	if off != 0.0:
		pl = SketchPlane.make("%s + %s" % [pl.name, str(off)], pl.origin + pl.normal() * off, pl.x_dir, pl.y_dir)
	return pl


func _create_sketch(a: Dictionary) -> Dictionary:
	var pl := _sketch_plane(a, true)
	var sk := build_sketch(a.get("entities"), t.errs)
	if not t.errs.is_empty():
		return t.bad_args()
	var doc: CadDocument = app.doc
	var change := func() -> int:
		var f := doc.new_feature("sketch", "Taslak")
		f.plane = pl
		f.sketch = sk
		doc.add_feature(f)
		return f.id
	return await t.apply(change, _profile_note(sk))


func _update_sketch(a: Dictionary) -> Dictionary:
	var f := _sketch_of(a)
	var sk := build_sketch(a.get("entities"), t.errs)
	if not t.errs.is_empty():
		return t.bad_args()
	for c in f.sketch.constraints:
		if Sketch.is_dimension(c):
			return AiTools.fail("This sketch has dimensions, which would be lost. Change them with edit_constraints, or remove them first.")
	var change := func() -> int:
		f.sketch = sk
		return f.id
	return await t.apply(change, _profile_note(sk))


## Taslağı başka düzleme alır, düzlem içinde kaydırır ve / veya döndürür
func _move_sketch(a: Dictionary) -> Dictionary:
	var f := _sketch_of(a)
	var pl := _sketch_plane(a, false)
	var rot := t.num(a, "rotate", -360.0, 360.0, 0.0)
	var mv: Variant = AiTools.vec2(a.get("translate", [0, 0]))
	if mv == null:
		t.errs.append("'translate' must be [x, y].")
	if not t.errs.is_empty():
		return t.bad_args()
	var moves: bool = rot != 0.0 or (mv as Vector2) != Vector2.ZERO
	if pl == null and not moves:
		return AiTools.fail("Give a new plane, translate or rotate.")
	if pl != null and pl.ref >= 0 and app.doc.index_of(pl.ref) > app.doc.index_of(f.id):
		return AiTools.fail("That plane comes after the sketch in the feature list, so the sketch cannot use it.")
	var sk := f.sketch.clone()
	if moves:
		for c in sk.constraints.duplicate():
			var kind := str(c["type"])
			if rot != 0.0 and kind in ["hdistance", "vdistance"]:
				return AiTools.fail("This sketch has horizontal or vertical dimensions, so it cannot be rotated. Remove them with edit_constraints first.")
			if kind == "fix" or Sketch.ORIGIN in Sketch.constraint_points(c):
				return AiTools.fail("This sketch is tied to its origin, so it cannot be moved. Remove that relation with edit_constraints (get_sketch shows it) first.")
			if rot != 0.0 and kind in ["horizontal", "vertical"]:
				sk.remove_constraint(int(c["id"]))
		for e in sk.entities:
			if Sketch.ORIGIN in Sketch.entity_point_ids(e):
				return AiTools.fail("A shape in this sketch uses the sketch origin as a point, so it cannot be moved.")
		if rot != 0.0:
			# Dikdörtgenler eğik olabilir: yatay / dikey ilişkiler yerine diklik
			for g in sk.groups.keys():
				if str(sk.groups[g].get("type", "")) == "rect":
					var lines: Array = []
					for e in sk.entities:
						if int(e.get("group", 0)) == int(g):
							e["group"] = 0
							lines.append(int(e["id"]))
					for k in mini(lines.size() - 1, 3):
						sk.add_constraint({"type": "perpendicular", "e1": lines[k], "e2": lines[k + 1]})
					sk.groups.erase(g)
		var ang := deg_to_rad(rot)
		for pid in sk.points:
			if pid != Sketch.ORIGIN:
				sk.points[pid] = (sk.points[pid] as Vector2).rotated(ang) + (mv as Vector2)
	var change := func() -> int:
		if pl != null:
			f.plane = pl
		f.sketch = sk
		return f.id
	return await t.apply(change)


static func _profile_note(sk: Sketch) -> Dictionary:
	if (sk.extract_profiles()["loops"] as Array).is_empty():
		return {"warning": "This sketch has no closed profile. It can be used as a path, but it cannot be extruded or revolved."}
	return {}


## Şekil listesinden taslak kurar; hatalar errs'e yazılır. Aynı yerdeki uç noktalar ortak kullanılır.
static func build_sketch(entities: Variant, errs: PackedStringArray) -> Sketch:
	var sk := Sketch.new()
	if not (entities is Array) or (entities as Array).is_empty() or (entities as Array).size() > 300:
		errs.append("'entities' must be a list of 1 to 300 shapes.")
		return sk
	var cache := {}
	var total := 0
	for i in (entities as Array).size():
		var e: Variant = entities[i]
		if not (e is Dictionary):
			errs.append("entities[%d] must be an object." % i)
			return sk
		for key in ["segments", "points"]:
			if e.get(key) is Array:
				total += (e[key] as Array).size()
		var msg := "The sketch has too many points." if total > 3000 else _add_entity(sk, e, cache)
		if msg != "":
			errs.append("entities[%d]: %s" % [i, msg])
			return sk
	return sk


static func _pt(sk: Sketch, p: Vector2, cache: Dictionary) -> int:
	var key := Vector2i((p * 10000.0).round())
	if not cache.has(key):
		cache[key] = sk.add_point(p)
	return cache[key]


static func _size(e: Dictionary, key: String) -> float:
	var v: Variant = e.get(key)
	return float(v) if AiTools.is_num(v) and float(v) >= 0.001 and float(v) <= AiTools.MAX_COORD else 0.0


## Dönüş: hata metni ya da ""
static func _add_entity(sk: Sketch, e: Dictionary, cache: Dictionary) -> String:
	var c: Variant = AiTools.vec2(e.get("center"))
	match str(e.get("type", "")):
		"rectangle":
			var w := _size(e, "width")
			var h := _size(e, "height")
			var rot: Variant = e.get("rotation", 0.0)
			if c == null or w <= 0.0 or h <= 0.0 or not AiTools.is_num(rot):
				return "a rectangle needs center [x, y], width and height (at least 0.001); rotation is in degrees."
			var ce: Vector2 = c
			var hw := Vector2(w, h) * 0.5
			var turn := fposmod(float(rot), 180.0)
			if is_equal_approx(turn, 90.0):
				hw = Vector2(hw.y, hw.x)
				turn = 0.0
			if is_zero_approx(turn) or is_equal_approx(turn, 180.0):
				sk.add_rect([sk.add_point(ce - hw), sk.add_point(ce + Vector2(hw.x, -hw.y)), sk.add_point(ce + hw), sk.add_point(ce + Vector2(-hw.x, hw.y))])
				return ""
			var pr: Array = []
			for q: Vector2 in [-hw, Vector2(hw.x, -hw.y), hw, Vector2(-hw.x, hw.y)]:
				pr.append(sk.add_point(ce + q.rotated(deg_to_rad(float(rot)))))
			var ln: Array = []
			for k in 4:
				ln.append(sk.add_line(pr[k], pr[(k + 1) % 4]))
			for k in 3:
				sk.add_constraint({"type": "perpendicular", "e1": ln[k], "e2": ln[k + 1]})
		"circle":
			var rad := _size(e, "radius")
			if c == null or rad <= 0.0:
				return "a circle needs center [x, y] and radius (at least 0.001)."
			sk.add_circle(sk.add_point(c), rad, bool(e.get("construction", false)))
		"polygon":
			var rp := _size(e, "radius")
			var n: Variant = e.get("sides")
			var ang: Variant = e.get("angle", 90.0)
			if c == null or rp <= 0.0 or not AiTools.is_num(n) or float(n) != floorf(float(n)) or float(n) < 3.0 or float(n) > 100.0 or not AiTools.is_num(ang):
				return "a polygon needs center [x, y], radius and sides (3 to 100)."
			var pts: Array = []
			for k in int(n):
				var tt := deg_to_rad(float(ang)) + TAU * k / int(n)
				pts.append(_pt(sk, (c as Vector2) + Vector2(cos(tt), sin(tt)) * rp, cache))
			for k in pts.size():
				if pts[k] == pts[(k + 1) % pts.size()]:
					return "the shape is too small."
				sk.add_line(pts[k], pts[(k + 1) % pts.size()])
		"slot":
			var s: Variant = AiTools.vec2(e.get("start"))
			var t2: Variant = AiTools.vec2(e.get("end"))
			var ws := _size(e, "width")
			if s == null or t2 == null or ws <= 0.0 or (s as Vector2).distance_to(t2) < 0.001:
				return "a slot needs two different points, start and end (in any direction), and width."
			var a2: Vector2 = s
			var b2: Vector2 = t2
			var d := (b2 - a2).normalized()
			var nr := Vector2(-d.y, d.x) * ws * 0.5
			var p1 := sk.add_point(a2 - nr)
			var p2 := sk.add_point(b2 - nr)
			var p3 := sk.add_point(b2 + nr)
			var p4 := sk.add_point(a2 + nr)
			sk.add_line(p1, p2)
			sk.add_arc(sk.add_point(b2), p2, p3)
			sk.add_line(p3, p4)
			sk.add_arc(sk.add_point(a2), p4, p1)
		"line":
			var l1: Variant = AiTools.vec2(e.get("start"))
			var l2: Variant = AiTools.vec2(e.get("end"))
			if l1 == null or l2 == null or (l1 as Vector2).distance_to(l2) < 0.001:
				return "a line needs two different points, start and end."
			sk.add_line(_pt(sk, l1, cache), _pt(sk, l2, cache), bool(e.get("construction", false)))
		"spline":
			var raw: Variant = e.get("points")
			if not (raw is Array) or (raw as Array).size() < 3 or (raw as Array).size() > 500:
				return "a spline needs 3 to 500 points."
			var pids: Array = []
			for q in raw:
				var v: Variant = AiTools.vec2(q)
				if v == null:
					return "every point must be [x, y]."
				var id := _pt(sk, v, cache)
				if not pids.is_empty() and pids[pids.size() - 1] == id:
					return "two neighbouring points are the same."
				pids.append(id)
			sk.add_spline(pids, bool(e.get("construction", false)))
		"ellipse":
			var rx := _size(e, "radius_x")
			var ry := _size(e, "radius_y")
			var er: Variant = e.get("rotation", 0.0)
			if c == null or rx <= 0.0 or ry <= 0.0 or not AiTools.is_num(er):
				return "an ellipse needs center [x, y], radius_x and radius_y (at least 0.001); rotation is in degrees."
			var dir := deg_to_rad(float(er)) + (0.0 if rx >= ry else PI * 0.5)      # büyük eksen yönü
			sk.add_ellipse(sk.add_point(c), sk.add_point((c as Vector2) + Vector2.from_angle(dir) * maxf(rx, ry)), minf(rx, ry),
				bool(e.get("construction", false)))
		"parabola":
			var pv: Variant = AiTools.vec2(e.get("vertex"))
			var pf: Variant = AiTools.vec2(e.get("focus"))
			var half := _size(e, "half_width")
			if pv == null or pf == null or half <= 0.0 or (pv as Vector2).distance_to(pf) < 0.001:
				return "a parabola needs two different points, vertex and focus, and half_width (from the axis to each end)."
			var fl := (pv as Vector2).distance_to(pf)
			var u := ((pf as Vector2) - (pv as Vector2)) / fl
			var fr := {"v": pv, "u": u, "w": Vector2(-u.y, u.x), "fl": fl}
			var ea := _pt(sk, Sketch.parabola_point(fr, -half), cache)
			var eb := _pt(sk, Sketch.parabola_point(fr, half), cache)
			sk.add_parabola(sk.add_point(pv), sk.add_point(pf), ea, eb, bool(e.get("construction", false)))
			if e.get("closed") == true:
				sk.add_line(eb, ea)
		"text":
			var tp: Variant = AiTools.vec2(e.get("position", [0, 0]))
			var th := _size(e, "height")
			var tx: Variant = e.get("text")
			if tp == null or th <= 0.0 or not (tx is String) or (tx as String).strip_edges() == "" or (tx as String).length() > 100:
				return "a text needs position [x, y] (the left end of its baseline), height and text (1 to 100 characters)."
			for ch in tx as String:
				if AiTools.hidden_char(ch.unicode_at(0)):
					return "the text must not contain control or invisible characters."
			if TextOutline.loops(tx, th).is_empty():
				return "this text has no outlines in the font."
			sk.add_text(sk.add_point(tp), tx, th)
		"path":
			return _add_path(sk, e, cache)
		_:
			return "type must be rectangle, circle, ellipse, polygon, slot, line, path, spline, parabola or text."
	return ""


static func _add_path(sk: Sketch, e: Dictionary, cache: Dictionary) -> String:
	var s: Variant = AiTools.vec2(e.get("start"))
	var segs: Variant = e.get("segments")
	var closed: Variant = e.get("closed", true)
	if s == null or not (segs is Array) or (segs as Array).is_empty() or (segs as Array).size() > 500 or not closed is bool:
		return "a path needs start [x, y] and 1 to 500 segments."
	var first := _pt(sk, s, cache)
	var cur := first
	for k in (segs as Array).size():
		var sg: Variant = segs[k]
		var to: Variant = AiTools.vec2(sg.get("to")) if sg is Dictionary else null
		if to == null:
			return "segments[%d] needs to [x, y]." % k
		var nx := _pt(sk, to, cache)
		if nx == cur:
			return "segments[%d] ends where it starts (for a full circle use a circle)." % k
		match str(sg.get("type", "")):
			"line":
				sk.add_line(cur, nx)
			"arc":
				var ac: Variant = AiTools.vec2(sg.get("center"))
				if ac == null:
					return "segments[%d] (arc) needs center [x, y]." % k
				var r1 := (ac as Vector2).distance_to(sk.points[cur])
				var r2 := (ac as Vector2).distance_to(sk.points[nx])
				if r1 < 0.001 or absf(r1 - r2) > maxf(0.001, r1 * 1e-4):
					return "segments[%d] (arc): the centre must be at the same distance from both ends (now %s and %s)." % [k, str(AiTools.r(r1)), str(AiTools.r(r2))]
				# Yaylar saat yönünün tersine saklanır
				if bool(sg.get("clockwise", false)):
					sk.add_arc(sk.add_point(ac), nx, cur)
				else:
					sk.add_arc(sk.add_point(ac), cur, nx)
			_:
				return "segments[%d]: type must be line or arc." % k
		cur = nx
	if closed and cur != first:
		sk.add_line(cur, first)
	return ""


# ---------------------------------------------------------------- taslak ölçüleri ve ilişkileri

func _get_sketch(a: Dictionary) -> Dictionary:
	var f := _sketch_of(a)
	if f == null:
		return t.bad_args()
	var sk := f.sketch
	var pts: Array = []
	for pid in sk.points.keys().slice(0, 400):
		var p: Vector2 = sk.points[pid]
		pts.append({"id": pid, "at": [AiTools.r(p.x), AiTools.r(p.y)]})
	var ents: Array = []
	for e in sk.entities.slice(0, 300):
		var d := {"id": int(e["id"]), "type": str(e["type"]), "point_ids": Sketch.entity_point_ids(e)}
		if bool(e.get("construction", false)):
			d["construction"] = true
		match str(e["type"]):
			"circle", "arc":
				d["radius"] = AiTools.r(sk.entity_radius(e))
				d["center_id"] = int(e["c"])
			"ellipse":
				d.merge({"center_id": int(e["c"]), "major_end_id": int(e["m"]), "minor_radius": AiTools.r(float(e["rb"]))})
			"parabola":
				d.merge({"vertex_id": int(e["v"]), "focus_id": int(e["f"])})
			"text":
				d.merge({"text": str(e["text"]), "height": AiTools.r(float(e["h"]))})
		if sk.block_of_entity(int(e["id"])) >= 0:
			d["block"] = str(sk.blocks[sk.block_of_entity(int(e["id"]))].get("name", ""))
		ents.append(d)
	var cons: Array = []
	for c in sk.constraints.slice(0, 300):
		var d2 := {"id": int(c["id"]), "type": str(c["type"])}
		if not Sketch.constraint_entities(c).is_empty():
			d2["entity_ids"] = Sketch.constraint_entities(c)
		if not Sketch.constraint_points(c).is_empty():
			d2["point_ids"] = Sketch.constraint_points(c)
		if Sketch.is_dimension(c):
			d2["name"] = Equations.full_name(c, f.name)
			d2["value"] = AiTools.r(float(c.get("value", 0.0)))
			if str(c.get("expr", "")) != "":
				d2["equation"] = str(c["expr"])
		cons.append(d2)
	var an := SketchSolver.analyze_sketch(sk)
	return AiTools.ok({"sketch_id": f.id, "plane": plane_info(f.plane), "points": pts, "entities": ents, "constraints": cons,
		"definition": {"full": "fully defined", "over": "over-defined"}.get(str(an.get("status", "")), "under-defined"),
		"degrees_of_freedom": int(an.get("dof", 0)), "note": "Point 0 is the fixed sketch origin."})


## Hatalı tanım: hata metni, yoksa "" (c'ye yazar)
func _constraint(sk: Sketch, spec: Variant, c: Dictionary) -> String:
	if not (spec is Dictionary):
		return "must be an object."
	var type := str(spec.get("type", ""))
	if not type in RELATIONS and not type in Sketch.DIM_TYPES:
		return "unknown type. Use one of: %s." % ", ".join(PackedStringArray(RELATIONS + Sketch.DIM_TYPES))
	var e: Array = []
	var p: Array = []
	for it in [["entity_ids", e], ["point_ids", p]]:
		var raw: Variant = spec.get(it[0], [])
		if not (raw is Array) or (raw as Array).size() > 2:
			return "%s must be a list of up to 2 ids." % it[0]
		for x in raw:
			if not AiTools.is_num(x):
				return "%s must contain ids from get_sketch." % it[0]
			(it[1] as Array).append(int(x))
	for pid in p:
		if not sk.points.has(pid):
			return "there is no point with id %d." % pid
	var kinds: Array = []
	for eid in e:
		var en := sk.get_entity(eid)
		if en.is_empty():
			return "there is no entity with id %d." % eid
		kinds.append(str(en["type"]))
	var lines := kinds.all(func(k: String) -> bool: return k == "line")
	var rounds := kinds.all(func(k: String) -> bool: return k in ["circle", "arc"])
	var one_each: bool = kinds.all(func(k: String) -> bool: return k in ["line", "circle", "arc"])
	var good := false
	var need := ""
	match type:
		"horizontal", "vertical":
			good = (e.size() == 1 and p.is_empty() and lines) or (p.size() == 2 and e.is_empty())
			need = "one line or two points"
		"parallel", "perpendicular", "collinear", "angle":
			good = e.size() == 2 and p.is_empty() and lines
			need = "two lines"
		"equal":
			good = e.size() == 2 and p.is_empty() and (lines or rounds)
			need = "two lines, or two circles / arcs"
		"concentric":
			good = e.size() == 2 and p.is_empty() and rounds
			need = "two circles / arcs"
		"tangent":
			good = e.size() == 2 and p.is_empty() and one_each and not lines
			need = "two of line, circle and arc, not two lines"
		"coincident":
			good = e.size() == 1 and p.size() == 1 and one_each
			need = "one point and one line, circle or arc"
		"midpoint", "pl_distance":
			good = e.size() == 1 and p.size() == 1 and lines
			need = "one point and one line"
		"symmetric":
			good = e.size() == 1 and p.size() == 2 and lines
			need = "two points and the line between them"
		"fix":
			good = e.size() + p.size() == 1
			need = "one entity or one point"
		"distance", "hdistance", "vdistance":
			if e.size() == 1 and p.is_empty() and lines:      # çizginin uzunluğu
				var le := sk.get_entity(e[0])
				p = [int(le["a"]), int(le["b"])]
				e = []
			good = e.is_empty() and p.size() == 2
			need = "two points or one line"
		"radius", "diameter":
			good = e.size() == 1 and p.is_empty() and rounds
			need = "one circle or arc"
	if not good or (e.size() == 2 and e[0] == e[1]) or (p.size() == 2 and p[0] == p[1]):
		return "'%s' needs %s (different ones)." % [type, need]
	c["type"] = type
	for k in e.size():
		c["e%d" % (k + 1)] = e[k]
	for k in p.size():
		c["p%d" % (k + 1)] = p[k]
	return ""


## Boyutun değerini / denklemini ayarlar ve taslağı çözer. Dönüş: hata ya da ""
func _set_dimension(sk: Sketch, c: Dictionary, spec: Dictionary) -> String:
	if spec.get("equation") != null:
		var ex := str(spec["equation"]).strip_edges()
		if ex == "":
			c.erase("expr")
		else:
			var why := t.expression_problem(ex)
			if why != "":
				return why
			c["expr"] = ex
			var v: Variant = Equations.evaluate(ex, Equations.variable_values(app.doc)["ctx"])
			spec = {"value": float(v) if str(c["type"]) == "angle" else Units.from_display(float(v))}
	if spec.get("value") == null:
		return ""
	var target: Variant = spec["value"]
	var top := 179.999 if str(c["type"]) == "angle" else AiTools.MAX_COORD
	if not AiTools.is_num(target) or float(target) < 0.001 or float(target) > top:
		return "the value must be a number from 0.001 to %s." % str(top)
	var from := float(c["value"])
	for k in range(1, 9):      # büyük değişikliklerde adım adım
		c["value"] = float(target) if k == 1 else lerpf(from, float(target), k / 8.0)
		if SketchSolver.solve_sketch(sk):
			if k == 1:
				return ""
		elif k == 1:
			continue
		else:
			return "the value %s does not fit the rest of the sketch." % str(target)
	return ""


func _edit_constraints(a: Dictionary) -> Dictionary:
	var f := _sketch_of(a)
	if f == null:
		return t.bad_args()
	var sk := f.sketch.clone()
	var added: Array = []
	for key in ["remove", "add", "set"]:
		var raw: Variant = a.get(key, [])
		if not (raw is Array) or (raw as Array).size() > 100:
			return AiTools.fail("'%s' must be a list of up to 100 items." % key)
		for i in (raw as Array).size():
			var it: Variant = raw[i]
			var where := "%s[%d]: " % [key, i]
			if key == "remove":
				if not AiTools.is_num(it) or sk.get_constraint(int(it)).is_empty():
					return AiTools.fail(where + "there is no constraint with this id. Nothing was changed.")
				sk.remove_constraint(int(it))
				continue
			if key == "set":
				var c0: Dictionary = sk.get_constraint(int(it["id"])) if it is Dictionary and AiTools.is_num(it.get("id")) else {}
				if c0.is_empty() or not Sketch.is_dimension(c0):
					return AiTools.fail(where + "there is no dimension with this id. Nothing was changed.")
				if it.get("value") != null and it.get("equation") == null and str(c0.get("expr", "")) != "":
					return AiTools.fail(where + "this dimension is driven by the equation %s. Change its variable, or send \"equation\": \"\" to remove the equation. Nothing was changed." % str(c0["expr"]))
				var msg0 := _set_dimension(sk, c0, it)
				if msg0 != "":
					return AiTools.fail(where + msg0 + " Nothing was changed.")
				continue
			var c := {}
			var msg := _constraint(sk, it, c)
			if msg != "":
				return AiTools.fail(where + msg + " Nothing was changed.")
			if str(c["type"]) in Sketch.DIM_TYPES:
				c = SketchSolver.make_dimension(sk, c, _dim_label(sk, c))
			var cid := sk.add_constraint(c)
			if str(c["type"]) != "fix" and not SketchSolver.is_independent(sk, cid):
				return AiTools.fail(where + "this would over-define the sketch (it repeats or contradicts existing constraints). Nothing was changed.")
			if not SketchSolver.solve_sketch(sk):
				return AiTools.fail(where + "this does not fit the rest of the sketch. Nothing was changed.")
			if Sketch.is_dimension(c):
				var msg2 := _set_dimension(sk, sk.get_constraint(cid), it)
				if msg2 != "":
					return AiTools.fail(where + msg2 + " Nothing was changed.")
			added.append(cid)
	var change := func() -> int:
		f.sketch = sk
		return f.id
	return await t.apply(change, {"added_constraint_ids": added, "definition": str(SketchSolver.analyze_sketch(sk).get("status", ""))})


static func _dim_label(sk: Sketch, c: Dictionary) -> Vector2:
	var b := sk.bounds()
	var gap := maxf(b.size.length() * 0.08, 3.0)
	if str(c["type"]) == "angle":
		var mid := Vector2.ZERO
		for k in ["e1", "e2"]:
			mid += sk.line_midpoint(sk.get_entity(int(c[k]))) * 0.5
		return mid
	return SketchSolver.dimension_anchor(sk, c) + Vector2(gap * 0.4, gap)


# ---------------------------------------------------------------- profil özellikleri

## target_body_ids (isteğe bağlı) -> çekirdek başvuruları params'a
func _targets(a: Dictionary, op: String, p: Dictionary) -> void:
	var list := t.ids(a, "target_body_ids", 0, 50)
	if list.is_empty():
		return
	if op == "new_body":
		t.errs.append("target_body_ids cannot be used with operation new_body.")
		return
	var why := t.brep_problem()
	if why != "":
		t.errs.append(why)
		return
	t.check_revision(a)
	if t.errs.is_empty():
		p["targets"] = t.body_refs(list)


func _solid(type: String, prefix: String, p: Dictionary, op: String) -> Dictionary:
	p["cut"] = op == "cut"
	if op == "new_body":
		p["merge"] = false
	return await t.add_feature(type, prefix + ("-Kesme" if op == "cut" else ""), p, {"solid": true})


func _regions(a: Dictionary, f: CadFeature, p: Dictionary) -> void:
	if a.get("regions") == null:
		return
	var raw: Variant = a["regions"]
	if not (raw is Array) or (raw as Array).is_empty() or (raw as Array).size() > 100:
		t.errs.append("'regions' must be a list of 1 to 100 points [x, y].")
		return
	var out: Array = []
	for q in raw:
		var v: Variant = AiTools.vec2(q)
		if v == null:
			t.errs.append("Every point in 'regions' must be [x, y].")
			return
		out.append([(v as Vector2).x, (v as Vector2).y])
	if f != null and CsgKernel.region_loops(f.sketch, out).is_empty():
		t.errs.append("There is no closed region at these points.")
	p["regions"] = out


func _extrude(a: Dictionary) -> Dictionary:
	var thin := t.num(a, "thin", 0.001, AiTools.MAX_COORD) if a.get("thin") != null else 0.0
	var f := _sketch_of(a) if thin > 0.0 or a.get("regions") != null else _closed_sketch(a)
	var op := t.choice(a, "operation", OPERATIONS, "add")
	var end := t.choice(a, "end", ENDS.keys(), "blind")
	var needs_depth := end in ["blind", "midplane"]
	var depth := t.num(a, "depth", 0.001, AiTools.MAX_COORD, null if needs_depth else 10.0)
	var rev := t.boolean(a, "reverse", false)
	var draft := t.num(a, "draft_angle", -80.0, 80.0, 0.0)
	if end == "through" and op != "cut":
		t.errs.append("end 'through' can only be used with operation 'cut'.")
	var p := {}
	match end:
		"to_vertex":
			p["vertex"] = app._arr3(t.point(a, "vertex"))
		"to_face", "offset_from_face":
			t.check_revision(a)
			var fid := t.integer(a, "face_id", 0, 1000000)
			if t.errs.is_empty():
				p["face"] = t.face_ref(fid, false)
			if end == "offset_from_face":
				p["face_off"] = t.num(a, "face_offset", -AiTools.MAX_COORD, AiTools.MAX_COORD)
	if a.get("end2") != null:
		if end == "midplane":
			t.errs.append("end2 cannot be used with end 'midplane'.")
		var end2 := t.choice(a, "end2", ["blind", "through", "to_next"])
		p.merge({"dir2": true, "end2": ENDS[end2], "depth2": t.num(a, "depth2", 0.001, AiTools.MAX_COORD, null if end2 == "blind" else 10.0)})
		if end2 == "through" and op != "cut":
			t.errs.append("end2 'through' can only be used with operation 'cut'.")
	if thin > 0.0:
		p.merge({"thin": thin, "thin_side": THIN_SIDES[t.choice(a, "thin_side", THIN_SIDES.keys(), "middle")]})
	_regions(a, f, p)
	if (draft != 0.0 or thin > 0.0 or p.has("dir2") or not end in ["blind", "midplane", "through", "to_vertex"]) and t.brep_problem() != "":
		t.errs.append(t.brep_problem())
	_targets(a, op, p)
	if not t.errs.is_empty():
		return t.bad_args()
	p.merge({"sketch": f.id, "depth": depth, "end": ENDS[end], "reverse": rev})
	if draft != 0.0:
		p.merge({"draft": absf(draft), "draft_out": draft < 0.0})
	return await _solid("extrude", "Ekstrüzyon", p, op)


func _revolve(a: Dictionary) -> Dictionary:
	var f := _sketch_of(a) if a.get("regions") != null else _closed_sketch(a)
	var op := t.choice(a, "operation", OPERATIONS, "add")
	var axis: Variant = "y"
	if a.get("axis_line_id") != null:
		axis = t.integer(a, "axis_line_id", 0, 1000000000)
		if f != null and str(f.sketch.get_entity(axis).get("type", "")) != "line":
			t.errs.append("'axis_line_id' must be a line of this sketch (see get_sketch).")
	elif a.get("axis_id") != null:
		axis = t.axis_value(a)
		if t.errs.is_empty() and CsgKernel.revolve_axis(f, axis, app.doc).is_empty():
			t.errs.append("The axis must lie in the plane of the sketch.")
	else:
		axis = t.choice(a, "axis", ["x", "y"], "y")
	var angle := t.num(a, "angle", 0.1, 360.0, 360.0)
	var rev := t.boolean(a, "reverse", false)
	var p := {}
	_regions(a, f, p)
	_targets(a, op, p)
	if not t.errs.is_empty():
		return t.bad_args()
	p.merge({"sketch": f.id, "angle": angle, "axis": axis, "reverse": rev})
	return await _solid("revolve", "Döndürme", p, op)


func _path_ref(a: Dictionary, key: String) -> Dictionary:
	var f := t.feature_of(a, key)
	if f == null:
		return {}
	if not f.type in PATH_TYPES:
		t.errs.append("'%s' must be a sketch with an open path, or a path made with create_path or create_helix." % key)
	return {"kind": f.type, "id": f.id}


func _sweep(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var f := _closed_sketch(a, "profile_sketch_id")
	var path := _path_ref(a, "path_id")
	var op := t.choice(a, "operation", OPERATIONS, "add")
	var twist := t.num(a, "twist", -36000.0, 36000.0, 0.0)
	var p := {}
	_targets(a, op, p)
	if t.errs.is_empty() and f.id == int(path["id"]):
		t.errs.append("The profile and the path must be different sketches.")
	if not t.errs.is_empty():
		return t.bad_args()
	p.merge({"sketch": f.id, "path": path})
	if a.get("guide_id") != null:
		p["guide"] = _path_ref(a, "guide_id")
		if not t.errs.is_empty():
			return t.bad_args()
		if twist != 0.0:
			return AiTools.fail("Use either guide_id or twist, not both.")
	if twist != 0.0:
		p["twist"] = twist
	return await _solid("sweep", "Süpürme", p, op)


func _loft(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var list := t.ids(a, "sketch_ids", 2, 20)
	for id in list:
		_closed_sketch({"sketch_id": id})
	var op := t.choice(a, "operation", OPERATIONS, "add")
	var ruled := t.boolean(a, "ruled", false)
	var p := {}
	if a.get("guide_id") != null:
		p["guide"] = _path_ref(a, "guide_id")
	_targets(a, op, p)
	if not t.errs.is_empty():
		return t.bad_args()
	p.merge({"sketches": list, "ruled": ruled})
	return await _solid("loft", "Loft", p, op)


## Uzayda doğru parçalarından yol; köşeler istenirse küçük doğrularla yuvarlatılır
func _create_path(a: Dictionary) -> Dictionary:
	if a.get("project_sketch_id") != null:
		return await _project_curve(a)
	var raw: Variant = a.get("points")
	var rad := t.num(a, "corner_radius", 0.0, AiTools.MAX_COORD, 0.0)
	if not (raw is Array) or (raw as Array).size() < 2 or (raw as Array).size() > 200:
		t.errs.append("'points' must be a list of 2 to 200 points [x, y, z].")
		return t.bad_args()
	var pts: Array = []
	for q in raw:
		var v: Variant = AiTools.vec3(q)
		if v == null:
			t.errs.append("Every point must be [x, y, z].")
		elif not pts.is_empty() and (pts[pts.size() - 1] as Vector3).distance_to(v) < 0.001:
			t.errs.append("Two neighbouring points are the same.")
		else:
			pts.append(v)
	if not t.errs.is_empty():
		return t.bad_args()
	if rad > 0.0:
		var out: Array = [pts[0]]
		for i in range(1, pts.size() - 1):
			var corner := round_corner(pts[i - 1], pts[i], pts[i + 1], rad)
			if corner.is_empty():
				return AiTools.fail("corner_radius %s is too large for point %d. Use a smaller radius or longer segments." % [str(rad), i])
			out.append_array(corner)
		out.append(pts[pts.size() - 1])
		pts = out
	var doc: CadDocument = app.doc
	var change := func() -> int:
		var f := doc.new_feature("sketch3d", "3B Taslak")
		f.sketch3d = Sketch3D.new()
		var prev := -1
		for v: Vector3 in pts:
			if prev >= 0 and (f.sketch3d.points[prev] as Vector3).distance_to(v) < 1e-5:
				continue
			var id := f.sketch3d.add_point(v)
			if prev >= 0:
				f.sketch3d.add_line(prev, id)
			prev = id
		doc.add_feature(f)
		return f.id
	return await t.apply(change, {"segments": pts.size() - 1})


## Taslak eğrisini, taslağın normali yönünde bir yüze izdüşürür
func _project_curve(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var f := _sketch_of(a, "project_sketch_id")
	t.check_revision(a)
	var fid := t.integer(a, "face_id", 0, 1000000)
	if t.errs.is_empty() and f.sketch.curve_chains().is_empty():
		t.errs.append("This sketch has no curve.")
	var ref := t.face_ref(fid, false) if t.errs.is_empty() else {}
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("projcurve", "ProjeksiyonEğrisi", {"sketch": f.id, "face": ref})


## Köşeyi yay üzerindeki noktalarla değiştirir (yarıçap sığmazsa boş)
static func round_corner(a: Vector3, b: Vector3, c: Vector3, rad: float) -> Array:
	var u := (a - b).normalized()
	var v := (c - b).normalized()
	var ang := u.angle_to(v)
	if ang > PI - 1e-3:
		return [b]                       # köşe yok, düz devam
	if ang < 1e-3:
		return []                        # geri dönüş
	var cut := rad / tan(ang * 0.5)
	if cut > a.distance_to(b) * 0.5 + 1e-6 or cut > b.distance_to(c) * 0.5 + 1e-6:
		return []
	var center := b + (u + v).normalized() * (rad / sin(ang * 0.5))
	var s := b + u * cut - center
	var axis := s.cross(b + v * cut - center).normalized()
	var sweep := PI - ang
	var n := maxi(ceili(rad_to_deg(sweep) / 7.5), 2)
	var out: Array = []
	for k in n + 1:
		out.append(center + s.rotated(axis, sweep * k / n))
	return out


func _create_helix(a: Dictionary) -> Dictionary:
	var pl := _sketch_plane(a, true)
	var c: Variant = AiTools.vec2(a.get("center", [0, 0]))
	if c == null:
		t.errs.append("'center' must be [x, y].")
	var rad := t.num(a, "radius", 0.001, AiTools.MAX_COORD)
	var pitch := t.num(a, "pitch", 0.001, AiTools.MAX_COORD)
	var turns := t.num(a, "turns", 0.01, 1000.0)
	var taper := t.num(a, "taper", -80.0, 80.0, 0.0)
	var start := t.num(a, "start_angle", -360.0, 360.0, 0.0)
	var cw := t.boolean(a, "clockwise", false)
	var rev := t.boolean(a, "reverse", false)
	var spiral := t.boolean(a, "flat_spiral", false)
	if not t.errs.is_empty():
		return t.bad_args()
	var doc: CadDocument = app.doc
	var info := {}
	var change := func() -> int:
		var sk := doc.new_feature("sketch", "Taslak")
		sk.plane = pl
		sk.sketch = Sketch.new()
		sk.sketch.add_circle(sk.sketch.add_point(c), rad)
		doc.add_feature(sk)
		var f := doc.new_feature("helix", "Helis")
		f.params = {"sketch": sk.id, "mode": "pitch_turns", "kind": "spiral" if spiral else "helix", "pitch": pitch, "turns": turns,
			"height": pitch * turns, "taper": taper, "start_angle": start, "cw": cw, "reverse": rev}
		doc.add_feature(f)
		info.merge(RefGeom.helix_spec(doc, f), true)
		return f.id
	var res := await t.apply(change)
	if not bool(res["isError"]) and info.has("o"):
		var d: Dictionary = JSON.parse_string(res["content"][0]["text"])
		var x := ModelMesh._v3(info["xdir"])
		var ax := ModelMesh._v3(info["axis"])
		d["start_point"] = AiTools.a3(ModelMesh._v3(info["o"]) + x * float(info["r"]))
		d["radial_direction"] = AiTools.a3(x)
		d["axis_direction"] = AiTools.a3(ax)
		d["note"] = "To sweep a profile, draw it at start_point, for example on a create_plane plane with origin = start_point, x_axis = radial_direction and normal = the direction of the curve at the start."
		d["curve_direction_at_start"] = AiTools.a3((ax.cross(x) * (TAU * rad * (1.0 if bool(info["ccw"]) else -1.0)) + (Vector3.ZERO if spiral else ax * pitch)).normalized())
		return AiTools.ok(d)
	return res


## Silindirik yüze gerçek dış diş (ISO metrik 60°): başlangıç düzlemi + helis + kesit + süpürerek kesme
func _external_thread(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	t.check_revision(a)
	var fid := t.integer(a, "face_id", 0, 1000000)
	var pitch := t.num(a, "pitch", 0.1, 50.0)
	var length := t.num(a, "length", 0.1, AiTools.MAX_COORD)
	var other_end := t.boolean(a, "from_other_end", false)
	var left_hand := t.boolean(a, "left_hand", false)
	if not t.errs.is_empty():
		return t.bad_args()
	var m: ModelMesh = app.viewport.model
	if fid >= m.brep_faces.size() or str(m.brep_faces[fid].get("type", "")) != "cylinder":
		return AiTools.fail("face_id must be an outside cylindrical face.")
	var info: Dictionary = m.brep_faces[fid]
	var rad := float(info["r"])
	var axis := ModelMesh._v3(info["axis"]).normalized()
	var o := ModelMesh._v3(info["o"])
	var lo := INF
	var hi := -INF
	for ti in m.tri_count():
		if m.tri_face[ti] == fid:
			if (m.verts[m.tris[ti * 3]] - o - axis * (m.verts[m.tris[ti * 3]] - o).dot(axis)).dot(m.normals[ti]) < 0.0:
				return AiTools.fail("This is the inside of a hole. For threaded holes use the hole tool (type tapped).")
			for k in 3:
				var s := (m.verts[m.tris[ti * 3 + k]] - o).dot(axis)
				lo = minf(lo, s)
				hi = maxf(hi, s)
	if length > hi - lo + 1e-3:
		return AiTools.fail("length is more than the length of the cylinder (%s mm)." % str(AiTools.r(hi - lo)))
	var depth := pitch * 0.5413
	if depth >= rad * 0.6:
		return AiTools.fail("The pitch is too large for this diameter.")
	var dir := -axis if other_end else axis
	var end_pos := o + axis * (hi if other_end else lo)
	var begin := end_pos - dir * pitch       # diş uçtan bir hatve önce başlar, uçta tam derinlikte olur
	var x := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized()
	var turns := (length + pitch) / pitch
	var doc: CadDocument = app.doc
	var change := func() -> int:
		var circ := doc.new_feature("sketch", "Taslak")
		circ.plane = SketchPlane.make("Diş", begin, x, dir.cross(x).normalized())
		circ.sketch = Sketch.new()
		circ.sketch.add_circle(circ.sketch.add_point(Vector2.ZERO), rad)
		doc.add_feature(circ)
		var hx := doc.new_feature("helix", "Helis")
		hx.params = {"sketch": circ.id, "mode": "pitch_turns", "kind": "helix", "pitch": pitch, "turns": turns,
			"height": pitch * turns, "taper": 0.0, "start_angle": 0.0, "cw": left_hand, "reverse": false}
		doc.add_feature(hx)
		var prof := doc.new_feature("sketch", "Taslak")
		prof.plane = SketchPlane.make("Diş kesiti", begin, x, dir)
		prof.sketch = Sketch.new()
		var over := pitch * 0.05                                  # yüzeyin biraz dışından başla
		var wide := pitch * 7.0 / 16.0 + over * tan(deg_to_rad(30.0))
		var pts: Array = []
		for q: Vector2 in [Vector2(rad + over, -wide), Vector2(rad + over, wide), Vector2(rad - depth, pitch / 8.0), Vector2(rad - depth, -pitch / 8.0)]:
			pts.append(prof.sketch.add_point(q))
		for k in 4:
			prof.sketch.add_line(pts[k], pts[(k + 1) % 4])
		doc.add_feature(prof)
		var sw := doc.new_feature("sweep", "Dış Diş")
		sw.params = {"sketch": prof.id, "path": {"kind": "helix", "id": hx.id}, "cut": true}
		doc.add_feature(sw)
		return sw.id
	return await t.apply(change, {"solid": true, "thread": {"major_diameter": AiTools.r(rad * 2.0), "minor_diameter": AiTools.r((rad - depth) * 2.0), "pitch": pitch}})


# ---------------------------------------------------------------- kenar, yüz ve delik özellikleri

func _edges(a: Dictionary) -> Array:
	t.check_revision(a)
	var list := t.ids(a, "edge_ids", 1, 300)
	return t.edge_refs(list) if t.errs.is_empty() else []


func _fillet(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var refs := _edges(a)
	var p := {"r": t.num(a, "radius", 0.001, AiTools.MAX_COORD), "edges": refs}
	if a.get("end_radius") != null:
		p.merge({"r2": t.num(a, "end_radius", 0.001, AiTools.MAX_COORD), "variable": true})
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("fillet", "Köşe Yuvarlatma", p, {"solid": true})


func _chamfer(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var refs := _edges(a)
	var p := {"d": t.num(a, "distance", 0.001, AiTools.MAX_COORD), "edges": refs, "flip": t.boolean(a, "flip", false)}
	if a.get("distance2") != null and a.get("angle") != null:
		t.errs.append("Use either distance2 or angle, not both.")
	elif a.get("distance2") != null:
		p.merge({"mode": "dist2", "d2": t.num(a, "distance2", 0.001, AiTools.MAX_COORD)})
	elif a.get("angle") != null:
		p.merge({"mode": "angle", "angle": t.num(a, "angle", 1.0, 89.0)})
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("chamfer", "Pah", p, {"solid": true})


func _shell(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var th := t.num(a, "thickness", 0.001, AiTools.MAX_COORD)
	var list := t.ids(a, "open_face_ids", 0, 100)
	var outward := t.boolean(a, "outward", false)
	if not list.is_empty():
		t.check_revision(a)
	if not t.errs.is_empty():
		return t.bad_args()
	var refs := t.face_refs(list)
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("shell", "Kabuk", {"t": th, "faces": refs, "outward": outward}, {"solid": true})


func _draft(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	t.check_revision(a)
	var list := t.ids(a, "face_ids", 1, 100)
	var neutral := t.integer(a, "neutral_face_id", 0, 1000000)
	var angle := t.num(a, "angle", 0.01, 60.0)
	var rev := t.boolean(a, "reverse", false)
	if not t.errs.is_empty():
		return t.bad_args()
	var refs := t.face_refs(list)
	var nref := t.face_ref(neutral, true)
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("draft", "Eğim", {"angle": angle, "faces": refs, "neutral": nref, "reverse": rev}, {"solid": true})


## Kubbe (düz yüz), kabartma / oyma / çizgi (taslaktan; face_id silindir ise yüzeye sarılır)
func _shape_face(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var type := t.choice(a, "type", ["dome", "emboss", "deboss", "scribe"])
	var ref := {}
	if a.get("face_id") != null or type in ["dome", "scribe"]:
		t.check_revision(a)
		var fid := t.integer(a, "face_id", 0, 1000000)
		if t.errs.is_empty():
			ref = t.face_ref(fid, type == "dome")
		if t.errs.is_empty() and type != "dome" and str(app.viewport.model.brep_faces[fid].get("type", "")) != "cylinder":
			t.errs.append("To wrap a sketch, face_id must be a cylindrical face. For other faces, leave out face_id: emboss and deboss then follow the faces that the sketch normal hits.")
	var size := t.num(a, "depth", 0.001, AiTools.MAX_COORD) if type != "scribe" else 1.0
	if type == "dome":
		if not t.errs.is_empty():
			return t.bad_args()
		return await t.add_feature("dome", "Kubbe", {"face": ref, "height": size}, {"solid": true})
	var f := _closed_sketch(a)
	var rev := t.boolean(a, "reverse", false)
	if not t.errs.is_empty():
		return t.bad_args()
	if not ref.is_empty():
		return await t.add_feature("wrap", "Sarma", {"sketch": f.id, "face": ref, "wtype": type, "depth": size}, {} if type == "scribe" else {"solid": true})
	return await t.add_feature("emboss", "Kabartma", {"sketch": f.id, "depth": size, "etype": type, "reverse": rev}, {"solid": true})


func _rib(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var f := _sketch_of(a)
	var th := t.num(a, "thickness", 0.001, AiTools.MAX_COORD)
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("rib", "Kaburga", {"sketch": f.id, "t": th}, {"solid": true})


func _hole(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	t.check_revision(a)
	var fid := t.integer(a, "face_id", 0, 1000000)
	var size := t.choice(a, "size", HoleTable.ISO_ORDER + HoleTable.ANSI_ORDER)
	var type := t.choice(a, "type", HOLE_TYPES.keys(), "clearance")
	var fit := t.choice(a, "fit", HoleTable.FITS, "normal")
	var end := t.choice(a, "end", ["through", "blind"], "through")
	var depth := t.num(a, "depth", 0.001, AiTools.MAX_COORD, 10.0 if end == "through" else null)
	if not t.errs.is_empty():
		return t.bad_args()
	var ref := t.face_ref(fid, true)
	if not t.errs.is_empty():
		return t.bad_args()
	var n := ModelMesh._v3(ref["n"]).normalized()
	var o := ModelMesh._v3(ref["p"])
	var raw: Variant = a.get("positions")
	if not (raw is Array) or (raw as Array).is_empty() or (raw as Array).size() > 100:
		return AiTools.fail("'positions' must be a list of 1 to 100 points [x, y, z].")
	var pts: Array = []
	for q in raw:
		var p: Variant = AiTools.vec3(q)
		if p == null:
			return AiTools.fail("Every position must be [x, y, z].")
		var dist := ((p as Vector3) - o).dot(n)
		if absf(dist) > 0.5:
			return AiTools.fail("Position %s is %s mm away from the plane of face %d." % [JSON.stringify(q), str(AiTools.r(absf(dist))), fid])
		pts.append(app._arr3((p as Vector3) - n * dist))
	return await t.add_feature("hole", "Delik", {"std": "ANSI" if size in HoleTable.ANSI_ORDER else "ISO", "htype": HOLE_TYPES[type], "size": size, "fit": fit, "end": end,
		"depth": depth, "face": ref, "points": pts}, {"solid": true})


# ---------------------------------------------------------------- çoğaltma, referans geometri

func _seeds(a: Dictionary) -> Array:
	var list := t.ids(a, "feature_ids", 0, 50)
	for id in list:
		var f: CadFeature = app.doc.get_feature(id)
		if f == null or not f.type in PATTERN_SEEDS:
			t.errs.append("Feature %d cannot be repeated: only extrude, revolve, sweep, loft and hole features can." % id)
	if list.is_empty() and app.viewport.model.is_empty():
		t.errs.append("There is no solid model yet.")
	return list


func _linear_pattern(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var list := _seeds(a)
	var dir := t.axis_value(a, null, "direction")
	var spacing := t.num(a, "spacing", 0.001, AiTools.MAX_COORD)
	var count := t.integer(a, "count", 2, 200)
	var rev := t.boolean(a, "reverse", false)
	var p := {"features": list, "bodies": list.is_empty(), "dir1": dir, "rev1": rev, "spacing1": spacing,
		"count1": count, "use2": false, "dir2": "z", "spacing2": 10.0, "count2": 2}
	if a.get("count2") != null:
		p.merge({"use2": true, "count2": t.integer(a, "count2", 2, 200), "spacing2": t.num(a, "spacing2", 0.001, AiTools.MAX_COORD),
			"rev2": t.boolean(a, "reverse2", false),
			"dir2": t.axis_value({"direction2": a.get("direction2"), "axis_id": a.get("axis2_id")}, null, "direction2")}, true)
		if t.errs.is_empty() and count * int(p["count2"]) > 1000:
			t.errs.append("A pattern can have at most 1000 copies.")
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("lpattern", "Doğrusal Çoğaltma", p, {"solid": true})


func _circular_pattern(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var list := _seeds(a)
	var axis := t.axis_value(a)
	var count := t.integer(a, "count", 2, 200)
	var angle := t.num(a, "angle", 0.1, 360.0, 360.0)
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("cpattern", "Dairesel Çoğaltma", {"features": list, "bodies": list.is_empty(), "axis": axis, "count": count,
		"angle": angle, "equal": true}, {"solid": true})


## Bir eğri boyunca (path_id) ya da verilen konumlara (offsets) kopyalar
func _custom_pattern(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var list := _seeds(a)
	if (a.get("path_id") == null) == (a.get("offsets") == null):
		t.errs.append("Give either path_id or offsets.")
	if not t.errs.is_empty():
		return t.bad_args()
	var p := {"features": list, "bodies": list.is_empty()}
	if a.get("offsets") != null:
		var raw: Variant = a["offsets"]
		if not (raw is Array) or (raw as Array).is_empty() or (raw as Array).size() > 500:
			return AiTools.fail("'offsets' must be a list of 1 to 500 vectors [x, y, z].")
		var out: Array = []
		for q in raw:
			var v: Variant = AiTools.vec3(q)
			if v == null:
				return AiTools.fail("Every offset must be [x, y, z].")
			out.append(app._arr3(v))
		p["offsets"] = out
		return await t.add_feature("tpattern", "TabloÇoğaltma", p, {"solid": true})
	p.merge({"curve": _path_ref(a, "path_id"), "count": t.integer(a, "count", 2, 200), "equal": a.get("spacing") == null,
		"spacing": t.num(a, "spacing", 0.001, AiTools.MAX_COORD, 10.0), "align": t.boolean(a, "follow_curve", true)})
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("cvpattern", "EğriÇoğaltma", p, {"solid": true})


func _mirror(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var list := _seeds(a)
	var plane := t.plane_value(a)
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("mirror", "Aynala", {"features": list, "bodies": list.is_empty(), "plane": plane}, {"solid": true})


func _create_plane(a: Dictionary) -> Dictionary:
	var p := {}
	match t.choice(a, "type", ["offset", "angle", "3_points", "origin_normal", "tangent"]):
		"offset":
			p = {"mode": "offset", "dist": t.num(a, "offset", -AiTools.MAX_COORD, AiTools.MAX_COORD), "flip": false}.merged(_base_plane(a))
		"angle":
			p = {"mode": "angle", "axis": t.choice(a, "about", ["x", "y"], "x"), "angle": t.num(a, "angle", -360.0, 360.0)}.merged(_base_plane(a))
		"tangent":
			p = _tangent(a)
		"3_points":
			var raw: Variant = a.get("points")
			var pts: Array = []
			for q in (raw if raw is Array else []):
				var v: Variant = AiTools.vec3(q)
				if v != null:
					pts.append(app._arr3(v))
			if pts.size() != 3:
				t.errs.append("'points' must be three points [x, y, z].")
			p = {"mode": "3pt", "points": pts}
		"origin_normal":
			var n := t.direction(a, "normal")
			var x := t.direction(a, "x_axis", Vector3.UP.cross(n) if absf(n.y) < 0.999 else Vector3.RIGHT)
			if x.cross(n).length() < 1e-4:
				t.errs.append("x_axis must not be parallel to normal.")
			p = {"mode": "frame", "o": app._arr3(t.point(a, "origin")), "n": app._arr3(n), "x": app._arr3(x)}
	if not t.errs.is_empty():
		return t.bad_args()
	var probe := CadFeature.new()
	probe.type = "refplane"
	probe.params = p
	if RefGeom.plane_of(app.doc, probe) == null:
		return AiTools.fail("These values do not define a plane (for example, the three points are on one line).")
	return await _add_reference("refplane", "Düzlem", p)


func _base_plane(a: Dictionary) -> Dictionary:
	if a.get("base_face_id") == null:
		return {"base": t.plane_value(a, null, "base", "base_plane_id")}
	t.check_revision(a)
	var fid := t.integer(a, "base_face_id", 0, 1000000)
	var ref := t.face_ref(fid, true) if t.errs.is_empty() else {}
	if ref.is_empty():
		return {}
	var pl := SketchPlane.from_face(ModelMesh._v3(ref["p"]), ModelMesh._v3(ref["n"]))
	return {"base": "front", "base_plane": {"o": app._arr3(pl.origin), "x": app._arr3(pl.x_dir), "y": app._arr3(pl.y_dir)}}


## Yüzün verilen noktaya en yakın yerinde yüze teğet düzlem
func _tangent(a: Dictionary) -> Dictionary:
	t.check_revision(a)
	var fid := t.integer(a, "face_id", 0, 1000000)
	var q := t.point(a, "point")
	if not t.errs.is_empty():
		return {}
	var m: ModelMesh = app.viewport.model
	if fid >= m.brep_faces.size():
		t.errs.append("There is no face with id %d." % fid)
		return {}
	var best := INF
	var at := Vector3.ZERO
	var n := Vector3.UP
	for ti in m.tri_count():
		if m.tri_face[ti] == fid:
			var c := Geometry3D.get_triangle_barycentric_coords(q, m.verts[m.tris[ti * 3]], m.verts[m.tris[ti * 3 + 1]], m.verts[m.tris[ti * 3 + 2]])
			var w := Vector3(maxf(c.x, 0.0), maxf(c.y, 0.0), maxf(c.z, 0.0))
			w /= maxf(w.x + w.y + w.z, 1e-9)
			var pos := m.verts[m.tris[ti * 3]] * w.x + m.verts[m.tris[ti * 3 + 1]] * w.y + m.verts[m.tris[ti * 3 + 2]] * w.z
			if pos.distance_to(q) < best:
				best = pos.distance_to(q)
				at = pos
				n = m.normals[ti]
	var info: Dictionary = m.brep_faces[fid]
	match str(info.get("type", "")):
		"cylinder":
			# Üçgen ağındaki nokta yüzeyin biraz içindedir: gerçek yarıçapa taşınır
			var o := ModelMesh._v3(info["o"])
			var ad := ModelMesh._v3(info["axis"]).normalized()
			var along := o + ad * (q - o).dot(ad)
			var rv := q - along if (q - along).length() > 1e-6 else at - along
			n = rv.normalized()
			at = along + n * float(info["r"])
		"sphere":
			var so := ModelMesh._v3(info["o"])
			n = (q - so).normalized() if (q - so).length() > 1e-6 else (at - so).normalized()
			at = so + n * float(info["r"])
	return {"mode": "tangent", "tan_p": app._arr3(at), "tan_n": app._arr3(n)}


## Nokta ya da koordinat sistemi (kütle özellikleri buna göre okunabilir)
func _create_reference(a: Dictionary) -> Dictionary:
	if t.choice(a, "type", ["point", "coordinate_system"]) == "point":
		var q := t.point(a, "point")
		return await _add_reference("refpoint", "Nokta", {"p": app._arr3(q)}) if t.errs.is_empty() else t.bad_args()
	var vals := []
	for key in ["x_axis", "y_axis"]:
		var d := t.direction(a, key, Vector3.RIGHT if key == "x_axis" else Vector3.UP)
		vals.append("v:%s,%s,%s" % [String.num(d.x, 9), String.num(d.y, 9), String.num(d.z, 9)])
	var p := {"o": app._arr3(t.point(a, "point", Vector3.ZERO)), "x": vals[0], "y": vals[1]}
	if not t.errs.is_empty():
		return t.bad_args()
	var probe := CadFeature.new()
	probe.type = "refcsys"
	probe.params = p
	if RefGeom.csys_of(app.doc, probe).is_empty():
		return AiTools.fail("x_axis and y_axis must not be parallel.")
	return await _add_reference("refcsys", "KoordinatSistemi", p)


func _create_axis(a: Dictionary) -> Dictionary:
	var p := {}
	match t.choice(a, "type", ["2_points", "point_direction", "2_planes", "face_or_edge"]):
		"face_or_edge":
			t.check_revision(a)
			var m: ModelMesh = app.viewport.model
			var info := {}
			if (a.get("face_id") == null) == (a.get("edge_id") == null):
				t.errs.append("Give either face_id (cylinder or cone) or edge_id (straight or round).")
			elif a.get("face_id") != null:
				var fid := t.integer(a, "face_id", 0, 1000000)
				info = m.brep_faces[fid] if t.errs.is_empty() and fid < m.brep_faces.size() else {}
				if info.has("axis") and info.has("o"):
					p = {"mode": "line", "o": info["o"], "d": info["axis"]}
			else:
				var eid := t.integer(a, "edge_id", 0, 1000000)
				info = m.brep_edges[eid] if t.errs.is_empty() and eid < m.brep_edges.size() else {}
				if str(info.get("type", "")) == "line":
					p = {"mode": "line", "o": info["m"], "d": info["d"]}
				elif info.has("n") and info.has("o"):
					p = {"mode": "line", "o": info["o"], "d": info["n"]}
			if t.errs.is_empty() and p.is_empty():
				t.errs.append("This face or edge has no axis.")
		"2_points":
			p = {"mode": "2pt", "p1": app._arr3(t.point(a, "point")), "p2": app._arr3(t.point(a, "point2"))}
		"point_direction":
			p = {"mode": "line", "o": app._arr3(t.point(a, "point")), "d": app._arr3(t.direction(a, "direction"))}
		"2_planes":
			p = {"mode": "planes", "plane1": t.plane_value(a, null, "plane", "plane_id"), "plane2": t.plane_value(a, null, "plane2", "plane2_id")}
	if not t.errs.is_empty():
		return t.bad_args()
	var probe := CadFeature.new()
	probe.type = "refaxis"
	probe.params = p
	if RefGeom.axis_of(app.doc, probe).is_empty():
		return AiTools.fail("These values do not define an axis (the points are the same, or the planes are parallel).")
	return await _add_reference("refaxis", "Eksen", p)


func _add_reference(type: String, prefix: String, p: Dictionary) -> Dictionary:
	return await t.add_feature(type, prefix, p)


# ---------------------------------------------------------------- gövdeler

func _set_body(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	t.check_revision(a)
	var id := t.integer(a, "body_id", 0, 100000)
	var label: Variant = t.text(a, "name", 60) if a.get("name") != null else null
	var mat: Variant = null
	if a.get("material") != null:
		mat = "" if str(a["material"]) == "" else t.find_material(t.text(a, "material", 100))
	if label == null and mat == null:
		t.errs.append("Give a name, a material or both.")
	if not t.errs.is_empty():
		return t.bad_args()
	t.body_ref(id)
	if not t.errs.is_empty():
		return t.bad_args()
	var doc: CadDocument = app.doc
	var change := func() -> int:
		BodyProps.set_props(doc, app.viewport.model, id, label, mat)
		return 0
	var res := await t.apply(change)
	if bool(res["isError"]):
		return res
	var d: Dictionary = JSON.parse_string(res["content"][0]["text"])
	d["bodies"] = t.bodies(true)
	d["part_mass_g"] = AiTools.r(float(BodyProps.mass(doc, app.viewport.model)["mass"]))
	return AiTools.ok(d)


func _move_body(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	t.check_revision(a)
	var id := t.integer(a, "body_id", 0, 100000)
	var mv := t.point(a, "translate", Vector3.ZERO)
	var angle := t.num(a, "angle", -360.0, 360.0, 0.0)
	var axis := t.axis_value(a, "y")
	var copy := t.boolean(a, "copy", false)
	if t.errs.is_empty() and angle == 0.0 and mv == Vector3.ZERO:
		t.errs.append("Give translate, angle or both.")
	if not t.errs.is_empty():
		return t.bad_args()
	var ref := t.body_ref(id)
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("move_body", "Gövde Taşı/Kopyala", {"body": ref, "t": app._arr3(mv), "axis": axis, "angle": angle, "copy": copy})


func _combine_bodies(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	t.check_revision(a)
	var op := t.choice(a, "operation", ["add", "subtract", "intersect"])
	var list := t.ids(a, "body_ids", 2, 50)
	if not t.errs.is_empty():
		return t.bad_args()
	var refs := t.body_refs(list)
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("combine", "Gövdeleri Birleştir", {"op": "common" if op == "intersect" else op, "bodies": refs})


func _split_body(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var plane := t.plane_value(a)
	var off := t.num(a, "offset", -AiTools.MAX_COORD, AiTools.MAX_COORD, 0.0)
	var keep := t.choice(a, "keep", ["both", "positive", "negative"], "both")
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("split", "Böl", {"plane": plane, "offset": off, "keep": {"both": "both", "positive": "pos", "negative": "neg"}[keep]})


func _import_model(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var p := t.input_file(a, "name", ["step", "stp", "stl", "iges", "igs"])
	var scale := t.num(a, "scale", 0.0001, 10000.0, 1.0)
	var mv := t.point(a, "position", Vector3.ZERO)
	if not t.errs.is_empty():
		return t.bad_args()
	var params := {"path": p, "scale": scale}
	if mv != Vector3.ZERO:
		params["move"] = app._arr3(mv)
	if a.get("scale_xyz") != null:
		var f3 := t.point(a, "scale_xyz")
		if minf(f3.x, minf(f3.y, f3.z)) < 0.0001:
			t.errs.append("'scale_xyz' must contain three positive numbers.")
		params.merge({"sx": f3.x, "sy": f3.y, "sz": f3.z, "origin": app._arr3(t.point(a, "scale_center", Vector3.ZERO))})
	if a.get("stretch") != null:
		var list: Variant = a["stretch"]
		if not (list is Array) or (list as Array).is_empty() or (list as Array).size() > 20 or p.get_extension().to_lower() != "stl":
			return AiTools.fail("'stretch' must be a list of 1 to 20 objects and only works with STL files.")
		var out: Array = []
		for it in list:
			if not (it is Dictionary):
				return AiTools.fail("Every item in 'stretch' must be an object.")
			var from := t.num(it, "from", -AiTools.MAX_COORD, AiTools.MAX_COORD)
			var to := t.num(it, "to", -AiTools.MAX_COORD, AiTools.MAX_COORD)
			out.append({"axis": t.choice(it, "axis", ["x", "y", "z"]), "a": from, "b": to, "add": t.num(it, "add", -AiTools.MAX_COORD, AiTools.MAX_COORD)})
			if t.errs.is_empty() and to - from < 0.001:
				t.errs.append("In 'stretch', 'to' must be greater than 'from'.")
		params["stretch"] = out
	if not t.errs.is_empty():
		return t.bad_args()
	return await t.add_feature("import", "İçe Aktarılan", params, {"solid": true})


# ---------------------------------------------------------------- düzenleme, malzeme, denklemler

func _edit_feature(a: Dictionary) -> Dictionary:
	var f := t.feature_of(a)
	if f == null:
		return t.bad_args()
	var fields := _fields(f)
	var values := {}
	var new_name := t.text(a, "name", 80) if a.get("name") != null else ""
	var exprs := Equations.feature_exprs(f)
	for key in a:
		if key in ["feature_id", "name"] or a[key] == null:
			continue
		if not fields.has(key):
			t.errs.append("A feature of type '%s' has no '%s' here. Values that can be changed: %s." % [f.type, AiBridge.clean_name(str(key)),
				", ".join(PackedStringArray(["name"] + fields.keys()))])
			break
		var pk := str(fields[key])
		if exprs.has(pk):
			t.errs.append("'%s' is driven by the equation %s. Change its variable with set_variable, or change the equation with set_equation." % [key, str(exprs[pk])])
			break
		match key:
			"count", "count2":
				values[pk] = t.integer(a, key, 2, 200)
			"reverse", "reverse2", "flip":
				values[pk] = t.boolean(a, key)
			"angle":
				if f.type in ["revolve", "cpattern", "srf_revolve"]:
					values[pk] = t.num(a, key, 0.1, 360.0)
				else:
					values[pk] = t.num(a, key, 1.0, 180.0) if f.type == "sm_edge" else t.num(a, key, -360.0, 360.0)
			"rotation":
				values[pk] = t.num(a, key, -360.0, 360.0)
			"k_factor":
				values[pk] = t.num(a, key, 0.0, 1.0)
			"length", "start_gap", "end_gap":
				values[pk] = t.num(a, key, 0.0, AiTools.MAX_COORD)
			"offset", "face_offset":
				values[pk] = t.num(a, key, -AiTools.MAX_COORD, AiTools.MAX_COORD)
			_:
				values[pk] = t.num(a, key, 0.001, AiTools.MAX_COORD)
	if t.errs.is_empty() and values.is_empty() and new_name == "":
		t.errs.append("Give at least one value to change.")
	if not t.errs.is_empty():
		return t.bad_args()
	var change := func() -> int:
		if new_name != "":
			f.name = new_name
		f.params.merge(values, true)
		if f.type == "refplane" and values.has("dist"):
			f.params["flip"] = false
		return f.id
	return await t.apply(change)


func _suppress_feature(a: Dictionary) -> Dictionary:
	var f := t.feature_of(a)
	var on := t.boolean(a, "suppressed")
	if not t.errs.is_empty():
		return t.bad_args()
	var change := func() -> int:
		f.suppressed = on
		return f.id
	return await t.apply(change)


## Özelliğin sırasını değiştirir ya da geri alma çubuğunu taşır
func _arrange_features(a: Dictionary) -> Dictionary:
	var doc: CadDocument = app.doc
	var given: Array = ["move_id", "roll_back_after_id", "roll_to_end"].filter(func(k: String) -> bool: return a.get(k) != null)
	if given.size() != 1:
		return AiTools.fail("Give exactly one of move_id, roll_back_after_id and roll_to_end.")
	var index := -1
	var f: CadFeature = null
	match str(given[0]):
		"move_id":
			f = t.feature_of(a, "move_id")
			var after := t.integer(a, "after_id", 0, 1000000000, 0)
			if not t.errs.is_empty():
				return t.bad_args()
			index = 0
			if after > 0:
				var af := doc.get_feature(after)
				if af == null or af == f:
					return AiTools.fail("after_id must be another feature, or 0 for the start of the list.")
				index = doc.index_of(after) + (0 if doc.index_of(f.id) < doc.index_of(after) else 1)
			if not doc.can_move(f.id, index):
				return AiTools.fail("The feature cannot be there: it would be before something it needs, after something that needs it, or it is already there.")
		"roll_back_after_id":
			f = t.feature_of(a, "roll_back_after_id")
			if f == null:
				return t.bad_args()
			index = doc.index_of(f.id) + 1
		"roll_to_end":
			if not t.boolean(a, "roll_to_end"):
				return AiTools.fail("roll_to_end can only be true.")
	var moving := str(given[0]) == "move_id"
	var change := func() -> int:
		if moving:
			doc.move_feature(f.id, index)
		else:
			doc.set_rollback(index)
		return f.id if moving else 0
	return await t.apply(change)


func _set_units(a: Dictionary) -> Dictionary:
	var sys := t.choice(a, "system", Units.SYSTEM_ORDER)
	if not t.errs.is_empty():
		return t.bad_args()
	var change := func() -> int:
		Units.set_system(sys)
		return 0
	return await t.apply(change, {"units": sys, "note": "Only the display changes. These tools always use millimetres, but equations use the display unit."})


## Bu özelliğe doğrudan ya da dolaylı dayanan özellikler
func _dependents(id: int) -> Array:
	var out: Array = []
	var todo: Array = [id]
	while not todo.is_empty():
		for cid: int in app.doc.children_of(todo.pop_back()):
			if cid != id and not out.has(cid):
				out.append(cid)
				todo.append(cid)
	return out


func _delete_feature(a: Dictionary) -> Dictionary:
	var f := t.feature_of(a)
	var with_deps := t.boolean(a, "delete_dependents", false)
	if not t.errs.is_empty():
		return t.bad_args()
	var doc: CadDocument = app.doc
	var deps := _dependents(f.id)
	var names := PackedStringArray()
	for id in deps:
		names.append("%s (id %d)" % [doc.get_feature(id).name, id])
	if not deps.is_empty() and not with_deps:
		return AiTools.fail("Nothing was deleted, because these features depend on it: %s. To delete them too, set delete_dependents to true." % ", ".join(names))
	var fid := f.id
	var change := func() -> int:
		for id in deps:
			doc.remove_feature(id)
		doc.remove_feature(fid)
		if doc.rollback > doc.features.size():
			doc.rollback = -1
		return 0
	return await t.apply(change, {"deleted": PackedStringArray(["%s (id %d)" % [f.name, fid]]) + names})


func _set_material(a: Dictionary) -> Dictionary:
	var mat := t.find_material(t.text(a, "material", 100))
	if not t.errs.is_empty():
		return t.bad_args()
	var doc: CadDocument = app.doc
	var change := func() -> int:
		doc.material = mat
		return 0
	return await t.apply(change, {"material": AiTools.english(mat)})


func _set_variable(a: Dictionary) -> Dictionary:
	var var_name := t.text(a, "name", 60)
	if t.errs.is_empty() and not Equations.valid_var_name(var_name):
		t.errs.append("A variable name must start with a letter and contain only letters, digits and _.")
	if (a.get("value") == null) == (a.get("equation") == null):
		t.errs.append("Give either value or equation.")
	if not t.errs.is_empty():
		return t.bad_args()
	var expr := ""
	if a.get("equation") != null:
		expr = t.text(a, "equation", 200)
		var why := t.expression_problem(expr) if t.errs.is_empty() else ""
		if why == "" and RegEx.create_from_string("(^|[^A-Za-z0-9_@])" + var_name + "($|[^A-Za-z0-9_@])").search(expr) != null:
			why = "A variable cannot use itself."
		if why != "":
			return AiTools.fail(why)
	else:
		expr = String.num(t.num(a, "value", -1e6, 1e6), 6).trim_suffix(".0")
	if not t.errs.is_empty():
		return t.bad_args()
	var doc: CadDocument = app.doc
	var change := func() -> int:
		for v in doc.variables:
			if str(v["name"]) == var_name:
				v["expr"] = expr
				return 0
		doc.variables.append({"name": var_name, "expr": expr})
		return 0
	var before: Array = Equations.variable_values(doc)["errors"]
	var res := await t.apply(change, {"variable": {"name": var_name, "equation": expr}})
	var after: Array = Equations.variable_values(doc)["errors"]
	if not bool(res["isError"]) and after.size() > before.size():
		doc.undo()
		doc._redo.pop_back()
		await t.settle()
		return AiTools.fail("The change was undone because a variable could not be calculated. Variables can only use variables above them in the list.")
	return res


## Özellik ölçüsünü denkleme bağlar ya da denklemi kaldırır
func _set_equation(a: Dictionary) -> Dictionary:
	var f := t.feature_of(a)
	if f == null:
		return t.bad_args()
	if f.is_sketch():
		return AiTools.fail("For dimensions in a sketch, use edit_constraints (set or add a dimension with equation).")
	var linkable: Array = []
	var fields := _fields(f)
	for k in fields:
		if Equations.FEATURE_KEYS.has(fields[k]):
			linkable.append(k)
	if linkable.is_empty():
		return AiTools.fail("This feature has no value that can be linked to an equation.")
	var key := t.choice(a, "value", linkable)
	var expr: Variant = a.get("equation")
	if not (expr is String):
		t.errs.append("'equation' must be a text (empty to remove the equation).")
	if not t.errs.is_empty():
		return t.bad_args()
	var ex := (expr as String).strip_edges()
	var pk := str(fields[key])
	if ex != "":
		var why := t.expression_problem(ex)
		if why != "":
			return AiTools.fail(why)
	elif not Equations.feature_exprs(f).has(pk):
		return AiTools.fail("This value has no equation.")
	var change := func() -> int:
		if ex == "":
			f.params.erase(pk + "_expr")
		else:
			f.params[pk + "_expr"] = ex
			if pk == "dist":
				f.params["flip"] = false
		return f.id
	return await t.apply(change)
