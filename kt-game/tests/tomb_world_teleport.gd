extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
const MAP_ID := "tomb_world_01"
const ENTRY := Vector2(3.4, 16.7)
const EXIT := Vector2(24.28, 7.16)
const RADIUS := 1.6
const PAD_HEIGHT := 0.34
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	main._sel_map_id = MAP_ID
	main._sel_mode = "hotseat"
	main.engine.rng.seed = 1023
	main._title_overlay.hide()
	main._start_new_battle()
	await process_frame
	var eng := main.engine
	eng.auto_deploy_all()
	var op: Dictionary = eng.state["operatives"][0]
	var enemy: Dictionary = eng.state["operatives"][6]
	var uid := str(op["uid"])
	var enemy_uid := str(enemy["uid"])
	op["pos"] = ENTRY + Vector2(RADIUS - 0.15, 0)
	var source: Vector2 = op["pos"]
	eng.state["phase"] = "FIREFIGHT"
	eng.state["turn_side"] = op["side"]
	eng.activate_operative(uid, "engage")
	var ap := int(op["ap_left"])
	var pads: Dictionary = eng.state["map"].get("teleport_pads", {})
	eng.state["tp"] = 1
	_check(not eng.execute_move(uid,"reposition",[source,EXIT],true)["ok"],"TP1 cannot teleport")
	eng.state["tp"] = 2
	eng.state["active_is_counteract"] = true
	_check(not eng.execute_move(uid,"reposition",[source,EXIT],true)["ok"] and op["ap_left"] == ap,"Counteract cannot teleport or spend AP trying")
	eng.state["active_is_counteract"] = false
	_check(pads.size() == 2, "Tomb World has two paired pads")
	_check(_check_path(eng, op, "reposition", EXIT)["ok"], "Center near the edge can use teleport Reposition")
	_check(not _check_path(eng, op, "reposition", EXIT, false)["ok"], "Normal Reposition cannot jump to the exit")
	_check(not _check_path(eng, op, "reposition", source + Vector2(0, 1.0))["ok"], "Explicit teleport requires the paired exit")
	_check(not _check_path(eng, op, "reposition", EXIT + Vector2(RADIUS + 0.05, 0))["ok"], "Landing center outside the disk is illegal")
	_check(not _check_path(eng, op, "charge", EXIT)["ok"], "Charge needs an enemy in control range at the exit")
	_check(_check_path(eng, op, "dash", source + Vector2(-0.8, 0), false)["ok"], "Dash can move normally on a pad")
	_check(not _check_path(eng, op, "dash", EXIT)["ok"], "Dash cannot use teleport")
	_check(_check_path(eng, op, "barricade_move", source + Vector2(-0.8, 0), false)["ok"], "Portable barricade movement stays ordinary on the pad")
	if pads.is_empty():
		quit(1)
		return
	var view := main._killzone
	_check(KTGeometry.teleport_destination(EXIT, eng.state).is_empty(), "Occupied entrance blocks return teleport")
	var opposite := ENTRY + (ENTRY-source).normalized() * (RADIUS-0.02)
	_check(not KTGeometry.is_valid_stand_pos(opposite,0.4,"new",eng.state).ok, "Even non-overlapping bases cannot share a pad")
	op.pos = EXIT
	_check(KTGeometry.teleport_destination(EXIT, eng.state)["pos"] == ENTRY, "Vacated pad accepts a return teleport")
	op.pos = source
	_check(view._static_map_root.has_node("Teleport_south_pad") and view._static_map_root.has_node("Teleport_north_pad"), "Both pads are drawn on the main board")
	var pad_shell := view._static_map_root.get_node("Teleport_north_pad").get_child(0) as MeshInstance3D
	_check(pad_shell.position.y + pad_shell.mesh.get_aabb().end.y > PAD_HEIGHT - 0.03,
			"The standard board shows a raised platform shell")
	var pad_screen := view._cam.unproject_position(view.inches_to_world(ENTRY, PAD_HEIGHT))
	_check(view._ray_pick_board_inches(pad_screen).distance_to(ENTRY) < 0.02, "Board clicks pick the raised pad surface")
	var forced_path: Array[Vector2] = [source, ENTRY, EXIT]
	_check(not eng.execute_move(uid, "reposition", forced_path, true)["ok"], "The source and destination must be the only two waypoints")
	_check(eng.get_available_actions(op)["dash"]["enabled"], "A rejected teleport does not block Dash")
	var walk_start := ENTRY + Vector2(0, -2.25)
	op["pos"] = walk_start
	main._refresh_all_ui()
	_check(_teleport_slot(main, "reposition") == null
			and _teleport_slot(main, "charge") == null and _teleport_slot(main, "fall_back") == null,
			"A base overlapping the platform with its center outside has no teleport buttons")
	_check(not eng.execute_move(uid, "reposition", [walk_start, EXIT], true)["ok"], "The engine rejects teleporting from off the pad")
	_check(eng.execute_move(uid, "reposition", [walk_start, ENTRY])["ok"]
			and eng.get_available_actions(op)["dash"]["enabled"],
			"Walking onto the pad with a regular Reposition leaves Dash available")
	main._refresh_all_ui()
	_check(_teleport_slot(main, "reposition") == null and _teleport_slot(main, "charge") == null,
			"Walking onto the pad after spending Reposition hides both ineligible teleport actions")
	eng.pop_undo()
	op = eng.get_op(uid)
	op["pos"] = source
	view.sync_visual_positions(true)
	_check(absf((view._visual_pos_3d[uid] as Vector3).y - PAD_HEIGHT) < 0.01
			and is_zero_approx(KTGeometry.elevation_at(source, eng.state["map"]["terrains"])),
			"The miniature stands on the pad while rules elevation stays at ground level")
	main._refresh_all_ui()
	_check(_matches_normal_slot(main, "charge", KEY_3), "Teleport Charge shares the look and follows ordinary Charge")
	_check(_matches_normal_slot(main, "reposition", KEY_1), "Teleport Reposition shares the look and follows ordinary Reposition")
	_check(_teleport_slot(main, "fall_back") == null, "Teleport Fall Back is hidden outside enemy control range")
	var dash_first := eng.execute_move(uid, "dash", [source, source + Vector2(-0.8, 0.0)])
	main._refresh_all_ui()
	_check(dash_first["ok"] and _teleport_slot(main, "charge") == null and _teleport_slot(main, "reposition") != null,
			"After Dashing within a pad, Charge disappears and Reposition remains available")
	if dash_first["ok"]:
		main._on_undo_pressed()
		op = eng.get_op(uid)
	var old_focus := view.target_focus
	main._active_hotbar_slots[KEY_1].triggered.emit()
	_check(not view.is_picking_teleport_landing() and view.target_focus == old_focus,
			"Regular Reposition on a pad uses ordinary movement")
	var walked := view._validate_move_preview([source, source + Vector2(0.0, 0.9)], op)
	_check(walked["ok"] and not walked.get("teleported", false), "Walking off a pad previews a legal ground move")
	_teleport_slot(main, "reposition").triggered.emit()
	var focus := Vector2(view.target_focus.x, view.target_focus.z)
	var expected := view.inches_to_world(EXIT)
	_check(view.is_picking_teleport_landing() and focus.distance_to(Vector2(expected.x, expected.z)) < 0.01,
			"The dedicated Reposition button moves the camera to the paired pad")
	_check(main._guide_lbl.text.contains("高亮盘面"), "The HUD explains how to pick a teleport landing")
	_teleport_slot(main, "reposition").triggered.emit()
	_check(view.interaction_mode == "idle" and view.target_focus == old_focus and op["ap_left"] == ap, "Cancel restores the camera with no AP spent")
	_teleport_slot(main, "reposition").triggered.emit()
	var rim_dir := Vector2(-view._cam.global_basis.z.x, -view._cam.global_basis.z.z).normalized()
	var outside := EXIT - rim_dir * (RADIUS + 0.05)
	view._handle_left_click(view._cam.unproject_position(view.inches_to_world(outside, PAD_HEIGHT)), false)
	_check(op["pos"] == source and op["ap_left"] == ap, "Rejected board click preserves operative and AP")
	var landing := EXIT + Vector2(RADIUS - 0.15, 0)
	var preview := _check_path(eng, op, "reposition", landing)
	_check(preview["ok"] and preview["cost"] == 0.0, "Landing near rim is legal and ignores physical distance between pads")
	view.hovered_board_inches = landing
	main._phase_toast.hide()
	await _capture("landing")
	view._handle_left_click(view._cam.unproject_position(view.inches_to_world(landing, PAD_HEIGHT)), false)
	_check((op["pos"] as Vector2).distance_to(landing) < 0.02 and op["ap_left"] == ap - 1, "Board click commits teleport Reposition and spends its AP")
	_check(eng.get_available_actions(op)["dash"]["enabled"] and not main._active_hotbar_slots[KEY_2].disabled,
			"Teleporting Reposition leaves Dash available")
	_check(_teleport_slot(main, "reposition") == null and _teleport_slot(main, "charge") == null,
			"Used Reposition hides both unavailable teleport slots")
	var dash_end := landing + Vector2(0, 0.9)
	var dash_attempt := eng.execute_move(uid, "dash", [op["pos"], dash_end])
	_check(dash_attempt["ok"] and not dash_attempt["teleported"] and op["ap_left"] == ap - 2, "Dash works normally after teleporting Reposition")
	if dash_attempt["ok"]:
		main._refresh_all_ui()
		_check(_teleport_slot(main, "reposition") == null and _teleport_slot(main, "charge") == null
				and _teleport_slot(main, "fall_back") == null, "The buttons disappear after Dashing off the platform")
		main._on_undo_pressed()
	main._on_undo_pressed()
	op = eng.get_op(uid)
	_check(op["pos"] == source and op["ap_left"] == ap and eng.get_available_actions(op)["dash"]["enabled"]
			and not main._active_hotbar_slots[KEY_2].disabled,
			"Undo restores the entry position, AP and Dash availability")
	var objectives: Array = eng.state["map"]["objectives"]
	eng.state["map"]["objectives"] = [{"id": "obj_3", "pos": EXIT}]
	_check(not KTAI._find_best_advance_path(eng, op, "reposition", true).is_empty(), "The AI finds an explicit teleport that advances toward its goal")
	eng.state["map"]["objectives"] = objectives
	enemy = eng.get_op(enemy_uid)
	enemy["pos"] = EXIT
	_check(not _check_path(eng, op, "charge", EXIT)["ok"], "Even a charge cannot overlap a base on the pad")
	enemy["pos"] = EXIT + Vector2(0, -1.9)
	_check(not _check_path(eng, op, "reposition", EXIT)["ok"], "Reposition rejects an enemy control range at the exit")
	_check(_check_path(eng, op, "charge", EXIT)["ok"], "Charge is legal when exit position enters enemy control range")
	_check(not KTAI._find_best_charge_path(eng, op, true).is_empty(), "The AI finds an explicit charge at the far exit")
	view.sync_visual_positions(true)
	main._refresh_all_ui()
	_teleport_slot(main, "charge").triggered.emit()
	_check(view.interaction_mode == "move" and view.target_focus.is_equal_approx(expected + Vector3.UP * 0.35), "Charge also focuses the exit")
	view.hovered_board_inches = EXIT
	await _capture("charge")
	view._handle_left_click(view._cam.unproject_position(view.inches_to_world(EXIT, PAD_HEIGHT)), false)
	_check(op["charged_this_tp"] and op["ap_left"] == ap - 1 and (op["pos"] as Vector2).distance_to(EXIT) < 0.02, "Teleporting charge records normal charge and AP")
	_check(main._active_hotbar_slots[KEY_2].disabled, "The original Charge restriction still applies")
	main._on_undo_pressed()
	op = eng.get_op(uid)
	enemy = eng.get_op(enemy_uid)
	enemy["pos"] = source + Vector2(-1.9, 0.0)
	var blocker: Dictionary = eng.state["operatives"][7]
	var old_blocker_pos: Vector2 = blocker["pos"]
	blocker["pos"] = EXIT + Vector2(0.0, -1.9)
	_check(not _check_path(eng, op, "fall_back", EXIT)["ok"], "Teleport Fall Back cannot land in enemy control range")
	view.sync_visual_positions(true)
	main._refresh_all_ui()
	_check(_matches_normal_slot(main, "fall_back", KEY_4) and _teleport_slot(main, "reposition") == null,
			"Engagement shows Teleport Fall Back after ordinary Fall Back and hides Teleport Reposition")
	_teleport_slot(main, "fall_back").triggered.emit()
	view._handle_left_click(view._cam.unproject_position(view.inches_to_world(EXIT, PAD_HEIGHT)), false)
	_check(op["ap_left"] == ap and op["pos"] == source, "An illegal Fall Back click neither moves nor spends AP")
	blocker["pos"] = old_blocker_pos
	view.hovered_board_inches = EXIT
	await _capture("fall-back")
	view._handle_left_click(view._cam.unproject_position(view.inches_to_world(EXIT, PAD_HEIGHT)), false)
	_check(op["actions_taken"].has("fall_back") and op["ap_left"] == ap - 2
			and (op["pos"] as Vector2).distance_to(EXIT) < 0.02, "Teleport Fall Back leaves engagement and spends its normal 2 AP")
	print("Tomb World teleport: %d failed" % failures)
	quit(1 if failures else 0)


