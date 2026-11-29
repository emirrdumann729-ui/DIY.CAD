class_name AiDrawing
extends RefCounted
## Yapay zekâ komutu: teknik resim. Yeni bir sayfa ekler (var olan sayfalara dokunmaz): standart görünüşler,
## genel ölçüler, delik çapları, isteğe bağlı kesit ve ek ölçüler; montajda parça listesi ve balonlar.
## Sayfa PDF / DXF / SVG olarak çalışma klasörüne yazılır.

const FORMATS := {"pdf": "dw_pdf", "dxf": "dw_dxf", "svg": "dw_svg", "ai": "dw_pdf"}      # ai: PDF uyumlu Illustrator dosyası
const MAX_HOLES := 8

const HANDLERS := {"create_drawing": ["_create", "both"]}

var t: AiTools
var app: Node


func _init(tools: AiTools) -> void:
	t = tools
	app = tools.app


## "front" | "side" | "top" görünüşü ({}: yok)
static func find_view(sh: Dictionary, which: String) -> Dictionary:
	for v in sh["views"]:
		if which == "front" and str(v.get("orient", "")) == "front":
			return v
		if which == "side" and str(v.get("side", "")) == "right":
			return v
		if which == "top" and str(v.get("side", "")) in ["up", "down"]:
			return v
	return {}


