extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")
const KAS := "IMP-KAS"
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_check(KTData.PLAYABLE_TEAM_IDS.has(KAS), "Kasrkin is registered as a playable team")
	var team := KTData.get_team(KAS)
	if team.is_empty():
		quit(1)
		return
	_check(team["operatives"].size() == 15 and int(team["roster_size"]) == 10,
		"Twelve operative types and four leader loadouts provide fifteen choices for ten slots")
	var canonical: Array = team["canonical_roster"]
	_check(KTEngine.validate_roster(team, canonical)["ok"], "The canonical roster is legal")
	var rest := canonical.slice(1)
	for name: String in ["bolt", "lasgun", "laspistol", "plasma"]:
		_check(KTEngine.validate_roster(team, ["kas_sergeant_" + name] + rest)["ok"], name + " sergeant is legal")
	_check(not KTEngine.validate_roster(team, ["kas_trooper"] + rest)["ok"], "Omitting the leader is illegal")
	_check(not KTEngine.validate_roster(team, ["kas_sergeant_bolt", "kas_sergeant_plasma"], false)["ok"],
		"A second sergeant loadout is rejected even in a partial draft")
	_check(KTEngine.validate_roster(team, [canonical[0]] + rest.slice(0, 8) + ["kas_trooper"])["ok"],
		"Replacing a specialist with a duplicate trooper is legal")
	_check(not KTEngine.validate_roster(team, ["kas_gunner_plasma", "kas_gunner_plasma"], false)["ok"],
		"Duplicate gunner loadouts are rejected in a partial draft")
	_check(not KTEngine.validate_roster(team, ["kas_medic", "kas_medic"], false)["ok"],
		"Duplicate specialists are rejected in a partial draft")
	_check(not KTEngine.validate_roster(team, ["kas_gunner_plasma", "kas_gunner_melta", "kas_gunner_grenade",
		"kas_gunner_volley", "kas_sharpshooter"], false)["ok"], "A fifth gunner or sharpshooter is illegal")
	_check(not KTEngine.validate_roster(team, canonical.slice(0, 9))["ok"], "Nine operatives cannot confirm")
	_check(not KTEngine.validate_roster(team, canonical + ["kas_trooper"])["ok"], "Eleven operatives cannot confirm")
	for op: Dictionary in team["operatives"]:
		_check(not op["default_weapon_ids"].is_empty() and op["default_weapon_ids"].size() == op["weapons"].size()
			and KTData.load_tex(op["portrait"]) != null and KTData.load_tex(op["cards"][0]) != null, op["id"] + " has an exclusive loadout, portrait and card")
		if OS.get_cmdline_user_args().has("--expect-mini-assets"):
			var spec := KTModels3D._mini_entry(op["id"])
			var mesh := load(str(spec.get("mesh", ""))) as Mesh
			_check(mesh != null and mesh.get_aabb().size.y > 1.0 and mesh.get_aabb().size.y < 1.75
				and KTData.load_tex(spec.get("diffuse", "")) != null, op["id"] + " loads its painted TTS miniature at an appropriate height")
	var duplicate_match := KTEngine.new(98)
	duplicate_match.start_match("hotseat","A","sharpshooter","dueller",KTData.DEFAULT_MAP_ID,{"A":KAS,"B":KAS})
	duplicate_match.choose_drop_zone(false)
	var draft := [canonical[0],"kas_trooper","kas_trooper","kas_trooper","kas_trooper","kas_trooper","kas_trooper","kas_trooper","kas_trooper","kas_trooper"]
	for i in 2:
		_check(duplicate_match.confirm_roster(duplicate_match.setup_side(),draft).ok,"Duplicate roster accepted")
	duplicate_match.auto_setup()
	for side in ["A","B"]:
		var troopers: Array = duplicate_match.state.operatives.filter(func(o):return o.side==side and o.op_id=="kas_trooper")
		_check(troopers.size()==9 and troopers[0].name.ends_with("A") and troopers[8].name.ends_with("I") and troopers[0].uid!=troopers[8].uid,"Stable duplicate names for "+side)
	await _check_ui()
	_check_match("IMP-AOD", KAS, KTData.DEFAULT_MAP_ID)
	_check_match(KAS, "CHAOS-PM", KTData.TOMB_WORLD_MAP_ID)
	_check_match(KAS, "IMP-DW", "tomb_world_06_tts")
	_check_match(KAS, KAS, KTData.DEFAULT_MAP_ID)
	_check_ai_fallback()
	print("Kasrkin setup: %d failed" % failures)
	quit(1 if failures else 0)


