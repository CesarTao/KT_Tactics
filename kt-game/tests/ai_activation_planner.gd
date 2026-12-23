extends SceneTree

const PLANNER_PATH := "res://src/core/kt_ai_tactical_planner.gd"
const AI := preload("res://src/core/kt_ai_interface.gd")
const Forecast := preload("res://src/core/kt_ai_objective_forecast.gd")
const Response := preload("res://src/core/kt_ai_enemy_response.gd")
const CombatForecast := preload("res://src/core/kt_ai_combat_forecast.gd")
const Initiative := preload("res://src/core/kt_ai_initiative.gd")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if not ResourceLoader.exists(PLANNER_PATH):
		_check(false, "Full activation planner is available")
	else:
		var script: GDScript = load(PLANNER_PATH)
		if script.can_instantiate():
			var planner: Object = script.new()
			_test_sword(planner)
			_test_remaining(planner)
			_test_timing(planner)
			_test_activation(planner)
			_test_random_ability(planner)
			_test_midgame_hatch(planner)
			_test_close_hatch(planner)
			_test_finish_branches(planner)
			_test_next_turn_hatch(planner)
			_test_conceal_and_steps(planner)
			_test_finish_target(planner)
			_test_single_holder(planner)
			_test_attack_reply(planner)
			_test_hide(planner)
			_test_escape(planner)
			_test_smoke_protects(planner)
			_test_keep_unneeded_smoke(planner)
			_test_teammate_landing(planner)
			_test_delay_risky_charge(planner)
			_test_melee_exposure(planner)
			_test_future_zone(planner)
			_test_charge_fight_continuation(planner)
			_test_dominate_cap()
			_test_dominate_moving_threat()
			_test_next_turn_initiative(planner)
		else:
			_check(false, "Full activation planner compiles")
	print("AI activation planner: %d failed" % failures)
	quit(1 if failures else 0)


func _test_activation(planner: Object) -> void:
	var e := KTEngine.new(151)
	e.start_match("hotseat", "A", "dueller", "hardy", "tomb_world_01", {"A": "IMP-DW"})
	e.auto_deploy_all()
	e.state["phase"] = "FIREFIGHT"
	e.state["tp"] = 2
	e.state["turn_side"] = "A"
	var actors: Array = e.state["operatives"]
	for actor: Dictionary in actors:
		actor["deployed"] = false
	var mover: Dictionary = actors[0]
	mover["deployed"] = true
	mover["pos"] = Vector2(9.5, 10)
	var goal: Dictionary = e.state["map"]["objectives"][0]
	goal["pos"] = Vector2(9.5, 14)
	mover["dw_opening_objective"] = goal["id"]
	e.recalculate_objectives_and_kills()
	var before := var_to_bytes(e.state)
	var rng := e.rng.state
	var choices: Array = planner.call("activation_options", e, "A")
	_check(not choices.is_empty(), "Activation compares complete plans")
	if choices.is_empty():
		return
	var hold := choices.any(func(plan): return plan["steps"].is_empty())
	var cross := choices.any(func(plan): return plan["steps"].size() >= 2 and plan["steps"][0]["kind"] == "operate_hatch" \
		and plan["steps"][1]["kind"] == "move" and plan["landing"].y > 12.8)
	if not hold or not cross:
		for plan: Dictionary in choices:
			print("  %s %s %.2f %s" % [plan["category"], plan["landing"], plan["score"], plan["steps"]])
	_check(hold and cross, "Candidates include holding and a complete open-then-cross plan")
	_check(var_to_bytes(e.state) == before and e.rng.state == rng, "Planning leaves the live engine and RNG untouched")
	var choice: Dictionary = choices[0]
	var view := AI.observe(e, "A")
	var activated := AI.submit(e, "A", AI.command(view, mover["uid"], {"kind": "activate", "order": choice["order"]}))
	_check(activated["ok"], "Top candidate can activate through the shared boundary")
	var action: Dictionary = planner.call("next_action", e, mover, choice)
	view = AI.observe(e, "A")
	_check(not action.is_empty() and AI.submit(e, "A", AI.command(view, mover["uid"], action))["ok"],
		"Chosen path starts with an executable atomic command")


func _check(ok: bool, name: String) -> void:
	if ok:
		print("PASS: " + name)
	else:
		failures += 1
		printerr("FAIL: " + name)


func _test_random_ability(planner: Object) -> void:
	var engine := KTEngine.new(199)
	engine.start_match("hotseat", "A", "dueller", "hardy", "tomb_world_01")
	engine.auto_deploy_all()
	engine.state["phase"] = "FIREFIGHT"
	engine.state["tp"] = 2
	engine.state["turn_side"] = "B"
	engine.state["map"]["terrains"] = []
	engine.state["map"]["passage_features"] = {}
	engine.state["map"]["open_passages"] = []
	var fighter := {}
	var opponent := {}
	for actor: Dictionary in engine.state["operatives"]:
		actor["deployed"] = false
		if actor["op_id"] == "pm_fighter":
			fighter = actor
		if actor["side"] == "A" and opponent.is_empty():
			opponent = actor
	if fighter.is_empty() or opponent.is_empty():
		_check(false, "Random ability fixture contains the Plague Marine Fighter")
		return
	fighter["deployed"] = true
	fighter["pos"] = Vector2(5, 5)
	opponent["deployed"] = true
	opponent["pos"] = Vector2(7.4, 5)
	engine.recalculate_objectives_and_kills()
	var options: Array = planner.call("activation_options", engine, "B")
	var ability: Array = options.filter(func(plan): return plan["conditional"] and plan["steps"].size() == 1 \
		and plan["steps"][0].get("ability_id") == "pm_flail")
	_check(not ability.is_empty(), "Random damage abilities remain selectable when only their outcome is conditional")


func _midgame_board() -> KTEngine:
	var board := KTEngine.new(151)
	board.start_match("hotseat", "A", "dueller", "hardy", "tomb_world_01", {"A": "IMP-DW"})
	board.auto_deploy_all()
	board.state["phase"] = "FIREFIGHT"
	board.state["tp"] = 3
	board.state["turn_side"] = "A"
	board.state["map"]["objectives"] = [board.state["map"]["objectives"][0]]
	for actor: Dictionary in board.state["operatives"]:
		actor["deployed"] = false
		actor["ready"] = false
		actor["weapons"] = []
	return board


