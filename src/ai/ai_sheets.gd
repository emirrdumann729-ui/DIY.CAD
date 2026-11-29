class_name AiSheets
extends RefCounted
## Yapay zekâ komutları: teknik resim sayfalarını okuma ve düzenleme (görünüşler, ölçüler, notlar, semboller, revizyonlar).
##
## Noktalar model koordinatındadır ([x, y, z]) ve görünüşe izdüşürülür; yerleşim (position) sayfa üzerinde mm'dir
## (sol alt köşe 0,0). Görünüşün position değeri, görünüşün sayfadaki ortasıdır. Bir işlem olmazsa hepsi geri alınır.

const VIEWS := ["front", "back", "top", "bottom", "right", "left", "iso", "dimetric"]
const LINEAR := {"horizontal": "h", "vertical": "v", "aligned": "a"}
const TOLERANCES := {"none": "none", "symmetric": "sym", "deviation": "dev", "limits": "limit", "fit": "fit"}
const PROCESSES := {"any": "any", "machined": "removal", "no_machining": "no_removal"}
const TITLES := {"title": "title", "number": "number", "drawn_by": "drawn", "checked_by": "checked", "company": "company", "date": "date",
	"revision_label": "rev", "material_text": "material"}
const ANNS := ["dimension", "note", "balloon", "surface_finish", "gdt", "datum", "weld", "center_marks", "centerline"]
const ACTIONS := ["standard_views", "add_view", "add_projected", "add_section", "add_detail", "add_auxiliary", "add_break", "clear_breaks",
	"set_view", "delete", "dimension", "auto_dimensions", "model_dimensions", "center_marks", "centerline", "note", "balloon", "auto_balloons",
	"surface_finish", "gdt", "datum", "weld", "set_annotation", "revision", "set_sheet", "delete_sheet"]
const TYPE_NAMES := {"dim": "dimension", "surface": "surface_finish", "centermark": "center_mark"}

const HANDLERS := {"get_drawing": ["_get_drawing", "read"], "edit_drawing": ["_edit", "both"]}

var t: AiTools
var app: Node


func _init(tools: AiTools) -> void:
	t = tools
	app = tools.app


func _draw() -> AiDrawing:
	return t.modules[4]


func _target() -> Object:
	return app.asm_mode.asm if t.in_assembly() else app.doc


# ---------------------------------------------------------------- okuma

func _get_drawing(a: Dictionary) -> Dictionary:
	var list: Array = _target().drawings
	if list.is_empty():
		return AiTools.ok({"sheets": [], "note": "There is no drawing yet. Use create_drawing, or edit_drawing with new_sheet."})
	var n := t.integer(a, "sheet", 1, list.size(), 1)
	if not t.errs.is_empty():
		return t.bad_args()
	var names: Array = []
	for i in list.size():
		names.append({"sheet": i + 1, "name": str(list[i].get("name", "")), "views": (list[i]["views"] as Array).size(), "annotations": (list[i]["anns"] as Array).size()})
	return AiTools.ok({"sheets": names, "shown_sheet": _info(list[n - 1], n)})


func _info(sh: Dictionary, n: int) -> Dictionary:
	var size := Drawing.sheet_size(sh)
	var title := {}
	for k in TITLES:
		if str(sh["title"].get(TITLES[k], "")) != "":
			title[k] = str(sh["title"][TITLES[k]])
	var d := {"sheet": n, "name": str(sh.get("name", "")), "size": str(sh["size"]), "width": AiTools.r(size.x), "height": AiTools.r(size.y),
		"portrait": bool(sh.get("portrait", false)), "standard": str(sh.get("std", "ISO")), "projection": str(sh.get("proj", "first")),
		"scale": AiTools.r(float(sh.get("scale", 1.0))), "parts_list": bool(sh.get("bom", false)), "title_block": title, "views": [], "annotations": [],
		"revisions": (sh.get("revs", []) as Array).map(func(r: Dictionary) -> Dictionary:
			return {"revision": str(r.get("rev", "")), "description": str(r.get("desc", "")), "date": str(r.get("date", "")), "by": str(r.get("by", ""))}),
		"note": "position is in mm on the sheet, from the bottom left corner. For a view it is the middle of the view."}
	for v in sh["views"]:
		d["views"].append(view_info(sh, v))
	for an in (sh["anns"] as Array).slice(0, 200):
		d["annotations"].append(_ann_info(sh, an))
	return d


func view_info(sh: Dictionary, v: Dictionary) -> Dictionary:
	var c := _center(sh, v)
	var d := {"id": int(v["id"]), "type": str(v["type"]), "position": [AiTools.r(c.x), AiTools.r(c.y)], "scale": AiTools.r(Drawing.view_scale(sh, v)),
		"hidden_lines": "removed" if str(v.get("hidden", "")) == "removed" else "visible", "tangent_edges": str(v.get("tangent", "show"))}
	if v.has("orient"):
		d["orientation"] = str(v["orient"])
	if v.has("side"):
		d["side"] = str(v["side"])
	if v.has("parent"):
		d["parent_id"] = int(v["parent"])
	if v.has("section"):
		d["label"] = str(v["section"].get("label", ""))
	if v.has("detail"):
		d.merge({"label": str(v["detail"].get("label", "")), "factor": AiTools.r(float(v["detail"]["factor"]))})
	if not (v.get("breaks", []) as Array).is_empty():
		d["breaks"] = (v["breaks"] as Array).size()
	return d


