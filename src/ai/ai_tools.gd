class_name AiTools
extends RefCounted
## Yapay zekâ bağlantısının komutları. Araç tanımları (ad, açıklama, parametreler) mcp/tools.json'dadır ve
## diycad-mcp.exe'ye gömülür; pro_test iki listenin aynı olduğunu denetler. Yanıtlar yapay zekâ içindir (İngilizce).
##
##  - Her değişiklik tek bir geri alma adımıdır; yeni bir özellik hatasına yol açarsa geri alınır.
##  - Kullanıcı taslak / özellik düzenlerken, montaj ya da pencere açıkken değişiklik yapılmaz.
##  - Dosyalar yalnız çalışma klasöründe okunur / yazılır. Üzerine yazılacak dosya ve kaydedilmemiş parça önce
##    "Backups" klasörüne alınır.
##  - Kod, makro ya da program çalıştıran komut yoktur.

const MAX_COORD := 100000.0
const BUDGET_MS := 50000        # bir komutun toplam bekleme süresi
const BACKUPS := "Backups"
const EXPORTS := {"stl": "stl", "3mf": "3mf", "step": "step214", "iges": "iges", "obj": "obj", "glb": "glb", "html": "html"}
const PATTERN_SEEDS := ["extrude", "revolve", "sweep", "loft", "hole"]
const HOLE_TYPES := {"clearance": "simple", "counterbore": "cbore", "countersink": "csink", "tapped": "tap"}
const DEVICE_NAMES := ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$", "COM0", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7",
	"COM8", "COM9", "LPT0", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"]

## Özellik türü -> {araç parametresi: CadFeature.params anahtarı}. get_state gösterir, edit_feature değiştirir.
const FIELDS := {
	"extrude": {"depth": "depth", "reverse": "reverse"},
	"revolve": {"angle": "angle", "reverse": "reverse"},
	"fillet": {"radius": "r"},
	"chamfer": {"distance": "d"},
	"shell": {"thickness": "t"},
	"hole": {"depth": "depth"},
	"lpattern": {"spacing": "spacing1", "count": "count1", "reverse": "rev1"},
	"cpattern": {"count": "count", "angle": "angle"},
}

const HANDLERS := {
	"get_state": "_get_state", "list_geometry": "_list_geometry", "list_materials": "_list_materials",
	"screenshot": "_screenshot", "new_part": "_new_part", "create_sketch": "_create_sketch",
	"update_sketch": "_update_sketch", "extrude": "_extrude", "revolve": "_revolve", "fillet": "_fillet",
	"chamfer": "_chamfer", "shell": "_shell", "hole": "_hole", "linear_pattern": "_linear_pattern",
	"circular_pattern": "_circular_pattern", "mirror": "_mirror", "edit_feature": "_edit_feature",
	"suppress_feature": "_suppress_feature", "delete_feature": "_delete_feature", "set_material": "_set_material",
	"set_variable": "_set_variable", "undo": "_undo", "redo": "_redo", "list_files": "_list_files",
	"open_part": "_open_part", "save_part": "_save_part", "export_part": "_export_part",
}
## Belgeyi ya da açık parçayı değiştirmeyen komutlar (düzenleme engeli aranmaz)
const READ_ONLY := ["get_state", "list_geometry", "list_materials", "screenshot", "list_files"]

var app: Node
var revision := 0               # model her yeniden oluşturulduğunda artar (yüz / kenar kimlikleri buna bağlıdır)
var _errs := PackedStringArray()
var _deadline := 0


func _init(a: Node) -> void:
	app = a
	if app != null:
		app.viewport.kernel.built.connect(_on_built)


func _on_built(_mesh: ArrayMesh) -> void:
	revision += 1


static func fail(msg: String) -> Dictionary:
	return {"content": [{"type": "text", "text": msg}], "isError": true}


static func ok(data: Variant) -> Dictionary:
	return {"content": [{"type": "text", "text": JSON.stringify(data)}], "isError": false}


func call_tool(tool: String, args: Dictionary) -> Dictionary:
	if not HANDLERS.has(tool):
		return fail("Unknown tool: " + AiBridge.clean_name(tool))
	_errs = PackedStringArray()
	_deadline = Time.get_ticks_msec() + BUDGET_MS
	if not await _wait_kernel():
		return fail("DIY.CAD is still calculating the model. Wait a little and call get_state.")
	if not tool in READ_ONLY:
		var why := _edit_block()
		if why != "":
			return fail(why)
	return await call(HANDLERS[tool], args)


# ---------------------------------------------------------------- parametre denetimi

static func _is_num(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))


func _num(a: Dictionary, key: String, lo: float, hi: float, def: Variant = null) -> float:
	var v: Variant = a.get(key)
	if v == null:
		v = def
	if v == null:
		_errs.append("'%s' is required." % key)
		return lo
	if not _is_num(v) or float(v) < lo or float(v) > hi:
		_errs.append("'%s' must be a number from %s to %s." % [key, str(lo), str(hi)])
		return lo
	return float(v)


func _int(a: Dictionary, key: String, lo: int, hi: int, def: Variant = null) -> int:
	var v := _num(a, key, lo, hi, def)
	if v != floorf(v):
		_errs.append("'%s' must be a whole number." % key)
	return int(v)


func _bool(a: Dictionary, key: String, def: Variant = null) -> bool:
	var v: Variant = a.get(key)
	if v == null:
		v = def
	if not v is bool:
		_errs.append("'%s' must be true or false." % key)
		return false
	return v


func _choice(a: Dictionary, key: String, options: Array, def: Variant = null) -> String:
	var v: Variant = a.get(key)
	if v == null:
		v = def
	if not (v is String) or not v in options:
		_errs.append("'%s' must be one of: %s." % [key, ", ".join(PackedStringArray(options))])
		return str(options[0])
	return v


## Denetim, yön değiştirme ve görünmez karakterler (JSON'daki NUL, Godot'da U+FFFD olur)
static func hidden_char(u: int) -> bool:
	return u < 32 or (u >= 127 and u < 160) or u in [0x200B, 0x200E, 0x200F, 0xFEFF, 0xFFFD] \
		or (u >= 0x2028 and u <= 0x202E) or (u >= 0x2060 and u <= 0x2069)


