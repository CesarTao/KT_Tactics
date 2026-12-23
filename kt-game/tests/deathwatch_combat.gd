extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	_check_veterans(main)
	await _check_counteract(main)
	await _check_ammo(main)
	_check_frag_cannon(main)
	_check_deathwatch_abilities(main)
	print("Deathwatch combat: %d failed" % _failures)
	quit(1 if _failures else 0)


func _setup(main: MainGame, op_id: String, reacting := false) -> Dictionary:
	var engine := main.engine
	main._title_overlay.hide()
	main._killzone.clear_interaction()
	engine.start_match("hotseat", "A", "sharpshooter", "dueller", KTData.DEFAULT_MAP_ID,
			{"A": "IMP-DW", "B": "CHAOS-PM"})
	engine.choose_drop_zone(false)
	var pool := engine.roster_pool("A")
	var roster := [op_id]
	for template in pool:
		var id: String = template["id"]
		if id != op_id and roster.size() < 5 and KTEngine.validate_roster(KTData.get_team("IMP-DW"), roster + [id], false)["ok"]:
			roster.append(id)
	for i in range(2):
		var side := engine.setup_side()
		engine.confirm_roster(side, roster if side == "A" else engine.default_roster("B"))
	engine.auto_deploy_all()
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "A"
	engine.state["map"]["terrains"] = []
	var attacker: Dictionary = engine.state["operatives"][0]
	var defender: Dictionary = engine.state["operatives"][5]
	var secondary: Dictionary = engine.state["operatives"][6]
	for op: Dictionary in engine.state["operatives"]:
		op["deployed"] = op in [attacker, defender, secondary]
		op["ready"] = op["side"] == "B" or not reacting
	attacker["pos"] = Vector2(6, 10)
	defender["pos"] = Vector2(10, 10)
	secondary["pos"] = Vector2(10, 11.8)
	engine.activate_operative(attacker["uid"], "engage")
	main._killzone.sync_visual_positions(true)
	main._refresh_all_ui()
	main._phase_toast.hide()
	return attacker


func _weapon(op: Dictionary, id: String) -> Dictionary:
	for weapon: Dictionary in op["weapons"]:
		if weapon["id"] == id:
			return weapon
	return {}


func _check_veterans(main: MainGame) -> void:
	var engine := main.engine
	var op := _setup(main, "dw_breacher")
	var launcher := _weapon(op, "dw_breacher_launcher_krak")
	var bolter := _weapon(op, "dw_breacher_bolter")
	var melta := _weapon(op, "dw_breacher_melta")
	engine.commit_shooting_action_cost(op, launcher)
	op["ap_left"] = 1
	var usable := engine.get_usable_ranged_weapons(op)
	_check(usable.has(bolter) and not usable.has(launcher) and not usable.has(melta),
			"At 1 AP a DW second shot accepts a mixed pair, rejects two specified profiles or a melta shot")
	_check(not engine.commit_shooting_action_cost(op, launcher) and op["ap_left"] == 1,
			"The engine rejects a 2 AP second shot when only 1 AP remains")
	op["ap_left"] = 2
	engine.commit_shooting_action_cost(op, launcher)
	_check(op["shoot_count"] == 2 and op["ap_left"] == 0, "Two specified DW shots cost a total of 3 AP")
	op = _setup(main, "dw_breacher")
	bolter = _weapon(op, "dw_breacher_bolter")
	melta = _weapon(op, "dw_breacher_melta")
	_check(engine.get_special_ammo_choices(op, melta).is_empty(), "Melta bombs cannot use special ammo")
	engine.commit_shooting_action_cost(op, melta)
	var after_melta := engine.get_available_actions(op)
	_check(not engine.get_usable_ranged_weapons(op).has(melta) and after_melta["reposition"]["enabled"]
			and not after_melta["dash"]["enabled"], "A melta bomb is limited and permits only Reposition")
	engine.commit_shooting_action_cost(op, bolter)
	_check(op["ap_left"] == 0, "A first melta shot also surcharges the second shot")
	op = _setup(main, "dw_breacher")
	engine.state["operatives"][5]["pos"] = Vector2(8, 10)
	engine.commit_melee_action_cost(op)
	_check(engine.get_available_actions(op)["fight"]["enabled"], "A second DW Fight is legal during activation")
	engine.commit_melee_action_cost(op)
	_check(not engine.get_available_actions(op)["fight"]["enabled"], "A third DW Fight is unavailable")


