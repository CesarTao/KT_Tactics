extends RefCounted
const Damage := preload("res://src/core/kt_ai_damage.gd")
## Threat estimates for a projected landing. Damage is heuristic, movement uses the rule engine.

const Combat := preload("res://src/core/kt_deathwatch_combat_ai.gd")
const Routes := preload("res://src/core/kt_ai_routes.gd")
const TERRAIN_ACTIONS := ["operate_hatch", "breach", "breach_charge"]
const MOVE_ACTIONS := ["reposition", "dash", "charge", "fall_back"]
const ROUTES_PER_ACTION := 20
const DEEP_ACTORS := 3
const CONTINUATION_STARTS := 2


## Fixed positions cover every eligible enemy. Detailed movement covers the closest responders
## after subtracting their movement allowance and considering active paired teleport pads.
static func estimate(engine: KTEngine, defender: Dictionary, deep := true, triggers_guard := true,
		actor_budget := DEEP_ACTORS) -> Dictionary:
	var cache := engine._ai_responses
	if not cache.enabled:
		return _estimate(engine,defender,deep,triggers_guard,actor_budget)
	var key := cache.position(engine,[defender,deep,triggers_guard,actor_budget])
	var prior: Variant = cache.lookup("response",key)
	if prior != null:
		return prior
	var started := Time.get_ticks_usec()
	var result := _estimate(engine,defender,deep,triggers_guard,actor_budget)
	cache.put("response",key,result,started)
	return result


static func _estimate(engine: KTEngine, defender: Dictionary, deep := true, triggers_guard := true,
		actor_budget := DEEP_ACTORS) -> Dictionary:
	var guard: Array[Dictionary] = []
	var next: Array[Dictionary] = []
	var responders: Array[Dictionary] = []
	var scan_checked := false
	var scanner := ""
	var coverage := {"mode": "sampled_responses" if deep else "fixed_positions", "eligible_actors": 0,
		"routes_generated": 0, "routes_checked": 0, "terrain_actions": 0, "conditional_actors": 0,
		"movement_continuations": 0, "searched_actors": 0}
	var defender_side: String = defender["side"]
	var enemy_side := "B" if defender_side == "A" else "A"
	var defender_is_acting: bool = engine.state["active_op_uid"] == defender["uid"]
	var friendly_remaining := engine.count_ready_operatives(defender_side) - int(defender_is_acting and defender["ready"])
	var enemy_ready := engine.count_ready_operatives(enemy_side)
	var counteract_open: bool = friendly_remaining > 0 and enemy_ready == 0 and (
		not engine.state.get("counteract_declined", false) or engine.state.get("counteract_declined_side", "") == enemy_side)
	var unresolved := (not engine.kasrkin_medic_offer().is_empty() or not engine.kasrkin_followup().is_empty()
		or not engine.kasrkin_free_action().is_empty() or not engine.hoa_offer().is_empty()
		or engine.state.has("hoa_scheme_offer") or engine.state.has("hoa_chain_offer") or engine.state.has("dw_pending_sweep"))
	var next_board := _next_board(engine, enemy_side) if deep and not unresolved else null
	if deep and unresolved:
		deep = false
		coverage["mode"] = "fixed_positions"
		coverage["next_window"] = "conditional"
	else:
		coverage["next_window"] = ("opponent" if next_board != null else "no_opponent_window") if deep else "projected"
	var fixed_board := KTEngine.new(1)
	fixed_board._ai_dice_cache = engine._ai_dice_cache
	fixed_board.state = (next_board.state if next_board != null else engine.state).duplicate()

	for enemy: Dictionary in engine.state["operatives"]:
		if enemy["side"] != enemy_side or not engine._on_board(enemy):
			continue
		if triggers_guard:
			var interruption := _guard_reply(engine, enemy, defender)
			if not interruption.is_empty():
				guard.append(interruption)
		if deep and next_board == null:
			continue
		var counteract: bool = (not enemy["ready"] and counteract_open and not enemy["counteracted_tp"]
			and int(enemy.get("dw_guard_rearm_tp", 0)) != int(engine.state["tp"]))
		if deep:
			enemy = next_board.get_op(enemy["uid"])
			var eligible := next_board.can_operative_be_selected_for_turn(enemy)
			if not eligible["ok"]:
				continue
			counteract = eligible["counteract"]
		elif (not enemy["ready"] and not counteract) or engine.disruption_remaining(enemy) > 0:
			continue
		coverage["eligible_actors"] += 1
		var fresh := _fresh_actor(fixed_board, enemy, counteract)
		fixed_board.state["active_op_uid"] = enemy["uid"]
		fixed_board.state["active_is_counteract"] = counteract
		var direct := _attack(fixed_board, fresh, fixed_board.get_op(defender["uid"]), [], counteract)
		var entry := {"actor": enemy, "reply": direct, "counteract": counteract}
		if deep:
			var pos: Vector2 = enemy["pos"]
			var destination: Vector2 = defender["pos"]
			var exit := {} if counteract else KTGeometry.teleport_destination(pos, next_board.state)
			var separation := pos.distance_to(destination)
			if not exit.is_empty():
				separation = minf(separation, (exit["pos"] as Vector2).distance_to(destination))
			entry["separation"] = separation - float(enemy["move_base"])
			for weapon: Dictionary in enemy["weapons"]:
				if weapon["kind"] != "ranged":
					continue
				var reach := float(weapon.get("rules",{}).get("range",0))
				if reach > 0 and entry["separation"] > reach + float(enemy["base_radius"]) + float(defender["base_radius"]):
					continue
				var burst := float(weapon["normal_dmg"])*float(weapon["attacks"])
				if burst >= 15 or int(weapon["rules"].get("piercing",0)) >= 2:
					entry["separation"] -= 7.0
					if fresh["ap_left"] >= 3 and reach > 0:
						entry["separation"] -= 5.0
					entry["priority"] = true
					break
		responders.append(entry)

	if deep:
		responders.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["separation"] < b["separation"])
	for index in responders.size():
		var entry: Dictionary = responders[index]
		var reply: Dictionary = entry["reply"]
		var expanded: bool = deep and (index < actor_budget or (actor_budget > 0 and index < actor_budget+1 and entry.get("priority",false)))
		if expanded:
			coverage["searched_actors"] += 1
			reply = _deep_reply(next_board, entry["actor"], next_board.get_op(defender["uid"]), coverage, reply)
		if not reply.is_empty():
			reply["window"] = "counteract" if entry["counteract"] else "next"
			if deep and enemy_ready > 1 and reply.has("clear_damage"):
				if not scan_checked:
					scanner = _scan_reach(next_board,defender,enemy_side)
					scan_checked = true
				if scanner != "" and scanner != reply["uid"]:
					# An activation is spent on scanning. Do not grant an immediate free scan.
					var weight := 0.85 if friendly_remaining == 0 else 0.5
					var gain := maxf(0.0,float(reply["clear_damage"])-float(reply["damage"]))*weight
					reply["scan_weight"] = weight
					reply["scan_gain"] = gain
					reply["damage"] += gain
					reply["pressure"] += gain
					reply["scan_uid"] = scanner
			reply["scope"] = "sampled_responses" if expanded else "fixed_position"
			next.append(reply)

	if scanner != "":
		var scan_gain := 0.0
		var scout_attack := 0.0
		for reply: Dictionary in next:
			scan_gain += float(reply.get("scan_gain",0.0))
			if reply["uid"] == scanner:
				scout_attack = reply["damage"]
		if scan_gain > scout_attack:
			next.assign(next.filter(func(r): return r["uid"] != scanner))
		else:
			for reply: Dictionary in next:
				reply["damage"] -= float(reply.get("scan_gain",0.0))
				reply.erase("scan_uid")
	for reply: Dictionary in guard + next:
		if reply.has("scan_uid"):
			reply["pool"] = Damage.mixture(reply["pool"],reply["clear_pool"],reply["scan_weight"])
		Damage.evaluate(engine,defender,reply)
	# Firing Guard spends this operative's Counteract. Keep only the stronger
	# opportunity, preferring the immediate interrupt on ties.
	for i in range(next.size()-1,-1,-1):
		if next[i]["window"] != "counteract":
			continue
		for j in guard.size():
			if guard[j]["uid"] == next[i]["uid"]:
				if guard[j]["pressure"] >= next[i]["pressure"]:
					next.remove_at(i)
				else:
					guard.remove_at(j)
				break
	next.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["pressure"] > b["pressure"])
	var passage := {}
	if deep and next_board != null and enemy_ready >= 2 and actor_budget >= 2:
		passage = _gate_fire(next_board,defender,responders,next)
	var vox := {}
	var active := engine.get_op(engine.state["active_op_uid"])
	if deep and actor_budget > 0 and active.get("op_id") == "kas_vox" and active["side"] == enemy_side and not engine.state["active_is_counteract"]:
		# Keep the actual AP and uses of a communication already in progress.
		# The ordinary comparison starts after the Vox ends without another grant.
		var ordinary := engine.copy_for_ai_estimate()
		ordinary.end_operative_activation()
		if ordinary.state["phase"] == "FIREFIGHT" and ordinary.state["tp"] == engine.state["tp"]:
			ordinary.state["turn_side"] = enemy_side
			vox = _vox_fire(ordinary,defender,responders,next,coverage,friendly_remaining,engine)
	elif deep and next_board != null and enemy_ready >= 2 and actor_budget > 0:
		vox = _vox_fire(next_board, defender, responders, next, coverage, friendly_remaining)
	for i in next.size():
		var item: Dictionary = next[i]
		item["exposure"] = 1.0 if i == 0 else (0.0 if item["window"] == "counteract" else (0.85 if friendly_remaining == 0 else 0.48))
	var vox_risk := float(vox.get("risk",0.0))
	var guard_risk := 0.0
	for hyp: Dictionary in guard:
		guard_risk += hyp["pressure"]
	var next_risk: float = next[0]["pressure"] if not next.is_empty() else 0.0
	var later_risk: float = next[1]["pressure"] if next.size() > 1 and enemy_ready > 1 else 0.0
	# At most one of these opponents can take the next activation. Later exposure is discounted.
	var details := guard.duplicate()
	details.append_array(next)
	details.append_array(vox.get("extra",[]))
	coverage["route_budget_per_action"] = ROUTES_PER_ACTION if deep else 0
	coverage["actor_budget"] = maxi(0, actor_budget) if deep else 0
	# Opening and firing consume separate activations, never replay this as a single shot.
	var gate_risk := float(passage.get("pressure",0.0))*(0.75 if friendly_remaining == 0 else 0.48)
	return {"risk": guard_risk + next_risk + 0.18 * later_risk + gate_risk + vox_risk, "vox_risk":vox_risk, "vox_options":vox.get("options",[]), "gate":passage,"gate_risk":gate_risk, "guard_risk": guard_risk,
		"next_risk": next_risk, "later_risk": later_risk, "details": details, "coverage": coverage}


