extends ScrollContainer

const Transport := preload("res://src/ui/kt_llm_chat_transport.gd")
var client: Transport
var cancel_plan: Callable
var body := VBoxContainer.new()
var enabled := CheckButton.new()
var provider := OptionButton.new()
var address: LineEdit
var model: LineEdit
var secret: LineEdit
var use_environment := CheckBox.new()
var remember := CheckBox.new()
var status := Label.new()
var info := Label.new()
var probe := Button.new()
var save := Button.new()
var forget := Button.new()
var request: HTTPRequest
var busy := false


func setup(transport: Transport, cancel: Callable) -> void:
	client = transport
	cancel_plan = cancel
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation",9)
	add_child(body)
	enabled.name = "LlmEnabled"
	enabled.text = "启用大语言模型辅助"
	body.add_child(enabled)
	_label(info)
	provider.name = "LlmProvider"
	provider.add_item("Claude")
	provider.add_item("DeepSeek")
	_row("模型服务",provider)
	address = _field("LlmEndpoint","服务地址","https://服务地址/v1/chat/completions")
	model = _field("LlmModel","模型名称","兼容 Chat Completions 的模型 ID")
	secret = _field("LlmApiKey","API 密钥","仅本次运行")
	secret.secret = true
	secret.context_menu_enabled = false
	use_environment.text = "允许将 WHKT_LLM_API_KEY 用于上方的新地址"
	body.add_child(use_environment)
	use_environment.toggled.connect(func(_on): _refresh())
	remember.name = "RememberLlmKey"
	remember.text = "使用 Windows 凭据保管箱记住密钥（可能随账户同步）"
	remember.visible = OS.get_name() == "Windows"
	body.add_child(remember)
	var note := Label.new()
	_label(note)
	note.text = "测试仅发送一条简短请求。对局会发送战场摘要和候选行动。调用可能计费，请只使用信任的服务。"
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation",10)
	body.add_child(buttons)
	for button in [probe,forget,save]:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size.y = 38
		KTTheme.apply_accent_button(button,KTTheme.COL_BRASS if button == save else KTTheme.COL_MUTED)
		buttons.add_child(button)
	probe.name = "TestLlmConnection"
	probe.text = "测试连接"
	forget.name = "ForgetLlmKey"
	forget.text = "清除密钥"
	save.name = "SaveLlmSettings"
	save.text = "保存设置"
	_label(status)
	status.add_theme_color_override("font_color",KTTheme.COL_GOLD_BRIGHT)
	probe.pressed.connect(_test)
	save.pressed.connect(_save)
	forget.pressed.connect(_forget)
	provider.item_selected.connect(func(_index): _select())
	enabled.toggled.connect(func(_on): _refresh())
	address.text_changed.connect(func(_text):
		use_environment.set_pressed_no_signal(false)
		_refresh()
	)
	model.text_changed.connect(func(_text): _refresh())
	secret.text_changed.connect(func(_text): _refresh())
	client.vault_ready.connect(_refresh)
	visibility_changed.connect(_visibility)
	_visibility()


func _label(label: Label) -> void:
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size",KTTheme.FS_CAPTION)
	label.add_theme_color_override("font_color",KTTheme.COL_MUTED)
	body.add_child(label)


func _row(title: String, control: Control) -> void:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	label.custom_minimum_size.x = 94
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(row)
	row.add_child(label)
	row.add_child(control)


func _field(id: String, title: String, hint: String) -> LineEdit:
	var field := LineEdit.new()
	field.name = id
	field.placeholder_text = hint
	_row(title,field)
	return field


func _service() -> String:
	return "deepseek" if provider.selected == 1 else "claude"


func _visibility() -> void:
	if busy:
		return
	if not is_visible_in_tree():
		_stop_test()
		secret.clear()
		return
	enabled.set_pressed_no_signal(KTSettings.get_value("llm/enabled"))
	provider.select(1 if KTSettings.get_value("llm/provider") == "deepseek" else 0)
	_select()


func _select() -> void:
	var fixed := _service() == "deepseek"
	use_environment.set_pressed_no_signal(false)
	address.text = Transport.DEEPSEEK_ENDPOINT if fixed else KTSettings.get_value("llm/endpoint")
	model.text = Transport.DEEPSEEK_MODEL if fixed else KTSettings.get_value("llm/model")
	secret.clear()
	remember.button_pressed = remember.visible and KTSettings.get_value("llm/remember_"+_service())
	_refresh()


func _key() -> String:
	var entered := secret.text.strip_edges()
	if not entered.is_empty():
		return entered
	# Never silently forward an existing credential to a newly entered URL.
	if _service() == "claude" and address.text.strip_edges() != KTSettings.get_value("llm/endpoint"):
		if use_environment.button_pressed and address.text.strip_edges().begins_with("https://"):
			return OS.get_environment("WHKT_LLM_API_KEY").strip_edges()
		return ""
	return client._request_key(_service())


