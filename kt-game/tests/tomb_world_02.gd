extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
const MAPS := {
	2: {"assemblies": 55, "objectives": [Vector2(15.756, 21.454), Vector2(13.871, 11.869), Vector2(11.914, 2.365)]},
	3: {"assemblies": 63, "objectives": [Vector2(16.816, 4.454), Vector2(13.895, 11.929), Vector2(10.990, 19.397)]},
	4: {"assemblies": 64, "objectives": [Vector2(5.942, 8.106), Vector2(13.853, 11.968), Vector2(21.697, 15.702)],
		"pads": [Vector2(21.271, 9.979), Vector2(6.410, 13.687)]},
	5: {"assemblies": 56, "objectives": [Vector2(6.215, 8.214), Vector2(15.036, 11.951), Vector2(23.117, 15.655)],
		"pads": [Vector2(21.301, 9.958), Vector2(2.597, 13.727)]},
	6: {"assemblies": 56, "objectives": [Vector2(19.460, 8.131), Vector2(3.259, 11.867), Vector2(15.709, 15.645)],
		"pads": [Vector2(8.166, 10.055), Vector2(21.282, 17.613)]},
}
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var map_number := 2
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--map-number="):
			map_number = int(arg.trim_prefix("--map-number="))
	if not MAPS.has(map_number):
		_check(false, "Unsupported Tomb World map number %d" % map_number)
		quit(1)
		return
	var expected: Dictionary = MAPS[map_number]
	var map_id := "tomb_world_%02d_tts" % map_number
	_check(KTData.selectable_map_ids().has(map_id), "Map %02d is selectable" % map_number)
	var map := KTData.load_map(map_id)
	_check(map.get("id") == map_id, "Map %02d loads its own geometry" % map_number)
	if map.get("id") != map_id:
		quit(1)
		return
	var features: Dictionary = map["passage_features"]
	_check(map["terrains"].all(func(terrain):
		var rect: Rect2 = terrain["rect"]
		return rect.size.x > 0.0 and rect.size.y > 0.0), "All imported terrain has a positive footprint")
	var kinds := {"hatch": 0, "breach": 0}
	for feature: Dictionary in features.values():
		kinds[feature["kind"]] += 1
	_check(kinds == {"hatch": 6, "breach": 4}, "The six hatches and four breach walls are imported")
	var objectives: Array = map["objectives"]
	var expected_objectives: Array = expected["objectives"]
	var matches_objectives := objectives.size() == expected_objectives.size()
	if matches_objectives:
		for i in objectives.size():
			matches_objectives = matches_objectives and objectives[i]["pos"].distance_to(expected_objectives[i]) < 0.08
	_check(matches_objectives, "All three objectives match the local TTS layout")
	var zone_a: Rect2 = map["drop_zone_a"]
	var zone_b: Rect2 = map["drop_zone_b"]
	if map_number <= 3:
		_check(zone_a.is_equal_approx(Rect2(0, 0, 4.30, 23.86)) and zone_b.is_equal_approx(Rect2(23.38, 0, 4.30, 23.86)),
			"The deployment strips cover the west and east edges")
	else:
		_check(zone_a.is_equal_approx(Rect2(0, 19.56, 27.68, 4.30)) and zone_b.is_equal_approx(Rect2(0, 0, 27.68, 4.30)),
			"The deployment strips cover the south and north edges")
		var map_pads: Dictionary = map["teleport_pads"]
		_check(map_pads.has("north_pad") and map_pads.has("south_pad")
			and map_pads["north_pad"]["pos"].distance_to(expected["pads"][0]) < 0.08
			and map_pads["south_pad"]["pos"].distance_to(expected["pads"][1]) < 0.08, "Both pads match the local TTS layout")

	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	main._sel_mode = "hotseat"
	main._sel_map_id = map_id
	main._title_overlay.hide()
	main._start_new_battle()
	var engine := main.engine
	engine.auto_deploy_all()
	var view := main._killzone
	view.sync_visual_positions(true)
	_check(engine.state["phase"] == "INITIATIVE" and engine.state["operatives"].all(func(op): return op["deployed"]),
		"A full match deploys on Map %02d and reaches initiative" % map_number)
	var visuals := view._static_map_root.get_children().filter(func(node): return node.has_meta("tts_guid"))
	_check(visuals.size() == expected["assemblies"], "All %d original textured assemblies load from the project" % expected["assemblies"])
	for pad: Dictionary in engine.state["map"]["teleport_pads"].values():
		var visual := view._static_map_root.get_node_or_null("TTS_" + str(pad["id"]))
		_check(visual != null and _pad_matches(view, visual, pad), str(pad["id"]) + " matches the rules footprint and raised height")

	var op: Dictionary = engine.state["operatives"][0]
	var uid: String = op["uid"]
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = op["side"]
	engine.activate_operative(uid, "engage")
	for other: Dictionary in engine.state["operatives"]:
		if other["uid"] != uid:
			other["deployed"] = false
	for id: String in engine.state["map"]["passage_features"]:
		_check_passage(main, uid, id, not visuals.is_empty())
	_check_teleport(main, uid)
	print("Tomb World Map %02d: %d failed" % [map_number, failures])
	quit(1 if failures else 0)


