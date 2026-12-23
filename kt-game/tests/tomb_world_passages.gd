extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_crossing_cost()
	_test_door_rules()
	var eng := KTEngine.new(1024)
	eng.start_match("hotseat", "A", "sharpshooter", "dueller", "tomb_world_01")
	eng.auto_deploy_all()
	var op: Dictionary = eng.state["operatives"][0]
	var uid := str(op["uid"])
	eng.state["phase"] = "FIREFIGHT"
	eng.state["turn_side"] = op["side"]
	eng.activate_operative(uid, "engage")
	var actions := eng.get_available_actions(op)
	_check(actions.has("operate_hatch") and actions.has("breach"), "Tomb World offers both terrain actions")
	if eng.has_method("execute_terrain_action") and actions.has("operate_hatch") and actions.has("breach"):
		_test_engine(eng, uid)
	else:
		_check(false, "Engine exposes terrain-action execution")
	_test_breaching_charge()
	await _test_ui()
	print("Tomb World passages: %d failed" % failures)
	quit(1 if failures else 0)


func _test_crossing_cost() -> void:
	var rect := Rect2(4.0, 4.75, 2.0, 0.5)
	var other := Rect2(4.0, 7.0, 2.0, 0.5) # Leave room for the full base after crossing.
	var map := {"width": 12.0, "height": 12.0, "terrains": [], "open_passages": [
		{"rect": rect, "wall_ids": [], "axis": 1}, {"rect": other, "wall_ids": [], "axis": 1},
	]}
	var state := {"map": map, "operatives": []}
	var op := {"uid": "a", "side": "A", "pos": Vector2(5.0, 4.0), "base_radius": 0.6}
	var crossing: Array[Vector2] = [Vector2(5.0, 4.0), Vector2(5.0, 6.0)]
	var dash := KTGeometry.validate_move_path(crossing, op, "dash", 3.0, state)
	_check(dash["ok"] and dash["cost"] == 3.0 and dash.get("passage_cost", 0) == 1, "Dash spends 1 extra inch through an opening")
	_check(not KTGeometry.validate_move_path(crossing, op, "dash", 2.0, state)["ok"], "Crossing counts toward the maximum distance")
	var split: Array[Vector2] = [crossing[0], Vector2(5.0, 5.0), crossing[1]]
	_check(KTGeometry.validate_move_path(split, op, "reposition", 6.0, state)["cost"] == 3.0, "A waypoint inside a passage keeps one charge")
	var touch: Array[Vector2] = [crossing[0], Vector2(5.0, 5.0), crossing[0]]
	_check(KTGeometry.validate_move_path(touch, op, "reposition", 6.0, state).get("passage_cost", -1) == 0, "Touching the middle then retreating adds no distance")
	var twice: Array[Vector2] = [crossing[0], crossing[1], crossing[0]]
	_check(KTGeometry.validate_move_path(twice, op, "reposition", 6.0, state)["cost"] == 6.0, "Returning through the same passage charges a second inch")
	_check(not KTGeometry.is_valid_stand_pos(Vector2(5,7.75),0.6,"a",state).ok,"A final base cannot straddle a threshold")
	_check(KTGeometry.is_valid_stand_pos(Vector2(5,7.85),0.6,"a",state).ok,"Base edge may touch the threshold for a hatch fight")
	var two: Array[Vector2] = [crossing[0], Vector2(5.0, 8.0)]
	_check(KTGeometry.validate_move_path(two, op, "reposition", 6.0, state)["cost"] == 6.0, "Crossing two openings adds two inches")
	var bypass: Array[Vector2] = [Vector2(3.8, 4.0), Vector2(3.8, 6.0)]
	_check(KTGeometry.validate_move_path(bypass, op, "reposition", 2.0, state)["cost"] == 2.0, "A near miss incurs no passage cost")
	var enemy := {"uid": "b", "side": "B", "pos": Vector2(5.0, 7.25), "base_radius": 0.6, "incapacitated": false, "name": "Enemy"}
	state["operatives"] = [enemy]
	var charge := KTGeometry.validate_move_path(crossing, op, "charge", 3.0, state)
	var reverse: Array[Vector2] = [crossing[1], crossing[0]]
	var retreat := KTGeometry.validate_move_path(reverse, op, "fall_back", 3.0, state)
	_check(charge["ok"] and charge["cost"] == 3.0, "Charge includes the crossing cost")
	_check(retreat["ok"] and retreat["cost"] == 3.0, "Fall Back includes the crossing cost")