# Probe a shared lane on private boards. Keep its pressure separate from
# immediate replies because another operative must spend an activation first.
static func _gate_fire(board: KTEngine, defender: Dictionary, responders: Array, direct: Array) -> Dictionary:
	var best := {}
	var target: Vector2 = defender["pos"]
	var gates: Dictionary = board.state["map"].get("passage_features",{})
	for id: String in gates:
		var gate: Dictionary = gates[id]
		if gate["open"] or gate["kind"] != "hatch":
			continue
		var center: Vector2 = gate["blocker"]["rect"].get_center()
		var axis := target.direction_to(center)
		var opened: KTEngine
		var opener := ""
		for entry: Dictionary in responders:
			var gun: Dictionary = entry["actor"]
			var origin: Vector2 = gun["pos"]
			var offset := origin-center
			if offset.dot(axis) < -0.5 or absf(offset.cross(axis)) > float(gun["move_base"])+0.5:
				continue
			if direct.any(func(r): return r["uid"] == gun["uid"] and r["damage"] >= 3.0):
				continue
			if not gun["weapons"].any(func(w): return w["kind"] == "ranged" and w["normal_dmg"] >= 3 and (w["rules"].get("range",0) == 0 or target.distance_to(center) <= float(w["rules"]["range"])+2 + (6 if board._op_apl(gun) >= 3 else 0))):
				continue
			if opened == null or opener == gun["uid"]:
				opened = _open_for_ally(board,id,center,responders,gun["uid"])
				if opened == null:
					continue
				opener = opened.state["active_op_uid"]
			var uid: String = gun["uid"]
			var shot := _gate_shot(opened,uid,defender["uid"],gate)
			if shot.is_empty() and opened.get_op(opener)["ap_left"] > 0:
				var clear := _clear_opening(opened,center,axis)
				if clear != null:
					shot = _gate_shot(clear,uid,defender["uid"],gate)
					if not shot.is_empty():
						shot["opener_landing"] = clear.get_op(opener)["pos"]
			if not shot.is_empty():
				var prior := 0.0
				for reply: Dictionary in direct:
					if reply["uid"] == uid:
						prior = reply["pressure"]
				var gain := float(shot["pressure"])-prior
				if gain > float(best.get("pressure",0)):
					best = {"gate":id,"opener":opener,"gunner":uid,"pressure":gain,"kind":shot["kind"]}
					for field in ["landing","opener_landing"]:
						if shot.has(field):
							best[field] = shot[field]
	return best


# The opener can spend remaining AP to clear a teammate's firing lane.
static func _clear_opening(opened: KTEngine, center: Vector2, axis: Vector2) -> KTEngine:
	var uid: String = opened.state["active_op_uid"]
	var origin: Vector2 = opened.get_op(uid)["pos"]
	var lateral := axis.orthogonal()
	if (origin-center).dot(lateral) > 0:
		lateral = -lateral
	for offset: Vector2 in [lateral*2.2,-lateral*2.2,-axis*2.2]:
		var branch := opened.copy_for_ai_estimate()
		var dest := center+axis*maxf(1.3,(origin-center).dot(axis))+offset
		var kind := "dash" if origin.distance_to(dest)<=3.0 else "reposition"
		if branch.execute_move(uid,kind,[origin,dest],false)["ok"] and not branch.has_guard_interrupt() and branch.rng.state==opened.rng.state:
			return branch
	return null


