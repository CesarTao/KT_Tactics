extends RefCounted
## Lifetime is one planner invocation. Branches may differ in door and equipment state.
const Graph := preload("res://src/core/kt_ai_region_graph.gd")
const Response := preload("res://src/core/kt_ai_enemy_response.gd")
const Combat := preload("res://src/core/kt_deathwatch_combat_ai.gd")

static func graph(engine: KTEngine, cache: Dictionary) -> Graph:
	return graph_for_board(engine.state["map"], cache)


static func graph_for_board(board: Dictionary, cache: Dictionary) -> Graph:
	var id: String = board.get("id", "")
	if not KTData.has_tomb_analysis(id):
		return null
	if not cache.has(id):
		var file := "res://data/ai/maps/%s.json" % id
		if not FileAccess.file_exists(file):
			return null
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
		if data.get("id") != id:
			return null
		for edge: Array in data["edges"]:
			if edge[2] not in ["", "teleport"] and not board.get("passage_features",{}).has(edge[2]):
				return null
		for node: Dictionary in data["nodes"]:
			for key in ["pos", "watch"]:
				if node.has(key):
					node[key] = Vector2(node[key][0], node[key][1])
		cache[id] = data
	var key := [id, hash(board["terrains"]), hash(board.get("open_passages", []))]
	if not cache.has(key):
		var result := Graph.new()
		result.build(board, cache[id])
		cache[key] = result
	return cache[key]


static func paths(engine: KTEngine, op: Dictionary, graph_data: Graph, goal: Dictionary) -> Dictionary:
	var point: Vector2 = goal.get("approach", goal.get("pos", op["pos"]))
	return graph_data.field(point, engine.get_effective_move_inches(op, "reposition"), engine._breaching_charge_available(op))


static func progress(g: Graph, field: Dictionary, goal: Dictionary, start: Vector2, p: Vector2, straight: float) -> float:
	if field.is_empty() or g.nearest(start) < 0 or g.nearest(p) < 0:
		return straight
	var point: Vector2 = goal.get("approach", goal.get("pos", start))
	var gain := g.distance(start, point, field) - g.distance(p, point, field)
	# Keep secondary goals in play and cap discontinuities near door thresholds.
	return clampf(gain, -8.0, 8.0) * 0.72 + straight * 0.28


static func anchors(g: Graph, field: Dictionary, origin: Vector2, limit: float, goal: Dictionary) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var i := g.nearest(origin)
	if not field.is_empty() and i >= 0:
		for step in 4:
			i = field["via"][i]
			if i < 0 or origin.distance_to(g.nodes[i]["pos"]) > limit:
				break
			out.append(g.nodes[i]["pos"])
	for node: Dictionary in g.nodes:
		if node["kind"] == "link" or origin.distance_to(node["pos"]) > limit:
			continue
		if node["kind"] == "stage" and node["goal"] != goal.get("id"):
			continue
		out.append(node["pos"])
	return out


static func _shot(engine: KTEngine, source: Dictionary, target: Dictionary, moved := false) -> bool:
	# Most pairs in a tomb are separated by walls. Cull distant obstacles
	# once before testing multiple weapon profiles with the full rules.
	var a: Vector2 = source["pos"]
	var b: Vector2 = target["pos"]
	var bounds := Rect2(a,Vector2.ZERO).expand(b).grow(maxf(source["base_radius"],target["base_radius"]))
	var local: Array = []
	for t: Dictionary in engine.state["map"]["terrains"]:
		if bounds.intersects(t["rect"]):
			local.append(t)
	if not KTGeometry.has_visibility(a,source["base_radius"],KTGeometry.elevation_at(a,local),
			b,target["base_radius"],KTGeometry.elevation_at(b,local),local):
		return false
	var fresh := Response._fresh_actor(engine, source, false)
	fresh["moved_reposition_or_charge"] = moved
	for weapon in engine.get_usable_ranged_weapons(fresh):
		if KTGeometry.evaluate_shot(fresh, target, weapon, engine.state)["valid"]:
			return true
	return false


# Distinguish projected lines from the actual response search. Only the latter
# resolves AP, sequence, damage, interrupt eligibility and opposing play.
static func influence(engine: KTEngine, op: Dictionary, g: Graph, response: Dictionary = {}) -> Dictionary:
	var p: Vector2 = op["pos"]
	var side: String = op["side"]
	var result := {"direct":0, "mobile":0, "later":0, "support":0, "targets":0, "charge":0, "guard":0, "counter":0,
		"favorable_melee":0}
	var move := engine.get_effective_move_inches(op, "reposition")
	if response.is_empty():
		response = Response.estimate(engine,op,false,true)
	var threats := {}
	for detail: Dictionary in response["details"]:
		threats[detail["uid"]] = true
		if detail["window"] in ["guard","counteract"]:
			result["guard" if detail["window"] == "guard" else "counter"] += 1
	result["direct"] = threats.size()
	for other: Dictionary in engine.state["operatives"]:
		if other["uid"] == op["uid"] or not engine._on_board(other):
			continue
		var q: Vector2 = other["pos"]
		var gap := float(op["base_radius"]) + float(other["base_radius"]) + 1.0
		var reach := engine.get_effective_move_inches(other, "reposition")
		var dist := g.distance(p, q, g.field(q, reach, engine._breaching_charge_available(other)))
		if other["side"] == side:
			if dist <= reach + gap and (other["ready"] or dist < gap + 2.0):
				result["support"] += 1
			continue
		var ready: bool = other["ready"] and engine.disruption_remaining(other) == 0
		if not threats.has(other["uid"]):
			if ready and (dist <= reach + 2.0 + gap or _moving_line(engine,other,op,g,reach)):
				result["mobile"] += 1
			elif dist <= reach + gap + 2.0 or (not ready and _shot(engine,other,op)):
				result["later"] += 1
		if _shot(engine, op, other):
			result["targets"] += 1
		if q.distance_to(p) <= move + 2.0 + gap and g.distance(p,q,g.field(q,move,false,true)) <= move + 2.0 + gap:
			result["charge"] += 1
			if Combat.melee_value(engine,op,other) > 0.0:
				result["favorable_melee"] += 1
	return result