func _text(a: Dictionary, key: String, max_len: int) -> String:
	var v: Variant = a.get(key)
	if not (v is String) or (v as String).strip_edges() == "" or (v as String).length() > max_len:
		_errs.append("'%s' must be a text of 1 to %d characters." % [key, max_len])
		return ""
	for ch in v as String:
		if hidden_char(ch.unicode_at(0)):
			_errs.append("'%s' must not contain control or invisible characters." % key)
			return ""
	return (v as String).strip_edges()


func _ids(a: Dictionary, key: String, min_count: int, max_count: int) -> Array:
	var out: Array = []
	var v: Variant = a.get(key, [])
	if not (v is Array) or (v as Array).size() < min_count or (v as Array).size() > max_count:
		_errs.append("'%s' must be a list of %d to %d ids." % [key, min_count, max_count])
		return out
	for x in v:
		if not _is_num(x) or float(x) != floorf(float(x)) or float(x) < 0.0 or float(x) > 1e9:
			_errs.append("'%s' must contain only whole numbers." % key)
			return []
		if not out.has(int(x)):
			out.append(int(x))
	return out


## Geçerli [x, y] noktası ya da null
static func _vec2(v: Variant) -> Variant:
	if not (v is Array) or (v as Array).size() != 2 or not _is_num(v[0]) or not _is_num(v[1]):
		return null
	if absf(float(v[0])) > MAX_COORD or absf(float(v[1])) > MAX_COORD:
		return null
	return Vector2(float(v[0]), float(v[1]))


static func _r(v: float) -> float:
	return snappedf(v, 0.0001) if is_finite(v) else 0.0


static func _a3(v: Variant) -> Array:
	var w: Vector3 = v if v is Vector3 else ModelMesh._v3(v)
	return [_r(w.x), _r(w.y), _r(w.z)]


func _bad_args() -> Dictionary:
	return fail("Invalid arguments: " + " ".join(_errs))


# ---------------------------------------------------------------- bekleme, engeller, işlem

func _left() -> bool:
	return Time.get_ticks_msec() < _deadline


func _frames(n: int) -> void:
	for i in n:
		await app.get_tree().process_frame


## Çekirdek hazır ve boş olana kadar bekle. Dönüş: süre yetti mi
func _wait_kernel() -> bool:
	var k: GeoKernel = app.viewport.kernel
	while (k.mode != "csg" and k.occ.state == "starting") or k.is_busy():
		if not _left():
			return false
		await app.get_tree().process_frame
	return true


func _settle() -> bool:
	await _frames(2)
	if not await _wait_kernel():
		return false
	await _frames(2)
	return true


## Değişiklik yapılamıyorsa nedeni, yoksa "". Ölçme, malzeme, resim gibi yan ekranlar kapatılır.
func _edit_block(close_aux := true) -> String:
	if app.asm_mode.is_open():
		return "An assembly is open in DIY.CAD. These tools only edit parts. Ask the user to close the assembly (File > New)."
	if app.mode in ["sketch", "sketch3d"]:
		return "The user is drawing a sketch in DIY.CAD. Ask them to finish it first."
	if app.mode == "feature":
		return "The user is editing a feature in DIY.CAD. Ask them to confirm or cancel it first."
	if app.macro.running:
		return "A macro is running in DIY.CAD. Wait until it finishes."
	for c in app.get_children():
		if c is AcceptDialog and (c as AcceptDialog).visible and not c is AiDialog:
			return "A dialog window is open in DIY.CAD. Ask the user to close it first."
	if close_aux:
		app._leave_aux_mode()
		if app.mode == "drawing":
			app._show_toolbar(0)
		if app.mode != "idle":
			return "DIY.CAD is busy with another command. Ask the user to finish it first."
	return ""


func _need_brep() -> String:
	if app.viewport.kernel.is_brep() and app.viewport.kernel.occ.is_ready():
		return ""
	return "This needs the OpenCASCADE kernel, which is not running. The user can install it with OCC_Kur.bat (next to DIY.CAD.exe, needs Python 3.11 to 3.13) and select it under Tools > Geometry kernel. Without it, sketches, extrude and revolve still work."


func _volume() -> float:
	return 0.0 if app.viewport.model.is_empty() else float(app.viewport.model.volume_and_area().x)


## Değişikliği uygular (tek geri alma adımı), model hesaplanınca hataları denetler. Yeni hata varsa geri alır.
## change() değiştirilen özelliğin kimliğini (yoksa 0) döndürür.
func _apply(change: Callable, extra := {}) -> Dictionary:
	var doc: CadDocument = app.doc
	var old_errors := {}
	for f in doc.features:
		if f.error != "":
			old_errors[f.id] = true
	var was_dirty := doc.dirty
	var v0 := _volume()
	doc.checkpoint()
	var fid: int = change.call()
	doc.commit()
	if not await _settle():
		return ok({"status": "still calculating", "feature_id": fid,
			"note": "The change was made but the model is not ready yet. Call get_state in a little while."})
	var bad := PackedStringArray()
	for f in doc.features:
		if f.error != "" and not old_errors.has(f.id):
			bad.append("%s (id %d): %s" % [f.name, f.id, f.error])
	if not bad.is_empty():
		doc.undo()
		doc._redo.pop_back()
		doc.dirty = was_dirty
		app._update_title()
		await _settle()
		return fail("The change was undone because it caused an error: " + "; ".join(bad))
	var v1 := _volume()
	var res := {"status": "done", "revision": revision, "volume_mm3": _r(v1), "volume_change_mm3": _r(v1 - v0)}
	var made := doc.get_feature(fid)
	if made != null:
		res["feature"] = _feature_info(made)
	if bool(extra.get("solid", false)) and absf(v1 - v0) < 1e-6:
		res["warning"] = "The volume did not change. Check the position and direction (reverse), or undo."
	extra.erase("solid")
	app._fit_after_build = false
	app._fit(false)
	return ok(res.merged(extra))


## Yeni özellik ekler
func _add(type: String, prefix: String, params: Dictionary, extra := {}) -> Dictionary:
	var doc: CadDocument = app.doc
	var change := func() -> int:
		var f := doc.new_feature(type, prefix)
		f.params = params
		doc.add_feature(f)
		return f.id
	return await _apply(change, extra)


func _sketch_of(a: Dictionary) -> CadFeature:
	var id := _int(a, "sketch_id", 1, 1000000000)
	if not _errs.is_empty():
		return null
	var f: CadFeature = app.doc.get_feature(id)
	if f == null or not f.is_sketch() or f.sketch == null:
		_errs.append("There is no 2D sketch with id %d." % id)
		return null
	return f


