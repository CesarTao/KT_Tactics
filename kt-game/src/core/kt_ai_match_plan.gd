extends RefCounted
## Match outlook from AIInterface.observe. Estimates are recalculated from public facts.

const Profiles := preload("res://src/core/kt_dw_profiles.gd")
const MAX_OPTIONS := 6
const MapAnalysis := preload("res://src/core/kt_ai_map_analysis.gd")
const OP_IDS := ["key", "tac", "kill"]


static func evaluate(view: Dictionary, previous := {}, exposure := {}) -> Dictionary:
	view = view.duplicate()
	view["prior"] = previous.get("roles",{})
	if not view.has("side"):
		return {}
	var side: String = view["side"]
	var foe := _other(side)
	var map: Dictionary = view["map"]
	var tp: int = view["tp"]
	var finished: bool = view["phase"] == "GAME_OVER"
	var scoring_turns := 0 if finished else 5 - maxi(tp, 2)
	var own_state: Dictionary = view["sides"][side]
	var enemy_state: Dictionary = view["sides"][foe]
	var own := _roster(view, side, scoring_turns)
	var enemy := _roster(view, foe, scoring_turns)
	var graph := MapAnalysis.graph_for_board(map, {})
	exposure = exposure.duplicate()
	for actor: Dictionary in own["alive"]:
		if not exposure.has(actor["uid"]) and actor["wounds_cur"] <= 0.4 * actor["wounds_max"]:
			exposure[actor["uid"]] = maxf(0.55,exposure.get(actor["uid"],0.0))
	view["exposure"] = exposure
	var own_points := _points(view, side, own["alive"], enemy["alive"], scoring_turns, graph)
	var enemy_points := _points(view, foe, enemy["alive"], own["alive"], scoring_turns, graph)
	var own_targets := _targets(view, own["active"], enemy["alive"], scoring_turns)
	var enemy_targets := _targets(view, enemy["active"], own["alive"], scoring_turns)
	var own_kills := _kills(own_targets, own, enemy, tp, finished)
	var enemy_kills := _kills(enemy_targets, enemy, own, tp, finished)
	var exposed := 0.0
	for actor: Dictionary in own["alive"]:
		exposed += float(exposure.get(actor["uid"],0.0))
	enemy_kills["expected"] = maxi(enemy_kills["expected"],roundi(exposed))
	var enemy_grade := _grade(int(own["dead"]) + int(enemy_kills["expected"]), own["start"])
	var own_grade := _grade(int(enemy["dead"]) + int(own_kills["expected"]), enemy["start"])
	var enemy_tac := _enemy_tac(view, foe, enemy, own, enemy_points, enemy_targets, enemy_kills, scoring_turns)
	var enemy_primary := _primaries(enemy_state, false)
	var enemy_key := _key_outlook(enemy_state, enemy_points, scoring_turns,view.get("mission",1))
	var own_key := _key_outlook(own_state, own_points, scoring_turns,view.get("mission",1))
	var outlook := {"kill_grade": enemy_grade, "kill_now_grade": _grade(own["dead"], own["start"]),
		"kill_vp": enemy_grade + int(enemy_grade > own_grade), "kills_expected": int(own["dead"]) + int(enemy_kills["expected"]),
		"tac_op": enemy_tac["id"], "tac_vp": enemy_tac["expected"], "tac_revealed": enemy_state.has("tac_op"),
		"tac_hypotheses": enemy_tac["hypotheses"], "primary_options": enemy_primary, "key_expected": enemy_key["expected"]}
	var connectors := _connectors(view, own_points, own["active"]) if tp < 4 and not finished else {}
	outlook["projected_losses"] = exposed
	var options := _options(view, own, enemy, own_key, own_points, own_targets, own_kills, outlook, connectors, scoring_turns)
	return {"tp": tp, "score": {"own": _score(own_state), "enemy": _score(enemy_state)}, "enemy": outlook,
		"map_notes": {"name": map.get("name", ""), "close_quarters": map.get("close_quarters", false),
			"closed_connectors": _closed_passages(map).size(), "open_passages": map.get("open_passages", []).size(),
			"teleport_pads": map.get("teleport_pads", {}).size(), "passage_movement_cost": 1,
			"objective_access": own_points.map(func(p): return {"id": p["id"], "controlled_by": p["controlled_by"],
				"secured_by": p["secured_by"], "enemy_apl": p["enemy_apl"], "near_enemy_apl": p["near_enemy_apl"]})},
		"options": options}