func _ann_info(sh: Dictionary, an: Dictionary) -> Dictionary:
	var type := str(an["type"])
	var d := {"id": int(an["id"]), "type": TYPE_NAMES.get(type, type)}
	if an.has("view"):
		d["view_id"] = int(an["view"])
	if an.has("pos"):
		d["position"] = [AiTools.r(float(an["pos"][0])), AiTools.r(float(an["pos"][1]))]
	match type:
		"dim":
			d.merge({"kind": str({"h": "horizontal", "v": "vertical", "a": "aligned", "dia": "diameter", "rad": "radius", "ang": "angle"}.get(str(an.get("kind", "")), "")),
				"value": AiTools.r(DrawingRender.dim_value(_target(), sh, an))})
			if str(an.get("text", "")) != "":
				d["text"] = str(an["text"])
			if str(an.get("tol", {}).get("type", "none")) != "none":
				d["tolerance"] = str(TOLERANCES.find_key(str(an["tol"]["type"])))
		"note":
			d["text"] = str(an.get("text", ""))
		"balloon":
			d["text"] = str(an.get("num", ""))
		"surface":
			d.merge({"ra": str(an.get("ra", "")), "process": str(PROCESSES.find_key(str(an.get("mode", "any"))))})
		"gdt":
			d.merge({"characteristic": str(an.get("sym", "")), "tolerance_value": str(an.get("tol", "")), "datums": an.get("datums", [])})
		"datum":
			d["label"] = str(an.get("label", ""))
		"weld":
			d.merge({"weld_type": str(an.get("kind", "")), "weld_size": str(an.get("size", "")), "side": str(an.get("side", ""))})
	return d


## Görünüşün sayfadaki ortası
func _center(sh: Dictionary, v: Dictionary) -> Vector2:
	var p := Drawing.v2(v["pos"])
	if str(v["type"]) == "detail":
		return p
	return p + Drawing.box_rect(Drawing.view_axes(sh, v), app._dw_aabb() if app.mode == "drawing" else _aabb()).get_center() * Drawing.view_scale(sh, v)


func _aabb() -> AABB:
	if t.in_assembly():
		return app.asm_mode.view.world_aabb(app.asm_mode.asm, app.asm_mode.parts)
	return app.viewport.model.aabb


func _place(sh: Dictionary, v: Dictionary, c: Vector2) -> void:
	var off := Vector2.ZERO
	if str(v["type"]) != "detail":
		off = Drawing.box_rect(Drawing.view_axes(sh, v), app._dw_aabb()).get_center() * Drawing.view_scale(sh, v)
	v["pos"] = Drawing.a2(c - off)


# ---------------------------------------------------------------- düzenleme