func _test_engine(eng: KTEngine, uid: String) -> void:
	var op := eng.get_op(uid)
	var initial_ap := int(op["ap_left"])
	var hatch_a := Vector2(9.5, 10.0)
	var hatch_b := Vector2(9.5, 14.0)
	var gap_center := Vector2(9.5, 11.93)
	op["pos"] = Vector2(9.5, 9.0)
	_check(not eng.call("execute_terrain_action", uid, "operate_hatch")["ok"] and op["ap_left"] == initial_ap, "Out-of-range hatch spends no AP")
	op["pos"] = hatch_a
	_check(not _visible(eng, hatch_a, hatch_b), "Closed hatch blocks sight")
	_check(eng.call("execute_terrain_action", uid, "operate_hatch")["ok"] and op["ap_left"] == initial_ap - 1, "Operating the nearby hatch opens it for 1 AP")
	_check(_visible(eng, hatch_a, hatch_b), "Opening updates live sight")
	op["pos"] = gap_center
	_check(not eng.call("execute_terrain_action", uid, "operate_hatch")["ok"] and op["ap_left"] == initial_ap - 1, "A base in the opening prevents closing without spending AP")
	op["pos"] = hatch_a
	_check(eng.call("execute_terrain_action", uid, "operate_hatch")["ok"] and op["ap_left"] == initial_ap - 2, "The same action closes an unoccupied hatch")
	_check(not _visible(eng, hatch_a, hatch_b), "Closing restores live obstruction")
	eng.pop_undo()
	op = eng.get_op(uid)
	_check(_visible(eng, hatch_a, hatch_b) and op["ap_left"] == initial_ap - 1, "Undo restores an open hatch and its AP")
	var breach_a := Vector2(18.18, 10.0)
	var breach_b := Vector2(18.18, 14.0)
	op["pos"] = breach_a
	op["ap_left"] = 1
	_check(not eng.call("execute_terrain_action", uid, "breach")["ok"], "Breach requires 2 AP")
	op["ap_left"] = 3
	_check(eng.call("execute_terrain_action", uid, "breach")["ok"] and op["ap_left"] == 1, "Breach opens the nearby wall for 2 AP")
	_check(_visible(eng, breach_a, breach_b), "Breach updates live sight")
	var crossed := KTGeometry.validate_move_path([breach_a, breach_b], op, "reposition", 6.0, eng.state)
	_check(crossed["ok"] and crossed["cost"] == 5.0 and crossed["passage_cost"] == 1, "A real breached wall adds 1 inch to its crossing")
	_check(not eng.call("execute_terrain_action", uid, "operate_hatch")["ok"], "Hatch operation cannot restore a breached wall")
	op["ap_left"] = 3
	_check(not eng.call("execute_terrain_action", uid, "breach")["ok"], "An already breached wall cannot be breached again")
	eng.pop_undo()
	_check(not _visible(eng, breach_a, breach_b) and eng.get_op(uid)["ap_left"] == 3, "Undo restores the intact wall and 2 AP")


func _visible(eng: KTEngine, a: Vector2, b: Vector2) -> bool:
	return KTGeometry.has_visibility(a, 0.6, 0.0, b, 0.6, 0.0, eng.state["map"]["terrains"])