static func _options(view: Dictionary, own: Dictionary, enemy: Dictionary, key_outlook: Dictionary, points: Array,
		targets: Array, kills: Dictionary, outlook: Dictionary, connectors: Dictionary, turns: int) -> Array[Dictionary]:
	var state: Dictionary = view["sides"][view["side"]]
	var primaries := _primaries(state, true)
	var score := _score(state)
	var current_grade := _grade(enemy["dead"], enemy["start"])
	var enemy_grade: int = outlook["kill_grade"]
	var distinct := {}
	var opening := int(view["tp"]) == 1
	# Scenario pressure, independent of our chosen kill grade. Keep the forecast separate.
	var threat := _enemy_total(outlook["key_expected"],outlook["tac_vp"],outlook["kill_vp"],outlook["primary_options"])
	if opening and not enemy["alive"].is_empty():
		var key_floor := mini(4, int(outlook["key_expected"]) + int(enemy["alive"].size() >= own["alive"].size()))
		threat = maxi(threat,_enemy_total(key_floor,maxi(3,outlook["tac_vp"]),maxi(2,outlook["kill_vp"]),outlook["primary_options"]))
	var win_target := threat + 1
	var expected := {}
	var attainable := 0
	# A kill can enable Tac VP without crossing a Kill Grade threshold.
	for extra in range(int(kills["ceiling"]) + 1):
		var grade := _grade(int(enemy["dead"]) + extra, enemy["start"])
		var kill_vp := grade + int(grade > enemy_grade)
		var enemy_kill_vp := enemy_grade + int(enemy_grade > grade)
		var tac := _tac(view, view["side"], state.get("tac_op", ""), own, enemy, points, targets, extra, turns)
		for primary: String in primaries:
			if extra == kills["expected"]:
				var mean := {"key":key_outlook["expected"],"tac":roundi(tac["expected"]),"kill":kill_vp}
				expected[primary] = mean["key"] + mean["tac"] + kill_vp + _bonus(mean[primary])
			for key_vp in range(score["key"], int(key_outlook["ceiling"]) + 1):
				for tac_vp in range(score["tac"], int(tac["ceiling"]) + 1):
					var components := {"key": key_vp, "tac": tac_vp, "kill": kill_vp}
					var bonus := _bonus(components.get(primary, 0))
					var total := key_vp + tac_vp + kill_vp + bonus
					attainable = maxi(attainable,total)
					var margin := total - _enemy_total(outlook["key_expected"], outlook["tac_vp"], enemy_kill_vp, outlook["primary_options"])
					var caps := _key_caps(total, outlook["tac_vp"], enemy_kill_vp, outlook["primary_options"])
					var cap: int = caps.values().min()
					var key_cost := _effort(key_vp, score["key"], key_outlook["expected"], 0.60)
					var tac_cost := _effort(tac_vp, score["tac"], tac["expected"], 0.55)
					var kill_cost := _effort(extra, 0, kills["expected"], 0.85)
					var priority := "objectives" if key_vp > score["key"] or cap < outlook["key_expected"] else "protect"
					if extra > 0 and (grade > current_grade or tac_vp > score["tac"]) and kill_cost > key_cost:
						priority = "hunt"
					var won := margin > 0
					# A winning line with fewer stretch targets outranks an optimistic high total.
					var rank: float = (12.0 + minf(float(margin), 3.0) * 1.9 if won else float(margin) * 2.8) - key_cost - tac_cost - kill_cost
					rank -= (2.8 if opening else 1.4) * maxi(0,win_target-total)
					if opening:
						rank -= 2.0 * maxi(0,mini(3,key_outlook["expected"])-key_vp)
					var id := "%s-k%d-t%d-g%d" % [primary, key_vp, tac_vp, grade]
					if distinct.has(id) and distinct[id]["_rank"] >= rank:
						continue
					distinct[id] = {"id": id, "priority": priority,
						"primary_op": primary, "primary_bonus": bonus, "key": key_vp, "tac": tac_vp, "kill": kill_vp,
						"kill_grade": grade, "kills_needed": extra, "total": total, "enemy_key_cap": cap, "enemy_key_cap_by_primary": caps,
						"margin": margin, "feasible": true, "wins_projection": won,
						"enemy_kill_vp": enemy_kill_vp, "_rank": rank}
	var options := distinct.values()
	options.sort_custom(func(a, b): return a["id"] < b["id"] if is_equal_approx(a["_rank"], b["_rank"]) else a["_rank"] > b["_rank"])
	var selected: Array[Dictionary] = []
	var specialties := {}
	# Offer a strong candidate for each distinct approach and pre-lock Primary.
	for option: Dictionary in options:
		var specialty := "%s/%s" % [option["primary_op"], option["priority"]]
		if not specialties.has(specialty):
			selected.append(option)
			specialties[specialty] = true
		if selected.size() == MAX_OPTIONS:
			break
	for option: Dictionary in options:
		if selected.size() == MAX_OPTIONS:
			break
		if option not in selected:
			selected.append(option)
	selected.sort_custom(func(a, b): return a["id"] < b["id"] if is_equal_approx(a["_rank"], b["_rank"]) else a["_rank"] > b["_rank"])
	for option: Dictionary in selected:
		option.erase("_rank")
		option["win_target"] = win_target
		option["attainable"] = attainable
		option["expected_total"] = expected.get(option["primary_op"],score["total"])
		option["forecast_gap"] = maxi(0,win_target-int(option["expected_total"]))
		option["shortfall"] = maxi(0,win_target-int(option["total"]))
		option["roles"] = _roles(view, own, points, targets, option, connectors, turns)
		var limit := "敌方关键分最多 %d" % option["enemy_key_cap"] if option["enemy_key_cap"] >= 0 else "单靠压制敌方关键分仍无法反超"
		option["reason"] = "关键 %d、战术 %d、击杀 %d，主要行动 +%d。%s。预计分差 %+d。" % [
			option["key"], option["tac"], option["kill"], option["primary_bonus"], limit, option["margin"]]
		option["reason"] += " 争胜目标 %d，当前预期 %d，预期差 %d，方案上限 %d，方案差 %d。" % [win_target,option["expected_total"],option["forecast_gap"],attainable,option["shortfall"]]
	return selected


static func _score(state: Dictionary) -> Dictionary:
	return {"key": int(state.get("vp_key", 0)), "tac": int(state.get("vp_tac", 0)), "kill": int(state.get("vp_kill", 0)),
		"total": int(state.get("vp", 0))}


static func _bonus(score: int) -> int:
	return ceili(score / 2.0)


static func _enemy_total(key: int, tac: int, kill: int, primaries: Array) -> int:
	var scores := {"key": key, "tac": tac, "kill": kill}
	var bonus := 0
	for primary: String in primaries:
		bonus = maxi(bonus, _bonus(scores[primary]))
	return key + tac + kill + bonus


static func _key_caps(total: int, tac: int, kill: int, primaries: Array) -> Dictionary:
	var room := total - tac - kill - 1
	var caps := {}
	for primary: String in primaries:
		# key + ceil(key / 2) must fit in the same strict-win budget.
		var cap := floori(room * 2.0 / 3.0) if primary == "key" else room - _bonus(tac if primary == "tac" else kill)
		caps[primary] = clampi(cap, -1, 6)
	return caps


static func _primaries(state: Dictionary, own: bool) -> Array:
	var chosen: String = state.get("primary_op", "")
	if chosen in OP_IDS:
		return [chosen]
	if own and state.get("team_id", "") == "IMP-DW":
		return ["tac", "kill"]
	return OP_IDS


static func _effort(target: int, current: int, expected: int, unit_cost: float) -> float:
	var stretch := maxf(0.0, float(target - expected))
	return float(target - current) * unit_cost + stretch * (1.0 + stretch * 0.75)


static func _other(side: String) -> String:
	return "B" if side == "A" else "A"


static func _grade(kills: int, starting_count: int) -> int:
	return KTEngine.kill_op_grade(kills, starting_count) if starting_count > 0 else 0


static func _roster(view: Dictionary, side: String, scoring_turns: int) -> Dictionary:
	var result := {"alive": [], "active": [], "dead": 0, "start": 0, "tokens": 0, "intel": 0, "retrieval": 0}
	for op: Dictionary in view["operatives"]:
		if op["side"] != side:
			continue
		result["start"] += 1
		if op["incapacitated"]:
			result["dead"] += 1
		elif op["deployed"] and (op["pos"] as Vector2).x >= 0.0 and (op["pos"] as Vector2).y >= 0.0:
			result["alive"].append(op)
			if _can_act(op, view, scoring_turns):
				result["active"].append(op)
			result["tokens"] += int(op.get("dominate_tokens", 0))
			for carried: Variant in op.get("carried", []):
				if carried is Dictionary and carried.get("team", "") == side and carried.get("item", "") in ["intel", "retrieval"]:
					result[carried["item"]] += 1
	return result


static func _can_act(op: Dictionary, view: Dictionary, turns: int) -> bool:
	return turns > 1 or op["ready"] or (op["uid"] == view.get("active_uid") and int(op["ap_left"]) > 0)


static func _apl(op: Dictionary) -> int:
	if op.has("marker_apl"):
		return op["marker_apl"]
	return maxi(1, int(op["apl_base"]) + int(op.get("apl_mod", 0))) + int(op["op_id"] in ["pm_icon_bearer", "ci_censor"])


static func _move(op: Dictionary, view: Dictionary) -> float:
	var movement := float(op["move_base"])
	var ploys: Array = view["sides"][op["side"]].get("active_ploys", [])
	if int(op["wounds_cur"]) * 2 < int(op["wounds_max"]) and "他们无所畏惧" not in ploys:
		movement = maxf(2.0, movement - 2.0)
	return movement


static func _contest(op: Dictionary, objective: Vector2, terrains: Array) -> bool:
	var pos: Vector2 = op["pos"]
	return KTGeometry.in_control_range_at(pos, op["base_radius"], KTGeometry.elevation_at(pos, terrains),
		objective, 0.787, KTGeometry.elevation_at(objective, terrains), terrains)


