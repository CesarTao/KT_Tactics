extends RefCounted
## Local Deathwatch policy for safe advancement, score and denial.

const MOVE_KINDS := ["reposition", "dash", "fall_back"]
const LOOKAHEAD_CANDIDATES := 8
const SECURE_VALUE := 20.0
const Combat := preload("res://src/core/kt_deathwatch_combat_ai.gd")


static func select_operative(engine: KTEngine, side: String, fallback: Dictionary, intent: Dictionary = {}) -> Dictionary:
	if fallback.is_empty():
		return fallback
	var tp: int = engine.state["tp"]
	if tp == 2:
		var assignments := _assign_objectives(engine, side)
		if not assignments.is_empty():
			var uid: String = assignments.keys()[0]
			if _priority(engine, intent) == "hunt":
				var op := engine.get_op(uid)
				var conceal := _activation_preview(engine, op, "conceal")
				var alternatives := plan(engine, conceal)
				var engage := _activation_preview(engine, op, "engage")
				if not _early_hunt_shot(engine, engage, alternatives.get("candidates", [])).is_empty():
					return {"uid": uid, "order": "engage"}
			return {"uid": uid, "order": "conceal"}
	if tp == 1:
		if not engine.get_op(fallback["uid"])["ready"]:
			return {}
		return {"uid": fallback["uid"], "order": "conceal"}
	if tp >= 3 and engine.get_op(fallback["uid"])["ready"]:
		return _select_late_operative(engine, side, fallback, _priority(engine, intent))
	return fallback


static func plan(engine: KTEngine, op: Dictionary, intent: Dictionary = {}) -> Dictionary:
	var tp: int = engine.state["tp"]
	if engine.state["active_is_counteract"]:
		return {}
	if tp >= 3:
		return _late_plan(engine, op, _priority(engine, intent))
	var acts := engine.get_available_actions(op)
	var origin: Vector2 = op["pos"]
	var already_secured: bool = op["actions_taken"].has("secure")
	var objective := _advance_objective(engine, op) if tp == 1 else _assign_objectives(engine, op["side"]).get(op["uid"], {}) as Dictionary
	if objective.is_empty() and not already_secured:
		return {}
	var goal: Vector2 = objective.get("pos", origin)
	var threats := _threats(engine, op["side"])
	var options: Array[Dictionary] = []
	var secure_now: bool = tp == 2 and not objective.is_empty() and acts["secure"]["enabled"] and acts["secure"]["obj_id"] == objective["id"]
	var stay := {"kind": "secure", "objective_id": objective["id"]} if secure_now else {"kind": "end"}
	options.append(_candidate(engine, op, threats, stay, origin, secure_now, goal, 0.0, tp == 1))
	for kind: String in MOVE_KINDS:
		if not acts[kind]["enabled"]:
			continue
		var ap_after := int(op["ap_left"]) - int(acts[kind]["cost"])
		for route: Dictionary in routes(engine, op, kind, goal):
			var landing: Vector2 = route["landing"]
			var projected := op.duplicate()
			projected["pos"] = landing
			if tp == 1 and _touches_objective(engine, projected):
				continue
			var secures := false
			if tp == 2 and not already_secured and not objective.is_empty():
				secures = _can_secure_after_move(engine, op, projected, objective, ap_after)
			var action := {"kind": "move", "move_type": kind, "waypoints": route["waypoints"], "teleport": route["teleport"]}
			options.append(_candidate(engine, projected, threats, action, origin, secures, goal, route["cost"], tp == 1))

	options.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if tp == 1 and (a["immediate_risk"] == 0.0) != (b["immediate_risk"] == 0.0):
			return a["immediate_risk"] == 0.0
		return a["score"] > b["score"])
	var avoid_open_shots: bool = tp == 1 and options[0]["immediate_risk"] == 0.0
	var shortlist := options.slice(0, LOOKAHEAD_CANDIDATES)
	# Keep the option to stay for comparison even when many nearby moves look promising.
	for candidate: Dictionary in options:
		if candidate["action"]["kind"] != "move":
			if not shortlist.has(candidate):
				shortlist.append(candidate)
			break
	var chosen: Dictionary = {}
	for candidate: Dictionary in shortlist:
		if avoid_open_shots and candidate["immediate_risk"] > 0.0:
			continue
		var projected := op.duplicate()
		projected["pos"] = candidate["landing"]
		var future := _response_risk(engine, projected, threats)
		candidate["response_risk"] = future
		candidate["score"] -= future * (1.25 if tp == 1 else 0.65)
		if chosen.is_empty() or candidate["score"] > chosen["score"]:
			chosen = candidate
	if tp == 2 and not already_secured and _priority(engine, intent) == "hunt":
		var attack := _early_hunt_shot(engine, op, options)
		if not attack.is_empty():
			chosen = _candidate(engine, op, threats, attack, origin, false, goal, 0.0, false)
			chosen["response_risk"] = _response_risk(engine, op, threats)
			options.append(chosen)
	return {"objective_id": objective.get("id", ""), "chosen": chosen, "candidates": options}


