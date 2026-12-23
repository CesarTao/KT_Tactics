extends SceneTree

var failures := 0


func _initialize() -> void:
	var engine := KTEngine.new(27)
	check(engine.has_method("use_kasrkin_skills"), "Kasrkin exposes its strategic gambit")
	if failures > 0:
		quit(1)
		return
	_run(engine)
	_run_specialists()
	_run_interrupts()
	_run_firefight_ploys()
	_run_full_hotseat(KTData.DEFAULT_MAP_ID)
	_run_full_hotseat("tomb_world_06_tts")
	print("Kasrkin actions: %d failed" % failures)
	quit(1 if failures else 0)


func _run(engine: KTEngine) -> void:
	engine.start_match("hotseat", "A", "", "", KTData.DEFAULT_MAP_ID, {"A": "IMP-KAS", "B": "IMP-DW"})
	engine.auto_deploy_all()
	check(engine.state["phase"] == "INITIATIVE", "Kasrkin can deploy their legal default roster")
	if engine.state["sides"]["A"]["team_id"] != "IMP-KAS":
		check(false, "Kasrkin team is registered")
		return
	var sergeant: Dictionary
	var trooper: Dictionary
	for op: Dictionary in engine.state["operatives"]:
		if op["side"] != "A":
			continue
		if str(op["op_id"]).begins_with("kas_sergeant_"):
			sergeant = op
		elif op["op_id"] == "kas_trooper":
			trooper = op
	engine.state["map"]["terrains"] = []
	engine.state["phase"] = "STRATEGY"
	engine.state["turn_side"] = "A"
	engine.state["sides"]["A"]["primary_op"] = "key"
	var cp: int = engine.state["sides"]["A"]["cp"]
	check(not engine.call("use_kasrkin_skills", "A", ["move", "move"])["ok"], "Duplicate techniques fail")
	check(engine.call("use_kasrkin_skills", "A", ["move", "focus"])["ok"], "Living Sergeant enables two distinct team techniques")
	check(engine.state["sides"]["A"]["cp"] == cp and engine.get_effective_move_inches(sergeant, "reposition") == 7.0
		and engine.get_effective_move_inches(sergeant, "charge") == 8.0, "Gambit is free and adds movement only to Reposition")
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "A"
	engine.activate_operative(trooper["uid"], "engage")
	trooper["ap_left"] = 3
	var weapon: Dictionary = engine.get_usable_ranged_weapons(trooper)[0]
	check(engine.commit_shooting_action_cost(trooper, weapon), "First qualifying shot uses ordinary AP")
	check(not engine.get_available_actions(trooper)["guard"]["enabled"], "The additional Kasrkin shot cannot be used for Guard")
	check(engine.get_available_actions(trooper)["shoot"]["enabled"] and engine.commit_shooting_action_cost(trooper, weapon), "Stationary trooper can shoot twice")
	check(int(trooper["ap_left"]) == 1 and not engine.get_available_actions(trooper)["dash"]["enabled"], "Second shot locks movement for this activation")


func _duel() -> KTEngine:
	var engine := KTEngine.new(61)
	engine.start_match("hotseat", "A", "", "", KTData.DEFAULT_MAP_ID, {"A": "IMP-KAS", "B": "IMP-DW"})
	engine.auto_deploy_all()
	engine.state["map"]["terrains"] = []
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "A"
	engine.state["sides"]["A"]["cp"] = 4
	for op: Dictionary in engine.state["operatives"]:
		op["deployed"] = false
	return engine


func _put(engine: KTEngine, profile: String, position: Vector2) -> Dictionary:
	for op: Dictionary in engine.state["operatives"]:
		if op["op_id"] == profile:
			op["pos"] = position
			op["deployed"] = true
			return op
	return {}


