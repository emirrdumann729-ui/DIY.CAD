class_name AiBridge
extends Node
## Yapay zekâ bağlantısı: diycad-mcp.exe (MCP sunucusu) ile program arasındaki yerel kapı.
##
## Güvenlik:
##  - Varsayılan olarak kapalıdır; kullanıcı Araçlar → Yapay zekâ bağlantısı penceresinden açar.
##  - Yalnız 127.0.0.1 dinlenir; her açılışta yeni, rastgele 256 bit anahtar üretilir ve kullanıcının kendi
##    veri klasörüne yazılır. İlk satırda doğru anahtarı göndermeyen bağlantı hemen kapatılır.
##  - Yalnız AiTools'taki sabit komutlar çalışır (kod ya da makro çalıştırma yoktur), her seferinde bir tane.
##
## Protokol (satır başına bir JSON):
##   > {"hello": "diycad-ai-1", "token": "...", "client": "ad"}     < {"ok": true, "app": "DIY.CAD", "version": "..."}
##   > {"id": 1, "tool": "extrude", "args": {...}}                  < {"id": 1, "content": [...], "isError": false}

signal changed   # açık / kapalı, bağlı uygulamalar ya da son komutlar değişti

const PROTO := "diycad-ai-1"
const MAX_LINE := 4 * 1024 * 1024
const MAX_CLIENTS := 8
const MAX_QUEUE := 32
const HELLO_MS := 5000
const MAX_LOG := 50

static var DIR := "user://ai"   # testler geçici klasöre yönlendirir

var app: Node
var tools: AiTools
var history: Array = []         # son komutlar: {time, client, tool, ok} (en yeni sonda)
var running_tool := ""          # şu an çalışan komut
var _server: TCPServer = null
var _token := PackedByteArray()
var _clients: Array = []        # {peer, inb, out, auth, name, t0}
var _queue: Array = []          # [istemci, istek]
var _pumping := false


## Program açılışında: ayar açıksa dinlemeye başla
func setup() -> void:
	tools = AiTools.new(app)
	if enabled():
		start()


static func enabled() -> bool:
	return bool(AppSettings.get_v("ai", "enabled"))


## Kullanıcı açar / kapatır. Kapatınca bağlı uygulamalar hemen kopar.
func set_enabled(on: bool) -> Error:
	AppSettings.set_v("ai", "enabled", on)
	var err := OK
	if on:
		err = start()
	else:
		stop()
		_write_state(false)
	changed.emit()
	return err


func is_running() -> bool:
	return _server != null and _server.is_listening()


func client_names() -> PackedStringArray:
	var out := PackedStringArray()
	for c in _clients:
		if bool(c["auth"]) and not out.has(str(c["name"])):
			out.append(str(c["name"]))
	return out


func start() -> Error:
	if is_running():
		return OK
	_server = TCPServer.new()
	var err := _server.listen(0, "127.0.0.1")
	if err != OK:
		_server = null
		return err
	_remove_stale()
	var token := Crypto.new().generate_random_bytes(32).hex_encode()
	_token = token.to_utf8_buffer()
	DirAccess.make_dir_recursive_absolute(DIR)
	err = _write_json(_bridge_file(), {"port": _server.get_local_port(), "token": token, "pid": OS.get_process_id(),
		"started": Time.get_unix_time_from_system(), "version": app.APP_VERSION})
	if err != OK:
		stop()
		return err
	_write_state(true)
	changed.emit()
	return OK


func stop() -> void:
	for c in _clients:
		(c["peer"] as StreamPeerTCP).disconnect_from_host()
	_clients.clear()
	_queue.clear()
	if _server != null:
		_server.stop()
		_server = null
	_token = PackedByteArray()
	if FileAccess.file_exists(_bridge_file()):
		DirAccess.remove_absolute(_bridge_file())


func _exit_tree() -> void:
	stop()
	if tools != null:
		tools.dispose()


static func _bridge_file() -> String:
	return DIR.path_join("bridge_%d.json" % OS.get_process_id())


## Düzgün kapanmamış oturumlardan kalan bağlantı dosyalarını sil
static func _remove_stale() -> void:
	for f in DirAccess.get_files_at(DIR) if DirAccess.dir_exists_absolute(DIR) else PackedStringArray():
		var num := f.trim_prefix("bridge_").get_slice(".", 0)
		if f.begins_with("bridge_") and num.is_valid_int() and int(num) > 0 and int(num) != OS.get_process_id() and not OS.is_process_running(int(num)):
			DirAccess.remove_absolute(DIR.path_join(f))


## MCP sunucusu program kapalıyken de bağlantının açık olup olmadığını buradan öğrenir
static func _write_state(on: bool) -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	_write_json(DIR.path_join("state.json"), {"enabled": on})


## Yarım dosya okunmasın diye önce geçici dosyaya yazılır
static func _write_json(path: String, d: Dictionary) -> Error:
	var tmp := path + ".tmp"
	var fa := FileAccess.open(tmp, FileAccess.WRITE)
	if fa == null:
		return FileAccess.get_open_error()
	fa.store_string(JSON.stringify(d))
	fa.close()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	return DirAccess.rename_absolute(tmp, path)


# ---------------------------------------------------------------- bağlantılar