func _edit(a: Dictionary) -> Dictionary:
	var why := t.brep_problem()
	if why != "":
		return AiTools.fail(why)
	var target := _target()
	if t.in_assembly() and target.comps.is_empty() or not t.in_assembly() and app.viewport.model.is_empty():
		return AiTools.fail("There is nothing to draw yet.")
	var fresh := t.boolean(a, "new_sheet", false)
	var count: int = target.drawings.size()
	if not fresh and count == 0:
		return AiTools.fail("There is no drawing yet. Use create_drawing, or set new_sheet to true.")
	var index := count if fresh else t.integer(a, "sheet", 1, count, 1) - 1
	var acts: Variant = a.get("actions", [])
	if not (acts is Array) or (acts as Array).size() > 60 or (acts as Array).any(func(x: Variant) -> bool: return not (x is Dictionary)):
		return AiTools.fail("'actions' must be a list of up to 60 objects.")
	if (acts as Array).is_empty() and not fresh and a.get("save_as") == null:
		return AiTools.fail("Give actions, save_as or new_sheet.")
	var out := {}
	var fmt := t.choice(a, "format", AiDrawing.FORMATS.keys(), "pdf")
	if a.get("save_as") != null:
		var file := t.file_arg(a, fmt, "save_as")
		var overwrite := t.boolean(a, "overwrite", false)
		if t.errs.is_empty():
			out = t.output_file(file, overwrite)
			if out.has("error"):
				return AiTools.fail(out["error"])
	if not t.errs.is_empty():
		return t.bad_args()
	var was_dirty: bool = target.dirty
	var changes := fresh or not (acts as Array).is_empty()
	target.checkpoint()
	if fresh:
		var made_sh := Drawing.new_sheet("Sayfa%d" % (count + 1), "A3", "ISO")
		made_sh["bom"] = t.in_assembly()
		target.drawings.append(made_sh)
	app._show_toolbar(3)
	if app.mode != "drawing":
		return await _cancel(target, out, was_dirty, "The drawing screen could not be opened.")
	app._dw_index = index
	app._dw_sel = {}
	var sh: Dictionary = target.drawings[index]
	if not await _draw()._views():
		return await _cancel(target, out, was_dirty, "The views could not be calculated in time.")
	var results: Array = []
	for i in (acts as Array).size():
		var res := {}
		t.errs = PackedStringArray()
		var msg: String = await _action(sh, index, acts[i], res)
		if msg == "" and not t.errs.is_empty():
			msg = " ".join(t.errs)
		if msg != "":
			return await _cancel(target, out, was_dirty, "actions[%d]: %s Nothing was changed." % [i, msg])
		results.append({"do": acts[i]["do"]}.merged(res))
		if str(acts[i]["do"]) == "delete_sheet":
			if i < (acts as Array).size() - 1 or out.has("path"):
				return await _cancel(target, out, was_dirty, "delete_sheet must be the last action, without save_as. Nothing was changed.")
			app._dw_geo.clear()
			app._dw_keys.clear()
			app._dw_index = 0
			app._dw_commit()
			app._dw_after_doc_change()
			app._refresh_panel()
			return AiTools.ok({"status": "done", "actions": results, "sheets_left": target.drawings.size()})
	if not await _draw()._views():
		return await _cancel(target, out, was_dirty, "The views could not be calculated in time.")
	for v in sh["views"]:
		var g: Dictionary = (app._dw_geo.get(index, {}) as Dictionary).get(int(v["id"]), {})
		if str(g.get("error", "")) != "":
			return await _cancel(target, out, was_dirty, "View %d could not be calculated: %s" % [int(v["id"]), str(g["error"])])
	if changes:
		app._dw_commit()
	else:
		target.drop_checkpoint()
	app._dw_render()
	app._refresh_panel()
	var d := {"status": "done", "sheet": index + 1, "actions": results}
	if out.has("path"):
		var err: Error = app._dw_export(str(AiDrawing.FORMATS[fmt]), str(out["path"]))
		var file_res := t.written(out) if err == OK else {}
		if file_res.is_empty():
			AiTools.restore(out)
			return AiTools.ok(d.merged({"warning": "The drawing was changed, but the file could not be written."}))
		d.merge(file_res)
	d["note"] = "Use screenshot with view current to check the sheet, and save the part or assembly to keep it."
	return AiTools.ok(d)


func _cancel(target: Object, out: Dictionary, was_dirty: bool, msg: String) -> Dictionary:
	var asm := t.in_assembly()
	target.undo()
	target._redo.pop_back()
	target.dirty = was_dirty
	app._update_title()
	app._dw_index = 0
	app._dw_geo.clear()
	app._dw_keys.clear()
	app._show_toolbar(4 if asm else 0)
	if out.has("path") and not FileAccess.file_exists(str(out["path"])):
		AiTools.restore(out)
	await t.settle()
	return AiTools.fail(msg)


func _view(sh: Dictionary, act: Dictionary, key := "view_id") -> Dictionary:
	var id := t.integer(act, key, 1, 1000000000)
	var v := Drawing.find_view(sh, id)
	if v.is_empty() and t.errs.is_empty():
		t.errs.append("There is no view with id %d (see get_drawing)." % id)
	return v


## Model noktasının görünüş düzlemindeki yeri
func _vp(sh: Dictionary, v: Dictionary, act: Dictionary, key: String) -> Vector2:
	var p := t.point(act, key)
	return Drawing.project(Drawing.view_axes(sh, v), p) if t.errs.is_empty() else Vector2.ZERO


func _pos(sh: Dictionary, act: Dictionary, def: Vector2, key := "position") -> Vector2:
	if act.get(key) == null:
		return def
	var v: Variant = AiTools.vec2(act[key])
	var size := Drawing.sheet_size(sh)
	if v == null or not Rect2(Vector2.ZERO, size).has_point(v):
		t.errs.append("'%s' must be [x, y] on the sheet (%s x %s mm)." % [key, str(AiTools.r(size.x)), str(AiTools.r(size.y))])
		return def
	return v


func _bbox(v: Dictionary) -> Rect2:
	return app._dw_bboxes.get(int(v["id"]), Rect2(Drawing.v2(v["pos"]), Vector2.ONE))


func _add_view(sh: Dictionary, v: Dictionary, res: Dictionary) -> void:
	v["id"] = Drawing.next_id(sh)
	sh["views"].append(v)
	res["view_id"] = int(v["id"])


func _add_ann(sh: Dictionary, an: Dictionary, res: Dictionary) -> void:
	an["id"] = Drawing.next_id(sh)
	sh["anns"].append(an)
	res["annotation_id"] = int(an["id"])