func _feature_of(a: Dictionary) -> CadFeature:
	var id := _int(a, "feature_id", 1, 1000000000)
	if not _errs.is_empty():
		return null
	var f: CadFeature = app.doc.get_feature(id)
	if f == null:
		_errs.append("There is no feature with id %d." % id)
	return f


## Yüz / kenar kimlikleri bu model sürümüne mi ait?
func _check_revision(a: Dictionary) -> void:
	var rev := _int(a, "revision", 0, 1000000000)
	if _errs.is_empty() and rev != revision:
		_errs.append("The model has changed (revision is now %d), so these ids are out of date. Call list_geometry again." % revision)


# ---------------------------------------------------------------- yüz ve kenar başvuruları

## Yüzün en büyük üçgeninin ortası (yüzün kesinlikle üzerinde bir nokta) ve normali
func _face_hit(fid: int) -> Dictionary:
	var m: ModelMesh = app.viewport.model
	var best := -1
	for ti in m.tri_count():
		if m.tri_face[ti] == fid and (best < 0 or m.areas[ti] > m.areas[best]):
			best = ti
	if best < 0:
		return {}
	var p := (m.verts[m.tris[best * 3]] + m.verts[m.tris[best * 3 + 1]] + m.verts[m.tris[best * 3 + 2]]) / 3.0
	var info: Dictionary = m.brep_faces[fid]
	return {"p": p, "n": ModelMesh._v3(info["n"]) if info.has("n") else m.normals[best]}


## Kayıtlı yüz başvurusu {p, n, name}; bulunamazsa boş (hata listesine yazar)
func _face_ref(fid: int, planar: bool) -> Dictionary:
	var m: ModelMesh = app.viewport.model
	if fid < 0 or fid >= m.brep_faces.size():
		_errs.append("There is no face with id %d." % fid)
		return {}
	var info: Dictionary = m.brep_faces[fid]
	if planar and str(info.get("type", "")) != "plane":
		_errs.append("Face %d is not planar." % fid)
		return {}
	var hit := _face_hit(fid)
	if hit.is_empty():
		_errs.append("Face %d cannot be used." % fid)
		return {}
	return {"p": app._arr3(hit["p"]), "n": app._arr3(hit["n"]), "name": str(info.get("name", ""))}


func _edge_refs(ids: Array) -> Array:
	var out: Array = []
	var edges: Array = app.viewport.model.brep_edges
	for id in ids:
		if id >= edges.size():
			_errs.append("There is no edge with id %d." % id)
			return []
		var e: Dictionary = edges[id]
		out.append({"m": e["m"], "d": e["d"], "fn": e.get("fn", [])})
	return out


# ---------------------------------------------------------------- bilgi

func _feature_info(f: CadFeature) -> Dictionary:
	var d := {"id": f.id, "name": f.name, "type": f.type}
	if f.suppressed:
		d["suppressed"] = true
	if f.error != "":
		d["error"] = f.error
	if f.is_sketch() and f.sketch != null and f.plane != null:
		d.merge(_sketch_info(f))
		return d
	if f.params.has("sketch"):
		d["sketch_id"] = f.sketch_ref()
	if f.type in ["extrude", "revolve"]:
		d["operation"] = "cut" if f.is_cut() else ("add" if bool(f.params.get("merge", true)) else "new_body")
	if f.type in ["extrude", "hole"]:
		d["end"] = str(f.params.get("end", "blind"))
	if f.type == "hole":
		d["size"] = str(f.params.get("size", ""))
	var fields: Dictionary = FIELDS.get(f.type, {})
	for key in fields:
		if f.params.has(fields[key]):
			var v: Variant = f.params[fields[key]]
			d[key] = _r(float(v)) if v is float else v
			if str(f.params.get(str(fields[key]) + "_expr", "")) != "":
				d[key + "_equation"] = str(f.params[str(fields[key]) + "_expr"])
	return d


func _sketch_info(f: CadFeature) -> Dictionary:
	var pl := f.plane
	var closed := 0
	if not f.sketch.is_empty():
		closed = (f.sketch.extract_profiles()["loops"] as Array).size()
	return {"entity_count": f.sketch.entities.size(), "closed_profiles": closed,
		"plane": {"origin": _a3(pl.origin), "x_axis": _a3(pl.x_dir), "y_axis": _a3(pl.y_dir), "normal": _a3(pl.normal())}}


func _get_state(_a: Dictionary) -> Dictionary:
	var doc: CadDocument = app.doc
	var k: GeoKernel = app.viewport.kernel
	var brep := _need_brep() == ""
	var block := _edit_block(false)
	var d := {
		"app": "DIY.CAD", "version": str(app.APP_VERSION), "kernel": "OpenCASCADE" if brep else "CSG (basic: only sketches, extrude and revolve)",
		"can_edit": block == "", "revision": revision, "units": "mm, degrees",
		"part": {"name": doc.part_name, "file": doc.file_path.get_file(), "unsaved_changes": doc.dirty,
			"material": doc.material if doc.material != "" else null},
	}
	if block != "":
		d["why_not"] = block
	if k.is_busy():
		d["calculating"] = true
	if doc.rollback >= 0 and doc.rollback < doc.features.size():
		d["rollback"] = "The rollback bar is active: only the first %d features are used, and new features are added there." % doc.rollback
	var feats: Array = []
	for f in doc.features.slice(0, 300):
		feats.append(_feature_info(f))
	d["features"] = feats
	if doc.features.size() > 300:
		d["more_features"] = doc.features.size() - 300
	if not doc.variables.is_empty():
		d["variables"] = doc.variables.slice(0, 100)
	var m: ModelMesh = app.viewport.model
	if m.is_empty():
		d["model"] = null
	else:
		var mp := m.mass_properties(Materials.density_of(doc.material))
		var bb: AABB = m.aabb
		d["model"] = {"min": _a3(bb.position), "max": _a3(bb.end), "size": _a3(bb.size), "volume_mm3": _r(float(mp["volume"])),
			"area_mm2": _r(float(mp["area"])), "center_of_mass": _a3(mp["center"])}
		if doc.material != "":
			d["model"]["mass_g"] = _r(float(mp["mass"]))
		if brep:
			d["model"]["faces"] = m.brep_faces.size()
			d["model"]["edges"] = m.brep_edges.size()
	return ok(d)


