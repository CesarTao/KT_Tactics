extends RefCounted
## Sample the continuous board at useful tactical positions, then use the engine's movement geometry.

const MOVE_TYPES := ["reposition", "dash", "charge", "fall_back", "barricade_move"]
const TELEPORT_TYPES := ["reposition", "charge", "fall_back"]


static func routes(engine: KTEngine, op: Dictionary, kind: String, anchors: Array[Vector2], fine := true,
		staging: Array[Vector2] = []) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if kind not in MOVE_TYPES:
		return result
	var limit := engine.get_effective_move_inches(op, kind)
	var board := engine.state
	if kind == "barricade_move":
		var portable := engine._find_contact_portable_barricade_idx(op)
		if portable < 0:
			return result
		# The carried obstacle is removed before the live movement check.
		board = board.duplicate()
		board["map"] = board["map"].duplicate()
		board["map"]["terrains"] = board["map"]["terrains"].duplicate()
		board["map"]["terrains"].remove_at(portable)
	var mobile := KTCombat.has_chapter_tactic(board["sides"][op["side"]], op, "mobile")
	return sampled(engine, board, op, kind, anchors, fine, staging, limit, mobile)


static func attack_anchors(actor: Dictionary, defender: Dictionary, kind: String) -> Array[Vector2]:
	var target: Vector2 = defender["pos"]
	var start: Vector2 = actor["pos"]
	var anchors: Array[Vector2] = [target]
	if kind != "charge":
		var radius := float(actor["base_radius"])+float(defender["base_radius"])+1.55
		for angle: float in [0.0,0.65,-0.65]:
			anchors.append(target+target.direction_to(start).rotated(angle)*radius)
	return anchors


# Only geometry and movement abilities affect validation. Exact anchor
# order matters for sampling; a new anchor always gets searched.
static func sampled(engine: KTEngine, board: Dictionary, op: Dictionary, kind: String,
		anchors: Array[Vector2], fine: bool, staging: Array[Vector2], limit: float, mobile: bool) -> Array[Dictionary]:
	var origin: Vector2 = op["pos"]
	var radius: float = op["base_radius"]
	var cache := engine._ai_responses
	var base := PackedByteArray()
	var key := PackedByteArray()
	if cache.enabled:
		var map: Dictionary = board["map"]
		base = KTEngine.ResponseCache.digest([op["uid"],op["side"],op.get("op_id"),origin,radius,limit,mobile,kind,KTGeometry.teleport_destination(origin,board),
			map["width"],map["height"],map["terrains"],map.get("open_passages",[]),map.get("teleport_pads",{}),map.get("passage_features",{}),
			board.get("eq_markers",[]).filter(func(m): return m["kind"] != "smoke")])
		# For ordinary movement the same conservative envelope used by
		# validation excludes distant changes. Charge samples enemy bases
		# and a teleport may leave the envelope, so retain all units there.
		var area := board
		if kind != "charge" and KTGeometry.teleport_destination(origin,board).is_empty():
			var reach := Vector2.ONE * (limit + 0.04)
			area = _path_board(board,op,Rect2(origin-reach,reach*2.0))
		key = KTEngine.ResponseCache.digest([base,_bodies(area),anchors,staging,fine])
		var prior: Variant = cache.lookup("routes",key)
		if prior != null:
			return prior
	var context := {"board":board,"op":op,"origin":origin,"limit":limit,"kind":kind,"mobile":mobile,
		"cache":cache,"base":base}
	var started := Time.get_ticks_usec()
	var found := _sample(engine,context,anchors,fine,staging)
	if not key.is_empty():
		cache.put("routes",key,found,started)
	return found


static func _bodies(board: Dictionary) -> Array:
	var result := []
	for u: Dictionary in board["operatives"]:
		result.append([u["uid"],u["side"],u["pos"],u["base_radius"],u["incapacitated"],u.get("deployed",true)])
	return result


