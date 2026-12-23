extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	_check_heavy_reaction(main)
	await _check_ranged(main)
	await _check_engaged(main)
	_check_enemy_shooting(main)
	_check_multiple_watchers(main)
	_check_move_ends_guard(main)
	await _check_guard_ammo_picker(main)
	print("Guard action: %d failed" % _failures)
	quit(1 if _failures else 0)


func _setup(main: MainGame, enemy_x: float) -> Array[Dictionary]:
	main._sel_mode = "hotseat"
	main._title_overlay.hide()
	main.engine.rng.seed = 53
	main._start_new_battle()
	var engine := main.engine
	engine.auto_deploy_all()
	engine.state["map"]["terrains"] = []
	engine.state["map"]["id"] = "guard_test"
	var squad: Array = engine.state["operatives"]
	var watcher: Dictionary = squad[0]
	var enemy: Dictionary = squad[6]
	for op: Dictionary in squad:
		op["deployed"] = op == watcher or op == enemy
	watcher["pos"] = Vector2(6.0, 10.0)
	enemy["pos"] = Vector2(enemy_x, 10.0)
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "A"
	engine.activate_operative(watcher["uid"], "engage")
	var weapon := engine.get_usable_ranged_weapons(watcher)[0].duplicate(true)
	weapon["rules"]["range"] = 7.0
	watcher["weapons"] = [weapon] + watcher["weapons"].filter(func(w): return w["kind"] == "melee")
	main._killzone.sync_visual_positions(true)
	main._refresh_all_ui()
	main._phase_toast.hide()
	return [watcher, enemy, weapon]