static func _moving_line(engine: KTEngine, source: Dictionary, target: Dictionary, g: Graph, reach: float) -> bool:
	if engine._op_apl(source) < 2:
		return false
	var start: Vector2 = source["pos"]
	var i := g.nearest(start)
	if i < 0:
		return false
	var best := INF
	var landing := Vector2.INF
	for edge: Array in g.neighbors[i]:
		var node: Dictionary = g.nodes[edge[0]]
		var q: Vector2 = node["pos"]
		if edge[2] > 0 or not node.has("watch") or start.distance_to(q) > reach:
			continue
		var d: float = node["watch"].distance_to(target["pos"])
		if d < best:
			best = d
			landing = q
	if not landing.is_finite():
		return false
	var projected := source.duplicate()
	projected["pos"] = landing
	if not _shot(engine,projected,target,true):
		return false
	var path: Array[Vector2] = [start, landing]
	return KTGeometry.validate_move_path(path,source,"reposition",reach,engine.state)["ok"]


## Estimate who could contest each point next. Count a holder once, exclude
## the candidate itself and keep this separate from the actual scoring forecast.
static func pressure(engine: KTEngine, op: Dictionary, g: Graph, cache: Dictionary) -> Dictionary:
	var actors := []
	for other: Dictionary in engine.state["operatives"]:
		if other["uid"] != op["uid"] and engine._on_board(other):
			actors.append(other)
	var key := ["pressure",g.get_instance_id(),op["uid"],hash(actors),hash(engine.state["sides"]),engine.state["tp"]]
	if cache.has(key):
		return cache[key]
	var result := {}
	for point: Dictionary in engine.state["map"]["objectives"]:
		var balance := 0
		for other: Dictionary in actors:
			var cost := g.distance(other["pos"],point["pos"],paths(engine,other,g,point))
			var reach := engine.get_effective_move_inches(other,"reposition") + float(other["base_radius"]) + 1.787
			if engine._op_contests_objective(other,point) or (cost <= reach and (other["ready"] or engine.state["tp"] < 4)):
				balance += engine._op_apl(other,true) * (1 if other["side"] == op["side"] else -1)
		result[point["id"]] = balance
	cache[key] = result
	return result


static func evaluate(engine: KTEngine, op: Dictionary, g: Graph, goal: Dictionary, cache: Dictionary,
		response: Dictionary = {}) -> Dictionary:
	var p: Vector2 = op["pos"]
	var balance := pressure(engine,op,g,cache)
	var key := [g.get_instance_id(), op["uid"], p, hash(engine.state["operatives"]), hash(engine.state.get("eq_markers", [])),
		goal.get("id",""), hash(response.get("details",[])), hash(engine.state["sides"]), engine.state["tp"]]
	if cache.has(key):
		return cache[key]
	var info := influence(engine, op, g, response)
	var i := g.nearest(p)
	var node: Dictionary = g.nodes[i] if i >= 0 else {}
	var near: bool = i >= 0 and p.distance_to(node["pos"]) <= 1.45
	var area := ""
	var best := INF
	for zone: Array in g.regions:
		var d := p.distance_to(Vector2(zone[1],zone[2])) / float(zone[3])
		if d <= 1.0 and d < best:
			area = zone[0]
			best = d
	var held := 0
	var choices := 0
	var swing := ""
	var priority := 0.0
	var move := engine.get_effective_move_inches(op, "reposition")
	for objective: Dictionary in engine.state["map"]["objectives"]:
		var cost := g.distance(p, objective["pos"], paths(engine, op, g, objective))
		if cost <= move + float(op["base_radius"]) + 1.787:
			choices += 1
			var margin: int = balance[objective["id"]]
			if margin <= 0 and margin + engine._op_apl(op,true) >= 0:
				var value := (0.60 if margin < 0 else 0.35) + 0.15 * int(objective["id"] == goal.get("id"))
				if value > priority:
					swing = objective["id"]
					priority = value
		if engine._op_contests_objective(op, objective):
			held += 1
	var watch := false
	if near and node.has("watch"):
		var sample := op.duplicate()
		sample["pos"] = node["watch"]
		sample["order"] = "engage"
		# A coverage probe, never a real target.
		sample["side"] = "A" if op["side"] == "B" else "B"
		watch = _shot(engine, op, sample)
	var setup := 0.0
	if engine.state["tp"] < 4:
		setup = 0.45 * mini(choices,2) + 0.55 * mini(info["targets"],2) + 0.42 * mini(info["favorable_melee"],2)
		setup += 0.32 * mini(info["support"],1) + 0.38 * int(watch)
		setup += priority
		setup += 0.32 * int(near and node["goal"] == goal.get("id") and info["direct"] == 0)
		setup -= 0.28 * mini(info["mobile"],2) + 0.12 * mini(info["later"],2)
	info.merge({"area":area, "kind":node.get("kind","") if near else "", "watch":watch, "objectives":choices,
		"contests":held, "swing":swing, "apl_margin":balance, "value":snappedf(setup,0.01)})
	cache[key] = info
	return info


