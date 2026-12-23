extends RefCounted
const URGENCY_THRESHOLD := 2.0
const Damage := preload("res://src/core/kt_ai_damage.gd")
## Scores complete single-operative activations on copies of the rules engine.

const AI := preload("res://src/core/kt_ai_interface.gd")
const Profiles := preload("res://src/core/kt_dw_profiles.gd")
const MapAnalysis := preload("res://src/core/kt_ai_map_analysis.gd")
const Exchange := preload("res://src/core/kt_ai_exchange.gd")
const Combat := preload("res://src/core/kt_deathwatch_combat_ai.gd")
const Deathwatch := preload("res://src/core/kt_deathwatch_ai.gd")
const Intent := preload("res://src/core/kt_deathwatch_intent_ai.gd")
const Routes := preload("res://src/core/kt_ai_routes.gd")
const Response := preload("res://src/core/kt_ai_enemy_response.gd")
const Forecast := preload("res://src/core/kt_ai_objective_forecast.gd")
const CombatForecast := preload("res://src/core/kt_ai_combat_forecast.gd")
const Initiative := preload("res://src/core/kt_ai_initiative.gd")
const BEAM_WIDTH := 3
const REPLY_BUDGET := 8
const MODEL_OPTIONS := 10
const MELEE_ESTIMATE_BUDGET := 3
const MOVE_KINDS := ["reposition", "dash", "charge", "fall_back", "barricade_move"]


static func activation_options(engine: KTEngine, side: String, intent: Dictionary = {}) -> Array[Dictionary]:
	var view := AI.observe(engine, side)
	if view.get("window") != "activate":
		return []
	var plans: Array[Dictionary] = []
	var priorities := _priorities(view, intent)
	priorities["score_start"] = engine
	var goals := _assign_goals(engine, side, view["commands"]["activate"], priorities["roles"], priorities["routes"])
	var postponed := CombatForecast.reply_window(engine,side)
	for uid: String in view["commands"]["activate"]:
		var op := engine.get_op(uid)
		var counteract: bool = view["commands"]["activate"][uid]["counteract"]
		var duty: Dictionary = priorities["roles"].get(uid,{})
		if priorities["enemy_ready"] > 0:
			var wait := Response.estimate(postponed,postponed.get_op(uid),true,false)
			priorities.get_or_add("wait_estimates",{})[uid] = wait
			var loss := Exchange.loss_probability(op["wounds_cur"],wait["details"],{})
			if float(wait["risk"]) > 0.0 and (loss >= 0.18 or wait.get("vox_risk",0)>1 or wait.get("gate_risk",0)>1 or counteract or op["wounds_cur"] <= 0.5*op["wounds_max"] or op.get("dominate_tokens",0)>0 or duty.get("at_risk",false)):
				goals[uid]["rescue"] = true
		var orders := [op["order"]] if counteract else ["conceal", "engage"]
		var concealed: KTEngine
		for order: String in orders:
			var board := engine.copy_for_ai_estimate()
			var initial_rng := board.rng.state
			var activated := board.activate_operative(uid, order, Combat.clear_activation_poison(board, board.get_op(uid)))
			if not activated["ok"]:
				continue
			var actor := board.get_op(uid)
			var goal: Dictionary = goals.get(uid, {})
			if board.rng.state != initial_rng or board.state["active_op_uid"] != uid or AI._window(board, side, false) != "action":
				if not counteract and order == "engage":
					continue
				# Make an eligible activation available. The actual opening result will be replanned.
				var fallback := _plan(board, actor, goal, "defer", [], 0.0, 0.0, false)
				fallback["score"] = -4.0
				fallback["conditional"] = true
				plans.append(fallback)
				continue
			if order == "conceal" and not counteract:
				concealed = board
			var candidates := _search(board, actor, goal, priorities)
			if counteract and actor["order"] == "engage" and board.is_auspex_tracking_window(actor) and board.can_use_dw_combat_ploy(side,"auspex_tracking"):
				# Activate under the original order. Spend CP only if this branch wins.
				var hidden := board.copy_for_ai_estimate()
				var change := {"kind":"firefight_ploy","id":"auspex_tracking"}
				if _apply(hidden,hidden.get_op(uid),change):
					for escape: Dictionary in _search(hidden,hidden.get_op(uid),goal,priorities):
						if escape["conditional"] or not escape.has("score_components"):
							continue
						escape["_start"] = board
						escape["steps"].push_front(change)
						escape["order"] = actor["order"]
						escape["hide"] = true
						_add_score(escape,"actions",-0.8)
						candidates.append(escape)
			if order == "engage" and concealed != null:
				candidates.assign(candidates.filter(func(plan): return not _legal_in_conceal(concealed, uid, plan["steps"])))
			plans.append_array(candidates)
	_rank_landing_conflicts(engine, plans)
	_rank_coordination(engine, plans, intent.get("coordination", {}))
	return _shortlist(plans, priorities, true)


static func _legal_in_conceal(board: KTEngine, uid: String, steps: Array) -> bool:
	if steps.is_empty():
		return true
	var replay := board.copy_for_ai_estimate()
	for step: Dictionary in steps:
		if not _apply(replay, replay.get_op(uid), step):
			return false
	return true


static func next_action(engine: KTEngine, op: Dictionary, chosen: Dictionary = {},
		intent: Dictionary = {}, audit: Dictionary = {}) -> Dictionary:
	var side: String = op["side"]
	if engine.state["active_op_uid"] != op["uid"] or AI._window(engine, side, false) != "action":
		return {}
	var fought := int(op.get("fight_count",0))+int(op.get("shoot_count",0)) > 0
	if fought and op["team_id"] == "IMP-DW":
		var cuff := Combat.equipment_action(engine,op,{})
		if cuff.is_empty() and "dw_cuff_heal" in engine.get_dw_cuff_choices(op):
			cuff = {"kind":"unique","ability_id":"dw_cuff_heal"}
		if cuff.get("ability_id","") in KTEngine.DW_CUFF_ACTIONS:
			audit["replanned"] = true
			audit["replan_reason"] = "交战后先使用可用手环，结算后重算"
			return cuff
	if not chosen.is_empty() and chosen.get("uid") == op["uid"]:
		var steps: Array = chosen.get("steps", [])
		if steps.is_empty() and not chosen.get("conditional", false):
			if int(op["ap_left"]) <= 0 or chosen.get("forced_hold",false):
				return _audited_action(chosen,audit)
			audit["replanned"] = true
			audit["replan_reason"] = "原行动链已用尽，复核剩余 AP"
		if not steps.is_empty():
			var first: Dictionary = steps[0]
			var board := engine.copy_for_ai_estimate()
			if _apply(board, board.get_op(op["uid"]), first):
				return _audited_action(chosen, audit)
			audit["replanned"] = true
			audit["replan_reason"] = "原定下一步在当前局面已无法执行"
	var view := AI.observe(engine, side)
	var priorities := _priorities(view, intent)
	priorities["score_start"] = engine
	var goal := _goal_with_role(engine, op, priorities["roles"], _goal_for(engine, op, [], priorities["routes"]))
	if not priorities["roles"].has(op["uid"]) and not chosen.is_empty() and goal.get("id") != chosen.get("goal"):
		for point: Dictionary in engine.state["map"]["objectives"]:
			if point["id"] == chosen.get("goal", ""):
				goal = point
	var root := engine.copy_for_ai_estimate()
	var standing := _response(root,root.get_op(op["uid"]),priorities["response_risk"],true,false)
	var danger := float(standing["risk"])
	if danger > 0 and (fought or op["wounds_cur"]*2 <= op["wounds_max"] or chosen.get("rescue",false)):
		goal = goal.duplicate()
		goal["rescue"] = true
	var generated := _search(root, root.get_op(op["uid"]), goal, priorities)
	var plans := _shortlist(generated, priorities)
	audit["remaining"] = {"ap":op["ap_left"],"post_combat":fought,"risk":danger,
		"loss":Damage.loss(op["wounds_cur"],standing["details"],{}),"evaluated":plans.size()}
	if plans.is_empty():
		return {}
	if plans[0]["steps"].is_empty():
		audit["end_reason"] = "复核后留守最优" if plans.size() > 1 else "没有更优的合法后续方案"
	return _audited_action(plans[0], audit)


static func _audited_action(plan: Dictionary, audit: Dictionary) -> Dictionary:
	audit["tactical"] = plan
	audit["objective"] = plan["goal"]
	audit["scores"] = float(plan["vp"]) > 0.0
	var steps: Array = plan["steps"]
	return {"kind": "end"} if steps.is_empty() else steps[0].duplicate(true)


static func _priorities(observation: Dictionary, intent: Dictionary) -> Dictionary:
	var facts := Intent.situation(observation)
	var tp: int = observation["tp"]
	var priority: String = intent.get("priority", Intent.candidates(facts, tp)[0]["id"])
	if intent.has("tp") and intent["tp"] != tp:
		priority = Intent.candidates(facts, tp)[0]["id"]
	return {"forecast_gap":intent.get("match_plan",{}).get("forecast_gap",0),"priority": priority, "tp": tp, "behind": facts["enemy_vp"] > facts["own_vp"],
		"enemy_ready": facts["enemy_ready"], "routes": {}, "fixed_risk": {}, "response_risk": {},
		"roles": intent.get("match_plan", {}).get("roles", {}) if intent.get("tp", tp) == tp else {}}


static func _assign_goals(engine: KTEngine, side: String, eligible: Dictionary, roles: Dictionary, cache := {}) -> Dictionary:
	var assigned := Deathwatch._assign_objectives(engine, side) if engine.state["sides"][side]["team_id"] == "IMP-DW" \
		and int(engine.state["tp"]) >= 2 else {}
	var links := MapAnalysis.support_gates(engine.state["map"],side,MapAnalysis.graph(engine,cache)) if engine.state["tp"] <= 3 else {}
	var reserved: Array = assigned.values().map(func(goal): return goal["id"])
	for uid: String in eligible:
		var op := engine.get_op(uid)
		var goal := _goal_with_role(engine, op, roles, assigned.get(uid, _goal_for(engine, op, reserved, cache)))
		if not links.is_empty():
			goal["links"] = links
		assigned[uid] = goal
		reserved.append(goal.get("id", ""))
	return assigned


static func _goal_with_role(engine: KTEngine, op: Dictionary, roles: Dictionary, fallback: Dictionary) -> Dictionary:
	var role: Dictionary = roles.get(op["uid"], {})
	var goal := _role_goal(engine, role, fallback).duplicate()
	if goal.get("rescue",false):
		var zone: Rect2 = engine.state["map"]["drop_zone_"+str(op["side"]).to_lower()]
		goal["pos"] = (op["pos"] as Vector2).clamp(zone.position,zone.end)
	var alternatives: Array[Dictionary] = []
	if role.has("rally"):
		alternatives.append({"pos":role["rally"]})
		goal["rally"] = role["rally"]
	var supporting_targets := PackedStringArray()
	for secondary: Dictionary in role.get("secondary_roles", []):
		if secondary.get("kind") == "kill":
			supporting_targets.append(secondary.get("target_uid", ""))
			continue
		var option := _role_goal(engine, secondary, {})
		if not option.is_empty() and not alternatives.has(option):
			alternatives.append(option)
	goal["committed"] = role.get("retained",false) or role.get("stage","") in ["approach","relieve"]
	goal["alternatives"] = alternatives
	goal["supporting_targets"] = supporting_targets
	return goal


static func _role_goal(engine: KTEngine, role: Dictionary, fallback: Dictionary) -> Dictionary:
	var passage_id: String = role.get("passage_id", "")
	var feature: Dictionary = engine.state["map"].get("passage_features", {}).get(passage_id, {})
	if role.get("kind") == "survive":
		return {"pos":role["pos"],"rescue":true}
	if role.get("kind") == "connector" and not feature.is_empty() and not feature["open"]:
		var approach: Vector2 = role.get("approach", feature["blocker"]["rect"].get_center())
		return {"id": role.get("objective_id", ""), "pos": role.get("pos", approach),
			"approach": approach, "passage_id": passage_id}
	for goal: Dictionary in engine.state["map"]["objectives"]:
		if goal["id"] == role.get("objective_id"):
			return goal
	if role.get("pos") is Vector2 and role.get("kind") in ["kill", "tac"]:
		return {"pos": role["pos"]}
	return fallback


static func _goal_for(engine: KTEngine, op: Dictionary, reserved: Array, cache := {}) -> Dictionary:
	var graph := MapAnalysis.graph(engine, cache)
	var best := {}
	var distance := INF
	for objective: Dictionary in engine.state["map"]["objectives"]:
		var id: String = objective["id"]
		var bid: float = op["pos"].distance_to(objective["pos"])
		if graph != null:
			bid = graph.distance(op["pos"], objective["pos"], MapAnalysis.paths(engine, op, graph, objective))
		bid += 2.0 * reserved.count(id)
		if engine.state["objectives_state"][id]["secured_by"] == op["side"]:
			bid += 3.0
		if op.get("dw_opening_objective", "") == id:
			bid -= 3.0
		if bid < distance:
			best = objective
			distance = bid
	return best


static func _empty_return(steps: Array, origin: Vector2, landing: Vector2) -> bool:
	return steps.size() >= 2 and origin.distance_to(landing) <= 0.05 and steps.all(
		func(step): return step["kind"] == "move" and step.get("move_type","") in ["dash","reposition"])