func _test_breaching_charge() -> void:
	var eng := KTEngine.new(1024)
	eng.start_match("hotseat", "A", "sharpshooter", "dueller", "tomb_world_01_tts")
	eng.choose_drop_zone(false)
	for _selection in range(2):
		var side := eng.setup_side()
		eng.confirm_roster(side, eng.default_roster(side))
	eng.confirm_roster_reveal()
	for _selection in range(2):
		var side := eng.setup_side()
		eng.confirm_equipment(side, ["UNI-EQ-breachingcharge"] if side == "A" else [])
	eng.auto_deploy_all()
	var op: Dictionary = eng.state["operatives"][0]
	var opponent: Dictionary = eng.state["operatives"].filter(func(candidate): return candidate["side"] == "B")[0]
	_check(not eng.get_available_actions(opponent).has("breach_charge"), "The other side cannot use the equipped side's charge")
	var uid: String = op["uid"]
	eng.state["phase"] = "FIREFIGHT"
	eng.state["turn_side"] = "A"
	eng.activate_operative(uid, "engage")
	_check(not eng.execute_terrain_action(uid, "breach_charge")["ok"], "A failed out-of-range attempt leaves the charge available")
	op["pos"] = Vector2(14.65, 10.04)
	op["ap_left"] = 2
	var actions := eng.get_available_actions(op)
	var charge: Dictionary = actions.get("breach_charge", {})
	_check(actions["breach"]["cost"] == 2 and charge.get("enabled", false) and charge.get("cost", 0) == 1,
		"Selecting the equipment offers separate regular and reduced-cost breach actions")
	if charge.is_empty():
		return
	_check(eng.execute_terrain_action(uid, "breach")["ok"] and eng.get_available_actions(op).has("breach_charge"),
		"Regular breach does not spend the charge")
	eng.pop_undo()
	op = eng.get_op(uid)
	op["ap_left"] = 1
	_check(not eng.get_available_actions(op)["breach"]["enabled"] and eng.get_available_actions(op)["breach_charge"]["enabled"],
		"A single AP permits only the reduced-cost breach")
	_check(eng.execute_terrain_action(uid, "breach_charge")["ok"] and op["ap_left"] == 0 and op["actions_taken"].has("breach"),
		"The charge spends one AP and uses the normal breach action")
	_check(not eng.get_available_actions(op).has("breach_charge"), "The side spends its one charge")
	_check(eng.pop_undo(), "The charged breach can be undone")
	op = eng.get_op(uid)
	_check(op["ap_left"] == 1 and not eng.state["map"]["passage_features"]["breach_1f820e"]["open"]
		and eng.get_available_actions(op)["breach_charge"]["enabled"],
		"Undo restores the wall, one AP and availability of the charge")
	eng.execute_terrain_action(uid, "breach_charge")
	eng.state["tp"] = 2
	eng.state["phase"] = "INITIATIVE"
	eng.auto_initiative()
	_check(not eng.get_available_actions(op).has("breach_charge"), "The next turning point does not replenish a spent charge")