func _create(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var fmt := t.choice(a, "format", FORMATS.keys(), "pdf")
	var n := t.file_arg(a, fmt)
	var overwrite := t.boolean(a, "overwrite", false)
	var size := t.choice(a, "sheet", ["A4", "A3", "A2", "A1", "A0"], "A3")
	var proj := t.choice(a, "projection", ["first", "third"], "first")
	var auto_dims := t.boolean(a, "auto_dimensions", true)
	var title := {}
	for k in ["title", "number", "drawn_by", "company", "revision_label"]:
		if a.get(k) != null:
			title[k] = t.text(a, k, 60)
	var note := t.text(a, "notes", 500) if a.get("notes") != null else ""
	var section := _section_spec(a)
	var dims := _dimension_specs(a)
	if not t.errs.is_empty():
		return t.bad_args()
	if t.in_assembly() and app.asm_mode.asm.comps.is_empty() or not t.in_assembly() and app.viewport.model.is_empty():
		return AiTools.fail("There is nothing to draw yet.")
	var out := t.output_file(n, overwrite)
	if out.has("error"):
		return AiTools.fail(out["error"])

	var target: Object = app.asm_mode.asm if t.in_assembly() else app.doc
	var sh := Drawing.new_sheet("Sayfa%d" % (target.drawings.size() + 1), size, "ISO")
	sh["proj"] = proj
	sh["bom"] = t.in_assembly()
	var tb: Dictionary = sh["title"]
	tb["title"] = title.get("title", "")
	tb["number"] = title.get("number", "")
	tb["drawn"] = title.get("drawn_by", "")
	tb["company"] = title.get("company", "")
	tb["rev"] = title.get("revision_label", "")
	tb["date"] = Time.get_date_string_from_system()
	target.checkpoint()
	target.drawings.append(sh)
	var index: int = target.drawings.size() - 1
	app._show_toolbar(3)
	if app.mode != "drawing":
		target.undo()
		AiTools.restore(out)
		return AiTools.fail("The drawing screen could not be opened.")
	app._dw_index = index
	app._dw_std_views(sh)
	if not await _views():
		return _cancel(target, out, "The views could not be calculated in time.")
	if not section.is_empty():
		var msg := _add_section(sh, section)
		if msg != "" or not await _views():
			return _cancel(target, out, msg if msg != "" else "The section could not be calculated in time.")
	for v in sh["views"]:
		var g: Dictionary = (app._dw_geo.get(index, {}) as Dictionary).get(int(v["id"]), {})
		if str(g.get("error", "")) != "":
			return _cancel(target, out, "A view could not be calculated: " + str(g["error"]))
	var summary := {"dimensions": 0, "overall": [], "hole_diameters": []}
	if auto_dims:
		_auto_dimensions(sh, index, summary, await _exact_box())
	for dm in dims:
		var msg2 := _dimension(sh, dm)
		if msg2 != "":
			return _cancel(target, out, msg2)
		summary["dimensions"] += 1
	if note != "":
		_ann(sh, {"type": "note", "pos": [Drawing.MARGIN + 8.0, Drawing.MARGIN + 20.0], "text": note, "h": 3.0})
	if t.in_assembly():
		summary["balloons"] = app._dw_auto_balloons(sh)
	app._dw_commit()
	app._dw_render()
	var err: Error = app._dw_export(str(FORMATS[fmt]), str(out["path"]))
	var res := t.written(out) if err == OK else {}
	if res.is_empty():
		return _cancel(target, out, "The file could not be written.")
	app._refresh_panel()
	app.drawing_canvas.fit()
	app._set_status(I18n.t("Dışa aktarıldı: ") + str(out["path"]))
	var info := {"status": "done", "sheet": str(sh["name"]), "size": size, "scale": Drawing.scale_text(float(sh["scale"])), "projection": proj}
	var reply := AiTools.ok(info.merged(summary).merged(res).merged({
		"note": "The sheet is also saved in the part or assembly (save it to keep it). Use screenshot with view current to check the drawing."}))
	return reply


## Sayfayı geri alır, ekranı eski haline döndürür ve hatayı bildirir
func _cancel(target: Object, out: Dictionary, msg: String) -> Dictionary:
	var asm := t.in_assembly()
	target.undo()
	target._redo.pop_back()
	app._dw_index = 0
	app._dw_geo.clear()
	app._dw_keys.clear()
	app._show_toolbar(4 if asm else 0)
	if not FileAccess.file_exists(str(out["path"])):
		AiTools.restore(out)
	return AiTools.fail("The drawing was not made. " + msg)


## Görünüşlerin hesaplanmasını bekler
func _views() -> bool:
	app._dw_request_hlr()
	while app._dw_pending > 0:
		if not t.left():
			return false
		await app.get_tree().process_frame
	app._dw_render()
	await t.frames(2)
	return true


func _ann(sh: Dictionary, ann: Dictionary) -> void:
	ann["id"] = Drawing.next_id(sh)
	sh["anns"].append(ann)


# ---------------------------------------------------------------- kesit ve ölçüler

func _section_spec(a: Dictionary) -> Dictionary:
	var s: Variant = a.get("section")
	if s == null:
		return {}
	if not (s is Dictionary):
		t.errs.append("'section' must be an object.")
		return {}
	return {"view": t.choice(s, "view", ["front", "top"], "top"), "line": t.choice(s, "line", ["horizontal", "vertical"], "horizontal"),
		"through": t.point(s, "through") if s.get("through") != null else null}


func _dimension_specs(a: Dictionary) -> Array:
	var raw: Variant = a.get("dimensions", [])
	var out: Array = []
	if not (raw is Array) or (raw as Array).size() > 60:
		t.errs.append("'dimensions' must be a list of up to 60 objects.")
		return out
	for it in raw:
		if not (it is Dictionary):
			t.errs.append("Every dimension must be an object.")
			return out
		out.append({"view": t.choice(it, "view", ["front", "side", "top"]), "from": t.point(it, "from"), "to": t.point(it, "to"),
			"direction": t.choice(it, "direction", ["horizontal", "vertical", "aligned"], "aligned")})
	return out


func _add_section(sh: Dictionary, s: Dictionary) -> String:
	var par := find_view(sh, s["view"])
	if par.is_empty():
		return "The view for the section was not found."
	var ax := Drawing.view_axes(sh, par)
	var r := Drawing.box_rect(ax, app._dw_aabb())
	var mid := Drawing.project(ax, s["through"]) if s["through"] != null else r.get_center()
	var over := maxf(r.size.x, r.size.y) * 0.08 + 2.0
	var p1 := Vector2(r.position.x - over, mid.y)
	var p2 := Vector2(r.end.x + over, mid.y)
	if s["line"] == "vertical":
		p1 = Vector2(mid.x, r.end.y + over)
		p2 = Vector2(mid.x, r.position.y - over)
	if not r.has_point(mid):
		return "The section line does not go through the model."
	var sd := Drawing.section_def(ax, p1, p2, false)
	var look := -Drawing.project(ax, sd["n"])
	look = look.normalized() if look.length() > 1e-9 else Vector2.DOWN
	var bb: Rect2 = app._dw_bboxes.get(int(par["id"]), Rect2(Drawing.v2(par["pos"]), Vector2.ONE))
	var pos: Vector2 = app._dw_place_view(sh, sd, Drawing.view_scale(sh, par), bb, look)
	sh["views"].append({"id": Drawing.next_id(sh), "type": "section", "parent": int(par["id"]), "dir": Drawing.a3(sd["dir"]), "x": Drawing.a3(sd["x"]),
		"pos": Drawing.a2(pos), "hidden": "removed", "tangent": "show",
		"section": {"a": Drawing.a2(p1), "b": Drawing.a2(p2), "o": Drawing.a3(sd["o"]), "n": Drawing.a3(sd["n"]), "label": Drawing.next_letter(sh)}})
	return ""


## Ölçüler için kesin sınır kutusu (üçgen ağında Ø124'lük yay 123,99 çıkar)
func _exact_box() -> AABB:
	var items: Array = [{"kind": "all"}]
	if t.in_assembly():
		items = app.asm_mode._occ_comps().map(func(c: Dictionary) -> Dictionary: return {"kind": "all", "store": c["key"], "m": c["m"]})
	var res: Dictionary = await (t.modules[2] as AiCheck).ask("bounds", {"items": items})
	if not bool(res.get("ok", false)):
		return app._dw_aabb()
	var lo := ModelMesh._v3(res["min"])
	return AABB(lo, ModelMesh._v3(res["max"]) - lo)


## Genişlik, yükseklik, derinlik ve görünen tam dairelerin çapları (merkez işaretiyle)
func _auto_dimensions(sh: Dictionary, index: int, summary: Dictionary, box: AABB) -> void:
	var gap := 9.0
	for spec in [["front", "h"], ["front", "v"], ["top", "v"]]:
		var v := find_view(sh, spec[0])
		if v.is_empty():
			continue
		var r := Drawing.box_rect(Drawing.view_axes(sh, v), box)
		var off := gap / Drawing.view_scale(sh, v)
		if spec[1] == "h":
			_ann(sh, {"type": "dim", "view": int(v["id"]), "kind": "h", "p1": Drawing.a2(r.position), "p2": Drawing.a2(Vector2(r.end.x, r.position.y)),
				"off": Drawing.a2(Vector2(r.get_center().x, r.position.y - off))})
		else:
			_ann(sh, {"type": "dim", "view": int(v["id"]), "kind": "v", "p1": Drawing.a2(r.position), "p2": Drawing.a2(Vector2(r.position.x, r.end.y)),
				"off": Drawing.a2(Vector2(r.position.x - off, r.get_center().y))})
		summary["dimensions"] += 1
		summary["overall"].append(AiTools.r(r.size.x if spec[1] == "h" else r.size.y))
	if t.in_assembly():
		return
	var done := {}
	for which in ["top", "front", "side"]:
		var v := find_view(sh, which)
		if v.is_empty():
			continue
		var geo := DrawingRender.view_geometry(sh, v, app._dw_geo.get(index, {}))
		var groups := {}
		var marked := {}
		for cc in geo.get("circles", []):
			if not bool(cc.get("full", true)):
				continue
			var c := Drawing.v2(cc["c"])
			var key := "%.3f" % float(cc["r"])
			var spot := "%s|%.2f|%.2f" % [key, c.x, c.y]
			if marked.has(spot):
				continue
			marked[spot] = true
			if not groups.has(key):
				groups[key] = []
			(groups[key] as Array).append(c)
			if not marked.has("c|%.2f|%.2f" % [c.x, c.y]) and marked.size() < 200:
				marked["c|%.2f|%.2f" % [c.x, c.y]] = true
				_ann(sh, {"type": "centermark", "view": int(v["id"]), "c": Drawing.a2(c), "r": float(cc["r"])})
		var r := Drawing.box_rect(Drawing.view_axes(sh, v), app._dw_aabb())
		var s := Drawing.view_scale(sh, v)
		for key in groups:
			if done.has(key) or done.size() >= MAX_HOLES:
				continue
			done[key] = true
			var list: Array = groups[key]
			# Ölçü çizgisi görünüşün dışına doğru, aynı görünüştekiler farklı açılarda
			list.sort_custom(func(x: Vector2, y: Vector2) -> bool: return x.x + x.y > y.x + y.y)
			var c: Vector2 = list[0]
			var dir := Vector2(1.0, 0.45).rotated(0.5 * (done.size() % 3))
			var reach := float(key) + minf(maxf(r.end.x - c.x, 0.0) + 6.0 / s, 30.0 / s)
			var ann := {"type": "dim", "view": int(v["id"]), "kind": "dia", "c": Drawing.a2(c), "r": float(key), "off": Drawing.a2(c + dir.normalized() * reach)}
			if list.size() > 1:
				ann["text"] = "%s (%dx)" % [DrawingRender._len(float(key) * 2.0), list.size()]
			_ann(sh, ann)
			summary["dimensions"] += 1
			summary["hole_diameters"].append({"diameter": AiTools.r(float(key) * 2.0), "count": list.size(), "view": which})


func _dimension(sh: Dictionary, d: Dictionary) -> String:
	var v := find_view(sh, d["view"])
	if v.is_empty():
		return "The view '%s' was not found." % d["view"]
	var ax := Drawing.view_axes(sh, v)
	var p1 := Drawing.project(ax, d["from"])
	var p2 := Drawing.project(ax, d["to"])
	var off := 16.0 / Drawing.view_scale(sh, v)
	var r := Drawing.box_rect(ax, app._dw_aabb())
	var kind := {"horizontal": "h", "vertical": "v", "aligned": "a"}[d["direction"]] as String
	var span := p1.distance_to(p2) if kind == "a" else (absf(p1.x - p2.x) if kind == "h" else absf(p1.y - p2.y))
	if span < 0.001:
		return "A dimension in the %s view has no length in that direction. Use another view or direction." % d["view"]
	var mid := (p1 + p2) * 0.5
	var pos := mid + (p2 - p1).normalized().orthogonal() * off
	if kind == "h":
		pos = Vector2(mid.x, r.end.y + off * 0.6)
	elif kind == "v":
		pos = Vector2(r.end.x + off * 0.6, mid.y)
	_ann(sh, {"type": "dim", "view": int(v["id"]), "kind": kind, "p1": Drawing.a2(p1), "p2": Drawing.a2(p2), "off": Drawing.a2(pos)})
	return ""
