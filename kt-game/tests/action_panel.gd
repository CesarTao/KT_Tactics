extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1600, 960)
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	var engine := main.engine
	main._title_overlay.hide()
	engine.start_match("hotseat", "A", "sharpshooter", "dueller", "tomb_world_01",
		{"A": "IMP-DW", "B": "IMP-KAS"})
	engine.auto_deploy_all()
	engine.state["phase"] = "FIREFIGHT"
	engine.state["tp"] = 2
	engine.state["turn_side"] = "A"
	var op: Dictionary = engine.state["operatives"][0]
	for actor: Dictionary in engine.state["operatives"]:
		if actor != op:
			actor["deployed"] = false
	op["pos"] = engine.state["map"]["teleport_pads"]["south_pad"]["pos"]
	op["wounds_cur"] = int(op["wounds_max"]) - 2
	var side: Dictionary = engine.state["sides"]["A"]
	side["equipment"] = ["dw_rule_4", "dw_rule_5"]
	side["grenades"] = {"smoke": 1, "stun": 1}
	side["tac_op"] = "plant_banner"
	engine._eq_marks().append({"kind": "retrieval", "side": "A", "pos": op["pos"]})
	engine.activate_operative(op["uid"], "engage")
	main._refresh_all_ui()
	await process_frame

	var dock := main._skill_bar_panel
	var movement := dock.find_child("MovementActions", true, false)
	var combat := dock.find_child("CombatActions", true, false)
	var mission := dock.find_child("MissionActions", true, false)
	var other := dock.find_child("OtherActions", true, false)
	_check(_has_slots(movement, ["reposition", "dash", "charge", "fall_back", "barricade_move"]),
		"The movement group contains all five standard movement actions")
	_check(_has_slots(combat, ["shoot", "fight", "guard", "eq_smoke", "eq_stun"]),
		"Shoot, Fight, Guard and both utility grenades are in the combat group")
	_check(_has_slots(mission, ["secure", "operate_hatch", "breach", "tac_plant_banner"]),
		"Secure, hatch operation, breaching and planting the flag are in the mission group")
	_check(_has_slots(other, ["dw_servo", "dw_cuff", "tac_pickup", "end"]),
		"Faction equipment and marker pickup are in the other group")
	side["tac_op"] = "plant_devices"
	main._refresh_all_ui()
	_check(_has_slots(other, ["tac_plant_device"]), "Placing a mission marker is in the other group")
	var portrait := dock.find_child("ActionPortrait", true, false) as TextureRect
	_check(portrait != null and portrait.texture != null and portrait.texture == main._hero_portrait.texture,
		"The action dock uses the same operative headshot as the status panel")
	_check(main._skill_bar_panel.is_ancestor_of(main._hero_order_btn) and main._action_ap.ap_cur == op["ap_left"],
		"The stance switch and remaining AP are shown at the bottom portrait")
	_check(main._hero_name_lbl.get_parent() == main._hero_activation_status.get_parent()
		and main._hero_activation_status.text == "激活中", "The operative name and active indicator share the headline")
	var markers := main._hero_panel.find_child("OperativeMarkers", true, false) as Label
	var effects := main._hero_panel.find_child("OperativeEffects", true, false) as Label
	var details := main._hero_panel.find_child("OperativeDetails", true, false) as Button
	_check(markers != null and effects != null and not markers.visible and not effects.visible,
		"An operative without a marker or effect hides both optional rows")
	_check(details != null and not details.disabled and details.get_index() < main._hero_card_btn.get_index(),
		"The detail button precedes the original card button")
	main._hero_card_btn.pressed.emit()
	_check(main._card_lightbox.is_visible_in_tree(), "The original card button opens the operative data card")
	main._card_lightbox.hide()
	op["carried"] = [{"item": "retrieval", "team": "A"}]
	op["wounds_cur"] = 4
	op["apl_mod"] = 1
	op["guard_active"] = true
	op["hoa_drug"] = "painbringer"
	side["hoa_omen_target"] = op["uid"]
	var scanner: Dictionary = engine.state["operatives"].filter(func(actor): return actor["side"] == "B")[0]
	scanner["pos"] = op["pos"] + Vector2(3, 0)
	scanner["deployed"] = true
	scanner["kas_scan"] = true
	main._refresh_all_ui()
	_check(main._hero_stat_lbl.text == "APL %d   移动 %s″   豁免 %d+   耐伤 %d" % [
		op["apl_base"], str(op["move_base"]).trim_suffix(".0"), op["save"], op["wounds_max"]], "The detail card reports the four base attributes")
	_check(markers != null and markers.visible and markers.text.contains("回收标记") and effects != null
		and effects.visible and effects.text.split(" · ").has("受创") and effects.text.split(" · ").has("戒备"),
		"The detail card lists carried markers and live effects when present")
	_check(not effects.text.contains("状态") and effects.text.contains("痛苦使者") and effects.text.contains("预示")
		and effects.text.contains("受到扫描") and effects.text.contains("+1 APL") and effects.has_theme_font_override("font"),
		"Active effects have their own typography and show the drug, omen, scan and signed APL directly")
	_check_operative_details(main, details, op)
	var enemy_position: Vector2 = scanner["pos"]
	main._killzone.clear_interaction()
	main._killzone.sync_visual_positions(true)
	var pick_point := main._killzone.inches_to_world(enemy_position, main._killzone.elevation_at_inches(enemy_position)) + Vector3.UP * 0.95
	main._killzone._handle_left_click(main._killzone._cam.unproject_position(pick_point), false)
	var enemy_panel := main.get_node_or_null("EnemyOperativeStatus") as Control
	_check(enemy_panel != null and enemy_panel.visible and _label_texts(enemy_panel).has(scanner["name"])
		and not dock.visible and not main._weapon_strip.visible and engine.state["active_op_uid"] == op["uid"],
		"Left-clicking the enemy shows a read-only bottom card and preserves the active ally")
	if enemy_panel != null and enemy_panel.visible:
		var enemy_details := enemy_panel.find_child("EnemyOperativeDetails", true, false) as Button
		enemy_details.pressed.emit()
		_check(main._operative_details.visible and _label_texts(main._operative_details).has(scanner["name"])
			and _label_texts(main._operative_details).has(scanner["weapons"][0]["name"]),
			"The enemy bottom card opens the shared details for the inspected operative")
		main._close_operative_details()
		var escape := InputEventKey.new()
		escape.keycode = KEY_ESCAPE
		escape.pressed = true
		main._unhandled_input(escape)
		_check(not enemy_panel.visible and dock.visible, "Closing the inspection restores the active ally's action dock")
	op.erase("carried")
	op["wounds_cur"] = int(op["wounds_max"]) - 2
	op["apl_mod"] = 0
	op["guard_active"] = false
	op.erase("hoa_drug")
	side.erase("hoa_omen_target")
	scanner["deployed"] = false
	scanner.erase("kas_scan")
	main._refresh_all_ui()
	_check(dock.get_global_rect().size.x > main.get_viewport_rect().size.x * 0.85 and dock.get_global_rect().end.x <= main.get_viewport_rect().end.x,
		"The dock fills the bottom width without clipping action groups at the viewport edge")
	if _has_slots(movement, ["reposition", "teleport_reposition"]):
		_check(movement.get_node("teleport_reposition").get_index() == movement.get_node("reposition").get_index() + 1,
			"Teleport Reposition follows the corresponding normal action")
	else:
		_check(false, "Teleport Reposition follows the corresponding normal action")
	main._active_hotbar_slots[KEY_5].triggered.emit()
	await process_frame
	_check(main._weapon_strip.visible and main._weapon_strip.get_global_rect().end.y <= dock.get_global_rect().position.y,
		"The original shooting shortcut opens the weapon tray above the expanded action dock")
	main._end_human_activation()
	_check(not main._hero_panel.visible and main.get_node("FriendlyRoster").visible,
		"Ending the activation returns to the operative roster")
	main._medallions_by_uid[op["uid"]].card_requested.emit()
	_check(main._operative_details.visible and not main._card_lightbox.visible
		and _label_texts(main._operative_details).has(op["name"]) and _label_texts(main._operative_details).has(op["weapons"][0]["name"]),
		"The upper-left roster details open the same panel without requiring activation")
	print("Action panel: %d failed" % failures)
	quit(1 if failures else 0)