static func _search(board: KTEngine, op: Dictionary, goal: Dictionary, context: Dictionary) -> Array[Dictionary]:
	var uid: String = op["uid"]
	var side: String = op["side"]
	var origin: Vector2 = op["pos"]
	var baseline := _score_view(board, op)
	var root := _plan(board, op, goal, "hold", [], 0.0, 0.0, false)
	root["score"] = _rank(board, op, root, goal, origin, context)
	var all: Array[Dictionary] = [root]
	var frontier: Array[Dictionary] = [root]
	for depth in range(mini(5, int(op["ap_left"]) + 2)):
		var expanded: Array[Dictionary] = []
		for parent: Dictionary in frontier:
			var state: KTEngine = parent["_board"]
			var actor := state.get_op(uid)
			if parent["conditional"] or state.state["active_op_uid"] != uid or AI._window(state, side, false) != "action":
				continue
			var prior_attacks: Dictionary = parent.get("_attacks", {})
			for candidate: Dictionary in _actions(state, actor, goal, context, prior_attacks):
				if candidate["kind"] == "operate_hatch" and parent["steps"].any(func(s): return s.get("target") == candidate["target"]):
					continue
				var branch := state.copy_for_ai_estimate()
				var projected := branch.get_op(uid)
				var start_rng := branch.rng.state
				var steps: Array = parent["steps"].duplicate()
				# Project the AP discount together with its mission, but execute both
				# commands separately so normal legality checks still run.
				if candidate.get("_servo", false):
					var arm := {"kind":"unique","ability_id":"dw_servo"}
					if not _apply(branch, projected, arm):
						continue
					steps.append(arm)
				if not _apply(branch, projected, candidate):
					continue
				steps.append(candidate)
				var changed_rng := start_rng != branch.rng.state
				if not changed_rng and not branch.has_guard_interrupt() and _empty_return(steps,origin,projected["pos"]):
					continue
				if changed_rng:
					# Keep the legal choice, with no asserted landing beyond the known prefix.
					var conditional := _plan(state, actor, goal, parent["category"], steps,
						parent["vp"], parent["_combat"], true)
					conditional["_extra_holder"] = parent.get("_extra_holder", false)
					if candidate["kind"] == "unique":
						conditional["category"] = "ability"
						conditional["projected_interrupt"] = true
						conditional["score"] = float(parent["score"]) + float(candidate.get("_combat", 0.0)) - 0.3
						_apply_response(conditional, _response(state, actor, context["fixed_risk"], false, true))
					else:
						conditional["score"] = float(parent["score"]) - 2.5
					all.append(conditional)
					continue
				var points := _score_view(branch, projected) - baseline
				var combat := float(parent["_combat"]) + float(candidate.get("_combat", 0.0))
				var predicted_vp := float(parent.get("_predicted_vp", 0.0)) + float(candidate.get("_vp", 0.0))
				var blocked := AI._window(branch, side, false) == "blocked"
				var plan := _plan(branch, projected, goal, _category(steps), steps, points + predicted_vp, combat, blocked)
				plan["projected_interrupt"] = blocked
				plan["_predicted_vp"] = predicted_vp
				plan["_elimination"] = float(parent.get("_elimination", 0.0)) + float(candidate.get("_elimination", 0.0))
				plan["_attacks"] = prior_attacks.duplicate()
				plan["_start"] = board
				if candidate.has("_damage"):
					var target_uid: String = candidate["target_uid"]
					plan["_attacks"][target_uid] = candidate["_cumulative"]
				plan["score"] = _rank(branch, projected, plan, goal, origin, context)
				all.append(plan)
				if candidate["kind"] == "move" and int(projected["ap_left"]) > 0 and not blocked:
					for gate: Dictionary in branch.state["map"].get("open_passages", []):
						if gate["kind"] != "hatch":
							continue
						var distance := KTGeometry.point_to_rect_distance(projected["pos"], gate["rect"]) - float(projected["base_radius"])
						if distance > 0.0 and distance <= 1.0:
							plan["_can_close"] = true
							break
				if not blocked:
					# Battle outcomes and targeted choices are replanned after the real action.
					if candidate["kind"] not in ["fight", "target_action"] and depth + 1 < int(op["ap_left"]) + 1:
						expanded.append(plan)
		if expanded.is_empty():
			break
		_sort(expanded)
		frontier = _beam(expanded)
	if goal.get("rescue",false):
		# The usual beam can lose a two-action retreat at a dangerous intermediate square.
		for threat: Dictionary in board.state["operatives"]:
			if threat["side"] == side or not threat["ready"] or not board._on_board(threat):
				continue
			var away := (threat["pos"] as Vector2).direction_to(origin)
			var bounds := Rect2(0,0,board.state["map"]["width"],board.state["map"]["height"]).grow(-float(op["base_radius"])-0.05)
			var scratch := board.copy_for_ai_estimate()
			var runner := scratch.get_op(uid)
			var chain := []
			for kind in ["reposition","dash"]:
				if not scratch.get_available_actions(runner)[kind]["enabled"]:
					continue
				var pos: Vector2 = runner["pos"]
				var end := (pos+away*scratch.get_effective_move_inches(runner,kind)).clamp(bounds.position,bounds.end)
				var path: Array[Vector2] = [pos,end]
				var step := {"kind":"move","move_type":kind,"waypoints":path,"teleport":false}
				var next := scratch.copy_for_ai_estimate()
				if end.is_equal_approx(pos):
					continue
				var outcome := AI._estimate_movement_step(next,next.get_op(uid),step)
				if not outcome["ok"] or outcome.get("pending",false) or next.rng.state != scratch.rng.state:
					continue
				scratch = next
				runner = scratch.get_op(uid)
				chain.append(step)
				var retreat := _plan(scratch,runner,goal,"move",chain.duplicate(),_score_view(scratch,runner)-baseline,0.0,false)
				retreat["_start"] = board
				retreat["score"] = _rank(scratch,runner,retreat,goal,origin,context)
				all.append(retreat)
				if AI._window(scratch,side,false) != "action":
					break
	context["generated"] = int(context.get("generated",0))+all.size()
	var representatives := _representatives(all)
	if goal.get("rescue",false):
		var escape := {}
		var farthest := 0.0
		for option in all:
			if option["conditional"] or option["category"] != "move":
				continue
			var distance := INF
			for threat: Dictionary in board.state["operatives"]:
				if threat["side"] != side and threat["ready"] and board._on_board(threat):
					distance = minf(distance,(option["landing"] as Vector2).distance_to(threat["pos"]))
			if is_finite(distance) and distance > farthest:
				farthest = distance
				escape = option
		if not escape.is_empty():
			escape["escape_route"] = true
			if not representatives.has(escape):
				representatives.append(escape)
	return representatives


static func _actions(engine: KTEngine, op: Dictionary, goal: Dictionary, context: Dictionary,
		prior_attacks: Dictionary = {}) -> Array[Dictionary]:
	var choices: Array[Dictionary] = []
	var available := engine.get_available_actions(op)
	var equipment := Combat.equipment_action(engine, op, {}) if op["team_id"] == "IMP-DW" else {}
	if not equipment.is_empty():
		choices.append(equipment)
	if available["secure"]["enabled"]:
		var secure := {"kind":"secure","objective_id":available["secure"]["obj_id"],"mission":engine.mission()}
		var servo: bool = op["team_id"] == "IMP-DW" and Combat.equipment_action(engine,op,secure).get("ability_id") == "dw_servo"
		var destinations := [""]
		if engine.mission() == KTEngine.Crit.ORB:
			destinations = KTEngine.Crit.orb_destinations(engine,secure["objective_id"])
		elif engine.mission() == KTEngine.Crit.DATA:
			destinations = KTEngine.Crit.data_options(engine,op,secure["objective_id"])
		elif engine.mission() == 8:
			destinations = [KTEngine.Crit.objective(engine,""),KTEngine.Crit.objective(engine,"B" if op["side"] == "A" else "A")]
		for destination in destinations:
			var option := secure.duplicate()
			if destination != "":
				option["destination"] = destination
			if servo:
				choices.append(option.merged({"_servo":true}))
			choices.append(option)
	var combat_weight := 0.56 if context["priority"] == "hunt" else 0.44
	var supporting: PackedStringArray = goal.get("supporting_targets", PackedStringArray())
	var alternatives := []
	var shot := Combat.best_shot(engine, op, func(target: Dictionary, option: Dictionary) -> float:
		var terms := _attack_terms(engine, op, target, option["damage"], prior_attacks, option["pool"])
		var assist := 0.2 if target["uid"] in supporting and not prior_attacks.has(target["uid"]) else 0.0
		return _shot_utility(target, option, combat_weight, prior_attacks) + 6.0 * terms["_vp"] + terms["_elimination"] + assist,false,alternatives)
	for alternative: Dictionary in alternatives:
		var target := engine.get_op(alternative["target_uid"])
		alternative.merge(_attack_terms(engine, op, target, alternative["damage"], prior_attacks,alternative["pool"]))
		alternative["_combat"] = _shot_utility(target, alternative, combat_weight, prior_attacks)
		if target["uid"] in supporting and not prior_attacks.has(target["uid"]):
			alternative["_combat"] += 0.2
		choices.append(alternative)
	if available["fight"]["enabled"]:
		for target: Dictionary in engine.fight_targets(op):
			var value := Combat.melee_value(engine,op, target)
			var estimate := Combat.melee_estimate(engine,op,target)
			var attack := {"kind": "fight", "target_uid": target["uid"], "_combat": value * 0.55}
			attack.merge(_attack_terms(engine, op, target, estimate["damage"], prior_attacks,estimate["pool"]))
			choices.append(attack)
	var guard := Combat.guard_action(engine, op)
	if not guard.is_empty():
		guard["_combat"] = 1.5
		choices.append(guard)
	elif available["guard"]["enabled"] and not shot.is_empty() and context["enemy_ready"] > 0:
		choices.append({"kind": "guard", "weapon_id": shot["weapon"]["id"],
			"ammo": shot["weapon"].get("special_ammo", ""), "_combat": minf(1.25, shot["_combat"] * 0.45)})
	_append_specials(engine, op, choices)
	choices.append_array(_smoke_actions(engine, op, context))
	for kind: String in KTEngine.TERRAIN_ACTIONS:
		var terrain: Dictionary = available.get(kind, {})
		if terrain.get("enabled", false):
			for target: String in terrain["targets"]:
				var step := {"kind":kind,"target":target}
				if kind == "operate_hatch" and engine.state["map"]["passage_features"][target]["open"]:
					step["close"] = true
				choices.append(step)
	for kind: String in MOVE_KINDS:
		if not available[kind]["enabled"] or (op.get("guard_active", false) and op["actions_taken"].has("guard")):
			continue
		choices.append_array(_routes(engine, op, kind, goal, available[kind]["cost"], context["routes"]))
	return choices


static func _append_specials(engine: KTEngine, op: Dictionary, choices: Array[Dictionary]) -> void:
	var tactical := KTAI.preferred_special_action(engine, op)
	if not tactical.is_empty() and not choices.has(tactical):
		tactical["_combat"] = {"pm_flail": 2.3, "pm_vitality": 1.65}.get(tactical.get("ability_id", ""), 0.85)
		choices.append(tactical)
	if op["team_id"] == "IMP-DW" and KTAI._want_auspex_tracking(engine, op):
		choices.append({"kind": "firefight_ploy", "id": "auspex_tracking", "_combat": 0.75})