func _check_counteract(main: MainGame) -> void:
	var op := _setup(main, "dw_sergeant", true)
	var engine := main.engine
	op["order"] = "conceal"
	main._refresh_all_ui()
	await process_frame
	var cp: int = engine.state["sides"]["A"]["cp"]
	_check(engine.state["active_is_counteract"] and op["ap_left"] == 2,
			"Concealed DW can begin a two-action Counteract")
	var ploy := main._hero_order_btn
	_check(ploy.text.contains("占卜仪追踪") and not ploy.disabled, "Auspex Tracking replaces the order button during Counteract")
	if not ploy.disabled:
		ploy.pressed.emit()
	_check(op["order"] == "engage" and engine.state["sides"]["A"]["cp"] == cp
			and op["ap_left"] == 2, "The Watch Sergeant makes the first firefight ploy free, without using an action")
	var uid: String = op["uid"]
	_check(engine.pop_undo(), "Auspex Tracking is undoable")
	op = engine.get_op(uid)
	_check(op["order"] == "conceal" and engine.state["sides"]["A"]["cp"] == cp,
			"Undo restores both the order and the CP")
	_check(engine.use_firefight_ploy("A", "auspex_tracking", uid)["ok"], "The restored CP may be spent again")
	var moved := engine.execute_move(uid, "reposition", [op["pos"], Vector2(7, 10)])
	_check(moved["ok"] and engine.state["active_op_uid"] == uid, "A first 1 AP action leaves DW Counteract active")
	if engine.state["active_op_uid"] != uid:
		return
	_check(not engine.get_available_actions(op)["reposition"]["enabled"] and
			is_equal_approx(engine.get_effective_move_inches(op, "dash"), 1.0), "No repeats and a shared 2-inch movement cap")
	_check(not engine.use_firefight_ploy("A", "auspex_tracking", uid)["ok"], "Auspex Tracking is unavailable after the first action")
	var weapon := _weapon(op, "dw_sergeant_plasma_standard")
	_check(engine.commit_shooting_action_cost(op, weapon), "Shoot is legal as the second action after Reposition")
	engine.complete_operative_action(op)
	_check(engine.state["active_op_uid"].is_empty(), "The second action ends Counteract")

	op = _setup(main, "dw_sergeant", true)
	op["order"] = "engage"
	weapon = _weapon(op, "dw_sergeant_plasma_standard")
	var defender: Dictionary = engine.state["operatives"][5]
	var far_pos: Vector2 = defender["pos"]
	var close_pos: Vector2 = Vector2(8, 10)
	defender["pos"] = close_pos
	_check(engine.commit_melee_action_cost(op) and op["ap_left"] == 1, "Fight is legal as the first Counteract action")
	defender["pos"] = far_pos
	_check(not engine.get_available_actions(op)["shoot"]["enabled"] and not engine.commit_shooting_action_cost(op, weapon),
			"Shoot remains blocked after Fight with 1 AP and no enemies in control range")

	op = _setup(main, "dw_sergeant", true)
	op["order"] = "engage"
	weapon = _weapon(op, "dw_sergeant_plasma_standard")
	_check(engine.commit_shooting_action_cost(op, weapon) and op["ap_left"] == 1, "Shoot is legal as the first Counteract action")
	engine.state["operatives"][5]["pos"] = close_pos
	_check(not engine.get_available_actions(op)["fight"]["enabled"] and not engine.commit_melee_action_cost(op),
			"Fight remains blocked after Shoot with 1 AP and an enemy in control range")


