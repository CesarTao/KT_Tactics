extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	main._sel_mode = "hotseat"
	main._season = 2026 if "--2026" in OS.get_cmdline_user_args() else 2025
	main._sel_teams = {"A": "XEN-HOA", "B": "IMP-DW"}
	main._title_overlay.hide()
	main._start_new_battle()
	await process_frame
	while main._rule_dice.visible:
		main._rule_dice.advance()
		await create_timer(0.95).timeout
		main._rule_dice.advance()
	var engine := main.engine
	engine.choose_drop_zone(false)
	for _pick in range(2):
		var side := engine.setup_side()
		engine.confirm_roster(side, engine.default_roster(side))
	engine.confirm_roster_reveal()
	for _pick in range(2):
		engine.confirm_equipment(engine.setup_side(), [])
	engine.confirm_equipment_reveal()
	var first := engine.setup_side()
	main._hotseat_last_actor = first
	main._refresh_all_ui()
	await process_frame
	await process_frame
	var picker := main.get_node_or_null("TacOpPicker") as Control
	_check(picker != null and picker.is_visible_in_tree(), "The tactical op stage opens a full-screen selector")
	if picker == null:
		quit(1)
		return

	var confirm := picker.find_child("ConfirmTacOp", true, false) as Button
	var map := picker.find_child("ViewMap", true, false) as Button
	var scroll := picker.find_child("TacOpScroll", true, false) as Control
	var options := engine.tac_op_options(first)
	_check(options.size() == 6, "The player's team offers exactly six tactical ops")
	_check(KTEngine.tac_op_catalog(main._season).all(func(entry): return KTData.load_tex(entry.get("card", "")) != null),
		"The whole tactical op catalog has matching extracted card art")
	for entry in options:
		var card := picker.find_child("TacOp_" + str(entry["id"]), true, false) as Control
		var face := card.find_child("CardFace", true, false) as TextureRect
		_check(card.is_visible_in_tree() and face.texture != null and scroll.get_global_rect().encloses(card.get_global_rect()),
			"The rulebook card fits in the sheet: " + str(entry["id"]))
	var id: String = options[0]["id"]
	var card := picker.find_child("TacOp_" + id, true, false) as Control
	_check(confirm.disabled, "Confirmation requires a selection")
	confirm.pressed.emit()
	_check(engine.tac_op_of(first).is_empty(), "An empty submission cannot advance the game")
	_select(card)
	_check(not confirm.disabled and engine.tac_op_of(first).is_empty(), "One click highlights an uncommitted draft")

	map.pressed.emit()
	_check(not picker.visible and engine.state["phase"] == "TACOP", "The map button hides the sheet and keeps the phase")
	_key(main, KEY_SPACE)
	_check(picker.visible and not confirm.disabled and engine.tac_op_of(first).is_empty(), "Space on the map reopens the preserved selection")
	_select(card, true)
	_check(main._card_lightbox.visible and main._card_lightbox._card_tex_rect.texture != null,
		"Double-click opens the extracted rulebook card")
	_key(main, KEY_ESCAPE)
	_check(picker.visible and not confirm.disabled, "Closing the card preserves the selected draft")

	confirm.pressed.emit()
	var second := engine.setup_side()
	_check(engine.tac_op_of(first) == id and engine.tac_op_of(second).is_empty() and not picker.visible,
		"Only confirmation commits the first pick and hides the other player's sheet during handoff")
	_key(main, KEY_SPACE)
	_check(picker.visible and confirm.disabled, "The second player begins with a fresh draft")
	await process_frame
	await process_frame
	id = str(engine.tac_op_options(second)[0]["id"])
	_select(picker.find_child("TacOp_" + id, true, false) as Control)
	_key(main, KEY_SPACE)
	_check(engine.tac_op_of(second) == id and engine.state["phase"] == "DEPLOY" and not picker.visible,
		"Both players must confirm before deployment")

	engine.pop_undo()
	engine.state["mode"] = "ai"
	engine.state["human_side"] = first
	main._refresh_all_ui()
	_check(not picker.visible and engine.is_ai_turn(), "The private picker stays hidden during the AI's selection")
	main._run_ai_step()
	_check(engine.tac_op_of(second) == engine.default_tac_op(second) and engine.state["phase"] == "DEPLOY",
		"The AI can pick and advance without a player dialog")
	main.queue_free()
	await process_frame
	print("Tactical op picker: %d failed" % failures)
	quit(1 if failures else 0)


func _select(card: Control, double_click := false) -> void:
	var position := card.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = position
	root.push_input(motion, true)
	var event := InputEventMouseButton.new()
	event.position = position
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.double_click = double_click
	root.push_input(event, true)
	var release := event.duplicate() as InputEventMouseButton
	release.pressed = false
	release.double_click = false
	root.push_input(release, true)


func _key(main: MainGame, code: Key) -> void:
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = code
	main._unhandled_input(event)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print(("PASS: " if ok else "FAIL: ") + message)
