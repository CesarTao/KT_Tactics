extends RefCounted
## Deathwatch's pre-battle policy. Only the engine confirms choices and placements.

const TEAM := "IMP-DW"
const SERGEANT := "dw_sergeant"
const PROTECTOR := "dw_protector"
const AMMO := "dw_rule_6"
const FINGER := "dw_rule_3"
const UTILITY := "UNI-EQ-utilitygrenades"



const FIXED_EQUIPMENT := ["dw_rule_5", "dw_rule_4"]
const Profiles := preload("res://src/core/kt_dw_profiles.gd")
const MELEE := [SERGEANT, PROTECTOR, "dw_blademaster", "dw_crusher", "dw_headhunter"]
const ROLES := ["defend", "center", "attack"]

const GRID_STEP := 0.8
const GRID_OFFSET := Vector2(0.65, 0.65)


static func roster_candidates(engine: KTEngine, side: String) -> Array[Dictionary]:
	if _team_id(engine, side) != TEAM:
		return []
	var opponent := KTData.get_team(_team_id(engine, _other(side)))
	var size := _standard_size(opponent)
	var team := KTData.get_team(TEAM)
	var names := _catalog_names(team["operatives"], "name")
	var ranked := Profiles.rank_squads(team,size,str(engine.state["map"].get("id","")).begins_with("volkus"),Profiles.armour_mix(opponent.get("operatives",[])))
	var choices: Array[Dictionary] = []
	var used := {}
	# Promote distinct combinations after the best raw score.
	var count := ranked.size()
	while choices.size() < 5 and not ranked.is_empty():
		var best := 0
		var high := -INF
		for i in ranked.size():
			var value: float = ranked[i]["score"]
			for id in ranked[i]["ids"]:
				value -= 0.55 * int(used.get(id,0))
			if value > high:
				best = i
				high = value
		var row: Dictionary = ranked.pop_at(best)
		for id in row["ids"]:
			used[id] = int(used.get(id,0))+1
		var reason: String = row["duties"]
		if PROTECTOR in row["ids"]:
			reason += "。优先考虑庇护者独立争点，减轻队友支援压力。"
		var choice := _choice("roster", row["ids"], {}, names, reason)
		choice["evaluated"] = count
		choice["rating"] = row["score"]
		choices.append(choice)
	return choices


static func equipment_candidates(engine: KTEngine, side: String) -> Array[Dictionary]:
	if _team_id(engine, side) != TEAM or engine.state["phase"] != "EQUIP":
		return []
	var setup: Dictionary = engine.state["setup"]
	var opponent := _other(side)
	var enemy_roster: Array = setup["rosters"][opponent] # EQUIP begins after the roster reveal.
	var long_guns := _long_range_count(engine.roster_pool(opponent), enemy_roster)
	var shooting_team := long_guns >= 3 and long_guns * 2 >= enemy_roster.size()
	var own_roster: Array = setup["rosters"][side]
	var own_guns := _long_range_count(engine.roster_pool(side), own_roster)
	var melee_count := own_roster.filter(func(id: String) -> bool: return id in MELEE).size()
	var limit := engine.equipment_limit(side)
	var available := _catalog_names(engine.equipment_options(side) + KTEngine.universal_equipment_options(), "title", true)
	var required: Array = []
	for id: String in FIXED_EQUIPMENT:
		if available.has(id):
			required.append(id)
	var reasons: Array[String] = ["手环与伺服机仆"]
	if shooting_team and available.has(UTILITY):
		required.append(UTILITY)
		reasons.append("双烟雾封锁射击线")

	var melee_first := melee_count >= 3 and (own_guns < 2 or _close_quarters(engine))
	var preference := [FINGER, AMMO, UTILITY] if melee_first else [AMMO, FINGER, UTILITY]
	var optional: Array[String] = []
	for id: String in preference:
		if available.has(id) and not required.has(id):
			optional.append(id)
	var open := limit - required.size()
	var opts := {"utility": "smoke2" if shooting_team else "mix"}
	var choices: Array[Dictionary] = []
	if open <= 0:
		choices.append(_equipment_choice(required.slice(0, limit), opts, available, reasons))
		return choices
	var prefix := required + optional.slice(0, open - 1)
	for id: String in optional.slice(open - 1):
		choices.append(_equipment_choice(prefix + [id], opts, available, reasons))
		if choices.size() == 3:
			break
	if choices.is_empty():
		choices.append(_equipment_choice(required + optional, opts, available, reasons))
	if not shooting_team and UTILITY in choices[0]["ids"]:
		var mix := "stun2" if _close_quarters(engine) else "smoke2"
		var alternate := _equipment_choice(choices[0]["ids"], {"utility": mix}, available, reasons)
		choices.insert(mini(choices.size(), 2), alternate)
		choices.resize(mini(choices.size(), 3))
	return choices