static func _gate_shot(opened: KTEngine, uid: String, victim_uid: String, gate: Dictionary) -> Dictionary:
	var branch := opened.copy_for_ai_estimate()
	branch.get_op(branch.state["active_op_uid"])["ready"] = false
	branch.state["active_op_uid"] = ""
	if not branch.activate_operative(uid,"engage")["ok"] or branch.state["active_op_uid"] != uid or branch.rng.state != opened.rng.state:
		return {}
	var actor := branch.get_op(uid)
	var victim := branch.get_op(victim_uid)
	var shot := _attack(branch,actor,victim,[],false)
	if not shot.is_empty() or actor["ap_left"] < 2:
		return shot
	var rect: Rect2 = gate["blocker"]["rect"]
	var center := rect.get_center()
	var axis := (victim["pos"] as Vector2).direction_to(center)
	var origin: Vector2 = actor["pos"]
	var aim := center+axis*maxf(1.2,(origin-center).dot(axis))
	var actions := branch.get_available_actions(actor)
	# Probe both jambs. A short dash preserves heavy (dash only).
	var tangent := Vector2.DOWN if gate["axis"]==0 else Vector2.RIGHT
	var edge := tangent * rect.size.dot(tangent)*0.9
	for offset: Vector2 in [Vector2.ZERO, edge, -edge, axis*1.5, -axis*1.5]:
		var pos := aim+offset
		var distance := origin.distance_to(pos)
		for kind: String in ["dash","reposition"]:
			if not actions[kind]["enabled"] or distance>branch.get_effective_move_inches(actor,kind):
				continue
			if not KTGeometry.is_valid_stand_pos(pos,actor["base_radius"],uid,branch.state)["ok"]:
				break
			var trial := branch.copy_for_ai_estimate()
			if not trial.execute_move(uid,kind,[origin,pos],false)["ok"] or trial.has_guard_interrupt() or trial.rng.state != branch.rng.state:
				continue
			shot = _attack(trial,trial.get_op(uid),trial.get_op(victim_uid),[kind],false)
			if not shot.is_empty():
				shot["landing"] = pos
				return shot
			if not actor["weapons"].any(func(w):return w.get("rules",{}).get("heavy_move_only","")=="reposition"):
				break
	if actor["ap_left"] >= 3:
		return _through_gate(branch,actor,victim,gate)
	return {}


# A short-range gunner can turn into the doorway, cross, then dash into range.
# Validate both legs on the same branch, including passage cost and AP.
static func _through_gate(board: KTEngine, gun: Dictionary, victim: Dictionary, gate: Dictionary) -> Dictionary:
	var center: Vector2 = gate["blocker"]["rect"].get_center()
	var origin: Vector2 = gun["pos"]
	var target: Vector2 = victim["pos"]
	var normal := Vector2.RIGHT if gate["axis"] == 0 else Vector2.DOWN
	normal *= signf((target-center).dot(normal))
	var reach := board.get_effective_move_inches(gun,"reposition")
	if (origin-center).dot(normal) >= 0 or origin.distance_to(center) > reach:
		return {}
	if origin.distance_to(target) > reach + board.get_effective_move_inches(gun,"dash") + _attack_reach(board,gun,victim,false):
		return {}
	var uid: String = gun["uid"]
	# Sample the middle and both edges. Each segment rounds up independently.
	for offset: float in [0.0,0.44,-0.44]:
		var turn := center-normal + normal.orthogonal()*offset
		var remaining := reach-ceilf(origin.distance_to(turn))-1.05
		if remaining < 1.8:
			continue
		var landing := turn + normal.rotated(clampf(normal.angle_to(target-turn),-0.13,0.13))*remaining
		var trial := board.copy_for_ai_estimate()
		var rng := trial.rng.state
		var attempt := trial.execute_move(uid,"reposition",[origin,turn,landing],false)
		if not attempt["ok"] or trial.has_guard_interrupt() or trial.rng.state != rng:
			continue
		var actor := trial.get_op(uid)
		var length := minf(trial.get_effective_move_inches(actor,"dash")-0.05,landing.distance_to(target)-2.0)
		if length <= 0:
			continue
		for arc: float in [0.0,0.25,-0.25,0.5,-0.5]:
			var end := landing + landing.direction_to(target).rotated(arc)*length
			var finish := trial.copy_for_ai_estimate()
			if not finish.execute_move(uid,"dash",[landing,end],false)["ok"] or finish.has_guard_interrupt() or finish.rng.state != rng:
				continue
			var shot := _attack(finish,finish.get_op(uid),finish.get_op(victim["uid"]),["reposition","dash"],false)
			if not shot.is_empty():
				var first: Array[Vector2] = [origin,turn,landing]
				var second: Array[Vector2] = [landing,end]
				shot["origin"] = origin
				shot["first_route"] = first
				shot["route"] = second
				shot["_prep"] = [_move_step("reposition",{"waypoints":first,"teleport":false}),
					_move_step("dash",{"waypoints":second,"teleport":false})]
				return shot
	return {}


static func _open_for_ally(board: KTEngine, id: String, center: Vector2, entries: Array, shooter: String) -> KTEngine:
	for entry: Dictionary in entries:
		var op: Dictionary = entry["actor"]
		var uid: String = op["uid"]
		var origin: Vector2 = op["pos"]
		if uid == shooter or origin.distance_to(center) > float(op["move_base"])+2.5:
			continue
		var branch := board.copy_for_ai_estimate()
		if not branch.activate_operative(uid,op["order"])["ok"]:
			continue
		var actor := branch.get_op(uid)
		var actions := branch.get_available_actions(actor)
		if id not in actions["operate_hatch"].get("targets",[]) or not actions["operate_hatch"]["enabled"]:
			if actor["ap_left"] < 2 or not actions["reposition"]["enabled"]:
				continue
			var approach := center.move_toward(origin,1.35)
			if not branch.execute_move(uid,"reposition",[origin,approach],false)["ok"] or branch.has_guard_interrupt():
				continue
		if branch.execute_terrain_action(uid,"operate_hatch",id)["ok"] and not branch.has_guard_interrupt():
			return branch
	return null


static func _scan_reach(board: KTEngine, target: Dictionary, side: String) -> String:
	for op: Dictionary in board.state["operatives"]:
		if op["side"] != side or op["op_id"] != "kas_recon" or not op["ready"] or not board._on_board(op):
			continue
		var branch := board.copy_for_ai_estimate()
		var uid: String = op["uid"]
		if not branch.activate_operative(uid,op["order"])["ok"]:
			continue
		var scout := branch.get_op(uid)
		var victim := branch.get_op(target["uid"])
		var walls: Array = branch.state["map"]["terrains"]
		var z := KTGeometry.elevation_at(victim["pos"],walls)
		if KTGeometry.edge_distance_3d(scout["pos"],scout["base_radius"],KTGeometry.elevation_at(scout["pos"],walls),victim["pos"],victim["base_radius"],z) > 8.0001:
			if scout["ap_left"] < 2 or not branch.get_available_actions(scout)["reposition"]["enabled"]:
				continue
			var anchors: Array[Vector2] = [victim["pos"]]
			var found := Routes.routes(branch,scout,"reposition",anchors,false)
			var moved := false
			for route: Dictionary in _representative_routes(found,scout["pos"],victim["pos"]):
				var pos: Vector2 = route["landing"]
				if KTGeometry.edge_distance_3d(pos,scout["base_radius"],KTGeometry.elevation_at(pos,walls),victim["pos"],victim["base_radius"],z) > 8.0001:
					continue
				moved = branch.execute_move(uid,"reposition",route["waypoints"],route["teleport"])["ok"]
				break
			if not moved or branch.has_guard_interrupt():
				continue
		if branch.execute_unique_action(uid,"kas_scan")["ok"] and KTGeometry.kasrkin_target_scanned(scout,victim,branch.state):
			return uid
	return ""


