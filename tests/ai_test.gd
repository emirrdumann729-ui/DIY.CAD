extends SceneTree
## Yapay zekâ bağlantısı testleri (pencere ve çekirdek gerektirmez): araç listesi, dosya adları, taslak şekilleri
## ve Claude / ChatGPT ayar dosyalarının düzenlenmesi. Gerçek ayar dosyalarına dokunmaz.
##   Godot_v4.7.1-stable_win64_console.exe --headless --path . --script res://tests/ai_test.gd
## Programla birlikte uçtan uca test: tests/mcp_test.py

var fails := 0
var passes := 0
const EXE := "C:\\Program Files\\Emir's CAD ğ\\diycad-mcp.exe"


func check(cond: bool, label: String) -> void:
	if cond:
		passes += 1
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	run_tools()
	run_names()
	run_json()
	run_toml()
	run_files()
	run_claude_data()
	run_texts()
	print("")
	print("YZ SONUÇ: %d başarılı, %d başarısız" % [passes, fails])
	quit(1 if fails > 0 else 0)


class FakeApp:
	extends Node
	var doc := CadDocument.new()


func run_tools() -> void:
	print("== Araç listesi")
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://mcp/tools.json")))
	var tools: Array = d["tools"]
	var t := AiTools.new(null)
	var code := t.handlers()
	var names: Array = []
	var by := {}
	var shape_ok := true
	var ro_ok := true
	for x in tools:
		names.append(x["name"])
		by[x["name"]] = x["inputSchema"]["properties"]
		var sc: Dictionary = x["inputSchema"]
		shape_ok = shape_ok and sc["type"] == "object" and sc["additionalProperties"] == false and str(x["description"]).length() > 15 and str(x["title"]) != ""
		for r in sc.get("required", []):
			shape_ok = shape_ok and (sc["properties"] as Dictionary).has(r)
		ro_ok = ro_ok and code.has(x["name"]) and bool(x["annotations"]["readOnlyHint"]) == (code[x["name"]][2] == "read")
		# Uygulamalar salt okunur komutları sormadan çalıştırabilir: bunlar dosya yazamaz
		ro_ok = ro_ok and not (bool(x["annotations"]["readOnlyHint"]) and ((sc["properties"] as Dictionary).has("save_as") or (sc["properties"] as Dictionary).has("overwrite")))
	var handlers: Array = code.keys()
	names.sort()
	handlers.sort()
	check(names == handlers and names.size() == 80, "tools.json ve koddaki komutlar aynı (%d araç)" % names.size())
	check(shape_ok and ro_ok, "şemalar ve salt okunur işaretleri koddaki kapsamlarla tutarlı")
	var missing := handlers.filter(func(k: String) -> bool: return not (code[k][0] as Object).has_method(code[k][1]) or not code[k][2] in ["read", "part", "asm", "both", "switch"])
	check(missing.is_empty(), "her aracın işlevi ve geçerli kapsamı var %s" % str(missing))
	var total := 0
	for m in t.modules:
		total += (m.HANDLERS as Dictionary).size()
	check(total == handlers.size(), "aynı komut iki yerde tanımlı değil")
	var risky := names.filter(func(n: String) -> bool: return n.contains("macro") or n.contains("run") or n.contains("command") or n.contains("exec") or n.contains("script"))
	check(risky.is_empty(), "kod / makro / komut çalıştıran araç yok")
	check(_same(by["export_part"]["format"]["enum"], AiCheck.EXPORTS.keys()) and AiCheck.EXPORTS.values().all(func(id: String) -> bool: return not ExportFormats.by_id(id).is_empty()), "dışa aktarma formatları gerçek")
	check(_same(by["add_mate"]["type"]["enum"], AiAssembly.NEEDS.keys()) and _same(AiAssembly.NEEDS.keys(), CadAssembly.MATE_TYPES.keys()), "eşleştirme türleri programdakilerle aynı")
	check(AiAssembly.NEEDS.keys().all(func(k: String) -> bool: return str(AiAssembly.NEEDS[k]).length() == int(CadAssembly.MATE_TYPES[k][1])), "eşleştirmelerin başvuru sayıları aynı")
	check(_same(by["add_joint"]["type"]["enum"], AiAssembly.JOINT_TYPES) and _same(by["add_mate"]["refs"]["items"]["properties"]["datum"]["enum"], MateGeom.ORIGIN_REFS.keys()), "mafsal türleri ve ana düzlemler")
	# Yazılabilen her biçim bir komutla üretilebilmeli (yerel dosyalar save_*, çizimler edit_drawing ile)
	var covered := AiCheck.EXPORTS.values() + ["dcad", "dasm", "dw_pdf", "dw_dxf", "dw_svg", "dw_ai"]
	var left := ExportFormats.FORMATS.filter(func(f: Dictionary) -> bool: return str(f["need"]) != "none" and not str(f["id"]) in covered)
	check(left.is_empty(), "programın yazabildiği bütün biçimler kullanılabiliyor %s" % str(left.map(func(f: Dictionary) -> String: return f["id"])))
	var step: Dictionary = by["edit_sketch"]["steps"]["items"]["properties"]
	var act: Dictionary = by["edit_drawing"]["actions"]["items"]["properties"]
	check(_same(step["do"]["enum"], AiSketch.STEPS) and _same(act["do"]["enum"], AiSheets.ACTIONS), "taslak adımları ve çizim işlemleri koddakilerle aynı")
	check(_same(act["orientation"]["enum"], Drawing.ORIENTS.keys()) and _same(act["characteristic"]["enum"], DrawingRender.GDT_ORDER)
		and _same(act["size"]["enum"], Drawing.SIZE_ORDER) and _same(act["process"]["enum"], AiSheets.PROCESSES.keys())
		and _same(act["tolerance"]["properties"]["type"]["enum"], AiSheets.TOLERANCES.keys()), "görünüş, tolerans ve sayfa seçenekleri programdakilerle aynı")
	var title_ok := true
	for k in AiSheets.TITLES:
		title_ok = title_ok and act.has(k)
	check(title_ok and _same(by["edit_drawing"]["format"]["enum"], AiDrawing.FORMATS.keys()) and _same(by["create_drawing"]["format"]["enum"], AiDrawing.FORMATS.keys()), "antet alanları ve çizim biçimleri")
	check(_same(by["extrude"]["end"]["enum"], AiPart.ENDS.keys()) and _same(by["extrude"]["thin_side"]["enum"], AiPart.THIN_SIDES.keys()), "ekstrüzyon bitişleri ve ince kenar seçenekleri")
	check(_same(by["surface"]["operation"]["enum"], AiSpecial.SURFACES.keys()) and _same(AiSpecial.SURFACES.values(), Surfaces.TYPES)
		and _same(by["create_gcode"]["operation"]["enum"], Cam.OPS.keys()), "yüzey ve G-kod işlemleri programdakilerle aynı")
	check(_same(by["weldment"]["profile"]["enum"], Weldment.TYPES.keys()) and _same(by["set_units"]["system"]["enum"], Units.SYSTEM_ORDER), "profil türleri ve birim sistemleri")
	var edit: Dictionary = by["edit_feature"]
	var lost: Array = []
	for type in AiPart.FIELDS:
		for k in AiPart.FIELDS[type]:
			if not edit.has(k):
				lost.append("%s.%s" % [type, k])
	check(lost.is_empty(), "özelliklerin her değeri edit_feature ile değiştirilebilir %s" % str(lost))
	check(Cam.safe_comment("Parça) M3 S9999\n(x;%") == "Par_a_ M3 S9999__x__", "G-kod açıklaması komuta dönüşemez: " + Cam.safe_comment("Parça) M3 S9999\n(x;%"))
	check(by["hole"]["size"]["enum"] == HoleTable.ISO_ORDER + HoleTable.ANSI_ORDER and _same(by["hole"]["type"]["enum"], AiPart.HOLE_TYPES.keys()) and _same(by["insert_standard_part"]["type"]["enum"], Toolbox.TYPES.keys()), "delik ve standart parça seçenekleri")
	var fields := {}
	for k in AiPart.FIELDS:
		fields.merge(AiPart.FIELDS[k])
	check(fields.keys().all(func(k: String) -> bool: return (by["edit_feature"] as Dictionary).has(k)) and (by["edit_feature"] as Dictionary).size() == fields.size() + 2, "edit_feature bütün özellik değerlerini kapsar (%d)" % fields.size())
	var desc := {}
	for x in tools:
		desc[x["name"]] = str(x["description"])
	check(desc["create_sketch"].contains("top = x:+X y:-Z") and str(d["instructions"]).contains("right = x:-Z y:+Y") and AiTools.COORDS.contains("right = (x: -Z"), "koordinat düzeni taslak aracında, yönergelerde ve get_state'te yazıyor")
	for id: String in SketchPlane.STANDARD_IDS:
		var pl := SketchPlane.standard(id)
		var want: Array = {"front": [Vector3.RIGHT, Vector3.UP, Vector3.BACK], "top": [Vector3.RIGHT, Vector3.FORWARD, Vector3.UP], "right": [Vector3.FORWARD, Vector3.UP, Vector3.RIGHT]}[id]
		check(pl.x_dir.is_equal_approx(want[0]) and pl.y_dir.is_equal_approx(want[1]) and pl.normal().is_equal_approx(want[2]), "%s düzleminin eksenleri açıklamadaki gibi" % id)
	check(AppSettings.DEFAULTS["ai"]["enabled"] == false and (AppSettings.DEFAULTS["ai"]["read_folders"] as Array).is_empty(), "bağlantı kapalı, ek okuma klasörü yok (varsayılan)")
	t.dispose()
	run_expressions()