static func _equipment_choice(ids: Array, opts: Dictionary, names: Dictionary, reasons: Array[String]) -> Dictionary:
	var choice := _choice("equipment", ids, opts if UTILITY in ids else {}, names, "；".join(reasons))
	if UTILITY in ids:
		var mix: String = opts["utility"]
		choice["id"] += ":" + mix
		choice["label"] += "（%s）" % {"smoke2": "烟雾 ×2", "stun2": "震荡 ×2", "mix": "烟雾和震荡各一枚"}[mix]
	return choice


static func _choice(kind: String, ids: Array, opts: Dictionary, names: Dictionary, reason: String) -> Dictionary:
	var labels := PackedStringArray()
	for id: String in ids:
		labels.append(str(names[id]))
	return {"id": "%s:%s" % [kind, ",".join(ids)], "ids": ids,
			"opts": opts.duplicate(), "label": "、".join(labels), "reason": reason}


static func _catalog_names(entries: Array, field: String, implemented_only := false) -> Dictionary:
	var result := {}
	for entry: Dictionary in entries:
		if not implemented_only or bool(entry.get("implemented", true)):
			result[entry["id"]] = entry[field]
	return result


static func _team_id(engine: KTEngine, side: String) -> String:
	return str(engine.state["sides"][side]["team_id"])


static func _standard_size(team: Dictionary) -> int:
	return int(team.get("roster_size", team.get("canonical_roster", []).size()))


static func _long_range_count(pool: Array, roster: Array) -> int:
	var armed := {}
	for profile: Dictionary in pool:
		for weapon: Dictionary in profile["weapons"]:
			var reach := float(weapon.get("rules", {}).get("range", 0.0))
			if weapon["kind"] == "ranged" and (reach <= 0.0 or reach > 8.0):
				armed[profile["id"]] = true
				break
	return roster.filter(func(id: String) -> bool: return armed.has(id)).size()


static func _other(side: String) -> String:
	return "B" if side == "A" else "A"


static func _drop_zone(engine: KTEngine, side: String) -> Rect2:
	return engine.state["map"]["drop_zone_" + side.to_lower()]


static func _close_quarters(engine: KTEngine) -> bool:
	return engine.state["map"].get("close_quarters", false)


static func choose_tac_op(engine: KTEngine, side: String) -> Dictionary:
	for option: Dictionary in engine.tac_op_options(side):
		if option["id"] == "dominate" and option["implemented"]:
			return engine.choose_tac_op(side, "dominate")
	return engine.choose_tac_op(side, engine.default_tac_op(side))


static func equipment_deploy_next(engine: KTEngine, side: String) -> Dictionary:
	var pending := engine.eq_pending(side)
	if pending.is_empty() or engine.eq_deploy_side() != side:
		return {"ok": false}
	return engine.ai_eq_deploy_next()