func _check_path(eng: KTEngine, op: Dictionary, action: String, landing: Vector2, use_teleport := true) -> Dictionary:
	return KTGeometry.validate_move_path([op["pos"], landing], op, action, eng.get_effective_move_inches(op, action),
			eng.state, false, use_teleport)


func _teleport_slot(main: MainGame, action: String) -> KTWidgets.SkillSlot:
	return main._skill_bar_hb.find_child("teleport_" + action, true, false) as KTWidgets.SkillSlot


func _matches_normal_slot(main: MainGame, action: String, key: Key) -> bool:
	var teleport := _teleport_slot(main, action)
	var normal: KTWidgets.SkillSlot = main._active_hotbar_slots[key]
	return (teleport != null and not teleport.disabled and teleport.get_index() == normal.get_index() + 1
			and teleport.icon_id == normal.icon_id and teleport.accent_col == normal.accent_col
			and teleport.ap_cost == normal.ap_cost)


func _capture(stage: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			await create_timer(1.55).timeout
			await RenderingServer.frame_post_draw
			var path := arg.trim_prefix("--capture-dir=").path_join("tomb-teleport-" + stage + ".png")
			_check(root.get_texture().get_image().save_png(path) == OK, "Saved " + stage + " screenshot")
			return


func _check(ok: bool, message: String) -> void:
	if ok:
		print("PASS: " + message)
	else:
		failures += 1
		printerr("FAIL: " + message)