func _list_geometry(a: Dictionary) -> Dictionary:
	var kind := _choice(a, "kind", ["all", "faces", "edges"], "all")
	var start := _int(a, "start", 0, 1000000, 0)
	var limit := _int(a, "limit", 1, 300, 120)
	if not _errs.is_empty():
		return _bad_args()
	var why := _need_brep()
	if why != "":
		return fail(why)
	var m: ModelMesh = app.viewport.model
	if m.is_empty() or not m.has_brep():
		return fail("There is no solid model yet.")
	var d := {"revision": revision}
	if kind != "edges":
		var faces: Array = []
		for i in range(start, mini(start + limit, m.brep_faces.size())):
			var info: Dictionary = m.brep_faces[i]
			var o := {"id": i, "type": str(info.get("type", "other")), "area": _r(float(info.get("area", 0.0))), "body": int(info.get("body", -1))}
			var hit := _face_hit(i)
			if not hit.is_empty():
				o["point"] = _a3(hit["p"])
			if info.has("n"):
				o["normal"] = _a3(info["n"])
			if info.has("axis"):
				o["axis"] = _a3(info["axis"])
			if info.has("o"):
				o["center"] = _a3(info["o"])
			if info.has("r"):
				o["radius"] = _r(float(info["r"]))
			faces.append(o)
		d["faces"] = faces
		d["face_count"] = m.brep_faces.size()
	if kind != "faces":
		var edges: Array = []
		for i in range(start, mini(start + limit, m.brep_edges.size())):
			var e: Dictionary = m.brep_edges[i]
			var pts: PackedVector3Array = e["pts"]
			var o2 := {"id": i, "type": str(e.get("type", "other")), "length": _r(float(e.get("len", 0.0))), "middle": _a3(e["m"]), "faces": e.get("f", [])}
			if pts.size() > 1:
				o2["start"] = _a3(pts[0])
				o2["end"] = _a3(pts[pts.size() - 1])
			if e.has("r"):
				o2["radius"] = _r(float(e["r"]))
			edges.append(o2)
		d["edges"] = edges
		d["edge_count"] = m.brep_edges.size()
	return ok(d)


static func _english(s: String) -> String:
	return str(I18n.load_dict("en").get(s, s))


func _list_materials(_a: Dictionary) -> Dictionary:
	var en := I18n.load_dict("en")
	var out: Array = []
	for m in Materials.LIST:
		out.append({"name": str(en.get(m["name"], m["name"])), "density_g_cm3": m["density"]})
	return ok({"materials": out})


## İngilizce, Türkçe ya da arayüz dilindeki ad -> Materials.LIST adı ("" bulunamadı)
func _find_material(s: String) -> String:
	var want := s.strip_edges().to_lower()
	var en := I18n.load_dict("en")
	for m in Materials.LIST:
		var n := str(m["name"])
		if want in [n.to_lower(), str(en.get(n, n)).to_lower(), I18n.t(n).to_lower()]:
			return n
	_errs.append("Unknown material. Use a name from list_materials.")
	return ""


func _screenshot(a: Dictionary) -> Dictionary:
	var view := _choice(a, "view", ["iso", "front", "back", "left", "right", "top", "bottom", "current"], "iso")
	if not _errs.is_empty():
		return _bad_args()
	var part_view: bool = app.mode == "idle" and not app.asm_mode.is_open()
	if view != "current" and part_view:
		app.viewport.camera.set_standard_view(view, false)
		app._fit(false)
	await _frames(3)
	if DisplayServer.get_name() != "headless":
		RenderingServer.force_draw()       # pencere küçültülmüşse de güncel görüntü çizilsin
		RenderingServer.force_draw()
	var img: Image = app._export_image()
	if img == null or img.is_empty():
		return fail("No picture is available because DIY.CAD is running without a window.")
	var k := 1024.0 / maxf(img.get_width(), img.get_height())
	if k < 1.0:
		img.resize(maxi(int(img.get_width() * k), 1), maxi(int(img.get_height() * k), 1), Image.INTERPOLATE_LANCZOS)
	img.convert(Image.FORMAT_RGB8)
	var note := "View: %s" % (view if part_view else "current (the user is working in another screen, so the view was not changed)")
	return {"content": [{"type": "text", "text": note},
		{"type": "image", "data": Marshalls.raw_to_base64(img.save_png_to_buffer()), "mimeType": "image/png"}], "isError": false}


# ---------------------------------------------------------------- parça ve taslak

func _new_part(a: Dictionary) -> Dictionary:
	var part_name := _text(a, "name", 80)
	var mat := ""
	if a.get("material") != null:
		mat = _find_material(_text(a, "material", 100))
	if not _errs.is_empty():
		return _bad_args()
	var b := _backup_unsaved()
	if b.has("error"):
		return fail(b["error"])
	app._new_document()
	var doc: CadDocument = app.doc
	doc.part_name = part_name
	doc.material = mat
	doc.commit()
	doc.dirty = false
	app._update_title()
	if not await _settle():
		return ok({"status": "still calculating"})
	return ok({"status": "done", "part": part_name, "revision": revision}.merged(b))


func _create_sketch(a: Dictionary) -> Dictionary:
	var pl: SketchPlane = null
	if a.get("face_id") != null:
		if a.get("plane") != null:
			return fail("Use either plane or face_id, not both.")
		var why := _need_brep()
		if why != "":
			return fail(why)
		_check_revision(a)
		var fid := _int(a, "face_id", 0, 1000000)
		if not _errs.is_empty():
			return _bad_args()
		var ref := _face_ref(fid, true)
		if not _errs.is_empty():
			return _bad_args()
		pl = SketchPlane.from_face(ModelMesh._v3(ref["p"]), ModelMesh._v3(ref["n"]), "Yüzey")
		pl.support = {"name": ref["name"], "p": ref["p"], "n": ref["n"]}
	else:
		pl = SketchPlane.standard(_choice(a, "plane", SketchPlane.STANDARD_IDS))
		var off := _num(a, "offset", -MAX_COORD, MAX_COORD, 0.0)
		if off != 0.0:
			pl = SketchPlane.make("%s + %s" % [pl.name, str(off)], pl.origin + pl.normal() * off, pl.x_dir, pl.y_dir)
	var sk := build_sketch(a.get("entities"), _errs)
	if not _errs.is_empty():
		return _bad_args()
	var doc: CadDocument = app.doc
	var change := func() -> int:
		var f := doc.new_feature("sketch", "Taslak")
		f.plane = pl
		f.sketch = sk
		doc.add_feature(f)
		return f.id
	return await _apply(change, _profile_note(sk))


