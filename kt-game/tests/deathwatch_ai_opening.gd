extends SceneTree

const SETUP_PATH := "res://src/core/kt_deathwatch_setup_ai.gd"
const DW := "IMP-DW"
const FRONT_PROFILES := ["dw_sergeant", "dw_protector", "dw_crusher", "dw_blademaster", "dw_headhunter"]
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var opening: Script = load(SETUP_PATH) if ResourceLoader.exists(SETUP_PATH) else null
	if opening == null or not opening.can_instantiate():
		_check(false, "Deathwatch opening policy is available")
	else:
		_test_roster(opening, "IMP-AOD", KTData.DEFAULT_MAP_ID, ["dw_crusher", "dw_gunner", "dw_blademaster"])
		_test_roster(opening, "IMP-AOD", KTData.TOMB_WORLD_MAP_ID, ["dw_crusher", "dw_gunner", "dw_marksman"])
		_test_roster(opening, "IMP-KAS", KTData.DEFAULT_MAP_ID, ["dw_marksman", "dw_disruptor", "dw_headhunter"])
		_test_roster(opening, "XEN-HOA", KTData.DEFAULT_MAP_ID, ["dw_headhunter", "dw_blademaster", "dw_marksman"])
		_test_profiles()
		_test_secret_roster(opening)
		_test_anchor_priority(opening)
		_test_free_lanes(opening)
		_test_revealed_roster(opening)
		for map_id: String in KTData.selectable_map_ids():
			_test_deployment(opening, map_id, false)
			_test_deployment(opening, map_id, true)
		_test_no_staging(opening)
	print("Deathwatch AI opening: %d failed" % failures)
	quit(1 if failures else 0)


func _test_profiles() -> void:
	const Profiles := preload("res://src/core/kt_dw_profiles.gd")
	var team := KTData.get_team(DW)
	var complete := Profiles.RATINGS.size() == 11
	for template: Dictionary in team.operatives:
		var profile: Dictionary = Profiles.RATINGS.get(template.id,{})
		complete = complete and profile.has_all(["melee","fire","defence"]) and profile.size() == 3 and profile.fire is Vector3
	_check(complete, "All Deathwatch profiles rate melee, three fire tiers and defence")
	var gun := {"op_id":"dw_hordeslayer"}
	_check(Profiles.fire(gun,6) == Profiles.fire(gun,5) and Profiles.fire(gun,5) > Profiles.fire(gun,4) and Profiles.fire(gun,4) > Profiles.fire(gun,3) and Profiles.fire(gun,3) == Profiles.fire(gun,2), "Armour tiers include 6+ and 2+")
	var mix := Profiles.armour_mix([{"save":5},{"save":2}])
	_check(is_equal_approx(Profiles.rating(gun,mix).y, (Profiles.fire(gun,5)+Profiles.fire(gun,2))/2), "Mixed armour weights each opponent once")
	var light := Profiles.rank_squads(team,10,false,Vector3.RIGHT)
	var heavy := Profiles.rank_squads(team,10,false,Vector3(0,0,1))
	_check("dw_hordeslayer" in light[0].ids and "dw_gunner" in heavy[0].ids, "Same size, different enemy saves favour different shooters")
	_check(light == Profiles.rank_squads(team,8,false,Vector3.RIGHT), "No extra crowd bonus for more non-elites")


func _match(opponent: String, map_id: String, swap: bool = false, dw_side := "B") -> KTEngine:
	var engine := KTEngine.new(19)
	var human := "A" if dw_side == "B" else "B"
	engine.start_match("ai", human, "sharpshooter", "dueller", map_id, {human: opponent, dw_side: DW}, 1, 2025)
	engine.choose_drop_zone(swap)
	return engine


