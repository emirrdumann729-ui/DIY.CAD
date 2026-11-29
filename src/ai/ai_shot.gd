class_name AiShot
extends RefCounted
## Yapay zekâ için ekran dışı görüntü: ayrı bir SubViewport'ta çizilir, kullanıcının görünümü değişmez.
## Kesit: düzlemin bir yanı atılır; içeriden görünen (arka) yüzler taramalı tek renkle çizildiği için katı kesilmiş gibi görünür.
##
## items: [{model: ModelMesh, xf: Transform3D, color: Color, only: {gövde: true} | {}, marked: {gövde: true} | {}}]
## opts: {basis: Basis, box: AABB, section: {o, n} (n yönündeki taraf kaldırılır), lines: [[a, b, renk]]}

const SIZE := Vector2i(1024, 768)
const MARK := Color(1.0, 0.55, 0.1)

const SOLID_CODE := """
shader_type spatial;
render_mode cull_disabled;
uniform vec4 base : source_color = vec4(0.7, 0.75, 0.8, 1.0);
uniform bool cut = false;
uniform vec3 plane_o;
uniform vec3 plane_n;
varying vec3 wp;
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	if (cut && dot(wp - plane_o, plane_n) > 0.0) {
		discard;
	}
	ROUGHNESS = 0.65;
	SPECULAR = 0.25;
	if (cut && !FRONT_FACING) {
		bool hatch = mod(FRAGCOORD.x + FRAGCOORD.y, 14.0) < 2.0;
		ALBEDO = vec3(0.0);
		SPECULAR = 0.0;
		EMISSION = hatch ? base.rgb * 0.25 : mix(base.rgb, vec3(1.0, 0.35, 0.25), 0.55);
	} else {
		ALBEDO = base.rgb;
		if (!FRONT_FACING) {
			NORMAL = -NORMAL;
		}
	}
}
"""

