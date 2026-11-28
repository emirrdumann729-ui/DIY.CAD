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


func run_tools() -> void:
	print("== Araç listesi")
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://mcp/tools.json")))
	var tools: Array = d["tools"]
	var names: Array = []
	var shape_ok := true
	var ro_ok := true
	for t in tools:
		names.append(t["name"])
		var sc: Dictionary = t["inputSchema"]
		shape_ok = shape_ok and sc["type"] == "object" and sc["additionalProperties"] == false and str(t["description"]).length() > 15 and str(t["title"]) != ""
		for r in sc.get("required", []):
			shape_ok = shape_ok and (sc["properties"] as Dictionary).has(r)
		ro_ok = ro_ok and bool(t["annotations"]["readOnlyHint"]) == (t["name"] in AiTools.READ_ONLY)
	var handlers: Array = AiTools.HANDLERS.keys()
	names.sort()
	handlers.sort()
	check(names == handlers, "tools.json ve AiTools.HANDLERS aynı (%d araç)" % names.size())
	check(shape_ok and ro_ok, "şemalar ve salt okunur işaretleri tutarlı")
	var t := AiTools.new(null)
	var missing := AiTools.HANDLERS.values().filter(func(m: String) -> bool: return not t.has_method(m))
	check(missing.is_empty(), "her aracın işlevi var %s" % str(missing))
	var risky := names.filter(func(n: String) -> bool: return n.contains("macro") or n.contains("run") or n.contains("command") or n.contains("exec"))
	check(risky.is_empty(), "kod / makro / komut çalıştıran araç yok")
	var formats: Array = []
	for x in tools:
		if x["name"] == "export_part":
			formats = x["inputSchema"]["properties"]["format"]["enum"]
	check(formats == AiTools.EXPORTS.keys() and AiTools.EXPORTS.values().all(func(id: String) -> bool: return not ExportFormats.by_id(id).is_empty()), "dışa aktarma formatları gerçek")
	check(AppSettings.DEFAULTS["ai"]["enabled"] == false, "bağlantı varsayılan olarak kapalı")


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
	var sk := AiTools.build_sketch([{"type": "rectangle", "center": [0, 0], "width": 10, "height": 4}], errs)
	check(errs.is_empty() and sk.extract_profiles()["loops"].size() == 1, "dikdörtgen taslağı")
	AiTools.build_sketch([{"type": "circle", "center": [0, NAN], "radius": 1}], errs)
	check(errs.size() == 1, "sayı olmayan koordinat reddedilir")
	errs.clear()
	AiTools.build_sketch([{"type": "circle", "center": [0, 0], "radius": 1}].duplicate() + [{"type": "komut"}], errs)
	check(errs.size() == 1 and errs[0].begins_with("entities[1]"), "bilinmeyen şekil: hangisi olduğu söylenir")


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
	var keys := {"Yapay zekâ bağlantısı": true, "Yapay zekâ bağlantısı...": true, "YZ: çalışıyor": true, "Bağlı değil": true, "Bağlı": true, "Komutu kopyala": true, "Claude'un kapanması bekleniyor": true}
	for f in ["ai_dialog", "ai_bridge", "ai_clients", "ai_tools"]:
		for m in re.search_all(FileAccess.get_file_as_string("res://src/ai/%s.gd" % f)):
			for g in [1, 2, 3]:
				if m.get_string(g) != "":
					keys[m.get_string(g).c_unescape()] = true
	for lang in ["en", "de", "ru", "zh"]:
		var d := I18n.load_dict(lang)
		var missing := keys.keys().filter(func(k: String) -> bool: return not d.has(k))
		check(missing.is_empty(), "%s: %d metnin hepsi çevrilmiş %s" % [lang, keys.size(), str(missing)])