func _test_close_hatch(planner: Object) -> void:
	var board := _midgame_board()
	var gate := "west_hatch"
	board.state["sides"]["B"]["equipment"] = []
	KTEngine._set_passage_open(board.state["map"], gate, true)
	var actor: Dictionary = board.state["operatives"][0]
	var enemy: Dictionary = board.state["operatives"][-1]
	actor.merge({"deployed": true, "ready": true, "pos": Vector2(7.05, 10.95), "apl_base": 1}, true)
	enemy.merge({"deployed": true, "ready": true, "pos": Vector2(9.5, 13.6), "apl_base": 1, "move_base": 6}, true)
	board.state["map"]["objectives"][0]["pos"] = Vector2(9.5, 8.6)
	board.state["tp"] = 4
	board.recalculate_objectives_and_kills()
	var original := var_to_bytes(board.state)
	var plans: Array = planner.call("activation_options", board, "A")
	var closes := plans.filter(func(p): return p["steps"].any(func(s): return s.get("close", false)))
	_check(not closes.is_empty() and closes[0].get("access", {}).get("net", 0.0) > 0.0,
		"Closing denies a ready enemy a route through the hatch")
	_check(plans[0]["steps"].any(func(s): return s.get("close", false)), "TP4 prefers sealing the contested route")
	_check(original == var_to_bytes(board.state), "Closing projections do not modify the real gate")
	var approach := board.copy_for_ai_estimate()
	approach.state["mode"] = "hotseat"
	approach.get_op(actor["uid"]).merge({"pos": Vector2(9.5, 7.2), "apl_base": 2}, true)
	approach.recalculate_objectives_and_kills()
	var moves: Array = planner.call("activation_options", approach, "A")
	_check(moves.any(func(p): return p["steps"].size() >= 2 and p["steps"][0]["kind"] == "move" and p["steps"][1].get("close", false)),
		"Approach and close survives movement pruning")
	var blocked := board.copy_for_ai_estimate()
	blocked.get_op(actor["uid"])["pos"] = Vector2(8.5, 10.6)
	blocked.recalculate_objectives_and_kills()
	var denied := Forecast.passage_access(blocked, "A", actor["uid"], [{"kind": "operate_hatch", "target": gate}], {})
	_check(denied.get("enemy", {}).is_empty(), "No route credit if the actor already blocks the crossing")
	board.activate_operative(actor["uid"], "conceal")
	var observation := AI.observe(board, "A")
	var close := {"kind": "operate_hatch", "target": gate, "close": true}
	var ap: int = actor["ap_left"]
	_check(observation["commands"]["operate_hatch"]["close"] and AI.submit(board, "A", AI.command(observation, actor["uid"], close))["ok"]
		and not board.state["map"]["passage_features"][gate]["open"] and actor["ap_left"] == ap - 1, "Explicit close consumes AP through the shared boundary")
	_check(not AI.submit(board, "A", AI.command(AI.observe(board, "A"), actor["uid"], close))["ok"], "Repeated close cannot reopen a hatch")


func _test_finish_branches(planner: Object) -> void:
	var board := _midgame_board()
	board.state["tp"] = 4
	board.state["map"]["terrains"] = []
	board.state["map"]["passage_features"] = {}
	board.state["map"]["objectives"] = [{"id": "obj_1", "pos": Vector2(7, 5), "name": "West"},
		{"id": "obj_2", "pos": Vector2(20, 5), "name": "East"}]
	var actor: Dictionary = board.state["operatives"][0]
	actor.merge({"deployed": true, "ready": true, "pos": Vector2(12, 9)}, true)
	for i in [1, 2]:
		var rival: Dictionary = board.state["operatives"][-i]
		rival.merge({"deployed": true, "ready": true, "pos": Vector2(7 if i == 1 else 20, 5)}, true)
	board.recalculate_objectives_and_kills()
	board.activate_operative(actor["uid"], "conceal")
	var before := var_to_bytes(board.state)
	var prediction := Forecast.evaluate(board, actor, [], Callable(planner, "_score_view"))
	var branches: Array = prediction.get("branches", [])
	_check(branches.size() >= 2 and branches[0]["reply_goal"] != branches[1]["reply_goal"]
		and branches[0]["key_gain"]["B"] >= 2 and prediction["net_vp"] < 0,
		"Last friendly TP4 activation still compares distinct enemy captures and the control majority")
	_check(before == var_to_bytes(board.state), "Settlement projection never scores the live board")
	for rival in board.state["operatives"]:
		if rival["side"] == "B":
			rival["deployed"] = false
			rival["ready"] = false
	board.state["objectives_state"]["obj_3"]["secured_by"] = "B"
	for i in [1, 2]:
		var ally: Dictionary = board.state["operatives"][i]
		ally.merge({"deployed": true, "ready": true, "pos": Vector2(7 if i == 1 else 20, 5)}, true)
	board.recalculate_objectives_and_kills()
	prediction = Forecast.evaluate(board, actor, [], Callable(planner, "_score_view"))
	_check(prediction.get("team", []).size() == 2 and prediction["team"][0]["uid"] != prediction["team"][1]["uid"]
		and prediction["key_gain"]["A"] == 2, "Two teammates secure distinct points with a two VP cap")
	if prediction.get("team", []).is_empty():
		return
	var intent := {"coordination": {"from": actor["uid"], "side": "A", "tp": 4, "team": prediction["team"]}}
	board.end_operative_activation()
	if board.state["turn_side"] == "B":
		board.pass_counteract("B")
	var plans: Array = planner.call("activation_options", board, "A", intent)
	_check(plans.any(func(p): return p.has("coordination")), "The next search rewards a still executable team assignment")
	intent["coordination"]["tp"] = 3
	plans = planner.call("activation_options", board, "A", intent)
	_check(not plans.any(func(p): return p.has("coordination")), "No stale assignment bonus across turning points")


func _test_midgame_hatch(planner: Object) -> void:
	var board := _midgame_board()
	board.state["sides"]["B"]["vp_tac"] = 2
	var goal: Dictionary = board.state["map"]["objectives"][0]
	goal["pos"] = Vector2(9.5, 15.35)
	var opener: Dictionary = board.state["operatives"][0]
	var follower: Dictionary = board.state["operatives"][1]
	opener.merge({"deployed": true, "ready": true, "pos": Vector2(8.7, 10.5), "apl_base": 2, "move_base": 1}, true)
	follower.merge({"deployed": true, "ready": true, "pos": Vector2(9.6, 9.15), "apl_base": 2, "move_base": 5.65}, true)
	var rival: Dictionary = board.state["operatives"][-1]
	rival.merge({"deployed": true, "ready": true, "pos": Vector2(22, 20), "apl_base": 3, "move_base": 5}, true)
	board.recalculate_objectives_and_kills()
	var before := var_to_bytes(board.state)
	var choices: Array = planner.call("activation_options", board, "A")
	var safe := {}
	if not choices.is_empty():
		safe = choices[0].get("follow_up", {})
	var opens: bool = not choices.is_empty() and choices[0]["uid"] == opener["uid"] and not choices[0]["steps"].is_empty() \
		and choices[0]["steps"][0]["kind"] == "operate_hatch" and safe.get("uid") == follower["uid"]
	if not opens or float(safe.get("net_vp", 0.0)) < 1.0:
		_print_choices(choices)
	_check(opens and float(safe.get("net_vp", 0.0)) >= 1.0,
		"Behind on VP, open a hatch when the next friendly activation can secure the objective")
	_check(var_to_bytes(board.state) == before, "The objective forecast leaves the live board untouched")
	rival["pos"] = Vector2(9.5, 17.1)
	board.recalculate_objectives_and_kills()
	choices = planner.call("activation_options", board, "A")
	var blocked: Array = choices.filter(func(plan):
		return not plan["steps"].is_empty() and plan["steps"][0]["kind"] == "operate_hatch" \
			and plan.get("follow_up", {}).get("reply", "") == "objective")
	_check(blocked.any(func(plan): return float(plan["follow_up"]["net_vp"]) <= 0.0),
		"An enemy that can take the objective before the follower removes the opening's VP credit")