static func _points(view: Dictionary, side: String, friends: Array, foes: Array, turns: int, graph = null) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var map: Dictionary = view["map"]
	var foe := _other(side)
	var terrain: Array = map["terrains"]
	var territory := KTGeometry.territory_rect(side, map)
	var opposing_territory := KTGeometry.territory_rect(foe, map)
	for obj: Dictionary in map["objectives"]:
		var id: String = obj["id"]
		var pos: Vector2 = obj["pos"]
		var state: Dictionary = view["objectives"].get(id, {})
		var owner := ""
		var home_offset := absf((pos.y - float(map["height"]) * 0.5) if territory.size.x >= float(map["width"]) - 0.01 else (pos.x - float(map["width"]) * 0.5))
		if home_offset >= 0.5:
			owner = side if territory.has_point(pos) else (foe if opposing_territory.has_point(pos) else "")
		var enemy_apl := int(state.get("apl_" + foe.to_lower(), 0))
		var candidates: Array[Dictionary] = []
		var future: Array[Dictionary] = []
		var near_enemy := enemy_apl
		var capacity := int(view.get("vox_budget",{}).get(foe,0))
		var upgrades := 0
		for op: Dictionary in foes:
			var distance: float = (op["pos"] as Vector2).distance_to(pos)
			if graph != null:
				distance = graph.distance(op["pos"], pos, graph.field(pos, _move(op,view), false))
			var bonus := maxi(0,int(op.get("potential_apl",0))-int(op.get("effective_apl",_apl(op))))
			if _contest(op,pos,terrain):
				upgrades += bonus
			elif _can_act(op,view,turns):
				var reach := _move(op,view)+float(op["base_radius"])+1.8
				if distance <= reach:
					near_enemy += _apl(op)
					upgrades += bonus
				elif distance <= reach+3.0 and int(op.get("potential_apl",0)) >= 3:
					if bonus == 0:
						near_enemy += _apl(op)
					elif capacity > 0:
						near_enemy += int(op["potential_apl"])
						capacity -= 1
		near_enemy += mini(capacity,upgrades)
		for op: Dictionary in friends:
			var distance: float = (op["pos"] as Vector2).distance_to(pos)
			if graph != null:
				distance = graph.distance(op["pos"], pos, graph.field(pos, _move(op,view), false))
			var contests := _contest(op, pos, terrain)
			var can_act := _can_act(op, view, turns)
			var ap := int(op["ap_left"]) if turns == 1 and view["active_uid"] == op["uid"] else int(op.get("effective_apl",_apl(op)))
			var reach := _move(op, view) + (3.0 if ap >= 3 else 0.0)
			var can_reach := can_act and ap >= 2 and reach > 0.0 and distance <= reach + float(op["base_radius"]) + 1.8
			var prior: Dictionary = view.get("prior",{}).get(op["uid"],{}) if side == view["side"] else {}
			var initial: String = op.get("opening_objective","") if view["tp"] == 1 else ""
			var keep: bool = prior.get("objective_id",initial) == id
			var fit := Profiles.rating(op)
			var bias := 1.6 * int(keep) + (fit.z - 3.0) * (0.35 if owner != side else 0.12)
			var danger := float(view.get("exposure",{}).get(op["uid"],0.0))
			if op["wounds_cur"] <= op["wounds_max"] * 0.4:
				danger = maxf(danger,0.55)
			var wait := int(not op["ready"] and view.get("active_uid") != op["uid"])
			var window := maxi(0,5-int(view["tp"])-wait)
			if not contests and not can_reach and window >= 2 and distance <= reach*window + 1.8:
				future.append({"uid":op["uid"],"score":bias-distance*0.3-danger*2.0,
					"apl":_apl(op),"can_act":true,"present":false,"eta":maxi(2,ceili((distance-1.8)/maxf(1,reach))),"wait":wait,
					"danger":danger,"keep":keep})
			if contests or can_reach:
				var value := float(_apl(op)) * 0.45 + float(op["wounds_cur"]) * 0.025 - distance * 0.30 + bias - danger * 1.5
				value += (5.0 if can_act else 6.0) if contests else 0.0
				candidates.append({"uid": op["uid"], "present": contests, "apl": _apl(op), "score": value, "can_act": can_act, "danger":danger, "keep":keep})
		candidates.sort_custom(func(a, b): return a["uid"] < b["uid"] if is_equal_approx(a["score"], b["score"]) else a["score"] > b["score"])
		future.sort_custom(func(a,b): return a["score"] > b["score"])
		var priority := 0
		var mission: int = view.get("mission",1)
		match mission:
			KTEngine.Crit.ORB:
				priority = 2 if view.get("orb") != id else 0
			KTEngine.Crit.CLAIM:
				if view["sides"][side].get("claims",{}).get(id,{}).get("tp") == view["tp"]:
					priority = 6
			KTEngine.Crit.CELL:
				priority = 4 if state.has("carrier") and state["controlled_by"] == foe else 0
			KTEngine.Crit.DOWNLOAD:
				priority = -6 if state.has("downloaded") else int(owner != side and view["tp"] >= 3)*4
			KTEngine.Crit.DATA:
				priority = 3*int(state.get("data",0))
			KTEngine.Crit.REBOOT:
				priority = -3 if view.get("disabled_point") == id else 0
			2:
				priority = -5 if state.get("looted") == view["tp"] else 0
			3,7:
				priority = 4 if state.get("signal") == view["tp"] else 0
			4:
				priority = 2 if state.get("aligned") == foe else 0
			5:
				priority = 3 if state.get("holy") == foe else 0
			6:
				if not view["sides"][side].get("extracted",false) and owner == foe:
					priority = 6
			8:
				if view["sides"][side].get("unlock","") == id or (not view["sides"][side].has("unlock") and owner == side):
					priority = 6
			9:
				var number: int = view.get("codes",{}).get(id,0)
				if number > 0:
					var seq: Array = view["sides"][side].get("sequence",[])
					priority = 3*(KTEngine.Crit.longest(seq+[number])-KTEngine.Crit.longest(seq))
		result.append({"mission_priority":priority,"tp":view["tp"],"future":future,"id": id, "pos": pos, "owner": owner, "perspective": side, "secured_by": state.get("secured_by", ""),
			"controlled_by": state.get("controlled_by", ""), "enemy_apl": enemy_apl, "near_enemy_apl": near_enemy,
			"candidates": candidates})
	return result