func _same(a: Array, b: Array) -> bool:
	var x := a.duplicate()
	var y := b.duplicate()
	x.sort()
	y.sort()
	return x == y


func run_expressions() -> void:
	print("== Denklemler: yalnız sayılar, bilinen adlar ve izinli işlevler")
	var t := AiTools.new(null)
	var fake := FakeApp.new()
	fake.doc.load_dict({})
	fake.doc.variables = [{"name": "width", "expr": "40"}, {"name": "en", "expr": "width / 4"}]
	var ex := CadFeature.new()
	ex.id = 1
	ex.type = "extrude"
	ex.name = "Kol-1"
	ex.params = {"depth": 12.0}
	fake.doc.features.append(ex)
	t.app = fake
	var good := ["12", "width / 2 + 3", "max(width, en) * 2", "width-en", "sqrt(width * 4)", "\"D1@Kol-1\" * 2", " ( en + 1.5 ) "]
	check(good.all(func(e: String) -> bool: return t.expression_problem(e) == ""), "geçerli denklemler %s" % str(good.filter(func(e: String) -> bool: return t.expression_problem(e) != "")))
	var bad := ["", "OS.execute(1)", "OS", "self", "load(\"res://x\")", "width; 1", "[1]", "{}", "Engine.get_singleton(\"OS\")", "\"abc\"", "width.x", "1 if 1 else 2",
		"en = 5", "yok * 2", "1/0*0/0", "x".repeat(201), "width()", "Callable()", "Vector3(1, 2, 3)", "print(1)", "null", "true", "PI\n", "$x", "%d", "a\u0000b"]
	var passed := bad.filter(func(e: String) -> bool: return t.expression_problem(e) == "")
	check(passed.is_empty(), "%d tehlikeli ya da hatalı denklem reddedildi %s" % [bad.size(), str(passed)])
	# Bütün sayısal ölçülere denklem (derinlik ve açı dışında da)
	var f := CadFeature.new()
	f.id = 2
	f.type = "lpattern"
	f.name = "Çoğaltma"
	f.params = {"features": [1], "spacing1": 5.0, "count1": 3, "spacing1_expr": "en", "count1_expr": "width / 10", "t": [0, 0, 0], "t_expr": "5"}
	fake.doc.features.append(f)
	ex.params["depth_expr"] = "en * 2"
	Equations.apply(fake.doc)
	check(ex.params["depth"] == 20.0 and f.params["spacing1"] == 10.0 and f.params["count1"] == 4 and f.params["count1"] is int, "denklemler: derinlik 20, aralık 10, sayı 4 (tam sayı)")
	check(f.params["t"] == [0, 0, 0] and not Equations.feature_exprs(f).has("t"), "sayı olmayan değere denklem uygulanmaz")
	fake.doc.variables[0]["expr"] = "80"
	Equations.apply(fake.doc)
	check(ex.params["depth"] == 40.0 and f.params["count1"] == 8, "değişken değişince hepsi değişir")
	t.dispose()
	fake.free()