static func _priority(engine: KTEngine, intent: Dictionary) -> String:
	if intent.get("tp") == engine.state["tp"] and intent.get("priority") in ["objectives", "hunt", "protect"]:
		return intent["priority"]
	return ""


static func _early_hunt_shot(engine: KTEngine, op: Dictionary, alternatives: Array) -> Dictionary:
	for option: Dictionary in alternatives:
		if option["secures"]:
			return {}
	var shot := Combat.best_shot(engine, op)
	if shot.is_empty():
		return {}
	var target := engine.get_op(shot["target_uid"])
	var wounds: int = target["wounds_cur"]
	var wounds_max: int = target["wounds_max"]
	var injures: bool = target["ready"] and wounds * 2 >= wounds_max and (float(wounds) - float(shot["damage"])) * 2.0 < float(wounds_max)
	if not shot["lethal"] and not injures:
		return {}
	var threats := _threats(engine, op["side"])
	if shot["lethal"]:
		threats = threats.filter(func(threat): return threat["uid"] != target["uid"])
	var danger := _immediate_risk(engine, op, threats) + _response_risk(engine, op, threats)
	return shot if danger < float(op["wounds_cur"]) * 0.45 else {}


static func _activation_preview(engine: KTEngine, op: Dictionary, order: String) -> Dictionary:
	var projected := op.duplicate()
	projected["order"] = order
	projected["actions_taken"] = []
	projected["ap_left"] = engine._op_apl(op)
	projected["shoot_count"] = 0
	projected["fight_count"] = 0
	projected["moved_reposition_or_charge"] = false
	projected["heavy_fired_this_activation"] = false
	projected["heavy_dash_only_fired"] = false
	projected["heavy_reposition_only_fired"] = false
	return projected


static func _select_late_operative(engine: KTEngine, side: String, fallback: Dictionary, priority: String) -> Dictionary:
	var best := fallback
	var best_score := 0.0
	for op: Dictionary in engine.state["operatives"]:
		if op["side"] != side or not op["ready"] or not engine._on_board(op) or not engine.can_operative_be_selected_for_turn(op)["ok"]:
			continue
		var projected := _activation_preview(engine, op, "conceal")
		var proposal := _late_plan(engine, projected, priority)
		var chosen: Dictionary = proposal.get("chosen", {})
		var score: float = float(chosen.get("score", 0.0)) - float(proposal.get("stay_score", 0.0))
		# Don't spend an early activation merely to wait at a safe position.
		if not chosen.is_empty() and chosen["action"]["kind"] != "end" and score > best_score:
			best = {"uid": op["uid"], "order": "conceal"}
			best_score = score
		if op["op_id"] == "dw_headhunter":
			var ambush := _best_headtaker_charge(engine, projected, priority)
			if float(ambush.get("value", 0.0)) > best_score:
				best = {"uid": op["uid"], "order": "conceal"}
				best_score = ambush["value"]
		projected["order"] = "engage"
		var attack := _best_attack(engine, projected, priority)
		if not attack.is_empty():
			var hp := float(op["wounds_cur"])
			var risk := _immediate_risk(engine, projected, _threats(engine, side))
			var stake := float(proposal.get("hold_value", 0.0)) + float(_dominate_stake(engine, op)) * 5.0
			var attack_score: float = attack["value"] - risk * (0.25 + stake / maxf(3.0, hp))
			if attack_score > best_score:
				best = {"uid": op["uid"], "order": "engage"}
				best_score = attack_score
	# A safe carrier or anchor can wait while other activations still have useful options.
	if best_score <= 0.0 and _dominate_stake(engine, engine.get_op(best["uid"])) > 0:
		return {"uid": best["uid"], "order": "conceal"}
	return best