static func _sample(engine: KTEngine,context: Dictionary,anchors: Array[Vector2],fine: bool,staging: Array[Vector2]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var board: Dictionary = context["board"]
	var origin: Vector2 = context["origin"]
	var radius: float = context["op"]["base_radius"]
	var op: Dictionary = context["op"]
	var kind: String = context["kind"]
	var limit: float = context["limit"]
	var mobile: bool = context["mobile"]
	var at_start := KTGeometry.is_in_enemy_control_range(op, origin, board)
	if (kind == "fall_back" and at_start.is_empty()) or (not at_start.is_empty() and kind in ["reposition", "dash", "barricade_move"]):
		return result
	if kind == "charge" and not mobile and not at_start.is_empty():
		return result
	var enemies: Array[Dictionary] = []
	for other: Dictionary in board["operatives"]:
		if other["side"] != op["side"] and engine._on_board(other):
			enemies.append(other)
	var exit := KTGeometry.teleport_destination(origin, board)
	if not exit.is_empty() and kind in TELEPORT_TYPES:
		_teleport_routes(context, exit, anchors, enemies, fine, result)
	if limit < 1.0 - 0.04:
		return result
	# Ordinary paths stay within the movement limit around their origin. Keep the
	# full board for teleports, whose exits need not fall inside this envelope.
	var reach := Vector2.ONE * (limit + 0.04)
	context["board"] = _path_board(board, op, Rect2(origin - reach, reach * 2.0))
	board = context["board"]
	var points: Array[Vector2] = []
	if kind != "charge":
		points.append_array(staging)
	if kind == "charge":
		_add_engagement_points(points, origin, enemies, radius, limit, fine)
	else:
		_add_anchor_points(points, origin, anchors, radius, limit, fine)
	var bends: Array[Vector2] = []
	_add_terrain_points(points, bends, origin, board["map"], radius, limit, fine)
	if kind != "charge":
		_add_local_points(points, origin, limit, fine)

	var seen := {}
	var prefixes: Array[Dictionary] = []
	var prefixes_ready := false
	var min_edge := radius + 0.051
	var board_size := Vector2(board["map"]["width"], board["map"]["height"])
	for point: Vector2 in points:
		point = point.clamp(Vector2.ONE * min_edge, board_size - Vector2.ONE * min_edge)
		if not point.is_finite() or origin.distance_squared_to(point) < 0.0025 or origin.distance_to(point) > limit + 0.04:
			continue
		var key := point.snapped(Vector2.ONE * 0.16)
		if seen.has(key):
			continue
		if kind == "charge" and not _near_enemy(point, radius, enemies):
			continue
		var path: Array[Vector2] = [origin, point]
		var check := _validate(path, context, kind)
		if not check["ok"]:
			if check["cost"] <= 0.0:
				continue
			if not prefixes_ready:
				var prefix_kind := ("reposition" if at_start.is_empty() else "fall_back") if kind == "charge" else kind
				prefixes = _reachable_prefixes(bends, context, prefix_kind, fine)
				prefixes_ready = true
			var detour := _extend_prefixes(point, prefixes, context, kind, 4 if fine else 2)
			if detour.is_empty():
				continue
			path = detour["waypoints"]
			check = detour
		seen[key] = true
		result.append(_route(point, path, check, false))
	return result


static func _add_anchor_points(points: Array[Vector2], origin: Vector2, anchors: Array[Vector2], radius: float, limit: float, fine: bool) -> void:
	var spokes := 10 if fine else 5
	for anchor: Vector2 in anchors:
		var displacement := origin - anchor
		if displacement.length() > limit + radius + 2.0:
			continue
		points.append(anchor)
		var angle := displacement.angle()
		var goal_radius := radius + KTGeometry.CONTROL_RANGE_INCHES + 0.787
		for i in range(spokes):
			var ray := Vector2.from_angle(angle + TAU * i / spokes)
			points.append(anchor + ray * (goal_radius - 0.10))
			if fine:
				points.append(anchor + ray * (goal_radius + 0.12))


static func _add_local_points(points: Array[Vector2], origin: Vector2, limit: float, fine: bool) -> void:
	var spokes := 12 if fine else 8
	var lengths := [minf(0.85, limit), maxf(1.0, floorf(limit))]
	if fine and limit >= 3.0:
		lengths.insert(1, floorf(limit * 0.6))
	for i in range(spokes):
		var ray := Vector2.from_angle(TAU * i / spokes)
		for distance: float in lengths:
			points.append(origin + ray * distance)
	var stride := 1.5 if fine else 2.2
	var count := int(floor(limit / stride))
	for y in range(-count, count + 1):
		for x in range(-count, count + 1):
			var offset := Vector2(x, y) * stride
			if offset.length_squared() <= limit * limit:
				points.append(origin + offset)


static func _add_engagement_points(
	points: Array[Vector2], origin: Vector2, enemies: Array[Dictionary], radius: float, limit: float, fine: bool
) -> void:
	var spokes := 12 if fine else 7
	for enemy: Dictionary in enemies:
		var center: Vector2 = enemy["pos"]
		var combined := radius + float(enemy["base_radius"])
		var control := combined + KTGeometry.CONTROL_RANGE_INCHES
		if center.distance_to(origin) > limit + control + 0.04:
			continue
		var angle := (origin - center).angle()
		for i in range(spokes):
			var ray := Vector2.from_angle(angle + TAU * i / spokes)
			points.append(center + ray * (control - 0.07))
			if fine:
				points.append(center + ray * (combined + 0.14))


static func _near_enemy(point: Vector2, radius: float, enemies: Array[Dictionary]) -> bool:
	for enemy: Dictionary in enemies:
		var control := radius + float(enemy["base_radius"]) + KTGeometry.CONTROL_RANGE_INCHES + 0.02
		if point.distance_squared_to(enemy["pos"]) <= control * control:
			return true
	return false


static func _add_terrain_points(
	points: Array[Vector2], bends: Array[Vector2], origin: Vector2, map: Dictionary, radius: float, limit: float, fine: bool
) -> void:
	for feature: Dictionary in map.get("passage_features", {}).values():
		var rect: Rect2 = feature["blocker"]["rect"]
		var center := rect.get_center()
		var axis := Vector2.RIGHT if feature["axis"] == 0 else Vector2.DOWN
		var clearance := rect.size.dot(axis) / 2.0 + radius + 0.12
		if KTGeometry.point_to_rect_distance(origin, rect) > limit + clearance:
			continue
		points.append_array([center - axis * clearance, center + axis * clearance])
		if feature["open"]:
			bends.append(center)
			var tangent := axis.orthogonal() * rect.size.dot(axis.orthogonal().abs()) * 0.27
			if fine:
				bends.append_array([center + tangent, center - tangent])
	for terrain: Dictionary in map["terrains"]:
		var rect: Rect2 = terrain["rect"]
		if KTGeometry.point_to_rect_distance(origin, rect) > limit + radius:
			continue
		if terrain["kind"] == "vantage":
			points.append(rect.get_center())
			points.append(origin.clamp(rect.position + Vector2.ONE * 0.1, rect.end - Vector2.ONE * 0.1))
		if not KTGeometry.is_impassable_terrain(terrain):
			continue
		var rim := rect.grow(radius + 0.10)
		var corners: Array[Vector2] = [rim.position, Vector2(rim.end.x, rim.position.y), rim.end, Vector2(rim.position.x, rim.end.y)]
		bends.append_array(corners)
		var x := clampf(origin.x, rect.position.x, rect.end.x)
		var y := clampf(origin.y, rect.position.y, rect.end.y)
		points.append_array([Vector2(rim.position.x, y), Vector2(rim.end.x, y), Vector2(x, rim.position.y), Vector2(x, rim.end.y)])
		if fine:
			var cover := rect.grow(radius + 0.70)
			points.append_array([Vector2(cover.position.x, y), Vector2(cover.end.x, y),
				Vector2(x, cover.position.y), Vector2(x, cover.end.y)])
	for pad: Dictionary in map.get("teleport_pads", {}).values():
		var center: Vector2 = pad["pos"]
		var toward := (origin - center).normalized() * (float(pad["radius"]) - 0.1)
		points.append_array([center, center + toward, center + toward.orthogonal(), center - toward.orthogonal()])
	points.append_array(bends)


static func _teleport_routes(
	context: Dictionary, exit: Dictionary, anchors: Array[Vector2], enemies: Array[Dictionary], fine: bool, result: Array[Dictionary]
) -> void:
	var center: Vector2 = exit["pos"]
	var pad_radius: float = exit["radius"]
	var points: Array[Vector2] = [center]
	points.append_array(anchors)
	var spokes := 12 if fine else 8
	for i in range(spokes):
		var ray := Vector2.from_angle(TAU * i / spokes)
		points.append(center + ray * (pad_radius * 0.96))
		if fine:
			points.append(center + ray * (pad_radius * 0.55))
	if context["kind"] == "charge":
		_add_engagement_points(points, center, enemies, context["op"]["base_radius"], pad_radius, fine)
	var seen := {}
	for point: Vector2 in points:
		if center.distance_squared_to(point) > pad_radius * pad_radius:
			continue
		var key := point.snapped(Vector2.ONE * 0.16)
		if seen.has(key):
			continue
		var path: Array[Vector2] = [context["origin"], point]
		var check := _validate(path, context, context["kind"], true)
		if check["ok"]:
			seen[key] = true
			result.append(_route(point, path, check, true))


static func _reachable_prefixes(bends: Array[Vector2], context: Dictionary, kind: String, fine: bool) -> Array[Dictionary]:
	var origin: Vector2 = context["origin"]
	var limit: float = context["limit"]
	var reachable: Array[Dictionary] = []
	var blocked: Array[Vector2] = []
	var seen := {}
	for bend: Vector2 in bends:
		var key := bend.snapped(Vector2.ONE * 0.16)
		if seen.has(key) or _horizontal(origin, bend) + 1.0 > limit + 0.04 or origin.distance_squared_to(bend) < 0.0025:
			continue
		seen[key] = true
		var path: Array[Vector2] = [origin, bend]
		var check := _validate(path, context, kind)
		if check["ok"] and check["cost"] < limit:
			reachable.append(_route(bend, path, check, false))
		elif not check["ok"] and check["cost"] > 0.0:
			blocked.append(bend)
	var one_bend := reachable.duplicate()
	for bend: Vector2 in blocked:
		var prefix := _extend_prefixes(bend, one_bend, context, kind, 4 if fine else 2)
		if not prefix.is_empty() and prefix["cost"] < limit:
			reachable.append(prefix)
	return reachable


static func _extend_prefixes(point: Vector2, prefixes: Array[Dictionary], context: Dictionary, kind: String, attempts: int) -> Dictionary:
	var nearby: Array[Dictionary] = []
	for prefix: Dictionary in prefixes:
		var end: Vector2 = prefix["landing"]
		var last := _horizontal(end, point)
		if last == 0.0 or float(prefix["cost"]) + last > float(context["limit"]) + 0.04:
			continue
		nearby.append({"prefix": prefix, "bound": float(prefix["cost"]) + last})
	nearby.sort_custom(func(a, b): return a["bound"] < b["bound"])
	var best := {}
	for candidate: Dictionary in nearby.slice(0, attempts):
		if not best.is_empty() and candidate["bound"] >= best["cost"]:
			break
		var path: Array[Vector2] = candidate["prefix"]["waypoints"].duplicate()
		path.append(point)
		var check := _validate(path, context, kind)
		if check["ok"] and (best.is_empty() or check["cost"] < best["cost"]):
			best = _route(point, path, check, false)
	return best


static func _horizontal(a: Vector2, b: Vector2) -> float:
	var length := a.distance_to(b)
	return ceilf(length - 0.0001) if length >= 0.05 else 0.0


static func _validate(path: Array[Vector2], context: Dictionary, kind: String, teleport := false) -> Dictionary:
	var bounds := Rect2(path[0], Vector2.ZERO)
	for point: Vector2 in path:
		bounds = bounds.expand(point)
	var board := _path_board(context["board"], context["op"], bounds)
	# Share the local portion of reachability across target-specific searches.
	# The ordinary and teleport broadphases can retain different terrain subsets.
	var base: PackedByteArray = context["base"]
	var key := PackedByteArray()
	if not base.is_empty():
		key = var_to_bytes([base,kind,teleport,path,_bodies(board)])
		var prior: Variant = context["cache"].lookup("path",key)
		if prior != null:
			return prior
	var check := _validate_geometry(path,context,kind,teleport,board)
	if not key.is_empty():
		context["cache"].put("path",key,check)
	return check


static func _validate_geometry(path: Array[Vector2],context: Dictionary,kind: String,teleport: bool,board: Dictionary) -> Dictionary:
	var check := KTGeometry.validate_move_path(path, context["op"], kind, context["limit"], board, context["mobile"], teleport)
	if kind != "barricade_move" or not check["ok"]:
		return check
	var distance := 0.0
	var terrains: Array = board["map"]["terrains"]
	var start_height := KTGeometry.elevation_at(path[0], terrains)
	for i in range(1, path.size()):
		if not is_equal_approx(KTGeometry.elevation_at(path[i], terrains), start_height):
			return {"ok": false, "cost": check["cost"]}
		distance += _horizontal(path[i - 1], path[i])
	if float(check["cost"]) - float(check.get("passage_cost", 0)) > distance + 0.05:
		return {"ok": false, "cost": check["cost"]}
	return check


## Conservative broadphase. A terrain piece affects a path only near a base,
## an enemy's control check, or the supporting friendly's short sight line.
static func _path_board(board: Dictionary, op: Dictionary, path_bounds: Rect2) -> Dictionary:
	var radius: float = op["base_radius"]
	var control_margin := KTGeometry.CONTROL_RANGE_INCHES + 0.03
	var retained := {}
	var near_enemies: Array[Dictionary] = []
	var terrain_bounds := path_bounds.grow(radius + 0.03)
	for actor: Dictionary in board["operatives"]:
		if actor["incapacitated"] or not actor.get("deployed", true) or actor["uid"] == op["uid"] or actor["side"] == op["side"]:
			continue
		var actor_radius: float = actor["base_radius"]
		if not path_bounds.grow(radius + actor_radius + control_margin).has_point(actor["pos"]):
			continue
		near_enemies.append(actor)
		retained[actor["uid"]] = true
		var center: Vector2 = actor["pos"]
		terrain_bounds = terrain_bounds.merge(Rect2(center - Vector2.ONE * actor_radius, Vector2.ONE * actor_radius * 2.0))
	for actor: Dictionary in board["operatives"]:
		if actor["incapacitated"] or not actor.get("deployed", true) or actor["uid"] == op["uid"] or actor["side"] != op["side"]:
			continue
		var center: Vector2 = actor["pos"]
		var actor_radius: float = actor["base_radius"]
		var supports := false
		for enemy: Dictionary in near_enemies:
			var limit := actor_radius + float(enemy["base_radius"]) + control_margin
			if center.distance_squared_to(enemy["pos"]) < limit * limit:
				supports = true
				break
		if not supports and not path_bounds.grow(radius + actor_radius + 0.03).has_point(center):
			continue
		retained[actor["uid"]] = true
		if supports:
			terrain_bounds = terrain_bounds.merge(Rect2(center - Vector2.ONE * actor_radius, Vector2.ONE * actor_radius * 2.0))
	# Restore the source order so engagement lists are consistent with live queries.
	var actors: Array = board["operatives"].filter(func(actor): return retained.has(actor["uid"]))
	var terrains: Array = board["map"]["terrains"].filter(func(terrain): return terrain_bounds.intersects(terrain["rect"], true))
	var local_board := board.duplicate()
	local_board["map"] = board["map"].duplicate()
	local_board["map"]["terrains"] = terrains
	local_board["operatives"] = actors
	return local_board


static func _route(landing: Vector2, path: Array[Vector2], check: Dictionary, teleport: bool) -> Dictionary:
	return {"landing": landing, "waypoints": path, "cost": check["cost"],
		"passage_cost": check.get("passage_cost", 0), "teleport": teleport}