func _update_sketch(a: Dictionary) -> Dictionary:
	var f := _sketch_of(a)
	var sk := build_sketch(a.get("entities"), _errs)
	if not _errs.is_empty():
		return _bad_args()
	for c in f.sketch.constraints:
		if Sketch.is_dimension(c):
			return fail("This sketch has dimensions, which would be lost. Ask the user to change them in DIY.CAD, or use set_variable if they are driven by an equation.")
	var change := func() -> int:
		f.sketch = sk
		return f.id
	return await _apply(change, _profile_note(sk))


static func _profile_note(sk: Sketch) -> Dictionary:
	if (sk.extract_profiles()["loops"] as Array).is_empty():
		return {"warning": "This sketch has no closed profile, so it cannot be extruded or revolved."}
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
	return float(v) if _is_num(v) and float(v) >= 0.001 and float(v) <= MAX_COORD else 0.0


## Dönüş: hata metni ya da ""
static func _add_entity(sk: Sketch, e: Dictionary, cache: Dictionary) -> String:
	var c: Variant = _vec2(e.get("center"))
	match str(e.get("type", "")):
		"rectangle":
			var w := _size(e, "width")
			var h := _size(e, "height")
			if c == null or w <= 0.0 or h <= 0.0:
				return "a rectangle needs center [x, y], width and height (at least 0.001)."
			var ce: Vector2 = c
			var hw := Vector2(w, h) * 0.5
			sk.add_rect([sk.add_point(ce - hw), sk.add_point(ce + Vector2(hw.x, -hw.y)), sk.add_point(ce + hw), sk.add_point(ce + Vector2(-hw.x, hw.y))])
		"circle":
			var r := _size(e, "radius")
			if c == null or r <= 0.0:
				return "a circle needs center [x, y] and radius (at least 0.001)."
			sk.add_circle(sk.add_point(c), r)
		"polygon":
			var rp := _size(e, "radius")
			var n: Variant = e.get("sides")
			var ang: Variant = e.get("angle", 90.0)
			if c == null or rp <= 0.0 or not _is_num(n) or float(n) != floorf(float(n)) or float(n) < 3.0 or float(n) > 100.0 or not _is_num(ang):
				return "a polygon needs center [x, y], radius and sides (3 to 100)."
			var pts: Array = []
			for k in int(n):
				var t := deg_to_rad(float(ang)) + TAU * k / int(n)
				pts.append(_pt(sk, (c as Vector2) + Vector2(cos(t), sin(t)) * rp, cache))
			return _add_lines(sk, pts)
		"slot":
			var s: Variant = _vec2(e.get("start"))
			var t2: Variant = _vec2(e.get("end"))
			var ws := _size(e, "width")
			if s == null or t2 == null or ws <= 0.0 or (s as Vector2).distance_to(t2) < 0.001:
				return "a slot needs two different points, start and end, and width."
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
		"spline":
			var raw: Variant = e.get("points")
			if not (raw is Array) or (raw as Array).size() < 3 or (raw as Array).size() > 500:
				return "a spline needs 3 to 500 points."
			var ids: Array = []
			for q in raw:
				var v: Variant = _vec2(q)
				if v == null:
					return "every point must be [x, y]."
				var id := _pt(sk, v, cache)
				if not ids.is_empty() and ids[ids.size() - 1] == id:
					return "two neighbouring points are the same."
				ids.append(id)
			sk.add_spline(ids)
		"path":
			return _add_path(sk, e, cache)
		_:
			return "type must be rectangle, circle, polygon, slot, path or spline."
	return ""


static func _add_lines(sk: Sketch, pts: Array) -> String:
	for k in pts.size():
		if pts[k] == pts[(k + 1) % pts.size()]:
			return "the shape is too small."
		sk.add_line(pts[k], pts[(k + 1) % pts.size()])
	return ""


static func _add_path(sk: Sketch, e: Dictionary, cache: Dictionary) -> String:
	var s: Variant = _vec2(e.get("start"))
	var segs: Variant = e.get("segments")
	var closed: Variant = e.get("closed", true)
	if s == null or not (segs is Array) or (segs as Array).is_empty() or (segs as Array).size() > 500 or not closed is bool:
		return "a path needs start [x, y] and 1 to 500 segments."
	var first := _pt(sk, s, cache)
	var cur := first
	for k in (segs as Array).size():
		var sg: Variant = segs[k]
		var to: Variant = _vec2(sg.get("to")) if sg is Dictionary else null
		if to == null:
			return "segments[%d] needs to [x, y]." % k
		var nx := _pt(sk, to, cache)
		if nx == cur:
			return "segments[%d] ends where it starts (for a full circle use a circle)." % k
		match str(sg.get("type", "")):
			"line":
				sk.add_line(cur, nx)
			"arc":
				var ac: Variant = _vec2(sg.get("center"))
				if ac == null:
					return "segments[%d] (arc) needs center [x, y]." % k
				var r1 := (ac as Vector2).distance_to(sk.points[cur])
				var r2 := (ac as Vector2).distance_to(sk.points[nx])
				if r1 < 0.001 or absf(r1 - r2) > maxf(0.001, r1 * 1e-4):
					return "segments[%d] (arc): the centre must be at the same distance from both ends (now %s and %s)." % [k, str(_r(r1)), str(_r(r2))]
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


# ---------------------------------------------------------------- özellikler

func _closed_sketch(a: Dictionary) -> CadFeature:
	var f := _sketch_of(a)
	if f != null and (f.sketch.is_empty() or (f.sketch.extract_profiles()["loops"] as Array).is_empty()):
		_errs.append("Sketch %d has no closed profile." % f.id)
	return f


func _extrude(a: Dictionary) -> Dictionary:
	var f := _closed_sketch(a)
	var op := _choice(a, "operation", ["add", "cut", "new_body"], "add")
	var end := _choice(a, "end", ["blind", "midplane", "through"], "blind")
	var depth := _num(a, "depth", 0.001, MAX_COORD, 10.0 if end == "through" else null)
	var rev := _bool(a, "reverse", false)
	if end == "through" and op != "cut":
		_errs.append("end 'through' can only be used with operation 'cut'.")
	if not _errs.is_empty():
		return _bad_args()
	var p := {"sketch": f.id, "depth": depth, "end": end, "reverse": rev, "cut": op == "cut"}
	if op == "new_body":
		p["merge"] = false
	return await _add("extrude", "Ekstrüzyon-Kesme" if op == "cut" else "Ekstrüzyon", p, {"solid": true})


