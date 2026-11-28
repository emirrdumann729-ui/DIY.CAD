class_name AiClients
extends RefCounted
## Yapay zekâ uygulamalarına (MCP istemcileri) diycad-mcp.exe'yi tanıtır.
##
## Ayar dosyaları başka programlara aittir: yalnız "diycad" girdisi eklenir / değiştirilir / silinir. JSON baştan
## yazılmaz (sayı biçimi, sıra ve boşluklar korunur), metin üzerinde düzenlenir; sonuç çözülüp beklenenle
## karşılaştırılır. Anlaşılmayan dosyaya dokunulmaz. Değişiklikten önce yanına ".diycad-backup" yedeği konur.

const NAME := "diycad"
const EXE := "diycad-mcp.exe"

static var ENV := {}   # testler APPDATA, LOCALAPPDATA, USERPROFILE ve CODEX_HOME'u geçici klasöre yönlendirir


static func _env(key: String) -> String:
	return str(ENV[key]) if ENV.has(key) else ("" if not ENV.is_empty() else OS.get_environment(key))


## diycad-mcp.exe'nin Windows yolu ("" bulunamadı). Geliştirmede build klasörüne de bakılır.
static func helper_path() -> String:
	for p: String in [AppSettings.app_dir(EXE), AppSettings.app_dir("build/" + EXE)]:
		if FileAccess.file_exists(p):
			return p.replace("/", "\\")
	return ""


static func claude_code_command(exe: String) -> String:
	return "claude mcp add --transport stdio --scope user %s -- \"%s\"" % [NAME, exe]


static func generic_config(exe: String) -> String:
	return "{\n  \"mcpServers\": {\n    \"%s\": {\n      \"command\": %s\n    }\n  }\n}" % [NAME, JSON.stringify(exe)]


# ---------------------------------------------------------------- Claude (masaüstü)

## Ayar dosyası yolları. Store (MSIX) kurulumu kendi klasöründeki kopyayı önce okur, bu yüzden ikisi de yazılır.
static func claude_files() -> PackedStringArray:
	var out := PackedStringArray()
	var roaming := _env("APPDATA").replace("\\", "/")
	if roaming != "" and DirAccess.dir_exists_absolute(roaming.path_join("Claude")):
		out.append(roaming.path_join("Claude/claude_desktop_config.json"))
	var local := _env("LOCALAPPDATA").replace("\\", "/")
	if local != "" and DirAccess.dir_exists_absolute(local.path_join("Packages")):
		for d in DirAccess.get_directories_at(local.path_join("Packages")):
			var dir := local.path_join("Packages").path_join(d).path_join("LocalCache/Roaming/Claude")
			if d.begins_with("Claude_") and DirAccess.dir_exists_absolute(dir):
				out.append(dir.path_join("claude_desktop_config.json"))
	return out


## "" = bağlı değil, "ok" = bağlı, "old" = başka bir klasördeki DIY.CAD'e bağlı
static func claude_status(exe: String) -> String:
	var res := ""
	for p in claude_files():
		var d: Variant = _parse(_read(p).get("text", ""))
		var servers: Variant = d.get("mcpServers") if d is Dictionary else null
		var entry: Variant = servers.get(NAME) if servers is Dictionary else null
		if entry is Dictionary:
			if str(entry.get("command", "")) != exe:
				return "old"
			res = "ok"
	return res


## Dönüş: hata metni ya da ""
static func connect_claude(exe: String) -> String:
	var files := claude_files()
	if files.is_empty():
		return I18n.t("Claude masaüstü uygulaması bulunamadı. Önce kurup bir kez açın.")
	var seed_text := str(_read(files[0]).get("text", ""))
	var todo: Array = []
	for p in files:
		var r := _read(p)
		if r.has("error"):
			return str(r["error"])
		# Store kopyası yoksa asıl dosyanın içeriğiyle başlar (yoksa diğer sunucular gizlenirdi)
		var base := str(r["text"]) if bool(r["exists"]) else seed_text
		var e := json_set(base, {"command": exe})
		if e.has("error"):
			return I18n.t("Ayar dosyası anlaşılamadı, değiştirilmedi: ") + p
		todo.append([p, str(e["text"])])
	for t in todo:
		var err := _write(t[0], t[1])
		if err != "":
			return err
	return ""