func _test_next_turn_hatch(planner: Object) -> void:
	var board := _midgame_board()
	board.state["map"]["objectives"][0]["pos"] = Vector2(9.5, 15.35)
	var opener: Dictionary = board.state["operatives"][0]
	var follower: Dictionary = board.state["operatives"][1]
	opener.merge({"deployed": true, "ready": true, "pos": Vector2(8.7, 10.5), "apl_base": 2, "move_base": 1}, true)
	follower.merge({"deployed": true, "pos": Vector2(9.6, 9.15), "apl_base": 2, "move_base": 6.4}, true)
	board.recalculate_objectives_and_kills()
	var before := var_to_bytes(board.state)
	var choices: Array = planner.call("activation_options", board, "A")
	var useful := choices.any(func(plan):
		return float(plan.get("score_components", {}).get("access", 0.0)) > 0.0 \
			and plan.get("access", {}).get("friendly", {}).get("tp") == 4)
	if not useful:
		_print_choices(choices)
	_check(useful, "An already-activated ally can benefit next turning point from opening the hatch")
	_check(var_to_bytes(board.state) == before, "Passage forecast leaves the live board untouched")


func _test_conceal_and_steps(planner: Object) -> void:
	var board := _midgame_board()
	board.state["tp"] = 4
	var actor: Dictionary = board.state["operatives"][0]
	actor.merge({"deployed": true, "ready": true, "pos": Vector2(8.7, 10.5)}, true)
	board.recalculate_objectives_and_kills()
	var choices: Array = planner.call("activation_options", board, "A")
	_check(choices.any(func(plan): return not plan["steps"].is_empty()) and choices.all(func(plan):
		return plan["order"] == "conceal" and plan.get("score_components", {}).get("actions", 0.0) == 0.0),
		"Plans with no engagement requirement default to conceal and pay no action-count penalty")


func _test_finish_target(planner: Object) -> void:
	var target := {"ready": true, "wounds_cur": 4, "wounds_max": 12}
	var high: Variant = planner.call("_elimination_probability", target, 7.0)
	var low: Variant = planner.call("_elimination_probability", target, 2.0)
	_check(high != null and low != null and float(high) > float(low) + 0.5,
		"Independent elimination estimate rewards finishing a wounded operative")
	var board := _midgame_board()
	board.state["map"]["terrains"] = []
	board.state["map"]["passage_features"] = {}
	board.state["tp"] = 4
	var shooter: Dictionary = board.state["operatives"][0]
	var wounded: Dictionary = board.state["operatives"][-1]
	var healthy: Dictionary = board.state["operatives"][-2]
	shooter.merge({"deployed": true, "ready": true, "pos": Vector2(10, 5), "apl_base": 1,
		"weapons": [{"kind": "ranged", "id": "test_rifle", "name": "Test Rifle", "rules": {"balanced": true},
			"attacks": 4, "hit": 3, "normal_dmg": 3, "crit_dmg": 4}]}, true)
	wounded.merge({"deployed": true, "ready": true, "pos": Vector2(15, 5), "wounds_cur": 2, "order": "engage"}, true)
	healthy.merge({"deployed": true, "ready": true, "pos": Vector2(15, 8), "order": "engage"}, true)
	board.recalculate_objectives_and_kills()
	var before := var_to_bytes(board.state)
	var rng := board.rng.state
	var choices: Array = planner.call("activation_options", board, "A")
	var best: Dictionary = choices[0] if not choices.is_empty() else {}
	var targets := {}
	for plan: Dictionary in choices:
		for step: Dictionary in plan["steps"]:
			if step["kind"] == "shoot":
				targets[step["target_uid"]] = true
	_check(targets.size() == 2,"Both legal shooting targets survive to detailed evaluation")
	_check(best.get("order") == "engage" and best.get("attack_forecast", {}).get("target_uid") == wounded["uid"]
		and float(best.get("attack_forecast", {}).get("kill_probability", 0.0)) > 0.5,
		"Shared shot estimate favors the vulnerable foe and keeps a legal engage plan")
	_check(var_to_bytes(board.state) == before and board.rng.state == rng, "Shared shot estimate keeps live state and RNG intact")


func _test_single_holder(planner: Object) -> void:
	var board := _midgame_board()
	var goal: Dictionary = board.state["map"]["objectives"][0]
	goal["pos"] = Vector2(10, 4)
	board.state["objectives_state"][goal["id"]]["secured_by"] = "A"
	board.state["sides"]["A"]["vp_tac"] = 2
	var holder: Dictionary = board.state["operatives"][0]
	holder.merge({"deployed": true, "ready": true, "pos": goal["pos"]}, true)
	board.recalculate_objectives_and_kills()
	var sole: Array = planner.call("activation_options", board, "A")
	_check(not sole.is_empty() and sole[0]["steps"].is_empty(), "A sole holder can stay on a secured point while ahead")
	var teammate: Dictionary = board.state["operatives"][1]
	teammate.merge({"deployed": true, "ready": true, "pos": Vector2(11.6, 4)}, true)
	holder["ready"] = false
	board.recalculate_objectives_and_kills()
	var choices: Array = planner.call("activation_options", board, "A")
	var all_leave := choices.all(func(plan):
		return plan["uid"] == teammate["uid"] and (plan["landing"] as Vector2).distance_to(goal["pos"]) > 2.4)
	if not all_leave:
		_print_choices(choices)
	_check(not choices.is_empty() and all_leave,
		"An available teammate leaves a point already secured by an existing sufficient holder")

	var rival: Dictionary = board.state["operatives"][-1]
	rival.merge({"deployed": true, "pos": Vector2(7.7, 4), "apl_base": 4}, true)
	board.recalculate_objectives_and_kills()
	var contested: Array = planner.call("activation_options", board, "A")
	_check(contested.any(func(plan): return plan["uid"] == teammate["uid"] and plan["steps"].is_empty()),
		"Reinforcements may stay when neither friendly operative can maintain control alone")


