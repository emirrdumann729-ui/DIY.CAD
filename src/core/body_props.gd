class_name BodyProps
extends RefCounted
## Gövde adları ve malzemeleri (çok gövdeli parçalar; OpenCASCADE çekirdeği).
##
## doc.body_props: [{p: [x, y, z], name: yüz adı, label: gövde adı, material: malzeme}]
## Gövde, üzerindeki bir yüzün topolojik adıyla bulunur; aynı ad birden çok gövdede varsa (bölme, çoğaltma)
## kayıtlı noktaya en yakın gövde seçilir. Malzemesi olmayan gövde parçanın malzemesini kullanır.


static func count(model: ModelMesh) -> int:
	return (model.exact_mass.get("body_props", []) as Array).size()


## Parçanın kesin sınır kutusu (yay ve silindirlerde üçgen ağınki biraz küçük kalır)
static func exact_box(model: ModelMesh) -> AABB:
	var raw: Array = model.exact_mass.get("body_props", [])
	if raw.is_empty() or raw.size() != int(model.exact_mass.get("solids", 0)):
		return model.aabb
	var lo := ModelMesh._v3(raw[0]["min"])
	var hi := ModelMesh._v3(raw[0]["max"])
	for b in raw:
		lo = lo.min(ModelMesh._v3(b["min"]))
		hi = hi.max(ModelMesh._v3(b["max"]))
	return AABB(lo, hi - lo).merge(model.aabb)      # katıların yanında yüzey gövdeleri de olabilir


## Yüzün en büyük üçgeninin ortası (yüzün kesinlikle üzerinde)
static func face_point(model: ModelMesh, fid: int) -> Variant:
	var best := -1
	for ti in model.tri_count():
		if model.tri_face[ti] == fid and (best < 0 or model.areas[ti] > model.areas[best]):
			best = ti
	if best < 0:
		return null
	return (model.verts[model.tris[best * 3]] + model.verts[model.tris[best * 3 + 1]] + model.verts[model.tris[best * 3 + 2]]) / 3.0


## Çekirdek için gövde başvurusu {p, name} (boş: gövde yok). Adı başka gövdede de geçen yüz seçilmez.
static func ref_of(model: ModelMesh, body: int) -> Dictionary:
	var owners := {}      # yüz adı -> {gövde: true}
	var mine: Array = []
	for info in model.brep_faces:
		var n := str(info.get("name", ""))
		var b := int(info.get("body", -1))
		if not owners.has(n):
			owners[n] = {}
		owners[n][b] = true
		if b == body:
			mine.append(info)
	if mine.is_empty() or body < 0:
		return {}
	mine.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return float(x.get("area", 0.0)) > float(y.get("area", 0.0)))
	for info in mine:
		var n2 := str(info.get("name", ""))
		if n2 != "" and (owners[n2] as Dictionary).size() == 1:
			var p: Variant = face_point(model, int(info["id"]))
			if p != null:
				return {"p": [p.x, p.y, p.z], "name": n2}
	var q: Variant = face_point(model, int(mine[0]["id"]))
	return {} if q == null else {"p": [q.x, q.y, q.z], "name": ""}


## Başvurunun şu anki gövdesi (-1: bulunamadı)
static func find(model: ModelMesh, ref: Dictionary) -> int:
	var want := str(ref.get("name", ""))
	var p := ModelMesh._v3(ref.get("p", [0, 0, 0]))
	var faces := {}
	var bodies := {}
	for info in model.brep_faces:
		var b := int(info.get("body", -1))
		if b >= 0 and (want == "" or str(info.get("name", "")) == want):
			faces[int(info["id"])] = b
			bodies[b] = true
	if bodies.is_empty():
		return -1
	if bodies.size() == 1 and want != "":
		return bodies.keys()[0]
	var best := -1
	var bd := INF
	for ti in model.tri_count():
		if not faces.has(model.tri_face[ti]):
			continue
		for k in 3:
			var d := model.verts[model.tris[ti * 3 + k]].distance_squared_to(p)
			if d < bd:
				bd = d
				best = faces[model.tri_face[ti]]
	return best