static func disconnect_claude() -> String:
	for p in claude_files():
		var r := _read(p)
		if r.has("error"):
			return str(r["error"])
		if not bool(r["exists"]):
			continue
		var e := json_set(str(r["text"]), null)
		if e.has("error"):
			return I18n.t("Ayar dosyası anlaşılamadı, değiştirilmedi: ") + p
		var err := _write(p, str(e["text"]))
		if err != "":
			return err
	return ""


# ---------------------------------------------------------------- ChatGPT (masaüstü) ve Codex: ortak config.toml

static func codex_file() -> String:
	var home := _env("CODEX_HOME").replace("\\", "/")
	if home == "":
		var user := _env("USERPROFILE").replace("\\", "/")
		if user == "":
			return ""
		home = user.path_join(".codex")
	return home.path_join("config.toml")


static func codex_status(exe: String) -> String:
	var text := str(_read(codex_file()).get("text", ""))
	var sec := _toml_sections(text)
	if sec.is_empty():
		return ""
	return "ok" if text.substr(sec[0][0], sec[0][1] - sec[0][0]).contains("command = " + JSON.stringify(exe)) else "old"


static func connect_codex(exe: String) -> String:
	return _edit_codex(exe)


static func disconnect_codex() -> String:
	return _edit_codex("")


static func _edit_codex(exe: String) -> String:
	var p := codex_file()
	if p == "":
		return I18n.t("Kullanıcı klasörü bulunamadı.")
	var r := _read(p)
	if r.has("error"):
		return str(r["error"])
	if exe == "" and not bool(r["exists"]):
		return ""
	var e := toml_set(str(r["text"]), exe)
	if e.has("error"):
		return I18n.t("Ayar dosyası anlaşılamadı, değiştirilmedi: ") + p
	return _write(p, str(e["text"]))


# ---------------------------------------------------------------- dosya

static func _parse(text: String) -> Variant:
	var j := JSON.new()
	return j.data if j.parse(text) == OK else null


## Dönüş: {exists, text} / {error}. Yalnız geçerli UTF-8 okunur (BOM atılır).
static func _read(path: String) -> Dictionary:
	if path == "" or not FileAccess.file_exists(path):
		return {"exists": false, "text": ""}
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return {"error": I18n.t("Dosya okunamadı: ") + path}
	var raw := fa.get_buffer(fa.get_length())
	fa.close()
	if raw.size() >= 3 and raw[0] == 0xEF and raw[1] == 0xBB and raw[2] == 0xBF:
		raw = raw.slice(3)
	# UTF-16 ve ikili dosyalar sıfır baytı içerir; bozuk UTF-8 geri çevrilince aynı baytları vermez
	if raw.has(0):
		return {"error": I18n.t("Ayar dosyası anlaşılamadı, değiştirilmedi: ") + path}
	var text := raw.get_string_from_utf8()
	if text.to_utf8_buffer() != raw:
		return {"error": I18n.t("Ayar dosyası anlaşılamadı, değiştirilmedi: ") + path}
	return {"exists": true, "text": text}


static func _store(path: String, text: String) -> bool:
	var fa := FileAccess.open(path, FileAccess.WRITE)
	if fa == null:
		return false
	var done := fa.store_buffer(text.to_utf8_buffer())
	fa.close()
	return done and FileAccess.get_file_as_bytes(path) == text.to_utf8_buffer()


static func _write(path: String, text: String) -> String:
	var old := _read(path)
	if old.has("error"):
		return str(old["error"])
	if bool(old["exists"]):
		if str(old["text"]) == text:
			return ""
		if DirAccess.copy_absolute(path, path + ".diycad-backup") != OK:
			return I18n.t("Yedek alınamadığı için değiştirilmedi: ") + path
	else:
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if _store(path, text):
		return ""
	if bool(old["exists"]):
		DirAccess.copy_absolute(path + ".diycad-backup", path)
	return I18n.t("Dosya yazılamadı: ") + path