func _test_attack_reply(planner: Object) -> void:
	var board := _midgame_board()
	board.state["map"]["terrains"] = []
	board.state["map"]["passage_features"] = {}
	var goal: Dictionary = board.state["map"]["objectives"][0]
	goal["pos"] = Vector2(10, 5)
	board.state["objectives_state"][goal["id"]]["secured_by"] = "A"
	var holder: Dictionary = board.state["operatives"][0]
	holder.merge({"deployed": true, "ready": true, "pos": goal["pos"], "wounds_cur": 2}, true)
	var follower: Dictionary = board.state["operatives"][1]
	follower.merge({"deployed": true, "ready": true, "pos": Vector2(24, 14)}, true)
	var rival: Dictionary = board.state["operatives"][-1]
	rival.merge({"deployed": true, "ready": true, "pos": Vector2(15, 5), "apl_base": 2}, true)
	rival["weapons"] = [{"kind": "ranged", "id": "test_rifle", "name": "Test Rifle", "rules": {},
		"attacks": 4, "hit": 2, "normal_dmg": 4, "crit_dmg": 5}]
	board.recalculate_objectives_and_kills()
	board.activate_operative(holder["uid"], "engage")
	var replies: Dictionary = Response.estimate(board, holder, true, false)
	var result := Forecast.evaluate(board, holder, replies["details"], Callable(planner, "_score_view"))
	_check(result.get("reply","") == "attack" and is_zero_approx(float(result["net_vp"])) and result["key_gain"]["A"] == 2,
		"Loss of a holder alone cannot cancel a secured objective")


func _test_keep_unneeded_smoke(planner: Object) -> void:
	var board := _midgame_board()
	board.state["tp"] = 1
	board.state["map"]["terrains"] = []
	board.state["map"]["passage_features"] = {}
	var actor: Dictionary = board.state["operatives"][0]
	var enemy: Dictionary = board.state["operatives"][-1]
	actor.merge({"deployed": true, "ready": true, "pos": Vector2(10, 5)}, true)
	enemy.merge({"deployed": true, "ready": true, "pos": Vector2(22, 15)}, true)
	board.state["sides"]["A"]["grenades"]["smoke"] = 2
	board.recalculate_objectives_and_kills()
	var plans: Array = planner.call("activation_options", board, "A")
	_check(not plans.any(func(plan): return plan["steps"].any(func(step): return step["kind"] == "smoke")),
		"Smoke with no opposing shooter is never offered in the opening")


func _test_teammate_landing(planner: Object) -> void:
	var board := _midgame_board()
	var leader: Dictionary = board.state["operatives"][0]
	var follower: Dictionary = board.state["operatives"][1]
	leader.merge({"deployed": true, "ready": true, "pos": Vector2(16, 3)}, true)
	follower.merge({"deployed": true, "ready": true, "pos": Vector2(13, 3)}, true)
	var landing := Vector2(17.73, 5.50)
	var blocking := {"uid": leader["uid"], "steps": [{"kind": "move"}], "landing": Vector2(17.49, 5.48),
		"score": 1.19, "score_components": {}, "conditional": false}
	var clear := blocking.duplicate(true)
	clear["landing"] = Vector2(19.3, 5.48)
	var follow := {"uid": follower["uid"], "steps": [{"kind": "move"}], "landing": landing,
		"score": 0.94, "_goal": {"pos": Vector2(17.73, 10)}, "score_components": {}, "conditional": false}
	if planner.has_method("_rank_landing_conflicts"):
		planner.call("_rank_landing_conflicts", board, [blocking, clear, follow])
	_check(blocking["score"] < follow["score"] and clear["score"] == 1.19,
		"An earlier operative yields a teammate’s only useful landing, or chooses a clear equivalent")
	var alternative := follow.duplicate(true)
	alternative["landing"] = Vector2(17.73, 7.0)
	blocking["score"] = 1.19
	if planner.has_method("_rank_landing_conflicts"):
		planner.call("_rank_landing_conflicts", board, [blocking, alternative, follow])
	_check(is_equal_approx(blocking["score"], 1.19), "A comparable clear landing avoids the teammate access penalty")


func _test_delay_risky_charge(planner: Object) -> void:
	var board := _midgame_board()
	board.state["tp"] = 2
	board.state["map"]["terrains"] = []
	board.state["map"]["passage_features"] = {}
	board.state["sides"]["B"]["equipment"] = []
	var fighter: Dictionary = board.state["operatives"][0]
	var friend: Dictionary = board.state["operatives"][1]
	var target: Dictionary = board.state["operatives"][-2]
	var gunner: Dictionary = board.state["operatives"][-1]
	var sword := {"kind": "melee", "id": "test_delayed_sword", "name": "Sword", "rules": {},
		"attacks": 5, "hit": 2, "normal_dmg": 5, "crit_dmg": 6}
	fighter.merge({"deployed": true, "ready": true, "pos": Vector2(7, 5), "weapons": [sword]}, true)
	friend.merge({"deployed": true, "ready": true, "pos": Vector2(13, 10), "apl_base": 1, "wounds_cur": 24, "wounds_max": 24}, true)
	board.state["map"]["objectives"][0]["pos"] = friend["pos"]
	target.merge({"deployed": true, "ready": false, "pos": Vector2(11.4, 5), "wounds_cur": 2,
		"weapons": [sword.merged({"attacks": 1, "normal_dmg": 1, "crit_dmg": 1}, true)]}, true)
	gunner.merge({"deployed": true, "ready": true, "apl_base":1, "move_base": 1, "pos": Vector2(17, 5), "weapons": [{
		"kind": "ranged", "id": "test_delayed_rifle", "name": "Rifle", "rules": {"heavy": true, "range": 8},
		"attacks": 6, "hit": 2, "normal_dmg": 6, "crit_dmg": 7}]}, true)
	board.recalculate_objectives_and_kills()
	var before := var_to_bytes(board.state)
	var plans: Array = planner.call("activation_options", board, "A")
	var delay := plans.any(func(plan):
		var detail: Dictionary = plan.get("delay_forecast", {})
		return plan["uid"] == friend["uid"] and detail.get("uid") == fighter["uid"] \
			and detail.get("enemy_uid") == gunner["uid"] and detail["later"] < detail["now"])
	if not delay:
		for plan: Dictionary in plans:
			print("  Delay fixture: ", plan["uid"], " ", plan["score"], " ", plan["landing"], " ", plan["steps"].map(func(step): return step["kind"]),
				" ", plan.get("melee_forecast", {}), " ", plan.get("delay_forecast", {}))
	_check(delay and var_to_bytes(board.state) == before,
		"An ally can act before a risky charge when the same charge stays legal and the main responder has acted")