func _refresh() -> void:
	_stop_test()
	var fixed := _service() == "deepseek"
	var locked := busy or client.restoring
	address.editable = not fixed and not locked
	model.editable = address.editable
	secret.editable = not locked
	use_environment.visible = not fixed and address.text.strip_edges() != KTSettings.get_value("llm/endpoint") and OS.has_environment("WHKT_LLM_API_KEY")
	use_environment.disabled = locked or not secret.text.is_empty()
	for button in [probe,forget,provider,remember]:
		button.disabled = locked
	enabled.disabled = busy
	save.disabled = busy or (client.restoring and enabled.button_pressed)
	info.text = "本地战术 AI 无需联网。启用辅助后保存，才会应用下方的服务和密钥。"
	if enabled.button_pressed:
		info.text = "DeepSeek 不可用时回退到本地 AI。" if fixed else "Claude 请求失败时，如已配置 DeepSeek 会尝试备用服务，最终回退到本地 AI。"
	var stored := not (client.deepseek_session_key if fixed else client.session_key).is_empty()
	secret.placeholder_text = "粘贴密钥，默认仅本次运行"
	if not _key().is_empty() and secret.text.is_empty():
		secret.placeholder_text = "已有密钥，留空沿用" if stored else "已检测到环境变量，留空沿用"
	forget.disabled = locked or not (stored or KTSettings.get_value("llm/remember_"+_service()) or not secret.text.is_empty())
	status.text = "正在读取 Windows 凭据，期间使用本地 AI…" if client.restoring else ""
	if KTSettings.get_value("llm/remember_"+_service()) and not stored and not locked:
		status.text = "无法读取已记住的密钥，请重新输入或清除。"


func _validate() -> bool:
	if not Transport.valid_endpoint(address.text.strip_edges()) or model.text.strip_edges().is_empty():
		status.text = "请填写模型名和完整的 Chat Completions 地址，远程服务须使用 HTTPS。"
		return false
	var key := _key()
	if key.contains("\n") or key.contains("\r") or (key.is_empty() and not address.text.begins_with("http://")):
		status.text = "请输入有效密钥。更改远程地址后需重新输入密钥。"
		return false
	return true


func _save() -> void:
	var service := _service()
	var prefs := {"llm/enabled":enabled.button_pressed, "llm/provider":service}
	if enabled.button_pressed:
		if not _validate():
			return
		var url := address.text.strip_edges()
		var key := _key()
		if remember.button_pressed and key.is_empty():
			status.text = "没有可保存的密钥。"
			return
		var unchanged: bool = remember.button_pressed and KTSettings.get_value("llm/remember_"+service) and secret.text.is_empty() and key == (client.deepseek_session_key if service == "deepseek" else client.session_key)
		if not unchanged and not await _persist(remember.button_pressed,url,key):
			return
		prefs["llm/remember_"+service] = remember.button_pressed
		if service == "claude":
			prefs["llm/endpoint"] = url
			prefs["llm/model"] = model.text.strip_edges()
		client.set_session(service,key)
	cancel_plan.call()
	var result := KTSettings.set_values(prefs)
	_select()
	status.text = "已保存 · " + (provider.get_item_text(provider.selected) if enabled.button_pressed else "本地战术 AI")
	if result != OK:
		status.text = "设置文件写入失败，仅当前运行生效。"


func _persist(keep: bool, url: String, key: String) -> bool:
	if not keep and not KTSettings.get_value("llm/remember_"+_service()):
		return true
	busy = true
	_refresh()
	status.text = "正在更新 Windows 凭据…"
	var result := await Transport.Vault.access(get_tree(),"put" if keep else "remove",_service(),url,key)
	busy = false
	_refresh()
	if not result.get("ok",false):
		status.text = "Windows 凭据操作失败。请检查系统权限，或取消记住后仅在本次运行使用。"
		return false
	return true


func _forget() -> void:
	var service := _service()
	if not await _persist(false,"",""):
		return
	cancel_plan.call()
	client.set_session(service,"")
	KTSettings.set_value("llm/remember_"+service,false)
	_select()
	status.text = "已清除游戏中的密钥。" if client._request_key(service).is_empty() else "已清除游戏中的密钥，系统环境变量仍可用。"


func _stop_test() -> void:
	if is_instance_valid(request):
		request.cancel_request()
		request.queue_free()
		request = null
	probe.disabled = busy or client.restoring


func _test() -> void:
	if not _validate():
		return
	_stop_test()
	request = HTTPRequest.new()
	request.timeout = 15.0
	request.max_redirects = 0
	request.body_size_limit = Transport.MAX_RESPONSE_BYTES
	add_child(request)
	var headers := PackedStringArray(["Content-Type: application/json"])
	if not _key().is_empty():
		headers.append("Authorization: Bearer "+_key())
	var payload := {"model":model.text.strip_edges(),"stream":false,"max_tokens":32,"messages":[{"role":"user","content":"Reply with OK."}]}
	if _service() == "deepseek":
		payload["thinking"] = {"type":"disabled"}
	request.request_completed.connect(_tested.bind(request),CONNECT_ONE_SHOT)
	status.text = "测试中…"
	probe.disabled = true
	if request.request(address.text.strip_edges(),headers,HTTPClient.METHOD_POST,JSON.stringify(payload)) != OK:
		_stop_test()
		status.text = "无法发起请求，请检查地址。"


func _tested(result: int, code: int, _headers: PackedStringArray, data: PackedByteArray, source: HTTPRequest) -> void:
	if request != source:
		return
	_stop_test()
	if result != HTTPRequest.RESULT_SUCCESS:
		status.text = "连接超时，请稍后重试。" if result == HTTPRequest.RESULT_TIMEOUT else "连接失败，请检查网络、地址和证书。"
	elif code < 200 or code >= 300:
		status.text = {401:"密钥无效",403:"访问被拒绝",404:"地址或模型不存在",429:"请求过多或额度不足"}.get(code,"服务返回错误") + "（HTTP %d）" % code
	else:
		var reply = JSON.parse_string(data.get_string_from_utf8())
		var valid := false
		if reply is Dictionary and reply.get("choices") is Array and not reply.choices.is_empty():
			var first = reply.choices[0]
			if first is Dictionary and first.get("message") is Dictionary:
				var content = first.message.get("content")
				valid = content is String and not content.strip_edges().is_empty()
		status.text = "连接成功，模型已响应。请保存设置。" if valid else "返回内容不符合 Chat Completions 格式。"
