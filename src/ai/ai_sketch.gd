class_name AiSketch
extends RefCounted
## Yapay zekâ komutu: var olan taslağı düzenleme (ekle, sil, kırp, uzat, ofset, aynala, köşe, taşı, çoğalt, blok,
## model kenarlarını al). Adımlar taslağın kopyasında sırayla uygulanır; biri olmazsa hiçbir şey değişmez.

const STEPS := ["add", "delete", "construction", "trim", "extend", "offset", "mirror", "fillet", "chamfer", "move",
	"linear_pattern", "circular_pattern", "project", "block", "explode_block"]
const MAX_ENTITIES := 2000
const HINTS := {
	"trim": "Only lines, circles and arcs can be trimmed.",
	"extend": "Only lines and arcs can be extended, and there must be something to extend to.",
	"offset": "The offset could not be made. The distance may be too large for an arc.",
	"mirror": "Text cannot be mirrored, and axis_id must be a line.",
	"fillet": "Each point must be the corner of exactly two lines, and the radius must fit.",
	"chamfer": "Each point must be the corner of exactly two lines, and the distance must fit.",
}

const HANDLERS := {"edit_sketch": ["_edit", "part"]}

var t: AiTools
var app: Node


func _init(tools: AiTools) -> void:
	t = tools
	app = tools.app


func _edit(a: Dictionary) -> Dictionary:
	var part: AiPart = t.modules[1]
	var f := part._sketch_of(a)
	if f == null:
		return t.bad_args()
	var raw: Variant = a.get("steps")
	if not (raw is Array) or (raw as Array).is_empty() or (raw as Array).size() > 50:
		return AiTools.fail("'steps' must be a list of 1 to 50 objects.")
	var sk := f.sketch.clone()
	var results: Array = []
	for i in (raw as Array).size():
		var st: Variant = raw[i]
		var where := "steps[%d]: " % i
		if not (st is Dictionary):
			return AiTools.fail(where + "must be an object. Nothing was changed.")
		var before := {}
		for e in sk.entities:
			before[int(e["id"])] = true
		var weights := {}
		var why := _step(sk, f.plane, st, weights)
		if why == "" and not t.errs.is_empty():
			why = " ".join(t.errs)
		if why != "":
			return AiTools.fail(where + why + " Nothing was changed.")
		if sk.entities.size() > MAX_ENTITIES:
			return AiTools.fail(where + "the sketch would have too many shapes. Nothing was changed.")
		var solver := SketchSolver.new(sk, weights)
		if not bool(solver.solve()["ok"]):
			return AiTools.fail(where + "this conflicts with the relations or dimensions of the sketch (get_sketch shows them, edit_constraints removes them). Nothing was changed.")
		solver.apply()
		var made: Array = []
		for e in sk.entities:
			if not before.has(int(e["id"])):
				made.append(int(e["id"]))
		results.append({"do": st["do"], "new_entity_ids": made})
	var change := func() -> int:
		f.sketch = sk
		return f.id
	return await t.apply(change, {"steps": results}.merged(AiPart._profile_note(sk)))


func _entity_ids(sk: Sketch, st: Dictionary) -> Array:
	var list := t.ids(st, "entity_ids", 1, 300)
	for id in list:
		if sk.get_entity(id).is_empty():
			t.errs.append("There is no entity with id %d." % id)
	return list


func _v2(st: Dictionary, key: String, def: Variant = null) -> Vector2:
	var v: Variant = AiTools.vec2(st.get(key, def))
	if v == null:
		t.errs.append("'%s' must be [x, y]." % key)
		return Vector2.ZERO
	return v


## Dönüş: hata metni ya da "" (parametre hataları t.errs'te)
func _step(sk: Sketch, plane: SketchPlane, st: Dictionary, weights: Dictionary) -> String:
	var kind := t.choice(st, "do", STEPS)
	if not t.errs.is_empty():
		return ""
	match kind:
		"add":
			return _add(sk, st)
		"project":
			return _project(sk, plane, st)
		"trim", "extend":
			var id := t.integer(st, "entity_id", 0, 1000000000)
			var at := _v2(st, "at")
			if not t.errs.is_empty():
				return ""
			return _done(SketchOps.trim(sk, id, at) if kind == "trim" else SketchOps.extend(sk, id, at), kind)
		"fillet", "chamfer":
			var size := t.num(st, "distance", 0.001, AiTools.MAX_COORD)
			var pts := t.ids(st, "point_ids", 1, 100)
			if not t.errs.is_empty():
				return ""
			for pid in pts:
				var why := _done(SketchOps.fillet(sk, pid, size) if kind == "fillet" else SketchOps.chamfer(sk, pid, size), kind) if sk.points.has(pid) else "there is no point with id %d." % pid
				if why != "":
					return why
			return ""
		"explode_block":
			var bid := sk.block_of_entity(t.integer(st, "entity_id", 0, 1000000000))
			if bid < 0:
				return "this entity is not in a block."
			sk.explode_block(bid)
			return ""
	var list := _entity_ids(sk, st)
	if not t.errs.is_empty():
		return ""
	match kind:
		"delete":
			for id in list:
				sk.remove_entity(id)
		"construction":
			var on := t.boolean(st, "on", true)
			for id in list:
				var e := sk.get_entity(id)
				if str(e["type"]) == "text":
					return "text cannot be construction geometry."
				e["construction"] = on
		"offset":
			return _done(SketchOps.offset(sk, list, t.num(st, "distance", -AiTools.MAX_COORD, AiTools.MAX_COORD)), kind) if t.errs.is_empty() else ""
		"mirror":
			var axis := t.integer(st, "axis_id", 0, 1000000000)
			return _done(SketchOps.mirror(sk, list, axis), kind) if t.errs.is_empty() else ""
		"move":
			return _move(sk, list, st, weights)
		"linear_pattern":
			var step := _v2(st, "translate")
			var n := t.integer(st, "count", 2, 200)
			if t.errs.is_empty() and (step.length() < 0.001 or list.size() * n > MAX_ENTITIES):
				return "translate must not be zero, and there can be at most %d shapes." % MAX_ENTITIES
			if t.errs.is_empty():
				SketchOps.linear_pattern(sk, list, step, n)
		"circular_pattern":
			var c := _v2(st, "center", [0, 0])
			var n2 := t.integer(st, "count", 2, 360)
			var ang := t.num(st, "angle", -360.0, 360.0, 360.0)
			if t.errs.is_empty() and (absf(ang) < 0.01 or list.size() * n2 > MAX_ENTITIES):
				return "angle must not be zero, and there can be at most %d shapes." % MAX_ENTITIES
			if t.errs.is_empty():
				SketchOps.circular_pattern(sk, list, c, n2, ang)
		"block":
			if sk.make_block(list) < 0:
				return "these shapes are already in a block."
	return ""


