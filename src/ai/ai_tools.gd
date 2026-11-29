class_name AiTools
extends RefCounted
## Yapay zekâ bağlantısının komutları: ortak temel (parametre denetimi, engeller, geri alma, dosyalar).
## Komutlar: bu dosya (durum, dosya, geri al), AiPart (parça modelleme), AiCheck (geometri, ölçme, çakışma, görüntü),
## AiAssembly (montaj, bağlantılar, parça listesi), AiDrawing (teknik resim).
## Araç tanımları (ad, açıklama, parametreler) mcp/tools.json'dadır ve diycad-mcp.exe'ye gömülür; ai_test iki
## listenin aynı olduğunu denetler. Yanıtlar yapay zekâ içindir (İngilizce).
##
##  - Her değişiklik tek bir geri alma adımıdır; yeni bir özellik hatasına yol açarsa geri alınır.
##  - Kullanıcı taslak / özellik düzenlerken ya da pencere açıkken değişiklik yapılmaz.
##  - Dosyalar yalnız çalışma klasöründe yazılır; okuma için kullanıcı başka klasörlere de izin verebilir. Üzerine
##    yazılacak dosya ve kaydedilmemiş parça / montaj önce "Backups" klasörüne alınır.
##  - Kod, makro ya da program çalıştıran komut yoktur.

const MAX_COORD := 100000.0
const BUDGET_MS := 50000        # bir komutun toplam bekleme süresi
const BACKUPS := "Backups"
const WORK := "work"            # çalışma klasörünün araçlardaki adı
const COORDS := "Millimetres and degrees. World axes: X right, Y up, Z towards the viewer. Sketch planes: front = (sketch x: +X, sketch y: +Y, normal +Z); top = (x: +X, y: -Z, normal +Y); right = (x: -Z, y: +Y, normal +X). Rotations are right-handed (counter-clockwise when the axis points at you)."
const DEVICE_NAMES := ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$", "COM0", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7",
	"COM8", "COM9", "LPT0", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"]
const EXPR_FUNCS := ["sqrt", "abs", "min", "max", "round", "floor", "ceil", "pow", "sin", "cos", "tan", "deg_to_rad", "rad_to_deg"]

## Komut -> [işlev, kapsam]. Kapsam: read (değiştirmez), part (parça açık), asm (montaj açık), both (ikisi),
## switch (belge değiştirir: yeni / aç)
const HANDLERS := {
	"get_state": ["_get_state", "read"], "list_materials": ["_list_materials", "read"], "list_files": ["_list_files", "read"],
	"new_part": ["_new_part", "switch"], "open_part": ["_open_part", "switch"], "save_part": ["_save_part", "part"],
	"undo": ["_undo", "both"], "redo": ["_redo", "both"],
}

var app: Node
var modules: Array = []
var revision := 0               # model her yeniden oluşturulduğunda artar (yüz / kenar / gövde kimlikleri buna bağlıdır)
var errs := PackedStringArray()
var _deadline := 0


func _init(a: Node) -> void:
	app = a
	modules = [self, AiPart.new(self), AiCheck.new(self), AiAssembly.new(self), AiDrawing.new(self), AiSketch.new(self), AiSheets.new(self),
		AiSpecial.new(self), AiRender.new(self)]
	if app != null:
		app.viewport.kernel.built.connect(func(_mesh: ArrayMesh) -> void: revision += 1)
		app.viewport.kernel.part_built.connect(func(_k: String, _m: ArrayMesh, _b: Dictionary) -> void: revision += 1)


static func fail(msg: String) -> Dictionary:
	return {"content": [{"type": "text", "text": msg}], "isError": true}


static func ok(data: Variant) -> Dictionary:
	return {"content": [{"type": "text", "text": JSON.stringify(data)}], "isError": false}


## Bütün komutlar: ad -> [modül, işlev, kapsam]
func handlers() -> Dictionary:
	var out := {}
	for m in modules:
		for k in m.HANDLERS:
			out[k] = [m, m.HANDLERS[k][0], m.HANDLERS[k][1]]
	return out


