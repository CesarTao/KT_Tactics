extends RefCounted
const Damage := preload("res://src/core/kt_ai_damage.gd")
## Bounded combat and end-of-turn scoring estimates for the tactical shortlist.

const Response := preload("res://src/core/kt_ai_enemy_response.gd")
const Initiative := preload("res://src/core/kt_ai_initiative.gd")
const Exchange := preload("res://src/core/kt_ai_exchange.gd")
const Duel := preload("res://src/core/kt_ai_duel.gd")


static func melee_outcomes(board: KTEngine, actor_uid: String, target_uid: String) -> Dictionary:
	return Duel.simulate(board,board.get_op(actor_uid),board.get_op(target_uid),true)


static func dominate(board: KTEngine, side: String, actor_uid: String, replies: Array, kills: Dictionary,
		cache: Dictionary = {}, own_side := true) -> Dictionary:
	var tp: int = board.state["tp"]
	var scored := board.op_vp(side, "tac")
	var room := clampi(6 - scored, 0, 3)
	var result := {"tp": maxi(3, tp), "vp": 0.0, "carriers": []}
	if tp not in [2, 3, 4] or room == 0 or board.tac_op_of(side) != "dominate":
		return result
	var awards := {0: 1.0}
	var actor := board.get_op(actor_uid)
	if not actor.is_empty() and actor["side"] == side:
		for uid: String in kills:
			var target := board.get_op(uid)
			if float(kills[uid]) > 0.0 and board._on_board(target):
				var tokens := 2 if int(target["wounds_max"]) >= 12 else 1
				var chance: float = kills[uid]
				awards = _combine(awards, {0: 1.0 - chance, tokens: chance})
	var distributions: Array = []
	var carriers: Array[Dictionary] = []
	var current_board: KTEngine
	var next_tp: KTEngine
	var future_before_scoring := 1.0
	for carrier: Dictionary in board.state["operatives"]:
		if carrier["side"] != side or not board._on_board(carrier):
			continue
		var uid: String = carrier["uid"]
		var tokens := int(carrier.get("dominate_tokens", 0))
		if tokens == 0 and (uid != actor_uid or awards.size() == 1):
			continue
		if current_board == null:
			current_board = reply_window(board, side)
		var current: Array = replies if uid == actor_uid else _carrier_replies(current_board, uid, cache, kills)
		var future: Array = []
		if tp == 2:
			if next_tp == null and carriers.is_empty():
				var enemy := "B" if side == "A" else "A"
				next_tp = Initiative.opening_board(board, enemy, true)
				var odds_key := ["initiative", side, board.state["initiative_side"],
					hash(board.state["sides"]["A"]["init_cards"]), hash(board.state["sides"]["B"]["init_cards"])]
				if not cache.has(odds_key):
					cache[odds_key] = Initiative.next_odds(board, side)["lose"]
				# Going first offers a chance to reposition, but the marker still has to survive TP3.
				future_before_scoring = lerpf(0.65, 1.0, cache[odds_key])
			if next_tp != null:
				future = _carrier_replies(next_tp, uid, cache, kills)
		var expected_gain := 0.0
		if uid == actor_uid:
			for gain: int in awards:
				expected_gain += gain * float(awards[gain])
		carriers.append({"op": carrier, "tokens": tokens, "value": tokens + expected_gain,
			"current": current, "future": future})
	var current_targets := _reply_targets(carriers, "current")
	# Do not also allocate the acting carrier's attackers to a second carrier.
	if carriers.any(func(c): return c["op"]["uid"] == actor_uid):
		for reply: Dictionary in replies:
			current_targets[_reply_key(reply)] = {"uid":actor_uid}
	var future_targets := _reply_targets(carriers, "future")
	for entry: Dictionary in carriers:
		var carrier: Dictionary = entry["op"]
		var uid: String = carrier["uid"]
		var tokens: int = entry["tokens"]
		var hp: int = carrier["wounds_cur"]
		var incoming := {}
		if uid == actor_uid:
			# Use the same sampled replies and removal branches as Exchange.evaluate.
			for outcome: Dictionary in Exchange.outcomes_for(kills):
				var pool := Damage.incoming(hp,replies,outcome["removed"])
				for amount: int in pool:
					incoming[amount] = float(incoming.get(amount,0.0))+float(outcome["weight"])*float(pool[amount])
		else:
			incoming = _incoming(carrier,entry["current"],current_targets)
		if tp == 2:
			incoming = Damage.combine(incoming,_incoming(carrier,entry["future"],future_targets),future_before_scoring)
		var survival := (1.0-Damage.kill(incoming,hp))*(1.0-float(kills.get(uid,0.0)))
		var distribution := {0: 1.0 - survival}
		var gains := awards if uid == actor_uid else {0: 1.0}
		for gain: int in gains:
			var retained := tokens + gain
			distribution[retained] = float(distribution.get(retained, 0.0)) + survival * float(gains[gain])
		distributions.append(distribution)
		result["carriers"].append({"uid": uid, "tokens": tokens, "survival": survival})
	var primary: bool = own_side and board.state["sides"][side]["primary_op"] == "tac"
	result["vp"] = expected_dominate(distributions, room, scored, primary)["vp"]
	return result