# ---------------------------------------------------------------- JSON metin düzenleme

static func _ws(s: String, i: int) -> int:
	while i < s.length() and s[i] in " \t\r\n":
		i += 1
	return i


## i: açılış tırnağı. Dönüş: kapanış tırnağından sonrası
static func _skip_string(s: String, i: int) -> int:
	i += 1
	while i < s.length() and s[i] != "\"":
		i += 2 if s[i] == "\\" else 1
	return i + 1


static func _skip_value(s: String, i: int) -> int:
	if s[i] == "\"":
		return _skip_string(s, i)
	if s[i] in "{[":
		var depth := 0
		while i < s.length():
			if s[i] == "\"":
				i = _skip_string(s, i)
				continue
			if s[i] in "{[":
				depth += 1
			elif s[i] in "}]":
				depth -= 1
				if depth == 0:
					return i + 1
			i += 1
		return i
	while i < s.length() and not s[i] in ",}] \t\r\n":
		i += 1
	return i


## Nesnenin üyeleri: [{key, ks (anahtar başı), vs (değer başı), ve (değer sonu)}]. i: '{' konumu (metin geçerli JSON olmalı)
static func _members(s: String, i: int) -> Array:
	var out: Array = []
	i = _ws(s, i + 1)
	while i < s.length() and s[i] == "\"":
		var ks := i
		i = _skip_string(s, i)
		var key: Variant = _parse(s.substr(ks, i - ks))
		i = _ws(s, _ws(s, i) + 1)      # ':' atlanır
		if i >= s.length():
			break
		var ve := _skip_value(s, i)
		out.append({"key": str(key), "ks": ks, "vs": i, "ve": ve})
		i = _ws(s, ve)
		if i < s.length() and s[i] == ",":
			i = _ws(s, i + 1)
	return out


static func _member(s: String, i: int, key: String) -> Dictionary:
	var found := {}
	for m in _members(s, i):
		if m["key"] == key:
			if not found.is_empty():
				return {"double": true}
			found = m
	return found


## mcpServers.diycad girdisini yazar (entry = null: siler). Dönüş: {text} / {error}
static func json_set(text: String, entry: Variant) -> Dictionary:
	if text.strip_edges() == "":
		text = "{}\n"
	var old: Variant = _parse(text)
	if not (old is Dictionary) or not (old.get("mcpServers", {}) is Dictionary):
		return {"error": "format"}
	var want: Dictionary = (old as Dictionary).duplicate(true)
	var root := _ws(text, 0)
	var out := text
	var srv := _member(text, root, "mcpServers")
	var it := _member(text, int(srv["vs"]), NAME) if srv.has("vs") else {}
	if srv.has("double") or it.has("double"):
		return {"error": "duplicate"}
	if entry == null:
		if it.is_empty():
			return {"text": text}
		(want["mcpServers"] as Dictionary).erase(NAME)
		# Girdi, komşu virgüllerden biriyle birlikte silinir
		var a := int(it["ks"])
		var b := int(it["ve"])
		var nx := _ws(text, b)
		if nx < text.length() and text[nx] == ",":
			b = _ws(text, nx + 1)
		else:
			var q := a - 1
			while q > 0 and text[q] in " \t\r\n":
				q -= 1
			if text[q] == ",":
				a = q
		out = text.substr(0, a) + text.substr(b)
	else:
		if not want.has("mcpServers"):
			want["mcpServers"] = {}
		want["mcpServers"][NAME] = entry
		var val := JSON.stringify(entry)
		if not it.is_empty():
			out = text.substr(0, int(it["vs"])) + val + text.substr(int(it["ve"]))
		else:
			var item := "\"%s\": %s" % [NAME, val]
			var at := root + 1
			if srv.is_empty():
				item = "\n  \"mcpServers\": {\n    %s\n  }" % item
			else:
				at = int(srv["vs"]) + 1
				item = "\n    " + item
			var rest := _ws(text, at)
			var empty := rest < text.length() and text[rest] == "}"
			out = text.substr(0, at) + item + ("\n" if empty and rest == at else ("" if empty else ",")) + text.substr(at)
	# Son denetim: geri kalan her şey aynı mı?
	var now: Variant = _parse(out)
	if not (now is Dictionary) or now != want:
		return {"error": "verify"}
	return {"text": out}