func _test_roster(opening: Script, opponent: String, map_id: String, expected: Array) -> void:
	var engine := _match(opponent, map_id)
	var choices: Array = opening.roster_candidates(engine, "B")
	var tomb: Array = opening.roster_candidates(_match(opponent,"tomb_world_05_tts"),"B")
	if opponent in ["IMP-KAS","XEN-HOA"] and map_id.begins_with("volkus"):
		_check(choices != tomb and choices.any(func(c): return "dw_headhunter" in c["ids"]), "Volkus favours the Headhunter against non-elites")
	else:
		_check(choices == tomb, "Elite match-up has no Volkus Headhunter bonus")
	_check(choices.size() == 5 and choices[0].get("evaluated",0) == 266, "Rank all legal squads and offer five")
	_check(choices.any(func(c): return c["ids"].any(func(id): return id in ["dw_bombard","dw_breacher","dw_hordeslayer"])), "Heavy armour competes")
	_check(not choices.is_empty(), "Provides roster candidates for %s on %s" % [opponent, map_id])
	if choices.is_empty():
		return
	for choice: Dictionary in choices:
		var ids: Array = choice["ids"]
		_check(KTEngine.validate_roster(KTData.get_team(DW), ids)["ok"], "Every roster candidate is engine-legal")
		_check(ids.size() == 5 and not choice["reason"].is_empty(), "Five duties are presented for a legal team")
	_check(choices.all(func(c): return c["rating"] <= choices[0]["rating"] + 0.0001), "Best raw fit leads the shortlist")
	for id: String in expected:
		_check(choices.any(func(c): return id in c["ids"]), "Shortlist considers %s" % id)


func _test_anchor_priority(opening: Script) -> void:
	for opponent in ["XEN-HOA", "IMP-AOD", "IMP-KAS"]:
		for map_id in ["tomb_world_04_tts","volkus_25_01"]:
			var choices: Array = opening.roster_candidates(_match(opponent,map_id), "B")
			var anchored := choices.filter(func(c): return "dw_protector" in c["ids"]).size()
			print("Protector ",opponent," ",map_id," ",anchored,"/5 ",choices[0]["ids"])
			_check("dw_protector" in choices[0]["ids"] and anchored >= 3, "Prefer the Protector in the top squad and most alternatives")


func _test_secret_roster(opening: Script) -> void:
	var engine := _match("IMP-AOD", KTData.DEFAULT_MAP_ID)
	var choices: Array = opening.roster_candidates(engine, "B")
	engine.state["setup"]["rosters"]["A"] = _assault_roster()
	_check(opening.roster_candidates(engine, "B") == choices, "A privately submitted roster cannot change Deathwatch's choice")


func _assault_roster() -> Array:
	return ["aod_captain", "aod_assault_warrior", "aod_assault_warrior", "aod_assault_warrior",
			"aod_assault_warrior", "aod_assault_warrior"]


func _test_revealed_roster(opening: Script) -> void:
	for assault: bool in [false, true]:
		var engine := _match("IMP-AOD", KTData.DEFAULT_MAP_ID)
		for _i in range(2):
			var side := engine.setup_side()
			var ids := _assault_roster() if assault and side == "A" else engine.default_roster(side)
			_check(engine.confirm_roster(side, ids)["ok"], "Revealed-roster test submits a legal selection")
		engine.confirm_roster_reveal()
		var choice: Dictionary = opening.equipment_candidates(engine, "B")[0]
		var has_double_smoke: bool = choice["opts"].get("utility") == "smoke2"
		_check(has_double_smoke != assault, "Smoke priority follows the actually revealed enemy weapons")


