extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
const MAP_ID := "tomb_world_01"
const BOARD := Vector2(27.68, 23.86)
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	main._sel_map_id = MAP_ID
	var view := main._killzone
	var eng := main.engine
	main._sel_mode = "hotseat"
	eng.rng.seed = 1023
	main._title_overlay.hide()
	main._start_new_battle()
	await process_frame
	var board: Dictionary = eng.state["map"]
	_check(board["id"] == MAP_ID and eng.state["mode"] == "hotseat", "Selected map starts a hotseat match")
	_check(Vector2(board["width"], board["height"]).is_equal_approx(BOARD), "Map has its own dimensions")
	_check(view.inches_to_world(BOARD * 0.5).is_equal_approx(Vector3.ZERO), "Rules midpoint is at the 3D origin")
	var cam := view._cam
	for point: Vector2 in [Vector2.ZERO, Vector2(BOARD.x, 0.0), BOARD, Vector2(0.0, BOARD.y), Vector2(13.84, 23.0)]:
		var world := Vector3(point.x - BOARD.x * 0.5, 0.0, point.y - BOARD.y * 0.5)
		var screen := cam.unproject_position(world)
		_check(Rect2(Vector2.ZERO, Vector2(view._sv.size)).has_point(screen), "Camera fits %s at %s in %s" % [point, screen, view._sv.size])
		_check(view._ray_pick_board_inches(screen).distance_to(point) < 0.02, "Ground picking aligns with %s" % point)
	_check(main._safe_board_pos(Vector2(-1.0, 0.0)).is_equal_approx(BOARD * 0.5), "Feedback fallback uses this board's center")
	_check(main._safe_board_pos(Vector2(15.0, 23.0)).is_equal_approx(Vector2(15.0, 23.0)), "Board feedback accepts the deeper south edge")
	for obj in board["objectives"]:
		var point: Vector2 = obj["pos"]
		var beacon: Node3D = view._obj_nodes[obj["id"]]["root"]
		_check(view.world_to_inches(beacon.position).is_equal_approx(point), "Objective beacon %s aligns with rules" % obj["id"])
	for terrain in board["terrains"]:
		var slab: Node3D = view._static_map_root.get_node(terrain["id"])
		var rect: Rect2 = terrain["rect"]
		_check(view.world_to_inches(slab.position).is_equal_approx(rect.get_center()), "Wall mesh aligns with %s" % terrain["id"])
	eng.auto_setup()
	while eng.state["phase"] == "EQDEPLOY":
		if not eng.skip_equipment_deploy(eng.eq_deploy_side())["ok"]:
			break
	var deploy_origins := {"A": Vector2(4.9, 20.9), "B": BOARD - Vector2(4.9, 20.9)}
	var manual_uid := {}
	for turn in range(12):
		if eng.state["phase"] != "DEPLOY":
			break
		var side := eng.deploy_side()
		if manual_uid.has(side):
			if not eng.ai_deploy_next()["ok"]:
				break
			continue
		var op: Dictionary = eng.undeployed_ops(side)[0]
		var uid := str(op["uid"])
		var origin: Vector2 = deploy_origins[side]
		view.start_deploy_mode(uid)
		view._handle_left_click(cam.unproject_position(view.inches_to_world(origin)), false)
		_check(op["deployed"] and (op["pos"] as Vector2).distance_to(origin) < 0.02, "Side %s deploys through a board click" % side)
		manual_uid[side] = uid
	_check(eng.state["phase"] == "INITIATIVE", "Both sides finish deployment")
	var a: Dictionary = {}
	for op in eng.state["operatives"]:
		var zone: Rect2 = board["drop_zone_a"] if op["side"] == "A" else board["drop_zone_b"]
		_check(op["deployed"] and zone.grow(-float(op["base_radius"])).has_point(op["pos"]), "Deploys %s in the selected map's zone" % op["uid"])
		if a.is_empty() and op["side"] == "A":
			a = op
	if a.is_empty():
		quit(1)
		return
	_check(KTGeometry.validate_move_path([Vector2(3.0, 9.0), Vector2(3.0, 14.0)], a, "reposition", 6.0, _empty_board(board))["ok"], "The side bypass is walkable")
	for x in [9.5, 18.18]:
		var route: Array[Vector2] = [Vector2(x, 9.0), Vector2(x, 14.0)]
		_check(not KTGeometry.validate_move_path(route, a, "reposition", 6.0, _empty_board(board))["ok"], "Closed placeholder blocks crossing at x=%.2f" % x)
	_check_playable_route(main, manual_uid)
	main._phase_toast.hide()
	await _capture("secure")
	print("Tomb World graybox: %d failed" % failures)
	quit(1 if failures else 0)


