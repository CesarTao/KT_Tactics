extends SceneTree

const PLAN_PATH := "res://src/core/kt_ai_match_plan.gd"
const AI := preload("res://src/core/kt_ai_interface.gd")
var failures := 0


func _initialize() -> void:
	if not ResourceLoader.exists(PLAN_PATH):
		_check(false, "Match planning is available from public observations")
	else:
		var planner: GDScript = load(PLAN_PATH)
		if planner.can_instantiate():
			var opening := _board("tomb_world_06_tts")
			opening.state["tp"] = 1
			var first: Dictionary = planner.evaluate(AI.observe(opening, "A"))["options"][0]
			_check(first.get("win_target",0) > 6 and first["key"] > 0, "Opening accounts for future scoring windows")
			_check(first["roles"].values().any(func(r): return r.get("objective_id") == "obj_3"), "Closed home access gets an owner")
			_check(first["attainable"] >= first["total"] and first["expected_total"] <= first["attainable"],"Projected and selected totals stay within reach")
			_check(first["forecast_gap"] == maxi(0,first["win_target"]-first["expected_total"]), "Separate forecast deficit from selected route")
			print("06 opening target/forecast/selected/ceiling ",[first["win_target"],first["expected_total"],first["total"],first["attainable"]])
			_test_enemy_estimate(planner)
			_test_score_routes(planner)
			_test_roles(planner)
			_test_support(planner)
			_test_compatible_secondaries(planner)
			_test_banner_anchor(planner)
			_test_connector(planner)
			_test_breach_connector(planner)
		else:
			_check(false, "Match planning compiles")
	print("AI match plan: %d failed" % failures)
	quit(1 if failures else 0)


func _board(map_id := "volkus_25_01") -> KTEngine:
	var board := KTEngine.new(503)
	board.start_match("hotseat", "A", "dueller", "hardy", map_id, {"A": "IMP-DW", "B": "IMP-AOD"})
	board.auto_deploy_all()
	board.state["phase"] = "FIREFIGHT"
	board.state["turn_side"] = "A"
	board.state["tp"] = 2
	board.state["sides"]["A"]["tac_op"] = "dominate"
	board.state["sides"]["A"]["primary_op"] = "tac"
	return board


func _test_enemy_estimate(planner: GDScript) -> void:
	var board := _board()
	var foe: Dictionary = board.state["sides"]["B"]
	foe["tac_op"] = "plant_banner"
	foe["primary_op"] = "tac"
	var first: Dictionary = planner.evaluate(AI.observe(board, "A"))
	foe["tac_op"] = "rout"
	foe["primary_op"] = "kill"
	var second: Dictionary = planner.evaluate(AI.observe(board, "A"))
	_check(first == second and not first["enemy"]["tac_revealed"], "Unrevealed opponent choices leave the entire forecast unchanged")
	var enemy_team := KTData.get_team(foe["team_id"])
	_check(KTEngine.tac_op_info(first["enemy"]["tac_op"]).get("archetype", "") in enemy_team["archetypes"],
		"A hidden Tac Op hypothesis is playable by the public team archetypes")
	foe["tac_revealed"] = true
	var revealed: Dictionary = planner.evaluate(AI.observe(board, "A"))
	_check(revealed["enemy"]["tac_op"] == "rout" and revealed["enemy"]["tac_revealed"], "A revealed Tac Op replaces the hypothesis")


func _test_score_routes(planner: GDScript) -> void:
	var board := _board()
	board.state["tp"] = 4
	var view := AI.observe(board, "A")
	view["sides"]["A"]["vp_key"] = 6
	view["sides"]["A"]["vp_tac"] = 5
	view["sides"]["B"]["vp_key"] = 2
	view["sides"]["B"]["vp_tac"] = 5
	view["sides"]["B"]["tac_op"] = "dominate"
	for op: Dictionary in view["operatives"]:
		op["move_base"] = 0.0
		op["weapons"] = []
		op["ready"] = false
	var plan: Dictionary = planner.evaluate(view)
	var route: Dictionary = plan["options"][0]
	_check(route["total"] == 14 and route["primary_bonus"] == 3, "Five Tac VP rounds up to three additional Primary VP")
	_check(route["enemy_key_cap"] == 5, "An enemy with five Tac VP ties at six Key VP under either highest Primary bonus")
	_check(route["primary_op"] == "tac" and plan["enemy"]["primary_options"].size() == 3, "Own locked Primary and all hidden opponent Primary alternatives are respected")