static func reply_window(board: KTEngine, defender_side: String) -> KTEngine:
	var copy := board.copy_for_ai_estimate()
	var active := copy.get_op(copy.state["active_op_uid"])
	if not active.is_empty() and not copy.state["active_is_counteract"]:
		active["ready"] = false
	copy.state["active_op_uid"] = ""
	copy.state["active_is_counteract"] = false
	copy.state["turn_side"] = "B" if defender_side == "A" else "A"
	copy.state["guard_queue"] = []
	copy.state["guard_combat_uid"] = ""
	return copy


static func _carrier_replies(board: KTEngine, uid: String, cache: Dictionary, kills: Dictionary) -> Array:
	var pieces: Array = []
	for op: Dictionary in board.state["operatives"]:
		if board._on_board(op):
			var piece := op.duplicate()
			# Fresh activations reset these fields; changes in AP alone do not alter the firing lane.
			piece.erase("ap_left")
			piece.erase("actions_taken")
			pieces.append(piece)
	var key := [uid, board.state["tp"], board.state["turn_side"], hash(pieces),
		hash(board.state["sides"]), hash(board.state["map"]), hash(board.state.get("eq_markers", []))]
	if not cache.has(key):
		cache[key] = Response.estimate(board, board.get_op(uid), true, false)["details"]
	var replies: Array = []
	for original: Dictionary in cache[key]:
		var reply := original.duplicate()
		var available := 1.0 - float(kills.get(reply["uid"], 0.0))
		if reply.has("vox"):
			var option: Dictionary = reply["vox"].duplicate()
			option["availability"] = 1.0-float(kills.get(option["source"],0.0))
			reply["vox"] = option
		reply["availability"] = available
		reply["kill_pressure"] *= available
		reply["pressure"] *= available
		replies.append(reply)
	replies.sort_custom(func(a, b): return a["pressure"] > b["pressure"])
	return replies


static func _reply_key(reply: Dictionary) -> Array:
	return [reply["uid"], reply.get("window") == "guard"]


static func _reply_targets(carriers: Array[Dictionary], window: String) -> Dictionary:
	# One enemy activation cannot be spent in full against multiple carriers.
	var targets := {}
	for entry: Dictionary in carriers:
		var carrier: Dictionary = entry["op"]
		var hp := maxf(1.0, float(carrier["wounds_cur"]))
		for reply: Dictionary in entry[window]:
			var key := _reply_key(reply)
			var chance := float(reply["kill_pressure"]) + float(reply.get("vox",{}).get("gain",0.0))/hp
			var value := minf(1.0, chance) * float(entry["value"])
			if value > float(targets.get(key, {}).get("value", 0.0)):
				targets[key] = {"uid": carrier["uid"], "value": value}
	return targets


static func _incoming(carrier: Dictionary, replies: Array, targets: Dictionary) -> Dictionary:
	var hp := maxf(1.0, float(carrier["wounds_cur"]))
	var assigned := replies.filter(func(r): return targets.get(_reply_key(r),{}).get("uid") == carrier["uid"])
	return Damage.incoming(hp,assigned,{})


static func _combine(left: Dictionary, right: Dictionary) -> Dictionary:
	var combined := {}
	for before: int in left:
		for gain: int in right:
			var total := before + gain
			combined[total] = float(combined.get(total, 0.0)) + float(left[before]) * float(right[gain])
	return combined


static func expected_dominate(carriers: Array, room: int, scored: int, primary: bool) -> Dictionary:
	var counts := {0: 1.0}
	for carrier: Dictionary in carriers:
		counts = _combine(counts, carrier)
	var result := {"vp": 0.0, "surplus": 0.0}
	for count: int in counts:
		var points := mini(room, count)
		var bonus := ceili((scored + points) / 2.0) - ceili(scored / 2.0) if primary else 0
		result["vp"] += float(counts[count]) * (points + bonus)
		result["surplus"] += float(counts[count]) * (count - points)
	return result