static func combat_choice(engine: KTEngine, op: Dictionary, plan: Dictionary, intent: Dictionary) -> Dictionary:
	var priority := _priority(engine, intent)
	var attack := _best_attack(engine, op, priority)
	if plan.is_empty():
		return attack.get("action", {})
	var chosen: Dictionary = plan["chosen"]
	if not attack.is_empty():
		var opportunity: float = chosen["score"] - float(plan["stay_score"])
		if attack["value"] > opportunity:
			return attack["action"]
	if chosen["action"]["kind"] == "end" and chosen["immediate_risk"] == 0.0:
		return Combat.guard_action(engine, op)
	return {}


static func final_combat_or_wait(engine: KTEngine, op: Dictionary, intent: Dictionary) -> Dictionary:
	var priority := _priority(engine, intent)
	var attack := _best_attack(engine, op, priority)
	if not attack.is_empty():
		return attack["action"]
	var acts := engine.get_available_actions(op)
	var origin: Vector2 = op["pos"]
	var threats := _threats(engine, op["side"])
	var best := {}
	var best_score := 0.0
	for enemy: Dictionary in engine.state["operatives"]:
		if enemy["side"] == op["side"] or not engine._on_board(enemy):
			continue
		var point: Vector2 = enemy["pos"]
		if acts["charge"]["enabled"] and int(op["ap_left"]) > 1:
			var damage := Combat.melee_value(engine,op, enemy)
			var charge_value := _attack_value(engine, op, enemy, damage, damage >= float(enemy["wounds_cur"]), priority)
			if charge_value > best_score:
				for route: Dictionary in _charge_routes(engine, op, enemy):
					var projected := op.duplicate()
					projected["pos"] = route["landing"]
					var risk := _immediate_risk(engine, projected, threats)
					var score := charge_value - risk * 0.25 - float(route["cost"]) * 0.035
					if score > best_score:
						best = {"kind": "move", "move_type": "charge", "waypoints": route["waypoints"], "teleport": route["teleport"]}
						best_score = score
		if origin.distance_to(point) < 0.1:
			continue
		for kind: String in ["reposition", "dash", "fall_back"]:
			if not acts[kind]["enabled"] or int(op["ap_left"]) <= int(acts[kind]["cost"]):
				continue
			var landings := routes(engine, op, kind, point)
			landings.sort_custom(func(a, b): return a["landing"].distance_to(point) < b["landing"].distance_to(point))
			for route: Dictionary in landings.slice(0, 5):
				var projected := op.duplicate()
				projected["pos"] = route["landing"]
				projected["ap_left"] -= int(acts[kind]["cost"])
				projected["actions_taken"] = op["actions_taken"] + [kind]
				projected["moved_reposition_or_charge"] = op["moved_reposition_or_charge"] or kind in ["reposition", "fall_back"]
				var option := _best_attack(engine, projected, priority)
				var score := float(option.get("value", 0.0)) - _immediate_risk(engine, projected, threats) * 0.25 - float(route["cost"]) * 0.035
				if score > best_score:
					best = {"kind": "move", "move_type": kind, "waypoints": route["waypoints"], "teleport": route["teleport"]}
					best_score = score
	if not best.is_empty():
		return best
	var guard := Combat.guard_action(engine, op)
	return {"kind": "end"} if guard.is_empty() else guard


static func _charge_routes(engine: KTEngine, op: Dictionary, enemy: Dictionary, around_cover := false) -> Array[Dictionary]:
	var start: Vector2 = op["pos"]
	var point: Vector2 = enemy["pos"]
	var limit := engine.get_effective_move_inches(op, "charge")
	var contact := float(op["base_radius"]) + float(enemy["base_radius"]) + 0.45
	var mobile := KTCombat.has_chapter_tactic(engine.state["sides"][op["side"]], op, "mobile")
	var candidates: Array[Dictionary] = []
	if start.distance_to(point) > limit + contact:
		return candidates
	for angle: float in [0.0, 0.55, -0.55, 1.1, -1.1, 1.55, -1.55]:
		var landing := point + (start - point).normalized().rotated(angle) * contact
		var path: Array[Vector2] = [start, landing]
		var check := KTGeometry.validate_move_path(path, op, "charge", limit, engine.state, mobile)
		if check["ok"] and check["engaged_enemies"].has(enemy):
			candidates.append(_route(landing, path, check, false))
	if candidates.is_empty() and around_cover:
		for route: Dictionary in routes(engine, op, "charge", point):
			if enemy in KTGeometry.is_in_enemy_control_range(op, route["landing"], engine.state):
				candidates.append(route)
	return candidates


