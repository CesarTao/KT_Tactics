extends SceneTree

const Policy := preload("res://src/core/kt_deathwatch_ai.gd")
const AI := preload("res://src/core/kt_ai_interface.gd")
var failures := 0


func _initialize() -> void:
	_test_safe_advance()
	_test_secure()
	_test_scoring_tradeoff()
	_test_two_objectives()
	_test_tp2_hunt_preserves_capture()
	_test_dominate_carrier()
	_test_final_denial()
	_test_final_control()
	_test_final_kill_threshold()
	_test_enemy_response()
	_test_tomb_world_passage()
	_test_ai_opens_hatch()
	_test_ai_approaches_hatch()
	_test_ai_skips_exposed_hatch()
	print("Deathwatch AI tactics: %d failed" % failures)
	quit(1 if failures else 0)


func _setup(tp: int, map_id := "tomb_world_01") -> KTEngine:
	var engine := KTEngine.new(2026)
	engine.start_match("ai", "B", "dueller", "hardy", map_id, {"A": "IMP-DW", "B": "IMP-AOD"})
	engine.auto_deploy_all()
	engine.state["phase"] = "FIREFIGHT"
	engine.state["tp"] = tp
	engine.state["turn_side"] = "A"
	for op: Dictionary in engine.state["operatives"]:
		op["ready"] = false
		op["deployed"] = false
	return engine


func _operative(engine: KTEngine, side: String, id: String, point: Vector2) -> Dictionary:
	for op: Dictionary in engine.state["operatives"]:
		if op["side"] == side and (id.is_empty() or op["op_id"] == id):
			op["pos"] = point
			op["deployed"] = true
			op["ready"] = true
			return op
	return {}


func _training(engine: KTEngine) -> void:
	var map: Dictionary = engine.state["map"]
	map["drop_zone_a"] = Rect2(0, 0, 3, 12)
	map["drop_zone_b"] = Rect2(22, 0, 3, 12)
	map["passage_features"] = {}
	map["open_passages"] = []
	map["teleport_pads"] = {}
	map["terrains"] = [{"id": "wall", "name": "Wall", "kind": "heavy_wall", "rect": Rect2(8.5, 3.3, 0.7, 3.0), "elevation": 2.6}]
	map["objectives"][0]["pos"] = Vector2(7, 6.3)
	map["objectives"][1]["pos"] = Vector2(14, 13)
	map["objectives"][2]["pos"] = Vector2(22, 12)


func _test_safe_advance() -> void:
	var engine := _setup(1)
	_training(engine)
	var op := _operative(engine, "A", "dw_marksman", Vector2(3, 5))
	var enemy := _operative(engine, "B", "", Vector2(14, 5))
	engine.recalculate_objectives_and_kills()
	var pick := KTAI.pick_operative_to_activate(engine, "A")
	_check(pick.get("uid") == op["uid"] and pick.get("order") == "conceal", "TP1 activates the ranged Marksman in Conceal")
	_check(_submit(engine, op, {"kind": "activate", "order": pick["order"]})["ok"], "Conceal activation goes through the AI interface")
	var action := KTAI.decide_next_operative_action(engine, op)
	_check(action.get("kind") == "move" and action.get("move_type") in ["reposition", "dash"], "TP1 chooses to advance instead of attacking")
	_check(_submit(engine, op, action)["ok"] and op["pos"].x > 3 and op["order"] == "conceal", "TP1 advances while staying concealed")
	_check(not engine._op_contests_objective(op, engine.state["map"]["objectives"][0]), "TP1 stops short of the objective")
	_check(enemy["wounds_cur"] == enemy["wounds_max"], "No attack was committed")


