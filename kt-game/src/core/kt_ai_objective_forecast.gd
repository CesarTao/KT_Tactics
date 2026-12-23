extends RefCounted


## Additional enemy Tac VP supported by public mission assets on this board.
static func enemy_mission_vp(board: KTEngine, side: String) -> float:
	var enemy := "B" if side == "A" else "A"
	var tac := _public_marker_mission(board, enemy)
	return _marker_mission_vp(board, side, enemy, tac, {}) if not tac.is_empty() else 0.0


static func enemy_mission_anchors(board: KTEngine, side: String) -> Array[Vector2]:
	var enemy := "B" if side == "A" else "A"
	var tac := _public_marker_mission(board, enemy)
	var anchors: Array[Vector2] = []
	if not tac.is_empty():
		for marker: Dictionary in board.state.get("eq_markers", []):
			if marker["side"] == enemy and marker["kind"] == tac and marker["pos"] not in anchors:
				anchors.append(marker["pos"])
	return anchors


## VP at stake if this enemy is incapacitated, for probability-weighted shooting estimates.
static func enemy_mission_loss_on_kill(board: KTEngine, side: String, target: Dictionary) -> float:
	var enemy := "B" if side == "A" else "A"
	var tac := _public_marker_mission(board, enemy)
	if tac.is_empty() or target.is_empty() or target["side"] != enemy or not board._on_board(target):
		return 0.0
	var relevant: bool = target.get("carried", []).any(func(item): return item["item"] == tac and item["team"] == enemy)
	if not relevant:
		for marker: Dictionary in board.state.get("eq_markers", []):
			if marker["side"] == enemy and marker["kind"] == tac and board._op_reaches_marker(target, marker["pos"]):
				relevant = true
				break
	if not relevant:
		return 0.0
	return maxf(0.0, _marker_mission_vp(board, side, enemy, tac, {}) - _marker_mission_vp(board, side, enemy, tac, target))


static func _public_marker_mission(board: KTEngine, enemy: String) -> String:
	if board.state["phase"] == "GAME_OVER" or board.op_vp(enemy, "tac") >= 6:
		return ""
	match board.public_tac_op_of(enemy):
		"plant_banner":
			return "banner"
		"retrieval":
			return "retrieval"
		"steal_intel":
			return "intel"
	return ""


static func _marker_mission_vp(board: KTEngine, side: String, enemy: String, kind: String, casualty: Dictionary) -> float:
	var tp := int(board.state["tp"])
	var room := 6 - board.op_vp(enemy, "tac")
	var used_this_tp := int(board.state["sides"][enemy].get("tac_tp_gain", 0))
	var ignored_uid: String = casualty.get("uid", "")
	var marks: Array[Vector2] = []
	for marker: Dictionary in board.state.get("eq_markers", []):
		if marker["kind"] == kind and marker["side"] == enemy:
			marks.append(marker["pos"])
	if kind == "banner":
		if marks.is_empty() or not board._pos_in_enemy_territory(enemy, marks[0], KTEngine.MINE_RADIUS):
			return 0.0
		var now := 0
		if tp >= 2:
			now = mini(room, mini(maxi(0, 2 - used_this_tp), board._banner_marker_vp(enemy, marks[0], ignored_uid)))
		# A ground flag can be retaken in later TPs. A grabbed flag cannot score while carried.
		var can_retake: bool = tp < 4 and board.state["operatives"].any(func(op):
			return op["side"] == enemy and op["uid"] != ignored_uid and board._on_board(op))
		return float(now) + (0.35 * mini(room - now, 2 * mini(3, 4 - tp)) if can_retake else 0.0)

	var carried := board._carried_count(enemy, kind, ignored_uid)
	for item: Dictionary in casualty.get("carried", []):
		if item["item"] == kind and item["team"] == enemy:
			marks.append(casualty["pos"])
	var recovered := 0.0
	var assigned := {}
	for point: Vector2 in marks:
		var recovery := _drop_recovery(board, point, side, enemy, kind, ignored_uid, assigned)
		if not recovery.is_empty():
			assigned[recovery["uid"]] = true
			recovered += float(recovery["chance"])
	var holdings := minf(room, float(carried) + recovered)
	if kind == "intel" and tp >= 2 and used_this_tp == 0:
		holdings += minf(1.0, holdings)
	return minf(room, holdings)