static func _best_attack(engine: KTEngine, op: Dictionary, priority: String) -> Dictionary:
	var best := _best_headtaker_charge(engine, op, priority)
	var shot := Combat.best_shot(engine, op, func(target: Dictionary, option: Dictionary) -> float:
		return _attack_value(engine, op, target, option["damage"], option["lethal"], priority))
	if not shot.is_empty():
		var target := engine.get_op(shot["target_uid"])
		var value := _attack_value(engine, op, target, shot["damage"], shot["lethal"], priority)
		if value > float(best.get("value", 0.0)):
			best = {"value": value, "action": shot}
	if engine.get_available_actions(op)["fight"]["enabled"]:
		for enemy: Dictionary in KTGeometry.is_in_enemy_control_range(op, op["pos"], engine.state):
			var damage := Combat.melee_value(engine,op, enemy)
			if damage <= 0.0:
				continue
			var value := _attack_value(engine, op, enemy, damage, damage >= float(enemy["wounds_cur"]), priority)
			if value > float(best.get("value", 0.0)):
				best = {"value": value, "action": {"kind": "fight", "target_uid": enemy["uid"]}}
	return best


static func _best_headtaker_charge(engine: KTEngine, op: Dictionary, priority: String) -> Dictionary:
	if op["op_id"] != "dw_headhunter" or op["order"] != "conceal":
		return {}
	var actions := engine.get_available_actions(op)
	if not actions["charge"]["enabled"] or int(op["ap_left"]) <= int(actions["charge"]["cost"]):
		return {}
	var unseen: Array = op.get("dw_headtaker_unseen", []) if engine.state["active_op_uid"] == op["uid"] else engine.headtaker_unseen_targets(op)
	var best := {}
	for uid: String in unseen:
		var target := engine.get_op(uid)
		if target.is_empty() or not engine._on_board(target):
			continue
		var damage := Combat.headtaker_strike_value(op, target)
		var kill := damage >= float(target["wounds_cur"])
		var value := _attack_value(engine, op, target, damage, kill, priority)
		if value <= float(best.get("value", 0.0)):
			continue
		var threats := _threats(engine, op["side"])
		if kill:
			threats = threats.filter(func(threat): return threat["uid"] != uid)
		for route: Dictionary in _charge_routes(engine, op, target, true):
			var projected := op.duplicate()
			projected["pos"] = route["landing"]
			var score := value - _immediate_risk(engine, projected, threats) * 0.25 - float(route["cost"]) * 0.035
			if score > float(best.get("value", 0.0)):
				best = {"value": score, "action": {"kind": "move", "move_type": "charge", "waypoints": route["waypoints"]}}
	return best


static func _attack_value(engine: KTEngine, op: Dictionary, target: Dictionary, damage: float, lethal: bool, priority: String) -> float:
	var side: String = op["side"]
	var enemy: String = target["side"]
	var tp: int = engine.state["tp"]
	var hp := maxf(1.0, float(target["wounds_cur"]))
	var probability := clampf(damage / hp * (0.80 if lethal else 0.45), 0.0, 0.95)
	var progress := engine.get_kill_score_progress(side)
	var grade: int = progress["grade"]
	var next_grade := KTEngine.kill_op_grade(progress["kills"] + 1, progress["starting_count"])
	var kill_vp := next_grade - grade
	var denial := 0
	if tp == 4:
		var enemy_grade: int = engine.get_kill_score_progress(enemy)["grade"]
		kill_vp += int(next_grade > enemy_grade) - int(grade > enemy_grade)
		denial += int(grade < enemy_grade) - int(next_grade < enemy_grade)
	var tac_vp := 0
	if engine.tac_op_of(side) == "dominate":
		var room := clampi(6 - engine.op_vp(side, "tac"), 0, 3)
		for carrier: Dictionary in engine.state["operatives"]:
			if carrier["side"] == side and not carrier["incapacitated"]:
				room -= int(carrier.get("dominate_tokens", 0))
		tac_vp = clampi(room, 0, 2 if int(target["wounds_max"]) >= 12 else 1)
	if engine.state["sides"][enemy].get("tac_revealed", false):
		denial += _dominate_stake(engine, target)
	var kill_value := _potential_vp(engine, side, "kill", kill_vp)
	var tac_value := _potential_vp(engine, side, "tac", tac_vp)
	var control_value := maxf(0.0, _key_delta(engine, _key_projection(engine, target, target), _key_projection(engine, target), side))
	var points := probability * (5.0 * float(kill_value + tac_value) + 3.5 * float(denial) + control_value)
	# A healthy enemy with a lethal weapon also matters on TP3 when no immediate VP is available.
	var meaningful_damage := damage >= float(target["wounds_cur"]) - float(target["wounds_max"]) * 0.5
	if tp == 3 and target["ready"] and meaningful_damage:
		points += minf(damage * 0.20, 2.0)
	return points * (1.20 if priority == "hunt" else 1.0)


