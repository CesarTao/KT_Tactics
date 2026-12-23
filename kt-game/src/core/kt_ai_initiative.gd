extends RefCounted
## Initiative odds and the tactical value of acting before the other side.

const Response := preload("res://src/core/kt_ai_enemy_response.gd")
const Objectives := preload("res://src/core/kt_ai_objective_forecast.gd")
const PASS := -1

static func next_odds(board: KTEngine, side: String) -> Dictionary:
	var own := 0 if side == "A" else 1
	var hands := [board.state["sides"]["A"]["init_cards"], board.state["sides"]["B"]["init_cards"]]
	var previous := 0 if board.state["initiative_side"] == "A" else 1
	var without_cards := 0.0
	var with_cards := 0.0
	var memo := {}
	for a in range(1, 7):
		for b in range(1, 7):
			var node := {"roll": [a, b], "mod": [0, 0], "hands": hands, "previous": previous, "passes": 0, "turn": 0}
			var lead := _leader(node)
			node["turn"] = 1 - lead
			without_cards += float(lead != own)
			with_cards += 1.0 - _odds(node, own, memo)
	return {"lose": with_cards / 36.0, "lose_without_cards": without_cards / 36.0}


static func choose_code(engine: KTEngine, side: String) -> int:
	if engine.mission() in [KTEngine.Crit.CLAIM,KTEngine.Crit.REBOOT]:
		var high := -INF
		var selected := 0
		for n: int in engine.available_codes():
			var id := "obj_"+str((n-1)%3+1)
			var point: Dictionary = engine.state["objectives_state"][id]
			var enemy_apl: int = point["apl_"+_other(side).to_lower()]
			var friendly: int = point["apl_"+side.to_lower()]
			var home := id == KTEngine.Crit.objective(engine,side)
			var away := id == KTEngine.Crit.objective(engine,_other(side))
			# No access to the other player's concealed reboot choice.
			var score := float(enemy_apl-friendly)+int(away)-int(home)
			if engine.mission() == KTEngine.Crit.CLAIM:
				score = (friendly-enemy_apl if n<=3 else 1-2*enemy_apl)+int(home)-int(away)
			if score > high:
				high = score
				selected = n
		return selected
	var own: Array = engine.state["sides"][side].get("sequence",[])
	var enemy: Array = engine.state["sides"][_other(side)].get("sequence",[])
	var best := -INF
	var choice := 0
	for number: int in engine.available_codes():
		var value := 3.0*KTEngine.Crit.longest(own+[number]) - 1.5*KTEngine.Crit.longest(enemy+[number])
		value += int(number not in own) - 0.05*absf(number-3.5)
		if value > best:
			best = value
			choice = number
	return choice


static func decide_card(engine: KTEngine, side: String) -> Dictionary:
	var result := {"action": "pass"}
	if not engine.init_pending() or engine.state["init"]["turn"] != side:
		return result
	if engine.code_pending():
		return {"action":"code","number":choose_code(engine,side)}
	if engine.init_choosing():
		var lead := _opening_outcome(engine,side,side)
		var follow := _opening_outcome(engine,_other(side),side)
		var cp := 0.35 if engine.state["tp"] > 1 else 0.0
		return {"action":"choose","first":float(lead["value"]) >= float(follow["value"])+cp}
	var own := 0 if side == "A" else 1
	var hands := [engine.state["sides"]["A"]["init_cards"], engine.state["sides"]["B"]["init_cards"]]
	if hands[own].is_empty():
		return result
	var init: Dictionary = engine.state["init"]
	var node := {"roll": [init["roll"]["A"], init["roll"]["B"]], "mod": [init["mod"]["A"], init["mod"]["B"]],
		"hands": hands, "previous": 0 if engine.state["initiative_side"] == "A" else 1, "passes": init["passes"], "turn": own}
	var memo := {}
	var pass_odds := _action_odds(node, own, PASS, memo)
	var cards: Array = hands[own].duplicate()
	cards.sort()
	var odds_by_card := {}
	for card: int in cards:
		var odds := _action_odds(node, own, card, memo)
		if odds > pass_odds:
			odds_by_card[card] = odds
	if odds_by_card.is_empty():
		return result
	var enemy := _other(side)
	var first := _opening_outcome(engine, side, side)
	var second := _opening_outcome(engine, enemy, side)
	var tp := int(engine.state["tp"])
	# The second player earns the CP. The roll-off loser keeps the card even if going first.
	var advantage := absf(float(first["value"]) - float(second["value"]) - (0.35 if tp > 1 else 0.0)) - (0.2 if tp < 4 else 0.0)
	var audit := {"first": first["value"], "second": second["value"], "pass_win": pass_odds,
		"chosen_win": pass_odds, "advantage": advantage, "first_action": first["action"], "second_action": second["action"]}
	result["forecast"] = audit
	var best := 0.01
	for card: int in odds_by_card:
		var odds: float = odds_by_card[card]
		var cost := (0.24 + 0.10 * card) * (4 - tp) if tp < 4 else 0.0
		var gain := (odds - pass_odds) * advantage - cost
		if gain > best:
			best = gain
			result.merge({"action": "card", "card": card, "sign": 1}, true)
			audit["chosen_win"] = odds
	return result