func _check_ammo(main: MainGame) -> void:
	var op := _setup(main, "dw_sergeant")
	var engine := main.engine
	var uid: String = op["uid"]
	var defender: Dictionary = engine.state["operatives"][5]
	var standard := _weapon(op, "dw_sergeant_plasma_standard")
	_check(engine.get_special_ammo_choices(op, standard).size() == 6, "Eligible weapons offer all six special rounds")
	var incompatible := standard.duplicate(true)
	incompatible["rules"]["torrent"] = 1.0
	var torrent_options := engine.get_special_ammo_choices(op, incompatible)
	_check(torrent_options.size() == 5 and not torrent_options.has("blast"), "Torrent excludes only Blast ammo")
	for id in [KTEngine.EQ_FRAG_GRENADE_ID, KTEngine.EQ_KRAK_GRENADE_ID]:
		incompatible["id"] = id
		_check(engine.get_special_ammo_choices(op, incompatible).is_empty(), "No special ammo on " + id)
	main._active_hotbar_slots[KEY_5].triggered.emit()
	await process_frame
	_check(main._weapon_strip.visible and main._killzone.interaction_mode != "shoot",
			"DW Shoot opens weapon selection before aiming")
	if main._weapon_hb.get_child_count() == 0:
		return
	(main._weapon_hb.get_child(0) as KTWidgets.WeaponCard).selected.emit()
	await process_frame
	var ammo := main._weapon_hb.get_node_or_null("SpecialAmmo")
	_check(ammo != null and ammo.has_node("NoAmmo") and ammo.has_node("blast"),
			"After picking the weapon the player can choose a special round or decline")
	if ammo == null:
		return
	(ammo.get_node("NoAmmo") as Button).pressed.emit()
	_check(main._killzone.interaction_mode == "shoot" and not main._killzone.active_shoot_weapon.has("special_ammo"),
			"Declining special ammo starts aiming with the original weapon")
	_check(engine.get_special_ammo_choices(op, standard).size() == 6, "A normal shot preview leaves special ammo available")
	var card := main._weapon_hb.get_child(0) as KTWidgets.WeaponCard
	card.selected.emit()
	ammo = main._weapon_hb.get_node("SpecialAmmo")
	(ammo.get_node("blast") as Button).pressed.emit()
	main._active_hotbar_slots[KEY_5].triggered.emit()
	_check(main._killzone.interaction_mode == "idle" and engine.get_special_ammo_choices(op, standard).size() == 6,
			"Canceling after selection does not consume ammo")
	main._active_hotbar_slots[KEY_5].triggered.emit()
	(main._weapon_hb.get_child(0) as KTWidgets.WeaponCard).selected.emit()
	(main._weapon_hb.get_node("SpecialAmmo/blast") as Button).pressed.emit()
	var pending := main._killzone.active_shoot_weapon
	var no_shot: bool = engine.get_op(uid)["shoot_count"] == 0
	_check(pending["rules"].get("blast") == 1.0 and no_shot and not _weapon(op, pending["id"])["rules"].has("blast"),
			"Special-ammo preview applies Blast on a copy and does not use a shot")
	var shot_eval: Dictionary = main._killzone.cached_shot_evals[defender["uid"]]
	main._on_board_shoot_target_clicked(defender["uid"], shot_eval)
	_check(main._dice_modal.visible and main._dice_modal.session.get("multi_total", 0) == 2,
			"Blast ammo includes a nearby secondary target")
	_check(engine.state["sides"]["A"].get("special_ammo_used_tp") == engine.state["tp"], "Only the committed shot uses ammo")
	_check(engine.get_special_ammo_choices(op, standard).is_empty(), "Special ammo is unavailable for a second shot this turning point")
	engine.state["tp"] += 1
	_check(not engine.get_special_ammo_choices(op, standard).is_empty(), "The next turning point restores special ammo")
	main._dice_modal.hide()
	main._dice_modal.reset_for_new_match()
	engine.pop_undo()
	_check(engine.state["sides"]["A"].get("special_ammo_used_tp", 0) != engine.state["tp"], "Undo restores ammo availability")


func _check_frag_cannon(main: MainGame) -> void:
	var op := _setup(main, "dw_bombard")
	var engine := main.engine
	var defender: Dictionary = engine.state["operatives"][5]
	var weapon := _weapon(op, "dw_bombard_slug")
	var shot_eval := KTGeometry.evaluate_shot(op, defender, weapon, engine.state)
	var session := KTCombat.create_shooting_session(op, defender, weapon, shot_eval, engine.state, engine.rng)
	for i in range(4):
		session["atk_dice"][i]["val"] = [6, 3, 2, 1][i]
	KTCombat.lock_in_shooting_attacks(session, engine.state, engine.rng)
	_check(session["def_total"] == 2 and session["retained_atk"]["crits"] == 2,
			"The frag cannon slug resolves both Piercing 1 and Rending")


