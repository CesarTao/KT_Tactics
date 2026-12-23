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
	var engine := main.engine
	engine.start_match("hotseat")
	engine.auto_deploy_all()
	var att: Dictionary = engine.state["operatives"][0]
	var def: Dictionary = engine.state["operatives"][6]
	main._title_overlay.hide()
	var ranged := {"name": "测试武器", "id": "test", "attacks": 4, "hit": 3, "normal_dmg": 3, "crit_dmg": 4,
		"rules": {"balanced": true, "ceaseless": true, "relentless": true}}
	var modal := main._dice_modal
	var operations: Array[Dictionary] = []
	modal.combat_operation.connect(func(side, title, summary, details):
		operations.append({"side": side, "title": title, "summary": summary, "details": details}))
	engine.state["sides"][att["side"]]["cp"] = 3
	engine.state["sides"][def["side"]]["cp"] = 2
	var shooting := KTCombat.create_shooting_session(att, def, ranged, {"cover": "none"}, engine.state, engine.rng, false, true)
	modal.open_shooting(engine, shooting)
	_check(modal.find_child("CombatResolution", true, false) != null, "Combat opens the dual-pool resolution sheet")
	await process_frame
	var frame := modal._sheet.find_child("CombatWindow", true, false) as Control
	var viewport := modal.get_viewport_rect()
	_check(frame != null and frame.get_global_rect().get_center().distance_to(viewport.get_center()) < 2.0
		and frame.size.x > viewport.size.x * 0.85 and frame.size.y > viewport.size.y * 0.85,
		"The combat window is centered and uses most of the viewport")
	_check(shooting["atk_dice"].is_empty() and modal._sheet.find_child("RollDefence", true, false) == null,
			"Defence cannot roll while the attacker has still not thrown dice")
	_check(_text(modal._sheet, "AttackCP") == "剩余 3 CP" and _text(modal._sheet, "DefenceCP") == "剩余 2 CP",
		"Both sides see their actual remaining CP before rolling")
	var tray := modal._sheet.find_child("AttackRollTray", true, false) as Control
	_check(tray != null and tray.visible and tray.get("prepared_count") == 4, "Attack shows four pre-roll models")
	if tray != null:
		var models := tray.get("_tray") as KTDice3D
		_check(models != null and models._dice_entries.size() == 4 and models.get_viewport().get_camera_3d() != null,
			"The prepared tray contains four 3D models in a renderable viewport")
		var first := models._dice_entries[0]["node"] as Node3D
		var starting_position := first.position
		var rng_before := engine.rng.state
		_shake_tray(tray)
		_check(first.position != starting_position and shooting["atk_dice"].is_empty() and engine.rng.state == rng_before,
			"Shaking moves the models while leaving the attack and game RNG untouched")
		_tray_button(tray, false)
		_check(models._dice_entries.map(func(entry): return entry["val"]) == shooting["atk_dice"].map(func(die): return die["val"]),
			"The throw animation lands on the engine's rolled faces")
	else:
		_click(modal._sheet, "RollAttack")
	_check(shooting["step"] == "attack_reroll" and shooting["atk_dice"].size() == 4, "The attacking player rolls on click")
	var animated := modal._sheet.find_child("Die0", true, false) as KTWidgets.GraphicDie
	_check(animated != null and animated._roll_timer > 0.0, "The sheet plays the existing GraphicDie roll animation")
	var saved := var_to_str(shooting)
	_click(modal, "ViewCombatMap")
	_check(modal.visible and not modal._sheet.visible and _enabled(modal, "ReturnToCombat"), "The map can be viewed without leaving the combat modal")
	_click(modal, "ReturnToCombat")
	_check(modal._sheet.visible and var_to_str(shooting) == saved, "Returning to combat preserves the exact dice and step")
	for i in range(4):
		shooting["atk_dice"][i]["val"] = [2, 2, 4, 6][i]
	modal._rebuild_ui()
	_click(modal._sheet, "SelectFace2")
	_check(modal._selected_dice == [0, 1] and not _enabled(modal._sheet, "Reroll_balanced")
			and _enabled(modal._sheet, "Reroll_ceaseless"), "Same-face selection enables Ceaseless but not single-die rerolls")
	_click(modal._sheet, "Reroll_ceaseless")
	_check(shooting["atk_dice"][0]["rerolled"] and shooting["atk_dice"][1]["rerolled"]
			and not shooting["atk_dice"][2]["rerolled"], "Ceaseless rerolls only the selected face")
	_check(modal._sheet.find_child("SelectAll", true, false) == null, "The select-all shortcut has been removed")
	modal._select_sheet_dice("atk_dice", [2, 3])
	_check(_enabled(modal._sheet, "Reroll_relentless"), "A valid selection can still reroll across faces")
	_click(modal._sheet, "Reroll_relentless")
	_check(shooting["atk_dice"][2]["rerolled"] and shooting["atk_dice"][3]["rerolled"], "Relentless may reroll multiple different faces")
	modal._lock_shooting()
	_check(shooting["step"] == "defence_pending" and shooting["def_dice"].is_empty(), "Locking attacks opens a separate defender roll")
	var defence_tray := modal._sheet.find_child("DefenceRollTray", true, false) as Control
	_check(defence_tray != null and defence_tray.visible and defence_tray.get("prepared_count") == 3,
		"The defender sees only their own unrolled pool")
	_click(modal._sheet, "RollDefence")
	_check(shooting["step"] == "defence_roll" and shooting["def_dice"].size() == 3, "Defence rolls on its own click")
	modal.on_tabletop_die_clicked("def_dice", 0)
	var cp_before: int = engine.state["sides"][def["side"]]["cp"]
	_click(modal._sheet, "Reroll_cp")
	_check(shooting["def_dice"][0]["rerolled"] and engine.state["sides"][def["side"]]["cp"] == cp_before - 1,
			"A defensive CP reroll spends the defending player's CP")
	_check(not operations.is_empty() and operations[-1]["side"] == def["side"]
		and operations[-1]["title"].contains("指挥重投") and str(operations[-1]["details"]).contains("CP 2 → 1"),
		"Battle timeline credits a defensive reroll and CP spending to the defender")
	_check(_text(modal._sheet, "DefenceCP") == "剩余 1 CP" and _text(modal._sheet, "AttackCP") == "剩余 3 CP",
		"CP in the combat header refreshes immediately for the paying side")
	modal._select_sheet_dice("def_dice", [1])
	_click(modal._sheet, "Reroll_cp")
	_check(shooting["def_dice"][1]["rerolled"] and _text(modal._sheet, "DefenceCP") == "剩余 0 CP"
		and not _enabled(modal._sheet, "Reroll_cp") and "command_reroll" not in engine.state["sides"][def["side"]]["used_ploys_tp"],
		"A second Command Reroll works and disappears at zero CP without marking a ploy")
	_check_forecast(engine, att, def, ranged)
	var piercing := ranged.duplicate(true)
	piercing["keywords"] = ["范围 8\"", "过热", "穿刺 1", "平衡"]
	piercing["rules"]["piercing"] = 1
	modal.open_shooting(engine, KTCombat.create_shooting_session(att, def, piercing,
		{"cover": "none", "point_blank": true, "vantage_accurate": 1}, engine.state, engine.rng, false, true))
	_check(_text(modal._sheet, "AttackWeaponStats") == "攻击骰 4　命中 4+　普通伤害 3　关键伤害 4"
		and _text(modal._sheet, "AttackWeaponRules") == "范围 8\"  /  过热  /  穿刺 1  /  平衡",
		"Shooting shows the total attack dice, effective hit, damage and weapon keywords before rolling")
	var defence_weapon_stats := modal._sheet.find_child("DefenceWeaponStats", true, false) as Label
	_check(defence_weapon_stats != null and not defence_weapon_stats.visible,
		"A shooting defender only shows their defence profile")
	var attack_tags: Array = modal._combat_pane(true, att, true)["tags"]
	var defence_tags: Array = modal._combat_pane(false, def, true)["tags"]
	_check("平衡" in attack_tags and "穿刺 1" in defence_tags and "穿刺 1" not in attack_tags
		and "范围 8\"" not in attack_tags and "过热" not in attack_tags, "Range and Hot stay out of attack modifiers, with Piercing on the defensive side")

	var defending_weapon := ranged.duplicate(true)
	defending_weapon.merge({"name": "反击短刀", "hit": 4, "normal_dmg": 2, "crit_dmg": 3, "keywords": ["平衡"]}, true)
	var melee := KTCombat.create_melee_session(att, def, ranged, defending_weapon, engine.state, engine.rng, true)
	modal.open_melee(engine, melee)
	_check(modal.find_child("AttackDice", true, false) != null and melee["att"]["rolls"].is_empty(), "Melee opens with both trays unrolled")
	_check(_text(modal._sheet, "AttackWeaponStats") == "攻击骰 4　命中 3+　普通伤害 3　关键伤害 4"
		and _text(modal._sheet, "DefenceWeaponStats") == "攻击骰 4　命中 4+　普通伤害 2　关键伤害 3"
		and _text(modal._sheet, "DefenceWeaponRules") == "平衡",
		"Both melee columns show the profile of the weapon used by that fighter")
	_check(tray != null and tray.visible and tray.get("prepared_count") == 4, "Melee uses the same prepared 3D tray")
	_click(modal._sheet, "RollAttack")
	_check(melee["step"] == "melee_defence_pending" and melee["att"]["rolls"].size() == 4, "Melee attacker throws first")
	_click(modal._sheet, "RollDefence")
	_check(melee["step"] == "melee_reroll" and melee["reroll_turn"] == "att", "Attack starts the reroll sequence")
	_check(not KTCombat.reroll_combat_dice(melee, "def", [0], "balanced", engine.state, engine.rng)["ok"], "Out-of-turn rerolls are rejected")
	modal._select_sheet_dice("att", [0])
	_click(modal._sheet, "Reroll_cp")
	_click(modal._sheet, "PassReroll")
	modal._select_sheet_dice("att", [1])
	_click(modal._sheet, "Reroll_cp")
	_check(melee["att"]["rolls"][0]["rerolled"] and melee["att"]["rolls"][1]["rerolled"]
		and _text(modal._sheet, "AttackCP") == "剩余 1 CP" and melee["reroll_turn"] == "def" and melee["reroll_passes"] == 0,
		"Repeated melee Command Rerolls each pay CP, alternate control and clear previous passes")
	modal._select_sheet_dice("def", [0])
	_click(modal._sheet, "Reroll_balanced")
	_check(melee["reroll_turn"] == "att" and melee["reroll_passes"] == 0 and melee["def"]["rolls"][0]["rerolled"], "A reroll alternates control and clears previous passes")
	_click(modal._sheet, "PassReroll")
	_check(melee["step"] == "melee_reroll" and melee["reroll_turn"] == "def", "One pass leaves the reroll phase open")
	for pool: String in ["att", "def"]:
		for i in range(4):
			melee[pool]["rolls"][i]["val"] = [6, 5, 5, 1][i]
	melee["att"]["rules"]["shock"] = true
	_click(modal._sheet, "PassReroll")
	_check(melee["step"] == "duel" and melee["turn"] == "attacker", "Two consecutive passes hand control to the original melee duel")
	att["wounds_cur"] = att["wounds_max"]
	def["wounds_cur"] = def["wounds_max"]
	_check(modal._combat_pane(true, att, false)["dice"].size() == 3, "Entering the exchange shows only retained melee successes")
	modal._run_human_melee_step("strike_crit")
	var attacking_dice: Array = modal._combat_pane(true, att, false)["dice"]
	var defending_dice: Array = modal._combat_pane(false, def, false)["dice"]
	_check(attacking_dice.size() == 2 and attacking_dice.all(func(d): return d["kind"] == "norm")
		and defending_dice.size() == 2 and defending_dice.any(func(d): return d["kind"] == "crit"),
		"A strike removes the spent die and Shock removes the opponent's die")
	modal._run_human_melee_step("parry_norm")
	_check(modal._combat_pane(true, att, false)["dice"].size() == 1 and modal._combat_pane(false, def, false)["dice"].size() == 1,
		"A parry removes the used die and the blocked die")
	await _check_automatic_combat(modal, engine, att, def, ranged)
	print("Combat resolution: %d failed" % failures)
	quit(1 if failures else 0)


