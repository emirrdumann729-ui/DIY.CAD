class_name AiDialog
extends AcceptDialog
## Araçlar → Yapay zekâ bağlantısı: izin anahtarı, uygulamalara bağlama, çalışma klasörü ve son komutlar.

var app: Node
var toggle: CheckButton
var status: Label
var info: Label
var folder_label: Label
var log_label: Label
var _rows := {}            # "claude" / "codex" -> {state: Label, add: Button, del: Button}
var read_box: VBoxContainer
var _pick: FileDialog
var _pick_read := false    # klasör seçimi: okuma izni mi, çalışma klasörü mü
var _waiting := ""         # Claude kapanınca yapılacak iş: "connect" / "disconnect"
var _timer: Timer


func _init() -> void:
	_timer = Timer.new()
	_timer.wait_time = 0.25
	_timer.timeout.connect(_on_wait)
	add_child(_timer)
	title = "Yapay zekâ bağlantısı"
	ok_button_text = "Kapat"
	exclusive = false      # yapay zekâ çalışırken pencere açık kalabilsin
	min_size = Vector2i(760, 480)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	_label(box, "Claude ya da ChatGPT gibi bir yapay zekâ uygulaması DIY.CAD'i sizin yerinize kullanabilir: parça, montaj ve teknik resim hazırlar, ölçü değiştirir, ekran görüntüsüne bakar, dosya kaydeder. Kendi hesabınızı kullanırsınız; API anahtarı gerekmez.")
	toggle = CheckButton.new()
	toggle.name = "AiToggle"
	toggle.text = "Yapay zekâ uygulamaları DIY.CAD'i kullanabilsin"
	toggle.toggled.connect(_on_toggled)
	box.add_child(toggle)
	status = _label(box, "")
	status.name = "AiStatus"

	_header(box, "1. Uygulamanızı bağlayın")
	_client_row(box, "claude", "Claude (masaüstü uygulaması)")
	_client_row(box, "codex", "ChatGPT (masaüstü uygulaması) ve Codex")
	_copy_row(box, "Claude Code", "Komutu kopyala", func(exe: String) -> String: return AiClients.claude_code_command(exe))
	_copy_row(box, "Diğer MCP uygulamaları", "Ayarı kopyala", func(exe: String) -> String: return AiClients.generic_config(exe))
	info = _label(box, "")
	info.name = "AiInfo"
	info.add_theme_color_override("font_color", UiTheme.c("section"))

	_header(box, "2. Uygulamayı tamamen kapatıp yeniden açın")
	_label(box, "Sonra örneğin şunu yazın: \"DIY.CAD'de 80x50x5 mm, dört köşesinde M5 delik olan bir plaka çiz.\" ChatGPT'nin ve Claude'un web siteleri bilgisayarınızdaki programlara bağlanamaz; masaüstü uygulaması gerekir.")

	_header(box, "Dosyalar")
	var h := HBoxContainer.new()
	box.add_child(h)
	folder_label = Label.new()
	folder_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	folder_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	folder_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	h.add_child(folder_label)
	_button(h, "Klasörü aç", _open_folder)
	_button(h, "Değiştir...", _choose_folder)
	var rh := HBoxContainer.new()
	box.add_child(rh)
	var rl := Label.new()
	rl.text = "Yapay zekânın okuyabileceği diğer klasörler:"
	rl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rh.add_child(rl)
	_button(rh, "Klasör ekle...", _choose_folder.bind(true))
	read_box = VBoxContainer.new()
	read_box.name = "AiReadFolders"
	box.add_child(read_box)
	_label(box, "Bu bağlantıyla yapay zekâ yalnızca çalışma klasörüne dosya yazabilir. Yalnızca çalışma klasörünü ve burada izin verdiğiniz klasörleri (alt klasörleri hariç) okuyabilir; program ya da makro çalıştıramaz. Açık belgenin bilgileri ve ekran görüntüleri kullandığınız yapay zekâ hizmetine gönderilir. Değişiklikleri Ctrl+Z ile geri alabilirsiniz.")

	_header(box, "Son komutlar")
	log_label = _label(box, "")
	log_label.name = "AiLog"
	log_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED


