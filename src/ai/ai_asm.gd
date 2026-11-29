class_name AiAssembly
extends RefCounted
## Yapay zekâ komutları: montaj, bileşen yerleştirme, eşleştirmeler, mafsallar ve parça listesi.
##
## Mafsal = eşleştirme(ler) + sıfır konumu ve sınırlar (CadAssembly.joints). Montaj koordinatında bir nokta ve eksenle
## tanımlanır; geometri bileşenlerin yerel koordinatına çevrilip saklanır. set_joints, mafsaldan sonraki bütün
## zinciri birlikte döndürür / kaydırır, sonra çözücü konumları doğrular.

const JOINT_TYPES := ["revolute", "prismatic", "cylindrical", "ball", "fixed"]
const LOOSE := ["gear", "rack", "screw", "cam"]      # zinciri birbirine rijit bağlamayan eşleştirmeler

## Eşleştirmenin gerektirdiği geometri (referans başına): * hepsi, d düzlem ya da eksen, a eksen, p düzlem,
## l doğrusal kenar / eksen, c eksen, küre ya da nokta, t düzlem, silindir, koni ya da küre, f yüz
const NEEDS := {"coincident": "**", "parallel": "dd", "perpendicular": "dd", "tangent": "tt", "concentric": "cc", "distance": "**",
	"angle": "dd", "lock": "**", "width": "ddpp", "symmetric": "**p", "limit_distance": "**", "limit_angle": "dd",
	"hinge": "aapp", "gear": "aa", "rack": "aa", "screw": "aa", "slot": "*l", "cam": "*f"}
const NEED_TEXT := {"d": "a planar face, an axis, a cylinder or an edge", "a": "an axis, a cylinder or an edge", "p": "a planar face or datum plane",
	"l": "a straight edge or datum axis", "c": "an axis, a cylinder, an edge, a sphere or a point", "t": "a planar, cylindrical, conical or spherical face",
	"f": "a face"}

const HANDLERS := {
	"new_assembly": ["_new", "switch"], "open_assembly": ["_open", "switch"], "save_assembly": ["_save", "asm"],
	"insert_component": ["_insert", "asm"], "insert_standard_part": ["_insert_standard", "asm"],
	"place_component": ["_place", "asm"], "add_mate": ["_add_mate", "asm"], "edit_mate": ["_edit_mate", "asm"],
	"add_joint": ["_add_joint", "asm"], "set_joints": ["_set_joints", "asm"],
	"remove_from_assembly": ["_remove", "asm"], "bill_of_materials": ["_bom", "both"],
	"component_pattern": ["_pattern", "asm"], "exploded_view": ["_explode", "asm"], "motion_study": ["_motion", "asm"],
}

var t: AiTools
var app: Node


func _init(tools: AiTools) -> void:
	t = tools
	app = tools.app


func _am() -> AssemblyMode:
	return app.asm_mode


func _check() -> AiCheck:
	return t.modules[2]


# ---------------------------------------------------------------- bilgi

static func rotation_of(b: Basis) -> Array:
	var e := b.orthonormalized().get_euler(EULER_ORDER_ZYX)
	return [AiTools.r(rad_to_deg(e.x)), AiTools.r(rad_to_deg(e.y)), AiTools.r(rad_to_deg(e.z))]


## Bileşenin montajdaki sınır kutusu (eğik duruyorsa köşe noktalarından: kutunun kutusu gereğinden büyük olurdu)
static func box_of(m: ModelMesh, xf: Transform3D) -> AABB:
	var straight := true
	for k in 3:
		var v := xf.basis[k].abs()
		straight = straight and maxf(v.x, maxf(v.y, v.z)) > 0.999999
	if straight:
		return xf * BodyProps.exact_box(m)
	var pts: PackedVector3Array = xf * m.verts
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = lo.min(p)
		hi = hi.max(p)
	return AABB(lo, hi - lo)


func comp_info(c: Dictionary) -> Dictionary:
	var am := _am()
	var id := int(c["id"])
	var src: Dictionary = c["src"]
	var p: Dictionary = am.parts.get(am.asm.key_of(c), {})
	var d := {"id": id, "name": str(c["name"]), "source": Toolbox.designation(src["toolbox"]) if src.has("toolbox") else str(src.get("path", "")).get_file(),
		"position": AiTools.a3((c["xf"] as Transform3D).origin), "rotation": rotation_of((c["xf"] as Transform3D).basis),
		"fixed": bool(c.get("fixed", false)), "degrees_of_freedom": am.dof_of(id)}
	var m: ModelMesh = p.get("model")
	if m != null and not m.is_empty():
		var bb := box_of(m, c["xf"])
		d["min"] = AiTools.a3(bb.position)
		d["max"] = AiTools.a3(bb.end)
	for k in ["hidden", "suppressed"]:
		if bool(c.get(k, false)):
			d[k] = true
	if c.has("pattern"):
		d["pattern_copy"] = true
	if str(p.get("error", "")) != "":
		d["error"] = str(p["error"])
	return d


func joint_info(j: Dictionary) -> Dictionary:
	var d := {"id": int(j["id"]), "name": str(j["name"]), "type": str(j["type"]), "base_id": int(j["a"]), "moving_id": int(j["b"])}
	var xa: Transform3D = _am().asm.get_comp(int(j["a"]))["xf"]
	d["point"] = AiTools.a3(xa * MateSolver.v3(j["pa"]))
	if str(j["type"]) in ["revolute", "prismatic", "cylindrical"]:
		d["axis"] = AiTools.a3(xa.basis * MateSolver.v3(j["da"]))
		d["value"] = AiTools.r(joint_value(j))
		d["unit"] = "mm" if str(j["type"]) == "prismatic" else "degrees"
		if str(j["type"]) == "cylindrical":
			d["position_mm"] = AiTools.r(_slide(j))
		if j.has("min"):
			d["min"] = AiTools.r(float(j["min"]))
			d["max"] = AiTools.r(float(j["max"]))
	return d


## Eksen boyunca konum (mm)
func _slide(j: Dictionary) -> float:
	var asm := _am().asm
	var xa: Transform3D = asm.get_comp(int(j["a"]))["xf"]
	var xb: Transform3D = asm.get_comp(int(j["b"]))["xf"]
	return (xb * MateSolver.v3(j["pb"]) - xa * MateSolver.v3(j["pa"])).dot((xa.basis * MateSolver.v3(j["da"])).normalized())


## Mafsalın şimdiki değeri (derece ya da mm)
func joint_value(j: Dictionary) -> float:
	if str(j["type"]) == "prismatic":
		return _slide(j)
	var asm := _am().asm
	var xa: Transform3D = asm.get_comp(int(j["a"]))["xf"]
	var xb: Transform3D = asm.get_comp(int(j["b"]))["xf"]
	var v := rad_to_deg(MateSolver.relative_angle((xa.basis * MateSolver.v3(j["da"])).normalized(), xa, MateSolver.v3(j["ua"]), xb, MateSolver.v3(j["ub"])))
	if j.has("min"):
		var mid := (float(j["min"]) + float(j["max"])) * 0.5
		v = mid + wrapf(v - mid, -180.0, 180.0)
	return v