func call_tool(tool: String, args: Dictionary) -> Dictionary:
	var h: Array = handlers().get(tool, [])
	if h.is_empty():
		return fail("Unknown tool: " + AiBridge.clean_name(tool))
	errs = PackedStringArray()
	_deadline = Time.get_ticks_msec() + BUDGET_MS
	if not await wait_kernel():
		return fail("DIY.CAD is still calculating the model. Wait a little and call get_state.")
	if h[2] != "read":
		var why := edit_block(h[2])
		if why != "":
			return fail(why)
	return await (h[0] as Object).call(h[1], args)


# ---------------------------------------------------------------- parametre denetimi

static func is_num(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))


func num(a: Dictionary, key: String, lo: float, hi: float, def: Variant = null) -> float:
	var v: Variant = a.get(key)
	if v == null:
		v = def
	if v == null:
		errs.append("'%s' is required." % key)
		return lo
	if not is_num(v) or float(v) < lo or float(v) > hi:
		errs.append("'%s' must be a number from %s to %s." % [key, str(lo), str(hi)])
		return lo
	return float(v)


func integer(a: Dictionary, key: String, lo: int, hi: int, def: Variant = null) -> int:
	var v := num(a, key, lo, hi, def)
	if v != floorf(v):
		errs.append("'%s' must be a whole number." % key)
	return int(v)


func boolean(a: Dictionary, key: String, def: Variant = null) -> bool:
	var v: Variant = a.get(key)
	if v == null:
		v = def
	if not v is bool:
		errs.append("'%s' must be true or false." % key)
		return false
	return v


func choice(a: Dictionary, key: String, options: Array, def: Variant = null) -> String:
	var v: Variant = a.get(key)
	if v == null:
		v = def
	if not (v is String) or not v in options:
		errs.append("'%s' must be one of: %s." % [key, ", ".join(PackedStringArray(options))])
		return str(options[0])
	return v


## Denetim, yön değiştirme ve görünmez karakterler (JSON'daki NUL, Godot'da U+FFFD olur)
static func hidden_char(u: int) -> bool:
	return u < 32 or (u >= 127 and u < 160) or u in [0x200B, 0x200E, 0x200F, 0xFEFF, 0xFFFD] \
		or (u >= 0x2028 and u <= 0x202E) or (u >= 0x2060 and u <= 0x2069)


func text(a: Dictionary, key: String, max_len: int) -> String:
	var v: Variant = a.get(key)
	if not (v is String) or (v as String).strip_edges() == "" or (v as String).length() > max_len:
		errs.append("'%s' must be a text of 1 to %d characters." % [key, max_len])
		return ""
	for ch in v as String:
		if hidden_char(ch.unicode_at(0)):
			errs.append("'%s' must not contain control or invisible characters." % key)
			return ""
	return (v as String).strip_edges()


func ids(a: Dictionary, key: String, min_count: int, max_count: int) -> Array:
	var out: Array = []
	var v: Variant = a.get(key)
	if v == null:
		v = []
	if not (v is Array) or (v as Array).size() < min_count or (v as Array).size() > max_count:
		errs.append("'%s' must be a list of %d to %d ids." % [key, min_count, max_count])
		return out
	for x in v:
		if not is_num(x) or float(x) != floorf(float(x)) or float(x) < 0.0 or float(x) > 1e9:
			errs.append("'%s' must contain only whole numbers." % key)
			return []
		if not out.has(int(x)):
			out.append(int(x))
	return out


## Geçerli [x, y] noktası ya da null
static func vec2(v: Variant) -> Variant:
	if not (v is Array) or (v as Array).size() != 2 or not is_num(v[0]) or not is_num(v[1]):
		return null
	if absf(float(v[0])) > MAX_COORD or absf(float(v[1])) > MAX_COORD:
		return null
	return Vector2(float(v[0]), float(v[1]))


static func vec3(v: Variant) -> Variant:
	if not (v is Array) or (v as Array).size() != 3:
		return null
	for x in v:
		if not is_num(x) or absf(float(x)) > MAX_COORD:
			return null
	return Vector3(float(v[0]), float(v[1]), float(v[2]))


## [x, y, z] parametresi (def null ise zorunlu)
func point(a: Dictionary, key: String, def: Variant = null) -> Vector3:
	if a.get(key) == null and def != null:
		return def
	var v: Variant = vec3(a.get(key))
	if v == null:
		errs.append("'%s' must be [x, y, z]." % key)
		return Vector3.ZERO
	return v