## Dönüş: hata metni ya da "" (parametre hataları t.errs'te)
func _action(sh: Dictionary, index: int, act: Dictionary, res: Dictionary) -> String:
	var kind := t.choice(act, "do", ACTIONS)
	if not t.errs.is_empty():
		return ""
	var n_views: int = (sh["views"] as Array).size()
	if kind in ["standard_views", "add_view", "add_projected", "add_section", "add_detail", "add_auxiliary"] and n_views >= 40:
		return "this sheet already has 40 views."
	if (sh["anns"] as Array).size() >= 500:
		return "this sheet already has 500 annotations."
	match kind:
		"standard_views":
			app._dw_std_views(sh)
			res["view_ids"] = (sh["views"] as Array).slice(n_views).map(func(v: Dictionary) -> int: return int(v["id"]))
		"add_view":
			var v := {"type": "model", "orient": t.choice(act, "orientation", VIEWS), "pos": [0.0, 0.0], "tangent": "show"}
			v["hidden"] = "removed" if str(v["orient"]) in ["iso", "dimetric"] else "visible_hidden"
			_view_style(sh, v, act)
			if t.errs.is_empty():
				var box := Drawing.box_rect(Drawing.view_axes(sh, v), app._dw_aabb())
				var ss := Drawing.sheet_size(sh)
				var size := box.size * Drawing.view_scale(sh, v) + Vector2(6, 10)
				_place(sh, v, _pos(sh, act, app._dw_free_center(sh, size, ss * 0.5, [])))
				if t.errs.is_empty():
					_add_view(sh, v, res)
		"add_projected":
			var par := _view(sh, act)
			var side := t.choice(act, "side", ["right", "left", "up", "down"])
			if not t.errs.is_empty():
				return ""
			if not str(par["type"]) in ["model", "projected"]:
				return "projected views need a model view or another projected view."
			var pa := Drawing.view_axes(sh, par)
			var ax := Drawing.projected_axes(pa["dir"], pa["x"], side, str(sh.get("proj", "first")))
			var v2 := {"type": "projected", "parent": int(par["id"]), "side": side, "dir": Drawing.a3(ax["dir"]), "x": Drawing.a3(ax["x"]),
				"pos": par["pos"], "hidden": str(par.get("hidden", "visible_hidden")), "tangent": "show"}
			if float(par.get("scale", 0.0)) > 0.0:
				v2["scale"] = float(par["scale"])
			var bb := _bbox(par)
			var sz := Drawing.box_rect(ax, app._dw_aabb()).size * Drawing.view_scale(sh, v2)
			var c: Vector2 = bb.get_center() + {"right": Vector2(bb.size.x + sz.x, 0), "left": -Vector2(bb.size.x + sz.x, 0),
				"up": Vector2(0, bb.size.y + sz.y), "down": -Vector2(0, bb.size.y + sz.y)}[side] * 0.5
			c += {"right": Vector2(15, 0), "left": Vector2(-15, 0), "up": Vector2(0, 15), "down": Vector2(0, -15)}[side]
			_place(sh, v2, _pos(sh, act, c))
			v2["pos"][1 if side in ["right", "left"] else 0] = par["pos"][1 if side in ["right", "left"] else 0]      # ebeveynle hizalı
			if t.errs.is_empty():
				_add_view(sh, v2, res)
		"add_section", "add_auxiliary":
			var par2 := _view(sh, act)
			if not t.errs.is_empty():
				return ""
			if str(par2["type"]) == "detail":
				return "this cannot be made from a detail view."
			var p1 := _vp(sh, par2, act, "from")
			var p2 := _vp(sh, par2, act, "to")
			var flip := t.boolean(act, "flip", false)
			if t.errs.is_empty() and p1.distance_to(p2) < 0.001:
				return "'from' and 'to' are the same point in this view."
			if not t.errs.is_empty():
				return ""
			var pa2 := Drawing.view_axes(sh, par2)
			var v3 := {"parent": int(par2["id"]), "hidden": "removed", "tangent": "show"}
			var look := Vector2.DOWN
			var axes := {}
			if kind == "add_section":
				axes = Drawing.section_def(pa2, p1, p2, flip)
				var l := -Drawing.project(pa2, axes["n"])
				look = l.normalized() if l.length() > 1e-9 else Vector2.DOWN
				v3.merge({"type": "section", "section": {"a": Drawing.a2(p1), "b": Drawing.a2(p2), "o": Drawing.a3(axes["o"]), "n": Drawing.a3(axes["n"]),
					"label": Drawing.next_letter(sh), "flip": flip}})
				res["label"] = v3["section"]["label"]
			else:
				axes = Drawing.aux_axes(pa2, p1, p2, flip)
				look = axes["n2"]
				v3.merge({"type": "aux", "label": Drawing.next_letter(sh), "aux": {"a": Drawing.a2(p1), "b": Drawing.a2(p2), "n2": Drawing.a2(look)}})
			v3.merge({"dir": Drawing.a3(axes["dir"]), "x": Drawing.a3(axes["x"])})
			v3["pos"] = Drawing.a2(app._dw_place_view(sh, axes, Drawing.view_scale(sh, v3), _bbox(par2), look))
			if act.get("position") != null:
				_place(sh, v3, _pos(sh, act, Vector2.ZERO))
			if t.errs.is_empty():
				_add_view(sh, v3, res)
		"add_detail":
			var par3 := _view(sh, act)
			var rad := t.num(act, "radius", 0.001, AiTools.MAX_COORD)
			var factor := t.num(act, "factor", 0.1, 100.0, 2.0)
			if not t.errs.is_empty():
				return ""
			if str(par3["type"]) == "detail":
				return "a detail of a detail view is not possible."
			var dc := _vp(sh, par3, act, "center")
			var bb3 := _bbox(par3)
			var rr := rad * Drawing.view_scale(sh, par3) * factor
			var dsz := Vector2(rr, rr) * 2.0 + Vector2(6, 12)
			var at: Vector2 = app._dw_free_center(sh, dsz, Vector2(bb3.end.x + dsz.x * 0.5 + 15.0, bb3.get_center().y), [Vector2.RIGHT, Vector2.DOWN, Vector2.UP, Vector2.LEFT])
			at = _pos(sh, act, at)
			if t.errs.is_empty():
				var lab := Drawing.next_letter(sh)
				res["label"] = lab
				_add_view(sh, {"type": "detail", "parent": int(par3["id"]), "pos": Drawing.a2(at), "hidden": str(par3.get("hidden", "visible_hidden")),
					"tangent": "show", "detail": {"c": Drawing.a2(dc), "r": rad, "factor": factor, "label": lab}}, res)
		"add_break":
			var vb := _view(sh, act)
			var along := t.choice(act, "direction", ["horizontal", "vertical"])
			var b1 := _vp(sh, vb, act, "from") if not vb.is_empty() else Vector2.ZERO
			var b2 := _vp(sh, vb, act, "to") if not vb.is_empty() else Vector2.ZERO
			if not t.errs.is_empty():
				return ""
			var k := 0 if along == "horizontal" else 1
			if absf(b1[k] - b2[k]) < 0.001:
				return "'from' and 'to' are at the same place in this direction."
			var brs: Array = vb.get("breaks", [])
			brs.append({"axis": "x" if k == 0 else "y", "a": minf(b1[k], b2[k]), "b": maxf(b1[k], b2[k])})
			vb["breaks"] = brs
		"clear_breaks":
			var vc := _view(sh, act)
			if t.errs.is_empty():
				vc["breaks"] = []
		"set_view":
			var vs := _view(sh, act)
			if not t.errs.is_empty():
				return ""
			return _set_view(sh, vs, act)
		"delete":
			return _delete(sh, t.integer(act, "id", 1, 1000000000))
		"auto_dimensions":
			var sum := {"dimensions": 0, "overall": [], "hole_diameters": []}
			_draw()._auto_dimensions(sh, index, sum, await _draw()._exact_box())
			res.merge(sum)
		"model_dimensions":
			res["dimensions"] = app._dw_import_model_dims(sh)
		"auto_balloons":
			res["balloons"] = app._dw_auto_balloons(sh)
		"set_annotation":
			var an := Drawing.find_ann(sh, t.integer(act, "id", 1, 1000000000))
			if an.is_empty():
				return "there is no annotation with this id (see get_drawing)."
			_fields(sh, an, act, false)
		"revision":
			return _revision(sh, act)
		"set_sheet":
			return _set_sheet(sh, act)
		"delete_sheet":
			if _target().drawings.size() < 2:
				return "this is the only sheet."
			_target().drawings.remove_at(index)
			return ""
		_:
			return _annotate(sh, index, kind, act, res)
	if t.errs.is_empty():
		if kind.begins_with("add_") or kind in ["standard_views", "clear_breaks"]:
			if not await _draw()._views():      # sonraki işlemler bu görünüşün yerini bilsin
				return "the view could not be calculated in time."
		else:
			app._dw_render()
	return ""