func _test_secure() -> void:
	var engine := _setup(2)
	_training(engine)
	var op := _operative(engine, "A", "dw_protector", Vector2(3, 6.3))
	_operative(engine, "B", "", Vector2(14, 5))
	engine.recalculate_objectives_and_kills()
	_check(_submit(engine, op, {"kind": "activate", "order": "conceal"})["ok"], "TP2 starts with three AP")
	var before := var_to_bytes(engine.state)
	var rng := engine.rng.state
	var plan := Policy.plan(engine, op)
	_check(var_to_bytes(engine.state) == before and engine.rng.state == rng, "Looking ahead preserves live state and random rolls")
	var safe := 0
	var exposed := 0
	for option: Dictionary in plan.get("candidates", []):
		if not option["secures"]:
			continue
		if option["immediate_risk"] <= 0.001:
			safe += 1
		else:
			exposed += 1
	_check(safe > 0 and exposed > 0, "Both protected and exposed scoring landings were considered")
	_check(plan["chosen"]["secures"] and plan["chosen"]["immediate_risk"] <= 0.001, "Chooses the protected scoring landing")
	var move := KTAI.decide_next_operative_action(engine, op)
	_check(move.get("kind") == "move" and _submit(engine, op, move)["ok"], "Live dispatch executes the first step of Move then Secure")
	var next := KTAI.decide_next_operative_action(engine, op)
	_check(next.get("kind") == "secure" and next.get("objective_id") == "obj_1" and _submit(engine, op, next)["ok"]
		and engine.state["objectives_state"]["obj_1"]["secured_by"] == "A", "A fresh observation leads to the planned objective capture")


func _test_tomb_world_passage() -> void:
	var engine := _setup(2, "tomb_world_01_tts")
	var id := "hatch_4aa00a"
	var passage: Dictionary = engine.state["map"]["passage_features"][id]
	var center: Vector2 = passage["blocker"]["rect"].get_center()
	var normal := Vector2.RIGHT if passage["axis"] == 0 else Vector2.DOWN
	var op := _operative(engine, "A", "dw_protector", center + normal * 1.6)
	var landing := center - normal * 1.312
	engine.activate_operative(op["uid"], "conceal")
	var route := Policy.routes(engine, op, "reposition", landing)
	_check(not _has_passage_crossing(route, landing), "Closed Tomb World hatch never produces a crossing candidate")
	_check(engine.execute_terrain_action(op["uid"], "operate_hatch")["ok"] and passage["open"], "Engine opens the real Tomb World hatch")
	route = Policy.routes(engine, op, "reposition", landing)
	_check(_has_passage_crossing(route, landing), "Open hatch supplies a legal candidate with the extra inch charged")
	var through: Array = route.filter(func(option): return option["landing"].is_equal_approx(landing) and option["passage_cost"] == 1)
	if not through.is_empty():
		_check(_submit(engine, op, {"kind": "move", "move_type": "reposition", "waypoints": through[0]["waypoints"]})["ok"]
			and op["pos"].is_equal_approx(landing), "The live AI command crosses the open hatch")


func _hatch_fixture(start: Vector2) -> KTEngine:
	var engine := _setup(2)
	_training(engine)
	var map: Dictionary = engine.state["map"]
	var hatch := {"id": "test_hatch", "kind": "heavy_wall", "rect": Rect2(8.0, 5.1, 0.6, 1.8), "elevation": 2.6}
	map["terrains"] = [hatch, {"id": "north", "kind": "heavy_wall", "rect": Rect2(8, 0, 0.6, 5.1), "elevation": 2.6},
		{"id": "south", "kind": "heavy_wall", "rect": Rect2(8, 6.9, 0.6, 15.1), "elevation": 2.6}]
	map["passage_features"]["test_hatch"] = {"kind": "hatch", "axis": 0, "blocker": hatch, "wall_ids": ["north", "south"], "open": false}
	map["objectives"][0]["pos"] = Vector2(12, 6)
	_operative(engine, "A", "dw_protector", start)
	engine.recalculate_objectives_and_kills()
	return engine


