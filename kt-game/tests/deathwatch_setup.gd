extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
const DW := "IMP-DW"
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var team := KTData.get_team(DW)
	_check(team.get("operatives", []).size() == 11, "Deathwatch has eleven operative profiles")
	if team.is_empty():
		quit(1)
		return
	var all_ops: Array = team["operatives"]
	for op: Dictionary in all_ops:
		_check(not op["weapons"].is_empty() and KTData.load_tex(op["portrait"]) != null
				and KTData.load_tex(op["cards"][0]) != null, op["name"] + " has weapons, portrait and card")
		_check_miniature(op)
	var bombard := all_ops.filter(func(op): return op["id"] == "dw_bombard")[0] as Dictionary
	var slug: Dictionary = bombard["weapons"].filter(func(w): return w["id"] == "dw_bombard_slug")[0]["rules"]
	_check(slug["piercing"] == 1 and slug["rending"], "Frag cannon shell has Piercing 1 and Rending")
	var roster: Array = ["dw_protector", "dw_blademaster", "dw_bombard", "dw_gunner", "dw_marksman"]
	_check(KTEngine.validate_roster(team, roster)["ok"], "Five operatives without a sergeant is legal")
	_check(not KTEngine.validate_roster(team, ["dw_protector", "dw_blademaster", "dw_bombard", "dw_breacher", "dw_marksman"])["ok"],
			"Two heavy-armour operatives are illegal")
	_check(not KTEngine.validate_roster(team, ["dw_protector", "dw_protector", "dw_bombard", "dw_gunner", "dw_marksman"])["ok"],
			"Deathwatch operative duplicates are illegal")
	_check(not KTEngine.validate_roster(team, roster.slice(0, 4))["ok"], "A four-operative roster cannot be confirmed")
	await _check_ui()
	_check_match("IMP-AOD", "A")
	_check_match("IMP-AOD", "B")
	_check_match("CHAOS-PM", "A")
	_check_match("CHAOS-PM", "B")
	print("Deathwatch setup: %d failed" % failures)
	quit(1 if failures else 0)