## Sıfır olmayan yön
func direction(a: Dictionary, key: String, def: Variant = null) -> Vector3:
	var v := point(a, key, def)
	if v.length() < 1e-6:
		errs.append("'%s' must not be zero." % key)
		return Vector3.UP
	return v.normalized()


static func r(v: float) -> float:
	return snappedf(v, 0.0001) if is_finite(v) else 0.0


static func a3(v: Variant) -> Array:
	var w: Vector3 = v if v is Vector3 else ModelMesh._v3(v)
	return [r(w.x), r(w.y), r(w.z)]


func bad_args() -> Dictionary:
	return fail("Invalid arguments: " + " ".join(errs))


# ---------------------------------------------------------------- bekleme, engeller, işlem

## Modüller bu nesneyi tutar: döngü kırılmazsa çıkışta bellek sızar
func dispose() -> void:
	modules.clear()


func left() -> bool:
	return Time.get_ticks_msec() < _deadline


func frames(n: int) -> void:
	for i in n:
		await app.get_tree().process_frame


## Çekirdek hazır ve boş olana kadar bekle. Dönüş: süre yetti mi
func wait_kernel() -> bool:
	var k: GeoKernel = app.viewport.kernel
	while (k.mode != "csg" and k.occ.state == "starting") or k.is_busy() or app.asm_mode._pending > 0:
		if not left():
			return false
		await app.get_tree().process_frame
	return true


func settle() -> bool:
	await frames(2)
	if not await wait_kernel():
		return false
	await frames(2)
	return true


func in_assembly() -> bool:
	return app.asm_mode.is_open()


## Değişiklik yapılamıyorsa nedeni, yoksa "". Ölçme, malzeme, resim gibi yan ekranlar kapatılır.
func edit_block(scope: String, close_aux := true) -> String:
	if app.mode in ["sketch", "sketch3d"]:
		return "The user is drawing a sketch in DIY.CAD. Ask them to finish it first."
	if app.mode == "feature":
		return "The user is editing a feature in DIY.CAD. Ask them to confirm or cancel it first."
	if app.macro.running:
		return "A macro is running in DIY.CAD. Wait until it finishes."
	for c in app.get_children():
		if c is AcceptDialog and (c as AcceptDialog).visible and not c is AiDialog:
			return "A dialog window is open in DIY.CAD. Ask the user to close it first."
	var open_asm := in_assembly()
	var am: AssemblyMode = app.asm_mode
	var in_asm: bool = open_asm and (app.mode == "assembly" or (app.mode == "drawing" and app._dw_in_asm))
	if open_asm and not in_asm:
		return "The user is editing a part of an open assembly. Ask them to return to the assembly (Assembly tab) first."
	if in_asm and (bool(am.motion.get("playing", false)) or not am.mate_refs.is_empty()):
		return "The user is selecting mates or running a motion study in the assembly. Ask them to finish first."
	if scope == "part" and open_asm:
		return "An assembly is open, and this tool only works with a part. Save the assembly (save_assembly), then use open_part or new_part."
	if scope == "asm" and not open_asm:
		return "No assembly is open. Use new_assembly or open_assembly first."
	if close_aux:
		app._leave_aux_mode()
		if app.mode == "drawing":
			app._show_toolbar(4 if in_asm else 0)
		if app.mode != ("assembly" if in_asm else "idle"):
			return "DIY.CAD is busy with another command. Ask the user to finish it first."
	return ""


func brep_problem() -> String:
	if app.viewport.kernel.is_brep() and app.viewport.kernel.occ.is_ready():
		return ""
	return "This needs the OpenCASCADE kernel, which is not running. The user can install it with OCC_Kur.bat (next to DIY.CAD.exe, needs Python 3.11 to 3.13) and select it under Tools > Geometry kernel. Without it, sketches, extrude and revolve still work."


func volume() -> float:
	return 0.0 if app.viewport.model.is_empty() else float(app.viewport.model.volume_and_area().x)