func _check_ranged(main: MainGame) -> void:
	var fixture := _setup(main, 17.0)
	var watcher := fixture[0]
	var enemy := fixture[1]
	var weapon := fixture[2]
	var engine := main.engine
	var uid: String = watcher["uid"]
	var enemy_uid: String = enemy["uid"]
	var starting_ap: int = watcher["ap_left"]
	engine.set_active_order("conceal")
	_check(not engine.get_available_actions(watcher)["guard"]["enabled"]
			and not engine.execute_guard(uid, weapon["id"])["ok"], "Conceal blocks Guard with an ordinary weapon")
	watcher["weapons"][0]["rules"]["silent"] = true
	_check(engine.get_available_actions(watcher)["shoot"]["enabled"] and not engine.get_available_actions(watcher)["guard"]["enabled"]
			and not engine.execute_guard(uid,weapon["id"])["ok"] and watcher.ap_left == starting_ap, "Silent permits shooting but never Guard in Conceal")
	watcher["weapons"][0]["rules"]["silent"] = false
	engine.set_active_order("engage")
	watcher["ap_left"] = 0
	_check(not engine.get_available_actions(watcher)["guard"]["enabled"], "Guard requires AP")
	watcher["ap_left"] = starting_ap
	watcher["shoot_count"] = 2
	_check(not engine.get_available_actions(watcher)["guard"]["enabled"], "Guard shares the ordinary shooting limit")
	watcher["shoot_count"] = 0
	main._refresh_all_ui()
	var slot := main._skill_bar_hb.find_child("guard", true, false) as KTWidgets.SkillSlot
	_check(not slot.disabled and slot.get_index() == main._active_hotbar_slots[KEY_5].get_index() + 1,
			"Guard has a dedicated slot after Shoot")
	slot.triggered.emit()
	await process_frame
	_check(main._weapon_strip.visible and not watcher["guard_active"] and watcher["ap_left"] == starting_ap,
			"Opening the weapon picker reserves neither AP nor a shot")
	await _capture("weapon", main)
	(main._weapon_hb.get_child(0) as KTWidgets.WeaponCard).selected.emit()
	_check(watcher["guard_active"] and watcher["guard_weapon"]["id"] == weapon["id"]
			and watcher["shoot_count"] == 1 and watcher["ap_left"] == starting_ap - 1
			and watcher["actions_taken"].has("guard"), "Selecting a weapon reserves one normal shot and its AP")
	_check(not engine.execute_guard(uid, weapon["id"])["ok"], "An active Guard cannot reserve a duplicate reaction")
	_check(not main._guard_prompt.visible, "Declaration does not prompt on the watcher's own action")
	engine.end_operative_activation()
	engine.state["turn_side"] = "B"
	engine.activate_operative(enemy_uid, "engage")
	_check(engine.execute_move(enemy_uid, "reposition", [enemy["pos"], Vector2(16.0, 10.0)])["ok"]
			and engine.get_guard_offer().is_empty() and watcher["guard_active"],
			"An enemy action without a valid shot leaves Guard active with no prompt")
	_check(engine.execute_move(enemy_uid, "dash", [enemy["pos"], Vector2(13.0, 10.0)])["ok"],
			"Enemy finishes a movement into shooting range")
	main._refresh_all_ui()
	_check(main._guard_prompt.visible and engine.get_guard_offer()["uid"] == uid, "A legal shot prompts the guarding player")
	var blocked := engine.execute_move(enemy_uid, "reposition", [enemy["pos"], Vector2(12.0, 10.0)])
	engine.end_operative_activation()
	_check(not blocked["ok"] and engine.state["active_op_uid"] == enemy_uid, "Enemy activation pauses while the prompt is pending")
	await _capture("ranged", main)
	main._guard_prompt_decline.pressed.emit()
	_check(watcher["guard_active"] and not engine.has_guard_interrupt(), "Declining ranged Guard preserves it and resumes the turn")
	var enemy_weapon := engine.get_usable_ranged_weapons(enemy)[0]
	_check(engine.execute_guard(enemy_uid, enemy_weapon["id"])["ok"], "The next enemy action can be a non-movement action")
	main._refresh_all_ui()
	_check(main._guard_prompt.visible, "The preserved Guard offers a shot after the next enemy action")
	(main._guard_prompt_options.get_node("shoot_" + enemy_uid) as Button).pressed.emit()
	var session: Dictionary = main._dice_modal.session
	_check(main._dice_modal.visible and session["kind"] == "shooting"
			and session["attacker_uid"] == uid and session["weapon"]["id"] == weapon["id"]
			and watcher["guard_active"] and watcher["shoot_count"] == 1 and watcher["ap_left"] == starting_ap - 1,
			"Ranged Guard uses the saved weapon without spending AP or a second shot")
	_check(int(session["effective_hit"]) == 3, "Ranged Guard keeps the weapon's normal 3+ hit threshold")
	_finish_shooting(main)
	_check(watcher["counteracted_tp"],"Resolved Guard spends this turning point’s Counteract")
	_check(not engine.has_guard_interrupt() and engine.get_guard_offer().is_empty() and not watcher["guard_active"],
			"Completing the reserved shot releases the interruption without creating another action")
	engine._finish_turning_point()
	_check(engine.state["phase"] == "INITIATIVE" and not enemy["guard_active"] and not enemy.has("guard_weapon"),
			"The new turning point clears all Guard states and reserved weapons")