func _test_ai_opens_hatch() -> void:
	var engine := _hatch_fixture(Vector2(6.5, 6))
	var map: Dictionary = engine.state["map"]
	var op := engine._live_operative("A", "dw_protector")
	engine.activate_operative(op["uid"], "conceal")
	var before := engine.ai_revision()
	var action := KTAI.decide_next_operative_action(engine, op)
	_check(action.get("kind") == "operate_hatch" and action.get("target") == "test_hatch", "AI plans to open the hatch in front of its objective")
	_check(engine.ai_revision() == before, "Hatch lookahead does not open it, spend AP, or roll dice")
	_check(not _submit(engine, op, {"kind": "operate_hatch", "target": "other"})["ok"]
		and engine.ai_revision() == before, "AI cannot operate a different hatch from the engine's legal target")
	if action.get("kind") != "operate_hatch":
		return
	_check(_submit(engine, op, action)["ok"] and op["ap_left"] == 2 and map["passage_features"]["test_hatch"]["open"],
		"AI opens through the command boundary and pays exactly 1 AP")
	var crossing := KTAI.decide_next_operative_action(engine, op)
	_check(crossing.get("kind") == "move" and _submit(engine, op, crossing)["ok"] and op["pos"].x > 8.6,
		"AI then takes a legal route through the hatch")
	_check(not _submit(engine, op, action)["ok"], "AI's open command cannot close an already open hatch")


func _test_ai_approaches_hatch() -> void:
	var engine := _hatch_fixture(Vector2(4.3, 6))
	var op := engine._live_operative("A", "dw_protector")
	engine.activate_operative(op["uid"], "conceal")
	var audit := {}
	var approach := KTAI.decide_next_operative_action(engine, op, {}, audit)
	_check(approach.get("move_type") == "dash" and audit.has("hatches") and audit.has("baseline"),
		"AI saves Reposition for crossing by approaching the hatch with Dash")
	if approach.get("kind") == "move" and _submit(engine, op, approach)["ok"]:
		var opening := KTAI.decide_next_operative_action(engine, op)
		_check(opening.get("kind") == "operate_hatch" and _submit(engine, op, opening)["ok"],
			"AI opens the intended hatch after the approach")


func _test_ai_skips_exposed_hatch() -> void:
	var engine := _hatch_fixture(Vector2(6.5, 6))
	var defender := engine._live_operative("A", "dw_protector")
	var enemy := _operative(engine, "B", "", Vector2(14, 6))
	enemy["weapons"] = [{"id":"fixture_rifle","name":"Rifle","kind": "ranged", "attacks": 4, "hit": 3, "normal_dmg": 4, "crit_dmg":5, "rules": {}}]
	engine.activate_operative(defender["uid"], "engage")
	var audit := {}
	var action := KTAI.decide_next_operative_action(engine, defender, {}, audit)
	_check(action.get("kind") != "operate_hatch" and "开门风险" in " ".join(audit.get("hatches", [])),
		"AI records the extra exposure and keeps an unsafe hatch closed")


func _test_scoring_tradeoff() -> void:
	var engine := _setup(2)
	_training(engine)
	engine.state["map"]["terrains"] = []
	var op := _operative(engine, "A", "dw_protector", Vector2(3, 6.3))
	_operative(engine, "B", "aod_sniper", Vector2(17, 5))
	engine.recalculate_objectives_and_kills()
	engine.activate_operative(op["uid"], "conceal")
	var plan := Policy.plan(engine, op)
	_check(not plan["candidates"].any(func(option): return option["secures"] and option["immediate_risk"] == 0.0),
		"The exposed objective fixture has no protected scoring landing")
	_check(plan["chosen"]["secures"] and plan["chosen"]["immediate_risk"] > 0, "TP2 can accept exposure when it is the only way to score")
	op["ap_left"] = 1
	plan = Policy.plan(engine, op)
	_check(not plan["candidates"].any(func(option): return option["secures"]), "A move with no AP left for Secure does not claim the score")


func _test_two_objectives() -> void:
	var engine := _setup(2)
	_training(engine)
	var marksman := _operative(engine, "A", "dw_marksman", Vector2(4, 6.3))
	var protector := _operative(engine, "A", "dw_protector", Vector2(11, 13))
	_operative(engine, "B", "", Vector2(19, 8))
	engine.recalculate_objectives_and_kills()
	_check(KTAI.pick_operative_to_activate(engine, "A")["uid"] == marksman["uid"], "TP2 assigns a nearby runner to the home objective")
	engine.state["objectives_state"]["obj_1"]["secured_by"] = "A"
	_check(KTAI.pick_operative_to_activate(engine, "A")["uid"] == protector["uid"], "After home is secured the Protector takes the centre assignment")


