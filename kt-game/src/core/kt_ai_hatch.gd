extends RefCounted
## Compare a useful passage with the next step already chosen by the tactical planner.

const Tactics := preload("res://src/core/kt_deathwatch_ai.gd")


static func choose(engine: KTEngine, op: Dictionary, goal: Vector2, baseline: Dictionary, audit: Dictionary) -> Dictionary:
	var passages: Dictionary = engine.state["map"].get("passage_features", {})
	if passages.is_empty():
		return {}
	var actions := engine.get_available_actions(op)
	var hatch: Dictionary = actions.get("operate_hatch", {})
	var details: Array[String] = []
	var origin: Vector2 = op["pos"]
	var baseline_landing: Vector2 = baseline.get("waypoints", [origin])[-1]
	var best := {}
	var best_gain := 0.75
	if engine.state["active_is_counteract"] or int(op["ap_left"]) <= int(hatch.get("cost", 1)):
		if hatch.has("target") and not passages[hatch["target"]]["open"]:
			audit["hatches"] = ["%s · 开门后没有可用于通过的行动机会" % hatch["target"]]
		return {}
	var threats := Tactics._threats(engine, op["side"])
	var risk := Tactics._immediate_risk(engine, op, threats)
	var at_baseline := op.duplicate()
	at_baseline["pos"] = baseline_landing
	var baseline_risk := Tactics._immediate_risk(engine, at_baseline, threats)
	for id: String in passages:
		var feature: Dictionary = passages[id]
		if feature["kind"] != "hatch" or feature["open"]:
			continue
		var rect: Rect2 = feature["blocker"]["rect"]
		var axis := Vector2.RIGHT if feature["axis"] == 0 else Vector2.DOWN
		var center := rect.get_center()
		var toward_gate := (center - origin).dot(axis)
		if toward_gate * (goal - center).dot(axis) <= 0.0:
			continue
		var direction := axis * signf(toward_gate)
		var clearance := rect.size.dot(axis) * 0.5 + float(op["base_radius"]) + 0.22
		var near := center - direction * clearance
		var far := center + direction * clearance
		var gain := baseline_landing.distance_to(goal) - far.distance_to(goal)
		var in_reach: bool = hatch.get("enabled", false) and id in hatch.get("targets",[])
		if not in_reach and origin.distance_to(near) > float(op["move_base"]) + 0.25:
			continue
		if gain <= best_gain:
			details.append("%s · 绕行或现有路线更合适，预计进点优势 %.1f″" % [id, gain])
			continue
		var at_gate := op.duplicate()
		var approach := {}
		if not in_reach:
			var options := _approach(engine, op, actions, near)
			if options.is_empty():
				details.append("%s · 当前无法抵达门前" % id)
				continue
			approach = options
			at_gate["pos"] = near
			at_gate["actions_taken"] = op["actions_taken"].duplicate()
			at_gate["actions_taken"].append(approach["move_type"])
			at_gate["ap_left"] = int(op["ap_left"]) - int(actions[approach["move_type"]]["cost"])
			var gate := engine._terrain_action_info(at_gate, "operate_hatch", passages,id)
			if not gate.get("enabled", false):
				details.append("%s · 该落点无法操作此舱门" % id)
				continue
		at_gate["ap_left"] -= int(hatch["cost"])
		var preview := engine.preview_open_hatch(id)
		var crossing := _crossing(engine, at_gate, preview, near, far)
		if crossing.is_empty():
			details.append("%s · 开门后没有足够 AP 或合法的通过路径" % id)
			continue
		var beyond := at_gate.duplicate()
		beyond["pos"] = far
		var opens_risk := _risk(engine, at_gate, preview, threats)
		var crosses_risk := _risk(engine, beyond, preview, threats)
		if opens_risk > risk + 0.05 or crosses_risk > baseline_risk + 0.05:
			details.append("%s · 开门风险 %.2f，通过风险 %.2f，原地 %.2f，原路线 %.2f" % [id, opens_risk, crosses_risk, risk, baseline_risk])
			continue
		if int(engine.state["tp"]) == 1 and op["team_id"] == "IMP-DW" and Tactics._touches_objective(engine, beyond):
			details.append("%s · 通过后会在 TP1 过早踩上目标点" % id)
			continue
		best_gain = gain
		best = {"kind": "operate_hatch", "target": id} if in_reach else approach
		details.append("%s · %s，预计比原路线多推进 %.1f″，通过需 %.1f″（含额外 %.0f″），开门风险 %.2f，通过风险 %.2f" % [
			id, "可开门并通过" if in_reach else "先移到门前，再开门通过", gain, crossing["cost"], crossing["passage_cost"], opens_risk, crosses_risk])
	if not details.is_empty():
		audit["hatches"] = details
	return best


static func _approach(engine: KTEngine, op: Dictionary, actions: Dictionary, near: Vector2) -> Dictionary:
	if (op["pos"] as Vector2).distance_to(near) < 0.1:
		return {}
	var path: Array[Vector2] = [op["pos"], near]
	# Prefer a Dash to the door so Reposition remains available for the crossing.
	for kind: String in ["dash", "reposition"]:
		var choice: Dictionary = actions[kind]
		if choice["enabled"] and KTGeometry.validate_move_path(path, op, kind, engine.get_effective_move_inches(op, kind), engine.state)["ok"]:
			return {"kind": "move", "move_type": kind, "waypoints": path}
	return {}


static func _crossing(engine: KTEngine, op: Dictionary, preview: Dictionary, near: Vector2, far: Vector2) -> Dictionary:
	var actions := engine.get_available_actions(op)
	for kind: String in ["reposition", "dash"]:
		if not actions[kind]["enabled"]:
			continue
		var path: Array[Vector2] = [op["pos"], far]
		var limit := engine.get_effective_move_inches(op, kind)
		var check := KTGeometry.validate_move_path(path, op, kind, limit, preview)
		if not check["ok"] or check.get("passage_cost", 0) < 1:
			if (op["pos"] as Vector2).distance_to(near) < 0.1:
				continue
			path = [op["pos"], near, far]
			check = KTGeometry.validate_move_path(path, op, kind, limit, preview)
		if check["ok"] and check.get("passage_cost", 0) >= 1:
			return check
	return {}


static func _risk(engine: KTEngine, op: Dictionary, preview: Dictionary, threats: Array[Dictionary]) -> float:
	var state := Tactics._at_landing(engine, op)
	state["map"] = preview["map"]
	var board := KTEngine.new(1)
	board.state = state
	return Tactics._immediate_risk(board,op,threats)