static func _potential_vp(engine: KTEngine, side: String, op_id: String, gain: int) -> int:
	if engine.state["sides"][side]["primary_op"] != op_id:
		return gain
	var prior := engine.op_vp(side, op_id)
	return gain + ceili(float(prior + gain) / 2.0) - ceili(float(prior) / 2.0)


static func _late_plan(engine: KTEngine, op: Dictionary, priority: String) -> Dictionary:
	var side: String = op["side"]
	var objectives := _ordered_objectives(engine, side)
	var threats := _threats(engine, side)
	var acts := engine.get_available_actions(op)
	var origin: Vector2 = op["pos"]
	var baseline := _key_projection(engine, op, op)
	var without_oper := _key_projection(engine, op)
	var hold_value := maxf(0.0, _key_delta(engine, without_oper, baseline, side))
	var marker_stake := _dominate_stake(engine, op)
	var protected_value := hold_value + float(marker_stake) * 5.0
	var stay := _late_candidate(engine, op, threats, {"kind": "end"}, "", false, 0.0, 0.0, protected_value, priority)
	var options: Array[Dictionary] = [stay]
	var secure_id: String = acts["secure"]["obj_id"]
	if acts["secure"]["enabled"]:
		var secure_gain := _key_delta(engine, baseline, _key_projection(engine, op, op, secure_id), side)
		if secure_gain > 0.0:
			options.append(_late_candidate(engine, op, threats, {"kind": "secure", "objective_id": secure_id},
				secure_id, true, secure_gain, 0.0, protected_value, priority))
	var seen := {}
	for goal: Dictionary in objectives:
		var goal_id: String = goal["id"]
		for kind: String in MOVE_KINDS:
			if not acts[kind]["enabled"]:
				continue
			var ap_after := int(op["ap_left"]) - int(acts[kind]["cost"])
			for route: Dictionary in routes(engine, op, kind, goal["pos"]):
				var landing: Vector2 = route["landing"]
				var key := [kind, landing.snapped(Vector2(0.1, 0.1))]
				if seen.has(key):
					continue
				seen[key] = true
				var projected := op.duplicate()
				projected["pos"] = landing
				var capture := ""
				if not op["actions_taken"].has("secure"):
					for target: Dictionary in engine.state["map"]["objectives"]:
						if engine.state["objectives_state"][target["id"]]["secured_by"] != side \
								and _can_secure_after_move(engine, op, projected, target, ap_after):
							capture = target["id"]
							break
				var gain := _key_delta(engine, baseline, _key_projection(engine, op, projected, capture), side)
				if gain < 0.0 or (is_zero_approx(gain) and protected_value <= 0.0):
					continue
				# Losing a held majority to gain an equal capture does not justify moving away.
				if is_zero_approx(gain) and not capture.is_empty():
					gain = _key_delta(engine, baseline, _key_projection(engine, op, projected), side)
					if gain < 0.0:
						continue
				var move := {"kind": "move", "move_type": kind, "waypoints": route["waypoints"], "teleport": route["teleport"]}
				var candidate := _late_candidate(engine, projected, threats, move, capture if not capture.is_empty() else goal_id,
					not capture.is_empty(), gain, route["cost"], protected_value, priority)
				# Reserve an achievable home point when equally valuable opportunities compete.
				if gain > 0.0 and (capture == objectives[0]["id"] or engine._op_contests_objective(projected, objectives[0])):
					candidate["score"] += 0.25
				options.append(candidate)
	options.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["score"] > b["score"])
	var shortlist := options.slice(0, LOOKAHEAD_CANDIDATES)
	if not shortlist.has(stay):
		shortlist.append(stay)
	var chosen: Dictionary = {}
	for candidate: Dictionary in shortlist:
		var projected := op.duplicate()
		projected["pos"] = candidate["landing"]
		var risk := _response_risk(engine, projected, threats)
		candidate["response_risk"] = risk
		candidate["score"] -= risk * _late_risk_weight(op, protected_value, priority) * 0.8
		if chosen.is_empty() or candidate["score"] > chosen["score"]:
			chosen = candidate
	if chosen["action"]["kind"] == "end" and protected_value <= 0.0:
		return {}
	return {"objective_id": chosen["objective_id"], "chosen": chosen, "candidates": options, "stay_score": stay["score"],
		"marker_stake": marker_stake, "hold_value": hold_value}


