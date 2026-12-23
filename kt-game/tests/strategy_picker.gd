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
	engine.state["tp"] = 2
	engine.state["initiative_side"] = "A"
	engine.state["turn_side"] = "A"
	var side_a: Dictionary = engine.state["sides"]["A"]
	var side_b: Dictionary = engine.state["sides"]["B"]
	side_a["cp"] = 3
	side_b["cp"] = 3
	main._refresh_all_ui()
	await process_frame

	var picker := main.find_child("StrategyPicker", true, false) as Control
	_check(picker != null and picker.visible, "Strategy opens its overlay automatically")
	if picker == null:
		print("Strategy picker: %d failed" % failures)
		quit(1)
		return
	var ploy_a := _button(picker, "Ploy_A_indomitus")
	var ploy_b := _button(picker, "Ploy_B_plodding_death")
	_check(ploy_a != null and ploy_a.size.y > ploy_a.size.x and not ploy_a.disabled
		and ploy_b != null and ploy_b.disabled and ploy_a.global_position.y < ploy_b.global_position.y,
		"The active team is above the opposing team with portrait-format cards")

	var space := InputEventKey.new()
	space.keycode = KEY_SPACE
	space.pressed = true
	_button(picker, "ViewStrategyMap").pressed.emit()
	_check(not picker.visible and engine.state["consecutive_strategy_passes"] == 0,
		"Viewing the map leaves strategy unresolved")
	main._unhandled_input(space)
	_check(picker.visible and engine.state["consecutive_strategy_passes"] == 0,
		"On the map, Space reopens the overlay without passing")
	var doctrine := _button(picker, "Ploy_A_doctrine_devastator")
	doctrine.pressed.emit()
	var variants := main.get_node_or_null("StrategyChoices") as PopupMenu
	_check(variants != null and variants.item_count == 4 and engine.state["turn_side"] == "A",
		"Combat Doctrine is one card with a choice of its three effects")
	if variants != null:
		variants.hide()

	_button(picker, "PassStrategy").pressed.emit()
	_check(engine.state["phase"] == "STRATEGY" and engine.state["turn_side"] == "B"
		and engine.state["consecutive_strategy_passes"] == 1, "The first pass hands over the strategic turn")
	await process_frame
	var foe_ploy := _button(picker, "Ploy_B_plodding_death")
	var inactive_ploy := _button(picker, "Ploy_A_indomitus")
	_check(foe_ploy != null and not foe_ploy.disabled and inactive_ploy != null and inactive_ploy.disabled
		and foe_ploy.global_position.y < inactive_ploy.global_position.y, "Hotseat rotates the current side to the top")
	foe_ploy.pressed.emit()
	_check(engine.state["turn_side"] == "A" and engine.state["consecutive_strategy_passes"] == 0
		and side_b["cp"] == 2, "Activating a card spends CP, hands over and resets the pass count")
	_check(str(_button(picker, "Ploy_B_plodding_death").get_meta("status")) == "已激活",
		"A played ploy stays marked on the opposing row")
	_button(picker, "PassStrategy").pressed.emit()
	_check(engine.state["phase"] == "STRATEGY", "One pass after playing a card is insufficient")
	_button(picker, "PassStrategy").pressed.emit()
	var confirm := _button(picker, "ConfirmStrategy")
	_check(engine.state["phase"] == "STRATEGY" and picker.visible and confirm != null and confirm.visible,
		"Two consecutive passes leave the strategy sheet open for confirmation")
	_check(_button(picker, "Ploy_A_indomitus").disabled and _button(picker, "Ploy_B_plodding_death").disabled
		and not engine.use_strategic_ploy("B", "contagion")["ok"] and not engine.pass_strategy("B")["ok"],
		"Strategy cards and actions are locked while awaiting confirmation")
	_check(str(_button(picker, "Ploy_B_plodding_death").get_meta("status")) == "已激活",
		"Played ploys remain marked while awaiting confirmation")
	_button(picker, "ViewStrategyMap").pressed.emit()
	main._unhandled_input(space)
	_check(picker.visible and engine.state["phase"] == "STRATEGY", "Space on the map reopens the completed strategy sheet")
	main._unhandled_input(space)
	_check(engine.state["phase"] == "FIREFIGHT" and engine.state["turn_side"] == "A" and not picker.visible,
		"Space on the completed sheet confirms entry with the initiative holder acting first")
	main._on_undo_pressed()
	_check(picker.visible and engine.state["phase"] == "STRATEGY" and confirm != null and confirm.visible,
		"Undoing entry brings back the confirmation step")
	var undo := InputEventKey.new()
	undo.keycode = KEY_Z
	undo.pressed = true
	main._unhandled_input(undo)
	_check(picker.visible and engine.state["consecutive_strategy_passes"] == 1 and _button(picker, "PassStrategy").visible,
		"Undo on the completed sheet reverses the final pass")

	engine.state["mode"] = "ai"
	engine.state["human_side"] = "B"
	engine.state["phase"] = "STRATEGY"
	engine.state["turn_side"] = "A"
	engine.state["consecutive_strategy_passes"] = 0
	side_a = engine.state["sides"]["A"]
	side_a["tac_op"] = "envoy"
	side_a["tac_revealed"] = false
	main._refresh_all_ui()
	await process_frame
	_check(_button(picker, "Ploy_B_plodding_death").global_position.y < _button(picker, "Ploy_A_indomitus").global_position.y
		and _button(picker, "PassStrategy").disabled and not main._ai_timer.is_stopped(),
		"AI mode keeps the human's team on top and lets the computer continue while the overlay is open")
	_check(_button(picker, "Ploy_A_envoy") == null, "The opposing row does not reveal a secret Envoy selection")
	_button(picker, "ViewStrategyMap").pressed.emit()
	main._unhandled_input(space)
	_check(picker.visible and not main._ai_timer.is_stopped(), "Players can reopen the strategy sheet while their AI opponent acts")
	side_a["tac_op"] = ""
	side_a["cp"] = 0
	engine.state["initiative_side"] = "B"
	engine.state["consecutive_strategy_passes"] = 1
	_button(picker, "ViewStrategyMap").pressed.emit()
	main._run_ai_step()
	_check(not picker.visible and engine.state["phase"] == "STRATEGY", "An AI pass preserves the map view while awaiting confirmation")
	main._unhandled_input(space)
	_check(engine.state["phase"] == "STRATEGY" and picker.visible and confirm != null and confirm.visible
		and not engine.is_ai_turn() and main._ai_timer.is_stopped(), "An AI final pass leaves confirmation to the human player")
	if confirm != null:
		confirm.pressed.emit()
	_check(engine.state["phase"] == "FIREFIGHT" and engine.state["turn_side"] == "B" and not picker.visible,
		"The confirmation button enters firefight following an AI final pass")
	print("Strategy picker: %d failed" % failures)
	quit(1 if failures else 0)


func _button(picker: Control, id: String) -> Button:
	return picker.find_child(id, true, false) as Button


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