func _test_deployment(opening: Script, map_id: String, swap: bool) -> void:
	var dw_side := "A" if map_id.ends_with("_tts") else "B"
	var engine := _match("IMP-KAS", map_id, swap, dw_side)
	while engine.state["phase"] == "SELECT":
		var side := engine.setup_side()
		var roster: Array = opening.roster_candidates(engine, side)[0]["ids"] if side == dw_side else engine.default_roster(side)
		if not engine.confirm_roster(side, roster)["ok"]:
			_check(false, "Roster confirmation progresses")
			return
	engine.confirm_roster_reveal()
	while engine.state["phase"] == "EQUIP":
		var side := engine.setup_side()
		var choices: Array = opening.equipment_candidates(engine, side) if side == dw_side else [{"ids": [], "opts": {}}]
		var choice: Dictionary = choices[0]
		if side == dw_side:
			_check(choice["ids"].size() == 5 and choice["ids"].has("dw_rule_4") and choice["ids"].has("dw_rule_5"),
					"Sergeant enables five equipment options including both fixed choices")
			_check(choice["ids"].has("UNI-EQ-utilitygrenades") and choice["opts"]["utility"] == "smoke2",
					"A shooting roster calls for two smoke grenades")
		if not engine.confirm_equipment(side, choice["ids"], choice["opts"])["ok"]:
			_check(false, "Equipment confirmation progresses")
			return
	engine.confirm_equipment_reveal()
	while engine.state["phase"] == "TACOP":
		var side := engine.setup_side()
		var result: Dictionary = opening.choose_tac_op(engine, side) if side == dw_side \
				else engine.choose_tac_op(side, engine.default_tac_op(side))
		if not result["ok"]:
			_check(false, "Tac op confirmation progresses")
			return
	_check(engine.tac_op_of(dw_side) == "dominate", "Deathwatch chooses Dominate")
	for _i in range(24):
		if engine.state["phase"] == "EQDEPLOY":
			var side := engine.eq_deploy_side()
			var result: Dictionary = opening.equipment_deploy_next(engine, side) if side == dw_side else engine.ai_eq_deploy_next()
			_check(result["ok"], "Deployable equipment is placed or yields legally")
		elif engine.state["phase"] == "DEPLOY":
			var side := engine.deploy_side()
			var result: Dictionary = opening.deploy_next(engine, side) if side == dw_side else engine.ai_deploy_next()
			_check(result["ok"], "Every operative deployment is accepted")
		else:
			break
	var description := "%s (%s, swapped=%s)" % [map_id, dw_side, swap]
	_check(engine.state["phase"] == "INITIATIVE", "Setup reaches initiative after both sides deploy on " + description)
	var roles := {"attack": 0, "center": 0, "defend": 0}
	var goals := {}
	var lane_units := {"attack": [], "center": [], "defend": []}
	for op: Dictionary in engine.state["operatives"]:
		if op["side"] != dw_side:
			continue
		_check(not op.has("dw_tp1_stage"),"No TP1 staging hint")
		var role := str(op.get("dw_opening_role", ""))
		if not roles.has(role):
			_check(false, "Every deployed Deathwatch operative has an opening role")
			continue
		roles[role] += 1
		lane_units[role].append(op)
		goals[op.get("dw_opening_objective", "")] = true
		_check(op["order"] == "conceal", "Operatives deploy with Conceal orders")
	_check(goals.size() >= 2 and not goals.has(""), "Deployment covers multiple scoring routes on " + description)
	if lane_units["attack"].size() == 1:
		_check(lane_units["attack"][0]["op_id"] in FRONT_PROFILES, "A lone attacker can handle contact")


func _test_no_staging(opening: Script) -> void:
	var engine := _match("IMP-KAS", KTData.DEFAULT_MAP_ID)
	engine.state["map"]["terrains"].clear()
	var dz: Rect2 = engine.state["map"]["drop_zone_b"]
	var toward_enemy: Vector2 = dz.get_center().direction_to(engine.state["map"]["drop_zone_a"].get_center())
	var goal := dz.get_center() + toward_enemy * 3.0
	engine.state["map"]["objectives"] = [
		{"id": "obj_1", "pos": goal},
		{"id": "obj_2", "pos": KTData.board_size(engine.state["map"]) / 2.0},
		{"id": "obj_3", "pos": engine.state["map"]["drop_zone_a"].get_center()},
	]
	while engine.state["phase"] == "SELECT":
		var side := engine.setup_side()
		engine.confirm_roster(side, engine.default_roster(side))
	engine.confirm_roster_reveal()
	var choices: Array = opening.equipment_candidates(engine,"B")
	engine.state["map"]["objectives"].reverse()
	_check(not choices.is_empty() and opening.equipment_candidates(engine,"B") == choices,"Equipment independent of staging")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + label)


func _test_free_lanes(opening: Script) -> void:
	var ops := []
	for id in ["dw_sergeant","dw_blademaster","dw_disruptor","dw_hordeslayer","dw_marksman"]:
		ops.append({"uid":id,"op_id":id})
	var spread := {"dw_sergeant":"attack","dw_blademaster":"center","dw_disruptor":"defend","dw_hordeslayer":"center","dw_marksman":"center"}
	var narrow := spread.duplicate()
	narrow["dw_marksman"] = "defend"
	var need := {"center":{"need":8.0,"fire":1.0},"attack":{"need":4.0,"fire":0.0},"defend":{"need":2.0,"fire":0.0}}
	_check(opening._assignment_score(ops,spread,need) > opening._assignment_score(ops,narrow,need),"Heavy center demand can draw a third operative")
	need["defend"]["need"] = 7.0
	_check(opening._assignment_score(ops,narrow,need) > opening._assignment_score(ops,spread,need),"Enemy pressure changes the preferred split")
	var exposed := narrow.duplicate()
	exposed["dw_sergeant"] = "defend"
	exposed["dw_marksman"] = "attack"
	_check(opening._assignment_score(ops,narrow,need) > opening._assignment_score(ops,exposed,need),"Prefer independent combat ability for a lone push")