func _check_forecast(engine: KTEngine, att: Dictionary, def: Dictionary, ranged: Dictionary) -> void:
	var shot := KTCombat.create_shooting_session(att, def, ranged, {"cover": "none"}, engine.state, engine.rng, false)
	shot["atk_dice"] = [{"val": 4, "locked": false}]
	shot["normal_dmg"] = 2
	shot["def_save"] = 3
	shot["def_crit_save"] = 6
	def["wounds_cur"] = 2
	var rng_state := engine.rng.state
	var original := var_to_str(engine.state)
	var forecast := KTCombat.shooting_forecast(shot, engine.state)
	_check(is_equal_approx(forecast["damage"], 2.0 / 27.0) and is_equal_approx(forecast["kill"], 1.0 / 27.0),
			"One two-damage hit versus three 3+ saves has exact expected damage and kill chance")
	_check(engine.rng.state == rng_state and var_to_str(engine.state) == original and shot["step"] == "attack_reroll",
			"Forecasting leaves the current pool, RNG and match state untouched")


func _check_automatic_combat(modal: DiceCombatModal, engine: KTEngine, att: Dictionary, def: Dictionary, ranged: Dictionary) -> void:
	engine.state["mode"] = "ai"
	engine.state["human_side"] = def["side"]
	var shot := KTCombat.create_shooting_session(att, def, ranged, {"cover": "none"}, engine.state, engine.rng, false, true)
	modal.open_shooting(engine, shot, true)
	_check(shot["step"] == "defence_pending" and shot["atk_dice"].size() == 4 and shot["def_dice"].is_empty(),
			"An AI attack locks its pool and still waits for the human defender to roll")
	var melee := KTCombat.create_melee_session(att, def, ranged, ranged, engine.state, engine.rng, true)
	modal.open_melee(engine, melee)
	_click(modal, "ViewCombatMap")
	await create_timer(0.75).timeout
	_check(melee["step"] == "melee_attack_pending" and melee["att"]["rolls"].is_empty(), "The AI roll waits while the map is open")
	_click(modal, "ReturnToCombat")
	await create_timer(0.75).timeout
	_check(melee["step"] == "melee_defence_pending" and _enabled(modal._sheet, "RollDefence"),
			"An AI melee attacker rolls and hands the second tray to its human opponent")


func _enabled(parent: Node, name: String) -> bool:
	var button := parent.find_child(name, true, false) as Button
	return button != null and not button.disabled


func _text(parent: Node, name: String) -> String:
	var label := parent.find_child(name, true, false) as Label
	return label.text if label != null else ""


func _tray_button(tray: Control, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = tray.get_global_rect().get_center()
	root.push_input(event, true)


func _shake_tray(tray: Control) -> void:
	_tray_button(tray, true)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(29, -16)
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	motion.position = tray.get_global_rect().get_center() + motion.relative
	root.push_input(motion, true)


func _click(parent: Node, name: String) -> void:
	var button := parent.find_child(name, true, false) as Button
	if button != null and not button.disabled:
		button.pressed.emit()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
