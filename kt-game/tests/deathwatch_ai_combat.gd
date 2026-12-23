extends SceneTree

const Combat := preload("res://src/core/kt_deathwatch_combat_ai.gd")
const AI := preload("res://src/core/kt_ai_interface.gd")

var failures := 0


func _initialize() -> void:
	_test_reserved_ammo()
	_test_melee_opening()
	_test_combat_resources()
	_test_final_turn_reroll()
	_test_final_turn_transhuman()
	_test_final_turn_auspex()
	_test_shot_choices()
	_test_concealed_headtaker()
	print("Deathwatch AI combat: %d failed" % failures)
	quit(1 if failures else 0)


func _setup(op_id := "dw_marksman") -> KTEngine:
	var engine := KTEngine.new(2026)
	engine.start_match("ai", "B", "dueller", "hardy", "tomb_world_01", {"A": "IMP-DW", "B": "CHAOS-PM"})
	engine.choose_drop_zone(false)
	for i in range(2):
		var side := engine.setup_side()
		var roster := ["dw_sergeant", "dw_protector", "dw_blademaster", "dw_disruptor", op_id] if side == "A" else engine.default_roster(side)
		engine.confirm_roster(side, roster)
	engine.auto_deploy_all()
	var watcher: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == op_id)[0]
	var target: Dictionary = engine.state["operatives"].filter(func(op): return op["side"] == "B")[0]
	for op: Dictionary in engine.state["operatives"]:
		op["deployed"] = op in [watcher, target]
		op["ready"] = op["deployed"]
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "A"
	engine.state["tp"] = 3
	engine.state["map"]["terrains"] = []
	watcher["pos"] = Vector2(6, 10)
	target["pos"] = Vector2(10, 10)
	target["order"] = "engage"
	return engine


func _test_reserved_ammo() -> void:
	var engine := _setup()
	var watcher: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == "dw_marksman")[0]
	var target: Dictionary = engine.state["operatives"].filter(func(op): return op["side"] == "B")[0]
	engine.activate_operative(watcher["uid"], "engage")
	var weapon := engine.get_usable_ranged_weapons(watcher)[0]
	var ammo := engine.get_special_ammo_choices(watcher, weapon)[0]
	_check(engine.execute_guard(watcher["uid"], weapon["id"], ammo)["ok"], "Guard can request special ammo")
	_check(ammo in engine.get_special_ammo_choices(watcher, weapon), "Placing Guard leaves special ammo available")
	_check(watcher["ap_left"] > 0 and KTAI.decide_next_operative_action(engine, watcher)["kind"] == "end",
		"AI leaves the Marksman in place and preserves Guard despite remaining AP")
	engine.state["guard_queue"] = [watcher["uid"]]
	engine.decline_guard_response()
	_check(ammo in engine.get_special_ammo_choices(watcher, weapon) and watcher["guard_active"], "Declining leaves Guard and ammo available")
	engine.state["guard_queue"] = [watcher["uid"]]
	var response := engine.begin_guard_response("shoot", target["uid"])
	_check(response.get("weapon", {}).get("special_ammo") == ammo and ammo not in engine.get_special_ammo_choices(watcher, weapon),
		"Firing Guard applies and consumes the reserved ammo once")
	_check(engine.pop_undo(), "Reserved Guard shot can be undone")
	watcher = engine.get_op(watcher["uid"])
	_check(watcher["guard_active"] and ammo in engine.get_special_ammo_choices(watcher, weapon), "Undo restores Guard and its unspent round")
	_check(not engine.begin_guard_response("shoot", target["uid"]).is_empty(), "The restored Guard shot can be replayed")
	var rearm := Combat.rearm_weapon(engine, watcher["uid"])
	_check(not rearm.is_empty(), "AI Marksman chooses an available rearm weapon after firing Guard")
	engine.finish_guard_response(rearm)
	_check(watcher["guard_active"] and watcher["dw_guard_rearm_tp"] == 3, "Marksman uses the available free rearm")


func _check(ok: bool, label: String) -> void:
	print("[PASS] " + label if ok else "[FAIL] " + label)
	if not ok:
		failures += 1