func _check_engaged(main: MainGame) -> void:
	var fixture := _setup(main, 9.2)
	var watcher := fixture[0]
	var enemy := fixture[1]
	var engine := main.engine
	var uid: String = watcher["uid"]
	var enemy_uid: String = enemy["uid"]
	var starting_ap: int = watcher["ap_left"]
	engine.execute_guard(uid, fixture[2]["id"])
	engine.end_operative_activation()
	engine.state["turn_side"] = "B"
	engine.activate_operative(enemy_uid, "engage")
	_check(engine.execute_move(enemy_uid, "charge", [enemy["pos"], Vector2(7.9, 10.0)])["ok"], "Enemy charges into the watcher's control range")
	main._refresh_all_ui()
	_check(main._guard_prompt.visible and engine.get_guard_offer()["engaged"]
			and main._guard_prompt_options.has_node("fight_" + enemy_uid)
			and main._guard_prompt_options.has_node("point_blank_" + enemy_uid),
			"Engaged Guard offers either melee or point-blank shooting")
	await _capture("engaged", main)
	main._guard_prompt_decline.pressed.emit()
	_check(not engine.has_guard_interrupt() and not watcher["guard_active"], "Declining the engaged reaction ends Guard")
	main._on_undo_pressed()
	watcher = engine.get_op(uid)
	_check(main._guard_prompt.visible and watcher["guard_active"], "Undo restores the engaged prompt and Guard")
	(main._guard_prompt_options.get_node("point_blank_" + enemy_uid) as Button).pressed.emit()
	var point_blank: Dictionary = main._dice_modal.session
	_check(point_blank["kind"] == "shooting" and point_blank["defender_uid"] == enemy_uid
			and point_blank["weapon"]["id"] == fixture[2]["id"], "Point-blank opens a real shooting session against the engaged target")
	_check(int(point_blank["effective_hit"]) == 4 and point_blank["mod_tags"].has("零距离射击: 命中恶化+1"),
			"The Guard button changes a 3+ weapon to 4+ and shows the point-blank penalty")
	_check_point_blank_modifiers(engine, watcher, engine.get_op(enemy_uid), point_blank["weapon"])
	_finish_shooting(main)
	main._on_undo_pressed()
	watcher = engine.get_op(uid)
	(main._guard_prompt_options.get_node("fight_" + enemy_uid) as Button).pressed.emit()
	var melee: Dictionary = main._dice_modal.session
	_check(melee["kind"] == "melee" and melee["attacker_uid"] == uid and watcher["guard_active"]
			and watcher["ap_left"] == starting_ap - 1 and watcher["fight_count"] == 0 and watcher["shoot_count"] == 1,
			"Melee uses the reserved action with no second AP or attack cost")
	for i in range(30):
		if melee["step"] != "duel":
			break
		KTCombat.execute_melee_step(melee, KTCombat.choose_ai_melee_action(melee, engine.state), engine.state, engine.rng)
	engine.recalculate_objectives_and_kills()
	main._dice_modal.hide()
	main._on_combat_modal_finished(melee)
	_check(not engine.has_guard_interrupt() and not watcher["guard_active"], "After melee resolves, Guard ends and the turn can continue")


func _check_point_blank_modifiers(engine: KTEngine, attacker: Dictionary, defender: Dictionary, weapon: Dictionary) -> void:
	var wounded := attacker.duplicate(true)
	wounded["wounds_cur"] = 1
	var evaluation := KTGeometry.evaluate_shot(wounded, defender, weapon, engine.state, null, true)
	var wounded_shot := KTCombat.create_shooting_session(wounded, defender, weapon, evaluation, engine.state, engine.rng, false)
	_check(int(wounded_shot["effective_hit"]) == 4, "Wounded does not stack with the point-blank penalty")

	var grenade := weapon.duplicate(true)
	grenade["id"] = "eq_guard_test_frag"
	grenade["name"] = "破片手雷"
	wounded["op_id"] = "aod_grenadier"
	var boosted := KTCombat.create_shooting_session(wounded, defender, grenade, evaluation, engine.state, engine.rng, false)
	_check(int(boosted["effective_hit"]) == 3, "One hit bonus can cancel the shared point-blank and Wounded penalty")