# Approximate unsaved hits with a binomial calibrated to the combat estimate.
# Test and planner compatibility.
static func damage_pool(reply: Dictionary) -> Dictionary:
	return Damage.damage_pool(reply)


static func harm(board: KTEngine, op: Dictionary, damage: float, certain := false) -> float:
	return Damage.harm(board,op,damage,certain)


static func _next_board(engine: KTEngine, enemy_side: String) -> KTEngine:
	if engine.state["phase"] != "FIREFIGHT":
		return null
	var board := engine.copy_for_ai_estimate()
	# Estimate the later activation after the current Guard opportunities have passed.
	# Guard damage is reported separately and can still change the actual next window.
	board.state["guard_queue"] = []
	board.state["guard_combat_uid"] = ""
	if not str(board.state["active_op_uid"]).is_empty():
		board.end_operative_activation()
	if (board.state["phase"] != "FIREFIGHT" or board.state["turn_side"] != enemy_side
			or not str(board.state["active_op_uid"]).is_empty()):
		return null
	return board


static func _deep_reply(engine: KTEngine, enemy: Dictionary, defender: Dictionary,
		coverage: Dictionary, fixed_reply: Dictionary) -> Dictionary:
	# A search with a different actor budget can still reuse this duel.
	# Keep the normal and vox-enhanced boards separate. Exposure, scanner
	# availability and response ordering are applied by the caller.
	var cache := engine._ai_responses
	if not cache.enabled:
		return _compute_reply(engine,enemy,defender,coverage,fixed_reply)
	var key := cache.position(engine,[enemy["uid"],defender["uid"],fixed_reply])
	var prior: Variant = cache.lookup("pair",key)
	if prior != null:
		for field: String in prior["delta"]:
			coverage[field] += prior["delta"][field]
		if prior["conditional"]:
			fixed_reply["conditional"] = true
		return prior["reply"]
	var started := Time.get_ticks_usec()
	var before := coverage.duplicate()
	var reply := _compute_reply(engine,enemy,defender,coverage,fixed_reply)
	var delta := {}
	for field: String in coverage:
		if coverage[field] != before[field]:
			delta[field] = coverage[field]-before[field]
	cache.put("pair",key,{"delta":delta,"conditional":fixed_reply.get("conditional",false),"reply":reply},started)
	return reply


static func _compute_reply(engine: KTEngine, enemy: Dictionary, defender: Dictionary,
		coverage: Dictionary, fixed_reply: Dictionary) -> Dictionary:
	var scratch := engine.copy_for_ai_estimate()
	var actor := scratch.get_op(enemy["uid"])
	var target := scratch.get_op(defender["uid"])
	var counteract := not bool(actor["ready"])
	var rng_before := scratch.rng.state
	var activated := scratch.activate_operative(actor["uid"], "engage", Combat.clear_activation_poison(scratch, actor))
	if not activated["ok"]:
		return {}
	if scratch.rng.state != rng_before:
		coverage["conditional_actors"] += 1
		if not fixed_reply.is_empty():
			fixed_reply["conditional"] = true
		return fixed_reply
	if scratch.state["active_op_uid"] != actor["uid"]:
		return {}

	var best := _attack(scratch, actor, target, [], counteract)
	var actions := scratch.get_available_actions(actor)
	best = _best_of(best, _moving_reply(scratch, actor, target, actions, coverage, []))
	best = _best_of(best, _terrain_reply(scratch, actor, target, actions, coverage, []))
	if not counteract and int(actor["ap_left"]) >= 3 and (actor.get("kas_vox",false) or best.is_empty() or (float(best["damage"]) < 5 and actor["weapons"].any(func(w): return w["kind"] == "ranged" and w["normal_dmg"] >= 5))):
		best = _best_of(best,_continued_reply(scratch, actor, target, actions, coverage))
	if not counteract and actor["ap_left"] >= 2 and actions["guard"]["enabled"]:
		best = _best_of(best,_mobile_guard(scratch,actor,target,actions,coverage))
	return best


# A first-action shot resolves before the watcher fires. Re-evaluate the
# wounded weapon profile (including immunity) and null the killed branch.
static func guard_after_shot(board: KTEngine, watcher: Dictionary, target: Dictionary, reply: Dictionary, pool: Dictionary) -> Dictionary:
	if pool.is_empty() or not reply.get("kind","").ends_with("shoot"):
		return reply
	var hp: int = watcher["wounds_cur"]
	var threshold := ceili(float(watcher["wounds_max"])/2.0)
	var kill := Damage.kill(pool,hp)
	var wound := maxf(0.0,Damage.kill(pool,hp-threshold+1)-kill) if hp >= threshold else 0.0
	var adjusted := reply.duplicate(true)
	var incoming: Dictionary = reply["pool"]
	if wound > 0.0:
		var injured := watcher.duplicate()
		injured["wounds_cur"] = threshold-1
		var impaired := _guard_reply(board,injured,target)
		if not impaired.is_empty():
			incoming = Damage.mixture(incoming,impaired["pool"],wound/maxf(0.00001,1.0-kill))
	adjusted["pool"] = Damage.mixture(incoming,{0:1.0},kill)
	adjusted["damage"] = Damage.mean(adjusted["pool"])
	adjusted["preempt_kill"] = kill
	adjusted["preempt_wound"] = wound
	adjusted.erase("clear_damage")
	adjusted.erase("clear_pool")
	Damage.evaluate(board,target,adjusted)
	return adjusted


static func after_first_shot(board: KTEngine, victim: Dictionary, response: Dictionary, steps: Array) -> Dictionary:
	if steps.is_empty() or steps[0]["kind"] != "shoot" or response["guard_risk"] <= 0:
		return response
	var first: Dictionary = steps[0]
	for i in response["details"].size():
		var reply: Dictionary = response["details"][i]
		if reply.get("window") != "guard" or reply["uid"] != first["target_uid"]:
			continue
		var result := response.duplicate(true)
		var watcher := board.get_op(reply["uid"])
		var adjusted := guard_after_shot(board,watcher,victim,reply,Damage.damage_pool(first))
		var delta := float(adjusted["pressure"])-float(reply["pressure"])
		result["details"][i] = adjusted
		result["guard_risk"] += delta
		result["risk"] += delta
		return result
	return response


