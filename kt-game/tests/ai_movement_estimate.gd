extends SceneTree

const AI := preload("res://src/core/kt_ai_interface.gd")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if not AI.new().has_method("estimate_movement"):
		_check(false, "AI exposes the movement estimator")
	else:
		_test_moves()
		_test_passages()
	print("AI movement estimate: %d failed" % failures)
	quit(1 if failures else 0)


func _board(origin: Vector2, enemy_pos: Vector2, keep_terrain := false) -> KTEngine:
	var engine := KTEngine.new(1077)
	engine.start_match("ai", "B", "dueller", "hardy", "tomb_world_01", {"A": "IMP-DW"})
	engine.auto_deploy_all()
	engine.state["phase"] = "FIREFIGHT"
	engine.state["tp"] = 2
	engine.state["turn_side"] = "A"
	var actors: Array = engine.state["operatives"]
	for actor: Dictionary in actors:
		actor["deployed"] = false
	actors[0]["deployed"] = true
	actors[0]["pos"] = origin
	actors[-1]["deployed"] = true
	actors[-1]["pos"] = enemy_pos
	actors[-1]["order"] = "engage"
	if not keep_terrain:
		engine.state["map"]["terrains"] = []
		engine.state["map"]["passage_features"] = {}
		engine.state["map"]["open_passages"] = []
	engine.recalculate_objectives_and_kills()
	return engine


func _estimate(engine: KTEngine, uid: String, steps: Array, order := "engage") -> Dictionary:
	return AI.new().call("estimate_movement", engine, "A", {
		"revision": engine.ai_revision(), "uid": uid, "order": order, "steps": steps,
	})


func _move(kind: String, origin: Vector2, landing: Vector2) -> Dictionary:
	return {"kind": "move", "move_type": kind, "waypoints": [origin, landing]}


func _test_moves() -> void:
	var engine := _board(Vector2(3, 5), Vector2(10, 5))
	var op: Dictionary = engine.state["operatives"][0]
	var uid: String = op["uid"]
	var saved_state := var_to_bytes(engine.state)
	var rng_state := engine.rng.state
	var revision := engine.ai_revision()
	var undo_count := engine.undo_stack.size()
	var stay := _estimate(engine, uid, [])
	_check(stay.get("ok", false) and stay.get("landing") == Vector2(3, 5) and stay.get("ap_left") == 3,
		"Pose and AP are projected when comparing holding position")
	var reposition := _move("reposition", Vector2(3, 5), Vector2(4, 5))
	var dash := _move("dash", Vector2(4, 5), Vector2(5, 5))
	var combined := _estimate(engine, uid, [reposition, dash])
	_check(combined.get("ok", false) and combined.get("landing") == Vector2(5, 5) and combined.get("ap_left") == 1
		and combined.get("distance") == 2.0, "Reposition followed by Dash shares the remaining AP")
	var duplicate := _estimate(engine, uid, [reposition, _move("reposition", Vector2(4, 5), Vector2(5, 5))])
	_check(duplicate.get("code") == "illegal_action" and duplicate.get("failed_step") == 1, "A repeated move is rejected at its step")
	var charge := _move("charge", Vector2(3, 5), Vector2(8, 5))
	var engaged := _estimate(engine, uid, [charge])
	_check(engaged.get("ok", false) and engaged.get("engaged", []).has(engine.state["operatives"][-1]["uid"]),
		"Charge reports its engaged opponent")
	_check(_estimate(engine, uid, [charge], "conceal").get("code") == "illegal_action", "Charge respects the chosen order")
	_check(var_to_bytes(engine.state) == saved_state and engine.rng.state == rng_state and engine.ai_revision() == revision
		and engine.undo_stack.size() == undo_count, "Queries preserve live state, RNG, revision and undo")
	var wrong: Dictionary = AI.new().call("estimate_movement", engine, "B", {"revision": revision, "uid": uid, "steps": []})
	_check(wrong.get("code") == "wrong_side", "The host still controls observation access")
	engine.activate_operative(uid, "engage")
	var stale: Dictionary = AI.new().call("estimate_movement", engine, "A", {"revision": revision, "uid": uid, "steps": []})
	_check(stale.get("code") == "stale_revision", "A query cannot reuse a previous snapshot")
	var active := _estimate(engine, uid, [reposition, dash], "")
	_check(active.get("ok", false) and active.get("landing") == combined.get("landing")
		and active.get("ap_left") == combined.get("ap_left"), "An already active operative gives the same projection")
	var enemy: Dictionary = engine.state["operatives"][-1]
	engine.state["eq_markers"] = [{"kind": "mine", "pos": Vector2(4.5, 5)}]
	var mine := _estimate(engine, uid, [reposition, dash], "")
	_check(mine.get("code") == "conditional" and mine.get("interruption") == "random_effect"
		and mine.get("landing") == op["pos"], "The estimator stops before committing to a mine roll")
	engine.state["eq_markers"] = []
	for weapon: Dictionary in enemy["weapons"]:
		if weapon["kind"] == "ranged":
			enemy["guard_weapon"] = weapon
			break
	enemy["guard_active"] = true
	var guard := _estimate(engine, uid, [reposition, dash], "")
	_check(guard.get("code") == "conditional" and guard.get("interruption") == "blocked"
		and guard.get("landing") == Vector2(4, 5), "A Guard window stops the projection before the next action")


func _test_passages() -> void:
	var near := Vector2(9.5, 10)
	var far := Vector2(9.5, 14)
	var engine := _board(near, Vector2(9.5, 16.8), true)
	var uid: String = engine.state["operatives"][0]["uid"]
	var crossing := _move("reposition", near, far)
	var blocked := _estimate(engine, uid, [crossing])
	_check(blocked.get("code") == "illegal_action", "A closed hatch prevents crossing")
	var before := _estimate(engine, uid, [])
	var opened := _estimate(engine, uid, [{"kind": "operate_hatch"}, crossing])
	_check(opened.get("ok", false) and opened.get("landing") == far and opened.get("ap_left") == 1
		and opened.get("distance") == 5.0 and opened.get("passage_cost") == 1, "Opening a nearby hatch permits a crossing with its one-inch cost")
	_check(not before.get("incoming_fire", []).any(func(shot): return shot["valid"])
		and opened.get("incoming_fire", []).any(func(shot): return shot["valid"]),
		"The projected opening changes the direction-dependent incoming shot evaluation")
	_check(engine.state["map"]["open_passages"].is_empty(), "Projected openings never affect the live map")
	near = Vector2(18.18, 10)
	far = Vector2(18.18, 14)
	engine.state["operatives"][0]["pos"] = near
	var breached := _estimate(engine, uid, [{"kind": "breach"}, _move("reposition", near, far)])
	_check(breached.get("ok", false) and breached.get("ap_left") == 0 and breached.get("passage_cost") == 1,
		"Breaching a nearby wall costs two AP and crossing adds one inch")


func _check(value: bool, label: String) -> void:
	if value:
		print("  [PASS] " + label)
	else:
		failures += 1
		printerr("  [FAIL] " + label)