func _check_ui() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	var ai_button := main.find_child("PlayAI", true, false) as Button
	var hotseat_button := main.find_child("PlayHotseat", true, false) as Button
	ai_button.pressed.emit()
	(main.find_child("Volkus", true, false) as Button).pressed.emit()
	var map_button_name := "Map_" + KTData.DEFAULT_MAP_ID
	(main.find_child(map_button_name, true, false) as Button).pressed.emit()
	_check(main.find_child("Team_A_" + KAS, true, false) != null
			and main.find_child("Team_B_" + KAS, true, false) != null, "AI team selection offers Kasrkin on both sides")
	(main.find_child("TeamSelectBack", true, false) as Button).pressed.emit()
	(main.find_child("SetupBack", true, false) as Button).pressed.emit()
	(main.find_child("AIBack", true, false) as Button).pressed.emit()
	hotseat_button.pressed.emit()
	(main.find_child(map_button_name, true, false) as Button).pressed.emit()
	var row := main.find_child("Team_A_" + KAS, true, false) as Control
	var opposing_row := main.find_child("Team_B_" + KAS, true, false) as Control
	_check(row != null and row.is_visible_in_tree() and opposing_row != null and opposing_row.is_visible_in_tree(),
			"Hotseat team selection offers Kasrkin on both sides")
	if row == null:
		main.queue_free()
		return
	var choose := InputEventMouseButton.new()
	choose.pressed = true
	choose.button_index = MOUSE_BUTTON_LEFT
	row.gui_input.emit(choose)
	(main.find_child("StartMatch", true, false) as Button).pressed.emit()
	await create_timer(0.75).timeout
	_check(main.engine.state["sides"]["A"]["team_id"] == KAS, "Hotseat starts with the chosen Kasrkin team")
	main.engine.state["setup"]["first_side"] = "A"
	main.engine.state["setup"]["select_side"] = "A"
	main.engine.state["turn_side"] = "A"
	main._hotseat_last_actor = "A"
	main.engine.choose_drop_zone(false)
	main._refresh_all_ui()
	await process_frame
	var roster_picker := main.get_node("RosterPicker") as Control
	for group: String in ["leader", "limited", "specialist", "warrior"]:
		_check(roster_picker.find_child("Section_" + group, true, false) != null, "The roster has a " + group + " section")
	main.engine.auto_deploy_all()
	main.engine.state["phase"] = "STRATEGY"
	main.engine.state["turn_side"] = "A"
	main.engine.state["sides"]["A"]["primary_op"] = "key"
	main._refresh_all_ui()
	var techniques := main.find_child("Ploy_A_kas_skills", true, false) as Button
	_check(techniques != null and techniques.is_visible_in_tree(), "The strategy UI opens a dedicated Skill at Arms chooser")
	if techniques != null:
		techniques.pressed.emit()
		_check_skill_cards(main, techniques)
	_check(main.engine.state["sides"]["A"].get("kas_skills", []) == ["focus", "move"], "The two UI selections reach the engine")
	main.engine.state["turn_side"] = "A"
	main._refresh_all_ui()
	var sweep := main.find_child("Ploy_A_kas_sweep", true, false) as Button
	var strategy := main.get_node_or_null("StrategyPicker") as Control
	_check(sweep != null and sweep.is_visible_in_tree() and not sweep.disabled, "The strategic overlay offers its targeted ploy")
	if sweep != null and strategy != null:
		sweep.pressed.emit()
		_check(not strategy.visible and main._killzone.pick_ability == "kas_sweep", "Targeted ploys open the board for placement")
		main._killzone.clear_interaction()
		main._killzone.cancel_interaction_requested.emit()
		_check(strategy.visible and not main.engine.state["sides"]["A"].has("kas_sweep"), "Cancelling placement returns to strategy")
		sweep = main.find_child("Ploy_A_kas_sweep", true, false) as Button
		sweep.pressed.emit()
		main._killzone.point_picked.emit("A", Vector2(11, 8))
	_check(main.engine.state["sides"]["A"].get("kas_sweep") == Vector2(11, 8), "The board picker commits the Clearance Sweep marker")
	main._return_to_main_menu()
	ai_button.pressed.emit()
	(main.find_child("Training", true, false) as Button).pressed.emit()
	_check(str(main._sel_teams["A"]) == KAS, "Switching from hotseat to AI retains the Kasrkin selection")
	var ai_row := main.find_child("Team_B_" + KAS, true, false) as Control
	if ai_row != null:
		ai_row.gui_input.emit(choose)
		(main.find_child("StartMatch", true, false) as Button).pressed.emit()
		await create_timer(0.75).timeout
		_check(main.engine.state["mode"] == "ai" and main.engine.state["sides"]["A"]["team_id"] == KAS
				and main.engine.state["sides"]["B"]["team_id"] == KAS, "The AI menu starts with both selected Kasrkin teams")
	main.queue_free()
	await process_frame