func _test_ui() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	main._sel_mode = "hotseat"
	main._sel_map_id = "tomb_world_01"
	main._title_overlay.hide()
	main._start_new_battle()
	var eng := main.engine
	eng.auto_deploy_all()
	var op: Dictionary = eng.state["operatives"][0]
	var enemy: Dictionary = eng.state["operatives"][6]
	var uid := str(op["uid"])
	var enemy_uid := str(enemy["uid"])
	op["pos"] = Vector2(9.5, 10.0)
	enemy["pos"] = Vector2(9.5, 16.8)
	enemy["order"] = "engage"
	eng.state["phase"] = "FIREFIGHT"
	eng.state["turn_side"] = op["side"]
	eng.activate_operative(uid, "engage")
	var ap := int(op["ap_left"])
	var view := main._killzone
	view.sync_visual_positions(true)
	main._refresh_all_ui()
	var hatch := main._skill_bar_hb.find_child("operate_hatch", true, false) as KTWidgets.SkillSlot
	if hatch == null:
		_check(false, "Action bar offers the hatch control")
		return
	_check(not hatch.disabled and hatch.ap_cost == 1, "Action bar offers Operation for 1 AP")
	var weapon: Dictionary = eng.get_usable_ranged_weapons(op)[0]
	view.start_shoot_mode(uid, weapon)
	_check(not view.cached_shot_evals[enemy_uid]["valid"], "Closed hatch makes the target invalid")
	hatch.triggered.emit()
	_check(view.cached_shot_evals.is_empty() and view.interaction_mode == "idle", "Opening clears the old targeting preview")
	_check(view._static_map_root.has_node("Open_west_hatch") and not view._static_map_root.has_node("west_hatch"), "Opening replaces the rendered hatch with a threshold")
	view.start_shoot_mode(uid, weapon)
	var clear_shot: Dictionary = view.cached_shot_evals[enemy_uid]
	_check(clear_shot["valid"], "The previously blocked target can now be selected")
	eng.execute_terrain_action(uid, "operate_hatch")
	main._on_board_shoot_target_clicked(enemy_uid, clear_shot)
	_check(not main._dice_modal.visible and eng.get_op(uid)["ap_left"] == ap - 2, "A stale cached target cannot shoot through a re-closed hatch")
	main._on_undo_pressed()
	_check(view._static_map_root.has_node("Open_west_hatch") and eng.get_op(uid)["ap_left"] == ap - 1, "Z restores the open hatch and its AP")
	view.start_move_mode(uid, "reposition")
	var snap := view._door_landing(Vector2(9.55,11.3),eng.get_op(uid),true)
	_check(is_equal_approx(snap.distance_to(Vector2(9.5,11.93)),float(eng.get_op(uid)["base_radius"])), "Door assist aligns the base edge to the opening center")
	_check(view._passage_outline(Rect2(8.4,11.48,2.2,0.9),2.0).size()==36,"Range follows four rounded passage corners")
	var end := Vector2(9.5, 14.0)
	var route: Array[Vector2] = [Vector2(9.5, 10.0), end]
	var preview := view._validate_move_preview(route, eng.get_op(uid))
	_check(preview["ok"] and preview["cost"] == 5.0 and preview["passage_cost"] == 1, "Main-board preview charges 5 inches including the hatch")
	view.hovered_board_inches = end
	main._phase_toast.hide()
	await _capture("open")
	view._handle_left_click(view._cam.unproject_position(view.inches_to_world(end)), false)
	_check(eng.get_op(uid)["pos"].distance_to(end) < 0.02 and eng.get_op(uid)["moved_distance_activation"] == 5.0, "Committed mouse move spends the same 5 inches")
	main._on_undo_pressed()
	_test_barricade_move(main, route)
	op = eng.get_op(uid)
	op["pos"] = Vector2(18.18, 10.0)
	op["ap_left"] = 3
	view.sync_visual_positions(true)
	main._refresh_all_ui()
	var breach := main._skill_bar_hb.find_child("breach", true, false) as KTWidgets.SkillSlot
	_check(not breach.disabled and breach.ap_cost == 2, "Action bar offers Breach for 2 AP")
	breach.triggered.emit()
	_check(view._static_map_root.has_node("Open_east_breach") and not view._static_map_root.has_node("east_breach"), "Breach exposes the rendered passage")
	_check(eng.get_op(uid)["ap_left"] == 1, "Breach button spends exactly 2 AP")
	await _capture("breached")
	op = eng.get_op(uid)
	enemy = eng.get_op(enemy_uid)
	op["order"] = "conceal"
	op["pos"] = Vector2(18.18,11.93-float(op["base_radius"]))
	enemy["pos"] = Vector2(18.18,13.43+float(enemy["base_radius"]))
	view.sync_visual_positions(true)
	main._refresh_all_ui()
	var duel := main._skill_bar_hb.find_child("fight",true,false) as KTWidgets.SkillSlot
	_check(duel != null and not duel.disabled,"Concealed operative gets a door fight on the combat bar")
	if duel != null and not duel.disabled:
		duel.triggered.emit()
		_check(main._dice_modal.visible and op["ap_left"]==0 and eng.state.has("hatch_duel"),"Door fight enters melee resolution with mutual control")
		main._on_undo_pressed()
		_check(not eng.state.has("hatch_duel"),"Undo clears temporary duel control")
	main._on_undo_pressed()
	_check(view._static_map_root.has_node("east_breach") and eng.get_op(uid)["ap_left"] == 3, "Z restores the intact breach wall and 2 AP in the UI")
	eng.state["sides"]["A"]["equipment"] = ["UNI-EQ-breachingcharge"]
	eng.get_op(uid)["ap_left"] = 1
	main._refresh_all_ui()
	var charge := main._skill_bar_hb.find_child("breach_charge", true, false) as KTWidgets.SkillSlot
	_check(charge != null and not charge.disabled and charge.ap_cost == 1, "The task action bar offers a 1 AP charge button")
	if charge != null:
		charge.triggered.emit()
		_check(eng.get_op(uid)["ap_left"] == 0 and view._static_map_root.has_node("Open_east_breach"),
			"The charge button spends one AP and replaces the rendered wall")
		main._on_undo_pressed()
		_check(eng.get_op(uid)["ap_left"] == 1 and view._static_map_root.has_node("east_breach"),
			"Z restores the charged wall and its AP in the UI")


func _test_barricade_move(main: MainGame, route: Array[Vector2]) -> void:
	var eng := main.engine
	var uid := str(eng.state["active_op_uid"])
	var op := eng.get_op(uid)
	var terrains: Array = eng.state["map"]["terrains"]
	var barricade := {"id": "test_portable", "kind": "heavy_low", "rect": Rect2(8.6, 8.9, 1.8, 0.25), "portable": true}
	terrains.append(barricade)
	var x := route[0].x
	var short_route: Array[Vector2] = [route[0], Vector2(x, 13.0)]
	main._killzone.start_move_mode(uid, "barricade_move")
	var preview := main._killzone._validate_move_preview(short_route, op)
	_check(preview["ok"] and preview["cost"] == 4.0, "Portable barricade preview treats the surcharge as distance")
	var moved := eng.execute_move(uid, "barricade_move", short_route)
	_check(moved["ok"] and op["moved_distance_activation"] == 4.0, "Portable barricade movement includes the same surcharge")
	if moved["ok"]:
		main._on_undo_pressed()
	var live_terrains: Array = eng.state["map"]["terrains"]
	live_terrains.erase(barricade)