## Gövde özetleri (değişeni bulmak için): {kimlik: "hacim|merkez"}
func _body_sigs() -> Dictionary:
	var out := {}
	var raw: Array = app.viewport.model.exact_mass.get("body_props", [])
	for i in raw.size():
		out[i] = "%.4f|%s" % [float(raw[i]["volume"]), str(a3(raw[i]["center"]))]
	return out


## Parçayı değiştirir (tek geri alma adımı), model hesaplanınca hataları denetler. Yeni hata varsa geri alır.
## change() değiştirilen özelliğin kimliğini (yoksa 0) döndürür. extra: {solid: hacim değişmeli mi} + yanıta eklenecekler
func apply(change: Callable, extra := {}) -> Dictionary:
	var doc: CadDocument = app.doc
	var old_errors := {}
	for f in doc.features:
		if f.error != "":
			old_errors[f.id] = true
	var was_dirty := doc.dirty
	var v0 := volume()
	var sigs := _body_sigs().values()
	doc.checkpoint()
	var fid: int = change.call()
	doc.commit()
	if not await settle():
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
		await settle()
		return fail("The change was undone because it caused an error: " + "; ".join(bad))
	var v1 := volume()
	var res := {"status": "done", "revision": revision, "volume_mm3": r(v1), "volume_change_mm3": r(v1 - v0)}
	var made := doc.get_feature(fid)
	if made != null:
		res["feature"] = feature_info(made)
	var now := _body_sigs()
	if now.size() > 1:
		res["bodies"] = bodies(false)
	var changed: Array = []
	for i in now:
		if not sigs.has(now[i]):
			changed.append(i)
	if not now.is_empty():
		res["changed_body_ids"] = changed
	if bool(extra.get("solid", false)) and changed.is_empty() and absf(v1 - v0) < 1e-6:
		res["warning"] = "The volume did not change. Check the position and direction (reverse), or undo."
	extra.erase("solid")
	return ok(res.merged(extra))


## Yeni özellik ekler
func add_feature(type: String, prefix: String, params: Dictionary, extra := {}) -> Dictionary:
	var doc: CadDocument = app.doc
	var change := func() -> int:
		var f := doc.new_feature(type, prefix)
		f.params = params
		doc.add_feature(f)
		return f.id
	return await apply(change, extra)


func feature_of(a: Dictionary, key := "feature_id") -> CadFeature:
	var id := integer(a, key, 1, 1000000000)
	if not errs.is_empty():
		return null
	var f: CadFeature = app.doc.get_feature(id)
	if f == null:
		errs.append("There is no feature with id %d." % id)
	return f


## Yüz / kenar / gövde kimlikleri bu model sürümüne mi ait?
func check_revision(a: Dictionary) -> void:
	var rev := integer(a, "revision", 0, 1000000000)
	if errs.is_empty() and rev != revision:
		errs.append("The model has changed (revision is now %d), so these ids are out of date. Call get_state or list_geometry again." % revision)


# ---------------------------------------------------------------- gövde, yüz, kenar, düzlem ve eksen başvuruları

## Kayıtlı yüz başvurusu {p, n, name}; bulunamazsa boş (hata listesine yazar)
func face_ref(fid: int, planar: bool) -> Dictionary:
	var m: ModelMesh = app.viewport.model
	if fid < 0 or fid >= m.brep_faces.size():
		errs.append("There is no face with id %d." % fid)
		return {}
	var info: Dictionary = m.brep_faces[fid]
	if planar and str(info.get("type", "")) != "plane":
		errs.append("Face %d is not planar." % fid)
		return {}
	var p: Variant = BodyProps.face_point(m, fid)
	if p == null:
		errs.append("Face %d cannot be used." % fid)
		return {}
	var n := Vector3.UP
	if info.has("n"):
		n = ModelMesh._v3(info["n"])
	else:
		var best := -1
		for ti in m.tri_count():
			if m.tri_face[ti] == fid and (best < 0 or m.areas[ti] > m.areas[best]):
				best = ti
		n = m.normals[best]
	return {"p": app._arr3(p), "n": app._arr3(n), "name": str(info.get("name", ""))}


func face_refs(list: Array) -> Array:
	var out: Array = []
	for id in list:
		out.append(face_ref(id, false))
	return out


func body_ref(id: int) -> Dictionary:
	var ref := BodyProps.ref_of(app.viewport.model, id)
	if ref.is_empty():
		errs.append("There is no body with id %d." % id)
	return ref