static func _done(res: Dictionary, kind: String) -> String:
	return "" if bool(res.get("ok", false)) else str(HINTS.get(kind, "this could not be done."))


## Yeni şekiller; var olan uç noktaların üstüne gelen uçlar onlara bağlanır
func _add(sk: Sketch, st: Dictionary) -> String:
	var raw: Variant = st.get("entities")
	if not (raw is Array) or (raw as Array).is_empty() or (raw as Array).size() > 300:
		return "'entities' must be a list of 1 to 300 shapes."
	var cache := {}
	for pid in sk.points:
		if pid != Sketch.ORIGIN and not sk.virtual_points.has(pid) and sk.block_of_point(pid) < 0:
			cache[Vector2i(((sk.points[pid] as Vector2) * 10000.0).round())] = pid
	for k in (raw as Array).size():
		var why := AiPart._add_entity(sk, raw[k], cache) if raw[k] is Dictionary else "must be an object."
		if why != "":
			return "entities[%d]: %s" % [k, why]
	return ""


## Model kenarlarını (ya da bir yüzün bütün kenarlarını) taslak düzlemine izdüşürür; eklenen şekiller sabitlenir
func _project(sk: Sketch, plane: SketchPlane, st: Dictionary) -> String:
	var why := t.brep_problem()
	if why != "":
		return why
	t.check_revision(st)
	var m: ModelMesh = app.viewport.model
	var list := t.ids(st, "edge_ids", 0, 300)
	if st.get("face_id") != null:
		var fid := t.integer(st, "face_id", 0, 1000000)
		if t.errs.is_empty() and fid >= m.brep_faces.size():
			return "there is no face with id %d." % fid
		if t.errs.is_empty():
			for id in m.brep_faces[fid].get("e", []):
				list.append(int(id))
	if not t.errs.is_empty():
		return ""
	if list.is_empty():
		return "give edge_ids or face_id."
	var edges: Array = []
	for id in list:
		if id >= m.brep_edges.size():
			return "there is no edge with id %d." % id
		edges.append(m.brep_edges[id])
	var res := SketchOps.convert_brep_edges(sk, plane, edges)
	return "" if bool(res.get("ok", false)) else "these edges have no usable shape on this sketch plane."


func _move(sk: Sketch, list: Array, st: Dictionary, weights: Dictionary) -> String:
	var mv := _v2(st, "translate", [0, 0])
	var ang := deg_to_rad(t.num(st, "angle", -360.0, 360.0, 0.0))
	var scale := t.num(st, "scale", 0.0001, 10000.0, 1.0)
	var c := _v2(st, "center", [0, 0])
	var copy := t.boolean(st, "copy", false)
	if not t.errs.is_empty():
		return ""
	if mv == Vector2.ZERO and ang == 0.0 and scale == 1.0:
		return "give translate, angle or scale."
	for id in list:
		if str(sk.get_entity(id)["type"]) == "text" and ang != 0.0:
			return "text cannot be rotated. Put it in another sketch on a rotated plane (create_plane with x_axis)."
		if not copy and Sketch.ORIGIN in Sketch.entity_point_ids(sk.get_entity(id)):
			return "entity %d uses the sketch origin as a point, so it cannot be moved. Use copy." % id
	var xf := func(p: Vector2) -> Vector2: return c + (p - c).rotated(ang) * scale + mv
	if copy:
		SketchOps.copy_entities(sk, list, xf, scale)
		return ""
	var keep := {}
	for pid in SketchOps.transform_points(sk, list, xf, scale):
		keep[pid] = 100000.0      # taşınan noktalar çözümde yerinde kalsın
	weights.merge({"points": keep, "radii": {}})
	return ""
