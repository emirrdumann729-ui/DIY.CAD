class_name AiRender
extends RefCounted
## Yapay zekâ komutu: gerçekçi görüntü. Ortam, gölge, yüzey ve çıkartmalar ekran dışında hazırlanır;
## kullanıcının görselleştirme ayarları ve görünümü değişmez, çıkartmalar belgeye kaydedilmez.

const IMAGE_TYPES := ["png", "jpg", "jpeg", "webp"]
const SKY_TYPES := ["hdr", "exr", "png", "jpg", "jpeg", "webp"]
const MAX_IMAGE_BYTES := 100000000

const HANDLERS := {"render": ["_render", "both"]}      # PNG yazabildiği için salt okunur sayılmaz

var t: AiTools
var app: Node


func _init(tools: AiTools) -> void:
	t = tools
	app = tools.app


## İzinli klasörden görüntü dosyası (hata listesine yazar)
func _texture(a: Dictionary, key: String, types: Array) -> ImageTexture:
	var p := t.input_file(a, key, types)
	if not t.errs.is_empty():
		return null
	var fa := FileAccess.open(p, FileAccess.READ)
	if fa == null or fa.get_length() > MAX_IMAGE_BYTES:
		t.errs.append("%s could not be read, or it is larger than 100 MB." % p.get_file())
		return null
	fa.close()
	var img := Image.load_from_file(p)
	if img == null or img.is_empty():
		t.errs.append("%s is not a usable picture." % p.get_file())
		return null
	return ImageTexture.create_from_image(img)


func _render(a: Dictionary) -> Dictionary:
	var check: AiCheck = t.modules[2]
	var env := t.choice(a, "environment", ["studio", "day", "night", "image"], "studio")
	var finish := t.choice(a, "finish", ["auto", "matte", "gloss", "metal"], "auto")
	var width := t.integer(a, "width", 256, 3840, 1920)
	var opts := {"preset": "hdri" if env == "image" else env, "shadows": t.boolean(a, "shadows", true), "ground": t.boolean(a, "ground", true),
		"ssr": t.boolean(a, "reflections", false), "glow": t.boolean(a, "glow", false), "exposure": t.num(a, "exposure", 0.1, 8.0, 1.0),
		"size": Vector2i(width, int(width * 0.75))}
	var view := t.choice(a, "view", ["iso", "front", "back", "left", "right", "top", "bottom"], "iso")
	opts["basis"] = CadCamera.standard_basis(view)
	if a.get("azimuth") != null or a.get("elevation") != null:
		opts["basis"] = AiShot.direction_basis(t.num(a, "azimuth", -360.0, 360.0, 30.0), t.num(a, "elevation", -90.0, 90.0, 25.0))
	if env == "image":
		opts["tex"] = _texture(a, "image", SKY_TYPES)
	var items := check._items(t.ids(a, "show_only", 0, 200), [])
	if not t.errs.is_empty():
		return t.bad_args()
	if items.is_empty():
		return AiTools.fail("There is nothing to show yet.")
	var part_look := SpecialUI.finish_of(finish, app.doc.material)
	for it in items:
		var look := part_look
		if it.has("material"):
			look = SpecialUI.finish_of(finish, str(it["material"]))
		it.merge({"metal": look.x, "rough": look.y}, true)
	opts["decals"] = _decals(a)
	opts["box"] = AiShot.bounds(items)
	var out := {}
	if t.errs.is_empty() and a.get("save_as") != null:
		var n := t.file_arg(a, "png", "save_as")
		var overwrite := t.boolean(a, "overwrite", false)
		if t.errs.is_empty():
			out = t.output_file(n, overwrite)
			if out.has("error"):
				return AiTools.fail(out["error"])
	if not t.errs.is_empty():
		return t.bad_args()
	var img: Image = await AiShot.render_real(app, items, opts)
	if img == null or img.is_empty():
		if not out.is_empty():
			AiTools.restore(out)
		return AiTools.fail("No picture is available because DIY.CAD is running without a window.")
	var d := {"status": "done", "size": [img.get_width(), img.get_height()],
		"note": "This picture does not change the user's view or settings, and decals are not saved in the part."}
	if not out.is_empty():
		img.save_png(str(out["path"]))
		var res := t.written(out)
		if res.is_empty():
			return AiTools.fail("The picture could not be saved.")
		d.merge(res)
	var shown := check._picture(img, "")
	return {"content": [{"type": "text", "text": JSON.stringify(d)}, shown["content"][1]], "isError": false}


## Çıkartmalar: görüntü dosyası + parçadaki yüz (face_id, revision) ya da nokta ve normal
func _decals(a: Dictionary) -> Array:
	var raw: Variant = a.get("decals", [])
	var out: Array = []
	if not (raw is Array) or (raw as Array).size() > 10:
		t.errs.append("'decals' must be a list of up to 10 objects.")
		return out
	for it in raw:
		if not (it is Dictionary) or not t.errs.is_empty():
			t.errs.append("Every decal must be an object.")
			return out
		var tex := _texture(it, "image", IMAGE_TYPES)
		var width := t.num(it, "width", 0.1, AiTools.MAX_COORD)
		var at := t.point(it, "point")
		var n := t.direction(it, "normal")
		var up := t.direction(it, "up", Vector3.UP if absf(n.y) < 0.9 else Vector3.BACK)
		if t.errs.is_empty() and up.cross(n).length() < 1e-3:
			t.errs.append("In a decal, up must not be parallel to normal.")
		if not t.errs.is_empty():
			return out
		out.append({"tex": tex, "width": width, "point": at, "normal": n, "up": up})
	return out