# Pre-battle estimates use reachable points. During combat the tactical planner
# separately simulates the actual actions and calls the engine settlement.
static func _mission_outlook(state: Dictionary, points: Array, turns: int, mission: int, current: int) -> Dictionary:
	if turns <= 0:
		return {"expected":current,"ceiling":current}
	var reachable := 0
	var held := 0
	var access := {}
	for point in points:
		var side: String = point["perspective"]
		var controlled: bool = point["controlled_by"] == side
		var possible: bool = controlled or not point["candidates"].is_empty() or not point["future"].is_empty()
		if possible:
			reachable += 1
			access[point["owner"]] = true
		held += int(controlled)
	var typical := maxi(held,mini(2,reachable))
	var expected := current
	var ceiling := current
	match mission:
		KTEngine.Crit.ORB,KTEngine.Crit.CLAIM,KTEngine.Crit.REBOOT:
			expected += typical*turns
			ceiling += mini(3 if mission == KTEngine.Crit.REBOOT else 2,reachable)*turns
		KTEngine.Crit.CELL,KTEngine.Crit.DOWNLOAD:
			expected += int(typical>=2)*turns+typical
			ceiling += turns+mini(3,reachable*2)
		KTEngine.Crit.DATA:
			expected += maxi(0,turns-1)*int(typical>=2)+typical*2
			ceiling += maxi(0,turns-1)+reachable*3
		2,3,4,5,7:
			var limit := 3 if mission in [5,7] else 2
			var rate := mini(typical,limit)
			var high := mini(reachable,limit)
			if mission == 2:
				var row: Dictionary = state.get("vp_by_tp",{}).get(points[0]["tp"],{}) if not points.is_empty() else {}
				var taken: int = row.get("key",0)
				expected -= mini(taken,rate)
				ceiling -= mini(taken,high)
			expected += rate*turns
			ceiling += high*turns
		6,8:
			var own: String = points[0]["perspective"] if not points.is_empty() else "A"
			var can_start := access.has(_other(own)) if mission == 6 else access.has(own)
			expected += turns*int(typical >= 2)
			ceiling += turns*int(reachable > 0)
			if mission == 6:
				expected += 2 if can_start else int(state.get("extracted",false))
				ceiling += 2 + int(can_start and not state.get("extracted",false))
			elif state.has("unlock"):
				expected += int(points.any(func(p): return p["id"] == state["unlock"] and p["controlled_by"] == own))*2
				ceiling += 3
			elif can_start:
				expected += 2
				ceiling += 5
		9:
			var saved: Array = state.get("sequence",[])
			expected = KTEngine.Crit.longest(saved)+turns*mini(typical,2)
			ceiling = saved.size()+turns*reachable
	return {"expected":mini(6,expected),"ceiling":mini(6,maxi(expected,ceiling))}


static func _key_outlook(state: Dictionary, points: Array, turns: int, mission := 1) -> Dictionary:
	var current := int(state.get("vp_key", 0))
	if mission != 1:
		return _mission_outlook(state,points,turns,mission,current)
	var held := 0
	var ready := 0
	var plausible := 0
	var enemy := 0
	var stolen := 0
	var plausible_steal := 0
	var deferred: Array[int] = []
	var deferred_steals: Array[int] = []
	for point: Dictionary in points:
		var side: String = point["perspective"]
		var secured: bool = point["secured_by"] == side
		var controlled: bool = point["controlled_by"] == side
		if secured:
			held += 1
			ready += 1
			continue
		var contested: bool = point["secured_by"] == _other(side)
		enemy += int(contested)
		var contest_apl := 0
		for candidate: Dictionary in point["candidates"]:
			if candidate["can_act"] or candidate["present"]:
				contest_apl += int(candidate["apl"])
		var claim: bool = contest_apl > int(point["enemy_apl"]) and point["candidates"].any(func(a): return a["can_act"])
		if claim:
			ready += 1
			stolen += int(contested)
			if controlled or point["enemy_apl"] == 0 or contest_apl > point["near_enemy_apl"]:
				plausible += 1
				plausible_steal += int(contested)
		elif not point.get("future",[]).is_empty():
			var first: Dictionary = point["future"][0]
			var windows := clampi(6-int(first["eta"])-int(point["tp"])-int(first["wait"]),0,turns)
			deferred.append(windows)
			if contested:
				deferred_steals.append(windows)
	var expected := current
	var ceiling := current
	for remaining in range(turns,0,-1):
		var later := deferred.filter(func(w): return w >= remaining).size()
		var steals := deferred_steals.filter(func(w): return w >= remaining).size()
		expected += KTEngine.secure_points(held+mini(1,plausible+later),enemy-mini(1,plausible_steal+steals))
		ceiling += KTEngine.secure_points(ready+later,maxi(0,enemy-stolen-steals))
	return {"expected":mini(6,expected),"ceiling":mini(6,ceiling)}