func _test_enemy_response() -> void:
	var engine := _setup(2)
	_training(engine)
	engine.state["map"]["terrains"] = []
	var op := _operative(engine, "A", "dw_protector", Vector2(4, 6.3))
	var enemy := _operative(engine, "B", "aod_captain", Vector2(14, 5))
	var threats := Policy._threats(engine, "A")
	_check(Policy._immediate_risk(engine, op, threats) == 0.0 and Policy._response_risk(engine, op, threats) > 0.0,
		"An out-of-range shooter can threaten the position after moving")
	enemy["pos"] = Vector2(10.5, 6.3)
	enemy["weapons"] = enemy["weapons"].filter(func(weapon): return weapon["kind"] == "melee")
	_check(Policy._response_risk(engine, op, Policy._threats(engine, "A")) > 0.0, "A legal charge into the defender's control range raises risk")
	enemy["ready"] = false
	_check(Policy._response_risk(engine, op, Policy._threats(engine, "A")) == 0.0, "An expended enemy does not project an ordinary activation")


func _test_tp2_hunt_preserves_capture() -> void:
	var engine := _setup(2)
	_training(engine)
	engine.state["map"]["terrains"] = []
	var marksman := _operative(engine, "A", "dw_marksman", Vector2(4, 6.3))
	var enemy := _operative(engine, "B", "aod_sniper", Vector2(11, 6.3))
	enemy["wounds_cur"] = 1
	enemy["ready"] = false
	enemy["order"] = "engage"
	var hunt := {"tp": 2, "priority": "hunt"}
	engine.recalculate_objectives_and_kills()
	_check(KTAI.pick_operative_to_activate(engine, "A", hunt).get("order") == "conceal", "TP2 hunt still keeps an achievable home capture in Conceal")
	engine.state["map"]["objectives"][0]["pos"] = Vector2(2, 19)
	engine.recalculate_objectives_and_kills()
	_check(KTAI.pick_operative_to_activate(engine, "A", {"tp": 1, "priority": "hunt"}).get("order") == "conceal",
		"TP2 keeps its safe default when the hunt intent belongs to a previous turning point")
	var pick := KTAI.pick_operative_to_activate(engine, "A", hunt)
	_check(pick.get("order") == "engage", "TP2 hunt uses an open shot when the runner cannot capture this activation")
	engine.activate_operative(marksman["uid"], "engage")
	var action := KTAI.decide_next_operative_action(engine, marksman, hunt)
	_check(action.get("kind") == "shoot" and action.get("target_uid") == enemy["uid"], "TP2 starts the compelling legal attack before staging")


func _test_dominate_carrier() -> void:
	var engine := _setup(3)
	_training(engine)
	var carrier := _operative(engine, "A", "dw_marksman", Vector2(4, 6.3))
	carrier["dominate_tokens"] = 2
	var ally := _operative(engine, "A", "dw_protector", Vector2(3, 10))
	ally["dominate_tokens"] = 1
	var sniper := _operative(engine, "B", "aod_sniper", Vector2(15, 5))
	engine.state["sides"]["A"]["tac_op"] = "dominate"
	engine.state["sides"]["A"]["vp_key"] = 6
	engine.state["sides"]["B"]["vp_key"] = 6
	engine.recalculate_objectives_and_kills()
	engine.activate_operative(carrier["uid"], "conceal")
	var action := KTAI.decide_next_operative_action(engine, carrier)
	var threats := Policy._threats(engine,"A")
	var risk := Policy._response_risk(engine,carrier,threats)
	var projected := carrier.duplicate()
	projected["pos"] = action.get("waypoints",[carrier["pos"]])[-1]
	_check(action.get("kind") == "move" and Policy._response_risk(engine,projected,threats) + Policy._immediate_risk(engine,projected,threats) < risk,
		"TP3 carrier can evade a legal sniper Dash and double shot")
	sniper["ready"] = false
	action = KTAI.decide_next_operative_action(engine,carrier)
	_check(action.get("kind") == "end", "TP3 keeps a protected Dominate carrier in place when no extra VP can be secured")