func state() -> Dictionary:
	var am := _am()
	var asm := am.asm
	var comps: Array = []
	for c in asm.comps.slice(0, 200):
		comps.append(comp_info(c))
	var owned := {}
	var joints: Array = []
	for j in asm.joints:
		joints.append(joint_info(j))
		for mid in j["mates"]:
			owned[int(mid)] = int(j["id"])
	var mates: Array = []
	for m in asm.mates.slice(0, 300):
		if not bool(m.get("_temp", false)):
			mates.append(_mate_info(m, owned))
	var d := {"assembly": {"name": asm.name, "file": asm.file_path.get_file(), "unsaved_changes": asm.dirty},
		"components": comps, "mates": mates, "joints": joints, "patterns": asm.patterns.map(pattern_info),
		"rotation_format": "[rx, ry, rz] in degrees: first around the assembly X axis, then Y, then Z"}
	if not asm.explode.is_empty():
		d["exploded_view"] = {"shown": asm.exploded, "steps": asm.explode.map(func(x: Dictionary) -> Dictionary:
			return {"component_ids": x["comps"], "direction": AiTools.a3(x["dir"]), "distance": AiTools.r(float(x["dist"]))})}
	if asm.comps.size() > comps.size():
		d["more_components"] = asm.comps.size() - comps.size()
	var bb := AABB()
	var first := true
	for c in asm.comps:
		var m0: ModelMesh = am.parts.get(asm.key_of(c), {}).get("model")
		if m0 != null and not m0.is_empty() and not bool(c.get("hidden", false)) and not bool(c.get("suppressed", false)):
			bb = box_of(m0, c["xf"]) if first else bb.merge(box_of(m0, c["xf"]))
			first = false
	if not first:
		var mt := am.mass_totals()
		d["model"] = {"min": AiTools.a3(bb.position), "max": AiTools.a3(bb.end), "size": AiTools.a3(bb.size),
			"mass_g": AiTools.r(float(mt["mass"])), "volume_mm3": AiTools.r(float(mt["volume"])), "center_of_mass": AiTools.a3(mt["center"])}
	return d


func pattern_info(p: Dictionary) -> Dictionary:
	var d := {"id": int(p["id"]), "name": str(p["name"]), "type": str(p["type"]), "component_ids": p["seeds"], "count": int(p["count"]),
		"copy_ids": _am().asm.pattern_instances(int(p["id"])).map(func(c: Dictionary) -> int: return int(c["id"]))}
	d["angle" if str(p["type"]) == "circular" else "spacing"] = AiTools.r(float(p["total"] if str(p["type"]) == "circular" else p["spacing"]))
	return d


func _mate_info(m: Dictionary, owned: Dictionary) -> Dictionary:
	var type := str(m["type"])
	var d := {"id": int(m["id"]), "name": str(m["name"]), "type": type,
		"component_ids": (m["refs"] as Array).map(func(r: Dictionary) -> int: return int(r["comp"]))}
	if type in ["distance", "angle", "rack", "screw"]:
		d["value"] = AiTools.r(float(m.get("value", 0.0)))
	if type in ["limit_distance", "limit_angle"]:
		d["min"] = AiTools.r(float(m.get("min", 0.0)))
		d["max"] = AiTools.r(float(m.get("max", 0.0)))
	if type == "gear":
		d["ratio"] = [AiTools.r(float(m.get("ratio_a", 1.0))), AiTools.r(float(m.get("ratio_b", 1.0)))]
	if bool(m.get("suppressed", false)):
		d["suppressed"] = true
	if str(m.get("error", "")) != "":
		d["error"] = str(m["error"])
	if owned.has(int(m["id"])):
		d["joint_id"] = owned[int(m["id"])]
	return d


# ---------------------------------------------------------------- işlem

func _bad() -> Array:
	return (_am().last_solve.get("bad", []) as Array).map(func(x: Variant) -> int: return int(x))


func _rollback(was_dirty: bool) -> void:
	var asm := _am().asm
	asm.undo()
	asm._redo.pop_back()
	asm.dirty = was_dirty
	await _reload()


func _reload() -> bool:
	var am := _am()
	am._validate_sel()
	am.load_parts()
	var done := await t.settle()
	am.solve()
	am.refresh()
	return done


func after_history() -> Dictionary:
	var done := await _reload()
	return AiTools.ok({"status": "done" if done else "still calculating", "revision": t.revision}.merged(state()))


func _poses() -> Dictionary:
	var out := {}
	for c in _am().asm.comps:
		out[int(c["id"])] = c["xf"]
	return out


func _restore(poses: Dictionary) -> void:
	for c in _am().asm.comps:
		c["xf"] = poses.get(int(c["id"]), c["xf"])


## Eşleştirmeyi en az hareketle sağlar: önce yalnız bir bileşen oynar, sonra mafsal değerleri korunarak hepsi,
## olmazsa her şey serbest. before: eşleştirmeden önceki konumlar, old_bad: önceden hatalı eşleştirmeler
func _least_move(mid: int, before: Dictionary, old_bad: Array) -> void:
	var am := _am()
	var asm := am.asm
	var good := func() -> bool: return _bad().all(func(id: int) -> bool: return id in old_bad)
	var movable: Array = []
	for ref in asm.get_mate(mid)["refs"]:
		var c := asm.get_comp(int(ref["comp"]))
		if not bool(c.get("fixed", false)) and not c.has("pattern") and not movable.has(int(c["id"])):
			movable.append(int(c["id"]))
	# Önce en az eşleştirmesi olan, eşitse en son eklenen bileşen
	movable.sort_custom(func(x: int, y: int) -> bool:
		var nx := asm.mates_of(x).size()
		var ny := asm.mates_of(y).size()
		return nx < ny if nx != ny else x > y)
	for id: int in movable:
		_restore(before)
		am.solve({"pinned": before.keys().filter(func(k: int) -> bool: return k != id)})
		if good.call():
			return
	if not asm.joints.is_empty():
		_restore(before)
		var n := asm.mates.size()
		for j in asm.joints:
			var xa: Transform3D = asm.get_comp(int(j["a"]))["xf"]
			var xb: Transform3D = asm.get_comp(int(j["b"]))["xf"]
			var o := xa * MateSolver.v3(j["pa"])
			asm.mates.append({"id": -1000 - int(j["id"]), "name": "", "type": "lock", "value": 0.0, "align": "", "flip": false,
				"suppressed": false, "error": "", "_temp": true, "ref_xf": CadAssembly.xf_to_array(xa.affine_inverse() * xb),
				"refs": [_geo_ref(asm.get_comp(int(j["a"])), "point", o, Vector3.UP), _geo_ref(asm.get_comp(int(j["b"])), "point", o, Vector3.UP)]})
		am.solve()
		var fits: bool = good.call()
		asm.mates.resize(n)
		if fits:
			return
	_restore(before)
	am.solve()