func _run_specialists() -> void:
	var engine := _duel()
	var recon := _put(engine, "kas_recon", Vector2(6, 6))
	var ally := _put(engine, "kas_trooper", Vector2(7.7, 6))
	var foe := _put(engine, "dw_sergeant", Vector2(13, 6))
	engine.activate_operative(recon["uid"], "engage")
	check(engine.execute_unique_action(recon["uid"], "kas_scan")["ok"] and KTGeometry.kasrkin_target_scanned(ally, foe, engine.state),
		"Scan applies dynamically to targets in range for friendly Kasrkin")
	foe["pos"] = Vector2(20, 6)
	check(not KTGeometry.kasrkin_target_scanned(ally, foe, engine.state), "Moving out of Scan range removes the effect")
	engine.end_operative_activation()
	engine.state["turn_side"] = "A"
	var vox := _put(engine, "kas_vox", Vector2(3, 4))
	var demo := _put(engine, "kas_demo", Vector2(4, 8))
	engine.activate_operative(vox["uid"], "engage")
	check(engine.execute_target_action(vox["uid"], "kas_vox", ally["uid"])["ok"] and engine.execute_target_action(vox["uid"], "kas_vox", demo["uid"])["ok"],
		"Vox-Trooper may grant two allies APL in one activation")
	check(engine._op_apl(ally) == 3 and int(vox["ap_left"]) == 0 and not engine.execute_target_action(vox["uid"], "kas_vox", ally["uid"])["ok"], "Vox uses ordinary AP and caps APL")
	engine.end_operative_activation()
	engine.state["turn_side"] = "A"
	engine.activate_operative(ally["uid"], "engage")
	check(engine.use_smoke_grenade(ally["uid"], Vector2(9, 6))["ok"] and engine.grenades_left("A", "smoke") == 0,
		"Trooper has an independent smoke use without equipment")
	engine.end_operative_activation()
	check(engine._op_apl(ally) == 2 and not engine._kasrkin_grenade_available(ally, "smoke"), "Bonus APL expires and smoke is shared per TP")
	engine.state["turn_side"] = "A"
	var sgt := _put(engine, "kas_sergeant_plasma", Vector2(4, 4))
	engine.activate_operative(sgt["uid"], "engage")
	check(engine.use_kasrkin_action(sgt["uid"], "kas_tactical_command", ally["uid"], "move")["ok"]
		and engine.get_effective_move_inches(ally, "reposition") == 7.0 and sgt["ap_left"] == 3, "Tactical Command adds a distinct skill for 0 AP")


func _run_interrupts() -> void:
	var engine := _duel()
	var demo := _put(engine, "kas_demo", Vector2(8, 9))
	var enemy := _put(engine, "dw_sergeant", Vector2(13, 7.5))
	engine.activate_operative(demo["uid"], "engage")
	check(engine.use_kasrkin_action(demo["uid"], "kas_place_mine", "", Vector2(8, 7.5))["ok"], "Demo-Trooper can place its carried mine")
	check(engine.kasrkin_followup()["kind"] == "mine_dash" and engine.begin_kasrkin_followup(demo["uid"])["ok"], "Placing a mine offers a contained free Dash")
	check(not engine.get_available_actions(demo)["shoot"]["enabled"] and engine.execute_move(demo["uid"], "dash", [Vector2(8, 9), Vector2(8, 11)])["ok"],
		"Free Dash permits only Dash and the owner does not trigger its mine")
	check(demo["ap_left"] == 1 and engine.kasrkin_free_action().is_empty(), "Free Dash preserves the original activation AP")
	engine.end_operative_activation()
	engine.state["turn_side"] = "B"
	engine.activate_operative(enemy["uid"], "engage")
	var end := Vector2(7, 7.5)
	check(engine.execute_move(enemy["uid"], "reposition", [Vector2(13, 7.5), end])["ok"] and enemy["pos"] != end,
		"Melta mine interrupts movement at the first contact even when the unit survives")
	check(engine._eq_marks().all(func(mark): return mark["kind"] != "kas_mine"), "Triggered mine is removed")
	var victim := _put(engine, "kas_trooper", Vector2(4, 4))
	var medic := _put(engine, "kas_medic", Vector2(5.3, 4))
	check(engine.kasrkin_before_damage(victim, 10, {"kas_shooting_targets": [medic["uid"]]}) == 10, "Targeted medic cannot intervene")
	engine.state["mode"] = "ai"
	engine.state["human_side"] = "B"
	check(engine.kasrkin_before_damage(victim, 10, {}) == 10 and engine.kasrkin_medic_offer().is_empty(),
		"An AI-controlled Kasrkin does not interrupt combat for an optional rescue")
	engine.state["human_side"] = "A"
	var damage := engine.kasrkin_before_damage(victim, 10, {"attacker_uid": enemy["uid"]})
	victim["wounds_cur"] -= damage
	check(victim["wounds_cur"] == 1 and not engine.kasrkin_medic_offer().is_empty(), "Rescue is offered before incapacitation or casualty scoring")
	engine.resolve_kasrkin_medic(true)
	check(engine.kasrkin_before_damage(victim, 3, {}) == 0 and engine._op_apl(victim) == 1, "Rescue protects against the remaining damage from the same action")
	engine.finish_kasrkin_damage_action()
	check(engine.kasrkin_before_damage(victim, 3, {}) == 3 and not victim["incapacitated"], "Rescue protection expires with the action")
	engine.skip_kasrkin_followup()
	engine = _duel()
	var recon := _put(engine, "kas_recon", Vector2(5, 5))
	var soldier := _put(engine, "kas_trooper", Vector2(7, 5))
	engine.state["phase"] = "STRATEGY"
	engine.state["tp"] = 2
	check(engine.use_strategic_ploy("A", "kas_relocate", recon["uid"])["ok"] and engine.state["sides"]["A"]["cp"] == 4,
		"Relocate targeting the Recon-Trooper is free in TP2")
	check(engine.kasrkin_followup()["uids"].has(soldier["uid"]) and engine.begin_kasrkin_followup(soldier["uid"])["ok"], "Relocate lets the player pick the order of eligible free Dashes")
	check(engine.execute_move(soldier["uid"], "dash", [Vector2(7, 5), Vector2(8, 5)])["ok"]
		and engine.state["phase"] == "STRATEGY" and engine.state["turn_side"] == "B", "Relocate resumes the strategy handoff")
	engine.skip_kasrkin_followup()