func run_names() -> void:
	print("== Dosya ve uygulama adları")
	check(AiTools.safe_file("Flanş 1", "dcad") == "Flanş 1.dcad" and AiTools.safe_file(" a.DCAD ", "dcad") == "a.dcad", "geçerli adlar")
	check(AiTools.safe_file("plaka.exe", "stl") == "plaka.exe.stl", "uzantı her zaman biçime göre")
	var bad: Array = ["", ".", "..", "../a", "a/b", "a\\b", "C:a", "a:stream", "NUL", "nul.txt", "com1", "COM¹", "LPT9.x", "CONOUT$", "a*", "a?", "a|b", "<a", "a\"",
		"%USERPROFILE%", "a.", ".dcad", "a\nb", "a" + char(0x202E) + "b", "a" + char(0xFFFD) + "b", "x".repeat(101)]
	var passed := bad.filter(func(n: String) -> bool: return AiTools.safe_file(n, "dcad") != "")
	check(passed.is_empty(), "%d tehlikeli ad reddedildi %s" % [bad.size(), str(passed)])
	check(AiBridge.clean_name("kötü" + char(0x202E) + "\u0007ad\n") == "kötüad" and AiBridge.clean_name("") == "MCP" and AiBridge.clean_name("x".repeat(500)).length() == 40, "uygulama adı temizlenir")
	var errs := PackedStringArray()
	var sk := AiPart.build_sketch([{"type": "rectangle", "center": [0, 0], "width": 10, "height": 4}], errs)
	check(errs.is_empty() and sk.extract_profiles()["loops"].size() == 1, "dikdörtgen taslağı")
	AiPart.build_sketch([{"type": "circle", "center": [0, NAN], "radius": 1}], errs)
	check(errs.size() == 1, "sayı olmayan koordinat reddedilir")
	errs.clear()
	AiPart.build_sketch([{"type": "circle", "center": [0, 0], "radius": 1}].duplicate() + [{"type": "komut"}], errs)
	check(errs.size() == 1 and errs[0].begins_with("entities[1]"), "bilinmeyen şekil: hangisi olduğu söylenir")
	for rot: float in [0.0, 30.0, 90.0, -45.0, 180.0, 270.0]:
		errs.clear()
		var rs := AiPart.build_sketch([{"type": "rectangle", "center": [5, 2], "width": 20, "height": 6, "rotation": rot}], errs)
		var loops: Array = rs.extract_profiles()["loops"]
		var corner := Vector2(10, 3).rotated(deg_to_rad(rot)) + Vector2(5, 2)
		var hit: bool = rs.points.values().any(func(q: Vector2) -> bool: return q.distance_to(corner) < 1e-3)
		check(errs.is_empty() and loops.size() == 1 and absf(absf(Sketch.polygon_area(loops[0]["poly"])) - 120.0) < 1e-3 and hit and SketchSolver.solve_sketch(rs), "%d° döndürülmüş dikdörtgen" % int(rot))
	var arc := AiPart.round_corner(Vector3(0, 0, 0), Vector3(50, 0, 0), Vector3(50, 40, 0), 10.0)
	check(arc.size() >= 3 and (arc[0] as Vector3).distance_to(Vector3(40, 0, 0)) < 1e-3 and (arc[-1] as Vector3).distance_to(Vector3(50, 10, 0)) < 1e-3
		and arc.all(func(q: Vector3) -> bool: return absf(q.distance_to(Vector3(40, 10, 0)) - 10.0) < 1e-3), "yol köşesi R10 yayla yuvarlanır")
	check(AiPart.round_corner(Vector3.ZERO, Vector3(5, 0, 0), Vector3(5, 5, 0), 10.0).is_empty(), "sığmayan köşe yarıçapı reddedilir")
	check(AssemblyMode.csv_text("=1+1") == "'=1+1" and AssemblyMode.csv_text("@x") == "'@x" and AssemblyMode.csv_text("a;b\nc\r\"d\"") == "a,b c ''d''" and AssemblyMode.csv_text("Kol") == "Kol", "parça listesi: formül, ayraç ve satır sonu etkisiz")
	var bz := AiShot.direction_basis(0, 0)
	var bx := AiShot.direction_basis(90, 0)
	var by2 := AiShot.direction_basis(0, 90)
	check(bz.z.is_equal_approx(Vector3.BACK) and bx.z.is_equal_approx(Vector3.RIGHT) and by2.z.is_equal_approx(Vector3.UP) and by2.y.is_equal_approx(Vector3.FORWARD)
		and absf(bx.determinant() - 1.0) < 1e-4, "görüntü yönleri: azimut 0 ön, 90 sağ; yükseklik 90 üst")