func _view_style(sh: Dictionary, v: Dictionary, act: Dictionary) -> void:
	if act.get("scale") != null:
		v["scale"] = t.num(act, "scale", 0.001, 1000.0)
	if act.get("hidden_lines") != null:
		v["hidden"] = "removed" if t.choice(act, "hidden_lines", ["visible", "removed"]) == "removed" else "visible_hidden"
	if act.get("tangent_edges") != null:
		v["tangent"] = t.choice(act, "tangent_edges", ["show", "hide"])


func _set_view(sh: Dictionary, v: Dictionary, act: Dictionary) -> String:
	var old := _center(sh, v)
	_view_style(sh, v, act)
	if act.get("orientation") != null:
		if str(v["type"]) != "model":
			return "only model views have an orientation."
		v["orient"] = t.choice(act, "orientation", VIEWS)
	if act.get("factor") != null:
		if str(v["type"]) != "detail":
			return "only detail views have a factor."
		v["detail"]["factor"] = t.num(act, "factor", 0.1, 100.0)
	if act.get("flip") != null:
		var par := Drawing.find_view(sh, int(v.get("parent", -1)))
		if str(v["type"]) != "section" or par.is_empty():
			return "only section views can be flipped."
		var sec: Dictionary = v["section"]
		var fl := t.boolean(act, "flip")
		var sd := Drawing.section_def(Drawing.view_axes(sh, par), Drawing.v2(sec["a"]), Drawing.v2(sec["b"]), fl)
		sec.merge({"flip": fl, "o": Drawing.a3(sd["o"]), "n": Drawing.a3(sd["n"])}, true)
		v.merge({"dir": Drawing.a3(sd["dir"]), "x": Drawing.a3(sd["x"])}, true)
	if act.get("label") != null:
		if not v.has("section") and not v.has("detail"):
			return "only section and detail views have a label."
		v["section" if v.has("section") else "detail"]["label"] = t.text(act, "label", 5)
	var before := Drawing.v2(v["pos"])
	_place(sh, v, _pos(sh, act, old))
	if str(v["type"]) == "projected" and act.get("position") != null:
		var par2 := Drawing.find_view(sh, int(v["parent"]))
		if not par2.is_empty():
			var k := 1 if str(v["side"]) in ["right", "left"] else 0
			v["pos"][k] = par2["pos"][k]
	if act.get("position") != null:
		_follow(sh, v, Drawing.v2(v["pos"]) - before)
	return ""