func _pad_matches(view: KillzoneView, visual: Node3D, pad: Dictionary) -> bool:
	var part := visual.get_child(0) as MeshInstance3D
	var bounds := part.global_transform * part.get_aabb()
	return view.world_to_inches(bounds.get_center()).distance_to(pad["pos"]) < 0.01 and absf(bounds.size.y - 0.34) < 0.01


func _check_passage(main: MainGame, uid: String, id: String, has_visuals: bool) -> void:
	var engine := main.engine
	var feature: Dictionary = engine.state["map"]["passage_features"][id]
	var center: Vector2 = (feature["blocker"]["rect"] as Rect2).get_center()
	var axis := Vector2.RIGHT if feature["axis"] == 0 else Vector2.DOWN
	var op := engine.get_op(uid)
	var action := "operate_hatch" if feature["kind"] == "hatch" else "breach"
	var cost := 1 if action == "operate_hatch" else 2
	var route: Array[Vector2] = []
	for sign_value: float in [1.0, -1.0]:
		for distance: float in [1.6, 1.45, 1.3, 1.15, 1.0, 0.85]:
			op["pos"] = center + axis * sign_value * distance
			if not KTGeometry.is_valid_stand_pos(op["pos"], op["base_radius"], uid, engine.state)["ok"]:
				continue
			var info: Dictionary = engine.get_available_actions(op)[action]
			if info["enabled"] and info["target"] == id:
				route = [op["pos"], center - axis * sign_value * 1.6]
				break
		if not route.is_empty():
			break
	if route.is_empty():
		_check(false, id + " has a reachable operation point")
		return
	var ap: int = op["ap_left"]
	var blocked := KTGeometry.validate_move_path(route, op, "reposition", 6.0, engine.state)
	var closed_guid := ""
	if has_visuals:
		closed_guid = main._killzone._static_map_root.get_node("TTS_" + id).get_meta("tts_guid")
	var result := engine.execute_terrain_action(uid, action)
	_check(not blocked["ok"] and result["ok"] and feature["open"] and op["ap_left"] == ap - cost,
		id + " blocks the route until opened with the proper AP")
	if result["ok"]:
		_check(not KTGeometry.is_valid_stand_pos(center,op.base_radius,uid,engine.state).ok, id + " rejects a landing inside the frame")
		var can_cross := false
		for step: float in [1.6, 1.45, 1.3, 1.15, 1.0, 0.85]:
			route[1] = center - (route[0] - center).normalized() * step
			var opened := KTGeometry.validate_move_path(route, op, "reposition", 6.0, engine.state)
			if opened["ok"] and opened.get("passage_cost") == 1:
				can_cross = true
				break
		_check(can_cross, id + " permits a center crossing with the one-inch surcharge")
		if has_visuals:
			var view := main._killzone
			view.sync_visual_positions(true)
			var visual := view._static_map_root.get_node_or_null("TTS_" + id)
			_check(visual != null and visual.get_meta("tts_guid") != closed_guid, id + " switches to its TTS open state")
		_check(engine.pop_undo() and not engine.state["map"]["passage_features"][id]["open"]
			and engine.get_op(uid)["ap_left"] == ap, id + " undo restores the closed state and AP")
		# The UI synchronizes on undo, before another action can reuse the same revision.
		if has_visuals:
			var view := main._killzone
			view.sync_visual_positions(true)
			var visual := view._static_map_root.get_node_or_null("TTS_" + id)
			_check(visual != null and visual.get_meta("tts_guid") == closed_guid, id + " undo restores its closed model")


func _check_teleport(main: MainGame, uid: String) -> void:
	main.engine.state["tp"] = 2
	var engine := main.engine
	var pads: Dictionary = engine.state["map"]["teleport_pads"]
	_check(pads.size() == 2, "There are two linked teleport pads")
	if pads.size() != 2:
		return
	var op := engine.get_op(uid)
	var entrance: Dictionary = pads["south_pad"]
	var exit: Dictionary = pads[entrance["pair"]]
	op["pos"] = entrance["pos"]
	main._refresh_all_ui()
	var slot := main._skill_bar_hb.find_child("teleport_reposition", true, false) as KTWidgets.SkillSlot
	_check(slot != null and not slot.disabled, "The pad exposes the existing teleport action")
	var result := engine.execute_move(uid, "reposition", [entrance["pos"], exit["pos"]], true)
	_check(result["ok"] and op["pos"].distance_to(exit["pos"]) < 0.01 and engine.get_available_actions(op)["dash"]["enabled"],
		"Teleport Reposition lands on the paired pad and allows a Dash")


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