## Montajı değiştirir (tek geri alma adımı). change() hata metni ya da "" döndürür. Yeni eşleştirme ya da bileşen
## hatası çıkarsa, veya verify() hata döndürürse geri alınır. opts: çözücü seçenekleri (pinned...)
func apply(change: Callable, opts := {}, verify := Callable(), extra := Callable()) -> Dictionary:
	var am := _am()
	var asm := am.asm
	am.solve()
	var old_bad := _bad()
	var old := {}
	for c in asm.comps:
		old[int(c["id"])] = [c["xf"], str(am.parts.get(asm.key_of(c), {}).get("error", ""))]
	var was_dirty := asm.dirty
	asm.checkpoint()
	var why: String = change.call()
	if why == "":
		asm.commit()
		am.load_parts()
		if not await t.settle():
			return AiTools.ok({"status": "still calculating", "note": "The change was made, but parts are still being calculated. Call get_state in a little while."})
		if not opts.is_empty():
			am.solve(opts)
		am.solve()
		var names := PackedStringArray()
		for id in _bad():
			if not old_bad.has(id):
				names.append("%s (id %d)" % [str(asm.get_mate(id).get("name", "mate")), id])
		if not names.is_empty():
			why = "these mates cannot be satisfied: " + ", ".join(names)
		for c in asm.comps:
			var e := str(am.parts.get(asm.key_of(c), {}).get("error", ""))
			if e != "" and (not old.has(int(c["id"])) or str(old[int(c["id"])][1]) == ""):
				why = "component %s: %s" % [str(c["name"]), e]
		if why == "" and verify.is_valid():
			why = verify.call()
	if why != "":
		await _rollback(was_dirty)
		return AiTools.fail("Nothing was changed: " + why)
	am.refresh()
	am.update_title()
	var moved: Array = []
	for c in asm.comps:
		var o: Variant = old.get(int(c["id"]))
		if o == null or not (o[0] as Transform3D).is_equal_approx(c["xf"]):
			moved.append(comp_info(c))
	var res := {"status": "done", "revision": t.revision, "changed_components": moved.slice(0, 60)}
	if extra.is_valid():
		res.merge(extra.call())
	return AiTools.ok(res)


## [rx, ry, rz] (derece, sabit eksenler, önce X sonra Y sonra Z) -> Basis
func _rotation(a: Dictionary, def: Basis) -> Basis:
	if a.get("rotation") == null:
		return def
	var v := t.point(a, "rotation")
	return Basis.from_euler(Vector3(deg_to_rad(v.x), deg_to_rad(v.y), deg_to_rad(v.z)), EULER_ORDER_ZYX).orthonormalized()


# ---------------------------------------------------------------- dosyalar

func _new(a: Dictionary) -> Dictionary:
	var n := t.text(a, "name", 80)
	if not t.errs.is_empty():
		return t.bad_args()
	var b := t.backup_unsaved()
	if b.has("error"):
		return AiTools.fail(b["error"])
	app._new_assembly()
	var am := _am()
	if not am.is_open():
		return AiTools.fail("The assembly could not be created.")
	am.asm.name = n
	am.asm.dirty = false
	am.refresh()
	return AiTools.ok({"status": "done", "assembly": n, "coordinates": AiTools.COORDS}.merged(b))


func _open(a: Dictionary) -> Dictionary:
	var p := t.input_file(a, "name", ["dasm", "dasmt"])
	if not t.errs.is_empty():
		return t.bad_args()
	var probe: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	if not (probe is Dictionary) or str(probe.get("format", "")) != CadAssembly.FORMAT:
		return AiTools.fail("%s could not be opened. It may be damaged, or it may not be a DIY.CAD assembly." % p.get_file())
	var b := t.backup_unsaved()
	if b.has("error"):
		return AiTools.fail(b["error"])
	app._open_path(p)
	var am := _am()
	if not am.is_open() or am.asm.file_path != ("" if p.get_extension().to_lower() == "dasmt" else p):
		return AiTools.fail("%s could not be opened. It may be damaged." % p.get_file())
	var done := await t.settle()
	am.solve()
	return AiTools.ok({"status": "done" if done else "still calculating", "revision": t.revision}.merged(b).merged(state()))


func _save(a: Dictionary) -> Dictionary:
	var n := t.file_arg(a, "dasm")
	var overwrite := t.boolean(a, "overwrite", false)
	if not t.errs.is_empty():
		return t.bad_args()
	var out := t.output_file(n, overwrite)
	if out.has("error"):
		return AiTools.fail(out["error"])
	var am := _am()
	var p := str(out["path"])
	# Kullanıcının başka klasörden açtığı montajın dosyası değişmez: yalnız kopya yazılır
	var own := am.asm.file_path == "" or am.asm.file_path.replace("\\", "/").to_lower() == p.replace("\\", "/").to_lower()
	var err := am.asm.save_to(p) if own else am.asm.write_copy(p)
	if err != OK:
		AiTools.restore(out)
		return AiTools.fail("The assembly could not be saved (error %d)." % err)
	if own:
		app._note_file(p, "asm")
		am.load_parts()      # yollar yeni klasöre göre çözülür
		await t.settle()
	am.refresh()
	var res := t.written(out)
	if res.is_empty():
		return AiTools.fail("The assembly could not be written.")
	return AiTools.ok({"status": "saved" if own else "saved as a copy"}.merged(res))


# ---------------------------------------------------------------- bileşenler

func _add(src: Dictionary, label: String, a: Dictionary) -> Dictionary:
	var pos := t.point(a, "position", Vector3.ZERO)
	var rot := _rotation(a, Basis.IDENTITY)
	var fixed: Variant = t.boolean(a, "fixed") if a.get("fixed") != null else null
	if not t.errs.is_empty():
		return t.bad_args()
	var asm := _am().asm
	if asm.comps.size() >= 500:
		return AiTools.fail("This assembly already has 500 components.")
	var made := {}
	var change := func() -> String:
		var c := asm.add_component(src, Transform3D(rot, pos), label)
		if fixed != null:
			c["fixed"] = fixed
		made["id"] = int(c["id"])
		return ""
	var extra := func() -> Dictionary:
		return {"component": comp_info(asm.get_comp(made["id"]))}
	return await apply(change, {}, Callable(), extra)


func _insert(a: Dictionary) -> Dictionary:
	var p := t.input_file(a, "name", ["dcad", "dasm"])
	var label := t.text(a, "label", 60) if a.get("label") != null else ""
	if not t.errs.is_empty():
		return t.bad_args()
	if p.get_extension().to_lower() == "dasm" and p.simplify_path().to_lower() == _am().asm.file_path.simplify_path().to_lower():
		return AiTools.fail("An assembly cannot be inserted into itself.")
	return await _add({"path": p.simplify_path()}, label if label != "" else p.get_file().get_basename(), a)


func _insert_standard(a: Dictionary) -> Dictionary:
	var type := t.choice(a, "type", Toolbox.TYPES.keys())
	var spec := {"type": type}
	if type == "pin":
		spec["dia"] = int(t.choice(a, "size", Toolbox.sizes_for(type)))
	else:
		spec["size"] = t.choice(a, "size", Toolbox.sizes_for(type))
	if type in ["bolt", "pin"]:
		spec["length"] = t.integer(a, "length", 2, 500)
	if not t.errs.is_empty():
		return t.bad_args()
	return await _add({"toolbox": spec}, Toolbox.designation(spec), a)


