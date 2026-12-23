extends SceneTree

const BOARD := Vector2(27.68, 23.86)
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var board := KillzoneView.new()
	root.add_child(board)
	var eng := KTEngine.new(1024)
	eng.start_match("hotseat", "A", "sharpshooter", "dueller", "tomb_world_01")
	eng.auto_deploy_all()
	board.bind_engine(eng)
	await process_frame
	var map: Dictionary = eng.state["map"]
	var static_map := board._static_map_root
	var hatch := static_map.get_node_or_null("west_hatch")
	var breach := static_map.get_node_or_null("east_breach")
	var assembled := hatch != null and breach != null and hatch.has_node("DoorLeaf") and breach.has_node("BreachCore")
	_check(assembled, "Closed hatch and intact wall have dedicated child inserts")
	if not assembled:
		quit(1)
		return
	var wall := static_map.get_node("west_wall") as Node3D
	_check(wall.has_node("LeftPost") and wall.has_node("RightPost"), "A wall segment uses post and panel children")
	var hatch_rect: Rect2 = map["passage_features"]["west_hatch"]["blocker"]["rect"]
	var breach_rect: Rect2 = map["passage_features"]["east_breach"]["blocker"]["rect"]
	_check(_board_bounds(hatch.get_node("DoorLeaf")).is_equal_approx(hatch_rect), "Closed door leaf aligns with its blocker")
	_check(_board_bounds(breach.get_node("BreachCore")).is_equal_approx(breach_rect), "Breach core aligns with its blocker")
	for terrain in map["terrains"]:
		var visual := static_map.get_node(terrain["id"]) as Node3D
		_check(_board_bounds(visual).is_equal_approx(terrain["rect"]), "Footprint matches %s" % terrain["id"])
	var modules = load("res://src/board/kt_tomb_modules_3d.gd")
	var temp := Node3D.new()
	root.add_child(temp)
	var rotated := Rect2(8.0, 8.0, 0.9, 2.2)
	var rotated_feature := {"blocker": {"rect": rotated, "elevation": 2.55}, "kind": "hatch", "axis": 0, "open": false}
	modules.build_passage(temp, "rotated", rotated_feature, board.inches_to_world(rotated.get_center()))
	_check(_board_bounds(temp.get_node("rotated/DoorLeaf")).is_equal_approx(rotated), "A 90-degree door variant keeps its exact footprint")
	temp.queue_free()
	board._ops_root.hide()
	board._hud_overlay.hide()
	await _capture(board, "board", Vector3.ZERO, 56.0, 70.0)
	await _capture(board, "sealed", board.inches_to_world(Vector2(13.84, 11.93), 0.95), 31.0, 32.0)
	var op: Dictionary = eng.state["operatives"][0]
	var uid := str(op["uid"])
	op["pos"] = Vector2(hatch_rect.get_center().x, 10.0)
	eng.state["phase"] = "FIREFIGHT"
	eng.state["turn_side"] = op["side"]
	eng.activate_operative(uid, "engage")
	_check(eng.execute_terrain_action(uid, "operate_hatch")["ok"], "Engine opens the reference hatch")
	op["pos"] = Vector2(breach_rect.get_center().x, 10.0)
	_check(eng.execute_terrain_action(uid, "breach")["ok"], "Engine removes the breach core")
	board.sync_visual_positions(true)
	_check(not static_map.has_node("west_hatch") and static_map.has_node("Open_west_hatch/Threshold"), "Open hatch retains the floor threshold")
	_check(not static_map.has_node("east_breach") and static_map.has_node("Open_east_breach/Threshold"), "Breached wall retains the floor threshold")
	var open_hatch := static_map.get_node("Open_west_hatch") as Node3D
	var open_breach := static_map.get_node("Open_east_breach") as Node3D
	_check(_board_bounds(open_hatch).is_equal_approx(hatch_rect) and _board_bounds(open_breach).is_equal_approx(breach_rect), "Both thresholds outline the engine opening")
	_check(_mesh_bounds(open_hatch).end.y < 0.1 and _mesh_bounds(open_breach).end.y < 0.1, "Both open passages remain clear above the ground")
	await _capture(board, "open", board.inches_to_world(Vector2(13.84, 11.93), 0.95), 31.0, 32.0)
	eng.pop_undo()
	eng.pop_undo()
	board.sync_visual_positions(true)
	_check(static_map.has_node("west_hatch/DoorLeaf") and static_map.has_node("east_breach/BreachCore"), "Undo reassembles both blockers")
	print("Tomb World modules: %d failed" % failures)
	quit(1 if failures else 0)


func _board_bounds(item: Node3D) -> Rect2:
	var bounds := _mesh_bounds(item)
	return Rect2(Vector2(bounds.position.x, bounds.position.z) + BOARD * 0.5, Vector2(bounds.size.x, bounds.size.z))


func _mesh_bounds(item: Node3D) -> AABB:
	var result := AABB()
	for mesh: MeshInstance3D in item.find_children("*", "MeshInstance3D", true, false):
		var bounds := mesh.global_transform * mesh.get_aabb()
		result = result.merge(bounds) if result.has_volume() else bounds
	return result


func _capture(board: KillzoneView, state: String, focus: Vector3, pitch: float, distance: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--capture-dir="):
			continue
		board.cam_focus = focus
		board.target_focus = focus
		board.cam_pitch_deg = pitch
		board.target_pitch_deg = pitch
		board.cam_yaw_deg = 0.0 if state != "board" else -18.0
		board.target_yaw_deg = board.cam_yaw_deg
		board.cam_dist = distance
		board.target_dist = distance
		board.refresh_projection_only()
		await process_frame
		await RenderingServer.frame_post_draw
		var path := arg.trim_prefix("--capture-dir=").path_join("tomb-modules-" + state + ".png")
		_check(root.get_texture().get_image().save_png(path) == OK, "Saved " + state + " screenshot")
		return


func _check(ok: bool, message: String) -> void:
	if ok:
		print("PASS: " + message)
	else:
		failures += 1
		printerr("FAIL: " + message)