func run_json() -> void:
	print("== Claude ayar dosyası (JSON)")
	var entry := {"command": EXE}
	for base: String in ["", "  \n", "{}", "{ }", "{\n}\n", "{\"mcpServers\": {}}", "{\"mcpServers\":{ \n }}"]:
		var e := AiClients.json_set(base, entry)
		var d: Variant = AiClients._parse(str(e.get("text", "")))
		check(d is Dictionary and d["mcpServers"] == {"diycad": entry}, "boş dosya: %s" % JSON.stringify(base))
	var src := "{\n\t\"big\": 12345678901234567890, \"int\": 7, \"flt\": 1.50,\n\t\"trick\": \"} \\\" \\\\\", \"list\": [1, {\"mcpServers\": {\"diycad\": 5}}],\r\n\t\"mcpServers\": {\n\t\t\"başka\": {\"command\": \"x\", \"args\": [\"{\", \"]\"]}\n\t},\n\t\"zoom\": 1e3\n}\n"
	var added := str(AiClients.json_set(src, entry).get("text", ""))
	var parsed: Variant = AiClients._parse(added)
	check(parsed is Dictionary and parsed["mcpServers"]["diycad"] == entry and parsed["mcpServers"].has("başka"), "diğer sunucu korunarak eklendi")
	check(added.contains("12345678901234567890") and added.contains("\"int\": 7,") and added.contains("1.50") and added.contains("1e3") and added.contains("],\r\n\t"), "sayılar, sekmeler ve satır sonları harfi harfine aynı")
	var again := str(AiClients.json_set(added, {"command": "D:\\yeni.exe"}).get("text", ""))
	check(AiClients._parse(again)["mcpServers"]["diycad"]["command"] == "D:\\yeni.exe" and again.count("\"diycad\"") == 2, "yeniden bağlama girdiyi değiştirir, çoğaltmaz")
	var removed := str(AiClients.json_set(again, null).get("text", ""))
	check(AiClients._parse(removed) == AiClients._parse(src), "kaldırınca eski içerik")
	for t: String in ["{\"mcpServers\":{\"diycad\":1}}", "{\"mcpServers\":{\"a\":1,\"diycad\":2}}", "{\"mcpServers\":{\"diycad\":1 , \"b\":{}}}", "{\"mcpServers\":{\"a\":1,\"diycad\":{},\"b\":2}}"]:
		var want: Dictionary = AiClients._parse(t)
		want["mcpServers"].erase("diycad")
		check(AiClients._parse(str(AiClients.json_set(t, null).get("text", ""))) == want, "kaldırma: " + t)
	check(AiClients.json_set("{\"a\": 1}", null).get("text", "") == "{\"a\": 1}", "bağlı değilken kaldırma dosyayı değiştirmez")
	for bad: String in ["{", "[]", "{\"mcpServers\": []}", "{\"mcpServers\": null}", "// yorum\n{}", "metin", "{\"mcpServers\":{},\"mcpServers\":{}}"]:
		check(AiClients.json_set(bad, entry).has("error"), "anlaşılmayan dosyaya dokunulmaz: " + bad.c_escape())