static func _late_candidate(engine: KTEngine, projected: Dictionary, threats: Array[Dictionary], action: Dictionary,
		objective_id: String, secures: bool, gain: float, cost: float, protected_value: float, priority: String) -> Dictionary:
	var risk := _immediate_risk(engine, projected, threats)
	var gain_weight := 1.35 if priority == "objectives" else (0.85 if priority == "hunt" else 1.0)
	return {"action": action, "landing": projected["pos"], "objective_id": objective_id,
		"secures": secures,
		"immediate_risk": risk, "gain": gain, "score": gain * gain_weight - risk * _late_risk_weight(projected, protected_value, priority) - cost * 0.035}


static func _late_risk_weight(op: Dictionary, protected_value: float, priority: String) -> float:
	var risk := 0.25 + protected_value / maxf(3.0, float(op["wounds_cur"]))
	return risk * (1.4 if priority == "protect" else 1.0)


static func _dominate_stake(engine: KTEngine, op: Dictionary) -> int:
	var side: String = op["side"]
	var own_tokens := int(op.get("dominate_tokens", 0))
	if own_tokens <= 0 or engine.tac_op_of(side) != "dominate":
		return 0
	var total := 0
	for ally: Dictionary in engine.state["operatives"]:
		if ally["side"] == side and not ally["incapacitated"]:
			total += int(ally.get("dominate_tokens", 0))
	var cap := clampi(6 - engine.op_vp(side, "tac"), 0, 3)
	return mini(cap, total) - mini(cap, total - own_tokens)


static func _key_projection(engine: KTEngine, original: Dictionary, _projected: Dictionary = {}, capture := "") -> Dictionary:
	if engine.mission() == 1 or (capture.is_empty() and _projected == original):
		return engine.secure_gains(capture,original["side"])
	var branch := engine.copy_for_ai_estimate()
	var actor := branch.get_op(original["uid"])
	var side: String = original["side"]
	if _projected.is_empty():
		actor["deployed"] = false
	else:
		actor["pos"] = _projected["pos"]
	branch.recalculate_objectives_and_kills()
	if not capture.is_empty() and KTEngine.Crit.legal(branch,actor,capture):
		var dest := branch.default_unlock(side) if engine.mission() == 8 else ""
		if engine.mission() == KTEngine.Crit.ORB:
			dest = KTEngine.Crit.orb_choice(branch,side,capture)
		if engine.mission() == KTEngine.Crit.DATA:
			dest = KTEngine.Crit.data_options(branch,actor,capture)[0]
		KTEngine.Crit.perform(branch,actor,capture,dest)
	var result := branch.secure_gains()
	result[side] += branch.op_vp(side,"key")-engine.op_vp(side,"key")
	return result


static func _key_delta(engine: KTEngine, before: Dictionary, after: Dictionary, side: String) -> float:
	var other := "B" if side == "A" else "A"
	var gain := _potential_vp(engine, side, "key", after[side]) - _potential_vp(engine, side, "key", before[side])
	return 5.0 * float(gain) + 3.5 * float(before[other] - after[other])


static func _candidate(engine: KTEngine, projected: Dictionary, threats: Array[Dictionary], action: Dictionary,
		origin: Vector2, secures: bool, goal: Vector2, route_cost: float, cautious: bool) -> Dictionary:
	var landing: Vector2 = projected["pos"]
	var progress := origin.distance_to(goal) - landing.distance_to(goal)
	var risk := _immediate_risk(engine, projected, threats)
	# Equally valuable captures favor safety. Raw distance matters for staging positions.
	var value := SECURE_VALUE if secures else progress
	var score := value - risk * (2.5 if cautious else 1.5) - route_cost * 0.025
	return {"action": action, "landing": landing, "secures": secures, "immediate_risk": risk, "score": score}


static func _ordered_objectives(engine: KTEngine, side: String) -> Array:
	var map: Dictionary = engine.state["map"]
	var friendly: Rect2 = map["drop_zone_a"] if side == "A" else map["drop_zone_b"]
	var opposing: Rect2 = map["drop_zone_b"] if side == "A" else map["drop_zone_a"]
	var objectives: Array = map["objectives"].duplicate()
	objectives.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return (KTEngine._dist_to_rect(a["pos"], friendly) - KTEngine._dist_to_rect(a["pos"], opposing)) \
			< (KTEngine._dist_to_rect(b["pos"], friendly) - KTEngine._dist_to_rect(b["pos"], opposing)))
	return objectives