# ---------------------------------------------------------------- TOML metin düzenleme (Codex)

## [mcp_servers.diycad] (ve alt tabloları) bölümlerinin [baş, son, alt tablo mu] konumları
static func _toml_sections(text: String) -> Array:
	var head := RegEx.new()
	head.compile("^[ \\t]*\\[[ \\t]*(?:mcp_servers|\"mcp_servers\"|'mcp_servers')[ \\t]*\\.[ \\t]*(?:%s|\"%s\"|'%s')[ \\t]*(\\.[^\\]\\r\\n]*)?\\][ \\t]*(?:#.*)?$" % [NAME, NAME, NAME])
	var out: Array = []
	var pos := 0
	var start := -1
	var sub := false
	for line in text.split("\n"):
		var bare := line.trim_suffix("\r")
		if bare.strip_edges(true, false).begins_with("["):
			if start >= 0:
				out.append([start, pos, sub])
				start = -1
			var m := head.search(bare)
			if m != null:
				start = pos
				sub = m.get_string(1) != ""
		pos += line.length() + 1
	if start >= 0:
		out.append([start, text.length(), sub])
	out.sort_custom(func(a: Array, b: Array) -> bool: return not bool(a[2]) and bool(b[2]))   # ana tablo önce
	return out


## exe = "": bağlantıyı siler. Dönüş: {text} / {error}
static func toml_set(text: String, exe: String) -> Dictionary:
	# Satır içi tablo / noktalı anahtar ve çok satırlı metinler güvenle düzenlenemez
	var odd := RegEx.new()
	odd.compile("(?m)^[ \\t]*[\"']?mcp_servers[\"']?[ \\t]*[.=]")
	if odd.search(text) != null or ((text.contains("\"\"\"") or text.contains("'''")) and text.contains(NAME)):
		return {"error": "format"}
	var secs := _toml_sections(text)
	var mains := secs.filter(func(x: Array) -> bool: return not bool(x[2]))
	if mains.size() > 1 or (mains.is_empty() and not secs.is_empty()):
		return {"error": "format"}
	var nl := "\r\n" if text.contains("\r\n") else "\n"
	if exe == "":
		secs.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
		for s in secs:
			text = text.substr(0, int(s[0])) + text.substr(int(s[1]))
		return {"text": text}
	# Program kapalıysa açılması birkaç saniye sürer: süreler varsayılandan uzun
	var block := nl.join(PackedStringArray(["[mcp_servers.%s]" % NAME, "command = " + JSON.stringify(exe),
		"startup_timeout_sec = 30", "tool_timeout_sec = 150", ""]))
	if mains.is_empty():
		var sep := "" if text == "" else (nl if text.ends_with("\n") else nl + nl)
		return {"text": text + sep + block}
	var a := int(mains[0][0])
	var b := int(mains[0][1])
	# Kullanıcının bu tabloya eklediği diğer ayarlar (ör. onay kipi) korunur: yalnız command satırı değişir
	var body := text.substr(a, b - a)
	var cmd := RegEx.new()
	cmd.compile("(?m)^[ \\t]*command[ \\t]*=.*$")
	var m := cmd.search(body)
	if m == null:
		return {"text": text.substr(0, a) + block + text.substr(b)}
	var tail := "\r" if m.get_string().ends_with("\r") else ""
	body = body.substr(0, m.get_start()) + "command = " + JSON.stringify(exe) + tail + body.substr(m.get_end())
	return {"text": text.substr(0, a) + body + text.substr(b)}