static func _route_grid(map: Dictionary) -> AStarGrid2D:
	# Coarse strategic routing. Closed hatches and breach points carry opening costs.
	var extent := Vector2i((KTData.board_size(map) - GRID_OFFSET * 2.0) / GRID_STEP) + Vector2i.ONE
	var grid := AStarGrid2D.new()
	grid.region = Rect2i(Vector2i.ZERO, extent)
	grid.cell_size = Vector2.ONE * GRID_STEP
	grid.offset = GRID_OFFSET
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.update()
	var features: Dictionary = map.get("passage_features", {})
	var approaches := {}
	for key: String in features:
		var feature: Dictionary = features[key]
		var passage: Rect2 = feature["blocker"]["rect"]
		for wall: String in feature.get("wall_ids", []):
			approaches[wall] = passage
	for terrain: Dictionary in map["terrains"]:
		if not KTGeometry.is_impassable_terrain(terrain):
			continue
		var id := str(terrain["id"])
		var rect: Rect2 = terrain["rect"]
		var lower := Vector2i(((rect.position - GRID_OFFSET - Vector2.ONE) / GRID_STEP).floor()).max(Vector2i.ZERO)
		var upper := Vector2i(((rect.end - GRID_OFFSET + Vector2.ONE) / GRID_STEP).ceil()).min(extent - Vector2i.ONE)
		for y in range(lower.y, upper.y + 1):
			for x in range(lower.x, upper.x + 1):
				var cell := Vector2i(x, y)
				var point := grid.get_point_position(cell)
				if not KTGeometry.circle_intersects_rect(point, 0.62, rect):
					continue
				if features.has(id):
					var feature: Dictionary = features[id]
					var weight := 1.0 if feature["open"] else (2.4 if feature["kind"] == "hatch" else 4.5)
					grid.set_point_weight_scale(cell, maxf(weight, grid.get_point_weight_scale(cell)))
				elif approaches.has(id) and (approaches[id] as Rect2).grow(0.3).has_point(point) and not rect.has_point(point):
					continue
				elif terrain["kind"] in ["light", "razor_wire"]:
					grid.set_point_weight_scale(cell, maxf(2.7, grid.get_point_weight_scale(cell)))
				else:
					grid.set_point_solid(cell)
	return grid


static func _nearest_cell(grid: AStarGrid2D, pos: Vector2) -> Vector2i:
	var rounded := Vector2i(((pos - GRID_OFFSET) / GRID_STEP).round())
	var extent := grid.region.size
	var best := Vector2i(-1, -1)
	var distance := INF
	for y in range(maxi(0, rounded.y - 2), mini(extent.y, rounded.y + 3)):
		for x in range(maxi(0, rounded.x - 2), mini(extent.x, rounded.x + 3)):
			var cell := Vector2i(x, y)
			if grid.is_point_solid(cell):
				continue
			var delta := grid.get_point_position(cell).distance_squared_to(pos)
			if delta < distance:
				best = cell
				distance = delta
	return best


static func _route_distance(grid: AStarGrid2D, start: Vector2, goal: Vector2, goal_cell: Vector2i) -> float:
	var cell := _nearest_cell(grid, start)
	if cell.x < 0 or goal_cell.x < 0:
		return start.distance_to(goal) + 12.0
	var path := grid.get_id_path(cell, goal_cell)
	if path.is_empty():
		return start.distance_to(goal) + 12.0
	var length := start.distance_to(grid.get_point_position(cell)) + goal.distance_to(grid.get_point_position(goal_cell))
	for i in range(1, path.size()):
		length += Vector2(path[i - 1]).distance_to(Vector2(path[i])) * GRID_STEP * grid.get_point_weight_scale(path[i])
	return length


static func _front_points(zone: Rect2, toward: Vector2, count: int) -> Array[Vector2]:
	var along := toward.orthogonal().abs() * zone.size
	var front := zone.get_center() + toward * maxf(0.0, absf(toward.dot(zone.size)) * 0.5 - 0.9)
	var result: Array[Vector2] = []
	for i in range(count):
		result.append(front + along * (float(i) / (count - 1) - 0.5) * 0.9)
	return result