func _empty_board(board: Dictionary) -> Dictionary:
	return {"map": board, "operatives": []}


func _check_playable_route(main: MainGame, manual_uid: Dictionary) -> void:
	var eng := main.engine
	if eng.state["phase"] != "INITIATIVE" or manual_uid.size() != 2:
		_check(false, "Deployment is required to test movement and objective interaction")
		return
	eng.rng.seed = 1024
	eng.auto_initiative()
	for step in range(2):
		eng.choose_primary_op(eng.state["turn_side"], "key")
	for step in range(2):
		eng.pass_strategy(eng.state["turn_side"])
	var side := str(eng.state["turn_side"])
	var uid: String = manual_uid[side]
	_check(eng.activate_operative(uid, "engage")["ok"], "Hotseat activation starts after setup")
	var view := main._killzone
	var west_target := Vector2(4.9, 16.5)
	var target := west_target if side == "A" else BOARD - west_target
	view.start_move_mode(uid, "reposition")
	view._handle_left_click(view._cam.unproject_position(view.inches_to_world(target, view.visual_elevation_at_inches(target))), false)
	_check((eng.get_op(uid)["pos"] as Vector2).distance_to(target) < 0.02, "Clicks an unobstructed route and commits a real move")
	var objective_id := "obj_1" if side == "A" else "obj_3"
	_check(eng.state["objectives_state"][objective_id]["controlled_by"] == side, "Movement takes control of the expected objective")
	eng.end_operative_activation()
	for step in range(24):
		if eng.state["phase"] != "FIREFIGHT":
			break
		_pass_activation(eng)
	if eng.state["phase"] != "INITIATIVE" or eng.state["tp"] != 2:
		_check(false, "Finishes the first turning point")
		return
	eng.auto_initiative()
	for step in range(2):
		eng.pass_strategy(eng.state["turn_side"])
	if eng.state["turn_side"] != side:
		_pass_activation(eng)
	_check(eng.activate_operative(uid, "engage")["ok"], "Reactivates the same operative in turning point 2")
	main._refresh_all_ui()
	var secure := eng.get_available_actions(eng.get_op(uid))["secure"] as Dictionary
	_check(secure["enabled"] and secure.get("obj_id", "") == objective_id, "Reaches and can contest the expected objective")
	if main._active_hotbar_slots.has(KEY_7) and secure["enabled"]:
		main._active_hotbar_slots[KEY_7].triggered.emit()
	_check(eng.state["objectives_state"][objective_id]["secured_by"] == side, "Secures the objective through the action bar")
	view.sync_visual_positions(true)


func _pass_activation(eng: KTEngine) -> void:
	var side := str(eng.state["turn_side"])
	for op in eng.state["operatives"]:
		if op["side"] == side and op["ready"] and eng.activate_operative(op["uid"])["ok"]:
			eng.end_operative_activation()
			return
	eng.pass_counteract(side)


func _capture(stage: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			await process_frame
			await RenderingServer.frame_post_draw
			var path := arg.trim_prefix("--capture-dir=").path_join("tomb-graybox-" + stage + ".png")
			_check(root.get_texture().get_image().save_png(path) == OK, "Saved " + stage + " screenshot")
			return


func _check(ok: bool, message: String) -> void:
	if ok:
		print("PASS: " + message)
	else:
		failures += 1
		printerr("FAIL: " + message)