## İzdüşüm görünüşleri, taşınan ebeveynleriyle hizalı kalır
func _follow(sh: Dictionary, par: Dictionary, delta: Vector2) -> void:
	for v in sh["views"]:
		if str(v.get("type", "")) == "projected" and int(v.get("parent", -1)) == int(par["id"]):
			var d := Vector2(0, delta.y) if str(v["side"]) in ["right", "left"] else Vector2(delta.x, 0)
			v["pos"] = Drawing.a2(Drawing.v2(v["pos"]) + d)
			_follow(sh, v, d)


func _delete(sh: Dictionary, id: int) -> String:
	if not Drawing.find_ann(sh, id).is_empty():
		sh["anns"] = (sh["anns"] as Array).filter(func(x: Dictionary) -> bool: return int(x["id"]) != id)
		return ""
	if Drawing.find_view(sh, id).is_empty():
		return "there is no view or annotation with this id (see get_drawing)."
	var gone := {id: true}
	var changed := true
	while changed:
		changed = false
		for v in sh["views"]:
			if gone.has(int(v.get("parent", -1))) and not gone.has(int(v["id"])):
				gone[int(v["id"])] = true
				changed = true
	sh["views"] = (sh["views"] as Array).filter(func(v: Dictionary) -> bool: return not gone.has(int(v["id"])))
	sh["anns"] = (sh["anns"] as Array).filter(func(x: Dictionary) -> bool: return not gone.has(int(x.get("view", -1))))
	return ""


func _revision(sh: Dictionary, act: Dictionary) -> String:
	var revs: Array = sh.get("revs", [])
	if revs.size() >= 20:
		return "this sheet already has 20 revisions."
	var letters := "ABCDEFGHJKLMNPRSTUVWXYZ"
	var row := {"rev": t.text(act, "label", 5) if act.get("label") != null else letters[revs.size() % letters.length()], "desc": t.text(act, "text", 80),
		"date": t.text(act, "date", 20) if act.get("date") != null else Time.get_date_string_from_system(),
		"by": t.text(act, "by", 40) if act.get("by") != null else ""}
	if t.errs.is_empty():
		revs.append(row)
		sh["revs"] = revs
		sh["title"]["rev"] = row["rev"]
	return ""


func _set_sheet(sh: Dictionary, act: Dictionary) -> String:
	if act.get("name") != null:
		sh["name"] = t.text(act, "name", 40)
	if act.get("size") != null:
		sh["size"] = t.choice(act, "size", Drawing.SIZE_ORDER)
	if act.get("standard") != null:
		sh["std"] = t.choice(act, "standard", ["ISO", "ANSI"])
	if act.get("scale") != null:
		sh["scale"] = t.num(act, "scale", 0.001, 1000.0)
	if act.get("portrait") != null:
		sh["portrait"] = t.boolean(act, "portrait")
	if act.get("parts_list") != null:
		sh["bom"] = t.boolean(act, "parts_list")
	if act.get("projection") != null:
		sh["proj"] = t.choice(act, "projection", ["first", "third"])
		for v in sh["views"]:
			var par := Drawing.find_view(sh, int(v.get("parent", -1)))
			if str(v.get("type", "")) == "projected" and not par.is_empty():
				var pa := Drawing.view_axes(sh, par)
				var ax := Drawing.projected_axes(pa["dir"], pa["x"], str(v.get("side", "right")), str(sh["proj"]))
				v.merge({"dir": Drawing.a3(ax["dir"]), "x": Drawing.a3(ax["x"])}, true)
	for k in TITLES:
		if act.get(k) != null:
			sh["title"][TITLES[k]] = "" if str(act[k]) == "" else t.text(act, k, 60)
	return ""


# ---------------------------------------------------------------- açıklamalar