func _test_smoke_protects(planner: Object) -> void:
	var board := _midgame_board()
	board.state["map"]["terrains"] = []
	board.state["map"]["passage_features"] = {}
	var actor: Dictionary = board.state["operatives"][0]
	var enemy: Dictionary = board.state["operatives"][-1]
	actor.merge({"deployed": true, "ready": true, "pos": Vector2(10, 5), "apl_base": 1}, true)
	enemy.merge({"deployed": true, "ready": true, "pos": Vector2(19, 5), "weapons": [{
		"kind": "ranged", "id": "test_smoke_rifle", "name": "Rifle", "rules": {},
		"attacks": 6, "hit": 2, "normal_dmg": 4, "crit_dmg": 5}]}, true)
	board.state["sides"]["A"]["grenades"]["smoke"] = 1
	board.recalculate_objectives_and_kills()
	var plans: Array = planner.call("activation_options", board, "A")
	_check(not plans.is_empty() and plans[0]["steps"].any(func(step): return step["kind"] == "smoke")
		and plans[0].get("activation_urgency", {}).get("bonus", 0.0) > 0.0,
		"An exposed operative spends its activation on smoke and gains urgency for acting before the shooter")
	board.activate_operative(actor["uid"], "conceal")
	var post := board.copy_for_ai_estimate()
	var carrier := post.get_op(actor["uid"])
	carrier["fight_count"] = 1
	carrier["dominate_tokens"] = 1
	post.state["sides"]["A"]["equipment"] = ["dw_rule_4","UNI-EQ-utilitygrenades"]
	post.state["map"]["objectives"][0]["pos"] = carrier["pos"]
	post.recalculate_objectives_and_kills()
	var audit := {}
	var first: Dictionary = planner.call("next_action",post,carrier,{}, {},audit)
	var chain: Array = audit.get("tactical",{}).get("steps",[])
	_check(first.get("ability_id") == "dw_servo" and chain.size() == 3 and chain[1]["kind"] == "secure" and chain[2]["kind"] == "smoke","Post-fight carrier uses servo to secure and smoke on one AP")
	for action in chain:
		_check(planner.call("_apply",post,carrier,action),"Projected action executes on live board")
	_check(carrier["ap_left"] == 0 and post.grenades_left("A","smoke") == 0 and not post._servo_available(carrier),"Servo and smoke spent exactly once")
	var before := Response.estimate(board, actor, false, false)
	var context := {"priority": "protect", "enemy_ready": 1, "routes": {}, "fixed_risk": {}}
	var actions: Array = planner.call("_actions", board, actor, {}, context)
	var smoke := {}
	for action: Dictionary in actions:
		if action["kind"] == "smoke":
			smoke = action
			break
	if smoke.is_empty():
		_check(false, "Smoke is generated to protect a targetable operative")
		return
	var applied: bool = planner.call("_apply", board, actor, smoke)
	var after := Response.estimate(board, actor, false, false)
	_check(applied and after["risk"] < before["risk"] and board.grenades_left("A", "smoke") == 0,
		"Smoke is generated and spent through the rules engine to reduce firing risk")


func _test_melee_exposure(planner: Object) -> void:
	var board := _midgame_board()
	board.state["map"]["terrains"] = []
	board.state["map"]["passage_features"] = {}
	board.state["sides"]["A"]["tac_op"] = "dominate"
	board.state["sides"]["B"]["equipment"] = []
	var attacker: Dictionary = board.state["operatives"][0]
	var defender: Dictionary = board.state["operatives"][-1]
	var shooter: Dictionary = board.state["operatives"][-2]
	var blade := {"kind": "melee", "id": "test_blade", "name": "Blade", "rules": {},
		"attacks": 4, "hit": 3, "normal_dmg": 4, "crit_dmg": 5}
	attacker.merge({"deployed": true, "ready": true, "pos": Vector2(10, 5), "wounds_cur": 4,
		"weapons": [blade]}, true)
	defender.merge({"deployed": true, "ready": false, "pos": Vector2(11.4, 5), "wounds_cur": 2,
		"weapons": [blade.merged({"attacks": 1, "normal_dmg": 1, "crit_dmg": 1}, true)]}, true)
	shooter.merge({"deployed": true, "ready": true, "pos": Vector2(16, 5), "order": "engage",
		"weapons": [{"kind": "ranged", "id": "test_crossbow", "name": "Crossbow", "rules": {},
			"attacks": 5, "hit": 2, "normal_dmg": 4, "crit_dmg": 5}]}, true)
	board.recalculate_objectives_and_kills()
	var before := var_to_bytes(board.state)
	var rng := board.rng.state
	var options: Array = planner.call("activation_options", board, "A")
	var fight := {}
	for plan: Dictionary in options:
		if plan.has("melee_forecast"):
			fight = plan
			break
	var outcomes: Dictionary = fight.get("melee_forecast", {}).get("outcomes", {})
	if float(outcomes.get("target_down", {}).get("reply_risk", 0.0)) <= 0.0:
		_print_choices(options)
		print("Melee outcomes: ", outcomes)
	_check(float(outcomes.get("target_down", {}).get("reply_risk", 0.0)) > 0.0,
		"A lethal melee opens a previously blocked enemy firing line")
	_check(fight.get("dominate_forecast", {}).get("own_after", 1.0) < 1.0,
		"A wounded operative who gains Dominate under lethal fire gets discounted")
	_check(var_to_bytes(board.state) == before and board.rng.state == rng, "Melee forecasts leave live state and RNG intact")
	board.state["tp"] = 2
	attacker["dominate_tokens"] = 2
	attacker["ready"] = false
	defender["deployed"] = false
	shooter["ready"] = false
	var scoring: Dictionary = CombatForecast.dominate(board, "A", attacker["uid"], [], {})
	_check(scoring["tp"] == 3 and scoring["vp"] < 2.0,
		"TP2 carriers face refreshed threats before they can score at the end of TP3")


func _test_dominate_cap() -> void:
	var expected := CombatForecast.expected_dominate([{2: 1.0}, {0: 0.5, 2: 0.5}], 3, 0, false)
	_check(is_equal_approx(float(expected["vp"]), 2.5) and is_equal_approx(float(expected["surplus"]), 0.5),
		"Dominate distribution scores only surviving tokens under the cap")
	var last_point := CombatForecast.expected_dominate([{4: 1.0}], 1, 5, true)
	_check(last_point["vp"] == 1.0, "Only the sixth point scores and does not round into another Primary Op bonus")


func _test_dominate_moving_threat() -> void:
	var board := _midgame_board()
	board.state["sides"]["A"]["tac_op"] = "dominate"
	board.state["sides"]["B"]["equipment"] = []
	board.state["map"]["terrains"] = [{"id": "screen", "kind": "heavy_wall", "rect": Rect2(7, 7, 0.5, 2), "elevation": 3.0}]
	board.state["map"]["passage_features"] = {}
	var carrier: Dictionary = board.state["operatives"][0]
	var shooter: Dictionary = board.state["operatives"][-1]
	carrier.merge({"pos": Vector2(10, 8), "deployed": true, "ready": false, "order": "engage",
		"wounds_cur": 5, "dominate_tokens": 2}, true)
	shooter.merge({"pos": Vector2(5, 8), "deployed": true, "ready": true, "order": "engage",
		"weapons": [{"kind": "ranged", "id": "test_dominate_rifle", "name": "Rifle", "rules": {},
			"attacks": 5, "hit": 2, "normal_dmg": 4, "crit_dmg": 5}]}, true)
	board.recalculate_objectives_and_kills()
	var before := var_to_bytes(board.state)
	var static_risk := Response.estimate(board, carrier, false, false)
	var forecast := CombatForecast.dominate(board, "A", "", [], {})
	var prior_tp: int = board.state["tp"]
	board.state["tp"] = 4
	var replies := [{"uid":shooter["uid"],"window":"next","pressure":4.0,"kill_pressure":0.49,"pool":{0:0.51,5:0.49}}]
	var shared := CombatForecast.dominate(board,"A",carrier["uid"],replies,{})
	_check(is_equal_approx(shared["carriers"][0]["survival"],0.51),"49% exchange loss means 51% carrier survival in TP4")
	board.state["tp"] = prior_tp
	_check(float(static_risk["next_risk"]) == 0.0 and float(forecast["vp"]) < 2.0
		and var_to_bytes(board.state) == before,
		"Dominate discounts a non-acting carrier that can be shot after the enemy moves around a wall")