static func _smoke_actions(engine: KTEngine, actor: Dictionary, context: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if int(actor["ap_left"]) < 1 or actor["actions_taken"].has("eq_smoke") \
			or (engine.grenades_left(actor["side"], "smoke") == 0 and not engine._kasrkin_grenade_available(actor, "smoke")) \
			or not KTGeometry.is_in_enemy_control_range(actor, actor["pos"], engine.state).is_empty():
		return result
	if not engine.state["operatives"].any(func(enemy):
			return enemy["side"] != actor["side"] and engine._on_board(enemy) and enemy["weapons"].any(
					func(weapon): return weapon["kind"] == "ranged")):
		return result
	var best_ally := {}
	var cache: Dictionary = context["fixed_risk"]
	for ally: Dictionary in engine.state["operatives"]:
		if ally["side"] != actor["side"] or not engine._on_board(ally) \
				or not engine.validate_smoke_pos(actor, ally["pos"])["ok"] \
				or KTGeometry.in_smoke(ally["pos"], ally["base_radius"], engine.state):
			continue
		var incoming := _response(engine, ally, cache, false, false)
		if ally["uid"] == actor["uid"]:
			# Keep the self-protection candidate for the moving reply search too.
			result.append({"kind": "smoke", "pos": actor["pos"], "protected_uid": actor["uid"], "_combat": -_smoke_cost(engine)})
		elif _shooting_pressure(incoming) > 0.3:
			var board := engine.copy_for_ai_estimate()
			if not board.use_smoke_grenade(actor["uid"], ally["pos"])["ok"]:
				continue
			var protected := _response(board, board.get_op(ally["uid"]), cache, false, false)
			var saved := _shooting_pressure(incoming) - _shooting_pressure(protected)
			var benefit := minf(2.5, saved * (0.55 if ally.get("dominate_tokens", 0) > 0 else 0.36)) - _smoke_cost(engine)
			if benefit > float(best_ally.get("_combat", 0.0)):
				best_ally = {"kind": "smoke", "pos": ally["pos"], "protected_uid": ally["uid"], "_combat": benefit}
	if not best_ally.is_empty():
		result.append(best_ally)
	return result


static func _smoke_cost(engine: KTEngine) -> float:
	return 0.75 if int(engine.state["tp"]) <= 2 else 0.45


static func _shooting_pressure(response: Dictionary) -> float:
	var guard := 0.0
	var next := 0.0
	for reply: Dictionary in response.get("details", []):
		if str(reply["kind"]).ends_with("fight"):
			continue
		if reply["window"] == "guard":
			guard += float(reply["pressure"])
		else:
			next = maxf(next, float(reply["pressure"]))
	return guard + next


static func _routes(engine: KTEngine, op: Dictionary, kind: String, goal: Dictionary, ap_cost: int,
		cache: Dictionary) -> Array[Dictionary]:
	var origin: Vector2 = op["pos"]
	var anchors: Array[Vector2] = [goal.get("pos", origin)]
	for gate_id: String in goal.get("links",{}):
		var gate: Dictionary = engine.state["map"]["passage_features"][gate_id]
		if not gate["open"]:
			var center: Vector2 = gate["blocker"]["rect"].get_center()
			if origin.distance_to(center) <= 8.0:
				anchors.append(center.move_toward(origin,1.3))
	if goal.has("approach"):
		anchors.append(goal["approach"])
	var mission_anchors := Forecast.enemy_mission_anchors(engine, op["side"])
	if engine.tac_op_of(op["side"]) == "plant_banner" and not engine._tac_side(op["side"]).get("banner_used", false):
		var foe := "B" if op["side"] == "A" else "A"
		var legal := KTGeometry.territory_rect(foe, engine.state["map"]).grow(-KTEngine.MINE_RADIUS - 0.04)
		mission_anchors.append(origin.clamp(legal.position, legal.end))
	anchors.append_array(mission_anchors)
	for alternative: Dictionary in goal.get("alternatives", []):
		anchors.append(alternative.get("approach", alternative["pos"]))
	for objective: Dictionary in engine.state["map"]["objectives"]:
		anchors.append(objective["pos"])
	var enemies: Array[Dictionary] = []
	for enemy: Dictionary in engine.state["operatives"]:
		if engine._on_board(enemy) and enemy["side"] != op["side"]:
			enemies.append(enemy)
			if kind == "charge":
				anchors.append(enemy["pos"])
	if goal.get("rescue",false) and kind != "charge":
		var zone: Rect2 = engine.state["map"]["drop_zone_"+str(op["side"]).to_lower()]
		anchors.append(origin.clamp(zone.position,zone.end))
		for enemy in enemies:
			if enemy["ready"]:
				anchors.append((origin + (enemy["pos"] as Vector2).direction_to(origin)*engine.get_effective_move_inches(op,kind)).clamp(Vector2.ZERO,Vector2(engine.state["map"]["width"],engine.state["map"]["height"])))
	var fine: bool = op["actions_taken"].is_empty() and engine.state["map"]["terrains"].size() < 80
	var graph := MapAnalysis.graph(engine, cache)
	var field := MapAnalysis.paths(engine, op, graph, goal) if graph != null else {}
	var staging: Array[Vector2] = []
	var limit := engine.get_effective_move_inches(op, kind)
	if graph != null and kind != "charge":
		staging = MapAnalysis.anchors(graph, field, origin, limit, goal)
	var route_key := [_board_geometry(engine, op), op["uid"], origin, kind, limit, anchors, fine, staging]
	if not cache.has(route_key):
		cache[route_key] = Routes.routes(engine, op, kind, anchors, fine, staging)
	var routes: Array[Dictionary] = cache[route_key]
	var candidates: Array[Dictionary] = []
	var features: Dictionary = engine.state["map"].get("passage_features", {})
	for route: Dictionary in routes:
		var pos: Vector2 = route["landing"]
		var advanced := _goal_progress(goal, origin, pos)
		if graph != null:
			advanced = MapAnalysis.progress(graph, field, goal, origin, pos, advanced)
		var shelter := _shelter(engine, op, pos)
		var contact := 0.0
		if kind == "charge":
			for enemy: Dictionary in enemies:
				var edge := pos.distance_to(enemy["pos"]) - float(op["base_radius"]) - float(enemy["base_radius"])
				if edge <= 1.0:
					contact = maxf(contact, Combat.melee_value(engine,op, enemy) * 0.5)
		var entry := {"kind": "move", "move_type": kind, "waypoints": route["waypoints"], "teleport": route["teleport"],
			"_rank": advanced * 0.50 + contact + shelter - float(route["cost"]) * 0.09 + 0.55 * int(staging.has(pos)),
			"_advance": advanced,
			"_shelter": shelter, "_gate": "", "_crosses": int(route["passage_cost"]) > 0}
		if int(op["ap_left"]) > ap_cost:
			for id: String in features:
				var gate: Dictionary = features[id]
				if gate["open"] and gate["kind"] != "hatch":
					continue
				var rect: Rect2 = gate["blocker"]["rect"]
				if gate["open"] and KTGeometry.circle_intersects_rect(pos, op["base_radius"], rect):
					continue
				if KTGeometry.point_to_rect_distance(pos, rect) <= float(op["base_radius"]) + 1.0 \
						and KTGeometry.point_to_rect_distance(origin, rect) > float(op["base_radius"]) + 1.0:
					var assigned: String = goal.get("passage_id", "")
					if entry["_gate"].is_empty() or id == assigned:
						entry["_gate"] = id
					if assigned.is_empty() or id == assigned:
						break
		candidates.append(entry)
	candidates.sort_custom(func(a, b): return a["_rank"] > b["_rank"])
	var selected: Array[Dictionary] = []
	var bins := {}
	var routes_by_gate := {}
	var routes_by_role := {}
	var mission_routes := {}
	var safe := {}
	var forward := {}
	var prepared := {}
	var best_progress := 0.15
	var crossing := {}
	var leaves := {}
	var extra := _extra_holder(engine, op, origin)
	for candidate: Dictionary in candidates:
		var pos: Vector2 = candidate["waypoints"][-1]
		var key := pos.snapped(Vector2(1.4, 1.4))
		if not bins.has(key) and selected.size() < 3:
			bins[key] = true
			selected.append(candidate)
		var gate: String = candidate["_gate"]
		if not gate.is_empty() and not routes_by_gate.has(gate):
			routes_by_gate[gate] = candidate
		for alternative: Dictionary in goal.get("alternatives", []):
			var anchor: Vector2 = alternative.get("approach", alternative["pos"])
			if not routes_by_role.has(anchor) or pos.distance_to(anchor) < (routes_by_role[anchor]["waypoints"][-1] as Vector2).distance_to(anchor):
				routes_by_role[anchor] = candidate
		for anchor: Vector2 in mission_anchors:
			if not mission_routes.has(anchor) or pos.distance_to(anchor) < (mission_routes[anchor]["waypoints"][-1] as Vector2).distance_to(anchor):
				mission_routes[anchor] = candidate
		if safe.is_empty() or candidate["_shelter"] > safe["_shelter"] + 0.01:
			safe = candidate
		if prepared.is_empty() and staging.has(pos):
			prepared = candidate
		var progress: float = candidate["_advance"]
		if progress > best_progress:
			best_progress = progress
			forward = candidate
		if crossing.is_empty() and candidate["_crosses"]:
			crossing = candidate
		if extra and leaves.is_empty():
			var projected := op.duplicate()
			projected["pos"] = pos
			if not _extra_holder(engine, projected, origin):
				leaves = candidate
	if goal.get("rescue",false) and kind != "charge":
		# Keep an escape through cover even if it loses progress toward the objective.
		var escape := {}
		var safest := -INF
		for route: Dictionary in candidates:
			var landing: Vector2 = route["waypoints"][-1]
			var value := float(route["_shelter"])
			for enemy in enemies:
				if not enemy["ready"]:
					continue
				var q: Vector2 = enemy["pos"]
				var walls: Array = engine.state["map"]["terrains"]
				value += 0.28*clampf(q.distance_to(landing)-q.distance_to(origin),-7,7)
				if not KTGeometry.has_visibility(q,enemy["base_radius"],KTGeometry.elevation_at(q,walls),landing,op["base_radius"],KTGeometry.elevation_at(landing,walls),walls):
					value += 1.8
			if value > safest:
				safest = value
				escape = route
		if not escape.is_empty() and not selected.has(escape):
			selected.append(escape)
	var assigned_gate: Dictionary = routes_by_gate.get(goal.get("passage_id", ""), {})
	for alternative: Dictionary in [safe, forward, prepared, crossing, leaves, assigned_gate] + routes_by_gate.values().slice(0, 2) + routes_by_role.values().slice(0, 2):
		if not alternative.is_empty() and not selected.has(alternative):
			selected.append(alternative)
	for mission_route: Dictionary in mission_routes.values().slice(0, 2):
		if not selected.has(mission_route):
			selected.append(mission_route)
	for candidate: Dictionary in selected:
		for tag: String in ["_rank", "_shelter", "_gate", "_crosses", "_advance"]:
			candidate.erase(tag)
	return selected


static func _goal_progress(goal: Dictionary, origin: Vector2, pos: Vector2) -> float:
	var point: Vector2 = goal.get("pos", origin)
	var progress := origin.distance_to(point) - pos.distance_to(point)
	for secondary: Dictionary in goal.get("alternatives", []):
		var anchor: Vector2 = secondary.get("approach", secondary["pos"])
		var gain := origin.distance_to(anchor) - pos.distance_to(anchor)
		if gain > 0.0:
			progress = maxf(progress, gain * 0.72)
	return progress


static func _board_geometry(engine: KTEngine, op: Dictionary) -> int:
	var actors: Array = []
	for other: Dictionary in engine.state["operatives"]:
		if other["uid"] != op["uid"] and engine._on_board(other):
			actors.append([other["uid"], other["pos"], other["base_radius"]])
	var map: Dictionary = engine.state["map"]
	return hash([map["terrains"], map.get("open_passages", []), actors])


static func _shelter(engine: KTEngine, op: Dictionary, pos: Vector2) -> float:
	var closest := 1.2 + float(op["base_radius"])
	var value := 0.0
	for terrain: Dictionary in engine.state["map"]["terrains"]:
		var kind: String = terrain["kind"]
		# Only nearby physical cover matters here. Open passages no longer have a blocker.
		if kind != "light" and kind not in KTGeometry.HEAVY_TERRAIN_KINDS:
			continue
		if terrain.get("exposed", false):
			continue
		var distance := KTGeometry.point_to_rect_distance(pos, terrain["rect"])
		if distance < closest:
			value = maxf(value, (closest - distance) * (0.9 if kind == "light" else 1.25))
	return value


static func _apply(engine: KTEngine, op: Dictionary, action: Dictionary) -> bool:
	match action["kind"]:
		"move", "operate_hatch", "breach", "breach_fast", "breach_charge":
			var outcome := AI._estimate_movement_step(engine, op, action)
			return outcome["ok"] or outcome.get("pending", false)
		"secure":
			var secure: Dictionary = engine.get_available_actions(op)["secure"]
			return secure["enabled"] and action["objective_id"] == secure["obj_id"] and engine.execute_secure_objective(op["uid"],action.get("destination",""))["ok"]
		"shoot":
			if not engine.get_available_actions(op)["shoot"]["enabled"] \
					or not engine.get_usable_ranged_weapons(op).any(func(w): return w["id"] == action["weapon"]["id"]):
				return false
			return not Combat.commit_shot(engine, op, engine.get_op(action["target_uid"]), action).is_empty()
		"fight":
			return engine.get_available_actions(op)["fight"]["enabled"] \
				and engine.fight_targets(op).any(func(e): return e["uid"] == action["target_uid"]) \
				and engine.commit_melee_action_cost(op)
		"guard":
			return engine.execute_guard(op["uid"], action["weapon_id"], action.get("ammo", ""))["ok"]
		"smoke":
			return engine.use_smoke_grenade(op["uid"], action["pos"])["ok"]
		"unique":
			return engine.execute_unique_action(op["uid"], action["ability_id"])["ok"]
		"target_action":
			return engine.execute_target_action(op["uid"], action["ability_id"], action["target_uid"])["ok"]
		"firefight_ploy":
			return engine.use_firefight_ploy(op["side"], action["id"], op["uid"])["ok"]
	return false


static func _score_view(engine: KTEngine, op: Dictionary) -> float:
	var side: String = op["side"]
	var tp: int = engine.state["tp"]
	var margin := _key_margin(engine,op) if tp >= 2 else 0.0
	var scored := engine.op_vp(side, "tac")
	var tac: String = engine.tac_op_of(side)
	var projected := scored
	if tp >= 2 and scored < 6 and tac not in ["", "dominate", "rout", "confirm_kill"]:
		var settlement := engine.copy_for_ai_estimate()
		settlement._score_tac_op_end_of_tp()
		projected = settlement.op_vp(side, "tac")
	var own_tac := projected + ceili(projected / 2.0) if engine.state["sides"][side]["primary_op"] == "tac" else projected
	# Enemy primary remains private. Only revealed Tac Ops contribute enemy mission denial.
	var denial := Forecast.enemy_mission_vp(engine, side)
	return margin + float(own_tac) - denial


static func _shot_utility(target: Dictionary, shot: Dictionary, weight: float, prior_attacks: Dictionary) -> float:
	var prior: Dictionary = prior_attacks.get(target["uid"],{0:1.0})
	var useful_damage := 0.0
	for dealt: int in prior:
		useful_damage += float(prior[dealt])*Damage.mean(shot["pool"],maxf(0.0,float(target["wounds_cur"])-dealt))
	var readiness := 0.45 if target["ready"] else 0.0
	return useful_damage * (weight + readiness / maxf(1.0, float(target["wounds_cur"])))


static func _elimination_probability(target: Dictionary, damage: float) -> float:
	return Damage.kill(Damage.damage_pool({"damage":damage}),target["wounds_cur"])


static func _attack_terms(engine: KTEngine, op: Dictionary, target: Dictionary, damage: float,
		prior_attacks: Dictionary, pool: Dictionary) -> Dictionary:
	var prior: Dictionary = prior_attacks.get(target["uid"],{0:1.0})
	var combined := Damage.combine(prior,pool)
	var chance := maxf(0.0,Damage.kill(combined,target["wounds_cur"])-Damage.kill(prior,target["wounds_cur"]))
	# Provisional only, replaced by the joint exchange once responses are known.
	return {"_cumulative":combined,"_damage": damage, "_vp": chance * _shot_kill_reward(engine, op, target),
		"_elimination": chance * (Exchange.force(engine,target) + 6.0 * _kill_reward(engine,op,target))}


static func _shot_kill_reward(engine: KTEngine, op: Dictionary, target: Dictionary) -> float:
	return Forecast.enemy_mission_loss_on_kill(engine, op["side"], target)


static func _kill_reward(engine: KTEngine, op: Dictionary, target: Dictionary) -> float:
	var side: String = op["side"]
	var progress := engine.get_kill_score_progress(side)
	var grade := KTEngine.kill_op_grade(int(progress["kills"]) + 1, progress["starting_count"])
	var bump := grade - int(progress["grade"])
	if int(engine.state["tp"]) == 4:
		var enemy_grade: int = engine.get_kill_score_progress(target["side"])["grade"]
		bump += int(grade > enemy_grade) - int(int(progress["grade"]) > enemy_grade)
	return float(Deathwatch._potential_vp(engine, side, "kill", bump))


static func _category(steps: Array) -> String:
	var kinds := steps.map(func(step): return step["kind"])
	if "breach" in kinds or "operate_hatch" in kinds or "breach_charge" in kinds:
		return "passage"
	if "secure" in kinds or kinds.any(func(kind): return kind in ["unique", "target_action"]):
		return "objective"
	if "fight" in kinds or "shoot" in kinds:
		return "combat"
	if "guard" in kinds:
		return "guard"
	if "smoke" in kinds:
		return "smoke"
	return "move"


static func _plan(engine: KTEngine, op: Dictionary, goal: Dictionary, category: String, steps: Array,
		vp: float, combat: float, conditional: bool) -> Dictionary:
	return {"uid": op["uid"], "order": op["order"], "goal": goal.get("id", ""), "category": category,
		"steps": steps, "landing": op["pos"], "ap_left": op["ap_left"], "vp": vp, "conditional": conditional,
		"_combat": combat, "_board": engine, "_goal": goal, "score": 0.0, "risk": 0.0, "risk_details": [], "coverage": {}}


static func _rank(engine: KTEngine, op: Dictionary, plan: Dictionary, goal: Dictionary, origin: Vector2, context: Dictionary) -> float:
	var pos: Vector2 = op["pos"]
	plan["_extra_holder"] = _extra_holder(engine, op, origin)
	var progress := clampf(_goal_progress(goal, origin, pos), -5.0, 6.0)
	var staging: float = [0.0, 0.48, 0.32, 0.24, 0.0][context["tp"]]
	var response := _response(engine, op, context["fixed_risk"], false, not plan["steps"].is_empty())
	response = Response.after_first_shot(engine,op,response,plan["steps"])
	_apply_response(plan, response)
	var movement_value := progress * staging
	var graph := MapAnalysis.graph(engine, context["routes"])
	if graph != null:
		var field := MapAnalysis.paths(engine, op, graph, goal)
		var gain := MapAnalysis.progress(graph, field, goal, origin, pos, progress)
		var info := MapAnalysis.evaluate(engine, op, graph, goal, context["routes"], response).duplicate()
		info["progress"] = snappedf(gain, 0.01)
		plan["map_analysis"] = info
		movement_value = clampf(gain, -5.0, 6.0) * staging + float(info["value"])
	if int(context["tp"]) == 1 and not goal.get("id", "").is_empty() and not goal.has("passage_id") \
			and engine._op_contests_objective(op, goal) and not origin.is_equal_approx(pos):
		movement_value -= 0.8
	if goal.get("committed",false) and context["tp"] < 4:
		var advance := float(plan.get("map_analysis",{}).get("progress",progress))
		movement_value += clampf(advance,-1.0,2.0)*0.2
	if goal.get("rescue",false):
		# Risk is priced in the landing score and time pressure in activation order.
		# Keep the mission gradient even for escapes, including the final turn.
		var advance := float(plan.get("map_analysis",{}).get("progress",progress))
		movement_value += clampf(advance,-5.0,0.0)*maxf(0.0,0.45-staging)
		movement_value += 0.35*int(op["order"] == "conceal")
		plan["rescue_progress"] = advance
		plan["rescue"] = true
	for step: Dictionary in plan["steps"]:
		var id: String = step.get("target","") if step["kind"] == "operate_hatch" else ""
		if goal.get("links",{}).has(id):
			var gain := MapAnalysis.link_benefit(engine,op,id)
			var effect := -gain if step.get("close",false) else gain
			movement_value += effect
			plan["link"] = {"id":id,"points":goal["links"][id],"value":effect}
	var attacks: bool = plan["steps"].any(func(step): return step["kind"] in ["fight","shoot"] or step.get("move_type","") == "charge")
	if goal.has("rally") and not attacks and not goal.get("rescue",false):
		movement_value += 0.5*clampf(origin.distance_to(goal["rally"])-pos.distance_to(goal["rally"]),-1,5)
	if attacks:
		# Actual loss of control is priced by the objective forecast.
		movement_value = maxf(-0.4,movement_value)
	var cover := _shelter(engine, op, pos) * 0.21
	var terms := {"vp": float(plan["vp"]) * 6.0, "combat": float(plan["_combat"]),
		"position": movement_value + cover, "elimination": float(plan.get("_elimination", 0.0)),
		"risk": -float(plan["risk"]) * _risk_weight(op, context), "actions": 0.0}
	plan["score_components"] = terms
	return float(terms["vp"] + terms["combat"] + terms["position"] + terms["risk"] + terms["elimination"])


static func _extra_holder(engine: KTEngine, op: Dictionary, origin: Vector2) -> bool:
	var side: String = op["side"]
	if op["team_id"] != "IMP-DW":
		return false
	var rival_apl := "apl_b" if side == "A" else "apl_a"
	var previous := op.duplicate()
	previous["pos"] = origin
	var own_apl := engine._op_apl(op, true)
	for goal: Dictionary in engine.state["map"]["objectives"]:
		var status: Dictionary = engine.state["objectives_state"][goal["id"]]
		if status["controlled_by"] != side or not engine._op_contests_objective(op, goal):
			continue
		for ally: Dictionary in engine.state["operatives"]:
			if ally["side"] != side or ally["uid"] == op["uid"] or not engine._on_board(ally) \
					or not engine._op_contests_objective(ally, goal):
				continue
			var ally_apl := engine._op_apl(ally, true)
			if ally_apl <= int(status[rival_apl]):
				continue
			if not engine._op_contests_objective(previous, goal) or own_apl <= int(status[rival_apl]):
				return true
			# Keep the operative already finished first, then the one who contributes more APL.
			var ally_rank := int(not ally["ready"]) * 10 + ally_apl
			var own_rank := int(not op["ready"]) * 10 + own_apl
			if ally_rank > own_rank or (ally_rank == own_rank and str(ally["uid"]) < str(op["uid"])):
				return true
	return false


static func _risk_weight(op: Dictionary, context: Dictionary) -> float:
	var weight := 0.58 + 2.0 / maxf(3.0, op["wounds_cur"])
	if int(context["tp"]) == 1:
		weight *= 1.35
	elif int(context["tp"]) >= 3 and context["behind"]:
		weight *= 0.7 if int(context["forecast_gap"]) >= 3 else 0.9
	if context["priority"] == "protect":
		weight *= 1.12
	return weight


static func _apply_response(plan: Dictionary, response: Dictionary) -> void:
	plan["risk"] = response["risk"]
	plan["vox_options"] = response.get("vox_options",[])
	plan["risk_components"] = {"vox":response.get("vox_risk",0.0),"gate":response.get("gate_risk",0.0),"guard": response["guard_risk"], "next": response["next_risk"], "later": response["later_risk"]}
	plan["risk_details"] = response["details"]
	plan["coverage"] = response["coverage"]


static func _response(engine: KTEngine, op: Dictionary, cache: Dictionary, deep: bool, triggers_guard: bool) -> Dictionary:
	var others: Array = []
	for actor: Dictionary in engine.state["operatives"]:
		if actor["uid"] != op["uid"]:
			others.append(actor)
	var key := [op["uid"], op["pos"], op["order"], op["wounds_cur"], op.get("poisoned", false),
		hash(others), hash(engine.state["sides"]), hash(engine.state["map"]), hash(engine.state.get("eq_markers", [])),
		engine.state["active_op_uid"], engine.state["active_is_counteract"], hash(engine.state.get("markers", [])), triggers_guard]
	if not cache.has(key):
		cache[key] = Response.estimate(engine, op, deep, triggers_guard)
	return cache[key]


static func _sort(plans: Array[Dictionary]) -> void:
	plans.sort_custom(func(a, b):
		if a.get("_extra_holder", false) != b.get("_extra_holder", false):
			return not a.get("_extra_holder", false)
		if not is_equal_approx(a["score"], b["score"]):
			return a["score"] > b["score"]
		# A late recapture prediction can erase the VP difference. Prefer
		# actually securing over skipping the mission on an otherwise equal line.
		var secured_a: bool = a["steps"].any(func(step): return step["kind"] == "secure")
		var secured_b: bool = b["steps"].any(func(step): return step["kind"] == "secure")
		if secured_a != secured_b:
			return secured_a
		if a.get("ap_left",0) != b.get("ap_left",0):
			return a.get("ap_left",0) > b.get("ap_left",0)
		return a["steps"].size() < b["steps"].size())


static func _beam(plans: Array[Dictionary]) -> Array[Dictionary]:
	var best: Array[Dictionary] = []
	var seen := {}
	# Keep an otherwise low-scoring move that creates a shot, and a shot
	# with AP left so a retreat or a second attack can still be explored.
	var firing := {}
	var shot := {}
	for plan in plans:
		if int(plan["ap_left"]) <= 0:
			continue
		var last: Dictionary = plan["steps"][-1]
		if last["kind"] == "shoot" and shot.is_empty():
			shot = plan
		if last["kind"] == "move" and plan["order"] == "engage" and firing.is_empty():
			var board: KTEngine = plan["_board"]
			var actor := board.get_op(plan["uid"])
			if not Combat.best_shot(board,actor).is_empty():
				firing = plan
		if not firing.is_empty() and not shot.is_empty():
			break
	for plan in plans:
		if plan["steps"][-1].get("_servo",false) and plan["ap_left"] > 0:
			best.append(plan)
			break
	# Reserve one approach so a move followed by closing a hatch survives pruning.
	for plan in plans:
		if plan.get("_can_close", false):
			best.append(plan)
			break
	# Opening terrain can score nothing until the next move. Keep that intermediate state.
	for plan: Dictionary in plans:
		if plan["steps"][-1]["kind"] in KTEngine.TERRAIN_ACTIONS and int(plan["ap_left"]) > 0:
			best.append(plan)
			break
	for plan: Dictionary in plans:
		var last: Dictionary = plan["steps"][-1]
		if last.get("move_type") == "charge" and int(plan["ap_left"]) > 0 \
				and not best.has(plan):
			best.append(plan)
			break
	for option: Dictionary in [firing,shot]:
		if not option.is_empty() and not best.has(option):
			best.append(option)
	for plan: Dictionary in plans:
		if best.size() >= BEAM_WIDTH:
			break
		if best.has(plan):
			continue
		var last: Dictionary = plan["steps"][-1]
		var key := [last["kind"], last.get("move_type", ""), last.get("target", ""),
			(plan["landing"] as Vector2).snapped(Vector2(1.1, 1.1)), plan["ap_left"]]
		if seen.has(key):
			continue
		seen[key] = true
		best.append(plan)
		if best.size() >= BEAM_WIDTH:
			break
	return best


static func _representatives(plans: Array[Dictionary]) -> Array[Dictionary]:
	_sort(plans)
	var best: Array[Dictionary] = []
	var groups := {}
	var landings := {}
	for plan: Dictionary in plans:
		var category: String = _reserve_category(plan)
		var cell := (plan["landing"] as Vector2).snapped(Vector2(0.6, 0.6))
		var targets := PackedStringArray()
		for step: Dictionary in plan["steps"]:
			if step["kind"] in ["shoot","fight"]:
				targets.append(step["target_uid"])
		var key := [category, cell, targets]
		if landings.has(key):
			continue
		# Keep a distinct nearby shelter/hold choice for every operative and stance.
		var count := int(groups.get(category, 0))
		if count < (3 if not targets.is_empty() else (2 if category in ["move", "objective", "passage"] else 1)):
			groups[category] = count + 1
			landings[key] = true
			best.append(plan)
	return best


# A previous plan can break a close tie only if the new legal chain actually
# changes the assigned objective. Never replay cached paths after an enemy turn.
static func _rank_coordination(engine: KTEngine, plans: Array, coordination: Dictionary) -> void:
	if coordination.get("tp", -1) != engine.state["tp"]:
		return
	var side: String = engine.state["turn_side"]
	if coordination.get("side") != side:
		return
	for task: Dictionary in coordination.get("team", []):
		var uid: String = task["uid"]
		var op := engine.get_op(uid)
		if op.is_empty() or not op["ready"] or not engine._on_board(op):
			continue
		var id: String = task["goal"]
		var before: Dictionary = engine.state["objectives_state"].get(id, {})
		if before.is_empty() or (before["controlled_by"] == side and before["secured_by"] == side):
			continue
		var viable := false
		for plan: Dictionary in plans:
			if plan["uid"] != uid or plan["conditional"] or float(plan["vp"]) <= 0.0:
				continue
			var after: Dictionary = plan["_board"].state["objectives_state"][id]
			if (after["secured_by"] == side and before["secured_by"] != side) or (after["controlled_by"] == side and before["controlled_by"] != side):
				_add_score(plan, "coordination", 0.75)
				plan["coordination"] = {"from": coordination["from"], "goal": id}
				viable = true
		if viable:
			break


static func _rank_landing_conflicts(engine: KTEngine, plans: Array) -> void:
	var by_operative := {}
	for plan: Dictionary in plans:
		var actor := engine.get_op(plan["uid"])
		if not actor["ready"] or plan["conditional"] or plan.get("_extra_holder", false) or plan["steps"].is_empty():
			continue
		var progress := _goal_progress(plan.get("_goal", {}), actor["pos"], plan["landing"])
		var value := maxf(minf(4.0, float(plan["score"])), maxf(0.0, progress) * 0.28)
		if progress <= 0.3 or value <= 0.3:
			continue
		if not by_operative.has(actor["uid"]):
			by_operative[actor["uid"]] = []
		by_operative[actor["uid"]].append({"pos": plan["landing"], "value": value})
	for plan: Dictionary in plans:
		if plan["conditional"] or not plan.has("score_components"):
			continue
		var actor := engine.get_op(plan["uid"])
		var landing: Vector2 = plan["landing"]
		if landing.distance_to(actor["pos"]) < 0.1:
			continue
		var cost := 0.0
		var blocked := ""
		for uid: String in by_operative:
			if uid == actor["uid"]:
				continue
			var ally := engine.get_op(uid)
			var clearance := float(actor["base_radius"]) + float(ally["base_radius"])
			var best := 0.0
			var unblocked := 0.0
			for move: Dictionary in by_operative[uid]:
				best = maxf(best, move["value"])
				if landing.distance_to(move["pos"]) >= clearance:
					unblocked = maxf(unblocked, move["value"])
			var lost := (best - unblocked) * 0.75
			if lost > cost:
				cost = lost
				blocked = uid
		if cost > 0.05:
			_add_score(plan, "friendly_landing", -cost)
			plan["friendly_landing"] = {"uid": blocked, "cost": cost}


static func _reserve_category(plan: Dictionary) -> String:
	var steps: Array = plan["steps"]
	if steps.any(func(step): return step.get("_servo",false)):
		if steps.any(func(step): return step["kind"] == "smoke"):
			return "servo_smoke"
		if steps[-1].get("_servo",false):
			return "servo_secure"
	if steps.size() == 1 and steps[0]["kind"] == "secure":
		return "secure"
	if steps.any(func(step): return step["kind"] == "shoot") and steps[-1]["kind"] == "move":
		return "shoot_escape"
	if steps.any(func(step): return step.get("close", false)):
		return "close"
	if not steps.is_empty() and steps[-1]["kind"] == "fight":
		return "fight_with_ap" if int(plan["ap_left"]) > 0 else "fight"
	if not steps.is_empty() and steps[-1]["kind"] in KTEngine.TERRAIN_ACTIONS:
		return "open_from_here" if steps.size() == 1 else "open_after_move"
	if steps.any(func(step): return step["kind"] == "smoke"):
		return "smoke"
	return plan["category"]


static func _shortlist(plans: Array[Dictionary], context: Dictionary, activation := false) -> Array[Dictionary]:
	_sort(plans)
	var permitted := plans.filter(func(p): return not p.get("_extra_holder", false) \
		and (not p["conditional"] or p.get("projected_interrupt", false)))
	if not permitted.is_empty():
		plans.assign(permitted)
	var shortlist: Array[Dictionary] = []
	var seen := {}
	if activation:
		# Category reservations cannot crowd an entire teammate out of deep search.
		var represented := {}
		for plan in plans:
			if not represented.has(plan["uid"]) and (not plan["conditional"] or plan.get("projected_interrupt",false)):
				represented[plan["uid"]] = true
				shortlist.append(plan)
		for plan in plans:
			if plan.get("hide",false) and not plan["conditional"] and not seen.has("hide"+str(plan["uid"])):
				shortlist.append(plan)
				seen["hide"+str(plan["uid"])] = true
			elif plan.get("escape_route",false) and not plan["conditional"]:
				shortlist.append(plan)
		for plan in plans:
			if plan.get("rescue",false) and not plan["conditional"] and plan["order"] == "conceal" and not seen.has(plan["uid"]) and plan["steps"].any(func(step): return step["kind"] in ["move","smoke","operate_hatch"]):
				shortlist.append(plan)
				seen[plan["uid"]] = true
	for candidate in plans:
		if candidate.get("projected_interrupt",false) and candidate["steps"].size() == 1:
			if not shortlist.has(candidate):
				shortlist.append(candidate)
			break
	# Reserve distinct victims, an attack with an exit and an explicit stop
	# for comparison when deciding whether to spend the remaining AP.
	var victims := {}
	for plan in plans:
		if plan["conditional"]:
			continue
		var category := _reserve_category(plan)
		if category in ["shoot_escape","secure","servo_secure","servo_smoke"] or (not activation and category == "hold"):
			if not seen.has(category):
				shortlist.append(plan)
				seen[category] = true
		for step: Dictionary in plan["steps"]:
			if step["kind"] in ["fight","shoot"] and victims.size() < 3 and not victims.has(step["target_uid"]):
				victims[step["target_uid"]] = true
				shortlist.append(plan)
		if not activation and plan.get("escape_route",false):
			shortlist.append(plan)
	var midgame := activation and int(context["tp"]) >= 2
	for plan in plans:
		if not plan["conditional"] and _reserve_category(plan) == "close":
			shortlist.append(plan)
			seen["close"] = true
			break
	if int(context["tp"]) < 4:
		for plan: Dictionary in plans:
			var reserve := _reserve_category(plan)
			if not plan["conditional"] and (reserve.begins_with("open_") or (midgame and reserve == "hold")) \
					and not seen.has(reserve):
				shortlist.append(plan)
				seen[reserve] = true
	for plan: Dictionary in plans:
		if not plan["conditional"] and _reserve_category(plan) == "fight_with_ap":
			shortlist.append(plan)
			seen["fight_with_ap"] = true
			break
	for plan: Dictionary in plans:
		if not plan["conditional"] and _reserve_category(plan) == "fight":
			shortlist.append(plan)
			seen["fight"] = true
			break
	for plan: Dictionary in plans:
		if not plan["conditional"] and _reserve_category(plan) == "smoke":
			shortlist.append(plan)
			seen["smoke"] = true
			break
	for plan: Dictionary in plans:
		if shortlist.size() >= REPLY_BUDGET:
			break
		if plan["conditional"] and not plan.get("projected_interrupt", false):
			continue
		if not seen.has(plan["uid"]):
			seen[plan["uid"]] = true
			if not shortlist.has(plan):
				shortlist.append(plan)
	# Add the best safe hold and competing tactical categories before filling the search budget.
	for plan: Dictionary in plans:
		if shortlist.size() >= REPLY_BUDGET:
			break
		var category := _reserve_category(plan)
		if (not plan["conditional"] or plan.get("projected_interrupt", false)) and not shortlist.has(plan) and not seen.has(category):
			seen[category] = true
			shortlist.append(plan)
	for plan: Dictionary in plans:
		if shortlist.size() >= REPLY_BUDGET:
			break
		if (not plan["conditional"] or plan.get("projected_interrupt", false)) and not shortlist.has(plan):
			shortlist.append(plan)
	var unique: Array[Dictionary] = []
	for candidate in shortlist:
		if not unique.has(candidate):
			unique.append(candidate)
	shortlist = unique
	for plan: Dictionary in shortlist:
		var board: KTEngine = plan["_board"]
		var op := board.get_op(plan["uid"])
		var response := _response(board, op, context["response_risk"], true, not plan["steps"].is_empty())
		response = Response.after_first_shot(board,op,response,plan["steps"])
		var adjustment := (float(response["risk"]) - float(plan["risk"])) * _risk_weight(op, context)
		plan["score"] -= adjustment
		if plan.has("score_components"):
			plan["score_components"]["risk"] -= adjustment
		_apply_response(plan, response)
	shortlist.assign(shortlist.filter(func(plan): return _valuable_smoke(plan, context["response_risk"])))
	if shortlist.is_empty():
		shortlist.assign(plans.filter(func(plan): return not plan["steps"].any(func(step): return step["kind"] == "smoke")).slice(0, MODEL_OPTIONS))
	_sort(shortlist)
	_refine_melee(shortlist, context)
	_refine_shots(shortlist)
	_rank_exchanges(shortlist,context)
	_rank_opportunities(shortlist,context)
	_rank_dominate(shortlist, context)
	_describe_mission_denial(shortlist, context)
	_rank_next_turn(shortlist, context)
	_rank_team(shortlist,context)
	_sort(shortlist)
	if int(context["tp"]) >= 2:
		_rank_follow_ups(shortlist, context)
	_rank_passage_access(shortlist)
	if activation:
		_rank_delayed_attacks(shortlist, context)
		_rank_activation_urgency(shortlist,context)
		_order_activations(shortlist)
	else:
		_sort(shortlist)
	for index in range(shortlist.size()):
		var plan: Dictionary = shortlist[index]
		var board: KTEngine = plan["_board"]
		var op := board.get_op(plan["uid"])
		plan["search"] = {"generated":context.get("generated",0),"retained":plans.size(),"evaluated":shortlist.size()}
		plan["id"] = "plan-%d" % (index + 1)
		plan["label"] = "%s · %s · %s" % [op["name"], "隐匿" if plan["order"] == "conceal" else "交战",
			{"hold": "留守", "objective": "任务", "combat": "交战", "guard": "戒备", "passage": "操作门墙",
				"move": "走位", "ability": "特殊行动", "smoke": "投掷烟雾弹"}.get(plan["category"], "激活后判断")]
		if _reserve_category(plan) == "close":
			plan["label"] += " · 关门"
		if plan.get("_extra_holder", false):
			plan["forced_hold"] = true
		var public_replies: Array = plan["risk_details"].duplicate(true)
		for reply: Dictionary in public_replies:
			reply.erase("_prep")
		plan["risk_details"] = public_replies
		for private_key: String in ["_board", "_start", "_goal", "_combat", "_predicted_vp", "_extra_holder", "_attacks", "_elimination", "_melee_outcomes", "_can_close"]:
			plan.erase(private_key)
	return shortlist


# Pressure is the forecast shooting risk, not raw wounds. Only spend
# scarce smoke on a meaningful reduction, even if the actor has spare AP.
static func _worth_smoke(saved: float, prevented: float, unit: Dictionary) -> bool:
	var vulnerable: bool = unit.get("dominate_tokens",0) > 0 or unit["wounds_cur"]*2 <= unit["wounds_max"]
	return saved > (2.0 if vulnerable else 4.0) or (saved > 0.0 and prevented > 0.10)


static func _valuable_smoke(plan: Dictionary, cache: Dictionary) -> bool:
	var smoke := {}
	for step: Dictionary in plan["steps"]:
		if step["kind"] == "smoke":
			smoke = step
			break
	if smoke.is_empty():
		return true
	var board: KTEngine = plan["_board"]
	var uid: String = smoke["protected_uid"]
	var protected := board.get_op(uid)
	if not board._on_board(protected):
		return false
	var without := board.copy_for_ai_estimate()
	var marks: Array = without.state.get("eq_markers", [])
	for index in range(marks.size() - 1, -1, -1):
		if marks[index]["kind"] == "smoke" and marks[index]["side"] == protected["side"] and marks[index]["pos"] == smoke["pos"]:
			marks.remove_at(index)
			break
	var when_smoked := _response(board, protected, cache, true, true)
	var when_exposed := _response(without, without.get_op(uid), cache, true, true)
	var saved := _shooting_pressure(when_exposed) - _shooting_pressure(when_smoked)
	var hp := float(protected["wounds_cur"])
	var prevented := Damage.loss(hp,when_exposed["details"],{}) - Damage.loss(hp,when_smoked["details"],{})
	if not _worth_smoke(saved,prevented,protected):
		return false
	plan["smoke_forecast"] = {"uid": uid, "saved": saved, "order": protected["order"]}
	return true


static func _covered(board: KTEngine, op: Dictionary, replies: Array) -> bool:
	var walls: Array = board.state["map"]["terrains"]
	for ally: Dictionary in board.state["operatives"]:
		if ally["side"] != op["side"] or ally["uid"] == op["uid"] or not board._on_board(ally) or not (ally["ready"] or ally.get("guard_active",false)):
			continue
		for reply: Dictionary in replies.slice(0,2):
			var attacker := board.get_op(reply["uid"]).duplicate()
			attacker["pos"] = reply.get("landing",attacker["pos"])
			var gap := (ally["pos"] as Vector2).distance_to(attacker["pos"])
			if MapAnalysis._shot(board,ally,attacker):
				return true
			if ally["ready"] and gap < board.get_effective_move_inches(ally,"charge")+1.0 and Profiles.rating(ally).x >= 3 and KTGeometry.has_visibility(ally["pos"],ally["base_radius"],KTGeometry.elevation_at(ally["pos"],walls),attacker["pos"],attacker["base_radius"],KTGeometry.elevation_at(attacker["pos"],walls),walls):
				return true
	return false


static func _rank_team(plans: Array[Dictionary], context: Dictionary) -> void:
	var start: KTEngine = context["score_start"]
	var tp: int = context["tp"]
	var chase: float = clampf(float(context.get("forecast_gap",0))/6.0,0,1)*float(tp-1)/3.0 if context["behind"] else 0.0
	for plan in plans:
		if plan["conditional"] or not plan.has("exchange"):
			continue
		var board: KTEngine = plan["_board"]
		var op := board.get_op(plan["uid"])
		var trade: Dictionary = plan["exchange"]
		var loss: float = trade["loss"]
		var value := 0.0
		for uid: String in trade["targets"]:
			var target := start.get_op(uid)
			var tokens := int(target.get("dominate_tokens",0)) if start.public_tac_op_of(target["side"]) == "dominate" else 0
			var leverage := minf(3.0,Exchange.force(start,target)*0.32)+minf(3.0,tokens)
			value += float(trade["targets"][uid])*leverage*(0.4+chase)
		var upside := minf(1.0,float(trade["kills"])+maxf(0,plan["vp"]))
		value += chase*upside*minf(6.0,float(plan["risk"])*0.42)
		var duty: Dictionary = context["roles"].get(op["uid"],{})
		if loss > 0.1:
			value += minf(1.8,loss*2.5) if _covered(board,op,plan["risk_details"]) else -loss*(2.5+int(duty.has("partner"))-chase)
		if plan["steps"].any(func(step): return step.get("id") == "auspex_tracking") and not plan.get("hide",false):
			for uid: String in context.get("wait_estimates",{}):
				var ally := start.get_op(uid)
				if uid != op["uid"] and ally["order"] == "engage" and not ally["counteracted_tp"]:
					value -= minf(3.0,0.35*float(context["wait_estimates"][uid]["next_risk"]))
		_add_score(plan,"coordination",value)


# Do not promote a costly withdrawal ahead of every zero-urgency plan
# just to save light wounds. Keep lethal escapes and token carriers urgent.
static func _rescue_urgency(plan: Dictionary, actor: Dictionary, saved: float, avoided: float) -> float:
	var tokens := mini(2,actor.get("dominate_tokens",0))
	var harm := clampf(saved * (0.34 if tokens > 0 else 0.27),0.0,2.75)
	var lethal := avoided * (4.0 + 2.0*tokens)
	if not plan.get("rescue",false) or tokens > 0 or avoided >= 0.30 or actor["wounds_cur"]*2 <= actor["wounds_max"]:
		return harm + lethal
	if not plan["steps"].any(func(step): return step["kind"] == "move") or plan["steps"].any(func(step): return step["kind"] in ["secure","fight","shoot"] or step.get("move_type","") == "charge"):
		return harm + lethal
	var lost := float(plan.get("vp",0)) < -0.05
	var withdrawing := float(plan.get("rescue_progress",0)) < -1.0
	if lost or withdrawing or plan.get("lost_opportunity",0.0) > 0.1:
		return maxf(0.0,lethal - 1.0)
	return harm + lethal


static func _rank_activation_urgency(plans: Array[Dictionary], context: Dictionary) -> void:
	if plans.size() < 2 or int(context["enemy_ready"]) == 0:
		return
	var start: KTEngine = context["score_start"]
	var side: String = start.get_op(plans[0]["uid"])["side"]
	var postponed := CombatForecast.reply_window(start, side)
	var by_operative: Dictionary = context.get("wait_estimates",{})
	for plan: Dictionary in plans:
		if plan["conditional"] or not plan.has("score_components"):
			continue
		var uid: String = plan["uid"]
		var actor := postponed.get_op(uid)
		if not actor["ready"] and not by_operative.has(uid):
			continue
		if not by_operative.has(uid):
			by_operative[uid] = Response.estimate(postponed, actor, true, false, 1)
		var waiting: Dictionary = by_operative[uid]
		var risk: Dictionary = plan["risk_components"]
		var after := float(risk["next"]) + float(risk["guard"]) + float(risk.get("melee", 0.0))
		var board: KTEngine = plan["_board"]
		var kills := _shot_kill_chances(board, plan)
		var next_pressure := 0.0
		for reply: Dictionary in plan["risk_details"]:
			if reply.get("window") != "guard":
				next_pressure = maxf(next_pressure, float(reply["pressure"]) * (1.0 - float(kills.get(reply["uid"], 0.0))))
		if not kills.is_empty() and not plan.has("melee_forecast"):
			after = minf(float(risk["next"]), next_pressure) + float(risk["guard"])
		after += float(risk.get("gate",0))+float(risk.get("vox",0))
		var saved := maxf(0.0, float(waiting["next_risk"]) + float(waiting.get("gate_risk",0))+float(waiting.get("vox_risk",0)) - after)
		var wait_loss := Exchange.loss_probability(actor["wounds_cur"],waiting["details"],{})
		var avoided := maxf(0.0,wait_loss-float(plan["exchange"]["loss"]))
		var urgency := _rescue_urgency(plan,actor,saved,avoided)
		# A vulnerable operative may only have an attack left before being removed.
		var opportunity := minf(1.0,float(plan["exchange"]["kills"]))
		# Removing a ready threat can preserve another operative's activation.
		var relief := 0.0
		for other: String in by_operative:
			if other == uid:
				continue
			for reply: Dictionary in by_operative[other]["details"]:
				var chance := float(plan["exchange"]["targets"].get(reply["uid"],0.0))
				relief = maxf(relief,chance*float(reply["kill_pressure"])*4.0)
		urgency += relief
		for step: Dictionary in plan["steps"]:
			if step["kind"] == "secure":
				var goal: Dictionary = start.state["objectives_state"].get(step["objective_id"],{})
				urgency += 1.5*int(goal.get("secured_by") == postponed.state["turn_side"]) + wait_loss*2.0
			if step["kind"] in ["shoot","fight"]:
				var victim := start.get_op(step["target_uid"])
				if victim.get("ready",false) and float(plan["score"]) > 0 and opportunity >= 0.35:
					urgency += opportunity*1.5
		urgency += opportunity*wait_loss*3.0
		if urgency < 0.1 or plan["steps"].is_empty():
			continue
		plan["activation_urgency"] = {"wait_loss":wait_loss,"avoided_loss":avoided,"wait_risk": waiting["next_risk"], "act_risk": after, "bonus": urgency,
			"enemy_uid": waiting["details"][0]["uid"] if not waiting["details"].is_empty() else waiting.get("gate",{}).get("gunner","")}
		_add_score(plan, "urgency", urgency)


static func _order_activations(plans: Array[Dictionary]) -> void:
	# Review the full shortlist before the model limit. Each urgent plan
	# competes with the best non-urgent total for the same operative.
	var alternatives := {}
	for plan in plans:
		var urgency := float(plan.get("activation_urgency",{}).get("bonus",0.0)) + float(plan.get("delay_forecast",{}).get("bonus",0.0))
		plan["urgency_score"] = urgency
		plan["base_score"] = float(plan["score"])-urgency
		plan["deferred"] = urgency <= 0.0
		plan.erase("review")
		if urgency < URGENCY_THRESHOLD:
			var uid: String = plan["uid"]
			if not alternatives.has(uid) or plan["score"] > alternatives[uid]["score"]:
				alternatives[uid] = plan
	var restricted := false
	for plan in plans:
		if plan["urgency_score"] < URGENCY_THRESHOLD:
			continue
		var other: Dictionary = alternatives.get(plan["uid"],{})
		var passed: bool = other.is_empty() or plan["score"] >= other["score"]
		var review := {"passed":passed}
		if not other.is_empty():
			review["alternative"] = other["score"]
			review["category"] = other.get("category","")
		plan["review"] = review
		restricted = restricted or passed
	for plan in plans:
		plan["postponed"] = restricted and not plan.get("review",{}).get("passed",false)
	plans.sort_custom(func(a,b):
		if a["postponed"] != b["postponed"]:
			return not a["postponed"]
		if a["score"] != b["score"]:
			return a["score"] > b["score"]
		if a["deferred"] != b["deferred"]:
			return not a["deferred"]
		return a["steps"].size() < b["steps"].size())


static func _initiative_conflict(exposed: float, before: float, other: float) -> float:
	# If we act first we can address one danger, leaving the smaller one.
	return maxf(0.0,minf(other,exposed)-minf(other,before))


static func _rank_next_turn(plans: Array[Dictionary], context: Dictionary) -> void:
	if plans.is_empty() or int(context["tp"]) >= 4:
		return
	var start: KTEngine = context["score_start"]
	var side: String = start.get_op(plans[0]["uid"])["side"]
	var enemy := "B" if side == "A" else "A"
	var odds := Initiative.next_odds(start, side)
	var other_activations := maxi(0, start.count_ready_operatives(side) - 1) + start.count_ready_operatives(enemy)
	var horizon := 1.0 / (1.0 + 0.30 * other_activations)
	var needs := {}
	# Only one operative gets to act before the opponent on a won roll.
	var opening := Initiative.opening_board(start,enemy,true)
	if opening != null:
		for ally: Dictionary in opening.state["operatives"]:
			if ally["side"] != side or not opening._on_board(ally):
				continue
			var report := Response.estimate(opening,ally,false,false)
			var priority := float(report["next_risk"])
			if priority > 0.0 and context.get("roles",{}).get(ally["uid"],{}).get("kind") in ["deny","claim"]:
				priority += 2.0
			needs[ally["uid"]] = priority
	for plan: Dictionary in plans:
		if plan["conditional"] or not plan.has("score_components"):
			continue
		var board: KTEngine = plan["_board"]
		var uid: String = plan["uid"]
		var losses := _shot_kill_chances(board, plan)
		var branches: Dictionary = plan.get("_melee_outcomes", {"settled": {"board": board, "weight": 1.0}})
		if plan.has("melee_forecast"):
			losses.erase(plan["melee_forecast"]["target_uid"])
		var losing_risk := 0.0
		var winning_risk := 0.0
		var strongest := {}
		var max_risk := 0.0
		for branch: Dictionary in branches.values():
			var state: KTEngine = branch["board"]
			if not state._on_board(state.get_op(uid)):
				continue
			var enemy_first := Initiative.opening_board(state, enemy, true)
			if enemy_first == null:
				continue
			var defender := enemy_first.get_op(uid)
			var estimate := Response.estimate(enemy_first, defender, true, false, 2 if other_activations <= 5 else 1)
			var replies: Array = branch.get("replies", plan["risk_details"])
			var threat := _future_threat(estimate["details"], losses, replies, float(defender["wounds_cur"]))
			var pressure: float = threat.get("adjusted", 0.0)
			losing_risk += float(branch["weight"]) * pressure
			if pressure > max_risk:
				strongest = threat
				max_risk = pressure
			# A human Kasrkin player can use Seize even when losing initiative.
			if state.state["sides"][enemy]["team_id"] == "IMP-KAS" and not start.is_ai_side(enemy):
				var friendly_first := Initiative.opening_board(state, side, true)
				if friendly_first != null:
					var seize := Response.seize_reply(friendly_first, friendly_first.get_op(uid))
					winning_risk += float(branch["weight"]) * float(seize.get("pressure", 0.0)) \
						* (1.0 - float(losses.get(seize.get("uid", ""), 0.0)))
		var rival := ""
		var alternative := 0.0
		for other: String in needs:
			if other != uid and needs[other] > alternative:
				rival = other
				alternative = needs[other]
		# Charge only the additional unavoidable pressure, net of the
		# pressure already present if this operative stayed in place.
		var conflict := _initiative_conflict(losing_risk,needs.get(uid,0.0),alternative)
		winning_risk = maxf(winning_risk,conflict)
		var expected := (losing_risk * float(odds["lose"]) + winning_risk * (1.0 - float(odds["lose"]))) * horizon
		if expected <= 0.01:
			continue
		var adjustment := -expected * (0.95 if winning_risk > 0.1 else 0.7) * _risk_weight(board.get_op(uid), context)
		_add_score(plan, "next_turn", adjustment)
		plan["next_tp_forecast"] = {"first_rival":rival,"conflict":conflict,"tp": int(context["tp"]) + 1, "lose_initiative": odds["lose"],
			"lose_without_cards": odds["lose_without_cards"], "risk_if_lost": losing_risk, "risk_if_won": winning_risk,
			"risk": expected, "score_adjustment": adjustment, "threat_uid": strongest.get("uid", "")}
		if strongest.get("repeated", false):
			plan["next_tp_forecast"]["repeat_attacker"] = true


static func _future_threat(replies: Array, losses: Dictionary, current: Array, hp: float) -> Dictionary:
	var best := {}
	var first := {}
	for reply: Dictionary in current:
		if reply.get("window") in ["next", "counteract"]:
			first = reply
			break
	for reply: Dictionary in replies:
		var repeated: bool = first.get("uid", "") == reply["uid"] and float(first.get("damage", 0.0)) > 0.0
		var extra := 0.0
		if repeated:
			var combined := Damage.combine(Damage.damage_pool(first),Damage.damage_pool(reply))
			var either := 1.0-(1.0-float(first["kill_pressure"]))*(1.0-float(reply["kill_pressure"]))
			extra = maxf(0.0,Damage.kill(combined,hp)-either)*3.0
		var pressure := (float(reply["pressure"]) + extra + float(reply.get("vox",{}).get("gain",0.0))*float(reply.get("vox",{}).get("weight",0.0))) * (1.0 - float(losses.get(reply["uid"], 0.0)))
		if pressure > float(best.get("adjusted", 0.0)):
			best = {"uid": reply["uid"], "adjusted": pressure, "repeated": repeated}
	return best


static func _describe_mission_denial(plans: Array[Dictionary], context: Dictionary) -> void:
	if plans.is_empty():
		return
	var start: KTEngine = context["score_start"]
	var side: String = start.get_op(plans[0]["uid"])["side"]
	var before := Forecast.enemy_mission_vp(start, side)
	if is_zero_approx(before):
		return
	for plan: Dictionary in plans:
		if plan["conditional"]:
			continue
		var board: KTEngine = plan["_board"]
		var after := Forecast.enemy_mission_vp(board, side)
		var outcomes: Dictionary = plan.get("_melee_outcomes", {})
		if not outcomes.is_empty():
			after = 0.0
			for branch: Dictionary in outcomes.values():
				after += float(branch["weight"]) * Forecast.enemy_mission_vp(branch["board"], side)
		var kills := _shot_kill_chances(board, plan)
		if not outcomes.is_empty():
			kills.erase(plan["melee_forecast"]["target_uid"])
		for uid: String in kills:
			after -= float(kills[uid]) * Forecast.enemy_mission_loss_on_kill(board, side, board.get_op(uid))
		after = maxf(0.0, after)
		if after < before - 0.01:
			plan["enemy_mission_forecast"] = {"before": before, "after": after}


static func _key_margin(board: KTEngine, actor: Dictionary) -> float:
	var key := Deathwatch._key_projection(board,actor,actor)
	var side: String = actor["side"]
	var foe := "B" if side == "A" else "A"
	if board.mission() != 1:
		var own: int = board.op_vp(side,"key")+key[side]
		var enemy: int = board.op_vp(foe,"key")+key[foe]
		var value := float(own-enemy)
		if board.state["sides"][side]["primary_op"] == "key":
			value += ceilf(own*0.5)
		if board.mission() == KTEngine.Crit.CELL and board.state["tp"] < 4:
			for p in board.state["objectives_state"].values():
				if p.has("carrier"):
					value += 0.65 if p["controlled_by"] == side else -0.65
		if board.mission() == KTEngine.Crit.DATA:
			for p in board.state["objectives_state"].values():
				var weight := 0.25 if board.state["tp"] < 4 else 0.45
				if p["controlled_by"] != "":
					value += weight*p.get("data",0)*(1 if p["controlled_by"] == side else -1)
		if board.mission() == 9 and board.state["tp"] < 4:
			for team: String in [side,foe]:
				var numbers := KTEngine.Crit.collected(board,team)
				value += (1.0 if team == side else -1.0)*(0.7*KTEngine.Crit.longest(numbers)+0.3*numbers.size())
		return value
	return float(Deathwatch._potential_vp(board,side,"key",key[side])) - float(key[foe])


static func _settlement_samples(plan: Dictionary) -> Array:
	var projected: KTEngine = plan["_board"]
	var shots := _shot_kill_chances(projected,plan)
	shots.erase(plan.get("melee_forecast",{}).get("target_uid",""))
	var base: Dictionary = plan.get("_melee_outcomes", {"base":{"board":projected,
		"weight":1.0,"replies":plan["risk_details"]}})
	var samples := []
	for sample: Dictionary in base.values():
		var board: KTEngine = sample["board"]
		for outcome: Dictionary in Exchange.outcomes_for(Exchange.branch_chances(shots,sample)):
			var after := board
			var gain := 0.0
			if not outcome["removed"].is_empty():
				after = board.copy_for_ai_estimate()
				for uid: String in outcome["removed"]:
					after.get_op(uid).merge({"wounds_cur":0,"incapacitated":true,"ready":false,
						"killed_by":plan["uid"]},true)
				after.recalculate_objectives_and_kills()
				# Kill and marker rewards are priced separately. Count only control here.
				gain = _key_margin(after,after.get_op(plan["uid"])) - _key_margin(board,board.get_op(plan["uid"]))
			samples.append({"board":after,"weight":float(sample["weight"]) * float(outcome["weight"]),
				"replies":sample["replies"],"gain":gain})
	return samples


static func _rank_follow_ups(plans: Array[Dictionary], _context: Dictionary) -> void:
	var waits: Dictionary = _context.get("wait_estimates",{})
	var best := {}
	for option in plans:
		if option["conditional"]:
			continue
		for step: Dictionary in option["steps"]:
			if step["kind"] == "secure":
				var key := [option["uid"],step["objective_id"]]
				best[key] = maxf(best.get(key,-INF),option["score"])
	# Use the same horizon for all finalists. Otherwise a fifth capture can
	# outrank an identical fourth capture merely by skipping the response.
	for plan in plans:
		if plan["conditional"] or not plan.has("score_components"):
			continue
		var samples := _settlement_samples(plan)
		var delta := 0.0
		var evidence := {}
		var largest := -1.0
		for sample: Dictionary in samples:
			var board: KTEngine = sample["board"]
			var updated := waits
			if not waits.is_empty() and plan["steps"].any(func(step): return step["kind"] in ["operate_hatch","breach","breach_fast","breach_charge","smoke"]):
				updated = waits.duplicate()
				var later := CombatForecast.reply_window(board,board.get_op(plan["uid"])["side"])
				for other: String in waits:
					if other != plan["uid"] and later._on_board(later.get_op(other)):
						updated[other] = Response.estimate(later,later.get_op(other),true,false,2)
			var evaluation := Forecast.evaluate(board, board.get_op(plan["uid"]), sample["replies"], _score_view, updated, best)
			var weight: float = sample["weight"]
			delta += weight * float(sample["gain"])
			if evaluation.is_empty():
				continue
			delta += weight * float(evaluation["net_vp"])
			if weight > largest:
				largest = weight
				evidence = evaluation
		if evidence.is_empty():
			if is_zero_approx(delta):
				continue
			evidence = {"team":[],"uid":"","goal":"","key_gain":{},"reply":"none","reply_goal":"","branches":[]}
		if samples.size() > 1:
			# Do not commit the team to a continuation conditional on a die roll.
			evidence["team"] = []
			evidence["uid"] = ""
			evidence["goal"] = ""
			evidence["sampled_combat"] = true
		_settle_projection(plan,evidence,delta)


static func _settle_projection(plan: Dictionary, evidence: Dictionary, delta: float) -> void:
	evidence["before_response"] = plan["vp"]
	evidence["net_vp"] = delta
	plan["vp"] += delta
	evidence["after_response"] = plan["vp"]
	plan["follow_up"] = evidence
	_add_score(plan,"follow_up",delta * 6.0)


static func _rank_passage_access(plans: Array[Dictionary]) -> void:
	var opening := plans.filter(func(plan): return not plan["conditional"] and plan["category"] == "passage")
	opening.sort_custom(func(a, b): return _reserve_category(a) == "close" and _reserve_category(b) != "close")
	for plan: Dictionary in opening.slice(0, 3):
		var board: KTEngine = plan["_board"]
		var side: String = board.get_op(plan["uid"])["side"]
		var evidence := Forecast.passage_access(board, side, plan["uid"], plan["steps"], plan.get("follow_up", {}))
		if evidence.is_empty():
			continue
		plan["access"] = evidence
		plan["score_components"]["access"] = evidence["net"]
		plan["score"] += float(evidence["net"])


static func _rank_delayed_attacks(plans: Array[Dictionary], context: Dictionary) -> void:
	if int(context["enemy_ready"]) == 0:
		return
	var attacks := plans.filter(func(plan):
		return float(plan.get("melee_forecast", {}).get("followup_loss", 0.0)) >= 0.22 \
			and plan["steps"].any(func(step): return step.get("move_type") == "charge"))
	for attack: Dictionary in attacks.slice(0, 2):
		var waiting: Dictionary = attack["melee_forecast"]["outcomes"].get("target_down", {})
		if waiting.is_empty():
			continue
		var alternatives := plans.filter(func(plan): return plan["uid"] != attack["uid"] and not plan["conditional"] \
			and (float(plan["score"]) > 0.05 or float(plan["vp"]) > 0.05 or plan["steps"].any(func(s): return s["kind"] == "secure")) and not plan["steps"].is_empty() \
			and plan["steps"].all(func(step): return step["kind"] not in ["fight", "shoot"]))
		for alternate: Dictionary in alternatives.slice(0, 2):
			var projected := _delay_projection(alternate["_board"], alternate["uid"], attack["uid"])
			if projected.is_empty():
				continue
			var branch: KTEngine = projected["board"]
			var actor := branch.get_op(attack["uid"])
			if not branch._on_board(actor) or not branch.activate_operative(actor["uid"], attack["order"])["ok"]:
				continue
			var valid := true
			for step: Dictionary in attack["steps"]:
				if not _apply(branch, actor, step) or AI._window(branch, actor["side"], false) != "action":
					valid = false
					break
			if not valid:
				continue
			var target := branch.get_op(attack["melee_forecast"]["target_uid"])
			actor["wounds_cur"] = mini(actor["wounds_cur"], roundi(waiting["own_hp"]))
			target.merge({"wounds_cur": 0, "incapacitated": true, "ready": false, "killed_by": actor["uid"]}, true)
			branch.recalculate_objectives_and_kills()
			var projected_risk := Response.estimate(branch, actor, true, true, 1)
			var saving := float(waiting["reply_risk"]) - float(projected_risk["risk"]) - float(projected["waiting_damage"])
			if saving < 1.5:
				continue
			# The follow-up relies on one plausible enemy reply, so credit only part of the saving.
			var timing := minf(5.0, (saving - 1.0) * _risk_weight(actor, context) * 0.8)
			var previous := float(alternate["score_components"].get("delay", 0.0))
			if timing <= previous:
				continue
			_add_score(alternate, "delay", timing - previous)
			alternate["delay_forecast"] = {"uid": attack["uid"], "enemy_uid": projected["enemy_uid"],
				"now": waiting["reply_risk"], "later": projected_risk["risk"], "bonus": timing}


static func _delay_projection(projected: KTEngine, ally_uid: String, delayed_uid: String) -> Dictionary:
	var board := projected.copy_for_ai_estimate()
	board.state["mode"] = "hotseat"
	board.end_operative_activation()
	var ally := board.get_op(ally_uid)
	var side: String = ally["side"]
	if board.state["phase"] != "FIREFIGHT" or board.state["turn_side"] == side:
		return {}
	var best := {}
	var victim := ""
	for uid: String in [ally_uid, delayed_uid]:
		var actor := board.get_op(uid)
		for reply: Dictionary in Response.estimate(board, actor, true, false, 1)["details"]:
			if float(reply["pressure"]) > float(best.get("pressure", 0.0)):
				best = reply
				victim = uid
	var result: KTEngine
	var enemy_uid: String = best.get("uid", "")
	if not best.is_empty():
		result = Forecast._play_reply(board, victim, best)
	else:
		var contest := Forecast._best_objective(board, ally_uid, false, _score_view)
		result = contest.get("board")
		enemy_uid = contest.get("uid", "")
		if result != null:
			result.end_operative_activation()
	if result == null or result.state["phase"] != "FIREFIGHT" or result.state["turn_side"] != side \
			or not result._on_board(result.get_op(ally_uid)):
		return {}
	return {"board": result, "enemy_uid": enemy_uid,
		"waiting_damage": float(board.get_op(delayed_uid)["wounds_cur"] - result.get_op(delayed_uid)["wounds_cur"])}


static func _refine_melee(plans: Array[Dictionary], context: Dictionary) -> void:
	var evaluated := 0
	for plan: Dictionary in plans:
		if plan["conditional"] or not _reserve_category(plan).begins_with("fight"):
			continue
		var fight: Dictionary = plan["steps"][-1]
		var board: KTEngine = plan["_board"]
		var actor := board.get_op(plan["uid"])
		var target := board.get_op(fight["target_uid"])
		var sampled := CombatForecast.melee_outcomes(board, actor["uid"], target["uid"])
		evaluated += 1
		if sampled.is_empty():
			continue
		var deep := evaluated <= MELEE_ESTIMATE_BUDGET
		var cache: Dictionary = context["response_risk"] if deep else context["fixed_risk"]
		var best_reply_weight := -1.0
		var prefix_guard: Array = plan["risk_details"].filter(func(reply): return reply.get("window") == "guard")
		var strongest_replies: Array = []
		var risk := {"vox":0.0,"guard": 0.0, "next": 0.0, "later": 0.0, "melee": 0.0,"gate":0.0}
		var vp := 0.0
		var dealt := 0.0
		var continuation_combat := 0.0
		var loss_of_operative := 0.0
		var outcomes := {}
		var initial_points := _score_view(board, actor)
		for kind: String in sampled["outcomes"]:
			var sample: Dictionary = sampled["outcomes"][kind]
			var after: KTEngine = sample["board"]
			var survivor := after.get_op(actor["uid"])
			var weight: float = sample["weight"]
			var continuation := _melee_continuation(after, survivor, plan["_goal"], context) if deep else {}
			if not continuation.is_empty():
				after = continuation["board"]
				sample["board"] = after
				if continuation.has("extra_attack"):
					sample["extra_attack"] = continuation["extra_attack"]
				survivor = after.get_op(actor["uid"])
				continuation_combat += weight * float(continuation["combat"])
			var reply := {}
			if after._on_board(survivor):
				reply = _response(after, survivor, cache, deep, true)
				loss_of_operative += weight * _followup_elimination(reply.get("details", []), float(survivor["wounds_cur"]))
			var branch_guard := {}
			var next_replies: Array = []
			for threat: Dictionary in prefix_guard + reply.get("details", []):
				if threat.get("window") != "guard":
					next_replies.append(threat)
				elif float(threat["pressure"]) > float(branch_guard.get(threat["uid"], {}).get("pressure", 0.0)):
					branch_guard[threat["uid"]] = threat
			var guard_pressure := 0.0
			for threat: Dictionary in branch_guard.values():
				guard_pressure += float(threat["pressure"])
			var follow_risk := guard_pressure + float(reply.get("risk", 0.0)) - float(reply.get("guard_risk", 0.0))
			sample["replies"] = branch_guard.values() + next_replies
			if weight * follow_risk > best_reply_weight:
				best_reply_weight = weight * follow_risk
				strongest_replies = sample["replies"]
				plan["vox_options"] = reply.get("vox_options",[])
				plan["coverage"] = reply.get("coverage", plan["coverage"])
			risk["vox"] += weight * float(reply.get("vox_risk",0.0))
			risk["gate"] += weight * float(reply.get("gate_risk",0.0))
			risk["guard"] += weight * guard_pressure
			risk["next"] += weight * float(reply.get("next_risk", 0.0))
			risk["later"] += weight * float(reply.get("later_risk", 0.0))
			risk["melee"] += weight * (Response.harm(board,actor,float(actor["wounds_cur"]) - float(sample["own_hp"]),true))
			dealt += weight * (float(target["wounds_cur"]) - float(sample["foe_hp"]))
			vp += weight * (_score_view(after, survivor) - initial_points)
			outcomes[kind] = {"probability": weight, "reply_risk": follow_risk, "own_hp": sample["own_hp"], "target_hp": sample["foe_hp"]}
			if not continuation.is_empty():
				outcomes[kind]["continuation"] = continuation["action"]
		var total_risk := float(risk["vox"] + risk["gate"] + risk["guard"] + risk["next"] + 0.18 * risk["later"] + risk["melee"])
		var terms: Dictionary = plan["score_components"]
		var risk_term := -total_risk * _risk_weight(actor, context)
		plan["score"] += risk_term - float(terms["risk"])
		terms["risk"] = risk_term
		plan["risk"] = total_risk
		plan["risk_components"] = risk
		plan["risk_details"] = strongest_replies
		_add_score(plan, "combat", dealt * 0.55 + continuation_combat - float(fight.get("_combat", 0.0)))
		var vp_change := vp - float(fight.get("_vp", 0.0))
		plan["vp"] += vp_change
		_add_score(plan, "vp", vp_change * 6.0)
		plan["_melee_outcomes"] = sampled["outcomes"]
		plan["melee_forecast"] = {"target_uid": target["uid"],"damage":sampled["damage"],"received":sampled["received"], "samples": sampled["samples"], "outcomes": outcomes,
			"followup_loss": loss_of_operative}


static func _followup_elimination(replies: Array, wounds: float) -> float:
	return Damage.loss(wounds,replies.filter(func(r): return r.get("window") != "guard"),{})


static func _melee_continuation(board: KTEngine, actor: Dictionary, goal: Dictionary, context: Dictionary) -> Dictionary:
	if not board._on_board(actor) or int(actor["ap_left"]) <= 0 or AI._window(board, actor["side"], false) != "action":
		return {}
	var baseline := _score_view(board, actor)
	var exposure := float(_response(board, actor, context["fixed_risk"], false, false)["risk"])
	var best := {}
	var best_score := 0.15
	for step: Dictionary in _actions(board, actor, goal, context):
		if step["kind"] not in ["guard", "secure", "unique", "smoke", "move", "shoot", "fight"]:
			continue
		var branch := board.copy_for_ai_estimate()
		var projected := branch.get_op(actor["uid"])
		var rng := branch.rng.state
		if not _apply(branch, projected, step) or branch.rng.state != rng:
			continue
		var response := _response(branch, projected, context["fixed_risk"], false, step["kind"] == "move")
		var save := exposure - float(response["risk"])
		var combat := float(step.get("_combat", 0.0))
		if step["kind"] == "guard" and int(context["enemy_ready"]) == 0:
			combat = 0.0
		var extra := {}
		var expected := 0.0
		if step["kind"] in ["shoot","fight"]:
			var victim := board.get_op(step["target_uid"])
			var chance := 0.0
			if step["kind"] == "shoot":
				chance = Damage.kill(step["pool"],victim["wounds_cur"])
			else:
				var second := CombatForecast.melee_outcomes(branch,actor["uid"],victim["uid"])
				if second.is_empty():
					continue
				chance = second["outcomes"].get("target_down",{}).get("weight",0.0)
				var fatal := float(second["outcomes"].get("actor_down",{}).get("weight",0.0)) + float(second["outcomes"].get("both_down",{}).get("weight",0.0))
				if fatal >= 0.2:
					continue
				combat -= fatal * Exchange.force(board,actor,true)
			# Do not sacrifice a Guard or a secure action for a speculative follow-up.
			if chance < 0.35:
				continue
			extra = {"target_uid":victim["uid"],"chance":chance}
			expected = chance * Exchange.force(board,victim)
		var score := expected + (_score_view(branch, projected) - baseline) * 6.0 + combat + save * _risk_weight(projected, context)
		if score > best_score:
			best_score = score
			var pos: Vector2 = projected["pos"]
			best = {"board": branch, "combat": combat, "action": {"kind": step["kind"], "ap_left": projected["ap_left"],
				"ability_id": step.get("ability_id", ""), "position": [snappedf(pos.x, 0.01), snappedf(pos.y, 0.01)]}}
			if not extra.is_empty():
				best["extra_attack"] = extra
				best["action"].merge(extra)
	return best


# Conservative landing probes. Require a legal line or a validated straight
# charge, discount ready opponents and never credit projected VP for setup.
static func _rank_opportunities(plans: Array[Dictionary], context: Dictionary) -> void:
	if context["tp"] >= 4:
		return
	for plan in plans:
		if plan["conditional"] or not plan.has("exchange") or plan["steps"].any(func(s): return s["kind"] in ["shoot","fight"]):
			continue
		var board: KTEngine = plan["_board"]
		var op := Response._fresh_actor(board,board.get_op(plan["uid"]),false)
		var after := _opportunity(board,op,context)
		var start: KTEngine = plan.get("_start",context.get("score_start",board))
		var uid: String = op["uid"]
		var baseline: Dictionary = context.get_or_add("opportunity_start",{})
		if not baseline.has(uid):
			var before := Response._fresh_actor(start,start.get_op(uid),false)
			baseline[uid] = _opportunity(start,before,context)["value"]
		var bonus := maxf(0.0,float(after["value"])-float(baseline[uid])) * (1.0-float(plan["exchange"]["loss"]))
		if context.get("forecast_gap",0) > 0:
			bonus *= 1.2
		if plan.get("rescue",false) and float(plan["vp"]) <= 0 and plan["steps"].any(func(step): return step["kind"] == "move"):
			var lost := maxf(0.0,float(baseline[uid])-float(after["value"]))
			plan["lost_opportunity"] = lost
			bonus -= minf(1.5,lost)
		plan["future_zone"] = after["zone"]
		_add_score(plan,"opportunity",bonus)


static func _opportunity(board: KTEngine, op: Dictionary, context: Dictionary) -> Dictionary:
	var fit := Profiles.rating(op)
	var best := 0.0
	var zone := {"shoot":[],"fight":[],"charge":[],"mobile_shot":[]}
	var graph := MapAnalysis.graph(board,context.get_or_add("routes",{}))
	var start: Vector2 = op["pos"]
	var reach := board.get_effective_move_inches(op,"charge")
	var engaged := KTGeometry.is_in_enemy_control_range(op,start,board.state)
	for enemy: Dictionary in board.state["operatives"]:
		if enemy["side"] == op["side"] or not board._on_board(enemy):
			continue
		var weight := 0.45 if enemy["ready"] else 0.8
		var target: Vector2 = enemy["pos"]
		var gap := float(op["base_radius"])+float(enemy["base_radius"])
		var value := 0.0
		if engaged.is_empty() and MapAnalysis._shot(board,op,enemy):
			zone["shoot"].append(enemy["uid"])
			value = Profiles.fire(op,enemy.get("save",4)) * 0.34
		elif engaged.is_empty() and graph != null and MapAnalysis._moving_line(board,op,enemy,graph,board.get_effective_move_inches(op,"reposition")):
			zone["mobile_shot"].append(enemy["uid"])
			value = Profiles.fire(op,enemy.get("save",4)) * 0.23
		if engaged.has(enemy):
			zone["fight"].append(enemy["uid"])
			value = fit.x * 0.34
		elif engaged.is_empty() and op["ap_left"] >= 2 and start.distance_to(target) <= reach+gap+1.0:
			var end := target + target.direction_to(start)*(gap+0.65)
			var path: Array[Vector2] = [start,end]
			if KTGeometry.validate_move_path(path,op,"charge",reach,board.state)["ok"] and KTGeometry.is_in_enemy_control_range(op,end,board.state).has(enemy):
				zone["charge"].append(enemy["uid"])
				value = maxf(value,fit.x*0.39)
		if op["op_id"] == "dw_crusher" and enemy["uid"] in zone["charge"]:
			value += 0.45
		if op["op_id"] == "dw_headhunter" and enemy["uid"] in zone["charge"]:
			var terrain: Array = board.state["map"]["terrains"]
			if not KTGeometry.has_visibility(target,enemy["base_radius"],KTGeometry.elevation_at(target,terrain),start,op["base_radius"],KTGeometry.elevation_at(start,terrain),terrain):
				value += 0.75
		best = maxf(best,weight*value)
	return {"zone":zone,"value":best}


static func _rank_exchanges(plans: Array[Dictionary], context: Dictionary) -> void:
	for plan in plans:
		if plan["conditional"] or not plan.has("score_components"):
			continue
		var board: KTEngine = plan["_board"]
		var actor := board.get_op(plan["uid"])
		var kills := _shot_kill_chances(board,plan)
		var target: String = plan.get("melee_forecast",{}).get("target_uid","")
		if not target.is_empty():
			kills.erase(target)
		var exchange := Exchange.evaluate(board,actor,kills,plan["risk_details"],plan.get("_melee_outcomes",{}),target)
		plan["exchange"] = exchange
		# A removed shooter cannot reply later. Keep trigger-time Guard intact.
		if not kills.is_empty() and target.is_empty():
			var risk: Dictionary = plan["risk_components"]
			risk["next"] = minf(risk["next"],exchange["next"])
			risk["later"] = minf(risk["later"],exchange["later"])
			if risk.get("vox",0.0) > 0:
				risk["vox"] = 0.0
				for option: Dictionary in plan.get("vox_options",[]):
					risk["vox"] += float(option.get("weight",0.0))*float(option["gain"])*(1.0-float(kills.get(option["uid"],0.0)))*(1.0-float(kills.get(option["source"],0.0)))
			var adjusted := float(risk.get("vox",0.0))+float(risk.get("gate",0.0)) + float(risk["guard"]) + float(risk["next"]) + 0.18 * float(risk["later"])
			_add_score(plan,"risk",(float(plan["risk"]) - adjusted) * _risk_weight(actor,context))
			plan["risk"] = adjusted
		plan["vp"] += exchange["net_vp"]
		_add_score(plan,"vp",6.0 * float(exchange["net_vp"]))
		_add_score(plan,"elimination",float(exchange["force"]) - float(plan["score_components"]["elimination"]))


static func _rank_dominate(plans: Array[Dictionary], context: Dictionary) -> void:
	if int(context["tp"]) < 2 or plans.is_empty():
		return
	var start: KTEngine = context["score_start"]
	var uid: String = plans[0]["uid"]
	var side: String = start.get_op(uid)["side"]
	var foe := "B" if side == "A" else "A"
	var own_relevant := start.tac_op_of(side) == "dominate"
	var enemy_relevant := start.public_tac_op_of(foe) == "dominate"
	if not own_relevant and not enemy_relevant:
		return
	var cache := {}
	var own_before := CombatForecast.dominate(start, side, "", [], {}, cache) if own_relevant else {"vp": 0.0}
	var enemy_before := CombatForecast.dominate(start, foe, "", [], {}, cache, false) if enemy_relevant else {"vp": 0.0}
	for plan: Dictionary in plans:
		if plan["conditional"] or not plan.has("score_components"):
			continue
		var board: KTEngine = plan["_board"]
		var shots := _shot_kill_chances(board, plan)
		var branches: Dictionary = plan.get("_melee_outcomes", {"unchanged": {"board": board, "weight": 1.0, "replies": plan["risk_details"]}})
		if _reserve_category(plan).begins_with("fight"):
			shots.erase(plan["steps"][-1]["target_uid"])
		var own_after := 0.0
		var enemy_after := 0.0
		var carriers := {}
		for branch: Dictionary in branches.values():
			var weight: float = branch["weight"]
			var conditional := Exchange.branch_chances(shots,branch)
			if own_relevant:
				var own := CombatForecast.dominate(branch["board"], side, plan["uid"], branch["replies"], conditional, cache)
				own_after += weight * float(own["vp"])
				for carrier: Dictionary in own["carriers"]:
					var carrier_uid: String = carrier["uid"]
					carriers[carrier_uid] = float(carriers.get(carrier_uid, 0.0)) + weight * float(carrier["survival"])
			if enemy_relevant:
				var enemy := CombatForecast.dominate(branch["board"], foe, "", [], conditional, cache, false)
				enemy_after += weight * float(enemy["vp"])
		if is_zero_approx(own_before["vp"] + own_after + enemy_before["vp"] + enemy_after) and carriers.is_empty():
			continue
		var delta := own_after - float(own_before["vp"]) - (enemy_after - float(enemy_before["vp"]))
		plan["dominate_forecast"] = {"tp": maxi(3, context["tp"]), "own_before": own_before["vp"], "own_after": own_after,
			"enemy_before": enemy_before["vp"], "enemy_after": enemy_after, "carriers": carriers, "net_vp": delta}
		plan["vp"] += delta
		_add_score(plan, "dominate", delta * 6.0)


static func _shot_kill_chances(board: KTEngine, plan: Dictionary) -> Dictionary:
	var damage := {}
	for step: Dictionary in plan["steps"]:
		if step["kind"] == "shoot":
			var uid: String = step["target_uid"]
			damage[uid] = Damage.combine(damage.get(uid,{0:1.0}),Damage.damage_pool(step))
	for uid: String in damage:
		damage[uid] = Damage.kill(damage[uid],board.get_op(uid)["wounds_cur"])
	var sampled: Dictionary = plan.get("attack_forecast", {})
	if not sampled.is_empty():
		damage[sampled["target_uid"]] = sampled["kill_probability"]
	return damage


static func _add_score(plan: Dictionary, term: String, value: float) -> void:
	var terms: Dictionary = plan["score_components"]
	terms[term] = float(terms.get(term, 0.0)) + value
	plan["score"] += value


static func _refine_shots(plans: Array[Dictionary]) -> void:
	for plan: Dictionary in plans:
		if plan["conditional"]:
			continue
		var chances := _shot_kill_chances(plan["_board"],plan)
		if not chances.is_empty():
			var uid: String = chances.keys()[0]
			var expected := {}
			for step: Dictionary in plan["steps"]:
				if step["kind"] == "shoot":
					var victim: Dictionary = plan["_board"].get_op(step["target_uid"])
					expected[step["target_uid"]] = Damage.mean(step["_cumulative"],victim["wounds_cur"])
			plan["attack_forecast"] = {"target_uid":uid,"kill_probability":chances[uid],"targets":chances,"expected":expected,"samples":0}