func _check_ui() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	(main.find_child("PlayAI", true, false) as Button).pressed.emit()
	(main.find_child("TombWorld", true, false) as Button).pressed.emit()
	(main.find_child("Map_" + KTData.TOMB_WORLD_MAP_ID, true, false) as Button).pressed.emit()
	var row := main.find_child("Team_A_" + DW, true, false) as Control
	_check(row != null and main.find_child("Team_B_" + DW, true, false) != null,
			"The AI menu offers Deathwatch for either side")
	var choose := InputEventMouseButton.new()
	choose.pressed = true
	choose.button_index = MOUSE_BUTTON_LEFT
	row.gui_input.emit(choose)
	(main.find_child("StartMatch", true, false) as Button).pressed.emit()
	await create_timer(0.72).timeout
	_check(main.engine.state["sides"]["A"]["team_id"] == DW, "Starting with the selected teams configures the engine")
	main.engine.state["mode"] = "hotseat"
	main.engine.state["setup"]["first_side"] = "A"
	main.engine.state["setup"]["select_side"] = "A"
	main.engine.state["turn_side"] = "A"
	main._hotseat_last_actor = "A"
	main.engine.choose_drop_zone(false)
	main._refresh_all_ui()
	await process_frame
	var picker := main.get_node("RosterPicker") as Control
	_check(picker.visible and picker.find_child("Section_heavy", true, false) != null,
			"Deathwatch opens a modal with a heavy armour section")
	var card := picker.find_child("Operative_dw_bombard", true, false) as Control
	var draft := main._roster_pick.duplicate()
	var click := InputEventMouseButton.new()
	click.pressed = true
	click.button_index = MOUSE_BUTTON_LEFT
	card.gui_input.emit(click)
	click.double_click = true
	card.gui_input.emit(click)
	_check(main._card_lightbox.visible and main._roster_pick == draft, "Double-click views the card without changing the roster")
	_check(main._card_lightbox._body_lbl.visible and main._card_lightbox._body_lbl.text.contains("撕裂"),
			"The card detail exposes the updated frag cannon profile")
	await _capture("deathwatch-detail")
	main._card_lightbox.hide()
	click.double_click = false
	card.gui_input.emit(click)
	var confirm := picker.find_child("ConfirmRoster", true, false) as Button
	_check(main._roster_pick.size() == 4 and confirm.disabled, "A single click changes the draft and gates confirmation")
	main._confirm_roster_pick()
	_check(main.engine.state["phase"] == "SELECT" and main.engine.setup_side() == "A",
			"An incomplete draft cannot advance even via the confirmation handler")
	(picker.find_child("ViewMap", true, false) as Button).pressed.emit()
	_check(not picker.visible and main.engine.state["phase"] == "SELECT", "The player can check the map without confirming")
	var key := InputEventKey.new()
	key.keycode = KEY_SPACE
	key.pressed = true
	main._unhandled_input(key)
	_check(picker.visible and main.engine.state["phase"] == "SELECT" and main._roster_pick == draft.filter(func(id): return id != "dw_bombard"),
			"Space at the map reopens the preserved draft and does not submit it")
	card.gui_input.emit(click)
	var selected := main._roster_pick.duplicate()
	await _capture("deathwatch-roster")
	confirm.pressed.emit()
	_check(main.engine.setup_side() == "B" and main.engine.state["setup"]["rosters"]["A"] == selected
			and not picker.visible and main._needs_hotseat_curtain(),
			"A legal confirmation hands off to the other side")
	main._ack_hotseat_curtain()
	confirm.pressed.emit()
	_check(main.engine.state["phase"] == "ROSTER_REVEAL" and picker.visible,
			"Both rosters are revealed before the equipment stage")
	if main.engine.state["phase"] == "ROSTER_REVEAL":
		await _check_equipment_ui(main, picker)
	main.queue_free()
	await process_frame


func _check_miniature(op: Dictionary) -> void:
	var mini := Node3D.new()
	var pivot := Node3D.new()
	mini.add_child(pivot)
	var result := KTModels3D._build_painted_mini(mini, pivot, {"op_id": op["id"]}, float(op["base_mm"]) / 50.8, 0.2)
	var material: StandardMaterial3D = result.get("standee_mat")
	var display_mesh: MeshInstance3D = result.get("standee_mesh")
	_check(bool(result.get("is_model", false)) and display_mesh != null and display_mesh.mesh.get_aabb().size.y > 1.5
			and material != null and material.albedo_texture != null, op["name"] + " uses a textured 3D tabletop mesh")
	mini.free()