static func _drop_recovery(board: KTEngine, point: Vector2, side: String, enemy: String, kind: String,
		ignored_uid: String, assigned: Dictionary) -> Dictionary:
	var apl := board._marker_apl(point, ignored_uid)
	var margin := int(apl[enemy]) - int(apl[side])
	var this_tp_only := int(board.state["tp"]) >= 4
	var active: String = board.state.get("active_op_uid", "")
	var best := {}
	for op: Dictionary in board.state["operatives"]:
		var uid: String = op["uid"]
		if op["side"] != enemy or uid == ignored_uid or assigned.has(uid) or not board._on_board(op) \
				or not board._can_carry(op, kind):
			continue
		var available: bool = int(op["ap_left"]) > 0 and "tac_pickup" not in op["actions_taken"] if uid == active else op["ready"]
		if this_tp_only and not available:
			continue
		var chance := 0.0
		if board._op_reaches_marker(op, point):
			if margin > 0 and KTGeometry.is_in_enemy_control_range(op, op["pos"], board.state).is_empty():
				chance = 0.75
		elif margin + board._op_apl(op, true) > 0:
			var reach := board.get_effective_move_inches(op, "reposition") + 1.0 + KTEngine.MINE_RADIUS + float(op["base_radius"])
			if (uid != active or int(op["ap_left"]) > 1) and (op["pos"] as Vector2).distance_to(point) <= reach:
				chance = 0.40 if int(apl[side]) == 0 else 0.25
		if not available:
			chance *= 0.5
		if chance > float(best.get("chance", 0.0)):
			best = {"uid": uid, "chance": chance}
	return best


static func passage_access(board: KTEngine, side: String, opener: String, steps: Array, follow_up: Dictionary) -> Dictionary:
	var features: Dictionary = board.state["map"].get("passage_features", {})
	var best := {}
	for step: Dictionary in steps:
		var id: String = step.get("target", "")
		if step["kind"] not in KTEngine.TERRAIN_ACTIONS or not features.has(id):
			continue
		var gate: Dictionary = features[id]
		var closing: bool = step.get("close", false)
		if closing == gate["open"]:
			continue
		var alternate := board.copy_for_ai_estimate()
		KTEngine._set_passage_open(alternate.state["map"], id, closing)
		var opened := alternate if closing else board
		var closed := board if closing else alternate
		var friendly := _passage_beneficiary(opened, closed, gate, side, opener, {} if closing else follow_up)
		var enemy_side := "A" if side == "B" else "B"
		var enemy := _passage_beneficiary(opened, closed, gate, enemy_side, "", {})
		var net := float(friendly.get("value", 0.0)) - float(enemy.get("value", 0.0)) * 0.8
		var protection := 0.0
		if closing:
			# Only credit fire denied against teammates. The actor's own exposure is scored separately.
			protection = _denied_fire(opened, closed, enemy_side, opener) - _denied_fire(opened, closed, side, opener)
			net = -net + protection - 0.15
		if best.is_empty() or absf(net) > absf(float(best["net"])):
			best = {"passage_id": id, "net": net, "friendly": friendly, "enemy": enemy,
				"close": closing, "protection": protection}
	return best