# Geometry and revealed deployments only. A distant flank can be left empty.
static func lane_demand(engine: KTEngine, side: String, lanes: Dictionary) -> Dictionary:
	var map: Dictionary = engine.state["map"]
	var g := graph(engine,{})
	var zone: Rect2 = map["drop_zone_"+side.to_lower()]
	var result := {}
	for role: String in lanes:
		var point: Vector2 = lanes[role]["pos"]
		var origin := point.clamp(zone.position,zone.end)
		var distance := point.distance_to(origin)
		var fire := 0.0
		if g != null:
			var field := g.field(point,6.0,false)
			distance = g.distance(origin,point,field)
			for node: Dictionary in g.nodes:
				if node.has("watch") and (node["watch"] as Vector2).distance_to(point) <= 4.0:
					fire += 0.25
		else:
			for terrain: Dictionary in map["terrains"]:
				if terrain["kind"] == "vantage" and KTGeometry.point_to_rect_distance(point,terrain["rect"]) <= 7.0:
					fire += 0.35
		var pressure := 0.0
		for enemy: Dictionary in engine.state["operatives"]:
			if enemy["side"] == side or not engine._on_board(enemy):
				continue
			var gap := point.distance_to(enemy["pos"])
			if g != null:
				gap = g.distance(enemy["pos"],point,g.field(point,6.0,false))
			pressure += clampf((20.0-gap)/12.0,0,1)
		var need := float({"defend":4.1,"center":5.1,"attack":4.0}[role])
		need += minf(3.5,pressure*1.3) - clampf((distance-10.0)*0.14,0,4)
		result[role] = {"need":need,"fire":minf(fire,1.0)}
	return result


# Lateral links on the shortest route between friendly territory and midfield.
static func support_gates(map: Dictionary, side: String, g: Graph) -> Dictionary:
	var links := {}
	if g == null:
		return links
	var territory := KTGeometry.territory_rect(side,map)
	var seasonal := KTData.TOMB_WORLD_26_IDS.has(map.get("id",""))
	var other := KTGeometry.territory_rect("B" if side == "A" else "A",map)
	for a: Dictionary in map["objectives"]:
		if not territory.has_point(a["pos"]):
			continue
		# A centre-line beacon belongs to neither home lane.
		if seasonal and KTGeometry.point_to_rect_distance(a["pos"],other) <= 0.6:
			continue
		for b: Dictionary in map["objectives"]:
			if seasonal and KTGeometry.point_to_rect_distance(b["pos"],other) > 0.6:
				continue
			if a == b or KTGeometry.point_to_rect_distance(b["pos"],territory) > 0.6:
				continue
			var field := g.field(b["pos"],6.0,false)
			var i := g.nearest(a["pos"])
			# The 2026 southern and eastern lanes can cross several doors.
			# Keep their local approaches (the planner still limits them to 8").
			if field.is_empty() or i < 0 or not is_finite(field["cost"][i]):
				continue
			if not seasonal and field["cost"][i] > 24.0:
				continue
			while i != field["root"]:
				var j: int = field["via"][i]
				if j < 0:
					break
				for edge: Array in g.neighbors[i]:
					if edge[0] == j and str(edge[3]).begins_with("hatch"):
						links[edge[3]] = [a["id"],b["id"]]
				i = j
	return links


static func link_benefit(engine: KTEngine, op: Dictionary, id: String) -> float:
	var gate: Dictionary = engine.state["map"]["passage_features"][id]
	var center: Vector2 = gate["blocker"]["rect"].get_center()
	var balance := 0.0
	var axis := Vector2.RIGHT if gate["axis"] == 0 else Vector2.DOWN
	var sides := {}
	for other: Dictionary in engine.state["operatives"]:
		if not engine._on_board(other):
			continue
		var offset: Vector2 = other["pos"] - center
		if offset.length() > 9.0:
			continue
		if other["side"] == op["side"]:
			sides[signf(offset.dot(axis))] = true
			balance += 0.12 if other["uid"] != op["uid"] else 0.0
		else:
			balance -= 1.25 if other["ready"] else 0.75
	if sides.size() > 1:
		balance += 0.12
	return clampf(balance,-1.5,0.3)