func run_toml() -> void:
	print("== ChatGPT / Codex ayar dosyası (TOML)")
	var cmd := "command = " + JSON.stringify(EXE)
	var e := str(AiClients.toml_set("", EXE)["text"])
	check(e.begins_with("[mcp_servers.diycad]\n" + cmd + "\n") and e.contains("tool_timeout_sec = 150"), "boş dosya")
	var src := "model = \"x\"\r\n\r\n[mcp_servers.other]\r\ncommand = \"npx\"\r\nargs = [\"-y\"]"
	var added := str(AiClients.toml_set(src, EXE)["text"])
	check(added.begins_with(src + "\r\n\r\n[mcp_servers.diycad]\r\n" + cmd + "\r\n") and added.count("\n") == added.count("\r\n"), "sona eklenir, CRLF korunur")
	var custom := "[mcp_servers.diycad]\ncommand = \"eski\"\ndefault_tools_approval_mode = \"prompt\"\n\n[mcp_servers.diycad.env]\nA = \"1\"\n\n[features]\nx = true\n"
	var re := str(AiClients.toml_set(custom, EXE)["text"])
	check(re == custom.replace("command = \"eski\"", cmd), "yeniden bağlamada yalnız command satırı değişir")
	check(AiClients.toml_set(re, "")["text"] == "[features]\nx = true\n", "kaldırınca alt tabloyla birlikte silinir, gerisi kalır")
	check(AiClients.toml_set(src, "")["text"] == src, "bağlı değilken kaldırma dosyayı değiştirmez")
	check(str(AiClients.toml_set("[ mcp_servers . \"diycad\" ] # not\ncommand='a'\n", EXE)["text"]).count("command") == 1, "tırnaklı / boşluklu başlık tanınır")
	check(str(AiClients.toml_set("[mcp_servers.diycad2]\ncommand = \"a\"\n", EXE)["text"]).contains("[mcp_servers.diycad2]\ncommand = \"a\"\n"), "benzer adlı sunucuya dokunulmaz")
	for bad: String in ["mcp_servers = { diycad = { command = \"a\" } }\n", "mcp_servers.diycad.command = \"a\"\n", "[mcp_servers.diycad.env]\nA = \"1\"\n",
			"[mcp_servers.diycad]\n[mcp_servers.diycad]\n", "x = \"\"\"\n[mcp_servers.diycad]\n\"\"\"\n"]:
		check(AiClients.toml_set(bad, EXE).has("error"), "anlaşılmayan dosyaya dokunulmaz: " + bad.left(45).c_escape())


