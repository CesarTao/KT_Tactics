extends SceneTree

const Routes := preload("res://src/core/kt_ai_routes.gd")
const Planner := preload("res://src/core/kt_ai_tactical_planner.gd")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_shelter()
	_test_bends()
	_test_passage()
	_test_teleport()
	_test_dense_maps()
	print("AI routes: %d failed" % failures)
	quit(1 if failures else 0)


func _board(origin: Vector2, enemy: Vector2) -> KTEngine:
	var engine := KTEngine.new(1077)
	engine.start_match("ai", "B", "dueller", "hardy", "tomb_world_01", {"A": "IMP-DW"})
	engine.auto_deploy_all()
	var actors: Array = engine.state["operatives"]
	for actor: Dictionary in actors:
		actor["deployed"] = false
	actors[0]["deployed"] = true
	actors[0]["pos"] = origin
	actors[-1]["deployed"] = true
	actors[-1]["pos"] = enemy
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "A"
	engine.activate_operative(actors[0]["uid"], "engage")
	return engine


func _test_shelter() -> void:
	var engine := _board(Vector2(9.5, 10.0), Vector2(25, 19))
	var actor: Dictionary = engine.state.operatives[0]
	var radius: float = actor.base_radius
	var pos := Vector2(9.5, 11.48 - radius - 0.2)
	var closed := Planner._shelter(engine, actor, pos)
	KTEngine._set_passage_open(engine.state.map, "west_hatch", true)
	var opened := Planner._shelter(engine, actor, pos)
	KTEngine._set_passage_open(engine.state.map, "west_hatch", false)
	_check(closed > opened and is_equal_approx(Planner._shelter(engine, actor, pos), closed),
		"Opening the hatch removes its shelter bonus but leaves the jambs, closing restores it")

	for map_id in ["tomb_world_04_tts", "tomb_world_26_01", "volkus_25_03"]:
		var map := KTData.load_map(map_id)
		var kind := "heavy_low" if map_id == "volkus_25_03" else "heavy_wall"
		var piece: Dictionary = map.terrains.filter(func(t): return t.kind == kind and not t.has("passage"))[0]
		# Isolate a map component so a nearby light obstacle cannot mask a missed wall.
		engine.state.map.terrains = [piece]
		var rect: Rect2 = piece.rect
		pos = Vector2(rect.end.x + radius + 0.2, rect.get_center().y)
		_check(is_equal_approx(Planner._shelter(engine, actor, pos), 1.25), map_id + " scores " + kind)
		_check(is_zero_approx(Planner._shelter(engine, actor, pos + Vector2.RIGHT * 2.0)), "No distant bonus on " + map_id)
	var piece := {"kind":"light", "rect":Rect2(4, 4, 1, 1)}
	engine.state.map.terrains = [piece]
	pos = Vector2(5 + radius + 0.2, 4.5)
	_check(is_equal_approx(Planner._shelter(engine, actor, pos), 0.9), "Light shelter keeps its weight")
	piece.exposed = true
	_check(is_zero_approx(Planner._shelter(engine, actor, pos)), "Exposed pieces do not provide shelter")
	piece.exposed = false
	piece.kind = "razor_wire"
	_check(is_zero_approx(Planner._shelter(engine, actor, pos)), "Razor wire is not shelter")


func _test_bends() -> void:
	var start := Vector2(3.3, 4.0)
	var destination := Vector2(5.7, 4.0)
	var engine := _board(start, Vector2(20, 20))
	engine.state["map"]["terrains"] = [
		{"id": "test_wall", "kind": "heavy_wall", "rect": Rect2(4.0, 3.4, 1.0, 1.2)},
	]
	engine.state["map"]["passage_features"] = {}
	var actor: Dictionary = engine.state["operatives"][0]
	actor["move_base"] = 8.0
	var before := var_to_bytes(engine.state)
	var rng_before := engine.rng.state
	var options := Routes.routes(engine, actor, "reposition", [destination])
	var detour := options.filter(func(option): return option["landing"] == destination)
	_check(not detour.is_empty() and detour[0]["waypoints"].size() >= 4, "Finds a legal two-corner detour around a solid wall")
	_check(options.any(func(route): return route["cost"] <= 1.0), "Keeps useful short landings even when the anchor is blocked")
	_check(options.all(func(route): return _legal(engine, actor, "reposition", route)), "Every candidate passes the exact movement validator")
	_check(var_to_bytes(engine.state) == before and engine.rng.state == rng_before, "Generating routes preserves live state and RNG")


func _test_passage() -> void:
	var start := Vector2(9.5, 10.0)
	var destination := Vector2(9.5, 14.0)
	var engine := _board(start, Vector2(25, 19))
	var actor: Dictionary = engine.state["operatives"][0]
	var closed := Routes.routes(engine, actor, "reposition", [destination])
	_check(not closed.any(func(route): return route["landing"] == destination), "A closed hatch blocks the short crossing")
	engine.state = engine.preview_open_hatch("west_hatch")
	var opened := Routes.routes(engine, actor, "reposition", [destination])
	_check(opened.any(func(route): return route["landing"] == destination and route["cost"] == 5.0 and route["passage_cost"] == 1),
		"An open hatch enables a crossing with the engine's one-inch surcharge")


func _test_teleport() -> void:
	var start := Vector2(3.4, 16.7)
	var destination := Vector2(24.28, 7.16)
	var engine := _board(start, destination + Vector2(2.0, 0))
	engine.state["tp"] = 2
	var actor: Dictionary = engine.state["operatives"][0]
	var options := Routes.routes(engine, actor, "charge", [destination], false)
	var jumps := options.filter(func(route): return route["teleport"])
	_check(not jumps.is_empty() and jumps.all(func(route): return _legal(engine, actor, "charge", route)),
		"Finds teleport charges and only offers valid landings")
	engine.state["tp"] = 1
	_check(not Routes.routes(engine,actor,"charge",[destination],false).any(func(r): return r["teleport"]),"TP1 cannot reuse cached TP2 jumps")
	engine.state["tp"] = 2
	engine.state["active_is_counteract"] = true
	_check(not Routes.routes(engine,actor,"charge",[destination],false).any(func(r): return r["teleport"]),"Counteract cannot reuse a teleport")


func _test_dense_maps() -> void:
	for map_id: String in ["tomb_world_04_tts", "volkus_25_03"]:
		var engine := KTEngine.new(1077)
		engine.start_match("ai", "B", "dueller", "hardy", map_id, {"A": "IMP-DW"})
		engine.auto_deploy_all()
		var actor: Dictionary = engine.state["operatives"][0]
		var anchors: Array[Vector2] = []
		for objective: Dictionary in engine.state["map"]["objectives"]:
			anchors.append(objective["pos"])
		for fine: bool in [true, false]:
			var options := Routes.routes(engine, actor, "reposition", anchors, fine)
			_check(not options.is_empty() and options.all(func(option): return _legal(engine, actor, "reposition", option)),
				"Route broadphase matches full-board rules for %s (%s)" % [map_id, "fine" if fine else "coarse"])


func _legal(engine: KTEngine, actor: Dictionary, kind: String, route: Dictionary) -> bool:
	var validated := KTGeometry.validate_move_path(route["waypoints"], actor, kind, engine.get_effective_move_inches(actor, kind),
		engine.state, false, route["teleport"])
	return validated["ok"] and validated["cost"] == route["cost"] and validated["passage_cost"] == route["passage_cost"]


func _check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL ", label)
	else:
		print("PASS ", label)