func body_refs(list: Array) -> Array:
	var out: Array = []
	for id in list:
		out.append(body_ref(id))
	return out


func edge_refs(list: Array) -> Array:
	var out: Array = []
	var edges: Array = app.viewport.model.brep_edges
	for id in list:
		if id >= edges.size():
			errs.append("There is no edge with id %d." % id)
			return []
		var e: Dictionary = edges[id]
		out.append({"m": e["m"], "d": e["d"], "fn": e.get("fn", [])})
	return out


## Düzlem değeri: "front" | "top" | "right" ya da plane_id ile "pl:<kimlik>"
func plane_value(a: Dictionary, def: Variant = null, key := "plane", id_key := "plane_id") -> String:
	if a.get(id_key) != null:
		var id := integer(a, id_key, 1, 1000000000)
		var f: CadFeature = app.doc.get_feature(id)
		if a.get(key) != null:
			errs.append("Use either '%s' or '%s', not both." % [key, id_key])
		elif f == null or f.type != "refplane":
			errs.append("'%s' must be the id of a plane made with create_plane." % id_key)
		return "pl:%d" % id
	return choice(a, key, SketchPlane.STANDARD_IDS, def)


## Eksen değeri: axis "x" | "y" | "z" (orijinden), axis_id ile "ax:<kimlik>" ya da axis_point + axis_direction ile "v:..."
func axis_value(a: Dictionary, def: Variant = null, key := "axis") -> String:
	if a.get("axis_id") != null:
		var id := integer(a, "axis_id", 1, 1000000000)
		var f: CadFeature = app.doc.get_feature(id)
		if f == null or f.type != "refaxis":
			errs.append("'axis_id' must be the id of an axis made with create_axis.")
		return "ax:%d" % id
	if a.get("axis_direction") != null:
		var o := point(a, "axis_point", Vector3.ZERO)
		var d := direction(a, "axis_direction")
		var vals := PackedStringArray()
		for v: float in [o.x, o.y, o.z, d.x, d.y, d.z]:
			vals.append(String.num(v, 9))
		return "v:" + ",".join(vals)
	return choice(a, key, ["x", "y", "z"], def)


## Denklem metni: yalnız sayılar, işlemler, izinli işlevler ve belgedeki adlar. Dönüş: hata ya da ""
func expression_problem(expr: String) -> String:
	if expr.length() > 200:
		return "The equation is too long."
	var ctx: Dictionary = Equations.variable_values(app.doc)["ctx"]
	var rest := expr
	var names: Array = ctx.keys()
	names.sort_custom(func(x: Variant, y: Variant) -> bool: return str(x).length() > str(y).length())
	for n in names:
		rest = rest.replace("\"%s\"" % n, "1")
	var word := RegEx.new()
	word.compile("[A-Za-z_ğüşıöçĞÜŞİÖÇ][A-Za-z0-9_@ğüşıöçĞÜŞİÖÇ]*")      # tire, boşluk gibi karakterli adlar tırnak içinde yazılır
	var plain := ""
	var pos := 0
	for m in word.search_all(rest):
		var w := m.get_string()
		if not ctx.has(w) and not w in EXPR_FUNCS:
			return "Unknown name '%s' in the equation. Use numbers, + - * / ( ), variables, \"D1@Feature name\" in quotes, and these functions: %s." % [AiBridge.clean_name(w), ", ".join(PackedStringArray(EXPR_FUNCS))]
		plain += rest.substr(pos, m.get_start() - pos) + "1"
		pos = m.get_start() + w.length()
	plain += rest.substr(pos)
	var safe := RegEx.new()
	safe.compile("^[0-9 .,+\\-*/()]*$")
	if safe.search(plain) == null:
		return "The equation may only contain numbers, + - * / ( ), known names and functions."
	if Equations.evaluate(expr, ctx) == null:
		return "The equation could not be calculated."
	return ""


# ---------------------------------------------------------------- bilgi