static func _leader(node: Dictionary) -> int:
	var a := int(node["roll"][0]) + int(node["mod"][0])
	var b := int(node["roll"][1]) + int(node["mod"][1])
	return 1 - int(node["previous"]) if a == b else int(b > a)


static func _odds(node: Dictionary, own: int, memo: Dictionary) -> float:
	if int(node["passes"]) >= 2 or (node["hands"][0].is_empty() and node["hands"][1].is_empty()):
		return float(_leader(node) == own)
	var key := [node["roll"][0], node["roll"][1], node["mod"][0], node["mod"][1],
		_hand_mask(node["hands"][0]), _hand_mask(node["hands"][1]), node["previous"], node["passes"], node["turn"], own]
	if memo.has(key):
		return memo[key]
	var result := _action_odds(node, own, PASS, memo)
	for card: int in node["hands"][node["turn"]]:
		var choice := _action_odds(node, own, card, memo)
		result = maxf(result, choice) if node["turn"] == own else minf(result, choice)
	memo[key] = result
	return result


static func _hand_mask(cards: Array) -> int:
	var mask := 0
	for card: int in cards:
		mask |= 1 << card
	return mask


static func _action_odds(node: Dictionary, own: int, card: int, memo: Dictionary) -> float:
	var next := node.duplicate(true)
	var actor: int = next["turn"]
	next["turn"] = 1 - actor
	if card == PASS:
		next["passes"] += 1
		return _odds(next, own, memo)
	next["hands"][actor].erase(card)
	next["passes"] = 0
	if card != KTEngine.INIT_CARD_REROLL:
		next["mod"][actor] += card
		return _odds(next, own, memo)
	next["mod"][actor] = 0
	var result := 0.0
	for die in range(1, 7):
		next["roll"][actor] = die
		result += _odds(next, own, memo)
	return result / 6.0


static func _other(side: String) -> String:
	return "B" if side == "A" else "A"


static func opening_board(engine: KTEngine, first: String, next_tp := false) -> KTEngine:
	var board := engine.copy_for_ai_estimate()
	if next_tp:
		board.state["mode"] = "hotseat"
		if board.has_guard_interrupt() or not board.kasrkin_free_action().is_empty():
			return null
		board._finish_turning_point()
		for index in range(2):
			var offer := board.kasrkin_followup()
			if offer.is_empty():
				break
			if offer["kind"] != "no_ground_end":
				return null
			board.skip_kasrkin_followup()
		if not board.kasrkin_followup().is_empty() or int(board.state["tp"]) != int(engine.state["tp"]) + 1:
			return null
	board.state["mode"] = "hotseat"
	board.state["active_op_uid"] = ""
	board.state["active_is_counteract"] = false
	board.state["guard_queue"] = []
	board.state["guard_combat_uid"] = ""
	board.state["init"] = {"roll": {"A": 6 if first == "A" else 1, "B": 6 if first == "B" else 1},
		"mod": {"A": 0, "B": 0}, "resolved": false}
	board.state["phase"] = "INITIATIVE"
	board._resolve_initiative()
	board.choose_initiative(first,true)
	while board.code_pending():
		var side: String = board.state["init"]["turn"]
		board.assign_code(side,choose_code(board,side))
	board._enter_firefight()
	# Compare normal opening activations on the post-Ready board without inventing strategic choices.
	board.state.erase("hoa_offers")
	board.state.erase("kas_followups")
	return board


static func _opening_outcome(engine: KTEngine, first_side: String, perspective: String) -> Dictionary:
	var board := opening_board(engine, first_side)
	var second_side := _other(first_side)
	var seize := _opening_seize(board, first_side) if not engine.is_ai_side(second_side) else 0.0
	var first := _opening(board, first_side, true)
	var after: KTEngine = first.get("board", board)
	if first.get("board") == null:
		after.state["turn_side"] = second_side
	elif not str(after.state["active_op_uid"]).is_empty():
		after.end_operative_activation()
	if after.state["phase"] != "FIREFIGHT" or after.state["turn_side"] != second_side:
		return {"value": (float(first["value"]) - seize) * (1.0 if first_side == perspective else -1.0), "action": first["action"]}
	var second := _opening(after, second_side, false)
	var value := float(first["value"]) - float(second["value"]) - seize
	return {"value": value if first_side == perspective else -value, "action": first["action"]}