func _revolve(a: Dictionary) -> Dictionary:
	var f := _closed_sketch(a)
	var op := _choice(a, "operation", ["add", "cut", "new_body"], "add")
	var axis := _choice(a, "axis", ["x", "y"], "y")
	var angle := _num(a, "angle", 0.1, 360.0, 360.0)
	if not _errs.is_empty():
		return _bad_args()
	var p := {"sketch": f.id, "angle": angle, "axis": axis, "reverse": false, "cut": op == "cut"}
	if op == "new_body":
		p["merge"] = false
	return await _add("revolve", "Döndürme-Kesme" if op == "cut" else "Döndürme", p, {"solid": true})


func _edge_feature(a: Dictionary, type: String, prefix: String, arg: String, key: String) -> Dictionary:
	var why := _need_brep()
	if why != "":
		return fail(why)
	_check_revision(a)
	var ids := _ids(a, "edge_ids", 1, 300)
	var v := _num(a, arg, 0.001, MAX_COORD)
	if not _errs.is_empty():
		return _bad_args()
	var refs := _edge_refs(ids)
	if not _errs.is_empty():
		return _bad_args()
	return await _add(type, prefix, {key: v, "edges": refs}, {"solid": true})


func _fillet(a: Dictionary) -> Dictionary:
	return await _edge_feature(a, "fillet", "Köşe Yuvarlatma", "radius", "r")


func _chamfer(a: Dictionary) -> Dictionary:
	return await _edge_feature(a, "chamfer", "Pah", "distance", "d")


func _shell(a: Dictionary) -> Dictionary:
	var why := _need_brep()
	if why != "":
		return fail(why)
	var t := _num(a, "thickness", 0.001, MAX_COORD)
	var ids := _ids(a, "open_face_ids", 0, 100)
	var outward := _bool(a, "outward", false)
	if not ids.is_empty():
		_check_revision(a)
	if not _errs.is_empty():
		return _bad_args()
	var refs: Array = []
	for id in ids:
		refs.append(_face_ref(id, false))
	if not _errs.is_empty():
		return _bad_args()
	return await _add("shell", "Kabuk", {"t": t, "faces": refs, "outward": outward}, {"solid": true})


func _hole(a: Dictionary) -> Dictionary:
	var why := _need_brep()
	if why != "":
		return fail(why)
	_check_revision(a)
	var fid := _int(a, "face_id", 0, 1000000)
	var size := _choice(a, "size", HoleTable.ISO_ORDER)
	var type := _choice(a, "type", HOLE_TYPES.keys(), "clearance")
	var fit := _choice(a, "fit", HoleTable.FITS, "normal")
	var end := _choice(a, "end", ["through", "blind"], "through")
	var depth := _num(a, "depth", 0.001, MAX_COORD, 10.0 if end == "through" else null)
	if not _errs.is_empty():
		return _bad_args()
	var ref := _face_ref(fid, true)
	if not _errs.is_empty():
		return _bad_args()
	var n := ModelMesh._v3(ref["n"]).normalized()
	var o := ModelMesh._v3(ref["p"])
	var raw: Variant = a.get("positions")
	if not (raw is Array) or (raw as Array).is_empty() or (raw as Array).size() > 100:
		return fail("'positions' must be a list of 1 to 100 points [x, y, z].")
	var pts: Array = []
	for q in raw:
		if not (q is Array) or (q as Array).size() != 3 or not (_is_num(q[0]) and _is_num(q[1]) and _is_num(q[2])):
			return fail("Every position must be [x, y, z].")
		var p := ModelMesh._v3(q)
		var dist := (p - o).dot(n)
		if absf(dist) > 0.5:
			return fail("Position %s is %s mm away from the plane of face %d." % [JSON.stringify(q), str(_r(absf(dist))), fid])
		pts.append(app._arr3(p - n * dist))
	return await _add("hole", "Delik", {"std": "ISO", "htype": HOLE_TYPES[type], "size": size, "fit": fit, "end": end,
		"depth": depth, "face": ref, "points": pts}, {"solid": true})


func _seeds(a: Dictionary, min_count: int) -> Array:
	var ids := _ids(a, "feature_ids", min_count, 50)
	for id in ids:
		var f: CadFeature = app.doc.get_feature(id)
		if f == null or not f.type in PATTERN_SEEDS:
			_errs.append("Feature %d cannot be repeated: only extrude, revolve, sweep, loft and hole features can." % id)
	return ids


func _linear_pattern(a: Dictionary) -> Dictionary:
	var why := _need_brep()
	if why != "":
		return fail(why)
	var ids := _seeds(a, 1)
	var dir := _choice(a, "direction", ["x", "y", "z"])
	var spacing := _num(a, "spacing", 0.001, MAX_COORD)
	var count := _int(a, "count", 2, 200)
	var rev := _bool(a, "reverse", false)
	if not _errs.is_empty():
		return _bad_args()
	return await _add("lpattern", "Doğrusal Çoğaltma", {"features": ids, "bodies": false, "dir1": dir, "rev1": rev, "spacing1": spacing,
		"count1": count, "use2": false, "dir2": "z", "spacing2": 10.0, "count2": 2}, {"solid": true})


func _circular_pattern(a: Dictionary) -> Dictionary:
	var why := _need_brep()
	if why != "":
		return fail(why)
	var ids := _seeds(a, 1)
	var axis := _choice(a, "axis", ["x", "y", "z"])
	var count := _int(a, "count", 2, 200)
	var angle := _num(a, "angle", 0.1, 360.0, 360.0)
	if not _errs.is_empty():
		return _bad_args()
	return await _add("cpattern", "Dairesel Çoğaltma", {"features": ids, "bodies": false, "axis": axis, "count": count,
		"angle": angle, "equal": true}, {"solid": true})


func _mirror(a: Dictionary) -> Dictionary:
	var why := _need_brep()
	if why != "":
		return fail(why)
	var ids := _seeds(a, 0)
	var plane := _choice(a, "plane", SketchPlane.STANDARD_IDS)
	if not _errs.is_empty():
		return _bad_args()
	if app.viewport.model.is_empty():
		return fail("There is no solid model yet.")
	return await _add("mirror", "Aynala", {"features": ids, "bodies": ids.is_empty(), "plane": plane}, {"solid": true})