static func _guard_window(board: KTEngine, watcher: Dictionary, victim: Dictionary, reply: Dictionary) -> Dictionary:
	var best := reply
	var eligible := false
	for ally: Dictionary in board.state["operatives"]:
		if ally["side"] != victim["side"] or not board._on_board(ally) or not board.can_operative_be_selected_for_turn(ally)["ok"]:
			continue
		eligible = true
		var branch := board.copy_for_ai_estimate()
		if not branch.activate_operative(ally["uid"],"engage")["ok"] or branch.has_guard_interrupt():
			continue
		var gun := branch.get_op(ally["uid"])
		if not branch.get_available_actions(gun)["shoot"]["enabled"]:
			continue
		for weapon: Dictionary in branch.get_usable_ranged_weapons(gun):
			var shot := KTGeometry.evaluate_shot(gun,watcher,weapon,branch.state)
			if not shot["valid"]:
				continue
			var first := _shoot_reply(branch,gun,watcher,weapon,shot,"shoot")
			var result := guard_after_shot(board,watcher,victim,reply,first["pool"])
			if result["pressure"] < best["pressure"]:
				best = result
				best["preempt_uid"] = gun["uid"]
	return best if eligible else {}


static func _mobile_guard(board: KTEngine, actor: Dictionary, target: Dictionary, actions: Dictionary, coverage: Dictionary) -> Dictionary:
	# Normal move-and-fire is immediate and dominates waiting with the same gun.
	var weapons := board.get_usable_ranged_weapons(actor,false,true).filter(func(w): return w["rules"].get("heavy",false))
	if weapons.is_empty():
		return {}
	var best := {}
	for kind: String in ["reposition","dash"]:
		if not actions[kind]["enabled"]:
			continue
		var found := Routes.routes(board,actor,kind,Routes.attack_anchors(actor,target,kind),false)
		coverage["routes_generated"] += found.size()
		var checked := 0
		for route: Dictionary in _representative_routes(found,actor["pos"],target["pos"]):
			if checked >= 3:
				break
			coverage["routes_checked"] += 1
			if not weapons.any(func(w): return KTGeometry.evaluate_shot(actor,target,w,board.state,route["landing"])["valid"]):
				continue
			var moved := board.copy_for_ai_estimate()
			var uid: String = actor["uid"]
			if not moved.execute_move(uid,kind,route["waypoints"],route["teleport"])["ok"] or moved.has_guard_interrupt() or moved.rng.state != board.rng.state:
				continue
			checked += 1
			for weapon: Dictionary in weapons:
				var branch := moved.copy_for_ai_estimate()
				if not branch.execute_guard(uid,weapon["id"])["ok"] or branch.has_guard_interrupt():
					continue
				branch.end_operative_activation()
				if branch.state["phase"] != "FIREFIGHT" or branch.state["tp"] != board.state["tp"] or branch.state["turn_side"] != target["side"]:
					continue
				var watcher := branch.get_op(uid)
				var victim := branch.get_op(target["uid"])
				var shot := _guard_reply(branch,watcher,victim)
				if shot.is_empty() or shot["kind"] != "guard_shoot":
					continue
				shot = _guard_window(branch,watcher,victim,shot)
				if not shot.is_empty():
					shot["kind"] = kind+"_guard_shoot"
					shot["delayed_guard"] = true
					shot["_prep"] = [_move_step(kind,route)]
					shot["route"] = route["waypoints"]
					best = _best_of(best,shot)
	return best


static func _terrain_reply(scratch: KTEngine, actor: Dictionary, target: Dictionary,
		actions: Dictionary, coverage: Dictionary, prefix: Array[String]) -> Dictionary:
	var best := {}
	for terrain_kind: String in TERRAIN_ACTIONS:
		var terrain: Dictionary = actions.get(terrain_kind, {})
		if not terrain.get("enabled", false) or int(actor["ap_left"]) <= int(terrain["cost"]):
			continue
		for gate_id: String in terrain["targets"]:
			if scratch.state["map"]["passage_features"][gate_id]["open"]:
				continue
			var branch := scratch.copy_for_ai_estimate()
			var opened := branch.execute_terrain_action(actor["uid"], terrain_kind,gate_id)
			if not opened["ok"]:
				continue
			coverage["terrain_actions"] += 1
			var opened_actor := branch.get_op(actor["uid"])
			var opened_target := branch.get_op(target["uid"])
			var prior := prefix.duplicate()
			prior.append(terrain_kind)
			var reply := _attack(branch, opened_actor, opened_target, prior, branch.state["active_is_counteract"])
			if int(opened_actor["ap_left"]) >= 2:
				reply = _best_of(reply, _moving_reply(branch, opened_actor, opened_target,
					branch.get_available_actions(opened_actor), coverage, prior))
			if not reply.is_empty():
				reply["terrain_target"] = gate_id
				reply["_prep"] = [{"kind": terrain_kind, "target": gate_id}] + reply.get("_prep", [])
				if branch.has_guard_interrupt():
					reply["conditional"] = true
			best = _best_of(best, reply)
	return best


static func _continued_reply(scratch: KTEngine, actor: Dictionary, target: Dictionary,
		actions: Dictionary, coverage: Dictionary) -> Dictionary:
	var best := {}
	var anchors: Array[Vector2] = [target["pos"]]
	var origin: Vector2 = actor["pos"]
	var exits: Array[Vector2] = []
	var max_approach := maxf(scratch.get_effective_move_inches(actor, "reposition"), scratch.get_effective_move_inches(actor, "dash"))
	for gate: Dictionary in scratch.state["map"].get("passage_features", {}).values():
		if gate["open"]:
			var opening: Rect2 = gate["blocker"]["rect"]
			var center := opening.get_center()
			var normal := Vector2.RIGHT if gate["axis"] == 0 else Vector2.DOWN
			if gate["kind"] == "hatch" and actor["ap_left"] >= 3 and not scratch.get_usable_ranged_weapons(actor).is_empty():
				best = _best_of(best,_through_gate(scratch,actor,target,gate))
			if center.distance_to(origin) <= max_approach and (origin-center).dot(normal)*(Vector2(target["pos"])-center).dot(normal) < 0:
				exits.append(center+normal*signf((center-origin).dot(normal))*(float(actor["base_radius"])+0.06))
		else:
			var rect: Rect2 = gate["blocker"]["rect"]
			if KTGeometry.point_to_rect_distance(origin, rect) <= max_approach + float(actor["base_radius"]) + 1.0:
				anchors.append(rect.get_center())
	for kind: String in ["reposition", "dash"]:
		if not actions[kind]["enabled"]:
			continue
		var armed_after_move := actor.duplicate()
		armed_after_move["moved_reposition_or_charge"] = kind == "reposition"
		armed_after_move["actions_taken"] = [kind]
		if scratch.get_usable_ranged_weapons(armed_after_move).is_empty():
			continue
		var found := Routes.routes(scratch, actor, kind, anchors, false,exits)
		coverage["routes_generated"] += found.size()
		var starters: Array[Dictionary] = []
		exits.sort_custom(func(a,b): return a.distance_to(target["pos"]) < b.distance_to(target["pos"]))
		for anchor: Vector2 in [target["pos"]]+exits+anchors.slice(1):
			var closest := {}
			for route: Dictionary in found:
				if closest.is_empty() or (route["landing"] as Vector2).distance_squared_to(anchor) < (closest["landing"] as Vector2).distance_squared_to(anchor):
					closest = route
			if not closest.is_empty() and closest not in starters:
				starters.append(closest)
			if starters.size() >= CONTINUATION_STARTS:
				break
		for route: Dictionary in starters:
			var branch := scratch.copy_for_ai_estimate()
			var previous_rng := branch.rng.state
			var moved := branch.execute_move(actor["uid"], kind, route["waypoints"], route["teleport"])
			if not moved["ok"] or branch.rng.state != previous_rng or branch.has_guard_interrupt():
				continue
			coverage["movement_continuations"] += 1
			var next_actor := branch.get_op(actor["uid"])
			var next_target := branch.get_op(target["uid"])
			var choices := branch.get_available_actions(next_actor)
			var prefix: Array[String] = [kind]
			var reply := _best_of(_moving_reply(branch, next_actor, next_target, choices, coverage, prefix),
				_terrain_reply(branch, next_actor, next_target, choices, coverage, prefix))
			if not reply.is_empty():
				reply["first_route"] = route["waypoints"]
				reply["origin"] = origin
				reply["_prep"] = [_move_step(kind, route)] + reply.get("_prep", [])
			best = _best_of(best, reply)
	return best