static func _objective_lanes(engine: KTEngine, side: String, grid: AStarGrid2D = null) -> Dictionary:
	var map: Dictionary = engine.state["map"]
	var objectives: Array = map["objectives"]
	if objectives.size() < 3:
		return {}
	if grid == null:
		grid = _route_grid(map)
	var own := _drop_zone(engine, side)
	var foe := _drop_zone(engine, _other(side))
	var forward := own.get_center().direction_to(foe.get_center())
	var own_starts := _front_points(own, forward, 12)
	var foe_starts := _front_points(foe, -forward, 12)
	var ranked: Array[Dictionary] = []
	for objective: Dictionary in objectives:
		var goal: Vector2 = objective["pos"]
		var destination := _nearest_cell(grid, goal)
		var own_distance := INF
		var foe_distance := INF
		for point: Vector2 in own_starts:
			own_distance = minf(own_distance, _route_distance(grid, point, goal, destination))
		for point: Vector2 in foe_starts:
			foe_distance = minf(foe_distance, _route_distance(grid, point, goal, destination))
		ranked.append({"goal": objective, "advantage": foe_distance - own_distance, "depth": goal.dot(forward)})
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if not is_equal_approx(a["advantage"], b["advantage"]):
			return a["advantage"] > b["advantage"]
		if not is_equal_approx(a["depth"], b["depth"]):
			return a["depth"] < b["depth"]
		var lateral := forward.orthogonal()
		return (a["goal"]["pos"] as Vector2).dot(lateral) < (b["goal"]["pos"] as Vector2).dot(lateral))
	return {"defend": ranked[0]["goal"], "center": ranked[1]["goal"], "attack": ranked[-1]["goal"]}


static func _role_assignment(engine: KTEngine, side: String, lanes: Dictionary, ops: Array = []) -> Dictionary:
	if ops.is_empty():
		ops = engine.state["operatives"].filter(func(op): return op["side"] == side)
	var armour := Profiles.armour_mix(engine.state["operatives"].filter(func(op): return op["side"] != side))
	var demand := {"defend":{"need":4.1,"fire":0.0},"center":{"need":5.1,"fire":0.0},"attack":{"need":4.0,"fire":0.0}}
	var best := {}
	var score := -INF
	# Every unplaced operative can choose any lane. Already placed bases stay put.
	for mask in int(pow(ROLES.size(),ops.size())):
		var roles := {}
		var index := mask
		for op: Dictionary in ops:
			var role: String = ROLES[index % ROLES.size()]
			index = floori(float(index)/ROLES.size())
			if op.get("dw_opening_role",role) != role:
				break
			roles[op["uid"]] = role
		if roles.size() != ops.size():
			continue
		var value := _assignment_score(ops, roles, demand, armour)
		if value > score:
			best = roles
			score = value
	return best


static func _assignment_score(ops: Array, roles: Dictionary, demand: Dictionary, armour := Vector3.UP) -> float:
	var value := 0.0
	for role in ROLES:
		var lane: Dictionary = demand[role]
		var count := 0
		var independent := 0.0
		for op: Dictionary in ops:
			if roles[op["uid"]] != role:
				continue
			count += 1
			var fit := Profiles.rating(op,armour)
			var solo := fit.x*0.6 + fit.z*0.4
			independent = maxf(independent,solo)
			var ranged := fit.y * float(lane["fire"]) * 0.32
			match role:
				"defend":
					value += fit.z*0.28 + ranged + 1.1*int(op["op_id"] == "dw_disruptor") - fit.x*0.17
				"center":
					value += fit.z*0.42 + ranged + 0.65*int(op["op_id"] == PROTECTOR)
				"attack":
					value += solo*0.36 + ranged + 0.65*int(op["op_id"] == "dw_headhunter")
		var need: float = lane["need"]
		if role == "defend" and count > 1:
			# Use the extra defender's combat value when the home lane is threatened.
			value += clampf(need-5.0,0,2.0)*0.45
		for i in count:
			value += need - 3.0*i
		if role == "attack" and count == 1:
			value -= maxf(0.0,3.9-independent)*5.0
		if count > 0 and role != "defend":
			value += independent*0.42
	return value