func _check_enemy_shooting(main: MainGame) -> void:
	var fixture := _setup(main, 11.0)
	var watcher := fixture[0]
	var enemy := fixture[1]
	var engine := main.engine
	var uid: String = watcher["uid"]
	var enemy_uid: String = enemy["uid"]
	engine.execute_guard(uid, fixture[2]["id"])
	engine.end_operative_activation()
	engine.state["turn_side"] = "B"
	engine.activate_operative(enemy_uid, "engage")
	var weapon: Dictionary = engine.get_usable_ranged_weapons(enemy)[0]
	main._killzone.start_shoot_mode(enemy_uid, weapon)
	main._on_board_shoot_target_clicked(uid, KTGeometry.evaluate_shot(enemy, watcher, weapon, engine.state))
	_check(main._dice_modal.visible and engine.get_guard_offer().is_empty(), "Enemy shooting has no Guard prompt before its dice resolve")
	engine.state["mode"] = "ai"
	engine.state["human_side"] = "A"
	_finish_shooting(main)
	_check(engine.is_ai_turn() and main._guard_prompt.visible and main._ai_timer.is_stopped(),
			"The human Guard prompt pauses an AI activation after the enemy shot resolves")
	main._guard_prompt_decline.pressed.emit()
	_check(not main._guard_prompt.visible and not main._ai_timer.is_stopped(), "Declining allows the AI activation to resume")
	main._ai_timer.stop()


func _check_multiple_watchers(main: MainGame) -> void:
	var fixture := _setup(main, 11.0)
	var watcher := fixture[0]
	var enemy := fixture[1]
	var engine := main.engine
	var backup: Dictionary = engine.state["operatives"][1]
	var enemy_uid: String = enemy["uid"]
	engine.execute_guard(watcher["uid"], fixture[2]["id"])
	engine.end_operative_activation()
	backup["deployed"] = true
	backup["pos"] = Vector2(6.0, 12.0)
	engine.state["turn_side"] = "A"
	engine.activate_operative(backup["uid"], "engage")
	var weapon := engine.get_usable_ranged_weapons(backup)[0]
	engine.execute_guard(backup["uid"], weapon["id"])
	engine.end_operative_activation()
	engine.state["turn_side"] = "B"
	engine.activate_operative(enemy_uid, "engage")
	engine.execute_move(enemy_uid, "dash", [enemy["pos"], Vector2(11.0, 10.8)])
	var first := engine.get_guard_offer()
	_check(first.get("uid") == watcher["uid"] and engine.state["guard_queue"].size() == 2,
			"Two eligible teammates each get a chance to react to the same enemy action")
	engine.decline_guard_response()
	_check(engine.get_guard_offer().get("uid") == backup["uid"] and watcher["guard_active"],
			"Declining the first offer keeps its Guard and advances to the next watcher")
	engine.decline_guard_response()
	_check(not engine.has_guard_interrupt() and engine.state["active_op_uid"] == enemy_uid,
			"The queued reactions return control to the same enemy activation")


func _check_move_ends_guard(main: MainGame) -> void:
	var fixture := _setup(main, 11.0)
	var engine := main.engine
	var watcher := fixture[0]
	var uid: String = watcher["uid"]
	var weapon_id: String = fixture[2]["id"]
	var start: Vector2 = watcher["pos"]
	_check(engine.execute_guard(uid, weapon_id)["ok"], "The operative enters Guard before moving")
	var guard_ap: int = watcher["ap_left"]
	main._toggle_move_mode(uid, "dash", false)
	main._toggle_move_mode(uid, "dash", false)
	_check(main._killzone.interaction_mode == "idle" and watcher["guard_active"], "Canceling a move preview preserves Guard")
	_check(not engine.execute_move(uid, "dash", [start, Vector2(-3.0, 10.0)])["ok"]
			and watcher["guard_active"] and watcher["guard_weapon"]["id"] == weapon_id,
			"A rejected move preserves Guard and its reserved weapon")
	_check(engine.execute_move(uid, "dash", [start, start + Vector2.DOWN])["ok"]
			and not watcher["guard_active"] and not watcher.has("guard_weapon"), "A successful Dash ends Guard")
	_check(watcher["shoot_count"] == 1 and watcher["ap_left"] == guard_ap - 1,
			"Moving does not refund the Guard action")
	main._on_undo_pressed()
	watcher = engine.get_op(uid)
	_check(watcher["pos"] == start and watcher["ap_left"] == guard_ap
			and watcher["guard_active"] and watcher["guard_weapon"]["id"] == weapon_id, "Undo restores Guard with the pre-move state")

	var exit := Vector2(15.0, 10.0)
	engine.state["tp"] = 2
	engine.state["map"]["teleport_pads"] = {
		"entry": {"pos": start, "radius": 1.6, "pair": "exit"},
		"exit": {"pos": exit, "radius": 1.6, "pair": "entry"},
	}
	var moved := engine.execute_move(uid, "reposition", [start, exit], true)
	_check(moved.get("teleported", false) and not watcher["guard_active"] and not watcher.has("guard_weapon"),
			"A successful teleport also ends Guard")