func _check_equipment_ui(main: MainGame, reveal: Control) -> void:
	var engine := main.engine
	var five := ["dw_rule_3", "dw_rule_4", "dw_rule_5", "dw_rule_6", "UNI-EQ-explosivegrenades"]
	_check(reveal.find_child("Section_A", true, false) != null and reveal.find_child("Section_B", true, false) != null,
			"The reveal shows both sides' confirmed operatives")
	_check(not engine.confirm_equipment("A", five)["ok"], "Equipment cannot be submitted before acknowledging the reveal")
	await _capture("deathwatch-reveal")
	(reveal.find_child("ConfirmRoster", true, false) as Button).pressed.emit()
	_check(engine.state["phase"] == "EQUIP" and main._needs_hotseat_curtain(),
			"Acknowledging the public reveal brings back the private hotseat handoff")
	main._ack_hotseat_curtain()
	var equipment := main.get_node_or_null("EquipmentPicker") as Control
	_check(equipment != null and equipment.visible, "Equipment opens in a full-screen selection overlay")
	if equipment == null:
		return
	var select_card := InputEventMouseButton.new()
	select_card.pressed = true
	select_card.button_index = MOUSE_BUTTON_LEFT
	for id: String in five:
		var card := equipment.find_child("Equipment_" + id, true, false) as Control
		_check(card != null, "Equipment card is available for " + id)
		if card != null:
			card.gui_input.emit(select_card)
	_check(main._equip_pick.size() == 5, "A roster with the Watch Sergeant can select five equipment options")
	var grenade_card := equipment.find_child("Equipment_UNI-EQ-explosivegrenades", true, false) as Control
	var mix := grenade_card.find_child("GrenadeMix", true, false) as OptionButton
	mix.select(2)
	mix.item_selected.emit(2)
	var first_card := equipment.find_child("Equipment_dw_rule_3", true, false) as Control
	first_card.gui_input.emit(select_card)
	select_card.double_click = true
	first_card.gui_input.emit(select_card)
	_check(main._card_lightbox.visible and main._equip_pick == five,
			"Double-clicking an equipment card shows its rule without changing the draft")
	main._card_lightbox.hide()
	var six := five + ["UNI-EQ-mines"]
	_check(not engine.confirm_equipment("A", six)["ok"], "A sixth equipment choice is rejected")
	(equipment.find_child("ViewMap", true, false) as Button).pressed.emit()
	_check(not equipment.visible and engine.state["phase"] == "EQUIP", "Viewing the map pauses equipment selection")
	var key := InputEventKey.new()
	key.keycode = KEY_SPACE
	key.pressed = true
	main._unhandled_input(key)
	_check(equipment.visible and main._equip_pick == five and mix.get_selected_metadata() == "krak2"
			and not engine.state["setup"]["equip_done"]["A"], "Space reopens the draft and grenade mix without submitting")
	await _capture("deathwatch-equipment")
	(equipment.find_child("ConfirmEquipment", true, false) as Button).pressed.emit()
	_check(not equipment.visible and main._needs_hotseat_curtain() and engine.state["setup"]["equipment"]["A"] == five,
			"Five confirmed choices are stored while the other side's draft stays private")
	_check(engine.state["setup"]["grenade_mix"]["A"]["explosive"] == "krak2", "Equipment confirmation stores the grenade mix")
	main._ack_hotseat_curtain()
	_check(main._equip_pick == engine.default_equipment("B") and not main._equip_pick.has("dw_rule_3"),
			"The other side sees only its own equipment draft")
	(equipment.find_child("ConfirmEquipment", true, false) as Button).pressed.emit()
	_check(engine.state["phase"] == "EQUIPMENT_REVEAL" and equipment.visible,
			"Both equipment confirmations open the public equipment reveal")
	if engine.state["phase"] == "EQUIPMENT_REVEAL":
		var section_a := equipment.find_child("Section_A", true, false)
		var section_b := equipment.find_child("Section_B", true, false)
		_check(section_a != null and section_b != null and section_a.find_child("Equipment_dw_rule_3", true, false) != null,
				"The reveal shows the chosen equipment under both sides")
		var grenade := section_a.find_child("Equipment_UNI-EQ-explosivegrenades", true, false)
		var public_mix := grenade.find_child("RevealedMix", true, false) as Label
		_check(public_mix != null and public_mix.text == "穿甲 ×2", "Revealed grenades show their confirmed allocation")
		_check(not engine.choose_tac_op("A", engine.default_tac_op("A"))["ok"], "Tactical ops wait for the equipment reveal")
		(equipment.find_child("ViewMap", true, false) as Button).pressed.emit()
		_check(not equipment.visible and engine.state["phase"] == "EQUIPMENT_REVEAL", "The revealed equipment can be closed to view the map")
		main._unhandled_input(key)
		_check(equipment.visible and engine.state["phase"] == "EQUIPMENT_REVEAL", "Returning from the map reopens the equipment reveal")
		await _capture("deathwatch-equipment-reveal")
		(equipment.find_child("ConfirmEquipment", true, false) as Button).pressed.emit()
		_check(engine.state["phase"] == "TACOP", "Acknowledging revealed equipment opens tactical ops")
	engine.auto_deploy_all()
	main._killzone.sync_visual_positions(true)
	var expect_models: bool = KTSettings.get_value("board/mini_style") == "model"
	var rendered := 0
	for op: Dictionary in engine.state["operatives"]:
		if op["team_id"] == DW and op["deployed"]:
			var token: Dictionary = main._killzone._op_nodes.get(op["uid"], {})
			if not token.is_empty() and bool(token.get("is_model", false)) == expect_models:
				rendered += 1
	_check(rendered == 5, "The board renders all five deployed Deathwatch tokens in the current miniature style")
	var engine_without := KTEngine.new(12)
	engine_without.start_match("ai", "A", "sharpshooter", "dueller", KTData.DEFAULT_MAP_ID,
			{"A": DW, "B": "CHAOS-PM"})
	engine_without.state["human_side"] = engine_without.setup_side()
	engine_without.choose_drop_zone(false)
	for _i in range(2):
		var side := engine_without.setup_side()
		var roster := engine_without.default_roster(side)
		if side == "A":
			roster[0] = "dw_disruptor"
		_check(engine_without.confirm_roster(side, roster)["ok"], "The roster without the Watch Sergeant is accepted")
	_check(engine_without.equipment_limit("A") == 4, "Without the Watch Sergeant, the equipment limit is four")
	_check(engine_without.state["phase"] == "ROSTER_REVEAL" and not engine_without.is_ai_turn(),
			"A computer opponent cannot acknowledge the roster reveal for the human player")
	engine_without.confirm_roster_reveal()
	if engine_without.setup_side() == "B":
		engine_without.confirm_equipment("B", [])
	_check(not engine_without.confirm_equipment("A", five)["ok"] and engine_without.confirm_equipment("A", five.slice(0, 4))["ok"],
			"Without the Watch Sergeant, the engine permits four choices and rejects five")