func _annotate(sh: Dictionary, index: int, kind: String, act: Dictionary, res: Dictionary) -> String:
	var needs_view: bool = kind in ["dimension", "center_marks", "centerline"] or act.get("target") != null
	var v := _view(sh, act) if needs_view else {}
	if not t.errs.is_empty():
		return ""
	match kind:
		"dimension":
			var why := _dimension(sh, v, act, res)
			if why != "" or not t.errs.is_empty():
				return why
		"center_marks":
			if act.get("center") != null:
				var c := _vp(sh, v, act, "center")
				var r := t.num(act, "radius", 0.001, AiTools.MAX_COORD)
				if t.errs.is_empty():
					_add_ann(sh, {"type": "centermark", "view": int(v["id"]), "c": Drawing.a2(c), "r": r}, res)
			else:
				var n := 0
				for cc in DrawingRender.view_geometry(sh, v, app._dw_geo.get(index, {})).get("circles", []):
					if bool(cc.get("full", true)) and n < 200:
						_add_ann(sh, {"type": "centermark", "view": int(v["id"]), "c": cc["c"], "r": cc["r"]}, {})
						n += 1
				res["center_marks"] = n
		"centerline":
			var a2 := _vp(sh, v, act, "from")
			var b2 := _vp(sh, v, act, "to")
			if t.errs.is_empty() and a2.distance_to(b2) < 0.001:
				return "'from' and 'to' are the same point in this view."
			if t.errs.is_empty():
				_add_ann(sh, {"type": "centerline", "view": int(v["id"]), "a": Drawing.a2(a2), "b": Drawing.a2(b2)}, res)
		_:
			var an := {"type": "surface" if kind == "surface_finish" else kind}
			_fields(sh, an, act, true)
			if t.errs.is_empty():
				_add_ann(sh, an, res)
	return ""


func _dimension(sh: Dictionary, v: Dictionary, act: Dictionary, res: Dictionary) -> String:
	var kind := t.choice(act, "kind", LINEAR.keys() + ["diameter", "radius", "angle"], "aligned")
	var s := Drawing.view_scale(sh, v)
	var an := {"type": "dim", "view": int(v["id"])}
	var off := Vector2.ZERO
	match kind:
		"diameter", "radius":
			var c := _vp(sh, v, act, "center")
			var r := t.num(act, "radius", 0.001, AiTools.MAX_COORD)
			an.merge({"kind": "dia" if kind == "diameter" else "rad", "c": Drawing.a2(c), "r": r})
			off = c + Vector2(1.0, 0.6).normalized() * (r + 12.0 / s)
		"angle":
			var ends: Array = []
			for key in ["line1", "line2"]:
				var raw: Variant = act.get(key)
				var pair: Array = []
				for q in (raw if raw is Array else []):
					var w: Variant = AiTools.vec3(q)
					if w != null:
						pair.append(Drawing.a2(Drawing.project(Drawing.view_axes(sh, v), w)))
				if pair.size() != 2 or Drawing.v2(pair[0]).distance_to(Drawing.v2(pair[1])) < 0.001:
					return "an angle needs line1 and line2, each with two different points [x, y, z]."
				ends.append(pair)
			an.merge({"kind": "ang", "l1": ends[0], "l2": ends[1]})
			off = (Drawing.v2(ends[0][0]) + Drawing.v2(ends[0][1]) + Drawing.v2(ends[1][0]) + Drawing.v2(ends[1][1])) * 0.25
		_:
			var a := _vp(sh, v, act, "from")
			var b := _vp(sh, v, act, "to")
			var k := str(LINEAR[kind])
			var span := a.distance_to(b) if k == "a" else (absf(a.x - b.x) if k == "h" else absf(a.y - b.y))
			if t.errs.is_empty() and span < 0.001:
				return "this dimension has no length in this view and direction."
			an.merge({"kind": k, "p1": Drawing.a2(a), "p2": Drawing.a2(b)})
			var box := Drawing.box_rect(Drawing.view_axes(sh, v), app._dw_aabb())
			off = (a + b) * 0.5 + (b - a).normalized().orthogonal() * 10.0 / s
			if k == "h":
				off = Vector2((a.x + b.x) * 0.5, box.end.y + 10.0 / s)
			elif k == "v":
				off = Vector2(box.end.x + 10.0 / s, (a.y + b.y) * 0.5)
	if act.get("position") != null:
		off = Drawing.sheet_to_view(sh, v, _pos(sh, act, Vector2.ZERO))
	an["off"] = Drawing.a2(off)
	_fields(sh, an, act, true)
	if t.errs.is_empty():
		_add_ann(sh, an, res)
	return ""


