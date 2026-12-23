extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1600, 960)
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	main._title_overlay.hide()
	var engine := main.engine
	engine.start_match("hotseat")
	engine.auto_deploy_all()
	engine.state["phase"] = "STRATEGY"
	engine.state["turn_side"] = "A"
	main._hotseat_last_actor = "A"
	main._refresh_all_ui()
	var picker := main.find_child("PrimaryOpPicker", true, false) as Control
	_check(picker != null and picker.visible, "The first primary op choice opens a card picker")
	if picker == null:
		quit(1)
		return
	var choices := picker.find_children("PrimaryOp_*", "PanelContainer", true, false)
	_check(choices.size() == 3, "The picker offers three primary op cards")
	await process_frame
	var frame := picker.find_child("PickerFrame", true, false) as Control
	var scroll := picker.find_child("PrimaryOpScroll", true, false) as ScrollContainer
	_check(frame != null and frame.get_global_rect().get_center().is_equal_approx(picker.get_global_rect().get_center())
		and frame.size.x < picker.size.x * 0.6 and frame.size.y < picker.size.y * 0.6,
		"The primary choice frame is compact and centered")
	_check(scroll != null and not scroll.get_v_scroll_bar().visible and choices.all(
		func(option: Control): return scroll.get_global_rect().encloses(option.get_global_rect())),
		"All three primary cards fit entirely within the compact frame")
	for card in choices:
		var face := card.find_child("CardFace", true, false) as TextureRect
		_check(face != null and face.texture != null, str(card.name) + " has the original rulebook face")
	var confirm := picker.find_child("ConfirmPrimaryOp", true, false) as Button
	_check(confirm != null and confirm.disabled, "An empty primary selection cannot be confirmed")
	var card := picker.find_child("PrimaryOp_key", true, false) as Control
	if card == null or confirm == null:
		quit(1)
		return
	card.gui_input.emit(_click())
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	main._unhandled_input(escape)
	_check(not picker.visible and engine.needs_primary_op("A"), "Going to the map keeps the primary step pending")
	var space := InputEventKey.new()
	space.keycode = KEY_SPACE
	space.pressed = true
	main._unhandled_input(space)
	_check(picker.visible and not confirm.disabled, "Reopening restores the unconfirmed card")
	main._unhandled_input(space)
	_check(engine.state["sides"]["A"]["primary_op"] == "key" and engine.state["turn_side"] == "B" and not picker.visible,
		"Confirming advances exactly once and hides the picker for the next side")
	main._open_scoreboard()
	_check(main._scoreboard.find_children("*PrimaryOpCard", "", true, false).is_empty(),
		"No private primary card is visible during the handoff")
	main._close_scoreboard()
	main._ack_hotseat_curtain()
	var kill_card := picker.find_child("PrimaryOp_kill", true, false) as Control
	_check(picker.visible and confirm.disabled, "The next player starts with an empty draft")
	kill_card.gui_input.emit(_click())
	confirm.pressed.emit()
	_check(engine.state["sides"]["B"]["primary_op"] == "kill", "The next player can confirm a separate primary card")

	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "A"
	main._refresh_all_ui()
	main._open_scoreboard()
	await process_frame
	var own := main._scoreboard.find_child("APrimaryOpCard", true, false) as Control
	var tac := main._scoreboard.find_child("ATacOpCard", true, false) as Control
	_check(own != null and tac != null and own.global_position.x >= tac.get_global_rect().end.x
		and main._scoreboard.find_child("BPrimaryOpCard", true, false) == null,
		"The scoreboard shows only your card to the right of your tac card")
	var inspect := main._scoreboard.find_child("APrimaryOpInspect", true, false) as Button
	if inspect != null:
		inspect.pressed.emit()
		_check(main._card_lightbox.visible, "Clicking the primary card inspects the original")
		main._unhandled_input(escape)
	main._close_scoreboard()

	engine.state["mode"] = "ai"
	engine.state["human_side"] = "B"
	main._open_scoreboard()
	_check(main._scoreboard.find_child("BPrimaryOpCard", true, false) != null
		and main._scoreboard.find_child("APrimaryOpCard", true, false) == null,
		"AI matches always use the human's perspective, even on the AI turn")
	main.queue_free()
	await process_frame
	print("Primary op picker: %d failed" % failures)
	quit(1 if failures else 0)


func _click() -> InputEventMouseButton:
	var click := InputEventMouseButton.new()
	click.pressed = true
	click.button_index = MOUSE_BUTTON_LEFT
	return click


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