static func deploy_next(engine: KTEngine, side: String) -> Dictionary:
	var pending := engine.undeployed_ops(side)
	if engine.deploy_side() != side or pending.is_empty():
		return {"ok": false}
	var grid := _route_grid(engine.state["map"])
	var lanes := _objective_lanes(engine, side, grid)
	if lanes.is_empty():
		return engine.ai_deploy_next()
	var roles := _role_assignment(engine, side, lanes)
	if roles.is_empty():
		return engine.ai_deploy_next()
	pending.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ai := ROLES.find(roles[a["uid"]])
		var bi := ROLES.find(roles[b["uid"]])
		if ai != bi:
			return ai < bi
		return a["uid"] < b["uid"])
	for op: Dictionary in pending:
		var role: String = roles[op["uid"]]
		var goal: Dictionary = lanes[role]
		var spot := _deployment_spot(engine, op, goal["pos"], grid)
		if not spot.is_empty():
			var placed := engine.deploy_operative(op["uid"], spot["pos"], role, goal["id"])
			return placed
	return engine.ai_deploy_next()


static func _deployment_spot(engine: KTEngine, op: Dictionary, goal: Vector2, grid: AStarGrid2D) -> Dictionary:
	var side: String = op["side"]
	var zone := _drop_zone(engine, side)
	var foe_zone := _drop_zone(engine, _other(side))
	var forward := zone.get_center().direction_to(foe_zone.get_center())
	var front := _front_points(zone, forward, 2)[0]
	var radius := float(op["base_radius"]) + 0.06
	var inner := zone.grow(-radius)
	var melee: bool = op["op_id"] in MELEE
	var ally_positions: Array[Vector2] = []
	var foes: Array[Vector2] = []
	for other: Dictionary in engine.state["operatives"]:
		if not other["deployed"]:
			continue
		var pos: Vector2 = other["pos"]
		if other["side"] == side:
			ally_positions.append(pos)
		elif engine._on_board(other):
			foes.append(pos)
	if foes.is_empty():
		foes = _front_points(foe_zone, -forward, 5)

	var provisional: Array[Dictionary] = []
	var nx := maxi(1, ceili(inner.size.x / 0.7))
	var ny := maxi(1, ceili(inner.size.y / 0.7))
	for x in range(nx + 1):
		for y in range(ny + 1):
			var pos := inner.position + inner.size * Vector2(float(x) / nx, float(y) / ny)
			if not engine.validate_deploy_pos(op, pos)["ok"]:
				continue
			var depth := (front - pos).dot(forward)
			var spacing := 4.0
			for ally: Vector2 in ally_positions:
				spacing = minf(spacing, pos.distance_to(ally))
			var score := -pos.distance_to(goal) + spacing * 0.5
			score -= depth * (0.55 if melee else 0.12)
			provisional.append({"pos":pos,"score":score})
	provisional.sort_custom(func(a,b): return a["score"] > b["score"])

	var best := {}
	var destination := _nearest_cell(grid, goal)
	var terrains: Array = engine.state["map"]["terrains"]
	var support_target := goal
	for candidate: Dictionary in provisional.slice(0, 18):
		var pos: Vector2 = candidate["pos"]
		var route := _route_distance(grid, pos, goal, destination)
		var safe := 0.0
		for source: Vector2 in foes:
			if not KTGeometry.has_visibility(source, 0.6, KTGeometry.elevation_at(source, terrains),
					pos, radius, KTGeometry.elevation_at(pos, terrains), terrains):
				safe += 1.0
		candidate["score"] += safe / foes.size() * 2.5 - 0.95 * (route - pos.distance_to(goal))
		if not melee and KTGeometry.has_visibility(pos, radius,
				KTGeometry.elevation_at(pos, terrains), support_target, 0.6,
				KTGeometry.elevation_at(support_target, terrains), terrains):
			candidate["score"] += 1.0
		if best.is_empty() or candidate["score"] > best["score"]:
			best = candidate
	return best