func _test_melee_opening() -> void:
	var own := {"uid": "a", "wounds_cur": 14, "op_id": "dw_protector", "team_id": "IMP-DW"}
	var enemy := {"uid": "b", "wounds_cur": 10, "op_id": "pm_fighter", "team_id": "CHAOS-PM"}
	var state := {"operatives": [own, enemy]}
	var pool := {"crits": 1, "normals": 2, "normal_dmg": 4, "crit_dmg": 5, "dueller": false, "rules": {"shield": true}}
	var hostile := {"crits": 0, "normals": 2, "normal_dmg": 4, "crit_dmg": 6, "dueller": false, "rules": {}}
	var session := {"turn": "attacker", "attacker_uid": "a", "defender_uid": "b", "att": pool, "def": hostile}
	_check(KTCombat.choose_ai_melee_action(session, state) == "parry_norm", "Protector uses its shield against two retained normal hits")
	enemy["wounds_cur"] = 8
	_check(KTCombat.choose_ai_melee_action(session, state) == "parry_norm", "Shield kills with surplus dice without suffering a strike")
	own["op_id"] = "dw_blademaster"
	pool["rules"] = {"brutal":true}
	hostile["normals"] = 1
	enemy["wounds_cur"] = 10
	session["opening_parries"] = ["attacker"]
	_check(KTCombat.choose_ai_melee_action(session, state) == "skip_ability", "Blademaster skips opening parry when retaining every strike is necessary")
	enemy["wounds_cur"] = 14
	_check(KTCombat.choose_ai_melee_action(session, state) == "parry_norm", "Blademaster uses the opening parry without a two-strike kill")


func _test_combat_resources() -> void:
	var engine := _setup()
	var operative: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == "dw_marksman")[0]
	var enemy: Dictionary = engine.state["operatives"].filter(func(op): return op["side"] == "B")[0]
	var side: Dictionary = engine.state["sides"]["A"]
	side["equipment"] = ["dw_rule_3", "dw_rule_4", "dw_rule_5", "dw_rule_6"]
	operative["poisoned"] = true
	var before: int = operative["wounds_cur"]
	var view := AI.observe(engine, "A")
	var activate := AI.command(view, operative["uid"], {"kind": "activate", "order": "engage"})
	_check(AI.submit(engine, "A", activate)["ok"] and not operative["poisoned"] and operative["wounds_cur"] == before,
		"AI clears poison before the activation tick if it can")
	var objective: Dictionary = engine.state["map"]["objectives"][0]
	objective["pos"] = operative["pos"]
	engine.recalculate_objectives_and_kills()
	var setup := Combat.equipment_action(engine, operative, {"kind": "secure"})
	var ap: int = operative["ap_left"]
	_check(setup.get("ability_id") == "dw_servo" and engine.execute_unique_action(operative["uid"], "dw_servo")["ok"],
		"AI arms the servo before an immediately available capture")
	_check(engine.execute_secure_objective(operative["uid"])["ok"] and operative["ap_left"] == ap and side["dw_servo_used_tp"] == 3,
		"Servo preserves AP and is spent only by the mission action")

	var weapon: Dictionary = enemy["weapons"].filter(func(w): return w["kind"] == "ranged")[0]
	var shot := KTGeometry.evaluate_shot(enemy, operative, weapon, engine.state)
	var shooting := KTCombat.create_shooting_session(enemy, operative, weapon, shot, engine.state, engine.rng, true, true)
	operative["wounds_cur"] = 3
	shooting["step"] = "defence_roll"
	shooting["retained_atk"] = {"crits": 1, "normals": 0, "devastating_mw": 0}
	shooting["crit_dmg"] = 6
	shooting["auto_def_normals"] = 1
	shooting["auto_def_crits"] = 0
	shooting["def_dice"] = []
	Combat.use_transhuman(engine, shooting)
	_check(shooting["transhuman_used"] and side["used_ploys_tp"].has("dw_transhuman"), "AI uses Transhuman when one upgraded save prevents death")
	var melee := KTCombat.create_melee_session(operative, enemy, KTAI.pick_best_melee_weapon(operative), KTAI.pick_best_melee_weapon(enemy), engine.state, engine.rng, true)
	melee["step"] = "melee_pre_exchange"
	melee["att"]["crits"] = 1
	melee["att"]["normals"] = 1
	enemy["wounds_cur"] = 2
	_check(not Combat.use_digital_weapons(engine, melee), "AI saves Digital Weapons when one strike already defeats the target")
	enemy["wounds_cur"] = 1
	_check(Combat.use_digital_weapons(engine, melee) and KTCombat.use_digital_weapons(melee, engine.state, engine.rng)
		and enemy["incapacitated"] and side["dw_digital_used_tp"] == 3,
		"AI uses Digital Weapons after rerolls to finish a one-wound opponent before the exchange")