func _place(a: Dictionary) -> Dictionary:
	var id := t.integer(a, "component_id", 1, 1000000000)
	if not t.errs.is_empty():
		return t.bad_args()
	var c := _check().comp(id)
	if c.is_empty():
		return t.bad_args()
	if c.has("pattern"):
		return AiTools.fail("This component is a pattern copy. Move the original instead.")
	var xf: Transform3D = c["xf"]
	var label := t.text(a, "name", 60) if a.get("name") != null else ""
	xf.basis = _rotation(a, xf.basis)
	xf.origin = t.point(a, "position", xf.origin)
	var angle := t.num(a, "angle", -360.0, 360.0, 0.0)
	if angle != 0.0:
		var rb := Basis(t.direction(a, "axis_direction"), deg_to_rad(angle))
		var about := t.point(a, "axis_point", xf.origin)
		xf = Transform3D((rb * xf.basis).orthonormalized(), about + rb * (xf.origin - about))
	xf.origin += t.point(a, "translate", Vector3.ZERO)
	var flags := {}
	for k in ["fixed", "hidden", "suppressed"]:
		if a.get(k) != null:
			flags[k] = t.boolean(a, k)
	if not t.errs.is_empty():
		return t.bad_args()
	var moves := not xf.is_equal_approx(c["xf"])
	if not moves and flags.is_empty() and label == "":
		return AiTools.fail("Give a new position, rotation or other value.")
	var asm := _am().asm
	var change := func() -> String:
		var cc := asm.get_comp(id)
		cc["xf"] = xf
		cc.merge(flags, true)
		if label != "":
			cc["name"] = label
		return ""
	# Bileşen verilen yerde tutulur, ona bağlı olanlar uyar; olmuyorsa geri alınır
	var verify := func() -> String:
		if moves and not (asm.get_comp(id)["xf"] as Transform3D).origin.distance_to(xf.origin) < 0.01:
			return "mates or joints hold this component in another place. Use set_joints, or change the mates."
		return ""
	var extra := func() -> Dictionary: return {"component": comp_info(asm.get_comp(id))}
	return await apply(change, {"pinned": [id]} if moves else {}, verify, extra)


func _remove(a: Dictionary) -> Dictionary:
	var keys: Array = ["component_id", "mate_id", "joint_id", "pattern_id"].filter(func(k: String) -> bool: return a.get(k) != null)
	if keys.size() != 1:
		return AiTools.fail("Give exactly one of component_id, mate_id, joint_id and pattern_id.")
	var id := t.integer(a, keys[0], 1, 1000000000)
	if not t.errs.is_empty():
		return t.bad_args()
	var asm := _am().asm
	var target: Dictionary = {}
	match str(keys[0]):
		"component_id":
			target = asm.get_comp(id)
		"mate_id":
			target = asm.get_mate(id)
			for j in asm.joints:
				if (j["mates"] as Array).any(func(x: Variant) -> bool: return int(x) == id):
					return AiTools.fail("This mate belongs to joint %d. Remove the joint instead." % int(j["id"]))
		"joint_id":
			target = asm.get_joint(id)
		"pattern_id":
			for p in asm.patterns:
				if int(p["id"]) == id:
					target = p
	if str(keys[0]) == "component_id" and target.has("pattern"):
		return AiTools.fail("This component is a pattern copy. Remove the pattern with pattern_id, or make it again with fewer copies.")
	if target.is_empty():
		return AiTools.fail("There is nothing with this id.")
	var removed := str(target.get("name", ""))
	var change := func() -> String:
		match str(keys[0]):
			"component_id":
				# Bileşenin mafsallarının öbür eşleştirmeleri de gider
				for j in asm.joints.duplicate():
					if int(j["a"]) == id or int(j["b"]) == id:
						for mid in j["mates"]:
							asm.remove_mate(int(mid))
				asm.remove_component(id)
			"mate_id":
				asm.remove_mate(id)
			"joint_id":
				for mid in target["mates"]:
					asm.remove_mate(int(mid))
			"pattern_id":
				asm.remove_pattern(id)
		return ""
	return await apply(change, {}, Callable(), func() -> Dictionary: return {"removed": removed})


# ---------------------------------------------------------------- eşleştirmeler

func _fits(need: String, g: Dictionary, kind: String) -> bool:
	match need:
		"*":
			return true
		"d":
			return MateSolver.is_plane(g) or MateSolver.has_axis(g)
		"a":
			return MateSolver.has_axis(g)
		"p":
			return MateSolver.is_plane(g)
		"l":
			return str(g["t"]) == "line"
		"c":
			return MateSolver.has_axis(g) or MateSolver.is_pointlike(g)
		"t":
			return str(g["t"]) in ["plane", "cyl", "cone", "sphere"]
	return kind == "face"


func _mate_ref(spec: Variant, i: int) -> Dictionary:
	var where := "refs[%d]" % i
	if not (spec is Dictionary):
		t.errs.append("%s must be an object." % where)
		return {}
	var src := _check().source(spec)
	if not t.errs.is_empty():
		return {}
	var m: ModelMesh = src["model"]
	var given: Array = ["face_id", "edge_id", "datum"].filter(func(k: String) -> bool: return spec.get(k) != null)
	if given.size() != 1:
		t.errs.append("%s needs exactly one of face_id, edge_id and datum." % where)
		return {}
	var ref := {}
	match str(given[0]):
		"face_id":
			var fid := t.integer(spec, "face_id", 0, 1000000)
			for ti in m.tri_count():
				if fid < m.brep_faces.size() and m.tri_face[ti] == fid:
					ref = MateGeom.face_ref(m, ti, m.verts[m.tris[ti * 3]])
					break
		"edge_id":
			ref = MateGeom.edge_ref(m, t.integer(spec, "edge_id", 0, 1000000))
		"datum":
			ref = MateGeom.origin_ref(t.choice(spec, "datum", MateGeom.ORIGIN_REFS.keys()))
	if ref.is_empty() and t.errs.is_empty():
		t.errs.append("%s: there is no usable %s with this id." % [where, str(given[0]).trim_suffix("_id")])
	if not ref.is_empty():
		ref["comp"] = int(src["comp"])
	return ref


func _add_mate(a: Dictionary) -> Dictionary:
	var type := t.choice(a, "type", NEEDS.keys())
	var raw: Variant = a.get("refs")
	var needs := str(NEEDS[type])
	if not (raw is Array) or (raw as Array).size() != needs.length():
		t.errs.append("'%s' needs %d refs." % [type, needs.length()])
	if not t.errs.is_empty():
		return t.bad_args()
	if (raw as Array).any(func(x: Variant) -> bool: return x is Dictionary and x.get("datum") == null):
		t.check_revision(a)
	var refs: Array = []
	for i in (raw as Array).size():
		var ref := _mate_ref(raw[i], i) if t.errs.is_empty() else {}
		if ref.is_empty():
			return t.bad_args()
		if not _fits(needs[i], ref["geo"], str(ref["kind"])):
			return AiTools.fail("refs[%d] of '%s' must be %s." % [i, type, NEED_TEXT[needs[i]]])
		refs.append(ref)
	if type == "tangent" and refs.all(func(x: Dictionary) -> bool: return MateSolver.is_plane(x["geo"])):
		return AiTools.fail("At least one face of a tangent mate must be round.")
	if type != "symmetric" and int(refs[0]["comp"]) == int(refs[1]["comp"]):
		return AiTools.fail("The first two refs must belong to different components.")
	var opts := {}
	if type in ["distance", "angle", "rack", "screw"]:
		opts["value"] = t.num(a, "value", 0.0, AiTools.MAX_COORD if type != "angle" else 180.0)
	if type in ["limit_distance", "limit_angle"]:
		opts["min"] = t.num(a, "min", -AiTools.MAX_COORD, AiTools.MAX_COORD)
		opts["max"] = t.num(a, "max", -AiTools.MAX_COORD, AiTools.MAX_COORD)
	var over := _mate_overrides(a, type)
	if not t.errs.is_empty():
		return t.bad_args()
	var am := _am()
	var asm := am.asm
	var made := {}
	# Eşleştirmeyi kullanıcının kullandığı kod kurar (hizalama ve yön en yakın seçenek); geri alma adımı apply'dadır
	var change := func() -> String:
		var before := _poses()
		var old_bad := _bad()
		var undo_size := asm._undo.size()
		var keep_opts: Dictionary = am.mate_opts.duplicate()
		am.mate_refs = refs
		am.mate_opts.merge(opts, true)
		if type == "screw":
			am.mate_opts["pitch"] = opts["value"]
		var m := am.apply_mate(type)
		am.mate_refs.clear()
		am.mate_type = ""
		am.mate_opts = keep_opts
		while asm._undo.size() > undo_size:
			asm._undo.pop_back()
		if m.is_empty():
			return app.status_label.text
		var mm := asm.get_mate(int(m["id"]))
		if str(mm.get("error", "")) != "" and over.is_empty():
			return "this mate cannot be satisfied with the existing mates (%s)" % str(mm["error"])
		mm.merge(over, true)
		made["id"] = int(m["id"])
		_least_move(int(m["id"]), before, old_bad)
		return ""
	var extra := func() -> Dictionary: return {"mate": _mate_info(asm.get_mate(made["id"]), {})}
	return await apply(change, {}, Callable(), extra)


