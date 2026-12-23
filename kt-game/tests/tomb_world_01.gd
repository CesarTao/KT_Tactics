extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
const MAP_ID := "tomb_world_01_tts"
var _failures := 0
var _has_cached_visuals := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	(main.find_child("PlayHotseat", true, false) as Button).pressed.emit()
	var button := main.find_child("Map_" + MAP_ID, true, false) as Button
	var prototype := main.find_child("Map_tomb_world_01", true, false)
	_check(button != null and prototype == null, "The regular selector offers Map 01 and keeps the test board separate")
	if button == null:
		quit(1)
		return
	button.mouse_entered.emit()
	var preview := main.find_child("MenuPreview", true, false) as KillzoneView
	_check(preview != null and preview._built_map_id == MAP_ID and preview.is_visible_in_tree(),
			"The title previews the selected Tomb World board")
	button.pressed.emit()
	main._sel_mode = "hotseat"
	main._title_overlay.hide()
	main.engine.rng.seed = 1023
	main._start_new_battle()
	var engine := main.engine
	var map: Dictionary = engine.state["map"]
	var features: Dictionary = map.get("passage_features", {})
	_check(map["id"] == MAP_ID and features.size() == 9 and map["teleport_pads"].size() == 2,
			"Map 01 has all nine active passages and two paired pads")
	_check((map["objectives"][0]["pos"] as Vector2).distance_to(Vector2(10.02, 2.39)) < 0.03
			and (map["objectives"][2]["pos"] as Vector2).distance_to(Vector2(13.84, 15.75)) < 0.03,
			"Objective positions align with the source layout")
	engine.auto_deploy_all()
	var view := main._killzone
	view.sync_visual_positions(true)
	_check(engine.state["phase"] == "INITIATIVE" and engine.state["operatives"].size() == 12,
			"A normal hotseat match deploys both sides")
	var all_legal := true
	for op: Dictionary in engine.state["operatives"]:
		var zone: Rect2 = map["drop_zone_a"] if op["side"] == "A" else map["drop_zone_b"]
		all_legal = all_legal and op["deployed"] and zone.grow(-float(op["base_radius"])).has_point(op["pos"])
	_check(all_legal, "All deployment positions fit in the west and east zones")
	_has_cached_visuals = view._static_map_root.has_node("TTS_floor")
	_check(_has_cached_visuals, "The bundled floor loads without TTS")
	if _has_cached_visuals:
		_check_visuals(view, map)
	_set_camera(view, Vector2(13.84, 11.93), 64.0, 62.0, -9.0)
	main._refresh_all_ui()
	main._phase_toast.hide()
	await _capture("overview")
	if engine.state["operatives"].is_empty() or features.is_empty():
		quit(1)
		return

	var operative: Dictionary = engine.state["operatives"][0]
	var uid: String = operative["uid"]
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = operative["side"]
	engine.activate_operative(uid, "engage")
	for other: Dictionary in engine.state["operatives"]:
		if other["uid"] != uid:
			other["deployed"] = false
	for id: String in features:
		await _check_passage(main, uid, id)
	await _check_teleport(main, uid)
	print("Tomb World Map 01: %d failed" % _failures)
	quit(1 if _failures else 0)


func _check_visuals(view: KillzoneView, map: Dictionary) -> void:
	var count := 0
	for child in view._static_map_root.get_children():
		if child.has_meta("tts_guid"):
			count += 1
	_check(count == 60, "All 60 textured TTS objects are rendered")
	for id: String in map["teleport_pads"]:
		var pad: Dictionary = map["teleport_pads"][id]
		var part := view._static_map_root.get_node("TTS_" + id).get_child(0) as MeshInstance3D
		var bounds := part.global_transform * part.get_aabb()
		_check(view.world_to_inches(bounds.get_center()).distance_to(pad["pos"]) < 0.01
				and absf(bounds.size.y - 0.34) < 0.01 and absf(bounds.size.x - 2.0 * pad["radius"]) < 0.01,
				id + " matches the source footprint and the shared raised surface")
	_check(view._static_map_root.get_node("TTS_58ec07").get_child_count() == 2,
			"The combined pillar and wall use both saved parts")


