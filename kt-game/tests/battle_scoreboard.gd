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
	engine.start_match("hotseat")
	engine.auto_deploy_all()
	for phase: String in ["DROPZONE", "SELECT", "ROSTER_REVEAL", "EQUIP", "EQUIPMENT_REVEAL", "TACOP", "EQDEPLOY", "DEPLOY"]:
		engine.state["phase"] = phase
		main._refresh_all_ui()
		_check(main._top_crest.visible and not main._tactical_pill.visible, "The score strip is visible without guidance during " + phase)
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "A"
	engine.state["tp"] = 2
	engine.state["active_op_uid"] = ""
	for objective: Dictionary in engine.state["objectives_state"].values():
		objective["secured_by"] = "A"
		objective["controlled_by"] = "A"
	engine._score_key_op_end_of_tp()
	engine._tac_gain("B", 2, 0, "test")
	engine.push_undo()
	engine._tac_gain("B", 1, 0, "test increment")
	engine.pop_undo()
	var a: Dictionary = engine.state["sides"]["A"]
	var b: Dictionary = engine.state["sides"]["B"]
	_check(a.get("vp_by_tp", {}).get(2, {}).get("key") == 2, "Secured objectives are recorded against the earning turning point")
	_check(b.get("vp_by_tp", {}).get(2, {}).get("tac") == 2, "Undo restores per-turning-point scores with the totals")
	engine.state["tp"] = 3
	engine._score_key_op_end_of_tp()
	engine._tac_gain("B", 2, 0, "next turning point")
	_check(a["vp_key"] == 4 and a.get("vp_by_tp", {}).get(3, {}).get("key") == 2,
		"Holding all three still earns only two VP in the next turning point")
	a["active_ploys"].append("战斗条令")
	a["combat_doctrine"] = "tactical"
	b["used_ploys_tp"].append("curse_of_rot")
	b["used_ploys_tp"].append("command_reroll")
	var defeated := 0
	for op: Dictionary in engine.state["operatives"]:
		if op["side"] == "B" and defeated < 2:
			op["incapacitated"] = true
			op["ready"] = false
			defeated += 1
	engine.recalculate_objectives_and_kills()
	a["cp"] = 1
	b["cp"] = 4
	a["tac_op"] = "plant_banner"
	a["tac_revealed"] = true
	b["tac_op"] = "envoy"
	b["tac_revealed"] = false
	main._refresh_all_ui()
	await process_frame
	var overview := main.find_child("FriendlyRoster", true, false) as Control
	_check(overview != null and overview.visible and overview.get_global_rect().position.y < 150 and not main._hero_panel.visible,
		"The upper-left panel begins with the friendly roster")
	_check(main._left_squad_box.is_visible_in_tree() and not main._right_squad_box.is_visible_in_tree()
		and main._left_squad_box.get_children().all(func(med): return med.get_child_count() == 0 and not med.tooltip_text.contains("/")),
		"The roster shows only the acting squad and omits health bars and health tooltips")
	_check(not main._context_stage.visible, "There is no bottom row of ready-operative cards in combat")
	_check(not main._tactical_pill.visible, "The scoreboard area has no combat guidance strip")
	for side_id in ["A", "B"]:
		var side: Dictionary = engine.state["sides"][side_id]
		var badge := main._top_crest.find_child("TopBadge" + side_id, true, false) as TextureRect
		_check(badge != null and badge.texture == KTData.team_mark(side["team_id"]) and badge.texture != null,
			"The compact bar shows side %s's badge" % side_id)
		_check(_text(main._top_crest, "TopTeam" + side_id) == side["name"]
			and _text(main._top_crest, "TopVp" + side_id) == "%d VP" % engine.get_total_vp(side_id)
			and _text(main._top_crest, "TopCp" + side_id) == "%d CP" % side["cp"],
			"The compact bar shows side %s's team name and live VP and CP" % side_id)
	_check(not main._top_crest.get_global_rect().intersects(main._sys_bar.get_global_rect()),
		"The compact bar stays clear of the system controls")
	var state_before := var_to_str(engine.state)
	var back := InputEventKey.new()
	back.keycode = KEY_ESCAPE
	back.pressed = true
	for side_id in ["A","B"]:
		for prefix in ["TopBadge","TopTeam"]:
			var source := main._top_crest.find_child(prefix+side_id,true,false) as Control
			_click(source)
			await process_frame
			await process_frame
			var browser := main._battle_team_browser
			_check(browser!=null and browser.visible and main._is_any_modal_overlay_open(),prefix+side_id+" opens team browser")
			if browser==null or not browser.visible:
				continue
			var row := browser.find_child("Team_Browse_"+engine.state.sides[side_id].team_id,true,false) as Control
			_check(row.is_visible_in_tree() and main._ai_timer.is_stopped(),"Shows selected side and holds AI")
			_click(row.find_child("Operative_*",true,false),true)
			_check(main._card_lightbox.visible,"Inspect operative in match")
			main._unhandled_input(back)
			_check(browser.visible and not main._card_lightbox.visible,"Return to same catalog")
			main._unhandled_input(back)
			_check(not browser.visible and var_to_str(engine.state)==state_before,"Return without changing match")
	var open_button := main.find_child("ExpandScoreboard", true, false) as Button
	_check(open_button != null and not open_button.disabled, "The top score strip has an expand button")
	if open_button != null:
		open_button.pressed.emit()
		await process_frame
		var board := main.find_child("BattleScoreboard", true, false) as Control
		_check(board != null and board.visible, "Expanding opens both teams' score details")
		if board != null:
			_click(board.find_child("ScoreTeamB",true,false))
			await process_frame
			_check(main._battle_team_browser!=null and main._battle_team_browser.visible,"Scoreboard name opens browser")
			if main._battle_team_browser!=null and main._battle_team_browser.visible:
				main._unhandled_input(back)
				_check(board.visible,"Return to scoreboard")
			_check(_text(board, "AKey2") == "2" and _text(board, "BTac2") == "2", "The columns show the actual TP2 VP for each team and source")
			_check(_text(board, "AKey3") == "2" and _text(board, "BTac3") == "2" and _text(board, "AKey4") == "—",
				"TP3 is displayed separately and the future turning point stays blank")
			_check(_text(board, "AKill").contains("再击杀 2 名"), "Two kills against a six-operative roster need two more for the next grade")
			_check(_text(board, "A战斗条令").contains("已开启") and _text(board, "B腐烂诅咒").contains("已使用"),
				"The active strategy and used firefight ploy are marked")
			_check(not _text(board, "B致命毒素").contains("已使用"), "Unused ploys are present and unmarked")
			_check(board.find_child("*指挥重投", true, false) == null, "The scoreboard omits Command Reroll even in an older battle")
			_check(_has_face(board, "A", "plant_banner"), "A revealed Tac Op shows its original card image")
			_check(board.find_child("BTacOpFace", true, false) == null and board.find_child("BTacOpInspect", true, false) == null
				and _text(board, "BTacOpStatus") == "暂未揭示",
				"A hidden Tac Op exposes only the unrevealed label")
			var hidden_card := board.find_child("BTacOpCard", true, false) as PanelContainer
			var revealed_card := board.find_child("ATacOpCard", true, false) as PanelContainer
			_check(hidden_card != null and revealed_card != null and hidden_card.size == revealed_card.size
				and hidden_card.tooltip_text.is_empty() and (hidden_card.get_theme_stylebox("panel") as StyleBoxFlat).bg_color == Color.BLACK,
				"The hidden card uses an identical footprint and a blank black back")
			var inspect_button := board.find_child("ATacOpInspect", true, false) as Button
			if inspect_button != null:
				inspect_button.pressed.emit()
				_check(main._card_lightbox.visible, "Clicking a revealed card opens its details")
				var escape := InputEventKey.new()
				escape.keycode = KEY_ESCAPE
				escape.pressed = true
				main._unhandled_input(escape)
				_check(board.visible and not main._card_lightbox.visible, "Escape dismisses card details before the scoreboard")
			else:
				_check(false, "A revealed card can be opened")
			var close := board.find_child("CollapseScoreboard", true, false) as Button
			if close != null:
				close.pressed.emit()
			_check(not board.visible and engine.state["active_op_uid"].is_empty(), "Closing the scoreboard returns to the same activation selection")
			b["tac_revealed"] = true
			a["tac_revealed"] = false
			open_button.pressed.emit()
			_check(_has_face(board, "B", "envoy") and board.find_child("ATacOpFace", true, false) == null
				and _text(board, "ATacOpStatus") == "暂未揭示", "Reopening reads both current reveal states without retaining old faces")
			main._close_scoreboard()
			b["tac_revealed"] = false
			open_button.pressed.emit()
			_check(_text(board, "ATacOpStatus") == "暂未揭示" and _text(board, "BTacOpStatus") == "暂未揭示"
				and _text(board, "ATacOpProgress").is_empty() and _text(board, "BTacOpProgress").is_empty(),
				"Hotseat keeps both unrevealed choices and progress hidden, including the active side")
			main._close_scoreboard()
			engine.state["mode"] = "ai"
			engine.state["human_side"] = "B"
			open_button.pressed.emit()
			_check(_has_face(board, "B", "envoy") and board.find_child("BTacOpInspect", true, false) != null
				and _text(board, "BTacOpProgress") == engine.tac_status_text("B", true) and not b["tac_revealed"],
				"In AI mode the human's pending reveal still shows their card, detail and progress on the AI turn")
			_check(_text(board, "ATacOpStatus") == "暂未揭示" and _text(board, "ATacOpProgress").is_empty(),
				"In AI mode the opposing unrevealed choice and progress stay private")
			main._close_scoreboard()
			a["tac_revealed"] = true
			b["tac_op"] = ""
			open_button.pressed.emit()
			_check(_has_face(board, "A", "plant_banner") and _text(board, "ATacOpProgress") == engine.tac_status_text("A")
				and _text(board, "BTacOpStatus") == "暂未揭示" and _text(board, "BTacOpProgress").is_empty(),
				"In AI mode a revealed opponent is public and an unchosen human card stays blank")
			main._close_scoreboard()
			engine.state["mode"] = "hotseat"
			engine.state["human_side"] = "A"

	var second: Dictionary = engine.state["operatives"][1]
	var medallion: KTWidgets.SquadMedallion = main._medallions_by_uid[second["uid"]]
	medallion.clicked_unit.emit()
	_check(main._killzone.selected_uid == second["uid"] and engine.state["active_op_uid"].is_empty()
		and main._hero_activate_engage.is_visible_in_tree() and not main._hero_panel.visible,
		"Clicking a ready portrait enables activation controls while retaining the roster")
	main._hero_activate_engage.pressed.emit()
	_check(engine.state["active_op_uid"] == second["uid"] and second["order"] == "engage" and main._hero_panel.visible,
		"The player can choose an Engage activation from the persistent panel")
	engine.state["mode"] = "ai"
	engine.state["human_side"] = "B"
	main._refresh_all_ui()
	_check(not main._hero_panel.visible and main._right_squad_box.is_visible_in_tree() and not main._left_squad_box.is_visible_in_tree(),
		"An AI operative's activation keeps the human roster in the upper-left panel")
	engine.start_match("hotseat", "A", "sharpshooter", "dueller", KTData.DEFAULT_MAP_ID, {"A": "IMP-DW", "B": "IMP-KAS"})
	main._refresh_all_ui()
	for side_id in ["A", "B"]:
		var side: Dictionary = engine.state["sides"][side_id]
		var badge := main._top_crest.find_child("TopBadge" + side_id, true, false) as TextureRect
		_check(badge != null and badge.get("_team_id") == side["team_id"] and badge.texture == null
			and _text(main._top_crest, "TopTeam" + side_id) == side["name"], "Team changes update the name and generated shield for side " + side_id)
	print("Battle scoreboard: %d failed" % failures)
	quit(1 if failures else 0)


func _click(control: Control, twice := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = control.get_global_rect().get_center()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.double_click = twice
	root.push_input(event,true)
	var release := event.duplicate() as InputEventMouseButton
	release.pressed = false
	release.double_click = false
	root.push_input(release,true)


func _text(parent: Node, name: String) -> String:
	var label := parent.find_child(name, true, false) as Label
	return label.text if label != null else ""


func _has_face(board: Node, side_id: String, tac_id: String) -> bool:
	var card := board.find_child(side_id + "TacOpFace", true, false) as TextureRect
	return card != null and card.texture != null and card.texture == KTData.load_tex(KTEngine.tac_op_info(tac_id)["card"])


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