## İsteğe bağlı eşleştirme ayarları
func _mate_overrides(a: Dictionary, type: String) -> Dictionary:
	var out := {}
	if a.get("align") != null:
		out["align"] = t.choice(a, "align", ["aligned", "anti"])
	if a.get("flip") != null:
		out["flip"] = t.boolean(a, "flip")
	if type == "gear":
		for k in ["ratio_a", "ratio_b"]:
			if a.get(k) != null:
				out[k] = t.num(a, k, 0.001, 100000.0)
	return out


func _edit_mate(a: Dictionary) -> Dictionary:
	var id := t.integer(a, "mate_id", 1, 1000000000)
	if not t.errs.is_empty():
		return t.bad_args()
	var asm := _am().asm
	var m := asm.get_mate(id)
	if m.is_empty():
		return AiTools.fail("There is no mate with id %d." % id)
	for j in asm.joints:
		if (j["mates"] as Array).any(func(x: Variant) -> bool: return int(x) == id):
			return AiTools.fail("This mate belongs to joint %d. Use set_joints, or remove the joint and add it again." % int(j["id"]))
	var type := str(m["type"])
	var vals := _mate_overrides(a, type)
	if a.get("value") != null:
		if type in ["distance", "angle", "rack", "screw"]:
			vals["value"] = t.num(a, "value", 0.0, AiTools.MAX_COORD if type != "angle" else 180.0)
		else:
			t.errs.append("A '%s' mate has no value." % type)
	for k in ["min", "max"]:
		if a.get(k) != null:
			if type in ["limit_distance", "limit_angle"]:
				vals[k] = t.num(a, k, -AiTools.MAX_COORD, AiTools.MAX_COORD)
			else:
				t.errs.append("A '%s' mate has no %s." % [type, k])
	if a.get("suppressed") != null:
		vals["suppressed"] = t.boolean(a, "suppressed")
	if t.errs.is_empty() and vals.is_empty():
		t.errs.append("Give at least one value to change.")
	if not t.errs.is_empty():
		return t.bad_args()
	var change := func() -> String:
		var before := _poses()
		var old_bad := _bad()
		asm.get_mate(id).merge(vals, true)
		_least_move(id, before, old_bad)
		return ""
	return await apply(change, {}, Callable(), func() -> Dictionary: return {"mate": _mate_info(asm.get_mate(id), {})})


# ---------------------------------------------------------------- mafsallar

## Montaj koordinatındaki geometriden bileşene bağlı başvuru
static func _geo_ref(c: Dictionary, type: String, p: Vector3, d: Vector3) -> Dictionary:
	var inv := (c["xf"] as Transform3D).affine_inverse()
	var lp := MateGeom.a3(inv * p)
	var ld := MateGeom.a3((inv.basis * d).normalized())
	var g := {"t": type, "p": lp}
	if type == "plane":
		g["n"] = ld
	elif type == "line":
		g["d"] = ld
	return {"comp": int(c["id"]), "kind": {"plane": "plane", "line": "axis"}.get(type, "point"), "name": "", "fid": -1, "geo": g,
		"label": {"plane": "Mafsal düzlemi", "line": "Mafsal ekseni"}.get(type, "Mafsal noktası")}


func _add_joint(a: Dictionary) -> Dictionary:
	var type := t.choice(a, "type", JOINT_TYPES)
	var ia := t.integer(a, "base_id", 1, 1000000000)
	var ib := t.integer(a, "moving_id", 1, 1000000000)
	var has_axis := type in ["revolute", "prismatic", "cylindrical"]
	var p := t.point(a, "point", Vector3.ZERO if type == "fixed" else null)
	var d := t.direction(a, "axis") if has_axis else Vector3.UP
	var now := t.num(a, "value_now", -AiTools.MAX_COORD, AiTools.MAX_COORD, 0.0) if type in ["revolute", "prismatic"] else 0.0
	var limits := a.get("min") != null or a.get("max") != null
	var lo := t.num(a, "min", -AiTools.MAX_COORD, AiTools.MAX_COORD) if limits else 0.0
	var hi := t.num(a, "max", -AiTools.MAX_COORD, AiTools.MAX_COORD) if limits else 0.0
	var label := t.text(a, "name", 60) if a.get("name") != null else ""
	if limits and not type in ["revolute", "prismatic"]:
		t.errs.append("min and max can only be used with revolute and prismatic joints.")
	elif limits and (lo >= hi or now < lo - 1e-6 or now > hi + 1e-6):
		t.errs.append("min must be less than max, and value_now must be between them.")
	elif limits and type == "revolute" and (hi - lo > 360.0 or absf(lo) > 360.0 or absf(hi) > 360.0):
		t.errs.append("The range of a revolute joint can be at most 360 degrees, with limits from -360 to 360.")
	if not t.errs.is_empty():
		return t.bad_args()
	var ca := _check().comp(ia)
	var cb := _check().comp(ib)
	if t.errs.is_empty() and ia == ib:
		t.errs.append("base_id and moving_id must be different.")
	elif t.errs.is_empty() and bool(ca.get("fixed", false)) and bool(cb.get("fixed", false)):
		t.errs.append("Both components are fixed, so they cannot move. Set fixed to false for one of them with place_component.")
	elif t.errs.is_empty() and (ca.has("pattern") or cb.has("pattern")):
		t.errs.append("Pattern copies cannot have joints.")
	if not t.errs.is_empty():
		return t.bad_args()
	var u := d.cross(Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT).normalized()
	# Sıfır konumu: şimdiki değer "now" olacak şekilde
	var ua := u.rotated(d, -deg_to_rad(now)) if type == "revolute" else u
	var pa := p - d * now if type == "prismatic" else p
	var asm := _am().asm
	var made := {}
	var change := func() -> String:
		var a0 := asm.get_comp(ia)
		var b0 := asm.get_comp(ib)
		var xa: Transform3D = a0["xf"]
		var xb: Transform3D = b0["xf"]
		var la := func(v: Vector3) -> Array: return MateGeom.a3(xa.basis.inverse() * v)
		var lb := func(v: Vector3) -> Array: return MateGeom.a3(xb.basis.inverse() * v)
		var lines := [_geo_ref(a0, "line", p, d), _geo_ref(b0, "line", p, d)]
		var ms: Array = []
		match type:
			"revolute":
				var extra := {"align": "aligned"}
				if limits:
					extra["limit"] = {"ua": la.call(ua), "ub": lb.call(u), "min": lo, "max": hi}
				ms.append(asm.add_mate("hinge", lines + [_geo_ref(a0, "plane", p, d), _geo_ref(b0, "plane", p, d)], extra))
			"prismatic":
				ms.append(asm.add_mate("concentric", lines))
				ms.append(asm.add_mate("parallel", [_geo_ref(a0, "plane", p, u), _geo_ref(b0, "plane", p, u)]))
				if limits:
					ms.append(asm.add_mate("limit_distance", [_geo_ref(a0, "plane", pa, d), _geo_ref(b0, "plane", p, d)], {"min": lo, "max": hi}))
			"cylindrical":
				ms.append(asm.add_mate("concentric", lines))
			"ball":
				ms.append(asm.add_mate("coincident", [_geo_ref(a0, "point", p, d), _geo_ref(b0, "point", p, d)]))
			"fixed":
				ms.append(asm.add_mate("lock", [_geo_ref(a0, "point", p, d), _geo_ref(b0, "point", p, d)],
					{"ref_xf": CadAssembly.xf_to_array(xa.affine_inverse() * xb)}))
		var j := {"id": asm.new_id(), "name": label if label != "" else "Joint %d" % (asm.joints.size() + 1), "type": type, "a": ia, "b": ib,
			"mates": ms.map(func(m: Dictionary) -> int: return int(m["id"])), "pa": MateGeom.a3(xa.affine_inverse() * pa),
			"pb": MateGeom.a3(xb.affine_inverse() * p), "da": la.call(d), "ua": la.call(ua), "ub": lb.call(u)}
		if limits:
			j["min"] = lo
			j["max"] = hi
		asm.joints.append(j)
		made["id"] = int(j["id"])
		return ""
	var before := [ca["xf"], cb["xf"]]
	var verify := func() -> String:
		for k in 2:
			var c := asm.get_comp([ia, ib][k])
			if (c["xf"] as Transform3D).origin.distance_to((before[k] as Transform3D).origin) > 0.05:
				return "with the existing mates, the joint would move the components. Place them correctly first."
		return ""
	var extra := func() -> Dictionary: return {"joint": joint_info(asm.get_joint(made["id"]))}
	return await apply(change, {}, verify, extra)