func _test_shot_choices() -> void:
	var engine := _setup()
	var operative: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == "dw_marksman")[0]
	var enemy: Dictionary = engine.state["operatives"].filter(func(op): return op["side"] == "B")[0]
	var side: Dictionary = engine.state["sides"]["A"]
	engine.activate_operative(operative["uid"], "engage")
	engine.state["eq_markers"] = [{"kind": "smoke", "pos": enemy["pos"]}]
	var before := var_to_bytes(engine.state)
	var rng_before := engine.rng.state
	var action := Combat.best_shot(engine, operative)
	_check(action.get("auspex", false) and not action.get("shot_eval", {}).get("obscured", true), "AI chooses a worthwhile scan through Smoke")
	_check(var_to_bytes(engine.state) == before and engine.rng.state == rng_before, "Comparing profiles and scan does not alter state or RNG")
	if action.is_empty():
		return
	var actual := Combat.commit_shot(engine, operative, enemy, action)
	_check(not actual.get("obscured", true) and side["used_ploys_tp"].has("dw_advanced_auspex"), "The shot commits the scan and removes Obscured")
	var weapon: Dictionary = action["weapon"].duplicate(true)
	weapon["normal_dmg"] = 4
	weapon["crit_dmg"] = 5
	weapon["rules"]["piercing"] = 3
	var session := KTCombat.create_shooting_session(operative, enemy, weapon, action["shot_eval"], engine.state, engine.rng, true, true)
	session["step"] = "attack_reroll"
	session["atk_dice"] = [{"val": 1}, {"val": 1}, {"val": 2}, {"val": 2}]
	var cp: int = side["cp"]
	_check(Combat.try_paid_reroll(engine, session, "atk_dice") and side["used_ploys_tp"].has("dw_xenos"), "AI selects the stronger legal Chaos same-face reroll")
	_check(side["cp"] == cp - 1 and session["atk_dice"].filter(func(die): return die.get("rerolled", false)).size() == 2,
		"Xenos pays once and rerolls exactly one face value")
	side["cp"] = 4
	enemy["wounds_cur"] = 13
	session["atk_dice"] = [{"val": 1}, {"val": 1}, {"val": 1}, {"val": 1}]
	_check(Combat.try_paid_reroll(engine, session, "atk_dice") and Combat.try_paid_reroll(engine, session, "atk_dice") and side["cp"] == 2,
		"Two useful command rerolls are allowed in one attack pool")


func _test_concealed_headtaker() -> void:
	var engine := _setup("dw_headhunter")
	var operative: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == "dw_headhunter")[0]
	var enemy: Dictionary = engine.state["operatives"].filter(func(op): return op["side"] == "B")[0]
	operative["pos"] = Vector2(5, 8)
	enemy["pos"] = Vector2(10, 8)
	enemy["wounds_cur"] = 3
	var map: Dictionary = engine.state["map"]
	map["passage_features"] = {}
	map["terrains"] = [{"id": "ambush-wall", "name": "Wall", "kind": "heavy_wall", "rect": Rect2(7, 7, 0.7, 2), "elevation": 2.6}]
	for objective: Dictionary in map["objectives"]:
		objective["pos"] = Vector2(23, 15)
	engine.recalculate_objectives_and_kills()
	var pick := KTAI.pick_operative_to_activate(engine, "A")
	_check(pick.get("order") == "conceal", "Headtaker chooses Conceal when it can ambush an unseen enemy")
	engine.activate_operative(operative["uid"], "conceal")
	_check(enemy["uid"] in operative["dw_headtaker_unseen"], "The engine records the actual unseen target at activation")
	var action := KTAI.decide_next_operative_action(engine, operative)
	_check(action.get("move_type") == "charge" and engine.execute_move(operative["uid"], "charge", action["waypoints"])["ok"],
		"Headtaker takes and legally completes a concealed charge around the wall")


func _test_final_turn_reroll() -> void:
	var engine := _setup()
	var operative: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == "dw_marksman")[0]
	var enemy: Dictionary = engine.state["operatives"].filter(func(op): return op["side"] == "B")[0]
	var side: Dictionary = engine.state["sides"]["A"]
	side["cp"] = 2
	side["used_ploys_tp"] = ["dw_xenos"]
	var weapon: Dictionary = operative["weapons"].filter(func(w): return w["kind"] == "ranged")[0].duplicate(true)
	weapon["normal_dmg"] = 1
	weapon["crit_dmg"] = 1
	weapon["hit"] = 3
	weapon["rules"] = {"piercing": 3}
	var shot := KTGeometry.evaluate_shot(operative, enemy, weapon, engine.state)
	var session := KTCombat.create_shooting_session(operative, enemy, weapon, shot, engine.state, engine.rng, true, true)
	session["step"] = "attack_reroll"
	session["atk_dice"] = [{"val": 1}]
	_check(not Combat.try_paid_reroll(engine, session, "atk_dice") and side["cp"] == 2,
		"Before TP4 the AI can reserve CP when a reroll yields only modest damage")
	engine.state["tp"] = 4
	_check(Combat.try_paid_reroll(engine, session, "atk_dice") and side["cp"] == 1,
		"TP4 pays for a useful reroll below the earlier-turn threshold")
	enemy["wounds_cur"] = 1
	session["atk_dice"] = [{"val": 6}, {"val": 1}]
	var rng_before := engine.rng.state
	_check(not Combat.try_paid_reroll(engine, session, "atk_dice") and side["cp"] == 1 and engine.rng.state == rng_before,
		"TP4 preserves CP and RNG when a reroll cannot improve the attack")