static func _advance_objective(engine: KTEngine, op: Dictionary) -> Dictionary:
	var objectives := _ordered_objectives(engine, op["side"]).slice(0, 2)
	if objectives.is_empty():
		return {}
	for obj: Dictionary in engine.state["map"]["objectives"]:
		if obj["id"] == op.get("dw_opening_objective", ""):
			return obj
	if objectives.size() == 2 and (op["op_id"] == "dw_protector" or op["pos"].distance_to(objectives[1]["pos"]) < op["pos"].distance_to(objectives[0]["pos"])):
		return objectives[1]
	return objectives[0]


static func _assign_objectives(engine: KTEngine, side: String) -> Dictionary:
	var goals := _ordered_objectives(engine, side).slice(0, 2)
	var units: Array[Dictionary] = []
	for op: Dictionary in engine.state["operatives"]:
		var secured_this_activation: bool = op["uid"] == engine.state["active_op_uid"] and op["actions_taken"].has("secure")
		if op["side"] == side and op["ready"] and engine._on_board(op) and not secured_this_activation \
				and engine.disruption_remaining(op) == 0:
			units.append(op)
	var assignments := {}
	for index in range(goals.size()):
		var goal: Dictionary = goals[index]
		if engine.state["objectives_state"][goal["id"]]["secured_by"] == side:
			continue
		var reserve_protector: bool = index == 0 and goals.size() == 2 and engine.state["objectives_state"][goals[1]["id"]]["secured_by"] != side
		var best: Dictionary = {}
		var best_cost := INF
		for op: Dictionary in units:
			if assignments.has(op["uid"]):
				continue
			var distance: float = op["pos"].distance_to(goal["pos"])
			# Keep an available Protector for the centre if another operative is in reach of home.
			if op["op_id"] == "dw_protector":
				if reserve_protector:
					distance += 5.0
				elif index == 1:
					distance -= 5.0
			if op.get("dw_opening_objective", "") == goal["id"]:
				distance -= 2.0
			if distance < best_cost:
				best = op
				best_cost = distance
		if not best.is_empty():
			assignments[best["uid"]] = goal
	return assignments


static func _touches_objective(engine: KTEngine, op: Dictionary) -> bool:
	for obj: Dictionary in engine.state["map"]["objectives"]:
		if engine._op_contests_objective(op, obj):
			return true
	return false


static func _can_secure_after_move(engine: KTEngine, original: Dictionary, projected: Dictionary, goal: Dictionary, ap: int) -> bool:
	var assisted := engine._servo_armed(original)
	if ap < (0 if assisted else 1) or original.get("hoa_intimidated_tp", 0) == engine.state["tp"] \
			or not engine._op_contests_objective(projected, goal):
		return false
	if not assisted and not KTGeometry.is_in_enemy_control_range(projected, projected["pos"], engine.state).is_empty():
		return false
	var side: String = original["side"]
	var other := "B" if side == "A" else "A"
	var current: Dictionary = engine.state["objectives_state"][goal["id"]]
	var ally: int = current["apl_" + side.to_lower()]
	if not engine._op_contests_objective(original, goal):
		ally += engine._op_apl(projected, true)
	var foe: int = current["apl_" + other.to_lower()]
	return ally > foe or (ally == foe and current["controlled_by"] == side)