static func _fresh_actor(engine: KTEngine, enemy: Dictionary, counteract: bool) -> Dictionary:
	var projected := enemy.duplicate()
	projected["order"] = enemy["order"] if counteract else "engage"
	projected["ap_left"] = (2 if enemy["team_id"] == "IMP-DW" else 1) if counteract else engine._op_apl(enemy)
	projected["shoot_count"] = 0
	projected["fight_count"] = 0
	projected["actions_taken"] = []
	projected["moved_distance_activation"] = 0.0
	projected["moved_reposition_or_charge"] = false
	projected["kas_moved_free"] = false
	projected["kas_first_shot_rapid"] = false
	projected["heavy_sniper_shot"] = false
	projected["bolt_or_psychic_shot"] = false
	projected["psychic_weapons_used"] = []
	projected.erase("first_shot_weapon_id")
	projected["ignore_obscured"] = false
	projected["auspex_active"] = false
	projected["dw_auspex_active"] = false
	return projected


static func _moving_reply(engine: KTEngine, actor: Dictionary, defender: Dictionary, actions: Dictionary,
		coverage: Dictionary, prefix: Array[String]) -> Dictionary:
	var best := {}
	var start: Vector2 = actor["pos"]
	var target: Vector2 = defender["pos"]
	var counteract: bool = engine.state["active_is_counteract"]
	var scope := PackedByteArray()
	for kind: String in MOVE_ACTIONS:
		if not actions[kind]["enabled"] or int(actor["ap_left"]) <= int(actions[kind]["cost"]):
			continue
		var projected := actor.duplicate()
		projected["ap_left"] -= int(actions[kind]["cost"])
		projected["actions_taken"] = actor["actions_taken"].duplicate()
		projected["actions_taken"].append(kind)
		projected["moved_reposition_or_charge"] = actor["moved_reposition_or_charge"] or kind != "dash"
		var melee := kind == "charge"
		if melee and not actor["weapons"].any(func(weapon): return weapon["kind"] == "melee"):
			continue
		if not melee and engine.get_usable_ranged_weapons(projected).is_empty():
			continue
		var teleport := not KTGeometry.teleport_destination(start, engine.state).is_empty()
		var reach := engine.get_effective_move_inches(actor, kind)
		if not teleport and start.distance_to(target) > reach + _attack_reach(engine, projected, defender, melee):
			continue
		var anchors := Routes.attack_anchors(actor,defender,kind)
		var found := Routes.routes(engine, actor, kind, anchors, false)
		coverage["routes_generated"] += found.size()
		if melee:
			# A route ending at a different enemy cannot establish this threat.
			var contacts := func(route: Dictionary) -> bool:
				return defender in KTGeometry.is_in_enemy_control_range(actor,route["landing"],engine.state)
			found = found.filter(contacts)
			if found.is_empty() and not engine.state["map"].get("open_passages",[]).is_empty():
				var fine := Routes.routes(engine, actor, kind, anchors, true)
				coverage["routes_generated"] += fine.size()
				found = fine.filter(contacts)
		if not melee and not found.is_empty() and scope.is_empty() and engine._ai_responses.enabled:
			scope = _sight_scope(engine,actor,defender)
		var path_prefix := prefix.duplicate()
		path_prefix.append(kind)
		for route: Dictionary in _representative_routes(found, start, target):
			coverage["routes_checked"] += 1
			projected["pos"] = route["landing"]
			projected["moved_distance_activation"] = float(actor["moved_distance_activation"]) + float(route["cost"])
			var reply := _attack(engine, projected, defender, path_prefix, counteract,scope)
			if not reply.is_empty():
				reply["teleport"] = route["teleport"]
				reply["distance"] = route["cost"]
				reply["passage_cost"] = route["passage_cost"]
				reply["route"] = route["waypoints"]
				reply["_prep"] = [_move_step(kind, route)]
			best = _best_of(best, reply)
	return best


static func _move_step(kind: String, route: Dictionary) -> Dictionary:
	return {"kind": "move", "move_type": kind, "waypoints": route["waypoints"], "teleport": route["teleport"]}


static func _attack_reach(engine: KTEngine, attacker: Dictionary, defender: Dictionary, melee: bool) -> float:
	var reach := float(attacker["base_radius"]) + float(defender["base_radius"]) + 1.1
	if melee:
		return reach
	var max_range := 0.0
	for weapon: Dictionary in engine.get_usable_ranged_weapons(attacker):
		var range_inches := float(weapon["rules"].get("range", 0))
		if range_inches == 0.0:
			return INF
		max_range = maxf(range_inches, max_range)
	return reach + max_range


static func _representative_routes(found: Array[Dictionary], start: Vector2, target: Vector2) -> Array[Dictionary]:
	if found.size() <= ROUTES_PER_ACTION:
		return found
	var bins := {}
	for route: Dictionary in found:
		var landing: Vector2 = route["landing"]
		var bearing := (landing - start).angle()
		var sector := posmod(roundi(bearing * 12.0 / TAU), 12)
		var key := Vector3i(sector, int(start.distance_to(landing) >= 2.35), int(route["teleport"]))
		var score := landing.distance_squared_to(target)
		if not bins.has(key) or score < bins[key]["score"]:
			bins[key] = {"route": route, "score": score}
	var representatives := bins.values()
	representatives.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["score"] < b["score"])
	var result: Array[Dictionary] = []
	for item: Dictionary in representatives.slice(0, ROUTES_PER_ACTION):
		result.append(item["route"])
	return result


static func _guard_reply(engine: KTEngine, enemy: Dictionary, defender: Dictionary) -> Dictionary:
	var offer := engine._guard_offer_for(enemy)
	var best := {}
	for option: Dictionary in offer.get("options", []):
		if option["target_uid"] != defender["uid"]:
			continue
		var kind: String = option["kind"]
		if kind == "fight":
			best = _best_of(best, _melee_reply(engine, enemy, defender, "guard_fight"))
			continue
		var weapon: Dictionary = offer["weapon"]
		var evaluation: Dictionary = option["shot_eval"]
		var ammo: String = enemy.get("dw_guard_ammo", "")
		if not ammo.is_empty():
			var armed := engine.apply_special_ammo(enemy, weapon, ammo)
			if not armed.is_empty():
				var adjusted := KTGeometry.evaluate_shot(enemy, defender, armed, engine.state, null, kind == "point_blank")
				if adjusted["valid"]:
					weapon = armed
					evaluation = adjusted
		best = _best_of(best, _shoot_reply(engine, enemy, defender, weapon, evaluation, "guard_" + kind))
	if not best.is_empty():
		best["window"] = "guard"
	return best


