extends SceneTree

const SettingsTab := preload("res://src/ui/kt_llm_settings.gd")
const Client := preload("res://src/ui/kt_llm_chat_transport.gd")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ")+message)
	failures += int(not ok)


func _run() -> void:
	KTSettings._cfg = ConfigFile.new()
	var client := Client.new()
	root.add_child(client)
	var tab := SettingsTab.new()
	root.add_child(tab)
	tab.setup(client,func():pass)
	await process_frame
	_check(tab.secret.secret and not tab.enabled.button_pressed,"Local mode and masked input")
	tab.provider.select(1)
	tab.provider.item_selected.emit(1)
	tab.secret.text = "dummy-deepseek"
	tab.enabled.button_pressed = true
	_check(not tab.address.editable and tab._key() == "dummy-deepseek" and not tab.remember.button_pressed,"Fixed service with session-only key")
	client.set_session("deepseek",tab._key())
	_check(client._deepseek_key()=="dummy-deepseek","DeepSeek takes its own session key")
	tab.provider.select(0)
	tab.provider.item_selected.emit(0)
	tab.address.text = "https://another.example/v1/chat/completions"
	client.set_session("claude","old-secret")
	_check(tab.secret.text.is_empty() and tab._key().is_empty(),"Changed endpoint cannot inherit a previous credential")
	var server := TCPServer.new()
	_check(server.listen(0,"127.0.0.1")==OK,"Loopback fixture")
	if server.is_listening():
		tab.address.text = "http://127.0.0.1:%d/v1/chat/completions" % server.get_local_port()
		tab.secret.text = "dummy-claude"
		tab.model.text = "test"
		for code in [200,401]:
			tab.probe.pressed.emit()
			var peer: StreamPeerTCP
			var bytes := PackedByteArray()
			var done := false
			var deadline := Time.get_ticks_msec()+3500
			while is_instance_valid(tab.request) and Time.get_ticks_msec()<deadline:
				await process_frame
				if peer == null and server.is_connection_available():
					peer = server.take_connection()
				if peer == null or done:
					continue
				peer.poll()
				var n := peer.get_available_bytes()
				if n <= 0:
					continue
				bytes.append_array(peer.get_data(n)[1])
				var text := bytes.get_string_from_utf8()
				var split := text.find("\r\n\r\n")
				if split < 0 or JSON.new().parse(text.substr(split+4)) != OK:
					continue
				done = true
				_check(text.contains("Bearer dummy-claude") and not text.contains("dummy-deepseek") and not text.contains("candidates"),"Probe isolates provider and omits game state")
				var body := JSON.stringify({"choices":[{"message":{"content":"OK"}}]}) if code==200 else "dummy-error"
				peer.put_data(("HTTP/1.1 %d Test\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [code,body.length(),body]).to_utf8_buffer())
			_check(done and tab.status.text.contains("连接成功" if code==200 else "401") and not tab.status.text.contains("dummy"),"Probe reports status %d" % code)
		server.stop()
	_check(not client.is_enabled(),"Testing never enables the live agent")
	# Only use this branch in an isolated Godot user directory.
	if "--isolated-config" in OS.get_cmdline_user_args():
		tab.save.pressed.emit()
		_check(client.is_enabled() and client.session_key=="dummy-claude" and tab.secret.text.is_empty(),"Apply current service without displaying its key")
		tab.provider.select(1)
		tab.provider.item_selected.emit(1)
		tab.save.pressed.emit()
		_check(client.active_provider()=="deepseek" and client.is_enabled() and not FileAccess.get_file_as_string(KTSettings.PATH).contains("dummy-"),"No API keys in settings file")
		tab.forget.pressed.emit()
		_check(not client.is_enabled() and client.session_key=="dummy-claude","Clearing only the chosen service returns to local AI")
		tab.enabled.button_pressed = false
		tab.save.pressed.emit()
		_check(not KTSettings.get_value("llm/enabled"),"Local mode persists")
	quit(int(failures>0))