func _finish_shooting(main: MainGame) -> void:
	var session: Dictionary = main._dice_modal.session
	KTCombat.resolve_all_shooting_targets_auto(session, main.engine.state, main.engine.rng)
	main.engine.recalculate_objectives_and_kills()
	main._dice_modal.hide()
	main._on_combat_modal_finished(session)


func _check_guard_ammo_picker(main: MainGame) -> void:
	var fixture := _setup(main, 10.0)
	var watcher := fixture[0]
	var weapon := fixture[2]
	var engine := main.engine
	watcher["team_id"] = "IMP-DW"
	main._refresh_all_ui()
	var slot := main._skill_bar_hb.find_child("guard", true, false) as KTWidgets.SkillSlot
	slot.triggered.emit()
	await process_frame
	(main._weapon_hb.get_child(0) as KTWidgets.WeaponCard).selected.emit()
	var menu := main.get_node_or_null("GuardSpecialAmmo") as PopupMenu
	_check(menu != null and not watcher["guard_active"], "Deathwatch Guard offers ammo after choosing its weapon")
	if menu == null:
		return
	var ammo := engine.get_special_ammo_choices(watcher, weapon)[0]
	menu.id_pressed.emit(1)
	menu.hide()
	_check(watcher["guard_active"] and watcher["dw_guard_ammo"] == ammo and ammo in engine.get_special_ammo_choices(watcher, weapon),
		"The ammo picker reserves the selected ammo without spending it")


func _capture(stage: String, main: MainGame) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			main._phase_toast.hide()
			await create_timer(0.8).timeout
			await RenderingServer.frame_post_draw
			var path := arg.trim_prefix("--capture-dir=").path_join("guard-" + stage + ".png")
			_check(root.get_texture().get_image().save_png(path) == OK, "Captured " + stage)
			return


func _check(ok: bool, message: String) -> void:
	if ok:
		print("PASS: " + message)
	else:
		_failures += 1
		printerr("FAIL: " + message)

func _check_heavy_reaction(main: MainGame) -> void:
	var fixture := _setup(main,17.0)
	var watcher := fixture[0]
	var weapon := fixture[2]
	var eng := main.engine
	weapon["rules"]["heavy"] = true
	watcher["actions_taken"] = ["reposition"]
	watcher["moved_reposition_or_charge"] = true
	var actions := eng.get_available_actions(watcher)
	_check(not actions["shoot"]["enabled"] and actions["guard"]["enabled"],"Moving blocks a Heavy shot but not Guard")
	_check(eng.execute_guard(watcher["uid"],weapon["id"])["ok"] and not watcher.get("heavy_fired_this_activation",false),"Heavy Guard does not apply the movement lock")
	eng.end_operative_activation()
	for unit in eng.state["operatives"]:
		unit["ready"] = unit["side"] == "B"
	eng.state["turn_side"] = "A"
	_check(eng.activate_operative(watcher["uid"])["ok"] and eng.state["active_is_counteract"] and not watcher["guard_active"],"Counteract releases unspent Guard")
	_check(not eng.execute_guard(watcher["uid"],weapon["id"])["ok"],"Cannot Guard during Counteract")