## Mafsalın eşleştirmeleri dışında start'a bağlı bileşenler (kendisi dahil). joints_only: yalnız mafsallarla bağlı
## olanlar (iki kola birden geçen pim ya da cıvata zinciri kapatmaz, sonra kendi eşleştirmelerine göre yerine oturur)
func _group(start: int, skip: Array, joints_only := false) -> Dictionary:
	var asm := _am().asm
	var owned := {}
	if joints_only:
		for j in asm.joints:
			for mid in j["mates"]:
				owned[int(mid)] = true
	var out := {start: true}
	var todo: Array = [start]
	while not todo.is_empty():
		var cur: int = todo.pop_back()
		for m in asm.mates:
			if int(m["id"]) in skip or bool(m.get("suppressed", false)) or str(m["type"]) in LOOSE \
					or (joints_only and not owned.has(int(m["id"]))):
				continue
			var in_mate := {}
			for ref in m["refs"]:
				in_mate[int(ref["comp"])] = true
			if in_mate.has(cur):
				for id in in_mate:
					if not out.has(id):
						out[id] = true
						todo.append(id)
	return out


func _held(group: Dictionary) -> String:
	for id in group:
		var c := _am().asm.get_comp(id)
		if bool(c.get("fixed", false)) or c.has("pattern"):
			return str(c["name"])
	return ""


func _set_joints(a: Dictionary) -> Dictionary:
	var raw: Variant = a.get("values")
	if not (raw is Array) or (raw as Array).is_empty() or (raw as Array).size() > 50:
		return AiTools.fail("'values' must be a list of 1 to 50 objects {joint_id, value}.")
	var asm := _am().asm
	var jobs: Array = []
	for it in raw:
		if not (it is Dictionary):
			return AiTools.fail("Every item in 'values' must be an object {joint_id, value}.")
		var j := asm.get_joint(t.integer(it, "joint_id", 1, 1000000000))
		if not t.errs.is_empty():
			return t.bad_args()
		if j.is_empty():
			return AiTools.fail("There is no joint with id %d." % int(it["joint_id"]))
		if not str(j["type"]) in ["revolute", "prismatic", "cylindrical"]:
			return AiTools.fail("Joint %d (%s) cannot be set to a value." % [int(j["id"]), str(j["type"])])
		var v := t.num(it, "value", -AiTools.MAX_COORD, AiTools.MAX_COORD)
		if t.errs.is_empty() and j.has("min") and (v < float(j["min"]) - 1e-6 or v > float(j["max"]) + 1e-6):
			return AiTools.fail("Joint %d (%s) can only be set from %s to %s. Nothing was changed." % [int(j["id"]), str(j["name"]), str(j["min"]), str(j["max"])])
		var pos: Variant = null
		if it.get("position_mm") != null:
			if str(j["type"]) != "cylindrical":
				t.errs.append("position_mm can only be used with cylindrical joints.")
			pos = t.num(it, "position_mm", -AiTools.MAX_COORD, AiTools.MAX_COORD)
		if not t.errs.is_empty():
			return t.bad_args()
		jobs.append([j, v, pos])
	var moved := {}
	var bridged: Array = []      # mafsal dışı eşleştirmelerle (ör. pim) iki tarafı birbirine bağlı mafsallar
	var change := func() -> String:
		for job in jobs:
			var why := _drive(job[0], job[1], job[2], moved, bridged)
			if why != "":
				return why
		return ""
	var verify := func() -> String:
		for job in jobs:
			var j: Dictionary = job[0]
			var diff := joint_value(j) - float(job[1])
			if str(j["type"]) != "prismatic":
				diff = wrapf(diff, -180.0, 180.0)
			if absf(diff) > 0.05:
				return "other mates or joints stop joint %d (%s) from reaching %s (it reached %s)." % [int(j["id"]), str(j["name"]), str(job[1]), str(AiTools.r(joint_value(j)))]
		return ""
	var pinned: Array = []
	var opts := {"pinned": pinned}
	# pinned listesi change() çalışınca dolar
	var fill := func() -> String:
		var why: String = change.call()
		pinned.append_array(moved.keys())
		if not bridged.is_empty():      # mafsallı parçalar yerinde kalır, aradaki pimler uyar
			for j in asm.joints:
				for id in [int(j["a"]), int(j["b"])]:
					if not pinned.has(id):
						pinned.append(id)
		return why
	var extra := func() -> Dictionary: return {"joints": asm.joints.map(joint_info)}
	var res := await apply(fill, opts, verify, extra)
	if bool(res["isError"]) and not bridged.is_empty():
		return AiTools.fail(_loop_text(bridged[0]))
	return res


static func _loop_text(j: Dictionary) -> String:
	return "Nothing was changed: joint %d (%s) is part of a closed loop, so it cannot be set directly. Set another joint, or change the mates." % [int(j["id"]), str(j["name"])]