const LINE_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
uniform bool cut = false;
uniform vec3 plane_o;
uniform vec3 plane_n;
uniform float bias = 0.1;
varying vec3 wp;
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec4 v = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	v.z += bias;
	POSITION = PROJECTION_MATRIX * v;
}
void fragment() {
	if (cut && dot(wp - plane_o, plane_n) > 0.0) {
		discard;
	}
	ALBEDO = COLOR.rgb;
}
"""


## Azimut 0 = önden (+Z), 90 = sağdan (+X); yükseklik 90 = üstten
static func direction_basis(azimuth: float, elevation: float) -> Basis:
	var az := deg_to_rad(azimuth)
	var el := deg_to_rad(clampf(elevation, -90.0, 90.0))
	var x := Vector3(cos(az), 0.0, -sin(az))
	var z := Vector3(cos(el) * sin(az), sin(el), cos(el) * cos(az)).normalized()
	return Basis(x, z.cross(x).normalized(), z)


## Öğelerin (seçili gövdelerin) dünya koordinatındaki sınır kutusu
static func bounds(items: Array) -> AABB:
	var out := AABB()
	var first := true
	for it in items:
		var m: ModelMesh = it["model"]
		if m.is_empty():
			continue
		var only: Dictionary = it.get("only", {})
		var xf: Transform3D = it["xf"]
		if only.is_empty():
			var bb := xf * m.aabb
			out = bb if first else out.merge(bb)
			first = false
			continue
		for ti in m.tri_count():
			if not only.has(_body(m, ti)):
				continue
			for k in 3:
				var p := xf * m.verts[m.tris[ti * 3 + k]]
				if first:
					out = AABB(p, Vector3.ZERO)
					first = false
				else:
					out = out.expand(p)
	return out


static func _body(m: ModelMesh, tri: int) -> int:
	var fid := m.tri_face[tri] if tri < m.tri_face.size() else -1
	return int(m.brep_faces[fid].get("body", -1)) if fid >= 0 and fid < m.brep_faces.size() else -1


## Yalnız seçilen üçgenlerin gösterim dizileri
static func _subset(m: ModelMesh, arr: Array, keep: Callable) -> Array:
	var pos: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var nor: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var p2 := PackedVector3Array()
	var n2 := PackedVector3Array()
	for ti in m.tri_count():
		if keep.call(_body(m, ti)):
			for k in 3:
				p2.append(pos[ti * 3 + k])
				n2.append(nor[ti * 3 + k])
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = p2
	out[Mesh.ARRAY_NORMAL] = n2
	return out


static func _edges(m: ModelMesh, only: Dictionary, col: Color, lb: LineBuilder, xf: Transform3D) -> void:
	if only.is_empty() or m.brep_edges.is_empty():
		for i in range(0, m.feature_edges.size() - 1, 2):
			lb.line(xf * m.feature_edges[i], xf * m.feature_edges[i + 1], col)
		return
	for e in m.brep_edges:
		var hit := false
		for fid in e.get("f", []):
			if int(fid) < m.brep_faces.size() and only.has(int(m.brep_faces[int(fid)].get("body", -1))):
				hit = true
		if hit:
			var pts: PackedVector3Array = e["pts"]
			for i in pts.size() - 1:
				lb.line(xf * pts[i], xf * pts[i + 1], col)


static func _shader(code: String, section: Dictionary) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = code
	var mat := ShaderMaterial.new()
	mat.shader = sh
	if not section.is_empty():
		mat.set_shader_parameter("cut", true)
		mat.set_shader_parameter("plane_o", section["o"])
		mat.set_shader_parameter("plane_n", section["n"])
	return mat


static func _add_mesh(world: Node3D, arr: Array, color: Color, section: Dictionary, xf: Transform3D) -> void:
	var mesh := ModelMesh.mesh_from_arrays(arr)
	if mesh.get_surface_count() == 0:
		return
	# Kesitte arka yüzler (kesit yüzü gibi boyanır) stencil'e 1, ön yüzler 2 yazar: çizgiler 1 olan yere çizilmez
	var codes := [SOLID_CODE]
	if not section.is_empty():
		codes = [SOLID_CODE.replace("render_mode cull_disabled;", "render_mode cull_front;\nstencil_mode write, compare_always, 1;"),
			SOLID_CODE.replace("render_mode cull_disabled;", "render_mode cull_back;\nstencil_mode write, compare_always, 2;")]
	for code: String in codes:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.transform = xf
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := _shader(code, section)
		mat.set_shader_parameter("base", color)
		mi.material_override = mat
		world.add_child(mi)


## Görüntüyü çizer (ekransız çalışmada null). parent: sahne ağacındaki herhangi bir düğüm.
static func render(parent: Node, items: Array, opts: Dictionary) -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	var section: Dictionary = opts.get("section", {})
	var box: AABB = opts["box"]
	var basis: Basis = opts["basis"]
	var sv := SubViewport.new()
	sv.size = SIZE
	sv.own_world_3d = true
	sv.transparent_bg = true
	sv.msaa_3d = Viewport.MSAA_4X
	sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var world := Node3D.new()
	sv.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.55
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)

	# Kamera: kutu çerçeveye sığsın
	var c := box.get_center()
	var hx := 0.0
	var hy := 0.0
	for i in 8:
		var q := box.get_endpoint(i) - c
		hx = maxf(hx, absf(q.dot(basis.x)))
		hy = maxf(hy, absf(q.dot(basis.y)))
	var aspect := float(SIZE.x) / SIZE.y
	var view := maxf(maxf(hy, hx / aspect) * 2.0 * 1.15, 0.5)
	var reach := maxf(bounds(items).merge(box).size.length(), view) * 2.0 + 10.0
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = view
	cam.near = 0.05
	cam.far = reach * 2.0 + 1.0
	cam.transform = Transform3D(basis, c + basis.z * reach)
	world.add_child(cam)
	for l in [[0.85, Vector3(-28, -24, 0)], [0.25, Vector3(35, 150, 0)]]:
		var light := DirectionalLight3D.new()
		light.light_energy = l[0]
		light.rotation_degrees = l[1]
		cam.add_child(light)

	var lb := LineBuilder.new()
	var dark := Color(0.04, 0.04, 0.07)
	for it in items:
		var m: ModelMesh = it["model"]
		if m.is_empty():
			continue
		var only: Dictionary = it.get("only", {})
		var marked: Dictionary = it.get("marked", {})
		var xf: Transform3D = it["xf"]
		var arr := m.display_arrays()
		if only.is_empty() and marked.is_empty():
			_add_mesh(world, arr, it["color"], section, xf)
		else:
			var plain := func(b: int) -> bool: return (only.is_empty() or only.has(b)) and not marked.has(b)
			var hot := func(b: int) -> bool: return marked.has(b) and (only.is_empty() or only.has(b))
			_add_mesh(world, _subset(m, arr, plain), it["color"], section, xf)
			_add_mesh(world, _subset(m, arr, hot), MARK, section, xf)
		_edges(m, only, dark, lb, xf)
	if opts.has("colored"):      # analiz sonucu: köşe renkli ağ
		var cmi := MeshInstance3D.new()
		cmi.mesh = opts["colored"]
		var cmat := StandardMaterial3D.new()
		cmat.vertex_color_use_as_albedo = true
		cmat.vertex_color_is_srgb = true
		cmat.roughness = 0.9
		cmat.cull_mode = BaseMaterial3D.CULL_DISABLED
		cmi.material_override = cmat
		world.add_child(cmi)
	for ln in opts.get("lines", []):
		lb.line(ln[0], ln[1], ln[2])
	var line_mesh := ArrayMesh.new()
	lb.commit(line_mesh)
	var lmi := MeshInstance3D.new()
	lmi.mesh = line_mesh
	var line_code := LINE_CODE
	if not section.is_empty():      # saydam geçiş: katılardan sonra çizilir, stencil hazırdır
		line_code = LINE_CODE.replace("shadows_disabled;", "shadows_disabled, depth_draw_never;\nstencil_mode read, compare_not_equal, 1;") \
			.replace("ALBEDO = COLOR.rgb;", "ALBEDO = COLOR.rgb;\n\tALPHA = 1.0;")
	var lmat := _shader(line_code, section)
	lmat.set_shader_parameter("bias", view * 0.002)
	lmi.material_override = lmat
	world.add_child(lmi)

	parent.add_child(sv)
	cam.current = true
	for i in 2:
		await parent.get_tree().process_frame
	RenderingServer.force_draw()      # pencere küçültülmüşse de çizilsin
	RenderingServer.force_draw()
	var img := sv.get_texture().get_image()
	sv.queue_free()
	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGBA8)
	var out := Image.create(img.get_width(), img.get_height(), false, Image.FORMAT_RGBA8)
	for y in out.get_height():
		out.fill_rect(Rect2i(0, y, out.get_width(), 1), Color(0.98, 0.99, 1.0).lerp(Color(0.70, 0.77, 0.86), float(y) / out.get_height()))
	out.blend_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i.ZERO)
	out.convert(Image.FORMAT_RGB8)
	return out


## Gerçekçi görüntü (gökyüzü, gölge, yüzey, çıkartma). items: {model, xf, color, only, metal, rough}
## opts: {basis, box, preset, tex?, shadows, ground, ssr, glow, exposure, size, decals: [{tex, width, point, normal, up}]}
static func render_real(parent: Node, items: Array, opts: Dictionary) -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	var box: AABB = opts["box"]
	var basis: Basis = opts["basis"]
	var night: bool = str(opts["preset"]) == "night"
	var sv := SubViewport.new()
	sv.size = opts["size"]
	sv.own_world_3d = true
	sv.msaa_3d = Viewport.MSAA_4X
	sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var world := Node3D.new()
	sv.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = SpecialUI.sky_of(str(opts["preset"]), opts.get("tex"))
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.2 if night else 0.45
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = float(opts["exposure"])
	env.ssao_enabled = true
	env.ssr_enabled = bool(opts["ssr"])
	env.glow_enabled = bool(opts["glow"])
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var radius := maxf(box.size.length() * 0.5, 0.5)
	var cam := Camera3D.new()
	cam.fov = 30.0
	var dist := radius / sin(deg_to_rad(cam.fov * 0.5)) * 1.02
	cam.near = maxf(dist - radius * 1.5, dist * 0.01)
	cam.far = dist + radius * 20.0
	cam.transform = Transform3D(basis, box.get_center() + basis.z * dist)
	world.add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.transform.basis = Basis.looking_at(-Vector3(-0.6, 1.4, 1.0).normalized(), Vector3.UP)
	sun.light_energy = 0.3 if night else 1.8
	sun.shadow_enabled = bool(opts["shadows"])
	sun.directional_shadow_max_distance = dist + radius * 4.0
	sun.shadow_bias = 0.03
	world.add_child(sun)
	if bool(opts["ground"]):
		var gm := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2.ONE * radius * 16.0
		gm.mesh = pm
		gm.material_override = SpecialUI.shadow_catcher()
		gm.position = Vector3(box.get_center().x, box.position.y - radius * 0.0005, box.get_center().z)
		world.add_child(gm)
	for it in items:
		var m: ModelMesh = it["model"]
		if m.is_empty():
			continue
		var only: Dictionary = it.get("only", {})
		var arr := m.display_arrays() if only.is_empty() else _subset(m, m.display_arrays(), func(b: int) -> bool: return only.has(b))
		var mesh := ModelMesh.mesh_from_arrays(arr)
		if mesh.get_surface_count() == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.transform = it["xf"]
		var mat := StandardMaterial3D.new()
		mat.albedo_color = it["color"]
		mat.metallic = float(it.get("metal", 0.0))
		mat.roughness = float(it.get("rough", 0.5))
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mi.material_override = mat
		world.add_child(mi)
	for d in opts.get("decals", []):
		var tex: Texture2D = d["tex"]
		var dc := Decal.new()
		dc.texture_albedo = tex
		var wide := float(d["width"])
		dc.size = Vector3(wide, wide * 0.5, wide * float(tex.get_height()) / maxf(1.0, float(tex.get_width())))
		var y: Vector3 = d["normal"]
		var up: Vector3 = d["up"]
		var x := up.cross(y).normalized()
		dc.transform = Transform3D(Basis(x, y, x.cross(y)), d["point"])      # görüntünün üstü -Z yönündedir
		world.add_child(dc)
	parent.add_child(sv)
	cam.current = true
	for i in 4:      # gökyüzü yansımaları birkaç karede hazırlanır
		await parent.get_tree().process_frame
	RenderingServer.force_draw()
	RenderingServer.force_draw()
	var img := sv.get_texture().get_image()
	sv.queue_free()
	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGB8)
	return img