func _capture(stage: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			await process_frame
			await RenderingServer.frame_post_draw
			var path := arg.trim_prefix("--capture-dir=").path_join("tomb-passages-" + stage + ".png")
			_check(root.get_texture().get_image().save_png(path) == OK, "Saved " + stage + " screenshot")
			return


func _check(ok: bool, message: String) -> void:
	if ok:
		print("PASS: " + message)
	else:
		failures += 1
		printerr("FAIL: " + message)

func _test_door_rules() -> void:
	var eng := KTEngine.new(1024)
	eng.start_match("hotseat","A","sharpshooter","dueller","tomb_world_01",{"A":"IMP-DW","B":"IMP-KAS"})
	eng.auto_deploy_all()
	var op: Dictionary = eng.state["operatives"][0]
	var uid: String = op["uid"]
	var enemy: Dictionary = eng.state["operatives"][-1]
	for unit in eng.state["operatives"]:
		unit["deployed"] = unit == op or unit == enemy
	eng.state.merge({"phase":"FIREFIGHT","turn_side":"A","tp":2},true)
	eng.activate_operative(uid,"engage")
	op["pos"] = Vector2(18.18,10.3)
	op["ap_left"] = 3
	var w: Dictionary = op["weapons"][0].duplicate(true)
	w["rules"] = {"piercing_crits":2}
	op["weapons"] = [w]
	var actions := eng.get_available_actions(op)
	_check(actions.get("breach_fast",{}).get("enabled",false) and actions["breach"]["cost"] == 2,"Critical piercing 2 offers optional fast breach")
	w["rules"] = {"piercing":2,"blast":2}
	_check(not eng.execute_terrain_action(uid,"breach_fast")["ok"],"Blast cannot give weapon discount")
	w["rules"] = {"piercing":2}
	op["shoot_count"] = 1
	_check(not eng.execute_terrain_action(uid,"breach_fast")["ok"],"Earlier shooting blocks fast breach")
	op["shoot_count"] = 0
	op["actions_taken"] = ["charge"]
	_check(not eng.execute_terrain_action(uid,"breach_fast")["ok"],"Earlier charge blocks fast breach")
	op["actions_taken"] = []
	_check(eng.execute_terrain_action(uid,"breach_fast")["ok"] and op["ap_left"] == 2,"Piercing 2 opens a breach for one AP")
	actions = eng.get_available_actions(op)
	_check(not actions["shoot"]["enabled"] and not actions["charge"]["enabled"] and not actions["guard"]["enabled"],"Fast breach locks charge, shooting and Guard")
	eng.pop_undo()
	op = eng.get_op(uid)
	enemy = eng.state["operatives"][-1]
	op["weapons"] = op["weapons"].filter(func(weapon): return weapon["kind"]=="melee")
	eng.state["sides"]["A"]["equipment"] = ["dw_rule_4"]
	_check(eng.execute_unique_action(uid,"dw_servo")["ok"] and eng.execute_terrain_action(uid,"breach_fast")["ok"] and op["ap_left"]==2 and not eng._servo_available(op),"Armed servo spends its use and one AP")
	op["order"] = "conceal"
	KTEngine._set_passage_open(eng.state["map"],"west_hatch",true)
	for x: float in [9.5,18.18]:
		var center := Vector2(x,11.93)
		op["pos"] = center-Vector2.DOWN*float(op["base_radius"])
		enemy["pos"] = center+Vector2.DOWN*(float(enemy["base_radius"])+2.0)
		var fight: Dictionary = eng.get_available_actions(op)["fight"]
		_check(fight["enabled"] and fight["hatch"] and enemy in eng.fight_targets(op),"Concealed hatch fight at exactly two inches, x=%s" % x)
		enemy["pos"].y += 0.02
		_check(eng.fight_targets(op).is_empty(),"Beyond two inches is illegal")
		enemy["pos"].y -= 0.2
		op["pos"].y -= 0.02
		_check(eng.fight_targets(op).is_empty(),"Base must touch door center")
		op["pos"].y += 0.02
	_check(eng.commit_melee_action_cost(op) and op["ap_left"]==1 and op["fight_count"]==1,"Door fight spends one AP and shares fight cap")