func _test_charge_fight_continuation(planner: Object) -> void:
	var board := _midgame_board()
	board.state["map"]["terrains"] = []
	board.state["map"]["passage_features"] = {}
	board.state["sides"]["B"]["equipment"] = []
	var actor: Dictionary = board.state["operatives"][0]
	var target: Dictionary = board.state["operatives"][-1]
	var witness: Dictionary = board.state["operatives"][-2]
	var sword := {"kind": "melee", "id": "test_sword", "name": "Sword", "rules": {},
		"attacks": 5, "hit": 2, "normal_dmg": 5, "crit_dmg": 6}
	var gun := {"kind": "ranged", "id": "test_guard", "name": "Rifle", "rules": {},
		"attacks": 4, "hit": 3, "normal_dmg": 3, "crit_dmg": 4}
	actor.merge({"deployed": true, "ready": true, "apl_base": 3, "pos": Vector2(10, 5), "weapons": [sword, gun]}, true)
	target.merge({"deployed": true, "ready": true, "pos": Vector2(14, 5), "wounds_cur": 2,
		"weapons": [sword.merged({"attacks": 1, "normal_dmg": 1, "crit_dmg": 1}, true)]}, true)
	witness.merge({"deployed": true, "ready": true, "order": "engage", "pos": Vector2(22, 5)}, true)
	board.recalculate_objectives_and_kills()
	var plans: Array = planner.call("activation_options", board, "A")
	var legal := plans.any(func(plan):
		return plan["steps"].any(func(step): return step.get("move_type") == "charge") \
			and plan.get("melee_forecast", {}).get("outcomes", {}).get("target_down", {}).get("continuation", {}).get("kind") == "guard")
	if not legal:
		for plan: Dictionary in plans:
			print("  Charge fixture ", plan["steps"].map(func(step): return [step["kind"], step.get("move_type", "")]),
				" ", plan.get("melee_forecast", {}))
	_check(legal, "Charge estimates include a legal Guard only if the Fight leaves the actor out of enemy control")
	witness["wounds_cur"] = 1
	witness["save"] = 6
	gun["attacks"] = 6
	var chained := false
	for plan: Dictionary in planner.call("activation_options",board,"A"):
		var follow: Dictionary = plan.get("melee_forecast",{}).get("outcomes",{}).get("target_down",{}).get("continuation",{})
		if follow.get("kind") == "shoot" and follow.get("target_uid") == witness["uid"]:
			chained = plan["exchange"]["kills"] > 1.0
	_check(chained, "A likely post-fight shot increases expected kills only on the surviving branch")


func _test_next_turn_initiative(planner: Object) -> void:
	var board := _midgame_board()
	board.state["map"]["terrains"] = []
	board.state["map"]["passage_features"] = {}
	board.state["initiative_side"] = "A"
	board.state["sides"]["A"]["init_cards"] = []
	board.state["sides"]["B"]["init_cards"] = []
	board.state["sides"]["B"]["equipment"] = []
	var defender: Dictionary = board.state["operatives"][0]
	var gunner: Dictionary = board.state["operatives"][-1]
	defender.merge({"deployed": true, "ready": true, "pos": Vector2(10, 5)}, true)
	gunner.merge({"deployed": true, "ready": false, "counteracted_tp": true, "order": "engage",
		"pos": Vector2(17, 5), "weapons": [{"kind": "ranged", "id": "test_melta", "name": "Melta", "rules": {},
			"attacks": 5, "hit": 2, "normal_dmg": 5, "crit_dmg": 6}]}, true)
	board.recalculate_objectives_and_kills()
	var odds := Initiative.next_odds(board, "A")
	_check(is_equal_approx(odds["lose"], 21.0 / 36.0), "The previous initiative winner loses next roll-off ties")
	board.state["sides"]["A"]["init_cards"] = [3]
	_check(Initiative.next_odds(board, "A")["lose"] < odds["lose"], "A held +3 changes next roll-off odds")
	var before := var_to_bytes(board.state)
	var rng := board.rng.state
	var plans: Array = planner.call("activation_options", board, "A")
	_check(plans.any(func(plan):
		var evidence: Dictionary = plan.get("next_tp_forecast", {})
		return evidence.get("threat_uid", "") == gunner["uid"] and float(evidence.get("risk", 0.0)) > 0.0),
		"A spent gunner can threaten a landing again by taking initiative next turning point")
	_check(var_to_bytes(board.state) == before and board.rng.state == rng, "Next-turn branches consume no live cards or dice")
	gunner["ready"] = true
	_check((planner.call("activation_options", board, "A") as Array).any(func(plan):
		return plan.get("next_tp_forecast", {}).get("repeat_attacker", false)),
		"A hostile gunner able to shoot now and after initiative is recognized as a repeated threat")
	board.state["tp"] = 4
	_check(not (planner.call("activation_options", board, "A") as Array).any(func(plan): return plan.has("next_tp_forecast")),
		"TP4 does not imagine a fifth turning point")


func _print_choices(choices: Array) -> void:
	for plan: Dictionary in choices:
		print("  %s %s %.2f %s %s" % [plan["label"], plan["landing"], plan["score"], plan["steps"], plan.get("follow_up", {})])


func _test_future_zone(planner: Object) -> void:
	var moves := [{"kind":"move","move_type":"dash"},{"kind":"move","move_type":"reposition"}]
	_check(planner.call("_empty_return",moves,Vector2.ZERO,Vector2.ZERO),"Reject empty dash-return")
	moves.insert(1,{"kind":"secure"})
	_check(not planner.call("_empty_return",moves,Vector2.ZERO,Vector2.ZERO),"Keep mission between moves")
	var full := {"wounds_cur":18,"wounds_max":18}
	_check(not planner.call("_worth_smoke",3.05,0.0,full) and not planner.call("_worth_smoke",4.0,0.0,full),"No smoke for minor pressure or threshold equality")
	_check(planner.call("_worth_smoke",1.0,0.15,full),"Preventing significant death risk merits smoke")
	var board := _midgame_board()
	var actor: Dictionary = board.state["operatives"][0]
	var target: Dictionary = board.state["operatives"][-1]
	actor.merge({"deployed":true,"pos":Vector2(10,5),"apl_base":3},true)
	target.merge({"deployed":true,"pos":Vector2(15,5),"order":"engage"},true)
	board.state["map"]["terrains"] = []
	board.state["map"]["passage_features"] = {}
	var plans: Array[Dictionary] = [{"_board":board,"uid":actor["uid"],"conditional":false,
		"steps":[],"exchange":{"loss":0.0},"score":0.0,"score_components":{}}]
	planner.call("_rank_opportunities",plans,{"tp":3})
	_check(plans[0]["score"] == 0.0,"Existing threat grants no repeated staging bonus")
	_check(target["uid"] in plans[0]["future_zone"]["charge"],"A legal future charge is a staging opportunity")
	board.state["map"]["terrains"] = [{"id":"barrier","kind":"heavy_wall","name":"Wall","rect":Rect2(12,0,1,20),"elevation":3.0}]
	planner.call("_rank_opportunities",plans,{"tp":3})
	_check(plans[0]["future_zone"]["charge"].is_empty(),"A wall invalidates a charge even in nominal reach")