## Tek mafsalı hedef değere getirir: hareketli taraftaki zincir (sabitse taban tarafı ters yönde) birlikte taşınır
func _drive(j: Dictionary, value: float, pos: Variant, moved: Dictionary, bridged: Array) -> String:
	var asm := _am().asm
	var skip: Array = (j["mates"] as Array).map(func(x: Variant) -> int: return int(x))
	var ia := int(j["a"])
	var ib := int(j["b"])
	var group := _group(ib, skip)
	var by_joints := group.has(ia)
	if by_joints:
		group = _group(ib, skip, true)
		if group.has(ia):
			return _loop_text(j).trim_prefix("Nothing was changed: ")
		bridged.append(j)
	var side := 1.0
	var holder := _held(group)
	if holder != "":
		group = _group(ia, skip, by_joints)
		side = -1.0
		if _held(group) != "":
			return "joint %d (%s) cannot move, because both sides are fixed (%s and %s)." % [int(j["id"]), str(j["name"]), holder, _held(group)]
	var xa: Transform3D = asm.get_comp(ia)["xf"]
	var o := xa * MateSolver.v3(j["pa"])
	var d := (xa.basis * MateSolver.v3(j["da"])).normalized()
	var delta := (value - joint_value(j)) * side
	var tr := Transform3D.IDENTITY
	if str(j["type"]) == "prismatic":
		tr.origin = d * delta
	else:
		var rb := Basis(d, deg_to_rad(delta))
		tr = Transform3D(rb, o - rb * o)
		if pos != null:
			tr.origin += d * (float(pos) - _slide(j)) * side
	for id in group:
		var c := asm.get_comp(id)
		var xf: Transform3D = tr * (c["xf"] as Transform3D)
		c["xf"] = Transform3D(xf.basis.orthonormalized(), xf.origin)
		moved[id] = true
	return ""


# ---------------------------------------------------------------- çoğaltma, patlatma, hareket

func _pattern(a: Dictionary) -> Dictionary:
	var type := t.choice(a, "type", ["linear", "circular"])
	var list := t.ids(a, "component_ids", 1, 50)
	var count := t.integer(a, "count", 2, 100)
	var spacing := t.num(a, "spacing", 0.001, AiTools.MAX_COORD, null if type == "linear" else 20.0)
	var total := t.num(a, "angle", 0.1, 360.0, 360.0)
	var rev := t.boolean(a, "reverse", false)
	var asm := _am().asm
	for id in list:
		var c := _check().comp(id)
		if c.has("pattern"):
			t.errs.append("Component %d is already a pattern copy." % id)
	if (a.get("axis") == null) == (a.get("axis_ref") == null):
		t.errs.append("Give either axis (x, y or z, through the assembly origin) or axis_ref.")
	var dirv := {}
	if t.errs.is_empty() and a.get("axis") != null:
		dirv = {"axis": t.choice(a, "axis", ["x", "y", "z"])}
	elif t.errs.is_empty():
		if a["axis_ref"] is Dictionary and a["axis_ref"].get("datum") == null:
			t.check_revision(a)
		var ref := _mate_ref(a["axis_ref"], 0) if t.errs.is_empty() else {}
		if not ref.is_empty():
			if not _fits("a" if type == "circular" else "d", ref["geo"], str(ref["kind"])):
				t.errs.append("axis_ref must be %s." % NEED_TEXT["a" if type == "circular" else "d"])
			elif list.has(int(ref["comp"])):
				t.errs.append("axis_ref must not belong to a component that is copied.")
			dirv = {"ref": ref}
	if t.errs.is_empty() and asm.comps.size() + list.size() * (count - 1) > 500:
		t.errs.append("The assembly would have more than 500 components.")
	if not t.errs.is_empty():
		return t.bad_args()
	var made := {}
	var change := func() -> String:
		var label := "Dairesel Çoğaltma" if type == "circular" else "Doğrusal Çoğaltma"
		asm.counters[label] = int(asm.counters.get(label, 0)) + 1
		var p := {"id": asm.new_id(), "name": "%s%d" % [label, asm.counters[label]], "type": type, "seeds": list, "dir": dirv,
			"count": count, "spacing": spacing, "total": total, "reverse": rev, "skip": []}
		asm.patterns.append(p)
		_am()._regen_instances(p)
		made["p"] = p
		return ""
	return await apply(change, {}, Callable(), func() -> Dictionary: return {"pattern": pattern_info(made["p"])})


func _explode(a: Dictionary) -> Dictionary:
	var act := t.choice(a, "action", ["auto", "add_step", "clear", "show", "hide"])
	var list := t.ids(a, "component_ids", 1, 200) if act == "add_step" else []
	for id in list:
		_check().comp(id)
	var dir := t.direction(a, "direction") if act == "add_step" else Vector3.UP
	var dist := t.num(a, "distance", 0.001, AiTools.MAX_COORD) if act == "add_step" else 0.0
	if not t.errs.is_empty():
		return t.bad_args()
	var am := _am()
	var asm := am.asm
	if act in ["show", "hide"] and asm.explode.is_empty():
		return AiTools.fail("There is no exploded view yet. Use action auto or add_step first.")
	var change := func() -> String:
		match act:
			"auto":
				var size := asm._undo.size()
				am.auto_explode()
				while asm._undo.size() > size:      # geri alma adımı apply'dadır
					asm._undo.pop_back()
				if asm.explode.is_empty():
					return "there is nothing to explode (only fixed components)."
			"add_step":
				asm.explode.append({"id": asm.new_id(), "comps": list, "dir": [dir.x, dir.y, dir.z], "dist": dist})
			"clear":
				asm.explode = []
		asm.exploded = act != "clear" and act != "hide"
		return ""
	var res := await apply(change, {}, Callable(), func() -> Dictionary: return {"steps": asm.explode.size(), "shown": asm.exploded,
		"note": "Component positions do not change: the exploded view is only for showing. Use screenshot with exploded to see it."})
	if not bool(res["isError"]):
		am._explode_goal = 1.0 if asm.exploded else 0.0
		am._fit_on_explode = true
	return res


## Patlatılmış görünümde bileşen ötelemeleri: kimlik -> vektör
func explode_offsets() -> Dictionary:
	var out := {}
	for st in _am().asm.explode:
		for id in st.get("comps", []):
			out[int(id)] = (out.get(int(id), Vector3.ZERO) as Vector3) + MateSolver.v3(st.get("dir", [0, 1, 0])) * float(st.get("dist", 0.0))
	return out