## Gövde sırası -> doc.body_props sırası
static func resolve(doc: CadDocument, model: ModelMesh) -> Dictionary:
	var out := {}
	for i in doc.body_props.size():
		var b := find(model, doc.body_props[i])
		if b >= 0 and not out.has(b):
			out[b] = i
	return out


## Gövde listesi: [{index, label, material ("" = parçanınki), volume, area, center, min, max}]
static func list(doc: CadDocument, model: ModelMesh) -> Array:
	var out: Array = []
	var map := resolve(doc, model)
	var raw: Array = model.exact_mass.get("body_props", [])
	for i in raw.size():
		var b: Dictionary = raw[i]
		var pr: Dictionary = doc.body_props[map[i]] if map.has(i) else {}
		out.append({"index": i, "label": str(pr.get("label", "")), "material": str(pr.get("material", "")), "volume": float(b["volume"]),
			"area": float(b["area"]), "center": ModelMesh._v3(b["center"]), "min": ModelMesh._v3(b["min"]), "max": ModelMesh._v3(b["max"])})
	return out


## Gövdeye ad ve / veya malzeme verir (null: değişmez). Dönüş: başarılı mı. Belgeyi değiştirir, commit etmez.
static func set_props(doc: CadDocument, model: ModelMesh, body: int, label: Variant, material: Variant) -> bool:
	var map := resolve(doc, model)
	var idx: int = map.get(body, -1)
	if idx < 0:
		var ref := ref_of(model, body)
		if ref.is_empty():
			return false
		doc.body_props.append(ref.merged({"label": "", "material": ""}))
		idx = doc.body_props.size() - 1
	if label != null:
		doc.body_props[idx]["label"] = str(label)
	if material != null:
		doc.body_props[idx]["material"] = str(material)
	return true


static func has_materials(doc: CadDocument) -> bool:
	return doc.body_props.any(func(b: Dictionary) -> bool: return str(b.get("material", "")) != "")


## Parçanın kütle özellikleri; gövdelerin kendi malzemesi varsa gövde gövde toplanır
static func mass(doc: CadDocument, model: ModelMesh) -> Dictionary:
	var base := model.mass_properties(Materials.density_of(doc.material))
	var raw: Array = model.exact_mass.get("body_props", [])
	if raw.is_empty() or not has_materials(doc) or raw.size() != int(model.exact_mass.get("solids", 0)):
		return base
	var total := 0.0
	var c := [0.0, 0.0, 0.0]
	var ms: Array = []
	for b in list(doc, model):
		var m := float(b["volume"]) * Materials.density_of(str(b["material"]) if str(b["material"]) != "" else doc.material) / 1000.0
		ms.append(m)
		total += m
		for k in 3:
			c[k] += m * float(raw[b["index"]]["center"][k])
	if total <= 0.0:
		return base
	for k in 3:
		c[k] /= total
	var ten := [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
	for n in raw.size():
		var rb: Dictionary = raw[n]
		var rho := float(ms[n]) / maxf(float(rb["volume"]), 1e-12)
		var d: Array = []
		for k in 3:
			d.append(float(rb["center"][k]) - float(c[k]))
		var dd := float(d[0]) * float(d[0]) + float(d[1]) * float(d[1]) + float(d[2]) * float(d[2])
		for i in 3:
			for j in 3:
				# Paralel eksen teoremi
				ten[i][j] += float(rb["tensor"][i][j]) * rho + float(ms[n]) * ((dd if i == j else 0.0) - float(d[i]) * float(d[j]))
	base.merge({"mass": total, "center": Vector3(c[0], c[1], c[2]), "cx": c[0], "cy": c[1], "cz": c[2],
		"tensor": ten, "principal": ModelMesh.principal_moments(ten)}, true)
	return base


## Parça listesi için malzeme metni (gövdelerin malzemeleri farklıysa hepsi)
static func material_text(doc: CadDocument, model: ModelMesh) -> String:
	if not has_materials(doc):
		return doc.material
	var names := PackedStringArray()
	for b in list(doc, model):
		var m := str(b["material"]) if str(b["material"]) != "" else doc.material
		if m != "" and not names.has(m):
			names.append(m)
	return " + ".join(names)