func _check_passage(main: MainGame, uid: String, id: String) -> void:
	var engine := main.engine
	var view := main._killzone
	var map: Dictionary = engine.state["map"]
	var feature: Dictionary = map["passage_features"][id]
	var rect: Rect2 = feature["blocker"]["rect"]
	var middle := rect.get_center()
	var step := Vector2(1.6, 0.0) if feature["axis"] == 0 else Vector2(0.0, 1.6)
	# The west landing of this hatch stops short of the adjacent debris.
	var landing_step := step * 0.82 if id == "hatch_4aa00a" else step
	var route: Array[Vector2] = [middle + step, middle - landing_step]
	var operative := engine.get_op(uid)
	operative["pos"] = route[0]
	var ap: int = operative["ap_left"]
	var closed := KTGeometry.validate_move_path(route, operative, "reposition", 6.0, engine.state)
	_check(not closed["ok"] and not feature["open"], id + " blocks the center route while closed")
	var is_hatch: bool = feature["kind"] == "hatch"
	var action := "operate_hatch" if is_hatch else "breach"
	var result := engine.execute_terrain_action(uid, action)
	_check(result["ok"] and feature["open"] and operative["ap_left"] == ap - (1 if is_hatch else 2),
			id + " can be targeted and spends the correct AP")
	if not result["ok"]:
		return
	view.sync_visual_positions(true)
	var opened := KTGeometry.validate_move_path(route, operative, "reposition", 6.0, engine.state)
	_check(opened["ok"] and opened.get("passage_cost") == 1,
			id + " allows the center route and charges one inch (%s)" % opened["reason"])
	if _has_cached_visuals:
		var visual := view._static_map_root.get_node("TTS_" + id)
		_check(visual.get_child_count() == 1 and visual.get_meta("tts_guid") != id.get_slice("_", 1),
				id + " renders its saved open-state frame")
	if id == "hatch_507c25":
		_set_camera(view, middle, 23.0, 40.0, -9.0)
		main._refresh_all_ui()
		main._phase_toast.hide()
		await _capture("hatch")
	main._on_undo_pressed()
	_check(not engine.state["map"]["passage_features"][id]["open"]
			and engine.get_op(uid)["ap_left"] == ap, id + " undo restores the blocker and AP")
	if _has_cached_visuals:
		var restored := view._static_map_root.get_node("TTS_" + id)
		_check(restored.get_child_count() == 2 and restored.get_meta("tts_guid") == id.get_slice("_", 1),
				id + " undo restores its saved closed appearance")


func _check_teleport(main: MainGame, uid: String) -> void:
	main.engine.state["tp"] = 2
	var engine := main.engine
	var view := main._killzone
	var pads: Dictionary = engine.state["map"]["teleport_pads"]
	var start: Vector2 = pads["south_pad"]["pos"]
	var destination: Vector2 = pads["north_pad"]["pos"]
	var operative := engine.get_op(uid)
	operative["pos"] = start
	view.sync_visual_positions(true)
	_set_camera(view, start, 27.0, 53.0, -9.0)
	main._refresh_all_ui()
	var button := main._skill_bar_hb.find_child("teleport_reposition", true, false) as KTWidgets.SkillSlot
	_check(button != null and not button.disabled
			and main._skill_bar_hb.find_child("teleport_charge", true, false) != null
			and main._skill_bar_hb.find_child("teleport_fall_back", true, false) == null,
			"Map 01 shows the two eligible teleport skills in the action bar")
	if button == null or button.disabled:
		return
	main._phase_toast.hide()
	await _capture("teleport-buttons")
	button.triggered.emit()
	_check(view.is_picking_teleport_landing(), "Map 01 engages teleport landing mode through the action bar")
	var target := view.inches_to_world(destination, view.visual_elevation_at_inches(destination))
	view._handle_left_click(view._cam.unproject_position(target), false)
	_check((operative["pos"] as Vector2).distance_to(destination) < 0.02
			and engine.get_available_actions(operative)["dash"]["enabled"] and not main._active_hotbar_slots[KEY_2].disabled,
			"Map 01 teleports between the two source positions and leaves Dash available")


func _set_camera(view: KillzoneView, focus: Vector2, distance: float, pitch: float, yaw: float) -> void:
	view.cam_focus = view.inches_to_world(focus, 0.35)
	view.target_focus = view.cam_focus
	view.cam_dist = distance
	view.target_dist = distance
	view.cam_pitch_deg = pitch
	view.target_pitch_deg = pitch
	view.cam_yaw_deg = yaw
	view.target_yaw_deg = yaw
	view._camera_customized = true
	view.refresh_projection_only()


func _capture(stage: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			await create_timer(0.7).timeout
			await RenderingServer.frame_post_draw
			var path := arg.trim_prefix("--capture-dir=").path_join("tomb-map-01-" + stage + ".png")
			_check(root.get_texture().get_image().save_png(path) == OK, "Saved " + stage + " screenshot")
			return


func _check(ok: bool, message: String) -> void:
	if ok:
		print("PASS: " + message)
	else:
		_failures += 1
		printerr("FAIL: " + message)