func _test_escape(planner: Object) -> void:
	_check(planner.call("_initiative_conflict",13.0,0.0,9.0) == 9.0 and planner.call("_initiative_conflict",13.0,0.0,0.0) == 0.0,
		"Two competing openers cannot both act before the enemy")
	var board := _midgame_board()
	board.state["map"]["terrains"] = [{"id":"wall","name":"wall","kind":"heavy_wall","rect":Rect2(11,6,0.5,12),"elevation":3.0}]
	board.state["map"]["passage_features"] = {}
	var actor: Dictionary = board.state["operatives"][0]
	var ally: Dictionary = board.state["operatives"][1]
	var foe: Dictionary = board.state["operatives"][-1]
	actor.merge({"deployed":true,"ready":true,"pos":Vector2(10,5),"wounds_cur":3,"dominate_tokens":1,"order":"conceal"},true)
	ally.merge({"deployed":true,"ready":true,"pos":Vector2(4,16)},true)
	foe.merge({"deployed":true,"ready":true,"pos":Vector2(18,5),"apl_base":2,"weapons":[{"kind":"ranged","id":"rifle","name":"Rifle","rules":{"range":8},"attacks":6,"hit":2,"normal_dmg":5,"crit_dmg":6}]},true)
	board.state["sides"]["A"]["grenades"]["smoke"] = 0
	board.recalculate_objectives_and_kills()
	var before := var_to_bytes(board.state)
	var plans: Array = planner.call("activation_options",board,"A",{"match_plan":{"roles":{actor["uid"]:{"kind":"survive","pos":actor["pos"]}}}})
	var first: Dictionary = plans[0]
	_check(first["uid"] == actor["uid"] and first["order"] == "conceal" and first["landing"] != actor["pos"] and first.get("activation_urgency",{}).get("avoided_loss",0.0) > 0.0, "Wounded carrier escapes under Conceal before an idle ally")
	_check(var_to_bytes(board.state) == before,"Escape search does not mutate live state")
	foe["apl_base"] = 3
	var chase: Array = planner.call("activation_options",board,"A",{"match_plan":{"roles":{actor["uid"]:{"kind":"survive","pos":actor["pos"]}}}})
	_check(chase.any(func(row): return row["uid"] == actor["uid"] and row.get("escape_route",false) and row["exchange"]["loss"] > 0.5),
		"A third enemy AP can let the shooter pursue the same escape")

func _test_hide(planner: Object) -> void:
	var b := _midgame_board()
	var op: Dictionary = b.state["operatives"][0]
	var enemy: Dictionary = b.state["operatives"][-1]
	b.state["map"]["terrains"] = [{"id":"cover","kind":"light","name":"cover","rect":Rect2(11,4,0.3,3),"elevation":1.0}]
	b.state["map"]["passage_features"] = {}
	b.state["sides"]["A"]["cp"] = 2
	op.merge({"pos":Vector2(10,5),"order":"engage","deployed":true,"wounds_cur":4},true)
	enemy.merge({"deployed":true,"ready":true,"pos":Vector2(19,5),"apl_base":2,"weapons":[{"kind":"ranged","id":"rifle","name":"Rifle","rules":{"heavy":true},"attacks":6,"hit":2,"normal_dmg":5,"crit_dmg":6}]},true)
	b.recalculate_objectives_and_kills()
	var before := var_to_bytes(b.state)
	var choices: Array = planner.call("activation_options",b,"A")
	_check(before == var_to_bytes(b.state),"Reaction planning spends no live CP")
	var hiding := choices.filter(func(c): return c.get("hide",false))
	_check(not hiding.is_empty() and hiding[0]["steps"][0]["id"] == "auspex_tracking" and hiding[0]["risk"] == 0,"Counteract can conceal behind cover before moving")
	b.state["sides"]["A"]["cp"] = 0
	_check(planner.call("activation_options",b,"A").any(func(c): return c.get("hide",false)),"Sergeant can fund concealment with free command")
	b.state["sides"]["A"]["dw_command_used"] = ["firefight"]
	_check(not planner.call("activation_options",b,"A").any(func(c): return c.get("hide",false)),"No CP or free command means no reaction order change")

func _test_timing(planner: Object) -> void:
	var actor := {"wounds_cur":15,"wounds_max":15}
	var escape := {"rescue":true,"steps":[{"kind":"move"}],"vp":-1.0,"rescue_progress":-3.75}
	_check(planner.call("_rescue_urgency",escape,actor,8.03,0.24)==0,"Giving up a point to save moderate damage can wait")
	escape["vp"] = 0.0
	_check(planner.call("_rescue_urgency",escape,actor,1.45,0)==0,"Leaving the contested lane for light wounds can wait")
	_check(planner.call("_rescue_urgency",escape,actor,8.03,0.65)>2,"A lethal threat still warrants immediate retreat")
	escape["rescue_progress"] = 1.0
	_check(planner.call("_rescue_urgency",escape,actor,4.0,0)>0,"Safer forward movement retains urgency")
	_check(Forecast.follow_through(1,12,0)==0 and Forecast.follow_through(0.5,-6,0)==0.25 and Forecast.follow_through(0,3,0)==1,"Future captures depend on survival and the actual capture plan")
	var plans: Array[Dictionary] = [{"uid":"safe","score":16.0,"steps":[{"kind":"secure"}]},
		{"uid":"rescue","score":5.0,"steps":[{"kind":"move"}],"activation_urgency":{"bonus":3.0}},
		{"uid":"attack","score":6.0,"steps":[{"kind":"fight"}],"activation_urgency":{"bonus":2.0}}]
	planner.call("_order_activations",plans)
	_check(plans[0]["uid"]=="attack" and plans[0]["base_score"]==4.0 and plans[-1]["deferred"],"Zero urgency waits while positive urgency adds to base")
	for plan in plans:
		plan.erase("activation_urgency")
	planner.call("_order_activations",plans)
	_check(plans[0]["uid"]=="safe","When all can wait choose highest base score")
	var duel: Array[Dictionary] = [
		{"uid":"disruptor","score":10.22,"steps":[],"activation_urgency":{"bonus":1.28}},
		{"uid":"hordeslayer","score":10.58,"steps":[]}]
	planner.call("_order_activations",duel)
	_check(duel[0].uid=="hordeslayer" and not duel[1].postponed,"Sub-threshold urgency competes on total")
	duel[1]["delay_forecast"] = {"bonus":0.72}
	duel.append({"uid":"disruptor","score":10.4,"steps":[]})
	planner.call("_order_activations",duel)
	_check(duel[0].uid=="hordeslayer" and not duel[2].review.passed and not duel[2].postponed,"Failed review restores all candidates")
	duel.append({"uid":"rescue","score":8.0,"steps":[],"activation_urgency":{"bonus":2.0}})
	planner.call("_order_activations",duel)
	_check(duel[0].uid=="rescue" and duel[1].postponed and duel[-1].postponed,"Exactly two qualifies after higher urgent plan fails")
	duel[0]["score"] = 10.58
	duel[0]["activation_urgency"]["bonus"] = 0.5
	planner.call("_order_activations",duel)
	_check(duel[0].uid=="rescue" and not duel[1].postponed,"Positive urgency breaks equal totals")