func _check_skill_cards(main: MainGame, opener: Button) -> void:
	var picker := main.get_node_or_null("KasrkinSkillPicker") as Control
	_check(picker != null and picker.visible, "Skill at Arms opens as a card overlay")
	if picker == null:
		return
	var cards := picker.find_children("Skill_*", "", true, false)
	_check(cards.size() == 4 and cards.all(func(card):
		return card is KTWidgets.StratagemCard and not card.desc_str.is_empty()), "All four technique cards show their effects together")
	var confirm := picker.find_child("ConfirmSkills", true, false) as Button
	if cards.size() != 4 or confirm == null:
		_check(false, "The card selector has a separate confirmation button")
		return
	var focus := picker.find_child("Skill_focus", true, false) as KTWidgets.StratagemCard
	var move := picker.find_child("Skill_move", true, false) as KTWidgets.StratagemCard
	var calm := picker.find_child("Skill_calm", true, false) as KTWidgets.StratagemCard
	var side: Dictionary = main.engine.state["sides"]["A"]
	var cp: int = side["cp"]
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	_check(confirm.disabled, "Confirm is disabled until a technique is selected")
	focus._gui_input(click)
	_check(focus.active_used and not confirm.disabled and not side.has("kas_skills"),
		"Picking one highlights its card without committing and permits a one-card confirmation")
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	main._unhandled_input(escape)
	_check(not picker.visible and not side.has("kas_skills") and main.engine.state["turn_side"] == "A",
		"Escape discards an unconfirmed draft without advancing strategy")
	opener.pressed.emit()
	_check(confirm.disabled and not focus.active_used, "Reopening starts a fresh draft")
	focus._gui_input(click)
	move._gui_input(click)
	_check(focus.active_used and move.active_used and calm.disabled, "With two picked, the other cards are disabled")
	calm._gui_input(click)
	_check(not calm.active_used and not side.has("kas_skills"), "A third card cannot be selected")
	move._gui_input(click)
	_check(not move.active_used and not calm.disabled, "Clicking a selected card again frees its slot")
	move._gui_input(click)
	var space := InputEventKey.new()
	space.keycode = KEY_SPACE
	space.pressed = true
	main._unhandled_input(space)
	_check(not picker.visible and main.engine.state["turn_side"] == "B" and side["cp"] == cp,
		"Space confirms the draft at zero CP and advances strategy once")


func _check_match(a: String, b: String, map_id: String) -> void:
	var engine := KTEngine.new(7001)
	engine.start_match("hotseat", "A", "sharpshooter", "dueller", map_id, {"A": a, "B": b})
	engine.auto_deploy_all()
	_check(engine.state["phase"] == "INITIATIVE" and engine.state["operatives"].all(func(op): return op["deployed"]),
		"%s against %s deploys all operatives on %s" % [a, b, map_id])
	for side: String in ["A", "B"]:
		if engine.state["sides"][side]["team_id"] == KAS:
			_check(int(engine.state["start_counts"][side]) == 10, "Deployed Kasrkin count uses the ten-operative kill grade row")
	engine.auto_initiative()
	for _step in range(4):
		if engine.state["phase"] != "STRATEGY":
			break
		var active: String = engine.state["turn_side"]
		if engine.needs_primary_op(active):
			_check(engine.choose_primary_op(active, "key")["ok"], "The active side can choose a primary op")
		else:
			_check(engine.pass_strategy(active)["ok"], "The active side can pass its strategy turn")
	_check(engine.state["phase"] == "FIREFIGHT", "The match reaches the firefight phase")


func _check_ai_fallback() -> void:
	var engine := KTEngine.new(7001)
	engine.start_match("ai", "A", "sharpshooter", "dueller", KTData.DEFAULT_MAP_ID, {"A": KAS, "B": KAS})
	_check(engine.state["sides"]["A"]["team_id"] == KAS and engine.state["sides"]["B"]["team_id"] == KAS,
		"AI match setup keeps Kasrkin on both sides")
	if engine.state["sides"]["B"]["team_id"] != KAS:
		return
	engine.auto_deploy_all()
	_check(engine.state["start_counts"]["A"] == 10 and engine.state["start_counts"]["B"] == 10
		and engine.state["operatives"].all(func(op): return op["deployed"]), "AI setup deploys both ten-operative teams")
	engine.auto_initiative()
	engine.state["tp"] = 2
	engine.state["initiative_side"] = "A"
	engine.state["turn_side"] = "B"
	engine.state["consecutive_strategy_passes"] = 1
	var has_free_relocation := engine.get_strategic_ploy_options("B").any(func(option):
		return option["id"] == "kas_relocate" and option["cost"] == 0 and option["can_use"])
	_check(has_free_relocation, "The AI has a free targeted ploy in this position")
	_check(KTAI.decide_strategy_step(engine, "B")["action"] == "pass", "The AI skips targeted ploys it cannot resolve")
	_check(engine.pass_strategy("B")["ok"] and engine.state["phase"] == "FIREFIGHT"
		and engine.kasrkin_followup().is_empty(), "The AI skips its optional pre-activation move and reaches firefight")
	engine.state["turn_side"] = "B"
	var activation := KTAI.pick_operative_to_activate(engine, "B")
	_check(not activation.is_empty() and engine.activate_operative(activation["uid"], activation["order"])["ok"],
		"The generic AI can activate a Kasrkin operative")
	if not str(engine.state["active_op_uid"]).is_empty():
		engine.end_operative_activation()
	engine._finish_turning_point()
	_check(engine.kasrkin_followup().get("side") == "A", "The human still receives the optional end-of-turn ploy")
	if not engine.kasrkin_followup().is_empty():
		engine.skip_kasrkin_followup()
	_check(engine.kasrkin_followup().is_empty() and engine.state["tp"] == 3,
		"The AI skips its optional end-of-turn ploy and advances the turning point")


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print(("PASS: " if ok else "FAIL: ") + message)
