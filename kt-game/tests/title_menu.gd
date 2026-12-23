extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	var ai := _button(main, "PlayAI")
	var hotseat := _button(main, "PlayHotseat")
	_check(_button(main, "RandomMap") == null, "The home menu has no random map entry")
	if ai == null or hotseat == null:
		_check(false, "The title has dedicated AI and hotseat entries")
		quit(1)
		return
	_check(ai.focus_mode == Control.FOCUS_ALL, "The home menu supports keyboard navigation")
	var title := main.find_child("HomeTitle", true, false) as TextureRect
	_check(title != null and title.get_global_rect().end.y <= ai.get_global_rect().position.y - 28.0,
			"The raised title has breathing room above the first action")
	_check(not ai.get_theme_stylebox("normal") is StyleBoxFlat
			and ai.get_theme_stylebox("normal").content_margin_top < ai.get_theme_stylebox("pressed").content_margin_top,
			"The home armor button has a distinct pressed treatment")
	await _capture("home")
	ai.grab_focus()
	await _capture("home-focus")
	ai.release_focus()
	var teams_before := main._sel_teams.duplicate()
	_button(main, "BrowseTeams").pressed.emit()
	await process_frame
	await process_frame
	var browser := main.find_child("TeamBrowser", true, false) as Control
	_check(browser.is_visible_in_tree() and browser.find_child("StartMatch",true,false)==null, "Browse opens the read-only tablet")
	for team_id in KTData.PLAYABLE_TEAM_IDS:
		var entry := browser.find_child("Team_Browse_"+team_id,true,false)
		_check(entry != null and entry.find_child("Operative_*",true,false)!=null and entry.find_child("Rule_*",true,false)!=null, "Browse cards "+team_id)
		var data := KTData.get_team(team_id)
		_check(entry.find_children("Operative_*","Button",true,false).size()==data.operatives.size() and data.operatives.all(func(op):
			return entry.find_child("Operative_"+op.id,true,false)!=null), "All operative variants "+team_id)
		_check(data.rule_entries.all(func(item):
			return entry.find_child("Rule_"+item.id,true,false)!=null), "All rule categories "+team_id)
	var first_row := browser.find_child("Team_Browse_IMP-AOD",true,false)
	var portrait := first_row.find_child("Operative_*",true,false) as Button
	_click_at(portrait.get_global_rect().get_center(),true)
	_check(main._card_lightbox.visible and main._card_lightbox._card_tex_rect.texture!=null,"Browse opens operative cards")
	main._card_lightbox.hide()
	var rule := first_row.find_child("Rule_*",true,false) as Button
	_click_at(rule.get_global_rect().get_center(),true)
	_check(main._card_lightbox.visible and not main._card_lightbox._body_lbl.text.is_empty(),"Browse opens rule details")
	main._card_lightbox.hide()
	var team_filter := browser.find_child("TeamFilter",true,false) as OptionButton
	team_filter.item_selected.emit(KTData.PLAYABLE_TEAM_IDS.find("IMP-KAS")+1)
	await process_frame
	await process_frame
	var kas := browser.find_child("Team_Browse_IMP-KAS",true,false) as Control
	_check(kas.is_visible_in_tree() and not first_row.is_visible_in_tree(),"Filter selects a single team")
	var last_op := kas.find_child("Operative_kas_vox",true,false) as Button
	_check(last_op!=null,"Variant catalog contains Vox-trooper")
	if last_op!=null:
		_click_at(last_op.get_global_rect().get_center(),true)
		_check(main._card_lightbox.visible and "通讯兵" in main._card_lightbox._title_lbl.text,"Open a non-core operative")
		main._card_lightbox.hide()
	var faction := kas.find_child("Rule_kas_skills",true,false) as Button
	_click_at(faction.get_global_rect().get_center(),true)
	_check(main._card_lightbox.visible and "熟练技巧" in main._card_lightbox._title_lbl.text,"Open a faction rule")
	main._card_lightbox.hide()
	team_filter.item_selected.emit(0)
	await process_frame
	await process_frame
	var catalog_scroll := browser.find_child("TeamCatalog",true,false).find_children("*","ScrollContainer",true,false)[0] as ScrollContainer
	catalog_scroll.scroll_vertical = 10000
	await process_frame
	var last_row := browser.find_child("Team_Browse_IMP-LD",true,false) as Control
	_check(catalog_scroll.get_global_rect().intersects(last_row.get_global_rect()),"Last team is reachable by scrolling")
	_check(main._sel_teams==teams_before and main._title_page=="teams","Browsing preserves both teams")
	_button(main, "TeamBack").pressed.emit()
	_button(main, "OpenSettings").pressed.emit()
	_check(main._settings_modal.is_visible_in_tree(), "The title opens the existing settings")
	main._settings_modal.hide()

	var original_state := var_to_str(main.engine.state)
	ai.pressed.emit()
	_button(main,"AIMission").pressed.emit()
	for id in range(1,10):
		_button(main,"Crit%d"%id).pressed.emit()
		_check(main._mission_image.texture != null and main._mission_text.text.length()>10 and main._mission_preview == id,"Mission card and description %d"%id)
	_button(main,"DrawMission").pressed.emit()
	var drawn := main._mission_preview
	_button(main,"ConfirmMission").pressed.emit()
	_check(main._title_page == "ai" and drawn in range(1,10) and main._mission_id == drawn,"Random mission committed without starting a match")
	_button(main,"AIMission").pressed.emit()
	_button(main,"Crit8").pressed.emit()
	_button(main,"ConfirmMission").pressed.emit()
	_check(main._mission_id == 8 and _button(main,"HotseatMission").text.contains("数据"),"2025 uses Data")
	_button(main,"AI2026").pressed.emit()
	_button(main,"AIMission").pressed.emit()
	for id in range(1,10):
		_button(main,"Crit%d"%id).pressed.emit()
		_check(main._mission_image.texture == KTData.load_tex(KTEngine.Crit.card(2026,id)),"2026 art %d"%id)
	_button(main,"Crit9").pressed.emit()
	_button(main,"ConfirmMission").pressed.emit()
	_button(main,"AI2025").pressed.emit()
	_check(main._mission_id == 8 and _button(main,"HotseatMission").text.contains("数据"),"Both map menus show chosen mission")
	_button(main, "AI2026").pressed.emit()
	_check(not _button(main, "Volkus").is_visible_in_tree() and _button(main, "TombWorld26").is_visible_in_tree(), "2026 offers Tomb World only")
	_button(main, "TombWorld26").pressed.emit()
	_check(main._title_map_choices.get_child_count() == 6, "2026 has six layouts")
	for id in KTData.TOMB_WORLD_26_IDS:
		var choice := _button(main, "Map_" + id)
		choice.mouse_entered.emit()
		_check(main._title_preview._built_map_id == id and main._title_preview_engine.state["map"]["passage_features"].size() >= 9, id + " previews with working terrain")
		choice.mouse_exited.emit()
	_button(main, "SetupBack").pressed.emit()
	_button(main, "AI2025").pressed.emit()
	var map_ids := {"Training": "tomb_world_01", "TombWorld": KTData.TOMB_WORLD_MAP_ID, "Volkus": KTData.DEFAULT_MAP_ID}
	await _capture("ai")
	for mode in map_ids:
		var card := _button(main, mode)
		_check(card.is_visible_in_tree(), mode + " is available")
		card.mouse_entered.emit()
		var preview := main.find_child("MenuPreview", true, false) as KillzoneView
		_check(preview.is_visible_in_tree() and preview._built_map_id == map_ids[mode]
				and not card.get_node("MapPoster").visible
				and var_to_str(main.engine.state) == original_state, mode + " previews the right map in a separate board")
		card.mouse_exited.emit()
		_check(not preview.is_visible_in_tree() and card.get_node("MapPoster").visible, mode + " restores the poster on exit")
		await _capture("hover-" + mode, func(): card.mouse_entered.emit())
		card.mouse_exited.emit()
	_button(main, "Volkus").pressed.emit()
	_check(_button(main, "Map_volkus_25_01").is_visible_in_tree()
			and _button(main, "Map_volkus_25_06").is_visible_in_tree(), "Volkus keeps all six layouts")
	_button(main, "SetupBack").pressed.emit()
	_button(main, "Training").pressed.emit()
	_check(_button(main, "StartMatch").is_visible_in_tree() and var_to_str(main.engine.state) == original_state,
			"Training lets players choose teams first")
	var tactics := main._title_team_tablet.find_child("ChapterTactics",true,false) as Control
	_check(tactics.is_visible_in_tree(),"Angels of Death tactics remain available before launch")
	(tactics.get_node("aggressive") as Button).pressed.emit()
	_check(main._sel_primary_tactic=="aggressive" and main._sel_secondary_tactic=="sharpshooter","Changing a chapter tactic retains the previous primary")
	_button(main, "StartMatch").pressed.emit()
	await create_timer(0.75).timeout
	_check(main.engine.mission() == KTEngine.Crit.DATA and main.engine.state["season"] == 2025,"Chosen mission reaches live match")
	_check(main.engine.state["mode"] == "ai" and main.engine.state["map"]["id"] == "tomb_world_01",
			"Training launches the existing Double Corridor map")

	main._return_to_main_menu()
	var battle := var_to_str(main.engine.state)
	_button(main,"BrowseTeams").pressed.emit()
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	main._unhandled_input(escape)
	_check(main._title_page=="home" and var_to_str(main.engine.state)==battle,"Escape from browser preserves resumable match")
	ai.pressed.emit()
	_button(main, "TombWorld").mouse_entered.emit()
	_button(main, "AIBack").pressed.emit()
	_check(main._btn_resume.visible and var_to_str(main.engine.state) == battle, "AI browsing preserves a resumable battle")
	main._btn_resume.pressed.emit()
	_check(not main._title_overlay.visible and var_to_str(main.engine.state) == battle, "Continue resumes the same battle")

	main._return_to_main_menu()
	ai.pressed.emit()
	_button(main, "TombWorld").pressed.emit()
	_check(_button(main, "Map_volkus_25_01") == null, "The Tomb World selector is limited to its own maps")
	var tomb_preview := main.find_child("MenuPreview", true, false) as KillzoneView
	for number in range(1, 7):
		var map_id := "tomb_world_%02d_tts" % number
		var map_button := _button(main, "Map_" + map_id)
		_check(map_button != null and map_button.is_visible_in_tree(), "%s is available in AI mode" % map_id)
		if map_button == null:
			quit(1)
			return
		if number >= 4:
			map_button.mouse_entered.emit()
			_check(tomb_preview.is_visible_in_tree() and tomb_preview._built_map_id == map_id,
					"The numbered selector previews %s" % map_id)
			map_button.mouse_exited.emit()
	_button(main, "Map_tomb_world_04_tts").pressed.emit()
	_button(main, "AISideB").pressed.emit()
	await process_frame
	await process_frame
	var own := main.find_child("OwnTeamColumn", true, false) as Control
	var opponent := main.find_child("OpponentTeamColumn", true, false) as Control
	_check(own.get_meta("side") == "B", "The human team is on the left when playing side B")
	_check(own.get_global_rect().end.x < opponent.get_global_rect().position.x
			and absf(own.size.x - opponent.size.x) < 2.0, "The tablet uses two equal columns")
	var enemy_team := opponent.find_child("Team_A_CHAOS-PM", true, false) as Control
	_click_at(enemy_team.get_global_rect().position + Vector2(30, 30))
	_check(main._sel_teams["A"] == "CHAOS-PM" and enemy_team.get_meta("selected"),
			"Clicking the row's identity pane selects the opposing team")
	var row := own.find_child("Team_B_IMP-DW", true, false) as Control
	var operative := row.find_child("Operative_dw_sergeant", true, false) as Button
	_click_at(operative.get_global_rect().get_center())
	_check(main._sel_teams["B"] == "IMP-DW" and row.get_meta("selected") and not main._card_lightbox.visible,
			"A single card click highlights its team without opening details")
	_click_at(operative.get_global_rect().get_center(), true)
	_check(main._card_lightbox.visible and "守望军士" in main._card_lightbox._title_lbl.text,
			"Double-clicking an operative opens its own data card")
	await process_frame
	_click_at(Vector2(10, 10))
	_check(not main._card_lightbox.visible and row.get_meta("selected"),
			"Closing the card viewer returns to the same selection")
	var ploy := row.find_child("Rule_dw_rule_11", true, false) as Button
	_click_at(ploy.get_global_rect().get_center(), true)
	_check(main._card_lightbox.visible and "异形，决不饶恕" in main._card_lightbox._title_lbl.text
			and not main._card_lightbox._body_lbl.text.is_empty(),
			"Double-clicking a ploy opens only its rule")
	main._card_lightbox.hide()
	await _capture("team-tablet")
	_button(main, "StartMatch").pressed.emit()
	await create_timer(0.75).timeout
	_check(main.engine.state["mode"] == "ai" and main.engine.state["map"]["id"] == "tomb_world_04_tts"
			and main.engine.state["human_side"] == "B"
			and main.engine.state["sides"]["B"]["team_id"] == "IMP-DW"
			and main.engine.state["sides"]["A"]["team_id"] == "CHAOS-PM",
			"Tomb World launches Map 04 with both chosen factions")

	main._return_to_main_menu()
	ai.pressed.emit()
	_button(main, "Volkus").pressed.emit()
	_button(main, "Map_volkus_25_06").pressed.emit()
	_button(main, "StartMatch").pressed.emit()
	await create_timer(0.75).timeout
	_check(main.engine.state["mode"] == "ai" and main.engine.state["map"]["id"] == "volkus_25_06",
			"Volkus launches the selected layout")

	main._return_to_main_menu()
	hotseat.pressed.emit()
	for number in range(1, 7):
		var map_button := _button(main, "Map_tomb_world_%02d_tts" % number)
		_check(map_button != null and map_button.is_visible_in_tree(), "Hotseat offers Map %02d" % number)
		if map_button == null:
			quit(1)
			return
	_button(main, "Map_tomb_world_06_tts").pressed.emit()
	_button(main, "StartMatch").pressed.emit()
	await create_timer(0.75).timeout
	_check(main.engine.state["mode"] == "hotseat" and main.engine.state["map"]["id"] == "tomb_world_06_tts",
			"Hotseat launches the existing local mode on the chosen map")
	main._return_to_main_menu()
	hotseat.pressed.emit()
	_button(main, "Hotseat2026").pressed.emit()
	_check(main._title_map_choices.get_child_count() == 6 and _button(main, "Map_volkus_25_06") == null, "Hotseat switches seasons")
	_button(main, "Map_tomb_world_26_04").pressed.emit()
	_button(main, "StartMatch").pressed.emit()
	await create_timer(0.75).timeout
	_check(main.engine.state["map"]["id"] == "tomb_world_26_04", "Hotseat starts 2026 map 4")
	main.engine.state["phase"] = "EQDEPLOY"
	main._killzone.start_eq_deploy_mode("light_barricade")
	var rotated := main._killzone.eq_deploy_rot
	for code in [KEY_Q, KEY_R, KEY_E]:
		var key := InputEventKey.new()
		key.keycode = code
		key.pressed = true
		main._unhandled_input(key)
		_check(main._killzone.eq_deploy_rot == (rotated if code == KEY_E else not rotated), "Equipment key %s" % code)
	main.queue_free()
	await process_frame
	print("Title menu: %d failed" % failures)
	quit(1 if failures else 0)


func _button(main: MainGame, key: String) -> Button:
	return main._title_overlay.find_child(key, true, false) as Button


func _click_at(position: Vector2, double_click := false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = position
	root.push_input(motion, true)
	var event := InputEventMouseButton.new()
	event.position = position
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.double_click = double_click
	root.push_input(event, true)
	var release := event.duplicate() as InputEventMouseButton
	release.pressed = false
	release.double_click = false
	root.push_input(release, true)


func _capture(stage: String, prepare := Callable()) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--capture-dir="):
			continue
		var dir := arg.trim_prefix("--capture-dir=")
		await create_timer(0.35).timeout
		if prepare.is_valid():
			prepare.call()
		await RenderingServer.frame_post_draw
		_check(root.get_texture().get_image().save_png(dir.path_join("title-" + stage + ".png")) == OK, "Captured " + stage)
		return


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print(("PASS: " if ok else "FAIL: ") + message)