static func _denied_fire(opened: KTEngine, closed: KTEngine, side: String, acting: String) -> float:
	for shooter: Dictionary in opened.state["operatives"]:
		if shooter["side"] != side or not shooter["ready"] or shooter["uid"] == acting or not opened._on_board(shooter):
			continue
		for target: Dictionary in opened.state["operatives"]:
			if target["side"] == side or target["uid"] == acting or not opened._on_board(target):
				continue
			for weapon: Dictionary in opened.get_usable_ranged_weapons(shooter):
				if KTGeometry.evaluate_shot(shooter, target, weapon, opened.state)["valid"] and not KTGeometry.evaluate_shot(shooter, target, weapon, closed.state)["valid"]:
					return 1.25
	return 0.0


static func _passage_beneficiary(board: KTEngine, closed: KTEngine, gate: Dictionary, side: String,
		opener: String, follow_up: Dictionary) -> Dictionary:
	var tp := int(board.state["tp"])
	var rect: Rect2 = gate["blocker"]["rect"]
	var center := rect.get_center()
	var axis := int(gate["axis"])
	var actors: Array = board.state["operatives"].filter(func(op):
		return op["side"] == side and board._on_board(op))
	actors.sort_custom(func(a, b): return a["pos"].distance_squared_to(center) < b["pos"].distance_squared_to(center))
	var best := {}
	for op: Dictionary in actors.slice(0, 2):
		var when := tp if op["ready"] and op["uid"] != opener else tp + 1
		if when > 4:
			continue
		var origin: Vector2 = op["pos"]
		var reach := board.get_effective_move_inches(op, "reposition")
		if origin.distance_to(center) + 1.0 >= reach:
			continue
		for objective: Dictionary in board.state["map"]["objectives"]:
			if follow_up.get("goal") == objective["id"] and float(follow_up.get("net_vp", 0.0)) > 0.0:
				continue
			var point: Vector2 = objective["pos"]
			var status: Dictionary = board.state["objectives_state"][objective["id"]]
			if status["secured_by"] == side and status["controlled_by"] == side:
				continue
			if (origin[axis] - center[axis]) * (point[axis] - center[axis]) >= 0.0:
				continue
			var open_cost := INF
			var closed_cost := INF
			var control_reach := 1.0 + 0.787 + float(op["base_radius"]) - 0.05
			var landings: Array[Vector2] = [point, point.move_toward(center, control_reach)]
			for index in range(8):
				landings.append(point + Vector2.RIGHT.rotated(index * TAU / 8.0) * control_reach)
			var projected := op.duplicate()
			for landing: Vector2 in landings:
				projected["pos"] = landing
				var through: Array[Vector2] = [origin, center, landing]
				var across := KTGeometry.validate_move_path(through, op, "reposition", reach, board.state)
				if across["ok"] and board._op_contests_objective(projected, objective):
					open_cost = minf(open_cost, float(across["cost"]))
				if closed._op_contests_objective(projected, objective):
					closed_cost = minf(closed_cost, _closed_route_cost(closed, op, origin, landing, reach))
			if not is_finite(open_cost) or closed_cost <= open_cost + 0.8:
				continue
			var saved_ap := (2 if gate["kind"] == "breach" else 1) if not is_finite(closed_cost) else 0
			var value := (0.65 + 0.4 * saved_ap) * (1.0 if when == tp else 0.8)
			if value > float(best.get("value", 0.0)):
				best = {"uid": op["uid"], "objective_id": objective["id"], "tp": when, "value": value,
					"estimated_ap_saved": saved_ap, "move_inches": open_cost}
	return best


static func _closed_route_cost(board: KTEngine, op: Dictionary, origin: Vector2, landing: Vector2, reach: float) -> float:
	if origin.distance_to(landing) > reach:
		return INF
	var direct: Array[Vector2] = [origin, landing]
	var result := KTGeometry.validate_move_path(direct, op, "reposition", reach, board.state)
	if result["ok"]:
		return float(result["cost"])
	var middle := origin.lerp(landing, 0.5)
	var across := origin.direction_to(landing).orthogonal()
	var best := INF
	for offset: float in [-2.0, -1.0, 1.0, 2.0]:
		var path: Array[Vector2] = [origin, middle + across * offset, landing]
		result = KTGeometry.validate_move_path(path, op, "reposition", reach, board.state)
		if result["ok"]:
			best = minf(best, float(result["cost"]))
	return best