static func routes(engine: KTEngine, op: Dictionary, kind: String, goal: Vector2) -> Array[Dictionary]:
	var origin: Vector2 = op["pos"]
	var limit := engine.get_effective_move_inches(op, kind)
	var map: Dictionary = engine.state["map"]
	var approach := (goal - origin).angle()
	var points: Array[Vector2] = [goal]
	for i in range(16):
		var ray := Vector2.from_angle(approach + float(i) * TAU / 16.0)
		for distance: float in [0.45, 0.75, 1.0]:
			points.append(origin + ray * limit * distance)
		for radius: float in [1.0, 2.0, 2.75]:
			points.append(goal + ray * radius)
	var bends: Array[Vector2] = []
	for terrain: Dictionary in map["terrains"]:
		var rect: Rect2 = terrain["rect"]
		if KTGeometry.point_to_rect_distance(origin, rect) > limit:
			continue
		var rim := rect.grow(float(op["base_radius"]) + 0.16)
		bends.append_array([rim.position, rim.end, Vector2(rim.position.x, rim.end.y), Vector2(rim.end.x, rim.position.y)])
	for feature: Dictionary in map.get("passage_features", {}).values():
		var rect: Rect2 = feature["blocker"]["rect"]
		if KTGeometry.point_to_rect_distance(origin, rect) > limit:
			continue
		var axis := Vector2.RIGHT if feature["axis"] == 0 else Vector2.DOWN
		var clearance := rect.size.dot(axis) * 0.5 + float(op["base_radius"]) + 0.18
		points.append_array([rect.get_center() + axis * clearance, rect.get_center() - axis * clearance])
		if feature["open"]:
			bends.append(rect.get_center())
	points.append_array(bends)
	bends.sort_custom(func(a: Vector2, b: Vector2) -> bool: return origin.distance_to(a) < origin.distance_to(b))
	var candidates: Array[Dictionary] = []
	var seen := {}
	var mobile := KTCombat.has_chapter_tactic(engine.state["sides"][op["side"]], op, "mobile")
	for point: Vector2 in points:
		var key := point.snapped(Vector2(0.15, 0.15))
		if seen.has(key) or origin.distance_to(point) > limit + 0.001 or origin.distance_to(point) < 0.15:
			continue
		seen[key] = true
		var path: Array[Vector2] = [origin, point]
		var check := KTGeometry.validate_move_path(path, op, kind, limit, engine.state, mobile)
		if not check["ok"] and KTGeometry.is_valid_stand_pos(point, op["base_radius"], op["uid"], engine.state)["ok"]:
			for bend: Vector2 in bends.slice(0, 10):
				if ceilf(origin.distance_to(bend) - 0.0001) + ceilf(bend.distance_to(point) - 0.0001) > limit + 0.04:
					continue
				path = [origin, bend, point]
				check = KTGeometry.validate_move_path(path, op, kind, limit, engine.state, mobile)
				if check["ok"]:
					break
		if check["ok"]:
			candidates.append(_route(point, path, check, false))
	var exit := KTGeometry.teleport_destination(origin, engine.state)
	if not exit.is_empty() and kind in ["reposition", "fall_back"]:
		var center: Vector2 = exit["pos"]
		var landings: Array[Vector2] = [center]
		for i in range(8):
			landings.append(center + Vector2.from_angle(float(i) * TAU / 8.0) * float(exit["radius"]) * 0.8)
		for point: Vector2 in landings:
			var path: Array[Vector2] = [origin, point]
			var check := KTGeometry.validate_move_path(path, op, kind, limit, engine.state, mobile, true)
			if check["ok"]:
				candidates.append(_route(point, path, check, true))
	return candidates


static func _route(landing: Vector2, path: Array[Vector2], check: Dictionary, teleport: bool) -> Dictionary:
	return {"landing": landing, "waypoints": path, "cost": check["cost"], "passage_cost": check.get("passage_cost", 0), "teleport": teleport}


static func _threats(engine: KTEngine, side: String) -> Array[Dictionary]:
	var threats: Array[Dictionary] = []
	for op: Dictionary in engine.state["operatives"]:
		if op["side"] == side or not engine._on_board(op) or (not op["ready"] and not op.get("guard_active", false)):
			continue
		threats.append(op)
	return threats


static func _at_landing(engine: KTEngine, defender: Dictionary) -> Dictionary:
	var state := engine.state.duplicate()
	var actors: Array = state["operatives"].duplicate()
	for index in range(actors.size()):
		if actors[index]["uid"] == defender["uid"]:
			actors[index] = defender
			break
	state["operatives"] = actors
	return state


static func _landing_response(engine: KTEngine, defender: Dictionary, threats: Array[Dictionary], deep: bool) -> float:
	var board := KTEngine.new(1)
	board.state = _at_landing(engine,defender)
	# Omit the projected casualty while retaining spent enemies as physical blockers.
	board.state["operatives"] = board.state["operatives"].filter(func(actor):
		return actor["side"] == defender["side"] or (not actor["ready"] and not actor.get("guard_active",false)) or threats.any(func(t): return t["uid"] == actor["uid"]))
	if deep and board.state["active_op_uid"] == "":
		board.state["turn_side"] = "B" if defender["side"] == "A" else "A"
	return preload("res://src/core/kt_ai_enemy_response.gd").estimate(board,defender,deep,true)["risk"]


static func _immediate_risk(engine: KTEngine, defender: Dictionary, threats: Array[Dictionary]) -> float:
	return 0.0 if threats.is_empty() else _landing_response(engine,defender,threats,false)


static func _response_risk(engine: KTEngine, defender: Dictionary, threats: Array[Dictionary]) -> float:
	if threats.is_empty():
		return 0.0
	return maxf(0.0,_landing_response(engine,defender,threats,true)-_immediate_risk(engine,defender,threats))