func _process(_delta: float) -> void:
	if _server == null:
		return
	while _server.is_connection_available():
		var peer := _server.take_connection()
		if peer == null:
			break
		if _clients.size() >= MAX_CLIENTS or peer.get_connected_host() != "127.0.0.1":
			peer.disconnect_from_host()
			continue
		peer.set_no_delay(true)
		_clients.append({"peer": peer, "inb": PackedByteArray(), "out": PackedByteArray(), "auth": false,
			"name": "", "t0": Time.get_ticks_msec()})
	var dropped := false
	for i in range(_clients.size() - 1, -1, -1):
		var c: Dictionary = _clients[i]
		if not _service(c):
			(c["peer"] as StreamPeerTCP).disconnect_from_host()
			_clients.remove_at(i)
			dropped = dropped or bool(c["auth"])
	if dropped:
		changed.emit()
	if not _pumping and not _queue.is_empty():
		_pump()


## Gelen ve giden verileri işler. Dönüş: bağlantı sürsün mü
func _service(c: Dictionary) -> bool:
	var peer: StreamPeerTCP = c["peer"]
	peer.poll()
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	var n := peer.get_available_bytes()
	if n > 0:
		var r: Array = peer.get_partial_data(mini(n, 1 << 20))
		if r[0] != OK:
			return false
		var inb: PackedByteArray = c["inb"]
		inb.append_array(r[1])
		while true:
			var nl := inb.find(10)
			if nl < 0:
				break
			var line := inb.slice(0, nl)
			inb = inb.slice(nl + 1)
			if not _on_line(c, line):
				return false
		# Anahtarsız bağlantı uzun veri biriktiremesin
		if inb.size() > (MAX_LINE if bool(c["auth"]) else 4096):
			return false
		c["inb"] = inb
	if not bool(c["auth"]) and Time.get_ticks_msec() - int(c["t0"]) > HELLO_MS:
		return false
	return _flush(c)


func _flush(c: Dictionary) -> bool:
	var out: PackedByteArray = c["out"]
	if out.is_empty():
		return true
	var r: Array = (c["peer"] as StreamPeerTCP).put_partial_data(out)
	if r[0] != OK:
		return false
	c["out"] = out.slice(int(r[1]))
	return true


func _send(c: Dictionary, d: Dictionary) -> void:
	var out: PackedByteArray = c["out"]
	out.append_array((JSON.stringify(d) + "\n").to_utf8_buffer())
	c["out"] = out


static func _parse(line: PackedByteArray) -> Variant:
	var j := JSON.new()     # parse_string hatalı veride konsola hata basar
	return j.data if j.parse(line.get_string_from_utf8()) == OK else null


func _on_line(c: Dictionary, line: PackedByteArray) -> bool:
	if line.size() > MAX_LINE:
		return false
	if not bool(c["auth"]):
		# HTTP isteği gibi yabancı veriler JSON çözücüye bile gitmeden reddedilir
		if line.size() > 4096 or line.is_empty() or line[0] != 123:
			return false
		var h: Variant = _parse(line)
		if not (h is Dictionary) or str(h.get("hello", "")) != PROTO or not (h.get("token") is String):
			return false
		if not Crypto.new().constant_time_compare(_token, str(h["token"]).to_utf8_buffer()):
			return false
		c["auth"] = true
		c["name"] = clean_name(str(h.get("client", "")))
		_send(c, {"ok": true, "app": "DIY.CAD", "version": app.APP_VERSION})
		changed.emit()
		return true
	var m: Variant = _parse(line)
	if not (m is Dictionary) or not (m.get("tool") is String) or not m.has("id"):
		return false
	if not (m.get("args", {}) is Dictionary):
		_send(c, AiTools.fail("'args' must be an object.").merged({"id": m["id"]}))
	elif _queue.size() >= MAX_QUEUE:
		_send(c, AiTools.fail("Too many commands are waiting. Wait for the earlier ones to finish.").merged({"id": m["id"]}))
	else:
		_queue.append([c, m])
	return true


## Uygulama adı güvenilmez metindir: denetim karakterleri atılır, kısaltılır
static func clean_name(s: String) -> String:
	var out := ""
	for ch in s.left(200):
		if not AiTools.hidden_char(ch.unicode_at(0)):
			out += ch
	out = out.strip_edges().left(40)
	return out if out != "" else "MCP"


# ---------------------------------------------------------------- komutlar

## Sıradaki komutları birer birer çalıştırır
func _pump() -> void:
	_pumping = true
	while not _queue.is_empty():
		var job: Array = _queue.pop_front()
		var c: Dictionary = job[0]
		var m: Dictionary = job[1]
		if not _clients.has(c):
			continue     # bekleyen komutun uygulaması ayrıldı: çalıştırma
		var tool := str(m["tool"])
		running_tool = clean_name(tool)
		app._set_status(I18n.t("Yapay zekâ (%s): %s") % [str(c["name"]), running_tool])
		changed.emit()
		var res: Dictionary = await tools.call_tool(tool, m.get("args", {}))
		running_tool = ""
		history.append({"time": Time.get_time_string_from_system(), "client": str(c["name"]), "tool": clean_name(tool),
			"ok": not bool(res.get("isError", false))})
		if history.size() > MAX_LOG:
			history.pop_front()
		if _clients.has(c):
			_send(c, res.merged({"id": m["id"]}))
		changed.emit()
	_pumping = false