## Hareket etüdü: bir bileşeni ekseni etrafında adım adım döndürür (ya da kayar mafsalı sürer), eşleştirmeler hareketi
## taşır. Sonunda her şey eski yerine döner; belge değişmez.
func _motion(a: Dictionary) -> Dictionary:
	var am := _am()
	var asm := am.asm
	var steps := t.integer(a, "steps", 2, 72, 12)
	var total := t.num(a, "travel", -AiTools.MAX_COORD, AiTools.MAX_COORD)
	var hits := t.boolean(a, "check_interference", false)
	var ref := {}
	var joint := {}
	if (a.get("joint_id") == null) == (a.get("axis_ref") == null):
		t.errs.append("Give either joint_id or axis_ref.")
	elif a.get("joint_id") != null:
		joint = asm.get_joint(t.integer(a, "joint_id", 1, 1000000000))
		if joint.is_empty():
			t.errs.append("There is no joint with this id.")
		elif not str(joint["type"]) in ["revolute", "prismatic", "cylindrical"]:
			t.errs.append("This joint cannot be driven.")
		else:
			var xa: Transform3D = asm.get_comp(int(joint["a"]))["xf"]
			var moving := asm.get_comp(int(joint["b"]))
			ref = _geo_ref(moving, "line", xa * MateSolver.v3(joint["pa"]), xa.basis * MateSolver.v3(joint["da"]))
	else:
		if a["axis_ref"] is Dictionary and a["axis_ref"].get("datum") == null:
			t.check_revision(a)
		ref = _mate_ref(a["axis_ref"], 0) if t.errs.is_empty() else {}
		if not ref.is_empty() and not _fits("a", ref["geo"], str(ref["kind"])):
			t.errs.append("axis_ref must be %s." % NEED_TEXT["a"])
	var slide := str(joint.get("type", "")) == "prismatic"
	if t.errs.is_empty() and absf(total) < 1e-6:
		t.errs.append("'travel' must not be 0.")
	if t.errs.is_empty() and not slide and absf(total) / steps > 60.0:
		t.errs.append("Use more steps: one step can be at most 60 degrees.")
	if t.errs.is_empty() and not joint.is_empty() and joint.has("min"):
		var v0 := joint_value(joint)
		if v0 + total < float(joint["min"]) - 1e-6 or v0 + total > float(joint["max"]) + 1e-6:
			t.errs.append("The joint is at %s, so this travel would go outside its limits (%s to %s)." % [str(AiTools.r(v0)), str(joint["min"]), str(joint["max"])])
	if t.errs.is_empty() and not ref.is_empty() and bool(asm.get_comp(int(ref["comp"])).get("fixed", false)):
		t.errs.append("This component is fixed, so it cannot be driven. Use a component that can move.")
	if t.errs.is_empty() and hits and t.brep_problem() != "":
		t.errs.append(t.brep_problem())
	if not t.errs.is_empty():
		return t.bad_args()
	var poses := _poses()
	var rts := {}
	for m in asm.mates:
		if m.has("_rt"):
			rts[int(m["id"])] = (m["_rt"] as Dictionary).duplicate(true)
	var n := asm.mates.size()
	var drv := {}
	if not slide:
		drv = {"id": -999, "name": "Motor", "type": "drive", "refs": [ref], "value": 0.0, "_temp": true,
			"ref_xf": {str(int(ref["comp"])): CadAssembly.xf_to_array(asm.get_comp(int(ref["comp"]))["xf"])}, "suppressed": false, "error": ""}
		asm.mates.append(drv)
	var rows: Array = []
	var stopped := ""
	var start := joint_value(joint) if slide else 0.0
	for k in range(0, steps + 1):
		if not t.left():
			stopped = "The study took too long and stopped here. Use fewer steps."
			break
		var v := total * k / steps
		if slide:
			_restore(poses)
			var why := _drive(joint, start + v, null, {}, [])
			if why != "":
				stopped = why
				break
			am.solve({"dof": false, "pinned": [int(joint["a"]), int(joint["b"])]})
		else:
			drv["value"] = deg_to_rad(v)
			am.solve({"dof": false})
		if not bool(am.last_solve.get("ok", false)):
			stopped = "The mates cannot be satisfied beyond this point: the mechanism locks or reaches a limit."
			break
		var row := {"travel": AiTools.r(v)}
		if not asm.joints.is_empty():
			var vals := {}
			for j in asm.joints:
				if str(j["type"]) in ["revolute", "prismatic", "cylindrical"]:
					vals[str(int(j["id"]))] = AiTools.r(joint_value(j))
			row["joint_values"] = vals
		var moved := {}
		for c in asm.comps:
			if moved.size() < 20 and not (c["xf"] as Transform3D).is_equal_approx(poses[int(c["id"])]):
				moved[str(int(c["id"]))] = {"position": AiTools.a3((c["xf"] as Transform3D).origin), "rotation": rotation_of((c["xf"] as Transform3D).basis)}
		row["moved_components"] = moved
		if hits:
			var res: Dictionary = await _check()._check_interference({})
			if bool(res["isError"]):
				stopped = str(res["content"][0]["text"])
				break
			var d: Dictionary = JSON.parse_string(res["content"][0]["text"])
			row["overlaps"] = d["overlaps"]
			if d.has("could_not_check"):
				row["could_not_check"] = d["could_not_check"]
		rows.append(row)
	asm.mates.resize(n)
	for m in asm.mates:
		m.erase("_rt")
		if rts.has(int(m["id"])):
			m["_rt"] = rts[int(m["id"])]
	_restore(poses)
	am.solve()
	am.refresh()
	var out := {"unit": "mm" if slide else "degrees", "steps": rows, "completed": stopped == "",
		"note": "Everything is back where it was: a motion study does not change the assembly. Use set_joints or place_component to keep a position."}
	if stopped != "":
		out["stopped"] = stopped
	if hits:
		out["overlaps_found"] = rows.any(func(x: Dictionary) -> bool: return not (x.get("overlaps", []) as Array).is_empty())
	return AiTools.ok(out)


# ---------------------------------------------------------------- parça listesi

func _bom(a: Dictionary) -> Dictionary:
	var rows: Array = []
	if t.in_assembly():
		for row in _am().bom_rows():
			rows.append({"no": row["no"], "name": str(row["name"]), "quantity": row["qty"], "material": AiTools.english(str(row["material"])),
				"mass_each_g": AiTools.r(float(row["mass"])), "mass_total_g": AiTools.r(float(row["mass"]) * int(row["qty"]))})
	else:
		var doc: CadDocument = app.doc
		for b in BodyProps.list(doc, app.viewport.model):
			var mat := str(b["material"]) if str(b["material"]) != "" else doc.material
			var mass := float(b["volume"]) * Materials.density_of(mat) / 1000.0
			rows.append({"no": rows.size() + 1, "name": b["label"] if b["label"] != "" else "Body %d" % b["index"], "quantity": 1,
				"material": AiTools.english(mat), "mass_each_g": AiTools.r(mass), "mass_total_g": AiTools.r(mass)})
	if rows.is_empty():
		return AiTools.fail("There are no components (in an assembly) or bodies (in a part, with the OpenCASCADE kernel) to list.")
	var total := 0.0
	for row in rows:
		total += float(row["mass_total_g"])
	var d := {"rows": rows, "total_mass_g": AiTools.r(total)}
	if a.get("save_as") == null:
		return AiTools.ok(d)
	var n := t.file_arg(a, "csv", "save_as")
	var overwrite := t.boolean(a, "overwrite", false)
	if not t.errs.is_empty():
		return t.bad_args()
	var out := t.output_file(n, overwrite)
	if out.has("error"):
		return AiTools.fail(out["error"])
	var fa := FileAccess.open(str(out["path"]), FileAccess.WRITE)
	if fa == null:
		AiTools.restore(out)
		return AiTools.fail("The file could not be written.")
	fa.store_buffer(PackedByteArray([0xEF, 0xBB, 0xBF]))
	fa.store_line(I18n.t("No;Parça;Adet;Malzeme;Birim kütle (g);Toplam kütle (g)"))
	for row in rows:
		fa.store_line("%d;%s;%d;%s;%.3f;%.3f" % [row["no"], AssemblyMode.csv_text(row["name"]), row["quantity"], AssemblyMode.csv_text(row["material"]),
			row["mass_each_g"], row["mass_total_g"]])
	fa.close()
	return AiTools.ok(d.merged({"saved": t.written(out)}))