func _test_roles(planner: GDScript) -> void:
	var board := _board()
	board.state["map"]["terrains"] = []
	var mid: Dictionary = board.state["map"]["objectives"][1]
	var home: Dictionary = board.state["map"]["objectives"][0]
	var mid_pos: Vector2 = mid["pos"]
	var home_pos: Vector2 = home["pos"]
	var ours := board.state["operatives"].filter(func(op): return op["side"] == "A") as Array
	for op: Dictionary in board.state["operatives"]:
		op["deployed"] = op["side"] == "A"
		op["ready"] = op["deployed"]
	ours[0]["pos"] = home_pos + Vector2(0.9, 0.0)
	ours[1]["pos"] = home_pos - Vector2(0.9, 0.0)
	ours[2]["pos"] = mid_pos + Vector2(0.9, 0.0)
	ours[3]["pos"] = mid_pos - Vector2(3.0, 0.0)
	ours[4]["pos"] = mid_pos + Vector2(4.0, 0.0)
	board.recalculate_objectives_and_kills()
	board.state["objectives_state"][home["id"]]["secured_by"] = "A"
	var initial: Dictionary = planner.evaluate(AI.observe(board, "A"))["options"][0]["roles"]
	var home_holders := initial.values().filter(func(role): return role["kind"] == "hold" and role.get("objective_id") == home["id"])
	_check(home_holders.size() == 1, "One capable holder covers the stable home objective")
	_check(initial.get(ours[2]["uid"], {}).get("objective_id") == mid["id"], "Current center operative receives the center assignment")
	board.state["tp"] = 3
	var persistent: Dictionary = planner.evaluate(AI.observe(board,"A"),{"roles":initial})["options"][0]["roles"]
	_check(persistent[ours[2]["uid"]]["retained"], "Keep the same assignment across TP boundaries")
	var risk := {ours[2]["uid"]:0.75}
	var backup: Dictionary = planner.evaluate(AI.observe(board,"A"),{"roles":initial},risk)["options"][0]["roles"]
	_check(backup.values().any(func(r): return r.get("stage") == "relieve" and r.get("objective_id") == mid["id"]), "Reserve arrives before projected loss")
	var flank := {ours[2]["uid"]:{"kind":"kill"},ours[3]["uid"]:{"kind":"support"}}
	var route := {"id":mid["id"],"pos":mid_pos,"owner":"A","secured_by":"",
		"candidates":[{"uid":ours[3]["uid"],"score":1.0}]}
	planner._cover_exposed_lane({"side":"A","exposure":risk},[ours[2],ours[3]],[route],flank)
	_check(flank[ours[3]["uid"]].get("cover_for") == ours[2]["uid"], "An isolated attacker triggers a reserve even without a point role")
	ours[2]["incapacitated"] = true
	board.recalculate_objectives_and_kills()
	var next: Dictionary = planner.evaluate(AI.observe(board, "A"))["options"][0]["roles"]
	_check(not next.has(ours[2]["uid"]) and next.get(ours[3]["uid"], {}).get("objective_id") == mid["id"],
		"Losing the center operative transfers its assignment to a reachable reserve")


func _check(ok: bool, name: String) -> void:
	if ok:
		print("PASS: " + name)
	else:
		failures += 1
		printerr("FAIL: " + name)