## Gövde listesi (kimlikler geçerli revision içindir)
func bodies(full: bool) -> Array:
	var out: Array = []
	for b in BodyProps.list(app.doc, app.viewport.model).slice(0, 100):
		var d := {"id": b["index"], "name": b["label"] if b["label"] != "" else "Body %d" % b["index"], "volume_mm3": r(b["volume"])}
		if full:
			d.merge({"min": a3(b["min"]), "max": a3(b["max"]), "center_of_mass": a3(b["center"])})
			if b["material"] != "":
				d["material"] = english(b["material"])
		out.append(d)
	return out


func feature_info(f: CadFeature) -> Dictionary:
	return (modules[1] as AiPart).feature_info(f)


func _get_state(_a: Dictionary) -> Dictionary:
	var k: GeoKernel = app.viewport.kernel
	var brep := brep_problem() == ""
	var block := edit_block("both", false)
	var d := {"app": "DIY.CAD", "version": str(app.APP_VERSION), "document": "assembly" if in_assembly() else "part",
		"kernel": "OpenCASCADE" if brep else "CSG (basic: only sketches, extrude and revolve)",
		"can_edit": block == "", "revision": revision, "coordinates": COORDS}
	if block != "":
		d["why_not"] = block
	if k.is_busy():
		d["calculating"] = true
	if in_assembly():
		d.merge((modules[3] as AiAssembly).state())
		return ok(d)
	var doc: CadDocument = app.doc
	d["part"] = {"name": doc.part_name, "file": doc.file_path.get_file(), "unsaved_changes": doc.dirty,
		"material": english(doc.material) if doc.material != "" else null}
	if doc.rollback >= 0 and doc.rollback < doc.features.size():
		d["rollback"] = "The rollback bar is active: only the first %d features are used, and new features are added there." % doc.rollback
	var feats: Array = []
	for f in doc.features.slice(0, 300):
		feats.append(feature_info(f))
	d["features"] = feats
	if doc.features.size() > 300:
		d["more_features"] = doc.features.size() - 300
	if not doc.variables.is_empty():
		var vals: Dictionary = Equations.variable_values(doc)["values"]
		d["variables"] = doc.variables.slice(0, 100).map(func(v: Dictionary) -> Dictionary:
			var value: Variant = vals.get(str(v["name"]))
			return {"name": v["name"], "equation": v["expr"], "value": null if value == null else r(float(value))})
		d["equation_length_unit"] = Units.system_short()
	var m: ModelMesh = app.viewport.model
	if m.is_empty():
		d["model"] = null
	else:
		var mp := BodyProps.mass(doc, m)
		var bb := BodyProps.exact_box(m)
		d["model"] = {"min": a3(bb.position), "max": a3(bb.end), "size": a3(bb.size), "volume_mm3": r(float(mp["volume"])),
			"area_mm2": r(float(mp["area"])), "center_of_mass": a3(mp["center"])}
		if doc.material != "" or BodyProps.has_materials(doc):
			d["model"]["mass_g"] = r(float(mp["mass"]))
		if brep:
			d["model"]["faces"] = m.brep_faces.size()
			d["model"]["edges"] = m.brep_edges.size()
			d["bodies"] = bodies(true)
	return ok(d)


static func english(s: String) -> String:
	return str(I18n.load_dict("en").get(s, s))


func _list_materials(_a: Dictionary) -> Dictionary:
	var en := I18n.load_dict("en")
	var out: Array = []
	for m in Materials.LIST:
		out.append({"name": str(en.get(m["name"], m["name"])), "density_g_cm3": m["density"]})
	return ok({"materials": out})


## İngilizce, Türkçe ya da arayüz dilindeki ad -> Materials.LIST adı ("" bulunamadı)
func find_material(s: String) -> String:
	var want := s.strip_edges().to_lower()
	var en := I18n.load_dict("en")
	for m in Materials.LIST:
		var n := str(m["name"])
		if want in [n.to_lower(), str(en.get(n, n)).to_lower(), I18n.t(n).to_lower()]:
			return n
	errs.append("Unknown material. Use a name from list_materials.")
	return ""


func _undo(_a: Dictionary) -> Dictionary:
	return await _history(true)


func _redo(_a: Dictionary) -> Dictionary:
	return await _history(false)