func _test_final_turn_transhuman() -> void:
	var engine := _setup()
	var operative: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == "dw_marksman")[0]
	var enemy: Dictionary = engine.state["operatives"].filter(func(op): return op["side"] == "B")[0]
	var side: Dictionary = engine.state["sides"]["A"]
	side["cp"] = 1
	var weapon: Dictionary = enemy["weapons"].filter(func(w): return w["kind"] == "ranged")[0]
	var shot := KTGeometry.evaluate_shot(enemy, operative, weapon, engine.state)
	var session := KTCombat.create_shooting_session(enemy, operative, weapon, shot, engine.state, engine.rng, true, true)
	session["step"] = "defence_roll"
	session["retained_atk"] = {"crits": 1, "normals": 0, "devastating_mw": 0}
	session["crit_dmg"] = 2
	session["auto_def_normals"] = 1
	session["auto_def_crits"] = 0
	session["def_dice"] = []
	Combat.use_transhuman(engine, session)
	_check(not session["transhuman_used"] and side["cp"] == 1, "Before TP4 Transhuman can conserve CP against a minor wound")
	engine.state["tp"] = 4
	session["auto_def_normals"] = 0
	Combat.use_transhuman(engine, session)
	_check(not session["transhuman_used"] and side["cp"] == 1, "TP4 declines Transhuman without a save to upgrade")
	session["auto_def_normals"] = 1
	Combat.use_transhuman(engine, session)
	_check(session["transhuman_used"] and side["cp"] == 0, "TP4 pays for a useful Transhuman save even without impending injury")


func _test_final_turn_auspex() -> void:
	var engine := _setup()
	var operative: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == "dw_marksman")[0]
	var enemy: Dictionary = engine.state["operatives"].filter(func(op): return op["side"] == "B")[0]
	var side: Dictionary = engine.state["sides"]["A"]
	side["cp"] = 2
	var weapon: Dictionary = operative["weapons"].filter(func(w): return w["kind"] == "ranged")[0].duplicate(true)
	weapon["attacks"] = 2
	weapon["normal_dmg"] = 1
	weapon["crit_dmg"] = 1
	weapon["hit"] = 2
	weapon["rules"] = {"piercing": 3}
	weapon["id"] = "test_light_profile"
	operative["weapons"] = [weapon]
	engine.activate_operative(operative["uid"], "engage")
	engine.state["eq_markers"] = [{"kind": "smoke", "pos": enemy["pos"]}]
	_check(not Combat.best_shot(engine, operative).get("auspex", false), "Before TP4 the AI can reserve CP when a scan yields only modest damage")
	engine.state["tp"] = 4
	var shot := Combat.best_shot(engine, operative)
	_check(shot.get("auspex", false) and not shot["shot_eval"]["obscured"], "TP4 uses a scan that reliably adds modest damage")

	engine.state["eq_markers"] = []
	engine.state["active_is_counteract"] = true
	operative["order"] = "conceal"
	engine.state["tp"] = 3
	_check(not KTAI._want_auspex_tracking(engine, operative), "Before TP4 a modest counteract shot can wait")
	engine.state["tp"] = 4
	_check(KTAI._want_auspex_tracking(engine, operative), "TP4 uses Auspex Tracking to enable a meaningful counteract shot")
	engine.state["eq_markers"] = [{"kind": "smoke", "pos": enemy["pos"]}]
	side["cp"] = 1
	_check(not KTAI._want_auspex_tracking(engine, operative),
		"Tracking does not spend the last CP on a shot that also needs a paid scan")
	side["cp"] = 2
	_check(KTAI._want_auspex_tracking(engine, operative), "Tracking permits a worthwhile shot when both ploys can be paid")
	enemy["deployed"] = false
	_check(not KTAI._want_auspex_tracking(engine, operative), "TP4 declines tracking when it would buy no legal attack")