## Bounded lookahead for contested objectives. All actions run on estimates.

const AI := preload("res://src/core/kt_ai_interface.gd")
const Combat := preload("res://src/core/kt_deathwatch_combat_ai.gd")
const Routes := preload("res://src/core/kt_ai_routes.gd")
const MOVES := ["reposition", "dash", "charge", "fall_back"]
const ACTORS_PER_GOAL := 2
const PREPARATION_LIMIT := 2


const Response := preload("res://src/core/kt_ai_enemy_response.gd")
const MAX_ATTACKS := 2
const MAX_CONTESTS := 2


static func evaluate(projected: KTEngine, actor: Dictionary, replies: Array, score: Callable, waits := {}, ratings := {}) -> Dictionary:
	var own: String = actor["side"]
	var uid: String = actor["uid"]
	var tp: int = projected.state["tp"]
	var after := projected.copy_for_ai_estimate()
	after.state["mode"] = "hotseat"
	after.end_operative_activation()
	if not _ready_window(after, tp):
		return {}
	var baseline: float = score.call(projected, actor)
	var responses: Array[Dictionary] = []
	if after.state["turn_side"] == own:
		responses.append({"board": after, "kind": "none"})
	else:
		# Compare attacks against the actor and a potential scoring teammate.
		_attack_branches(after, uid, replies, responses, 1)
		var allies := waits.keys()
		allies.sort_custom(func(a,b): return waits[a]["risk"] > waits[b]["risk"])
		for ally_uid: String in allies:
			if ally_uid == uid or not after._on_board(after.get_op(ally_uid)):
				continue
			_attack_branches(after,ally_uid,waits[ally_uid]["details"],responses,MAX_ATTACKS)
		var ally := _nearest_scorer(after, own)
		if not ally.is_empty() and not waits.has(ally["uid"]):
			var threats := Response.estimate(after, ally, false, false)
			_attack_branches(after, ally["uid"], threats["details"], responses, MAX_ATTACKS)
		_attack_branches(after, uid, replies, responses, MAX_ATTACKS)
		var contests: Array = []
		_best_objective(after, uid, false, score, contests)
		contests.sort_custom(func(a, b): return a["value"] < b["value"])
		for contest: Dictionary in contests.slice(0, MAX_CONTESTS):
			responses.append({"board": contest["board"], "kind": "objective",
				"objective": contest["goal"], "enemy_uid": contest["uid"]})
		if responses.is_empty():
			var idle := _play_reply(after, uid, {}, false)
			if idle != null:
				responses.append({"board": idle, "kind": "idle"})

	var outcomes: Array[Dictionary] = []
	for response in responses:
		var result := _rollout(response, uid, own, tp, score, baseline, waits, ratings)
		if not result.is_empty():
			outcomes.append(result)
	if outcomes.is_empty():
		return {}
	outcomes.sort_custom(func(a, b): return a["net_vp"] < b["net_vp"])
	var worst := outcomes[0].duplicate(true)
	worst["branches"] = outcomes
	return worst


static func _nearest_scorer(board: KTEngine, side: String) -> Dictionary:
	var best := {}
	var distance := INF
	for op: Dictionary in board.state["operatives"]:
		if op["side"] != side or not op["ready"] or not board._on_board(op):
			continue
		for point: Dictionary in board.state["map"]["objectives"]:
			var d: float = op["pos"].distance_squared_to(point["pos"])
			if d < distance:
				distance = d
				best = op
	return best


static func _attack_branches(board: KTEngine, victim: String, replies: Array, results: Array, limit: int) -> void:
	for reply: Dictionary in replies:
		if results.size() >= limit:
			break
		if reply["window"] == "guard" or reply.get("conditional", false):
			continue
		if results.any(func(r): return r.get("victim") == victim and r.get("enemy_uid") == reply["uid"]):
			continue
		var branch := _play_reply(board, victim, reply, false)
		if branch != null:
			results.append({"board": branch, "kind": "attack", "victim": victim, "enemy_uid": reply["uid"]})