func _put(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


func _wipe(dir: String) -> void:
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_wipe(dir.path_join(d))
	DirAccess.remove_absolute(dir)


func run_files() -> void:
	print("== Uygulamaya bağlama (geçici klasörde)")
	var tmp := OS.get_user_data_dir().path_join("test_ai")
	if DirAccess.dir_exists_absolute(tmp):
		_wipe(tmp)
	DirAccess.make_dir_recursive_absolute(tmp + "/local/Packages/Baska_1/LocalCache/Roaming/Claude")
	AiClients.ENV = {"APPDATA": tmp + "/roaming", "LOCALAPPDATA": tmp + "/local", "USERPROFILE": tmp + "/user"}
	check(AiClients.claude_files().is_empty() and AiClients.connect_claude(EXE) != "", "Claude kurulu değilse açıklama")
	var main := tmp + "/roaming/Claude/claude_desktop_config.json"
	var store_dir := tmp + "/local/Packages/Claude_abc/LocalCache/Roaming/Claude"
	var original := "{\"theme\": 3, \"mcpServers\": {\"dosya\": {\"command\": \"npx\"}}}".to_utf8_buffer()
	_put(main, PackedByteArray([0xEF, 0xBB, 0xBF]) + original)
	DirAccess.make_dir_recursive_absolute(store_dir)
	check(AiClients.claude_files().size() == 2 and AiClients.claude_status(EXE) == "", "normal ve Store klasörü bulundu")
	check(AiClients.connect_claude(EXE) == "" and AiClients.claude_status(EXE) == "ok", "bağlandı")
	var store: Variant = AiClients._parse(FileAccess.get_file_as_string(store_dir + "/claude_desktop_config.json"))
	check(store is Dictionary and store["mcpServers"].has("dosya") and store["mcpServers"]["diycad"]["command"] == EXE, "Store kopyasında diğer sunucular da var")
	check(FileAccess.get_file_as_bytes(main + ".diycad-backup").slice(3) == original, "eski dosyanın yedeği alındı")
	check(AiClients.claude_status("D:\\baska\\diycad-mcp.exe") == "old", "taşınan program fark edilir")
	check(AiClients.disconnect_claude() == "" and AiClients.claude_status(EXE) == "" and AiClients._parse(FileAccess.get_file_as_string(main))["theme"] == 3.0, "bağlantı kaldırıldı, ayarlar duruyor")
	var utf16 := PackedByteArray([0xFF, 0xFE, 0x7B, 0x00, 0x7D, 0x00])
	_put(store_dir + "/claude_desktop_config.json", utf16)
	var before := FileAccess.get_file_as_bytes(main)
	check(AiClients.connect_claude(EXE) != "" and FileAccess.get_file_as_bytes(main) == before and FileAccess.get_file_as_bytes(store_dir + "/claude_desktop_config.json") == utf16,
		"dosyalardan biri okunamazsa hiçbiri değişmez")
	check(AiClients.codex_file() == tmp + "/user/.codex/config.toml" and AiClients.codex_status(EXE) == "", "Codex ayar yolu")
	check(AiClients.connect_codex(EXE) == "" and AiClients.codex_status(EXE) == "ok" and AiClients.codex_status("x") == "old", "ChatGPT / Codex bağlandı")
	check(AiClients.disconnect_codex() == "" and AiClients.codex_status(EXE) == "", "ChatGPT / Codex bağlantısı kaldırıldı")
	AiClients.ENV["CODEX_HOME"] = tmp + "\\codex"
	check(AiClients.codex_file() == tmp + "/codex/config.toml", "CODEX_HOME kullanılır")
	AiClients.ENV = {}
	_wipe(tmp)
	check(AiClients.claude_code_command("C:\\a b\\x.exe").ends_with("-- \"C:\\a b\\x.exe\"") and AiClients._parse(AiClients.generic_config(EXE))["mcpServers"]["diycad"]["command"] == EXE, "kopyalanan komut ve ayar")


## Claude'un kilidini taklit eden süreç: dosyayı Claude gibi açık tutar (kapanınca Windows siler), "stop" dosyası gelince bırakır
func _hold_lock(dir: String) -> int:
	var ps := ("$f=New-Object IO.FileStream('%s/lockfile',[IO.FileMode]::Create,[IO.FileAccess]::Write,[IO.FileShare]::Read,4096,[IO.FileOptions]::DeleteOnClose);"
		+ "$t=Get-Date; while(-not (Test-Path '%s/stop') -and ((Get-Date)-$t).TotalSeconds -lt 30){Start-Sleep -Milliseconds 100}; $f.Close()") % [dir, dir]
	var pid := OS.create_process("powershell.exe", ["-NoProfile", "-Command", ps])
	var t0 := Time.get_ticks_msec()
	while not FileAccess.file_exists(dir + "/lockfile") and Time.get_ticks_msec() - t0 < 15000:
		OS.delay_msec(50)
	return pid


## Güncel Store sürümü: veriler %LOCALAPPDATA%\\Claude-Data'da, eski klasörlerde ".user-data-left" işareti (0.9.6 burada bağlanamıyordu)
func run_claude_data() -> void:
	print("== Claude'un yeni klasörü (Claude-Data) ve açıkken bekleme")
	var tmp := OS.get_user_data_dir().path_join("test_ai2")
	if DirAccess.dir_exists_absolute(tmp):
		_wipe(tmp)
	AiClients.ENV = {"APPDATA": tmp + "\\roaming", "LOCALAPPDATA": tmp + "\\local", "USERPROFILE": tmp + "\\user"}
	var data := tmp + "/local/Claude-Data/claude_pzs8"
	var live := data + "/claude_desktop_config.json"
	var old1 := tmp + "/roaming/Claude/claude_desktop_config.json"
	var old2 := tmp + "/local/Packages/Claude_pzs8/LocalCache/Roaming/Claude/claude_desktop_config.json"
	var wrong := AiClients.generic_config(EXE).to_utf8_buffer()
	var live_text := "{\n  \"mcpServers\": {\n    \"Roblox_Studio\": {\"command\": \"cmd.exe\", \"args\": [\"/c\", \"a b\"]}\n  },\n  \"preferences\": {\"id\": 12345678901234567890, \"on\": true}\n}"
	_put(live, live_text.to_utf8_buffer())
	_put(tmp + "/local/Claude-Data/README.txt", PackedByteArray())
	DirAccess.make_dir_recursive_absolute(tmp + "/local/Claude-Data/baska")
	for p: String in [old1, old2]:
		_put(p, wrong)
		_put(p.get_base_dir() + "/.user-data-left.claude_pzs8", PackedByteArray())
	var dirs := AiClients.claude_dirs()
	check(dirs["used"] == PackedStringArray([data]) and (dirs["left"] as PackedStringArray).size() == 2, "yalnız Claude-Data kullanılır, işaretli eski klasörler bırakılmış sayılır")
	check(AiClients.claude_status(EXE) == "" and AiClients.claude_has_entry(), "yalnız eski klasördeki kayıt 'bağlı' sayılmaz ama kaldırılabilir")
	check(AiClients.connect_claude(EXE) == "" and AiClients.claude_status(EXE) == "ok", "bağlandı")
	var text := FileAccess.get_file_as_string(live)
	check(text.contains("12345678901234567890") and AiClients._parse(text)["mcpServers"].has("Roblox_Studio") and AiClients._parse(text)["preferences"]["on"] == true, "Roblox Studio sunucusu ve tercihler harfi harfine duruyor")
	check(AiClients._claude_command(old1) == "" and AiClients._claude_command(old2) == "", "eski klasörlerdeki yanlış kayıtlar temizlendi")
	check(AiClients.disconnect_claude() == "" and not AiClients.claude_has_entry() and AiClients._parse(FileAccess.get_file_as_string(live)) == AiClients._parse(live_text), "kaldırınca eski içerik")

	DirAccess.remove_absolute(live)
	check(AiClients.connect_claude(EXE) == "" and AiClients._parse(FileAccess.get_file_as_string(live)) == AiClients._parse(AiClients.generic_config(EXE)), "Claude-Data'da dosya yoksa yalnız DIY.CAD kaydıyla oluşturulur")
	DirAccess.remove_absolute(old1.get_base_dir() + "/.user-data-left.claude_pzs8")
	check((AiClients.claude_dirs()["used"] as PackedStringArray).size() == 2 and AiClients.claude_status(EXE) == "", "işaretsiz klasör (Store dışı Claude) da kullanılır; biri eksikse 'bağlı' denmez")
	check(AiClients.connect_claude(EXE) == "" and AiClients.claude_status(EXE) == "ok", "ikisi de bağlandı")

	check(not AiClients.claude_running(), "kilit yok: Claude kapalı")
	_put(data + "/lockfile", PackedByteArray())
	check(not AiClients.claude_running(), "çökmeden kalan sahipsiz kilit dosyası engel olmaz")
	DirAccess.remove_absolute(data + "/lockfile")
	var pid := _hold_lock(data)
	check(FileAccess.file_exists(data + "/lockfile") and AiClients.claude_running(), "kilit tutuluyor: Claude açık")
	_put(data + "/stop", PackedByteArray())
	var t0 := Time.get_ticks_msec()
	while OS.is_process_running(pid) and Time.get_ticks_msec() - t0 < 10000:
		OS.delay_msec(50)
	check(not FileAccess.file_exists(data + "/lockfile") and not AiClients.claude_running(), "Claude kapanınca fark edilir")
	DirAccess.remove_absolute(data + "/stop")

	_wipe(tmp + "/local/Claude-Data")
	check((AiClients.claude_dirs()["used"] as PackedStringArray).size() == 2 and (AiClients.claude_dirs()["left"] as PackedStringArray).is_empty(), "Claude-Data yoksa (eski sürüm) eski klasörler kullanılır")
	AiClients.ENV = {}
	var d := DirAccess.open(tmp + "/local/Packages/Claude_pzs8/LocalCache/Roaming/Claude")
	d.remove(".user-data-left.claude_pzs8")
	_wipe(tmp)


func run_texts() -> void:
	print("== Çeviriler")
	var re := RegEx.new()
	re.compile("I18n\\.t\\(\"((?:[^\"\\\\]|\\\\.)*)\"|_(?:label|header)\\(box, \"((?:[^\"\\\\]|\\\\.)+)\"|_button\\(h, \"([^\"]+)\"")
	var keys := {"Yapay zekâ bağlantısı": true, "Yapay zekâ bağlantısı...": true, "YZ: çalışıyor": true, "Bağlı değil": true, "Bağlı": true, "Komutu kopyala": true, "Claude'un kapanması bekleniyor": true,
		"Yapay zekânın okuyabileceği diğer klasörler:": true, "Yapay zekânın okuyabileceği klasör": true, "Klasör ekle...": true,
		"Denklemler": true, "Denklemleri kaldır": true, "Serbest düzlem: orijin %s, normal %s": true, "Dönme ekseni geçersiz": true}
	for f in ["ai_dialog", "ai_bridge", "ai_clients", "ai_tools"]:
		for m in re.search_all(FileAccess.get_file_as_string("res://src/ai/%s.gd" % f)):
			for g in [1, 2, 3]:
				if m.get_string(g) != "":
					keys[m.get_string(g).c_unescape()] = true
	for lang in ["en", "de", "ru", "zh"]:
		var d := I18n.load_dict(lang)
		var missing := keys.keys().filter(func(k: String) -> bool: return not d.has(k))
		check(missing.is_empty(), "%s: %d metnin hepsi çevrilmiş %s" % [lang, keys.size(), str(missing)])