func _edit_feature(a: Dictionary) -> Dictionary:
	var f := _feature_of(a)
	if f == null:
		return _bad_args()
	var fields: Dictionary = FIELDS.get(f.type, {})
	var values := {}
	var new_name := _text(a, "name", 80) if a.get("name") != null else ""
	for key in a:
		if key in ["feature_id", "name"] or a[key] == null:
			continue
		if not fields.has(key):
			_errs.append("A feature of type '%s' has no '%s' here. Values that can be changed: %s." % [f.type, AiBridge.clean_name(str(key)),
				", ".join(PackedStringArray(["name"] + fields.keys()))])
			break
		var pk := str(fields[key])
		if str(f.params.get(pk + "_expr", "")) != "":
			_errs.append("'%s' is driven by the equation %s. Change its variable with set_variable." % [key, str(f.params[pk + "_expr"])])
			break
		match key:
			"count":
				values[pk] = _int(a, key, 2, 200)
			"reverse":
				values[pk] = _bool(a, key)
			"angle":
				values[pk] = _num(a, key, 0.1, 360.0)
			_:
				values[pk] = _num(a, key, 0.001, MAX_COORD)
	if _errs.is_empty() and values.is_empty() and new_name == "":
		_errs.append("Give at least one value to change.")
	if not _errs.is_empty():
		return _bad_args()
	var change := func() -> int:
		if new_name != "":
			f.name = new_name
		f.params.merge(values, true)
		return f.id
	return await _apply(change)


func _suppress_feature(a: Dictionary) -> Dictionary:
	var f := _feature_of(a)
	var on := _bool(a, "suppressed")
	if not _errs.is_empty():
		return _bad_args()
	var change := func() -> int:
		f.suppressed = on
		return f.id
	return await _apply(change)


## Bu özelliğe doğrudan ya da dolaylı dayanan özellikler
func _dependents(id: int) -> Array:
	var out: Array = []
	var todo: Array = [id]
	while not todo.is_empty():
		for ch in app.doc.children_of(todo.pop_back()):
			var cid: int = (ch as CadFeature).id if ch is CadFeature else int(ch)
			if cid != id and not out.has(cid):
				out.append(cid)
				todo.append(cid)
	return out


func _delete_feature(a: Dictionary) -> Dictionary:
	var f := _feature_of(a)
	var with_deps := _bool(a, "delete_dependents", false)
	if not _errs.is_empty():
		return _bad_args()
	var doc: CadDocument = app.doc
	var deps := _dependents(f.id)
	var names := PackedStringArray()
	for id in deps:
		names.append("%s (id %d)" % [doc.get_feature(id).name, id])
	if not deps.is_empty() and not with_deps:
		return fail("Nothing was deleted, because these features depend on it: %s. To delete them too, set delete_dependents to true." % ", ".join(names))
	var fid := f.id
	var change := func() -> int:
		for id in deps:
			doc.remove_feature(id)
		doc.remove_feature(fid)
		if doc.rollback > doc.features.size():
			doc.rollback = -1
		return 0
	return await _apply(change, {"deleted": PackedStringArray(["%s (id %d)" % [f.name, fid]]) + names})


func _set_material(a: Dictionary) -> Dictionary:
	var mat := _find_material(_text(a, "material", 100))
	if not _errs.is_empty():
		return _bad_args()
	var doc: CadDocument = app.doc
	var change := func() -> int:
		doc.material = mat
		return 0
	return await _apply(change, {"material": _english(mat)})


func _set_variable(a: Dictionary) -> Dictionary:
	var var_name := _text(a, "name", 60)
	var value := _num(a, "value", -1e6, 1e6)
	if _errs.is_empty() and not Equations.valid_var_name(var_name):
		_errs.append("A variable name must start with a letter and contain only letters, digits and _.")
	if not _errs.is_empty():
		return _bad_args()
	var doc: CadDocument = app.doc
	var expr := String.num(value, 6)
	var change := func() -> int:
		for v in doc.variables:
			if str(v["name"]) == var_name:
				v["expr"] = expr
				return 0
		doc.variables.append({"name": var_name, "expr": expr})
		return 0
	return await _apply(change, {"variable": {"name": var_name, "expr": expr}})


func _undo(_a: Dictionary) -> Dictionary:
	if not app.doc.undo():
		return fail("There is nothing to undo.")
	var done := await _settle()
	return ok({"status": "done" if done else "still calculating", "revision": revision, "volume_mm3": _r(_volume())})


func _redo(_a: Dictionary) -> Dictionary:
	if not app.doc.redo():
		return fail("There is nothing to redo.")
	var done := await _settle()
	return ok({"status": "done" if done else "still calculating", "revision": revision, "volume_mm3": _r(_volume())})


# ---------------------------------------------------------------- dosyalar (yalnız çalışma klasörü)

static func default_folder() -> String:
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("DIY.CAD")


static func folder() -> String:
	var f := str(AppSettings.get_v("ai", "folder"))
	return f if f != "" else default_folder()


## Klasörsüz, güvenli dosya adı (uzantısıyla) ya da "" (geçersiz ad)
static func safe_file(file_name: String, ext: String) -> String:
	var n := file_name.strip_edges()
	if n.get_extension().to_lower() == ext:
		n = n.get_basename()
	if n == "" or n.length() > 100 or n.begins_with(".") or n.ends_with(".") or n.ends_with(" "):
		return ""
	for ch in n:
		if hidden_char(ch.unicode_at(0)) or ch in "\\/:*?\"<>|%":
			return ""
	# Windows aygıt adları uzantıyla da geçersizdir (NUL.txt); üst simge rakamlar da sayılır (COM¹)
	var stem := n.get_slice(".", 0).strip_edges().to_upper().replace("¹", "1").replace("²", "2").replace("³", "3")
	if stem in DEVICE_NAMES:
		return ""
	return n + "." + ext


func _file_arg(a: Dictionary, ext: String) -> String:
	var n := _text(a, "name", 100)
	if not _errs.is_empty():
		return ""
	var s := safe_file(n, ext)
	if s == "":
		_errs.append("'name' must be a plain file name, without a folder or special characters.")
	return s


static func _stamp() -> String:
	return Time.get_datetime_string_from_system().replace("T", " ").replace(":", "-")