static func _ready_window(board: KTEngine, tp: int) -> bool:
	return int(board.state["tp"]) == tp and AI._window(board, board.state["turn_side"], false) == "activate"


# Stop before the last activation advances the TP. Score remaining control on a copy,
# with no access to an unrevealed enemy primary or tactical objective.
static func follow_through(loss: float, rating: float, gate_risk: float) -> float:
	return (1.0-loss)*clampf(1.0+minf(0,rating)/12.0-gate_risk/16.0,0.0,1.0)


static func _rollout(reply: Dictionary, uid: String, own: String, tp: int, score: Callable, baseline: float, waits := {}, ratings := {}) -> Dictionary:
	var board: KTEngine = reply["board"]
	var discount := 0.0
	var team: Array[Dictionary] = []
	var sequence: Array[Dictionary] = []
	for ply in range(3):
		if not str(board.state["active_op_uid"]).is_empty():
			var next := board.copy_for_ai_estimate()
			next.end_operative_activation()
			if not _ready_window(next, tp):
				break
			board = next
		if not _ready_window(board, tp):
			break
		var friendly: bool = board.state["turn_side"] == own
		var best := _best_objective(board, uid, friendly, score)
		if best.is_empty():
			if board.count_ready_operatives(board.state["turn_side"]) == 0:
				board.pass_counteract(board.state["turn_side"])
				continue
			break
		if friendly and waits.has(best["uid"]):
			var runner := board.get_op(best["uid"])
			var threats: Dictionary = waits[best["uid"]]
			var removed := {}
			for threat: Dictionary in threats["details"]:
				var enemy := board.get_op(threat["uid"])
				if not board._on_board(enemy):
					removed[threat["uid"]] = true
			var loss := preload("res://src/core/kt_ai_exchange.gd").loss_probability(runner["wounds_cur"],threats["details"],removed)
			var key := [best["uid"],best["goal"]]
			var confidence := follow_through(loss,ratings.get(key,-6.0),threats.get("gate_risk",0.0))
			var gain := float(best["value"])-float(score.call(board,board.get_op(uid)))
			discount += maxf(0,gain)*(1.0-confidence)
		board = best["board"]
		var task := {"uid": best["uid"], "goal": best["goal"]}
		sequence.append(task)
		if friendly:
			team.append(task)
			if team.size() == 2:
				break
	var first: Dictionary = team[0] if not team.is_empty() else {}
	var totals := board.copy_for_ai_estimate()
	totals._score_key_op_end_of_tp()
	var points := {}
	for side in ["A", "B"]:
		points[side] = totals.op_vp(side, "key") - board.op_vp(side, "key")
	var control := {}
	for id in board.state["objectives_state"]:
		var status: Dictionary = board.state["objectives_state"][id]
		control[id] = [status["controlled_by"], status["secured_by"]]
	return {"uid": first.get("uid", ""), "goal": first.get("goal", ""), "reply": reply["kind"],
		"reply_goal": reply.get("objective", ""), "enemy_uid": reply.get("enemy_uid", ""),
		"victim": reply.get("victim", ""), "sequence": sequence, "team": team,
		"key_gain": points, "control": control, "net_vp": float(score.call(board, board.get_op(uid))) - baseline - discount}