func _test_sword(planner: Object) -> void:
	var b := KTEngine.new(505)
	b.start_match("hotseat","A","dueller","hardy","tomb_world_05_tts",{"A":"IMP-DW","B":"IMP-KAS"})
	b.auto_deploy_all()
	b.state.merge({"turn_side":"A","phase":"FIREFIGHT","tp":2,"active_op_uid":""},true)
	for id in ["hatch_dbbb14","hatch_6d6f59","hatch_f413ca"]:
		KTEngine._set_passage_open(b.state["map"],id,true)
	var units := {}
	for op: Dictionary in b.state["operatives"]:
		op.merge({"ready":false,"deployed":false},true)
		units[op["op_id"]] = op
	var sword: Dictionary = units.get("dw_blademaster",b.state["operatives"][0])
	var anchor: Dictionary = units.get("dw_protector",b.state["operatives"][1])
	var gun: Dictionary = b.state["operatives"][-1]
	sword.merge({"op_id":"dw_blademaster","ready":true,"deployed":true,"pos":Vector2(9.49584,13.41458),"order":"conceal"},true)
	anchor.merge({"op_id":"dw_protector","ready":true,"deployed":true,"pos":Vector2(14.10958,13.31244),"order":"conceal"},true)
	var profile: Dictionary = KTData.get_team("IMP-KAS")["operatives"].filter(func(o): return o["id"]=="kas_gunner_melta")[0]
	gun.merge({"op_id":profile["id"],"ready":true,"deployed":true,"pos":Vector2(12.4193,3.3664),"apl_base":2,"apl_mod":1,"move_base":profile["move_inches"],"weapons":profile["weapons"].duplicate(true)},true)
	b.recalculate_objectives_and_kills()
	var later := CombatForecast.reply_window(b,"A")
	var danger := Response.estimate(later,later.get_op(sword["uid"]),true,false)
	_check(danger["next_risk"]>0 and danger["details"].any(func(r): return r["weapon_id"]=="kas_melta"),"05 sword sees the mobile melta through the open hatch")
	var choices: Array = planner.call("activation_options",b,"A")
	_check(choices[0]["uid"]==sword["uid"] and choices[0]["urgency_score"]>0,"05 threatened sword acts before an uncontested center")

	var vox: Dictionary = units["kas_vox"]
	gun["apl_mod"] = 0
	vox.merge({"ready":true,"deployed":true,"pos":Vector2(19,2)},true)
	b.state["turn_side"] = "B"
	var before := var_to_bytes(b.state)
	var rng := b.rng.state
	var potential: Dictionary = AI.observe(b,"A")["operatives"].filter(func(o): return o["uid"] == gun["uid"])[0]
	_check(potential["potential_apl"] == 3 and potential["effective_apl"] == 2,"Public forecast separates potential and current APL")
	var pending := Response.estimate(b,sword,true,false)
	var boost: Dictionary = pending["vox_options"].front() if not pending["vox_options"].is_empty() else {}
	_check(pending["vox_risk"] > 0 and pending["next_risk"] == 0
		and boost.get("source") == vox["uid"] and boost.get("uid") == gun["uid"] and boost.get("apl") == 3
		and boost.get("kind") in ["reposition_dash_shoot","dash_reposition_shoot"], "Melta threat requires a previous Vox activation")
	_check(before == var_to_bytes(b.state) and rng == b.rng.state,"Vox projection preserves board and dice")
	var damage := preload("res://src/core/kt_ai_damage.gd")
	var lost := damage.loss(sword["wounds_cur"],pending["details"],{})
	_check(lost > 0 and damage.loss(sword["wounds_cur"],pending["details"],{vox["uid"]:true}) == 0,"Eliminating the Vox removes the conditional attack")
	vox["ready"] = false
	_check(Response.estimate(b,sword,true,false)["risk"] == 0,"Spent Vox cannot supply a future boost")
	vox["ready"] = true
	b.activate_operative(vox["uid"],"conceal")
	var ongoing := Response.estimate(b,sword,true,false)
	_check(ongoing["vox_risk"] > 0 and ongoing["coverage"]["vox_budget"] == 2,"An active Vox retains unspent communications")
	_check(b.execute_target_action(vox["uid"],"kas_vox",gun["uid"])["ok"],"Real communication is legal")
	_check(Response.estimate(b,sword,true,false)["vox_risk"] == 0,"Issued recipient cannot be buffed a second time")
	b.end_operative_activation()
	b.state["turn_side"] = "B"
	var boosted := Response.estimate(b,sword,true,false)
	var observed: Dictionary = AI.observe(b,"A")["operatives"].filter(func(o): return o["uid"] == gun["uid"])[0]
	_check(boosted["next_risk"]>0 and boosted["vox_risk"]==0 and observed["effective_apl"]==3 and preload("res://src/core/kt_ai_match_plan.gd")._apl(observed)==3,"Issued APL becomes real in both layers without duplicate pressure")


func _test_remaining(planner: Object) -> void:
	var b := _midgame_board()
	b.state["tp"] = 4
	var actor: Dictionary = b.state["operatives"][0]
	actor.merge({"deployed":true,"ready":true,"pos":b.state["map"]["objectives"][0]["pos"]},true)
	b.recalculate_objectives_and_kills()
	b.activate_operative(actor["uid"],"engage")
	actor["ap_left"] = 1
	actor["shoot_count"] = 1
	var audit := {}
	var step: Dictionary = planner.call("next_action",b,actor,{"steps":[],"uid":actor["uid"]},{},audit)
	_check(step.get("kind") == "secure" and audit.get("remaining",{}).get("post_combat",false),"Empty plan after combat still spends the last AP securing an objective")
	b.state["sides"]["A"]["equipment"] = ["dw_rule_5"]
	actor["wounds_cur"] = 3
	actor["ap_left"] = 0
	var heal: Dictionary = planner.call("next_action",b,actor,{}, {},{})
	_check(heal.get("ability_id") == "dw_cuff_heal","Post-combat free heal remains available at zero AP")