func _has_slots(group: Node, names: Array) -> bool:
	return group != null and names.all(func(id): return group.has_node(id))


func _check_operative_details(main: MainGame, opener: Button, op: Dictionary) -> void:
	opener.pressed.emit()
	var panel := main.get_node_or_null("OperativeDetailsPanel") as Control
	_check(panel != null and panel.is_visible_in_tree() and not main._card_lightbox.visible,
		"The detail button opens a separate panel")
	if panel == null:
		return
	var labels := _label_texts(panel)
	_check(labels.has(op["name"]) and labels.has(main._hero_stat_lbl.text)
		and labels.has(main._hero_hp_lbl.text) and labels.has(main._hero_carried_lbl.text)
		and labels.has(main._hero_effects_lbl.text), "The panel repeats the active operative's live overview and base stats")
	var effects := panel.find_child("OperativeEffects", true, false) as Label
	_check(effects != null and effects.has_theme_font_override("font"), "The detailed effects text has the same distinct typography")
	var weapons := _label_texts(panel.find_child("OperativeWeapons", true, false))
	for weapon: Dictionary in op["weapons"]:
		_check(weapons.has(weapon["name"]) and weapons.has("攻击骰 %d　命中 %d+　普通伤害 %d　关键伤害 %d"
			% [weapon["attacks"], weapon["hit"], weapon["normal_dmg"], weapon["crit_dmg"]]),
			"The equipped weapon profile is listed for " + weapon["name"])
		if not weapon["keywords"].is_empty():
			_check(weapons.has(" · ".join(weapon["keywords"])), "The weapon's keywords are shown")
	var abilities := _label_texts(panel.find_child("OperativeAbilities", true, false))
	for ability: Dictionary in op["abilities"]:
		_check(abilities.has(ability["name"]) and abilities.has(ability["text"]),
			"The operative's ability is shown with its full description: " + ability["name"])
	var key := InputEventKey.new()
	key.keycode = KEY_SPACE
	key.pressed = true
	main._unhandled_input(key)
	_check(main.engine.state["active_op_uid"] == op["uid"], "Reading the panel blocks battle hotkeys")
	key.keycode = KEY_ESCAPE
	main._unhandled_input(key)
	_check(not panel.visible and main.engine.state["active_op_uid"] == op["uid"],
		"Escape closes the panel and returns to the same activation")


func _label_texts(parent: Node) -> Array:
	if parent == null:
		return []
	return parent.find_children("*", "Label", true, false).map(func(label): return label.text)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