static func _opening(board: KTEngine, side: String, deep: bool) -> Dictionary:
	var best := {"value": 0.0, "action": ""}
	var opportunities: Array[Dictionary] = []
	for target: Dictionary in board.state["operatives"]:
		if board._on_board(target) and target["side"] != side:
			var reply := Response.estimate(board, target, false, false)
			var nearest := INF
			for actor: Dictionary in board.state["operatives"]:
				if actor["side"] == side and board._on_board(actor) and actor["ready"]:
					nearest = minf(nearest, (actor["pos"] as Vector2).distance_to(target["pos"]))
			opportunities.append({"target": target, "reply": reply, "distance": nearest})
	opportunities.sort_custom(func(a, b): return a["distance"] < b["distance"])
	for index in opportunities.size():
		var entry := opportunities[index]
		var target: Dictionary = entry["target"]
		var reply: Dictionary = Response.estimate(board, target, true, false, 1) if deep and index < 2 else entry["reply"]
		for threat: Dictionary in reply["details"].slice(0, 2):
			var value := _attack_value(board, side, target, threat)
			if value <= float(best["value"]):
				continue
			var applied := Objectives._play_reply(board, target["uid"], threat)
			if applied != null:
				best = {"action": "%s → %s (%s)" % [threat["uid"], target["uid"], threat["kind"]], "value": value, "board": applied}
	if int(board.state["tp"]) >= 2 and board.count_ready_operatives(side) > 0:
		var score := func(state: KTEngine, _op: Dictionary) -> float: return _objective_score(state, side)
		var objective := Objectives._best_objective(board, "", true, score)
		var gain := float(objective.get("value", _objective_score(board, side))) - _objective_score(board, side)
		if gain > float(best["value"]):
			best = {"value": gain, "action": "%s → 占领 %s" % [objective["uid"], objective["goal"]], "board": objective["board"]}
	return best


static func _opening_seize(board: KTEngine, first_side: String) -> float:
	var enemy := _other(first_side)
	if board.state["sides"][enemy]["team_id"] != "IMP-KAS":
		return 0.0
	var value := 0.35
	var best := {}
	var victim := {}
	for target: Dictionary in board.state["operatives"]:
		if target["side"] != first_side or not board._on_board(target):
			continue
		var shot := Response.seize_reply(board, target)
		if shot.is_empty():
			continue
		var worth := _attack_value(board, enemy, target, shot)
		if worth > value:
			value = worth
			best = shot
			victim = target
	if victim.is_empty():
		return 0.0
	victim["wounds_cur"] = maxi(0, int(victim["wounds_cur"]) - roundi(best["damage"]))
	if int(victim["wounds_cur"]) == 0:
		victim["incapacitated"] = true
		victim["killed_by"] = best["uid"]
	board.state["sides"][enemy]["cp"] -= 1
	board.recalculate_objectives_and_kills()
	return value - 0.35


static func _attack_value(board: KTEngine, side: String, target: Dictionary, threat: Dictionary) -> float:
	var marker_points := Objectives.enemy_mission_loss_on_kill(board, side, target)
	var tokens := int(target.get("dominate_tokens", 0)) if board.public_tac_op_of(target["side"]) == "dominate" else 0
	return 0.27 * minf(float(target["wounds_cur"]), float(threat["damage"])) \
		+ float(threat["kill_pressure"]) * (3.0 + tokens + marker_points * 3.0)


static func _objective_score(board: KTEngine, side: String) -> float:
	var value := 0.0
	var enemy := _other(side)
	if board.mission() != 1:
		var gains := board.secure_gains()
		return 2.3*(board.op_vp(side,"key")+gains[side]-board.op_vp(enemy,"key")-gains[enemy])
	for point: Dictionary in board.state["objectives_state"].values():
		var owner: String = point["secured_by"]
		var controller: String = point["controlled_by"]
		if owner == side and controller == side:
			value += 2.3
		elif owner == enemy and controller == enemy:
			value -= 2.3
	return value + (Objectives.enemy_mission_vp(board, enemy) - Objectives.enemy_mission_vp(board, side)) * 2.3