## Backups klasöründe kullanılmayan bir dosya yolu ("" klasör oluşturulamadı)
static func _backup_path(file_name: String) -> String:
	var dir := folder().path_join(BACKUPS)
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return ""
	var base := "%s (%s)" % [file_name.get_basename(), _stamp()]
	var p := dir.path_join(base + "." + file_name.get_extension())
	var k := 2
	while FileAccess.file_exists(p):
		p = dir.path_join("%s %d.%s" % [base, k, file_name.get_extension()])
		k += 1
	return p


## Kaydedilmemiş parçanın kopyası. Dönüş: {} / {unsaved_part_backup} / {error}
func _backup_unsaved() -> Dictionary:
	var doc: CadDocument = app.doc
	if not doc.dirty or doc.features.is_empty():
		return {}
	var n := doc.part_name.validate_filename().left(60).strip_edges()
	var s := safe_file(n, "dcad")
	var p := _backup_path(s if s != "" else "part.dcad")
	if p == "" or doc.write_copy(p) != OK:
		return {"error": "The open part has unsaved changes and a backup could not be written, so nothing was changed. Ask the user to save the part."}
	return {"unsaved_part_backup": BACKUPS + "/" + p.get_file()}


## Yazılacak dosyanın yolu; var olan dosya overwrite ile Backups'a taşınır. Dönüş: {path, backup?} / {error}
func _target(file_name: String, overwrite: bool) -> Dictionary:
	if DirAccess.make_dir_recursive_absolute(folder()) != OK:
		return {"error": "The work folder could not be created. Ask the user to choose another one in Tools > AI connection."}
	var p := folder().path_join(file_name)
	if not FileAccess.file_exists(p):
		return {"path": p}
	if not overwrite:
		return {"error": "%s already exists. Use another name, or set overwrite to true if the user agrees." % file_name}
	var b := _backup_path(file_name)
	if b == "" or DirAccess.rename_absolute(p, b) != OK:
		return {"error": "The existing file could not be moved to the Backups folder, so nothing was written."}
	return {"path": p, "backup": b}


func _list_files(_a: Dictionary) -> Dictionary:
	var out: Array = []
	var dir := folder()
	if DirAccess.dir_exists_absolute(dir):
		var names := DirAccess.get_files_at(dir)
		for n in names.slice(0, 200):
			var fa := FileAccess.open(dir.path_join(n), FileAccess.READ)
			out.append({"name": n, "bytes": fa.get_length() if fa != null else null})
	return ok({"work_folder": dir.get_file(), "files": out,
		"note": "The user can open this folder from Tools > AI connection in DIY.CAD."})


func _open_part(a: Dictionary) -> Dictionary:
	var n := _file_arg(a, "dcad")
	if not _errs.is_empty():
		return _bad_args()
	var p := folder().path_join(n)
	if not FileAccess.file_exists(p):
		return fail("%s is not in the work folder. Call list_files to see what is there." % n)
	var b := _backup_unsaved()
	if b.has("error"):
		return fail(b["error"])
	app._open_path(p)
	if app.doc.file_path != p:
		return fail("%s could not be opened. It may be damaged." % n)
	var done := await _settle()
	return ok({"status": "done" if done else "still calculating", "file": n, "revision": revision}.merged(b))


func _save_part(a: Dictionary) -> Dictionary:
	var n := _file_arg(a, "dcad")
	var overwrite := _bool(a, "overwrite", false)
	if not _errs.is_empty():
		return _bad_args()
	var doc: CadDocument = app.doc
	var t := _target(n, overwrite)
	if t.has("error"):
		return fail(t["error"])
	var p := str(t["path"])
	# Kullanıcının başka klasörden açtığı parçanın dosyası değişmez: yalnız kopya yazılır
	var own := doc.file_path == "" or doc.file_path.replace("\\", "/").to_lower() == p.replace("\\", "/").to_lower()
	var err := doc.save_to(p) if own else doc.write_copy(p)
	if err != OK:
		_restore(t)
		return fail("The part could not be saved (error %d)." % err)
	if own:
		app._note_file(p, "part")
	await _settle()
	app._set_status(I18n.t("Kaydedildi: ") + p)
	var res := {"status": "saved" if own else "saved as a copy", "file": n, "work_folder": folder().get_file()}
	if t.has("backup"):
		res["old_file"] = BACKUPS + "/" + str(t["backup"]).get_file()
	return ok(res)


## Yazma başarısız olduysa Backups'a taşınan dosyayı geri koy
static func _restore(t: Dictionary) -> void:
	if not t.has("backup"):
		return
	if FileAccess.file_exists(str(t["path"])):
		DirAccess.remove_absolute(str(t["path"]))
	DirAccess.rename_absolute(str(t["backup"]), str(t["path"]))


func _export_part(a: Dictionary) -> Dictionary:
	var fmt := _choice(a, "format", EXPORTS.keys())
	var f := ExportFormats.by_id(str(EXPORTS[fmt]))
	var n := _file_arg(a, str(f["ext"][0]))
	var overwrite := _bool(a, "overwrite", false)
	if not _errs.is_empty():
		return _bad_args()
	if app.viewport.model.is_empty():
		return fail("There is no solid model to export.")
	var why := _need_brep()
	if str(f["need"]) == "brep" and why != "":
		return fail(why)
	var t := _target(n, overwrite)
	if t.has("error"):
		return fail(t["error"])
	var p := str(t["path"])
	var k: GeoKernel = app.viewport.kernel
	if why == "" and fmt in ["step", "iges", "stl"]:
		# OpenCASCADE arka planda yazar: bu dosyanın sonucunu bekle
		var results: Array = []
		var on_done := func(r: Dictionary) -> void: results.append(r)
		k.export_done.connect(on_done)
		app._export_write(str(f["id"]), p)
		while results.is_empty() and _left():
			await app.get_tree().process_frame
		k.export_done.disconnect(on_done)
		if results.is_empty():
			return ok({"status": "still writing", "file": n, "note": "Call list_files in a little while."})
		if not bool(results[0].get("ok", false)):
			_restore(t)
			return fail("The export failed: " + str(results[0].get("error", "unknown error")))
	else:
		app._export_write(str(f["id"]), p)
	var fa := FileAccess.open(p, FileAccess.READ)
	if fa == null or fa.get_length() == 0:
		if fa != null:
			fa.close()
		_restore(t)
		return fail("The export failed: the file could not be written.")
	var res := {"status": "exported", "file": n, "bytes": fa.get_length(), "work_folder": folder().get_file()}
	if t.has("backup"):
		res["old_file"] = BACKUPS + "/" + str(t["backup"]).get_file()
	return ok(res)
