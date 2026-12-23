extends RefCounted
## A planning estimate only. Routes and KTEngine still validate every action.
## One instance per search topology, never shared with the UI or another thread.

var nodes: Array = []
var regions: Array = []
var links: Array = []
var neighbors: Array = []
var _cells := {}
var _nearest := {}
var _fields := {}
var _obstacles := []


func build(board: Dictionary, profile: Dictionary) -> void:
	nodes = profile["nodes"]
	regions = profile["regions"]
	links = profile["edges"]
	var equipment: Array[Rect2] = []
	for t: Dictionary in board["terrains"]:
		if KTGeometry.is_impassable_terrain(t):
			_obstacles.append(t["rect"])
			if not t.has("tts_visual"):
				equipment.append(t["rect"].grow(0.38))
	for i in nodes.size():
		neighbors.append([])
		var p: Vector2 = nodes[i]["pos"]
		var cell := Vector2i(p / 4.0)
		for x in range(cell.x - 1, cell.x + 2):
			for y in range(cell.y - 1, cell.y + 2):
				_cells.get_or_add(Vector2i(x,y), []).append(i)
	for edge: Array in links:
		var a := int(edge[0])
		var b := int(edge[1])
		var tag: String = edge[2]
		var inches: float = nodes[a]["pos"].distance_to(nodes[b]["pos"])
		var ap := 0
		if tag == "teleport":
			inches = 0.0
			ap = 1
		elif tag != "":
			var gate: Dictionary = board["passage_features"][tag]
			inches += 1.0
			if not gate["open"]:
				ap = 2 if gate["kind"] == "breach" else 1
		else:
			# Equipment can interrupt precomputed lines.
			for rect: Rect2 in equipment:
				if KTGeometry.segment_intersects_rect(nodes[a]["pos"], nodes[b]["pos"], rect):
					inches += 4.0
		neighbors[a].append([b, inches, ap, tag])
		neighbors[b].append([a, inches, ap, tag])


func nearest(p: Vector2) -> int:
	if _nearest.has(p):
		return _nearest[p]
	var best := INF
	var index := -1
	for i: int in _cells.get(Vector2i(p / 4.0), []):
		var q: Vector2 = nodes[i]["pos"]
		var d := p.distance_squared_to(q)
		if d >= best:
			continue
		var blocked := false
		var bounds := Rect2(p, Vector2.ZERO).expand(q).grow(0.001)
		for rect: Rect2 in _obstacles:
			if rect.intersects(bounds) and KTGeometry.segment_intersects_rect(p, q, rect):
				blocked = true
				break
		if not blocked:
			index = i
			best = d
	_nearest[p] = index
	return index


# Reverse shortest paths. Price one action at a move's worth of progress.
func field(target: Vector2, move: float, has_explosive: bool, walk_only := false) -> Dictionary:
	var root := nearest(target)
	if root < 0:
		return {}
	var key := [root, move, has_explosive, walk_only]
	if _fields.has(key):
		return _fields[key]
	var costs := PackedFloat64Array()
	var via := PackedInt32Array()
	costs.resize(nodes.size())
	via.resize(nodes.size())
	costs.fill(INF)
	via.fill(-1)
	costs[root] = 0.0
	var queue: Array[int] = [root]
	while not queue.is_empty():
		var i: int = queue.pop_front()
		for edge: Array in neighbors[i]:
			var j: int = edge[0]
			var ap: int = edge[2]
			if walk_only and ap > 0:
				continue
			var value := costs[i] + float(edge[1]) + move * (1 if has_explosive and ap == 2 else ap)
			if value + 0.001 < costs[j]:
				costs[j] = value
				via[j] = i
				if not queue.has(j):
					queue.append(j)
	var result := {"cost": costs, "via": via, "root": root}
	_fields[key] = result
	return result


func distance(p: Vector2, target: Vector2, paths: Dictionary) -> float:
	var i := nearest(p)
	if paths.is_empty() or i < 0 or i == paths["root"]:
		return p.distance_to(target)
	if not is_finite(paths["cost"][i]):
		return INF
	var q: Vector2 = nodes[i]["pos"]
	var next: Vector2 = nodes[paths["via"][i]]["pos"]
	var residual := p.distance_to(next) - q.distance_to(next)
	return paths["cost"][i] + residual + target.distance_to(nodes[paths["root"]]["pos"])