func _check_deathwatch_abilities(main: MainGame) -> void:
	var source := _setup(main, "dw_disruptor")
	var engine := main.engine
	engine.state["phase"] = "STRATEGY"
	engine.state["active_op_uid"] = ""
	engine.state["tp"] = 2
	var enemy: Dictionary = engine.state["operatives"][5]
	var other: Dictionary = engine.state["operatives"][6]
	var sergeant: Dictionary = engine.state["operatives"][1]
	sergeant["deployed"] = true
	sergeant["pos"] = Vector2(5, 9)
	var side: Dictionary = engine.state["sides"]["A"]
	var cp: int = side["cp"]
	sergeant["incapacitated"] = true
	_check(engine.deathwatch_ploy_cost("A", "strategy") == 1, "An incapacitated Sergeant does not grant the free ploy")
	sergeant["incapacitated"] = false
	_check(engine.use_strategic_ploy("A", "know_no_fear")["ok"] and side["cp"] == cp,
			"The first Deathwatch strategic ploy is free while the Sergeant is in play")
	engine.state["turn_side"] = "A"
	side["used_ploys_tp"].clear()
	_check(engine.use_strategic_ploy("A", "know_no_fear")["ok"] and side["cp"] == cp - 1,
			"The next strategic ploy costs CP")
	engine.state["turn_side"] = "A"
	other["pos"] = Vector2(16, 10)
	var wall := {"id": "scrambler_wall", "rect": Rect2(8, 7, 1, 6), "kind": "heavy_wall", "elevation": 4.0}
	engine.state["map"]["terrains"] = [wall]
	var blocked_plan := engine.deathwatch_scrambler("A")
	_check(enemy["uid"] in blocked_plan["targets"] and other["uid"] not in blocked_plan["targets"],
			"A wall allows the unseen target within six inches and excludes the unseen target beyond six")
	engine.state["map"]["terrains"] = []
	_check(other["uid"] in engine.deathwatch_scrambler("A")["targets"], "A visible target is eligible beyond six inches")
	main._refresh_all_ui()
	var card := main.find_child("Ploy_A_dw_omni_scrambler", true, false) as Button
	_check(card != null, "The Disruptor supplies a strategic gambit card")
	if card == null:
		return
	card.pressed.emit()
	_check(main._killzone.pick_uid == source["uid"] and main._killzone.pick_enemy_uids.has(enemy["uid"]),
			"The gambit opens board targeting without spending CP")
	main._on_board_enemy_picked(source["uid"], enemy["uid"])
	_check(side["cp"] == cp - 1 and engine.state["turn_side"] == "B", "Using the gambit costs no CP and passes the strategy turn")
	engine.state["turn_side"] = "A"
	_check(not engine.use_deathwatch_scrambler(source["uid"], other["uid"])["ok"], "The gambit can only be used once per turning point")
	engine.state["turn_side"] = "B"
	engine.state["phase"] = "FIREFIGHT"
	_check(not engine.can_operative_be_selected_for_turn(enemy)["ok"], "The affected enemy cannot activate ahead of teammates")
	var foe: Dictionary = engine.state["sides"]["B"]
	foe["activations_tp"] = int(enemy["dw_disrupted_until"])
	_check(engine.can_operative_be_selected_for_turn(enemy)["ok"], "The D6 activation count also releases a disrupted operative")
	foe["activations_tp"] = 0
	for op: Dictionary in engine.state["operatives"]:
		if op["side"] == "B" and op["uid"] != enemy["uid"]:
			op["ready"] = false
	_check(engine.can_operative_be_selected_for_turn(enemy)["ok"], "A disrupted operative can activate last")
	_check_headtaker(main)


func _check_headtaker(main: MainGame) -> void:
	var op := _setup(main, "dw_headhunter")
	var engine := main.engine
	engine.set_active_order("conceal")
	_check(engine.execute_move(op["uid"], "charge", [Vector2(6, 10), Vector2(8, 10)])["ok"], "The Headtaker can charge while concealed")
	engine.state["map"]["terrains"] = KTData.load_map(KTData.DEFAULT_MAP_ID)["terrains"]
	var climb: Array[Vector2] = [Vector2(7, 14.5), Vector2(7, 16.5)]
	op["pos"] = climb[0]
	var up := KTGeometry.validate_move_path(climb, op, "reposition", 6, engine.state)
	_check(up["ok"] and is_equal_approx(float(up["cost"]), 4.0), "Grapnel sets the vertical climb to two inches")
	climb.reverse()
	op["pos"] = climb[0]
	var down := KTGeometry.validate_move_path(climb, op, "reposition", 6, engine.state)
	_check(down["ok"] and is_equal_approx(float(down["cost"]), 2.0), "Grav-chute removes the vertical drop cost")


func _check(ok: bool, description: String) -> void:
	if not ok:
		_failures += 1
	print("%s: %s" % ["PASS" if ok else "FAIL", description])