func _history(back: bool) -> Dictionary:
	var target: Object = app.asm_mode.asm if in_assembly() else app.doc
	if not (target.undo() if back else target.redo()):
		return fail("There is nothing to %s." % ("undo" if back else "redo"))
	if in_assembly():
		return await (modules[3] as AiAssembly).after_history()
	var done := await settle()
	return ok({"status": "done" if done else "still calculating", "revision": revision, "volume_mm3": r(volume())})


# ---------------------------------------------------------------- dosyalar

static func default_folder() -> String:
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("DIY.CAD")


static func folder() -> String:
	var f := str(AppSettings.get_v("ai", "folder"))
	return f if f != "" else default_folder()


## Kullanıcının okuma izni verdiği klasörler: ad -> yol (çalışma klasörü "work")
static func read_folders() -> Dictionary:
	var out := {WORK: folder()}
	var extra: Variant = AppSettings.get_v("ai", "read_folders")
	for p in (extra if extra is Array else []):
		var path := str(p).replace("\\", "/").trim_suffix("/")
		if path == "" or path.to_lower() == folder().replace("\\", "/").to_lower():
			continue
		var base := path.get_file() if path.get_file() != "" else path.validate_filename()
		var n := base
		var k := 2
		while out.has(n):
			n = "%s (%d)" % [base, k]
			k += 1
		out[n] = path
	return out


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


func file_arg(a: Dictionary, ext: String, key := "name") -> String:
	var n := text(a, key, 100)
	if not errs.is_empty():
		return ""
	var s := safe_file(n, ext)
	if s == "":
		errs.append("'%s' must be a plain file name, without a folder or special characters." % key)
	return s


## Okunacak dosyanın tam yolu: yalnız izinli klasörlerdeki (alt klasörsüz), izinli uzantılı dosyalar. Hata: ""
func input_file(a: Dictionary, key: String, exts: Array) -> String:
	var n := text(a, key, 120)
	if not errs.is_empty():
		return ""
	var ext := n.get_extension().to_lower()
	if not ext in exts:
		ext = str(exts[0])
	var s := safe_file(n, ext)
	var dirs := read_folders()
	var dir_name := str(a.get("folder")) if a.get("folder") != null else WORK
	if s == "":
		errs.append("'%s' must be a plain file name, without a folder or special characters." % key)
		return ""
	if not dirs.has(dir_name):
		errs.append("Unknown folder. Use one of the folder names from list_files.")
		return ""
	var p := str(dirs[dir_name]).path_join(s)
	# Uzantının büyük / küçük harfi farklı olabilir: klasördeki gerçek ad kullanılır
	if DirAccess.dir_exists_absolute(str(dirs[dir_name])):
		for f in DirAccess.get_files_at(str(dirs[dir_name])):
			if f.to_lower() == s.to_lower():
				return str(dirs[dir_name]).path_join(f)
	errs.append("%s is not in the folder '%s'. Call list_files to see what is there." % [p.get_file(), AiBridge.clean_name(dir_name)])
	return ""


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


## Kaydedilmemiş parçanın ve montajın kopyaları. Dönüş: {} / {unsaved_backups: [...]} / {error}
func backup_unsaved() -> Dictionary:
	var out: Array = []
	var todo: Array = []
	if app.doc.dirty and not app.doc.features.is_empty():
		todo.append([app.doc.part_name, "dcad", app.doc])
	if in_assembly() and app.asm_mode.asm.dirty and not app.asm_mode.asm.comps.is_empty():
		todo.append([app.asm_mode.asm.name, "dasm", app.asm_mode.asm])
	for it in todo:
		var s := safe_file(str(it[0]).validate_filename().left(60).strip_edges(), it[1])
		var p := _backup_path(s if s != "" else "unsaved." + str(it[1]))
		if p == "" or it[2].write_copy(p) != OK:
			return {"error": "There are unsaved changes and a backup could not be written, so nothing was changed. Ask the user to save their work."}
		out.append(BACKUPS + "/" + p.get_file())
	return {"unsaved_backups": out} if not out.is_empty() else {}


## Yazılacak dosyanın yolu; var olan dosya overwrite ile Backups'a taşınır. Dönüş: {path, backup?} / {error}
func output_file(file_name: String, overwrite: bool) -> Dictionary:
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