func open() -> void:
	if _waiting == "":
		info.text = ""
	refresh()
	popup_centered_clamped(Vector2i(800, 860), 0.92)     # küçük ekranda içerik kaydırılır


func _label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 690
	parent.add_child(l)
	return l


func _header(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", UiTheme.c("section"))
	parent.add_child(l)


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _row_label(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.custom_minimum_size.x = 345
	parent.add_child(l)


func _client_row(parent: Control, id: String, text: String) -> void:
	var h := HBoxContainer.new()
	parent.add_child(h)
	_row_label(h, text)
	var st := Label.new()
	st.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(st)
	var add := _button(h, "Bağla", _connect_client.bind(id))
	add.name = "AiConnect_" + id
	_rows[id] = {"state": st, "add": add, "del": _button(h, "Kaldır", _disconnect_client.bind(id))}


func _copy_row(parent: Control, text: String, button: String, make: Callable) -> void:
	var h := HBoxContainer.new()
	parent.add_child(h)
	_row_label(h, text)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(sp)
	_button(h, button, _copy.bind(make))


## Yardımcı program yoksa nedenini gösterir ve "" döndürür
func _helper() -> String:
	var exe := AiClients.helper_path()
	if exe == "":
		info.text = I18n.t("diycad-mcp.exe bulunamadı. Zip'i bir klasöre tamamen çıkarın ya da kurulumu yeniden çalıştırın.")
	return exe


func _connect_client(id: String) -> void:
	var exe := _helper()
	if exe == "":
		return
	if id == "claude":
		_claude("connect")
		return
	var err := AiClients.connect_codex(exe)
	if err == "" and not AiBridge.enabled():
		_set_enabled(true)      # "Bağla" açık bir izindir
	info.text = err if err != "" else I18n.t("Bağlandı. Şimdi uygulamayı tamamen kapatıp (sistem tepsisinden de) yeniden açın.")
	refresh()


func _disconnect_client(id: String) -> void:
	if id == "claude":
		_claude("disconnect")
		return
	var err := AiClients.disconnect_codex()
	info.text = err if err != "" else I18n.t("Bağlantı kaldırıldı.")
	refresh()


## Claude açıksa kapanmasını bekler, çünkü kapanırken ayar dosyasını kendi bildiği haliyle yeniden yazabilir.
## Pencere kapatılsa da bekleme sürer (DIY.CAD açık kaldıkça).
func _claude(what: String) -> void:
	_waiting = ""
	_timer.stop()
	if AiClients.claude_running():
		_waiting = what
		_timer.start()
		info.text = I18n.t("Claude açık. Claude'u tamamen kapatın (sistem tepsisinden de) ve DIY.CAD'i açık bırakın: bağlantı, Claude kapanınca eklenecek.") if what == "connect" \
			else I18n.t("Claude açık. Claude'u tamamen kapatın (sistem tepsisinden de) ve DIY.CAD'i açık bırakın: bağlantı, Claude kapanınca kaldırılacak.")
	else:
		_claude_now(what)
	refresh()


func _on_wait() -> void:
	if _waiting != "" and AiClients.claude_running():
		return
	var what := _waiting
	_waiting = ""
	_timer.stop()
	if what != "":
		_claude_now(what)
		refresh()


func _claude_now(what: String) -> void:
	if what == "connect":
		var exe := _helper()
		if exe == "":
			return
		var err := AiClients.connect_claude(exe)
		if err == "" and not AiBridge.enabled():
			_set_enabled(true)      # "Bağla" açık bir izindir
		info.text = err if err != "" else I18n.t("Claude'a bağlandı. Şimdi Claude'u açın.")
	else:
		var err2 := AiClients.disconnect_claude()
		info.text = err2 if err2 != "" else I18n.t("Bağlantı kaldırıldı.")
	app._set_status(info.text)      # pencere kapalıysa da görünsün


func _copy(make: Callable) -> void:
	var exe := _helper()
	if exe == "":
		return
	DisplayServer.clipboard_set(str(make.call(exe)))
	info.text = I18n.t("Panoya kopyalandı. Yukarıdaki izin anahtarını da açmayı unutmayın.") if not AiBridge.enabled() else I18n.t("Panoya kopyalandı.")


func _on_toggled(on: bool) -> void:
	if on != AiBridge.enabled() or on != app.ai.is_running():
		_set_enabled(on)
		refresh()


func _set_enabled(on: bool) -> void:
	var err: Error = app.ai.set_enabled(on)
	if err != OK:
		info.text = I18n.t("Bağlantı açılamadı (hata %d).") % err


func _open_folder() -> void:
	DirAccess.make_dir_recursive_absolute(AiTools.folder())
	OS.shell_open(AiTools.folder())


func _choose_folder(for_read := false) -> void:
	if _pick == null:
		_pick = FileDialog.new()
		_pick.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		_pick.access = FileDialog.ACCESS_FILESYSTEM
		_pick.min_size = Vector2i(760, 520)
		_pick.dir_selected.connect(_on_folder)
		add_child(_pick)
	_pick_read = for_read
	_pick.title = "Yapay zekânın okuyabileceği klasör" if for_read else "Çalışma klasörü"
	_pick.current_dir = AiTools.folder() if DirAccess.dir_exists_absolute(AiTools.folder()) else AiTools.default_folder().get_base_dir()
	_pick.popup_centered()


func _on_folder(dir: String) -> void:
	if _pick_read:
		add_read_folder(dir)
	else:
		AppSettings.set_v("ai", "folder", dir)
	refresh()


static func _read_list() -> Array:
	var v: Variant = AppSettings.get_v("ai", "read_folders")
	return (v as Array).duplicate() if v is Array else []


## Okuma izni yalnız kullanıcı tarafından bu pencereden verilir / kaldırılır
func add_read_folder(dir: String) -> void:
	var list := _read_list()
	var norm := dir.replace("\\", "/")
	if not list.any(func(x: Variant) -> bool: return str(x).to_lower() == norm.to_lower()):
		list.append(norm)
		AppSettings.set_v("ai", "read_folders", list)


func remove_read_folder(dir: String) -> void:
	AppSettings.set_v("ai", "read_folders", _read_list().filter(func(x: Variant) -> bool: return str(x) != dir))
	refresh()


func _refresh_read_folders() -> void:
	for c in read_box.get_children():
		read_box.remove_child(c)
		c.queue_free()
	for p in _read_list():
		var h := HBoxContainer.new()
		read_box.add_child(h)
		var l := Label.new()
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.text = "• " + str(p).replace("/", "\\")
		l.tooltip_text = l.text
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		h.add_child(l)
		_button(h, "Kaldır", remove_read_folder.bind(str(p)))


func refresh() -> void:
	var bridge: AiBridge = app.ai
	toggle.set_pressed_no_signal(bridge.is_running())
	if not bridge.is_running():
		status.text = I18n.t("Durum: kapalı")
	elif bridge.client_names().is_empty():
		status.text = I18n.t("Durum: açık, henüz bağlanan uygulama yok (uygulama ilk komutta bağlanır)")
	else:
		status.text = I18n.t("Durum: bağlı — %s") % ", ".join(bridge.client_names())
	var exe := AiClients.helper_path()
	for id in _rows:
		var st := AiClients.claude_status(exe) if id == "claude" else AiClients.codex_status(exe)
		var row: Dictionary = _rows[id]
		(row["state"] as Label).text = {"": "Bağlı değil", "ok": "Bağlı", "old": "Eski konuma bağlı: yeniden bağlayın"}[st]
		(row["del"] as Button).disabled = st == ""
		if id == "claude":
			if _waiting != "":
				(row["state"] as Label).text = "Claude'un kapanması bekleniyor"
			(row["del"] as Button).disabled = not AiClients.claude_has_entry()
	folder_label.text = AiTools.folder().replace("/", "\\")
	folder_label.tooltip_text = folder_label.text
	_refresh_read_folders()
	refresh_log()


func refresh_log() -> void:
	var lines := PackedStringArray()
	var hist: Array = app.ai.history
	for i in range(hist.size() - 1, maxi(hist.size() - 6, 0) - 1, -1):
		var e: Dictionary = hist[i]
		lines.append("%s  %s  %s  %s" % [e["time"], "✓" if bool(e["ok"]) else "✗", e["tool"], e["client"]])
	log_label.text = "\n".join(lines) if not lines.is_empty() else I18n.t("Henüz komut yok.")