## Legal one-action Kasrkin interruption when the defender's side has won initiative.
static func seize_reply(engine: KTEngine, defender: Dictionary) -> Dictionary:
	if engine.state["initiative_side"] != defender["side"]:
		return {}
	var enemy := "B" if defender["side"] == "A" else "A"
	if engine.state["sides"][enemy]["team_id"] != "IMP-KAS":
		return {}
	var opening := engine.copy_for_ai_estimate()
	opening._kasrkin_open_firefight()
	var offer := opening.kasrkin_followup()
	if offer.get("kind", "") != "seize":
		return {}
	var best := {}
	for uid: String in offer["uids"]:
		var branch := opening.copy_for_ai_estimate()
		if not branch.begin_kasrkin_followup(uid)["ok"]:
			continue
		var attack := _attack(branch, branch.get_op(uid), branch.get_op(defender["uid"]), [], true)
		best = _best_of(best, attack)
	return best


# evaluate_shot with a position override checks the target's engagement
# with the shooter's team. Shooter engagement and AP are rechecked in
# _attack on every path. No dice, attack cost or damage is cached here.
static func _sight_scope(engine: KTEngine, actor: Dictionary, target: Dictionary) -> PackedByteArray:
	var state := engine.state
	var allies := []
	for other: Dictionary in state["operatives"]:
		if other["side"] == actor["side"] and not other["incapacitated"] and other.get("deployed",true):
			allies.append([other["uid"],other["pos"],other["base_radius"],other.get("kas_scan",false)])
	var side: Dictionary = state["sides"][actor["side"]]
	return KTEngine.ResponseCache.digest([state["map"]["terrains"],state.get("eq_markers",[]),state.get("markers",[]),
		actor["uid"],actor["side"],actor.get("team_id"),actor["base_radius"],allies,
		actor.get("ignore_obscured"),actor.get("dw_auspex_active"),actor.get("auspex_active"),
		actor.get("hoa_mark_target"),actor.get("siege_saturate"),side.get("auspex_used_tp"),
		KTCombat.has_equipment(side,"auspex"),KTCombat.has_equipment(side,"kas_scope"),
		KTCombat.has_chapter_tactic(side,actor,"siege_specialist"),
		target["uid"],target["side"],target["pos"],target["base_radius"],target.get("order"),
		target.get("camo_cloak"),target.get("op_id")])


static func _ray(engine: KTEngine, actor: Dictionary, target: Dictionary, weapon: Dictionary, scope: PackedByteArray) -> Dictionary:
	if scope.is_empty():
		return KTGeometry.evaluate_shot(actor,target,weapon,engine.state,actor["pos"])
	var key := var_to_bytes([scope,actor["pos"],weapon.get("rules",{}),weapon.get("kas_hotshot",false)])
	var cached: Variant = engine._ai_responses.lookup("ray",key)
	if cached != null:
		return cached
	var shot := KTGeometry.evaluate_shot(actor,target,weapon,engine.state,actor["pos"])
	engine._ai_responses.put("ray",key,shot)
	return shot


static func _attack(engine: KTEngine, attacker: Dictionary, defender: Dictionary,
		prefix: Array[String], counteract: bool, scope := PackedByteArray()) -> Dictionary:
	if int(attacker["ap_left"]) <= 0:
		return {}
	var stem := "" if prefix.is_empty() else "_".join(prefix) + "_"
	var contacts := KTGeometry.is_in_enemy_control_range(attacker, attacker["pos"], engine.state)
	if not contacts.is_empty():
		return _melee_reply(engine, attacker, defender, stem + "fight") if contacts.has(defender) else {}
	if not prefix.is_empty() and prefix[-1] == "charge":
		return {}
	if counteract and int(attacker.get("fight_count", 0)) > 0:
		return {}
	var best := {}
	if not engine.state["map"].get("open_passages",[]).is_empty() and defender in engine._hatch_targets(attacker):
		best = _melee_reply(engine,attacker,defender,stem+"fight")
	for weapon: Dictionary in engine.get_usable_ranged_weapons(attacker):
		if engine.shooting_action_cost(attacker, weapon) > int(attacker["ap_left"]):
			continue
		var shot := _ray(engine,attacker,defender,weapon,scope)
		if not shot["valid"]:
			continue
		var first := _shoot_reply(engine, attacker, defender, weapon, shot, stem + "shoot")
		best = _best_of(best, first)
		if not counteract and _might_shoot_twice(attacker, weapon) \
				and int(attacker["ap_left"]) > engine.shooting_action_cost(attacker, weapon):
			best = _best_of(best, _followup_shot(engine, attacker, defender, weapon, shot, first))
	return best


static func _might_shoot_twice(attacker: Dictionary, weapon: Dictionary) -> bool:
	if int(attacker["shoot_count"]) != 0 or int(attacker["fight_count"]) >= 2:
		return false
	if attacker["team_id"] == "IMP-KAS":
		return bool(weapon.get("kas_rapid", false)) and not attacker["moved_reposition_or_charge"] \
			and not attacker["actions_taken"].has("dash") and not attacker.get("kas_moved_free", false)
	if attacker["team_id"] == "XEN-HOA":
		return attacker["op_id"] == "hoa_skysplinter" and not attacker["actions_taken"].has("hoa_mark")
	return true


static func _followup_shot(engine: KTEngine, attacker: Dictionary, defender: Dictionary,
		weapon: Dictionary, shot: Dictionary, first: Dictionary) -> Dictionary:
	# The cost path can consume a team grenade and edit operatives' weapon lists.
	# Own the mutable records while sharing static map and roster data.
	var branch := KTEngine.new(1)
	branch._ai_projection = true
	branch._ai_dice_cache = engine._ai_dice_cache
	branch.state = engine.state.duplicate()
	branch.state["active_op_uid"] = attacker["uid"]
	branch.state["sides"] = engine.state["sides"].duplicate(true)
	var actor := attacker.duplicate(true)
	var target := defender.duplicate()
	target["wounds_cur"] = maxi(1, int(target["wounds_cur"]) - roundi(first["damage"]))
	var operatives: Array[Dictionary] = []
	for op: Dictionary in engine.state["operatives"]:
		if op["uid"] == actor["uid"]:
			operatives.append(actor)
		elif op["uid"] == target["uid"]:
			operatives.append(target)
		else:
			operatives.append(op.duplicate())
	branch.state["operatives"] = operatives
	if not branch.commit_shooting_action_cost(actor, weapon) or not branch.get_available_actions(actor)["shoot"]["enabled"]:
		return {}
	if shot.get("auspex", false):
		actor["auspex_active"] = true
		branch.state["sides"][actor["side"]]["auspex_used_tp"] = true
	var followup := {}
	for second_weapon: Dictionary in branch.get_usable_ranged_weapons(actor):
		if branch.shooting_action_cost(actor, second_weapon) > int(actor["ap_left"]):
			continue
		var second_shot := KTGeometry.evaluate_shot(actor, target, second_weapon, branch.state, actor["pos"])
		if not second_shot["valid"]:
			continue
		var second := _shoot_reply(branch, actor, target, second_weapon, second_shot, "shoot")
		var total := float(first["damage"]) + float(second["damage"])
		var reply := _reply(attacker, defender, str(first["kind"]) + "_shoot", weapon["id"], total)
		if first.has("clear_damage") or second.has("clear_damage"):
			reply["clear_pool"] = Damage.combine(first.get("clear_pool",first["pool"]),second.get("clear_pool",second["pool"]))
			reply["clear_damage"] = first.get("clear_damage",first["damage"])+second.get("clear_damage",second["damage"])
		reply["attacks"] = first["attacks"] + second["attacks"]
		reply["dice"] = first["dice"]+second["dice"]
		reply["attack_count"] = 2
		reply["pool"] = Damage.combine(first["pool"],second["pool"])
		Damage.evaluate(engine,defender,reply)
		followup = _best_of(followup, reply)
	return followup