static func _play_reply(board: KTEngine, defender_uid: String, threat: Dictionary, finish := true) -> KTEngine:
	var side: String = board.state["turn_side"]
	if threat.get("window") == "vox":
		return null
	if threat.is_empty() and board.count_ready_operatives(side) == 0:
		var branch := board.copy_for_ai_estimate()
		branch.pass_counteract(side)
		return branch
	for candidate: Dictionary in board.state["operatives"]:
		if candidate["side"] != side or not board._on_board(candidate) or (threat.has("uid") and candidate["uid"] != threat["uid"]):
			continue
		if not board.can_operative_be_selected_for_turn(candidate)["ok"]:
			continue
		var branch := board.copy_for_ai_estimate()
		var enemy := branch.get_op(candidate["uid"])
		if not _activate(branch, enemy, "engage"):
			continue
		for step: Dictionary in threat.get("_prep", []):
			if not _prepare(branch, enemy, step):
				return null
		if threat.get("delayed_guard",false):
			if not branch.execute_guard(enemy["uid"],threat["weapon_id"])["ok"]:
				return null
		elif not threat.is_empty():
			var defender := branch.get_op(defender_uid)
			if not _can_attack(branch, enemy, defender, threat):
				return null
			# Risk already prices the damage. Here it only changes the projected board and objective control.
			defender["wounds_cur"] = maxi(0, int(defender["wounds_cur"]) - roundi(threat["damage"]))
			if int(defender["wounds_cur"]) == 0:
				defender["incapacitated"] = true
				defender["killed_by"] = enemy["uid"]
			branch.recalculate_objectives_and_kills()
		if finish:
			branch.end_operative_activation()
		return branch
	return null


static func _can_attack(board: KTEngine, enemy: Dictionary, defender: Dictionary, threat: Dictionary) -> bool:
	var available := board.get_available_actions(enemy)
	if str(threat["kind"]).ends_with("fight"):
		return available["fight"]["enabled"] and defender in board.fight_targets(enemy)
	if not available["shoot"]["enabled"]:
		return false
	for weapon: Dictionary in board.get_usable_ranged_weapons(enemy):
		if weapon["id"] == threat["weapon_id"] and board.shooting_action_cost(enemy, weapon) <= int(enemy["ap_left"]):
			return KTGeometry.evaluate_shot(enemy, defender, weapon, board.state, enemy["pos"])["valid"]
	return false


static func _best_objective(board: KTEngine, perspective: String, maximize: bool, score: Callable, alternatives: Array = []) -> Dictionary:
	var side: String = board.state["turn_side"]
	var baseline: float = score.call(board, board.get_op(perspective))
	var best := {"value": baseline}
	for goal: Dictionary in board.state["map"]["objectives"]:
		var status: Dictionary = board.state["objectives_state"][goal["id"]]
		if status["secured_by"] == side and status["controlled_by"] == side:
			continue
		var local := {"value": baseline}
		var nearby: Array[Dictionary] = []
		for op: Dictionary in board.state["operatives"]:
			if op["side"] != side or not board._on_board(op) or not board.can_operative_be_selected_for_turn(op)["ok"]:
				continue
			var distance: float = op["pos"].distance_to(goal["pos"])
			var exit := KTGeometry.teleport_destination(op["pos"], board.state)
			if not exit.is_empty():
				distance = minf(distance, (exit["pos"] as Vector2).distance_to(goal["pos"]))
			var move_reach := maxf(board.get_effective_move_inches(op, "charge"), board.get_effective_move_inches(op, "reposition"))
			var dash_reach := board.get_effective_move_inches(op, "dash")
			if distance <= move_reach + dash_reach + float(op["base_radius"]) + 1.787:
				nearby.append({"uid": op["uid"], "distance": distance})
		nearby.sort_custom(func(a, b): return a["distance"] < b["distance"])
		for entry: Dictionary in nearby.slice(0, ACTORS_PER_GOAL):
			if _secured(local, goal["id"], side):
				break
			var branch := board.copy_for_ai_estimate()
			var op := branch.get_op(entry["uid"])
			if _activate(branch, op, "conceal"):
				_search_goal(branch, op, goal, PREPARATION_LIMIT, perspective, maximize, score, local)
		if local.has("board"):
			alternatives.append(local)
			if (local["value"] > best["value"] if maximize else local["value"] < best["value"]):
				best = local
	return best if best.has("board") else {}