func _check_match(opponent: String, deathwatch_side: String) -> void:
	var engine := KTEngine.new(19)
	var picks := {"A": DW, "B": opponent} if deathwatch_side == "A" else {"A": opponent, "B": DW}
	engine.callv("start_match", ["hotseat", "A", "sharpshooter", "dueller", KTData.TOMB_WORLD_MAP_ID, picks])
	engine.auto_setup()
	_check(engine.state["deploy"]["groups"][deathwatch_side] == [2, 2, 1], "Deathwatch deploys in groups of 2 / 2 / 1")
	_check(engine.equipment_limit(deathwatch_side) == 5, "The selected sergeant adds an equipment option")
	engine.auto_deploy_all()
	_check(engine.state["operatives"].size() == 11 and engine.state["phase"] == "INITIATIVE", "A 5 vs 6 match completes deployment")
	engine.auto_initiative()
	for i in range(2):
		var side: String = engine.state["turn_side"]
		engine.choose_primary_op(side, "kill")
	for i in range(2):
		engine.pass_strategy(engine.state["turn_side"])
	_check(engine.state["phase"] == "FIREFIGHT", "Deathwatch vs " + opponent + " reaches firefight")
	var options := engine.get_strategic_ploy_options(deathwatch_side)
	_check(options.size() == 5 and options.any(func(option): return option["id"] == "know_no_fear"), "Deathwatch offers its own strategic ploys")
	var operative: Dictionary = engine.state["operatives"].filter(func(op): return op["side"] == deathwatch_side)[0]
	operative["charged_this_tp"] = true
	_check(not engine.use_firefight_ploy(deathwatch_side, "shock_assault", operative["uid"])["ok"],
			"Deathwatch cannot spend CP on an Angels of Death firefight ploy")


func _capture(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			await RenderingServer.frame_post_draw
			var path := arg.trim_prefix("--capture-dir=").path_join(name + ".png")
			_check(root.get_texture().get_image().save_png(path) == OK, "Captured " + name)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print(("PASS: " if ok else "FAIL: ") + message)