## Açıklamanın alanları. create: zorunlu alanlar da denetlenir ve varsayılanlar yazılır; değilse yalnız verilenler değişir.
func _fields(sh: Dictionary, an: Dictionary, act: Dictionary, create: bool) -> void:
	var type := str(an["type"])
	var has := func(k: String) -> bool: return act.get(k) != null
	if type in ["centermark", "centerline"]:
		t.errs.append("This annotation has nothing to change. Delete it and add it again.")
		return
	if type == "dim":
		if not create and has.call("position"):
			var v := Drawing.find_view(sh, int(an["view"]))
			an["off"] = Drawing.a2(Drawing.sheet_to_view(sh, v, _pos(sh, act, Vector2.ZERO)))
		if has.call("text"):
			an["text"] = "" if str(act["text"]) == "" else t.text(act, "text", 60)
		if has.call("reference"):
			an["ref"] = t.boolean(act, "reference")
		if not create and has.call("kind"):
			if not str(an["kind"]) in LINEAR.values():
				t.errs.append("The kind of this dimension cannot be changed.")
				return
			an["kind"] = LINEAR[t.choice(act, "kind", LINEAR.keys())]
		if has.call("tolerance"):
			var tol: Variant = act["tolerance"]
			if not (tol is Dictionary):
				t.errs.append("'tolerance' must be an object.")
				return
			var tt := t.choice(tol, "type", TOLERANCES.keys())
			var d := {"type": TOLERANCES[tt]}
			if tt in ["symmetric", "deviation", "limits"]:
				d["up"] = t.num(tol, "upper", -1000.0, 1000.0)
			if tt in ["deviation", "limits"]:
				# Çizimde alt sapma eksi yazılır
				d["lo"] = -t.num(tol, "lower", -1000.0, 1000.0)
			if tt == "fit":
				d["fit"] = t.text(tol, "fit", 10)
			an["tol"] = d
		return
	if create and not has.call("target") and type in ["gdt", "datum", "weld", "balloon"]:
		t.errs.append("'target' (a model point) and 'view_id' are required.")
		return
	if create or has.call("position"):
		if create and not has.call("position") and not has.call("target"):
			t.errs.append("'position', or 'target' (a model point) and 'view_id', is required.")
			return
		var base := Vector2.ZERO
		if has.call("target"):
			base = _sheet_target(sh, act)
		an["pos"] = Drawing.a2(_pos(sh, act, base + Vector2(15, 15)))
	if has.call("target"):
		an["leader" if type == "note" else "target"] = Drawing.a2(_sheet_target(sh, act))
	match type:
		"note":
			if create or has.call("text"):
				an["text"] = _lines(act)
			if create or has.call("height"):
				an["h"] = t.num(act, "height", 1.0, 50.0, 3.5)
		"balloon":
			if create or has.call("text"):
				var n := 1
				for x in sh["anns"]:
					n += int(str(x.get("type", "")) == "balloon")
				an["num"] = t.text(act, "text", 10) if has.call("text") else str(n)
		"surface":
			if create or has.call("ra"):
				an["ra"] = t.text(act, "ra", 10) if has.call("ra") else "1.6"
			if create or has.call("process"):
				an["mode"] = PROCESSES[t.choice(act, "process", PROCESSES.keys(), "machined")]
		"gdt":
			if create or has.call("characteristic"):
				an["sym"] = t.choice(act, "characteristic", DrawingRender.GDT_ORDER)
			if create or has.call("tolerance_value"):
				an["tol"] = t.text(act, "tolerance_value", 10)
			if create or has.call("diameter_zone"):
				an["dia"] = t.boolean(act, "diameter_zone", false)
			if create or has.call("modifier"):
				an["mod"] = {"none": "", "MMC": "M", "LMC": "L"}[t.choice(act, "modifier", ["none", "MMC", "LMC"], "none")]
			if create or has.call("datums"):
				var raw: Variant = act.get("datums", [])
				var list: Array = []
				for x in (raw if raw is Array else [null]):
					if not (x is String) or not RegEx.create_from_string("^[A-Z]{1,2}$").search(x):
						t.errs.append("'datums' must be a list of letters, for example [\"A\", \"B\"].")
						return
					list.append(x)
				an["datums"] = list.slice(0, 3)
		"datum":
			if create or has.call("label"):
				var used := 0
				for x in sh["anns"]:
					used += int(str(x.get("type", "")) == "datum")
				an["label"] = t.text(act, "label", 2).to_upper() if has.call("label") else "ABCDEFGH"[used % 8]
		"weld":
			if create or has.call("weld_type"):
				an["kind"] = t.choice(act, "weld_type", ["fillet", "groove"], "fillet")
			if create or has.call("weld_size"):
				an["size"] = t.text(act, "weld_size", 10) if has.call("weld_size") else "5"
			if create or has.call("weld_side"):
				an["side"] = t.choice(act, "weld_side", ["arrow", "other", "both"], "arrow")
			if create or has.call("all_around"):
				an["all_around"] = t.boolean(act, "all_around", false)
			if create or has.call("text"):
				an["note"] = t.text(act, "text", 60) if has.call("text") else ""


func _sheet_target(sh: Dictionary, act: Dictionary) -> Vector2:
	var v := _view(sh, act)
	if not t.errs.is_empty():
		return Vector2.ZERO
	return Drawing.view_to_sheet(sh, v, _vp(sh, v, act, "target"))


## Satır sonu içerebilen not metni
func _lines(act: Dictionary) -> String:
	var raw: Variant = act.get("text")
	if not (raw is String) or (raw as String).strip_edges() == "" or (raw as String).length() > 500:
		t.errs.append("'text' must be a text of 1 to 500 characters.")
		return ""
	var out := PackedStringArray()
	for line in (raw as String).replace("\r", "").split("\n"):
		for ch in line:
			if AiTools.hidden_char(ch.unicode_at(0)):
				t.errs.append("'text' must not contain control or invisible characters.")
				return ""
		out.append(line)
	return "\n".join(out)