func _test_compatible_secondaries(planner: GDScript) -> void:
	var board := _board()
	board.state["map"]["terrains"] = []
	board.state["sides"]["A"]["tac_op"] = "retrieval"
	var home: Dictionary = board.state["map"]["objectives"][0]
	var center: Vector2 = home["pos"]
	board.state["map"]["objectives"][1]["pos"] = Vector2(20.0, 5.0)
	board.state["map"]["objectives"][2]["pos"] = Vector2(26.0, 5.0)
	var actor: Dictionary = board.state["operatives"][0]
	var enemy: Dictionary = board.state["operatives"].filter(func(op): return op["side"] == "B")[0]
	for op: Dictionary in board.state["operatives"]:
		op["deployed"] = op == actor or op == enemy
		op["ready"] = op["deployed"]
	actor["pos"] = center + Vector2(1.0, 0.0)
	enemy["pos"] = center + Vector2(6.0, 0.0)
	enemy["order"] = "engage"
	board.recalculate_objectives_and_kills()
	board.state["objectives_state"][home["id"]]["secured_by"] = "A"
	var role := _controlled_option_role(planner, board, actor["uid"])
	_check(role.get("kind") == "hold" and role.get("objective_id") == home["id"], "Secondary work preserves the operative's home hold")
	var search := _role_of_kind(role, "tac")
	var shot := _role_of_kind(role, "kill")
	_check(search.get("tac_op") == "retrieval" and search.get("objective_id") == home["id"] and shot.get("target_uid") == enemy["uid"],
		"One holder can take both a local mission action and a legal shot without leaving the objective")
	board.state["active_op_uid"] = actor["uid"]
	actor["ap_left"] = 1
	actor["order"] = "engage"
	var one_ap_role := _controlled_option_role(planner, board, actor["uid"])
	_check(not _role_of_kind(one_ap_role, "tac").is_empty() and _role_of_kind(one_ap_role, "kill").is_empty(),
		"Two optional actions do not each reserve the same remaining AP")
	board.state["active_op_uid"] = ""
	actor["pos"] = center + Vector2(3.0, 0.0)
	board.recalculate_objectives_and_kills()
	var approach_role := _controlled_option_role(planner, board, actor["uid"])
	_check(approach_role.get("objective_id") == home["id"] and _role_of_kind(approach_role, "kill").is_empty(),
		"An operative still approaching the point does not get an unverified secondary firing position")


func _controlled_option_role(planner: GDScript, board: KTEngine, uid: String) -> Dictionary:
	var view := AI.observe(board, "A")
	var own: Dictionary = planner._roster(view, "A", 3)
	var enemy: Dictionary = planner._roster(view, "B", 3)
	var points: Array = planner._points(view, "A", own["alive"], enemy["alive"], 3)
	var targets: Array = planner._targets(view, own["active"], enemy["alive"], 3)
	var option := {"key": 2, "enemy_key_cap": 4, "tac": 2, "kills_needed": 1, "priority": "objectives"}
	return planner._roles(view, own, points, targets, option, {}, 3).get(uid, {})


func _role_of_kind(role: Dictionary, kind: String) -> Dictionary:
	if role.get("kind") == kind:
		return role
	for secondary: Dictionary in role.get("secondary_roles", []):
		if secondary.get("kind") == kind:
			return secondary
	return {}


func _test_banner_anchor(planner: GDScript) -> void:
	var board := _board()
	var actor: Dictionary = board.state["operatives"][0]
	var own := board.territory_rect("A")
	var enemy := board.territory_rect("B")
	actor["pos"] = own.get_center()
	var marker_area := enemy.grow(-KTEngine.MINE_RADIUS)
	var expected: Vector2 = actor["pos"].clamp(marker_area.position, marker_area.end)
	var goal: Dictionary = planner._tac_goal(actor, "plant_banner", [], {}, board.state["map"], "B", {})
	actor["pos"] = goal.get("pos", actor["pos"])
	_check(actor["pos"].is_equal_approx(expected) and board._banner_spot_check(actor)["ok"],
		"Banner approach uses the engine's full marker footprint at the territory boundary")