static func _targets(view: Dictionary, actors: Array, victims: Array, turns: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var terrain: Array = view["map"]["terrains"]
	for victim: Dictionary in victims:
		var bids := {}
		var position: Vector2 = victim["pos"]
		var radius := float(victim["base_radius"])
		var elevation := KTGeometry.elevation_at(position, terrain)
		for actor: Dictionary in actors:
			var from: Vector2 = actor["pos"]
			var actor_radius := float(actor["base_radius"])
			var z := KTGeometry.elevation_at(from, terrain)
			var distance := KTGeometry.edge_distance_3d(from, actor_radius, z, position, radius, elevation)
			var visible := KTGeometry.has_visibility(from, actor_radius, z, position, radius, elevation, terrain)
			var movement := _move(actor, view)
			var approach := movement * (1.0 if turns <= 1 else 1.7) + (3.0 if int(actor.get("potential_apl",0)) >= 3 else 0.0)
			var best := 0.0
			for weapon: Dictionary in actor["weapons"]:
				var rules: Dictionary = weapon.get("rules", {})
				var rating := 0.0
				if weapon["kind"] == "melee" and distance <= movement + 3.0 and (visible or turns > 1):
					rating = 0.8 if distance <= 1.0 and visible else 0.52
				elif weapon["kind"] == "ranged":
					var limit := float(rules.get("range", 0.0))
					if visible and (limit <= 0.0 or distance <= limit):
						rating = 0.69 if victim["order"] == "engage" else 0.48
					elif approach > 0.0 and ((limit <= 0.0 and distance <= 11.0 + approach) or (limit > 0.0 and distance <= limit + approach)):
						rating = 0.39 if visible else 0.25
				var attack := float(weapon["attacks"]) * (7.0 - float(weapon["hit"])) / 6.0 * float(weapon["normal_dmg"])
				best = maxf(best, rating * clampf(attack / maxf(1.0, float(victim["wounds_cur"])), 0.25, 1.25))
			if best > 0.0:
				bids[actor["uid"]] = best
		if not bids.is_empty():
			var strength: float = bids.values().max()
			var threat := 0.0
			for weapon: Dictionary in victim.get("weapons",[]):
				var power := float(weapon["normal_dmg"])*float(weapon["attacks"])*(7.0-float(weapon["hit"]))/6.0
				power *= 1.0+0.25*float(weapon.get("rules",{}).get("piercing",0))
				threat = maxf(threat,clampf((power-8.0)/12.0,0,1))
			result.append({"uid": victim["uid"], "pos": position, "bids": bids, "strength": strength, "threat":threat,
				"save": victim.get("save",4), "heavy": int(victim["wounds_max"]) >= 12, "tokens": int(victim.get("dominate_tokens", 0))})
	result.sort_custom(func(a, b): return a["uid"] < b["uid"] if is_equal_approx(a["strength"], b["strength"]) else a["strength"] > b["strength"])
	return result


static func _kills(targets: Array, own: Dictionary, enemy: Dictionary, tp: int, finished: bool) -> Dictionary:
	if finished or targets.is_empty():
		return {"expected": 0, "ceiling": 0}
	var exposure := 0.0
	for target: Dictionary in targets:
		exposure += float(target["strength"])
	var remaining := 5 - tp
	var active: int = own["active"].size()
	var pressure := clampf(float(active) / maxf(1.0, enemy["alive"].size()), 0.4, 1.4)
	var expected := roundi(exposure * (0.55 + remaining * 0.21) * pressure)
	var ceiling := mini(targets.size(), mini(expected + (2 if remaining > 1 else 1), ceili(active * (0.40 + remaining * 0.15))))
	return {"expected": mini(expected, ceiling), "ceiling": ceiling}


static func _enemy_tac(view: Dictionary, side: String, own: Dictionary, enemy: Dictionary, points: Array,
		targets: Array, kills: Dictionary, turns: int) -> Dictionary:
	var state: Dictionary = view["sides"][side]
	var options: Array[Dictionary] = []
	if state.has("tac_op"):
		options.append(_tac(view, side, state["tac_op"], own, enemy, points, targets, kills["expected"], turns))
	else:
		var archetypes: Array = KTData.get_team(state["team_id"]).get("archetypes", [])
		for op: Dictionary in KTEngine.tac_op_catalog(view.get("season",2025)):
			if op.get("implemented", false) and op["archetype"] in archetypes:
				options.append(_tac(view, side, op["id"], own, enemy, points, targets, kills["expected"], turns))
	if options.is_empty():
		options.append(_tac(view, side, "", own, enemy, points, targets, 0, turns))
	options.sort_custom(func(a, b): return a["ease"] > b["ease"] if not is_equal_approx(a["ease"], b["ease"]) else a["id"] < b["id"])
	var best := options[0].duplicate()
	best["hypotheses"] = options.map(func(option): return {"id": option["id"], "vp": option["expected"]})
	return best


static func _tac(view: Dictionary, side: String, id: String, own: Dictionary, enemy: Dictionary,
		points: Array, targets: Array, new_kills: int, turns: int) -> Dictionary:
	var state: Dictionary = view["sides"][side]
	var map: Dictionary = view["map"]
	var current := int(state.get("vp_tac", 0))
	var expected := 0.0
	var ceiling := 0
	var home: Rect2 = KTGeometry.territory_rect(_other(side), map)
	var abroad := 0
	var ready_abroad := 0
	var reachable := 0
	var contested := 0
	for actor: Dictionary in own["alive"]:
		var distance := KTGeometry.point_to_rect_distance(actor["pos"], home)
		abroad += int(home.grow(-float(actor["base_radius"])).has_point(actor["pos"]))
		ready_abroad += int(actor in own["active"] and distance < _move(actor, view))
	for point: Dictionary in points:
		if not point["candidates"].is_empty():
			reachable += 1
			contested += int(point["near_enemy_apl"] > 0 or point["owner"] == _other(side))
	var active: int = own["active"].size()
	var close: bool = map.get("close_quarters", false)
	if turns <= 0:
		return {"id": id, "expected": current, "ceiling": current, "ease": float(current)}
	match id:
		"26_line","26_seekers","26_devices":
			ceiling = mini(2,own["alive"].size()) * turns
			expected = ceiling * (0.62 if reachable>=2 else 0.38)
		"26_eliminate","26_spoils","26_blood":
			ceiling = mini(6 if id=="26_blood" else turns*2, enemy["alive"].size()*(2 if id=="26_blood" else 1))
			expected = minf(ceiling,new_kills * (0.65 if id=="26_eliminate" else 0.8))
		"26_scan","26_intercept":
			ceiling = mini(2,targets.size())*turns
			expected = ceiling * (0.52 if contested>0 else 0.28)
		"26_sabotage","26_flares","26_scouts","26_ritual":
			ceiling = mini(2,own["alive"].size())*turns
			expected = ceiling * (0.53 if abroad+ready_abroad>0 else 0.25)
		"dominate":
			var tokens: int = own["tokens"]
			var heavy := 0
			for target: Dictionary in targets:
				heavy += int(target["heavy"])
			var scoring := mini(turns, 2)
			var projected_tokens := new_kills + roundi(new_kills * float(heavy) / maxi(1, targets.size()))
			ceiling = mini(scoring * 3, tokens + new_kills + mini(new_kills, heavy))
			expected = minf(scoring * 3, tokens * 0.85 + projected_tokens * (0.82 if scoring == 1 else 0.68))
		"rout":
			var zone: Rect2 = map["drop_zone_" + _other(side).to_lower()]
			var usable := 0
			var heavy := 0
			for target: Dictionary in targets:
				if KTGeometry.point_to_rect_distance(target["pos"], zone) <= 6.0:
					usable += 1
					heavy += int(target["heavy"])
			var available := mini(new_kills, usable)
			ceiling = mini(turns * 2, available + mini(available, heavy))
			expected = ceiling * 0.66
		"retrieval":
			var already: int = own["retrieval"]
			var searches := mini(active * turns, maxi(0, reachable - current))
			ceiling = already + searches * 2
			expected = already * 0.85 + searches * 1.20
		"steal_intel":
			var markers: int = own["intel"]
			if markers + new_kills > 0:
				ceiling = turns + markers + new_kills
				expected = markers * 0.85 + turns * (0.78 if markers > 0 else 0.38) + new_kills * 0.45
		"sweep_clear":
			ceiling = mini(turns * 2, turns * mini(active, contested) + new_kills)
			expected = ceiling * 0.59
		"plant_devices":
			ceiling = mini(2, contested) * turns if active > 0 or current > 0 else 0
			expected = ceiling * (0.67 if active >= 4 else 0.45)
		"martyrs":
			ceiling = mini(turns * 2, contested * 2) if not own["alive"].is_empty() and (own["dead"] > 0 or not enemy["active"].is_empty()) else 0
			expected = ceiling * 0.49
		"track_enemy", "surveil":
			var measurable: int = mini(active, targets.size())
			ceiling = mini(2, measurable) * turns
			expected = ceiling * (0.49 if close else 0.64)
		"flank", "plant_banner", "envoy":
			var forward := ready_abroad + abroad
			if forward > 0 and not own["alive"].is_empty():
				ceiling = mini(2, forward + int(id != "flank")) * turns
				expected = ceiling * (0.34 if close else 0.50) + mini(1, abroad) * 0.55
	ceiling = mini(6, current + ceiling)
	return {"id": id, "expected": mini(ceiling, current + roundi(expected)), "ceiling": ceiling, "ease": current + expected}


static func _roles(view: Dictionary, own: Dictionary, points: Array, targets: Array, option: Dictionary,
		connectors: Dictionary, turns: int) -> Dictionary:
	var side: String = view["side"]
	var foe := _other(side)
	var score := _score(view["sides"][side])
	var roles := {}
	if turns <= 0:
		return roles
	var ordered := points.duplicate()
	var need := maxi(0,int(option["key"])-int(score["key"]))
	var rate := ceili(float(need)/maxi(1,turns))
	var secured_count := points.filter(func(point): return point["secured_by"] == side).size()
	var expand := rate > secured_count
	ordered.sort_custom(func(a, b):
		var left := int(a.get("mission_priority",0)) + int(expand and a["secured_by"] != side)*3 + _point_priority(a, side, option["enemy_key_cap"]) - 10 * int(a["candidates"].is_empty())
		var right := int(b.get("mission_priority",0)) + int(expand and b["secured_by"] != side)*3 + _point_priority(b, side, option["enemy_key_cap"]) - 10 * int(b["candidates"].is_empty())
		return a["id"] < b["id"] if left == right else left > right)
	for point: Dictionary in ordered:
		var controlled: bool = point["controlled_by"] == side
		var secured: bool = point["secured_by"] == side
		var has_stakes: bool = option["key"] > score["key"] or option["enemy_key_cap"] < 6 or option.get("forecast_gap",0) > 0
		if not has_stakes and not controlled:
			continue
		var required := int(point["enemy_apl"]) + 1
		var assigned_holder := false
		var bids: Array = point["candidates"].duplicate()
		if not secured and (point["owner"] != foe or point["secured_by"] == foe or point.get("mission_priority",0) > 0):
			bids.append_array(point.get("future",[]))
		var needs_backup := false
		var lead := ""
		for candidate: Dictionary in bids:
			var uid: String = candidate["uid"]
			if needs_backup and (candidate.get("danger",0.0) >= 0.45 or not own["alive"].any(func(op): return op["uid"] == uid and op["ready"])):
				continue
			if roles.has(uid) or required <= 0 or (not candidate["can_act"] and not candidate["present"]):
				continue
			var kind := "deny" if point["controlled_by"] == foe or point["secured_by"] == foe else "claim"
			if controlled and secured and candidate["present"] and (point["owner"] != side or not assigned_holder):
				kind = "hold"
				assigned_holder = true
			roles[uid] = {"kind": kind, "objective_id": point["id"], "pos": point["pos"],
				"priority": 3 if point["owner"] != side else 2,
				"reason": "保留能独立维持控制的守员" if kind == "hold" else "争取控点并压低对手关键分"}
			roles[uid]["stage"] = "relieve" if needs_backup else ("approach" if candidate.has("eta") else kind)
			roles[uid]["eta"] = candidate.get("eta",1)
			roles[uid]["retained"] = candidate.get("keep",false)
			if needs_backup:
				roles[uid]["cover_for"] = lead
			if not needs_backup and candidate.get("danger",0.0) >= 0.45 and (not secured or point["near_enemy_apl"] > 0):
				lead = uid
				needs_backup = true
				required = 1
			else:
				required -= int(candidate["apl"])
	if not connectors.is_empty():
		var mover: String = connectors["uid"]
		var prior: Dictionary = roles.get(mover, {})
		var connector := connectors.duplicate()
		connector.erase("uid")
		if prior.is_empty():
			roles[mover] = connector
		elif prior["kind"] in ["claim", "deny"] and prior.get("objective_id") == connector["objective_id"]:
			_add_secondary(prior, connector)
	var tac: String = view["sides"][side].get("tac_op", "")
	var desired_tac: bool = option["tac"] > score["tac"]
	var tac_kills := desired_tac and tac in ["dominate", "rout", "steal_intel"]
	var wants_kill: bool = option["kills_needed"] > 0 or tac_kills
	var assigned_targets := {}
	var assigned_tac_points := {}
	for actor: Dictionary in own["alive"]:
		var uid: String = actor["uid"]
		if roles.has(uid):
			continue
		if tac == "dominate" and desired_tac and int(actor.get("dominate_tokens", 0)) > 0:
			roles[uid] = {"kind": "support", "pos": actor["pos"], "priority": 3, "reason": "保存存活携带者的主宰标记"}
			continue
		var prior: Dictionary = view.get("prior",{}).get(uid,{})
		var target := _target_for(uid, targets, assigned_targets, desired_tac and tac in ["dominate", "rout"], foe, view["map"],prior.get("target_uid",""),actor)
		if not target.is_empty() and wants_kill:
			roles[uid] = {"kind": "kill", "pos": target["pos"], "target_uid": target["uid"],
				"priority": 3 if option["priority"] == "hunt" else 2, "reason": "追击可达目标，争取击杀等级及任务标记"}
			assigned_targets[target["uid"]] = int(assigned_targets.get(target["uid"], 0)) + 1
			continue
		roles[uid] = {"kind": "support", "pos": actor["pos"], "priority": 1, "reason": "保留机动空间，支援受威胁目标"}
	for point: Dictionary in ordered:
		for actor: Dictionary in own["alive"]:
			var primary: Dictionary = roles[actor["uid"]]
			if primary["kind"] not in ["hold", "claim", "deny"] or primary.get("objective_id") != point["id"]:
				continue
			if desired_tac and tac == "dominate" and int(actor.get("dominate_tokens", 0)) > 0:
				_add_secondary(primary, {"kind": "support", "pos": primary["pos"], "priority": 1,
					"reason": "维持主要控点任务，同时保护己方主宰标记"})
			var ap := _secondary_ap(actor, point, view)
			if ap <= 0:
				continue
			if desired_tac and int(view["tp"]) >= 2 and not assigned_tac_points.has(point["id"]) \
					and _point_tac_compatible(tac, point, actor):
				_add_secondary(primary, {"kind": "tac", "tac_op": tac, "objective_id": point["id"], "pos": point["pos"],
					"priority": 1, "reason": "取得该点控制后，使用余下行动点完成战术行动"})
				assigned_tac_points[point["id"]] = true
				ap -= 1
			if ap > 0 and wants_kill and _contest(actor, point["pos"], view["map"]["terrains"]):
				var shot := _point_shot(actor, targets, assigned_targets, view)
				if not shot.is_empty():
					_add_secondary(primary, {"kind": "kill", "target_uid": shot["uid"], "pos": shot["pos"],
						"priority": 1, "reason": "保留控点位置，有余裕时射击可攻击的目标"})
					assigned_targets[shot["uid"]] = 1
	if desired_tac and tac not in ["dominate", "rout"]:
		for actor: Dictionary in own["alive"]:
			var uid: String = actor["uid"]
			if roles[uid]["kind"] != "support":
				continue
			var target := _target_for(uid, targets, assigned_targets, false, foe, view["map"])
			var goal := _tac_goal(actor, tac, points, target, view["map"], foe, assigned_tac_points)
			if not goal.is_empty():
				goal.merge({"kind": "tac", "tac_op": tac, "priority": 2, "reason": "完成战术行动的计分条件"})
				roles[uid] = goal
				if goal.has("objective_id"):
					assigned_tac_points[goal["objective_id"]] = true
	for actor: Dictionary in own["alive"]:
		var uid: String = actor["uid"]
		if not actor["ready"] or view.get("exposure",{}).get(uid,0.0) < 0.45:
			continue
		var duty: Dictionary = roles[uid]
		if duty["kind"] in ["kill","support","connector"] or duty.get("stage") == "approach":
			roles[uid] = {"kind":"survive","priority":3,"pos":actor["pos"],"reason":"隐蔽撤离或消除紧迫威胁"}
		else:
			duty["at_risk"] = true
	_cover_exposed_lane(view,own["alive"],points,roles)
	_pair_support(view,own["alive"],roles,ordered,expand)
	for actor: Dictionary in own["alive"]:
		roles[actor["uid"]]["specialty"] = Profiles.DUTY.get(actor["op_id"],"")
	return roles


# An isolated attacker can be lost without ever having been a point holder.
# Cover an uncovered scoring route, without stripping another assignment.
# Pair a contested approach with a reachable counter-charge or firing position.
# Existing scoring assignments are preserved. An unthreatened secured point can lend support.
static func _pair_support(view: Dictionary, actors: Array, roles: Dictionary, points: Array, expand: bool) -> void:
	var armour := Profiles.armour_mix(view["operatives"].filter(func(op): return op["side"] != view["side"] and op["wounds_cur"] > 0))
	var reserved := {}
	for point: Dictionary in points:
		if point["secured_by"] == view["side"] or (not expand and point["near_enemy_apl"] == 0):
			continue
		var leads := roles.keys().filter(func(uid): return roles[uid].get("objective_id") == point["id"] and roles[uid]["kind"] in ["claim","deny"])
		if leads.size() != 1:
			continue
		var lead: String = leads[0]
		var high := -INF
		var partner := ""
		var anchor := Vector2.ZERO
		for actor: Dictionary in actors:
			var uid: String = actor["uid"]
			var duty: Dictionary = roles[uid]
			if uid == lead or reserved.has(uid) or not actor["ready"] or duty["kind"] not in ["kill","support","hold"] or duty.get("priority",1) >= 3:
				continue
			if duty["kind"] == "hold" and not points.any(func(p): return p["id"] == duty["objective_id"] and p["near_enemy_apl"] == 0 and p["secured_by"] == view["side"]):
				continue
			var fit := Profiles.rating(actor,armour)
			var pos: Vector2 = actor["pos"]
			var meet := (point["pos"] as Vector2).move_toward(pos,3.0 if fit.x >= fit.y else 5.0)
			if pos.distance_to(meet) > _move(actor,view)+3.0:
				continue
			var value := maxf(fit.x,fit.y)+fit.z*0.25-pos.distance_to(meet)*0.32
			if value > high:
				high = value
				partner = uid
				anchor = meet
		if partner != "":
			reserved[partner] = true
			roles[lead]["partner"] = partner
			roles[partner]["assist"] = lead
			roles[partner]["rally"] = anchor


static func _cover_exposed_lane(view: Dictionary, actors: Array, points: Array, roles: Dictionary) -> void:
	var risk: Dictionary = view.get("exposure",{})
	for actor: Dictionary in actors:
		var uid: String = actor["uid"]
		if roles.values().any(func(r): return r.get("cover_for") == uid):
			continue
		if float(risk.get(uid,0.0)) < 0.45:
			continue
		var best := {}
		var high := -INF
		for point: Dictionary in points:
			if point["secured_by"] == view["side"]:
				continue
			if roles.keys().any(func(id): return id != uid and roles[id].get("objective_id") == point["id"]):
				continue
			for bid: Dictionary in point["candidates"] + point.get("future",[]):
				var reserve: String = bid["uid"]
				if not actors.any(func(a): return a["uid"] == reserve and a["ready"] and a.get("dominate_tokens",0) == 0):
					continue
				if reserve == uid or roles[reserve]["kind"] not in ["kill","support"] or risk.get(reserve,0.0) >= 0.45:
					continue
				var value := float(bid["score"]) - 0.18 * (actor["pos"] as Vector2).distance_to(point["pos"])
				value += 2.0 * int(point["owner"] == view["side"])
				if value > high:
					high = value
					best = {"uid":reserve,"kind":"claim","stage":"relieve","priority":3,
						"objective_id":point["id"],"pos":point["pos"],"cover_for":uid,
						"reason":"高风险交换前，提前接替无人负责的得分路线"}
		if not best.is_empty():
			roles[best["uid"]] = best


static func _add_secondary(primary: Dictionary, role: Dictionary) -> void:
	if not primary.has("secondary_roles"):
		primary["secondary_roles"] = []
	primary["secondary_roles"].append(role)


static func _secondary_ap(actor: Dictionary, point: Dictionary, view: Dictionary) -> int:
	var active: bool = actor["uid"] == view.get("active_uid")
	if (active and view.get("counteract", false)) or (not active and not actor["ready"]):
		return 0
	var ap := int(actor["ap_left"]) if active else int(actor.get("effective_apl",maxi(1, int(actor["apl_base"]) + int(actor.get("apl_mod", 0)))))
	if not _contest(actor, point["pos"], view["map"]["terrains"]):
		ap -= 1  # Reserve an action for reaching the primary objective.
	if int(view["tp"]) >= 2 and point["secured_by"] != actor["side"]:
		ap -= 1  # Securing an unsecured point takes precedence over optional actions.
	return ap


static func _point_tac_compatible(tac: String, point: Dictionary, actor: Dictionary) -> bool:
	match tac:
		"retrieval":
			return actor.get("carried", []).is_empty()
		"plant_devices":
			return point["owner"] == _other(actor["side"]) or int(point["near_enemy_apl"]) > 0
		"sweep_clear":
			return point["owner"] != actor["side"]
	return false


static func _point_shot(actor: Dictionary, targets: Array, assigned: Dictionary, view: Dictionary) -> Dictionary:
	var used: Array = actor.get("actions_taken", []) if actor["uid"] == view.get("active_uid") else []
	if "shoot" in used or (actor["uid"] == view.get("active_uid") and actor["order"] != "engage"):
		return {}
	var operatives: Array = view["operatives"]
	for target: Dictionary in targets:
		if assigned.has(target["uid"]) or not target["bids"].has(actor["uid"]):
			continue
		var enemy_index := operatives.find_custom(func(op): return op["uid"] == target["uid"])
		if enemy_index < 0:
			continue
		for weapon: Dictionary in actor["weapons"]:
			if weapon["kind"] == "ranged" and KTGeometry.evaluate_shot(actor, operatives[enemy_index], weapon, view)["valid"]:
				return target
	return {}


static func _point_priority(point: Dictionary, side: String, key_cap: int) -> int:
	if point["secured_by"] == side and point["controlled_by"] == side and point["enemy_apl"] == 0:
		return 9
	if point["owner"].is_empty():
		return 8
	if point["secured_by"] == _other(side) and key_cap <= 3:
		return 7
	return 6 if point["owner"] == side else 4


static func _target_for(uid: String, targets: Array, assigned: Dictionary, tac_kills: bool, foe: String, map: Dictionary, prior := "", actor: Dictionary = {}) -> Dictionary:
	var best := {}
	var high := 0.0
	var drop: Rect2 = map["drop_zone_" + foe.to_lower()]
	for target: Dictionary in targets:
		var bid: float = target["bids"].get(uid, 0.0)
		if bid == 0.0:
			continue
		var score := bid + 0.38*float(target.get("threat",0)) + 0.17 * int(target["tokens"]) - 0.20 * int(assigned.get(target["uid"], 0))
		score += 0.18 * int(target["uid"] == prior)
		if not actor.is_empty():
			score += 0.04 * maxf(Profiles.rating(actor).x,Profiles.fire(actor,target.get("save",4)))
		if tac_kills:
			score += 0.12 * int(target["heavy"]) + 0.07 * int(KTGeometry.point_to_rect_distance(target["pos"], drop) <= 6.0)
		if score > high:
			best = target
			high = score
	return best


static func _tac_goal(actor: Dictionary, tac: String, points: Array, target: Dictionary, map: Dictionary, foe: String,
		assigned_points: Dictionary) -> Dictionary:
	if tac in ["track_enemy", "surveil", "steal_intel"] and not target.is_empty():
		return {"pos": target["pos"], "target_uid": target["uid"]}
	if tac in ["flank", "envoy", "plant_banner"]:
		var margin := KTEngine.MINE_RADIUS if tac == "plant_banner" else float(actor["base_radius"]) + 0.25
		var territory := KTGeometry.territory_rect(foe, map).grow(-margin)
		var origin: Vector2 = actor["pos"]
		return {"pos": origin.clamp(territory.position, territory.end)}
	for point: Dictionary in points:
		if not assigned_points.has(point["id"]) and point["candidates"].any(func(candidate): return candidate["uid"] == actor["uid"]):
			return {"pos": point["pos"], "objective_id": point["id"]}
	return {}


static func _closed_passages(map: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var passages: Dictionary = map.get("passage_features", {})
	for id: String in passages:
		if not passages[id]["open"]:
			result.append({"id": id, "feature": passages[id]})
	return result


static func _connectors(view: Dictionary, points: Array, actors: Array) -> Dictionary:
	var map: Dictionary = view["map"]
	var best := {}
	var best_value := 0.0
	for item: Dictionary in _closed_passages(map):
		var id: String = item["id"]
		var feature: Dictionary = item["feature"]
		var kind: String = feature["kind"]
		if kind not in ["hatch", "breach"]:
			continue
		var rect: Rect2 = feature["blocker"]["rect"]
		var center := rect.get_center()
		var axis := Vector2.RIGHT if feature["axis"] == 0 else Vector2.DOWN
		var preview := view.duplicate()
		preview["map"] = map.duplicate(true)
		KTEngine._set_passage_open(preview["map"], id, true)
		for actor: Dictionary in actors:
			var origin: Vector2 = actor["pos"]
			var radius := float(actor["base_radius"])
			var movement := _move(actor, view)
			var distance := KTGeometry.point_to_rect_distance(origin, rect) - radius
			if distance > movement + 1.0:
				continue
			var facing := signf((center - origin).dot(axis))
			var clearance := rect.size.dot(axis) * 0.5 + radius + 0.22
			var near := center - facing * axis * clearance
			var far := center + facing * axis * clearance
			var ap := _apl(actor)
			var used: Array = []
			if view.get("active_uid") == actor["uid"]:
				if view.get("counteract", false):
					continue
				ap = int(actor["ap_left"])
				used = actor.get("actions_taken", [])
			elif not actor["ready"]:
				continue
			var already_near := distance <= 1.0001 and _nearest_passage(view, actor, origin, kind) == id
			if facing == 0.0:
				continue
			var position := origin if already_near else near
			var approach_kind := "dash"
			if not already_near:
				if _nearest_passage(view, actor, near, kind) != id:
					continue
				if "dash" in used or not KTGeometry.validate_move_path([origin, near], actor, "dash", 3.0, view)["ok"]:
					approach_kind = "reposition"
					if "reposition" in used or not KTGeometry.validate_move_path([origin, near], actor, "reposition", movement, view)["ok"]:
						continue
			var terrain_action := "operate_hatch" if kind == "hatch" else "breach"
			var cost := int(KTEngine.TERRAIN_ACTIONS[terrain_action]["cost"]) + int(not already_near)
			if kind == "breach" and ap <= cost and _can_use_charge(view, actor, id, already_near):
				terrain_action = "breach_charge"
				cost -= 1
			var prepares_only := cost == ap and kind == "breach" and not already_near
			if ap <= cost and not prepares_only:
				continue
			var crossing_kind := "dash" if not prepares_only and not already_near and approach_kind == "reposition" else "reposition"
			if not prepares_only and crossing_kind in used:
				if not already_near or "dash" in used:
					continue
				crossing_kind = "dash"
			var limit := 3.0 if crossing_kind == "dash" else movement
			var approaching := actor.duplicate()
			approaching["pos"] = position
			var crossing := KTGeometry.validate_move_path([position, far], approaching, crossing_kind, limit, preview)
			if not crossing["ok"] or crossing["passage_cost"] < 1:
				continue
			var landing := approaching.merged({"pos": far}, true)
			if _connector_exposure(approaching, landing, view, preview):
				continue
			for point: Dictionary in points:
				var goal: Vector2 = point["pos"]
				if point["secured_by"] == view["side"] or (goal - center).dot(axis) * facing < 2.0:
					continue
				var value := origin.distance_to(goal) - far.distance_to(goal) - 0.3 * int(point["enemy_apl"])
				value -= 0.6 if prepares_only else 0.0
				if view.get("prior",{}).get(actor["uid"],{}).get("objective_id",actor.get("opening_objective","")) == point["id"]:
					value += 1.5
				if value <= maxf(1.0, best_value) or far.distance_to(goal) > movement + 2.0:
					continue
				if view["tp"] == 1 and _contest(landing, goal, preview["map"]["terrains"]):
					continue
				best_value = value
				best = {"uid": actor["uid"], "kind": "connector", "passage_id": id, "objective_id": point["id"],
					"pos": far, "approach": near, "priority": 3, "terrain_action": terrain_action, "prepares_only": prepares_only,
					"reason": "先破拆可达墙体，为后续进点开路" if prepares_only else "开通并通过有利通道，首轮停在点外"}
	return best


static func _connector_exposure(near: Dictionary, far: Dictionary, view: Dictionary, preview: Dictionary) -> bool:
	for foe: Dictionary in view["operatives"]:
		if foe["side"] == near["side"] or foe["incapacitated"] or not foe["deployed"] or not (foe["ready"] or foe["guard_active"]):
			continue
		for weapon: Dictionary in foe["weapons"]:
			if weapon["kind"] != "ranged" or KTGeometry.evaluate_shot(foe, near, weapon, view)["valid"]:
				continue
			if KTGeometry.evaluate_shot(foe, near, weapon, preview)["valid"] or KTGeometry.evaluate_shot(foe, far, weapon, preview)["valid"]:
				return true
	return false


static func _can_use_charge(view: Dictionary, actor: Dictionary, id: String, already_near: bool) -> bool:
	if actor["uid"] == view.get("active_uid") and already_near:
		return view["commands"].get("breach_charge", {}).get("target") == id
	if not KTCombat.has_equipment(view["sides"][actor["side"]], KTEngine.BREACHING_CHARGE_EQUIPMENT):
		return false
	# An already-open wall may have consumed the once-per-battle charge.
	return not view["map"]["open_passages"].any(func(passage): return passage["kind"] == "breach")


static func _nearest_passage(view: Dictionary, actor: Dictionary, position: Vector2, kind: String) -> String:
	var features: Dictionary = view["map"].get("passage_features", {})
	var closest := ""
	var best := INF
	for id: String in features:
		if features[id]["kind"] != kind or (kind == "breach" and features[id]["open"]):
			continue
		var distance := maxf(0.0, KTGeometry.point_to_rect_distance(position, features[id]["blocker"]["rect"]) - float(actor["base_radius"]))
		if distance <= 1.0001 and (distance < best or (distance == best and id < closest)):
			closest = id
			best = distance
	return closest
