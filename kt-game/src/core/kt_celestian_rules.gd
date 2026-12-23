extends RefCounted
## Shared Celestian Insidiant predicates for the rules engine and combat.

const TEAM := "IMP-CI"


static func is_celestian(op: Dictionary) -> bool:
	return op.get("team_id", "") == TEAM


static func is_superior(op: Dictionary) -> bool:
	return str(op.get("op_id", "")).begins_with("ci_superior_")


static func on_board(op: Dictionary) -> bool:
	var pos: Vector2 = op.get("pos", Vector2(-1, -1))
	return op.get("deployed", false) and not op.get("incapacitated", false) and pos.x >= 0.0 and pos.y >= 0.0


static func distance(board: Dictionary, a: Dictionary, b: Dictionary) -> float:
	var terrain: Array = board["map"]["terrains"]
	return KTGeometry.edge_distance_3d(a["pos"], float(a.get("base_radius", 0.0)), KTGeometry.elevation_at(a["pos"], terrain),
		b["pos"], float(b.get("base_radius", 0.0)), KTGeometry.elevation_at(b["pos"], terrain))


static func visible(board: Dictionary, a: Dictionary, b: Dictionary) -> bool:
	var terrain: Array = board["map"]["terrains"]
	return KTGeometry.has_visibility(a["pos"], float(a.get("base_radius", 0.0)), KTGeometry.elevation_at(a["pos"], terrain),
		b["pos"], float(b.get("base_radius", 0.0)), KTGeometry.elevation_at(b["pos"], terrain), terrain)


static func witch_suppressed(board: Dictionary, op: Dictionary) -> bool:
	for other: Dictionary in board.get("operatives", []):
		if is_celestian(other) and on_board(other) and distance(board, other, op) <= 3.0001:
			return true
	return false


static func null_field_affects(board: Dictionary, op: Dictionary) -> bool:
	for censor: Dictionary in board.get("operatives", []):
		if censor.get("op_id") == "ci_censor" and censor["side"] != op["side"] and on_board(censor) \
				and distance(board, censor, op) <= float(censor.get("ci_null_radius", 1)) + 0.0001:
			return true
	return false


static func ploy_free(board: Dictionary, op: Dictionary) -> bool:
	return is_superior(op) and on_board(op) and op.get("ci_inspired", false) \
		and int(op.get("ci_exemplar_tp", 0)) != int(board["tp"])


static func consume_free(board: Dictionary, op: Dictionary) -> void:
	op["ci_exemplar_tp"] = int(board["tp"])


static func marker_penalty(board: Dictionary, contestants: Array[Dictionary], side: String, ignored_uid: String = "") -> int:
	for reliquary: Dictionary in board["operatives"]:
		if reliquary.get("op_id") != "ci_reliquarius" or reliquary["side"] == side \
				or reliquary["uid"] == ignored_uid or not on_board(reliquary):
			continue
		for op: Dictionary in contestants:
			if op["side"] == side and distance(board, reliquary, op) <= 3.0001:
				return 1
	return 0


static func allies(board: Dictionary, source: Dictionary, reach: float, either := false, include_source := true) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for op: Dictionary in board["operatives"]:
		if op["side"] != source["side"] or not is_celestian(op) or not on_board(op):
			continue
		if op["uid"] == source["uid"] and not include_source:
			continue
		var near := distance(board, source, op) <= reach + 0.0001
		var seen := visible(board, source, op)
		if (near or seen) if either else (near and seen):
			out.append(op)
	return out