static func _melee_reply(engine: KTEngine, enemy: Dictionary, defender: Dictionary, kind: String) -> Dictionary:
	var estimate := Combat.melee_estimate(engine,enemy,defender)
	if estimate["damage"] <= 0.0:
		return {}
	var reply := _reply(enemy,defender,kind,"",estimate["damage"])
	reply.merge(estimate)
	Damage.evaluate(engine,defender,reply)
	return reply


static func _shoot_reply(engine: KTEngine, enemy: Dictionary, defender: Dictionary,
		weapon: Dictionary, shot: Dictionary, kind: String) -> Dictionary:
	var value := Combat._shot_value(engine, enemy, defender, weapon, shot, false)
	var reply := _reply(enemy, defender, kind, weapon["id"], value["damage"])
	reply["dice"] = weapon["attacks"]
	reply["pool"] = value["pool"]
	Damage.evaluate(engine,defender,reply)
	if shot.get("obscured",false) and enemy["team_id"] == "IMP-KAS":
		var clear := shot.duplicate()
		clear["obscured"] = false
		clear["kas_scanned"] = true
		var cleared := Combat._shot_value(engine,enemy,defender,weapon,clear,false)
		reply["clear_damage"] = cleared["damage"]
		reply["clear_pool"] = cleared["pool"]
	return reply


static func _reply(enemy: Dictionary, defender: Dictionary, kind: String, weapon: String, damage: float) -> Dictionary:
	return {"uid": enemy["uid"], "name": enemy["name"], "kind": kind, "weapon_id": weapon,
		"attack_count": 1, "attacks": [{"weapon_id": weapon, "damage": damage, "target_hp": int(defender["wounds_cur"])}],
		"landing": enemy["pos"], "damage": damage}


static func _best_of(a: Dictionary, b: Dictionary) -> Dictionary:
	return b if float(b.get("pressure", -1.0)) > float(a.get("pressure", -1.0)) else a


# Search every eligible recipient independently. Only the strongest affordable
# upgrades enter the joint loss estimate. Never replay one as an immediate shot.
static func _vox_fire(board: KTEngine, defender: Dictionary, entries: Array, direct: Array,
		coverage: Dictionary, remaining: int, ongoing: KTEngine = null) -> Dictionary:
	var source := ""
	var setup := ongoing
	if setup != null:
		source = setup.state["active_op_uid"]
	else:
		for entry: Dictionary in entries:
			if not entry["counteract"] and entry["actor"]["op_id"] == "kas_vox":
				source = entry["actor"]["uid"]
				break
		if source.is_empty():
			return {}
		setup = board.copy_for_ai_estimate()
		var rng := setup.rng.state
		if not setup.activate_operative(source,"conceal")["ok"] or setup.rng.state != rng:
			return {}
	var vox := setup.get_op(source)
	if not setup._kasrkin_unique_actions(vox).any(func(a): return a["id"] == "kas_vox" and a["enabled"]):
		return {}
	var budget := mini(int(vox["ap_left"]),2-vox["actions_taken"].count("kas_vox"))
	var options: Array[Dictionary] = []
	var by_uid := {}
	for reply: Dictionary in direct:
		by_uid[reply["uid"]] = reply
	for target: Dictionary in setup._kasrkin_friendly_targets(vox,"kas_vox"):
		if not target["ready"]:
			continue
		var uid: String = target["uid"]
		var trial := setup.copy_for_ai_estimate()
		if not trial.execute_target_action(source,"kas_vox",uid)["ok"]:
			continue
		if trial.state["active_op_uid"] == source:
			trial.end_operative_activation()
		# Conditional projection after the intervening friendly activation.
		if trial.state["phase"] != "FIREFIGHT" or trial.state["tp"] != board.state["tp"]:
			continue
		trial.state["turn_side"] = vox["side"]
		var actor := trial.get_op(uid)
		if trial._op_apl(actor) <= board._op_apl(board.get_op(uid)):
			continue
		coverage["vox_checked"] = int(coverage.get("vox_checked",0))+1
		var boosted := _deep_reply(trial,actor,trial.get_op(defender["uid"]),coverage,{})
		if boosted.is_empty():
			continue
		var normal: Dictionary = by_uid.get(uid,{})
		# A missing baseline outside the ordinary movement budget is not a free APL gain.
		if ongoing == null and normal.get("scope","") != "sampled_responses":
			var base := _deep_reply(board,board.get_op(uid),board.get_op(defender["uid"]),coverage,normal)
			if not base.is_empty():
				if normal.is_empty():
					normal = base
					normal.merge({"window":"next","scope":"sampled_responses","exposure":0.48})
					direct.append(normal)
					by_uid[uid] = normal
				elif base["pressure"] > normal["pressure"]:
					normal.merge(base,true)
		var gain := float(boosted["pressure"])-float(normal.get("pressure",0.0))
		if gain > 0.01:
			options.append({"source":source,"uid":uid,"kind":boosted["kind"],"apl":trial._op_apl(actor),
				"damage":boosted["damage"],"kill":boosted["kill_pressure"],"gain":gain,"pool":boosted["pool"]})
	direct.sort_custom(func(a,b): return a["pressure"] > b["pressure"])
	options.sort_custom(func(a,b): return a["gain"] > b["gain"])
	var extra := []
	var risk := 0.0
	for i in options.size():
		var option := options[i]
		var uid: String = option["uid"]
		if i < budget:
			var weight := (0.85 if remaining == 0 else 0.48)*(1.0 if i == 0 else 0.48)
			option["weight"] = weight
			risk += weight*float(option["gain"])
			var normal: Dictionary = by_uid.get(uid,{})
			if normal.is_empty():
				normal = _reply(board.get_op(uid),defender,"pending_vox","",0.0)
				normal.merge({"window":"vox","conditional":true})
				Damage.evaluate(board,defender,normal)
				extra.append(normal)
			normal["vox"] = option.duplicate()
		option.erase("pool")
	coverage["vox_budget"] = budget
	return {"risk":risk,"options":options,"extra":extra}