## Yazma başarısız olduysa Backups'a taşınan dosyayı geri koy
static func restore(t: Dictionary) -> void:
	if not t.has("backup"):
		return
	if FileAccess.file_exists(str(t["path"])):
		DirAccess.remove_absolute(str(t["path"]))
	DirAccess.rename_absolute(str(t["backup"]), str(t["path"]))


## Yazılan dosyanın yanıtı; dosya yoksa ya da boşsa hata (yedek geri konur)
func written(t: Dictionary, extra := {}) -> Dictionary:
	var fa := FileAccess.open(str(t["path"]), FileAccess.READ)
	if fa == null or fa.get_length() == 0:
		if fa != null:
			fa.close()
		restore(t)
		return {}
	var res := {"file": str(t["path"]).get_file(), "bytes": fa.get_length(), "folder": WORK}
	if t.has("backup"):
		res["old_file"] = BACKUPS + "/" + str(t["backup"]).get_file()
	return res.merged(extra)


func _list_files(_a: Dictionary) -> Dictionary:
	var out: Array = []
	var dirs := read_folders()
	for d in dirs:
		var files: Array = []
		if DirAccess.dir_exists_absolute(dirs[d]):
			for n in DirAccess.get_files_at(dirs[d]).slice(0, 200):
				var fa := FileAccess.open(str(dirs[d]).path_join(n), FileAccess.READ)
				files.append({"name": n, "bytes": fa.get_length() if fa != null else null})
		out.append({"folder": d, "can_write": d == WORK, "files": files})
	return ok({"folders": out, "note": "Files are only written to the work folder. The user can open it, and allow reading from more folders, in Tools > AI connection in DIY.CAD."})


func _new_part(a: Dictionary) -> Dictionary:
	var part_name := text(a, "name", 80)
	var mat := ""
	if a.get("material") != null:
		mat = find_material(text(a, "material", 100))
	if not errs.is_empty():
		return bad_args()
	var b := backup_unsaved()
	if b.has("error"):
		return fail(b["error"])
	app._new_document()
	var doc: CadDocument = app.doc
	doc.part_name = part_name
	doc.material = mat
	doc.commit()
	doc.dirty = false
	app._update_title()
	if not await settle():
		return ok({"status": "still calculating"})
	return ok({"status": "done", "part": part_name, "revision": revision, "coordinates": COORDS}.merged(b))


func _open_part(a: Dictionary) -> Dictionary:
	var p := input_file(a, "name", ["dcad", "dcadt", "dclfp", "dcftp", "ddrw", "ddrwt"])
	if not errs.is_empty():
		return bad_args()
	# Şablonlar adsız açıldığı için açılışın başarısı dosya yolundan anlaşılmaz: içerik önceden denetlenir
	var probe: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	if not (probe is Dictionary) or str(probe.get("format", "")) != CadDocument.FORMAT:
		return fail("%s could not be opened. It may be damaged, or it may not be a DIY.CAD part." % p.get_file())
	var b := backup_unsaved()
	if b.has("error"):
		return fail(b["error"])
	app._open_path(p)
	if app.doc.file_path != ("" if p.get_extension().to_lower() in ["dcadt", "ddrwt"] else p):
		return fail("%s could not be opened. It may be damaged." % p.get_file())
	var done := await settle()
	return ok({"status": "done" if done else "still calculating", "file": p.get_file(), "revision": revision}.merged(b))


func _save_part(a: Dictionary) -> Dictionary:
	var n := file_arg(a, "dcad")
	var overwrite := boolean(a, "overwrite", false)
	if not errs.is_empty():
		return bad_args()
	var doc: CadDocument = app.doc
	var t := output_file(n, overwrite)
	if t.has("error"):
		return fail(t["error"])
	var p := str(t["path"])
	# Kullanıcının başka klasörden açtığı parçanın dosyası değişmez: yalnız kopya yazılır
	var own := doc.file_path == "" or doc.file_path.replace("\\", "/").to_lower() == p.replace("\\", "/").to_lower()
	var err := doc.save_to(p) if own else doc.write_copy(p)
	if err != OK:
		restore(t)
		return fail("The part could not be saved (error %d)." % err)
	if own:
		app._note_file(p, "part")
	await settle()
	app._set_status(I18n.t("Kaydedildi: ") + p)
	return ok({"status": "saved" if own else "saved as a copy"}.merged(written(t)))