func _test_connector(planner: GDScript) -> void:
	var board := _board("tomb_world_01")
	board.state["tp"] = 1
	var mover: Dictionary = board.state["operatives"][0]
	for op: Dictionary in board.state["operatives"]:
		op["deployed"] = op["uid"] == mover["uid"]
	mover["pos"] = Vector2(9.5, 13.9)
	mover["ready"] = true
	var point: Dictionary = board.state["map"]["objectives"][1]
	point["pos"] = Vector2(9.5, 7.8)
	board.state["map"]["objectives"][0]["pos"] = Vector2(1.0, 23.0)
	board.recalculate_objectives_and_kills()
	var view := AI.observe(board, "A")
	var role: Dictionary = planner.evaluate(view)["options"][0]["roles"].get(mover["uid"], {})
	var connector := _role_of_kind(role, "connector")
	_check(role.get("kind") == "claim" and role.get("objective_id") == point["id"] and connector.get("passage_id") == "west_hatch",
		"TP1 keeps the center objective and adds a legal passage-opening duty")
	board.state["active_op_uid"] = mover["uid"]
	mover["ap_left"] = 1
	var constrained: Dictionary = planner.evaluate(AI.observe(board, "A"))["options"][0]["roles"].get(mover["uid"], {})
	_check(_role_of_kind(constrained, "connector").is_empty(), "An operative without time to pass through is not assigned the opening connector")
	mover["ap_left"] = mover["apl_base"]
	KTEngine._set_passage_open(board.state["map"], "west_hatch", true)
	var opened: Dictionary = planner.evaluate(AI.observe(board, "A"))["options"][0]["roles"].get(mover["uid"], {})
	_check(opened.get("objective_id") == point["id"] and _role_of_kind(opened, "connector").is_empty(),
		"Once the passage is open, only the original center duty remains")


func _test_breach_connector(planner: GDScript) -> void:
	var board := _board("tomb_world_01")
	board.state["tp"] = 1
	var mover: Dictionary = board.state["operatives"][0]
	for op: Dictionary in board.state["operatives"]:
		op["deployed"] = op["uid"] == mover["uid"]
	mover["pos"] = Vector2(18.18, 13.9)
	mover["ready"] = true
	board.state["map"]["objectives"][0]["pos"] = Vector2(1.0, 23.0)
	board.state["map"]["objectives"][1]["pos"] = Vector2(18.18, 7.8)
	board.state["map"]["objectives"][2]["pos"] = Vector2(27.0, 2.0)
	board.recalculate_objectives_and_kills()
	var immediate := _role_of_kind(planner.evaluate(AI.observe(board, "A"))["options"][0]["roles"].get(mover["uid"], {}), "connector")
	_check(immediate.get("terrain_action") == "breach" and immediate.get("passage_id") == "east_breach"
		and not immediate.get("prepares_only", true), "A legal breach with enough AP to cross receives an opening assignment")
	mover["pos"] = Vector2(18.18, 16.0)
	board.recalculate_objectives_and_kills()
	var prepare := _role_of_kind(planner.evaluate(AI.observe(board, "A"))["options"][0]["roles"].get(mover["uid"], {}), "connector")
	_check(prepare.get("terrain_action") == "breach" and prepare.get("prepares_only", false),
		"Move and breach may prepare future access when crossing cannot fit into the same activation")
	board.state["setup"]["equipment"]["A"] = ["UNI-EQ-breachingcharge"]
	board.state["sides"]["A"]["equipment"] = ["UNI-EQ-breachingcharge"]
	var charged := _role_of_kind(planner.evaluate(AI.observe(board, "A"))["options"][0]["roles"].get(mover["uid"], {}), "connector")
	_check(charged.get("terrain_action") == "breach_charge" and not charged.get("prepares_only", true),
		"Equipped breaching charge changes an approach-and-open route into a single activation crossing")

func _test_support(planner: GDScript) -> void:
	var view := AI.observe(_board("tomb_world_06_tts"),"A")
	var units: Array = view["operatives"].filter(func(o): return o["side"] == "A")
	var lead: String = units[0]["uid"]
	var support: String = units[1]["uid"]
	units[1]["ready"] = true
	var home := {"id":"home","secured_by":"A","near_enemy_apl":0}
	var front := {"id":"front","secured_by":"","near_enemy_apl":2,"pos":units[1]["pos"]+Vector2(6,0)}
	for pressure in [0,2]:
		home["near_enemy_apl"] = pressure
		var roles := {lead:{"kind":"claim","objective_id":"front"},support:{"kind":"hold","objective_id":"home","priority":2}}
		planner._pair_support(view,units.slice(0,2),roles,[home,front],true)
		_check(roles[support].has("rally") == (pressure == 0),"Only an uncontested secured lane lends its holder for support")