static func _secured(best: Dictionary, id: String, side: String) -> bool:
	if not best.has("board"):
		return false
	var status: Dictionary = best["board"].state["objectives_state"][id]
	return status["controlled_by"] == side and status["secured_by"] == side


static func _search_goal(board: KTEngine, op: Dictionary, goal: Dictionary, depth: int,
		perspective: String, maximize: bool, score: Callable, best: Dictionary) -> void:
	var available := board.get_available_actions(op)
	if board._op_contests_objective(op, goal):
		var settlement := board
		if available["secure"]["enabled"] and available["secure"]["obj_id"] == goal["id"]:
			var branch := board.copy_for_ai_estimate()
			var rng_before := branch.rng.state
			if branch.execute_secure_objective(op["uid"])["ok"] and branch.rng.state == rng_before \
					and AI._window(branch, op["side"], false) == "action":
				settlement = branch
		var value: float = score.call(settlement, settlement.get_op(perspective))
		var improves: bool = value > float(best["value"]) if maximize else value < float(best["value"])
		if improves:
			best.merge({"board": settlement, "uid": op["uid"], "goal": goal["id"], "value": value}, true)
		# Moving away and returning cannot improve the same capture.
		return
	if depth == 0 or int(op["ap_left"]) <= 0:
		return

	for kind: String in KTEngine.TERRAIN_ACTIONS:
		var entry: Dictionary = available.get(kind, {})
		if entry.get("enabled", false) and int(op["ap_left"]) > int(entry["cost"]):
			for gate_id: String in entry["targets"]:
				if not board.state["map"]["passage_features"][gate_id]["open"]:
					_search_step(board, op, goal, depth, perspective, maximize, score, best,
						{"kind":kind,"target":gate_id})
	var pos: Vector2 = goal["pos"]
	var distance := (op["pos"] as Vector2).distance_to(pos)
	var at_pad := not KTGeometry.teleport_destination(op["pos"], board.state).is_empty()
	var control_reach := float(op["base_radius"]) + 1.787
	for kind: String in MOVES:
		if _secured(best, goal["id"], op["side"]):
			return
		if not available[kind]["enabled"]:
			continue
		if depth == 1 and not at_pad and distance > board.get_effective_move_inches(op, kind) + control_reach:
			continue
		var found := Routes.routes(board, op, kind, [pos], false)
		found.sort_custom(func(a, b): return (a["landing"] as Vector2).distance_squared_to(pos) < (b["landing"] as Vector2).distance_squared_to(pos))
		for route: Dictionary in found.slice(0, 1):
			_search_step(board, op, goal, depth, perspective, maximize, score, best,
				{"kind": "move", "move_type": kind, "waypoints": route["waypoints"], "teleport": route["teleport"]})


static func _search_step(board: KTEngine, op: Dictionary, goal: Dictionary, depth: int,
		perspective: String, maximize: bool, score: Callable, best: Dictionary, step: Dictionary) -> void:
	var branch := board.copy_for_ai_estimate()
	var actor := branch.get_op(op["uid"])
	if _prepare(branch, actor, step):
		_search_goal(branch, actor, goal, depth - 1, perspective, maximize, score, best)


static func _activate(board: KTEngine, op: Dictionary, order: String) -> bool:
	if not board.can_operative_be_selected_for_turn(op)["ok"]:
		return false
	var previous := board.rng.state
	var result := board.activate_operative(op["uid"], order if op["ready"] else op["order"], Combat.clear_activation_poison(board, op))
	return result["ok"] and previous == board.rng.state and AI._window(board, op["side"], false) == "action"


static func _prepare(board: KTEngine, op: Dictionary, step: Dictionary) -> bool:
	var previous := board.rng.state
	var result := AI._estimate_movement_step(board, op, step)
	return result["ok"] and previous == board.rng.state and AI._window(board, op["side"], false) == "action"