func _run_firefight_ploys() -> void:
	var engine := _duel()
	var trooper := _put(engine, "kas_trooper", Vector2(4, 7))
	var foe := _put(engine, "dw_sergeant", Vector2(6.7, 5))
	trooper["order"] = "engage"
	engine.state["initiative_side"] = "B"
	engine.state["turn_side"] = "B"
	engine._kasrkin_open_firefight()
	check(engine.kasrkin_followup()["kind"] == "seize" and engine.begin_kasrkin_followup(trooper["uid"])["ok"], "Only the non-initiative side is offered Seize")
	check(not engine.get_available_actions(trooper)["dash"]["enabled"] and engine.get_available_actions(trooper)["shoot"]["enabled"], "Seize permits a non-moving 1 AP action")
	var weapon: Dictionary = engine.get_usable_ranged_weapons(trooper)[0]
	var ap := int(engine.kasrkin_free_action()["saved"]["ap_left"])
	check(engine.commit_shooting_action_cost(trooper, weapon), "Seize can commit a shot")
	engine.complete_operative_action(trooper)
	check(engine.state["turn_side"] == "B" and trooper["ready"] and trooper["ap_left"] == ap, "Seize resumes initiative without spending normal AP or readiness")
	var demo := _put(engine, "kas_demo", Vector2(5, 5))
	engine.state["turn_side"] = "A"
	engine.activate_operative(demo["uid"], "engage")
	check(engine.execute_move(demo["uid"], "fall_back", [Vector2(5, 5), Vector2(3, 5)])["ok"], "The active operative can Fall Back")
	check(engine.kasrkin_followup().get("kind") == "cover" and engine.begin_kasrkin_followup(trooper["uid"])["ok"], "Fall Back can offer Cover Retreat to a nearby ally")
	check(engine.commit_shooting_action_cost(trooper, weapon) and not engine.get_available_actions(trooper)["dash"]["enabled"], "Cover Retreat only permits a shot")
	engine.complete_operative_action(trooper)
	check(engine.state["active_op_uid"] == demo["uid"] and demo["ap_left"] == 0 and trooper["ap_left"] == ap,
		"Cover Retreat finishes the original Fall Back and restores the original actor")
	foe["apl_base"] = 2
	foe["pos"] = Vector2(4.2, 5)
	trooper["deployed"] = false
	engine._eq_marks().append({"kind": "banner", "side": "A", "pos": Vector2(3.6, 5)})
	var chosen := engine.kasrkin_tie_markers("A", false)
	check(chosen.size() == 1 and engine.use_kasrkin_tie("A", chosen[0], false)["ok"], "No Ground can choose a mission marker during an activation")
	var result := engine._marker_apl(Vector2(3.6, 5))
	check(result["A"] > result["B"] and result["B"] == 2, "No Ground breaks exactly a 2–2 mission marker tie")
	engine.end_operative_activation()
	result = engine._marker_apl(Vector2(3.6, 5))
	check(result["A"] == 2 and result["B"] == 2, "The mission tie effect expires at activation end")


func _run_full_hotseat(map_id: String) -> void:
	var engine := KTEngine.new(806)
	engine.start_match("hotseat", "A", "sharpshooter", "dueller", map_id, {"A": "IMP-KAS", "B": "IMP-AOD"})
	engine.auto_deploy_all()
	for _step in range(512):
		if engine.state["phase"] == "GAME_OVER":
			break
		var side: String = engine.state["turn_side"]
		match engine.state["phase"]:
			"INITIATIVE": engine.auto_initiative()
			"STRATEGY":
				if engine.needs_primary_op(side):
					engine.choose_primary_op(side, "key")
				elif engine.can_use_kasrkin_skills(side):
					engine.use_kasrkin_skills(side, ["move", "focus"])
				else:
					engine.pass_strategy(side)
			"FIREFIGHT":
				if not engine.kasrkin_followup().is_empty():
					engine.skip_kasrkin_followup()
				elif not engine.state["active_op_uid"].is_empty():
					engine.end_operative_activation()
				else:
					var ready: Array = engine.state["operatives"].filter(func(op):
						return op["ready"] and engine.can_operative_be_selected_for_turn(op)["ok"])
					if ready.is_empty():
						engine.pass_counteract(side)
					else:
						engine.activate_operative(ready[0]["uid"], "engage")
	check(engine.state["phase"] == "GAME_OVER" and engine.state["tp"] == 4, "Four turning points complete in hotseat on " + map_id)


func check(ok: bool, label: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + label)
	if not ok:
		failures += 1