func _test_final_denial() -> void:
	var engine := _setup(4)
	_training(engine)
	engine.state["map"]["terrains"] = []
	var runner := _operative(engine, "A", "dw_marksman", Vector2(17, 12))
	engine.state["sides"]["A"]["vp_key"] = 6
	engine.state["objectives_state"]["obj_3"]["secured_by"] = "B"
	engine.recalculate_objectives_and_kills()
	engine.activate_operative(runner["uid"], "conceal")
	var action := KTAI.decide_next_operative_action(engine, runner)
	_check(action.get("kind") == "move" and _submit(engine, runner, action)["ok"], "TP4 moves toward a legal denial capture after own Key VP has capped")
	if action.get("kind") == "move":
		var next := KTAI.decide_next_operative_action(engine, runner)
		_check(next.get("kind") == "secure" and next.get("objective_id") == "obj_3" and _submit(engine, runner, next)["ok"],
			"TP4 flips an enemy Secure and takes away the projected VP")


func _test_final_control() -> void:
	var engine := _setup(4)
	_training(engine)
	engine.state["map"]["terrains"] = []
	var runner := _operative(engine, "A", "dw_protector", Vector2(17, 12))
	var anchor := _operative(engine, "A", "dw_marksman", Vector2(7, 6.3))
	var enemy := _operative(engine, "B", "aod_sniper", Vector2(14, 13))
	anchor["ready"] = false
	enemy["ready"] = false
	engine.state["objectives_state"]["obj_3"]["secured_by"] = "A"
	engine.recalculate_objectives_and_kills()
	engine.activate_operative(runner["uid"], "conceal")
	var points: Dictionary = engine.state["objectives_state"]
	points["obj_3"]["controlled_by"] = "B"
	_check(engine.secure_gains() == {"A":2,"B":0},"1:0 secure beats hostile APL control")
	points["obj_1"]["secured_by"] = "B"
	_check(engine.secure_gains() == {"A":1,"B":1},"Tied owners earn one each")
	points["obj_2"]["secured_by"] = "A"
	_check(engine.secure_gains() == {"A":2,"B":1},"2:1 scores 2:1")
	_check(engine.secure_gains("obj_1","A") == {"A":2,"B":0},"3:0 capped at two; projected recapture is isolated")
	engine._score_key_op_end_of_tp()
	_check(engine.op_vp("A","key")==2 and engine.op_vp("B","key")==1 and points["obj_1"]["secured_by"]=="B","Settlement uses persistent ownership alone")


func _test_final_kill_threshold() -> void:
	var engine := _setup(4)
	_training(engine)
	engine.state["map"]["terrains"] = []
	var marksman := _operative(engine, "A", "dw_marksman", Vector2(7, 6.3))
	var enemy := _operative(engine, "B", "aod_sniper", Vector2(12, 6.3))
	enemy["wounds_cur"] = 1
	enemy["ready"] = false
	enemy["order"] = "engage"
	engine.state["sides"]["A"]["primary_op"] = "kill"
	engine.recalculate_objectives_and_kills()
	var intent := {"tp": 4, "priority": "hunt"}
	var pick := KTAI.pick_operative_to_activate(engine, "A", intent)
	_check(pick.get("uid") == marksman["uid"] and pick.get("order") == "engage", "TP4 activates in Engage for the higher-yield Kill Grade opportunity")
	engine.activate_operative(marksman["uid"], "engage")
	var action := KTAI.decide_next_operative_action(engine, marksman, intent)
	_check(action.get("kind") == "shoot" and action.get("target_uid") == enemy["uid"],
		"TP4 takes a likely Kill Grade and Primary Op gain before a one-VP Secure")


func _has_passage_crossing(routes: Array, landing: Vector2) -> bool:
	return routes.any(func(route): return route["landing"].is_equal_approx(landing) and route["passage_cost"] == 1)


func _submit(engine: KTEngine, op: Dictionary, action: Dictionary) -> Dictionary:
	return AI.submit(engine, "A", AI.command(AI.observe(engine, "A"), op["uid"], action))


func _check(ok: bool, name: String) -> void:
	if ok:
		print("PASS: " + name)
	else:
		failures += 1
		printerr("FAIL: " + name)
