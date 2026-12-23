extends SceneTree

const HOA := "XEN-HOA"
const ROSTER_PICKER := preload("res://src/ui/kt_roster_picker.gd")
const MAIN := preload("res://scenes/Main.tscn")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_check(KTData.PLAYABLE_TEAM_IDS.has(HOA), "Hand of the Archon is a playable team")
	var team := KTData.get_team(HOA)
	if team.is_empty():
		quit(1)
		return
	_check(team["operatives"].size() == 15 and int(team["roster_size"]) == 9, "Fifteen loadouts are available for nine operatives")
	var canonical: Array = team["canonical_roster"]
	_check(KTEngine.validate_roster(team, canonical)["ok"], "The canonical roster is legal")
	var roster_without_leader := canonical.slice(1)
	roster_without_leader[6] = "hoa_heavy_cannon"
	for profile: String in ["blaster", "venom", "whip", "power", "rifle"]:
		_check(KTEngine.validate_roster(team, ["hoa_archsybarite_" + profile] + roster_without_leader)["ok"],
			"The " + profile + " Archsybarite can lead a full roster")
	_check(KTEngine.validate_roster(team, ["hoa_archsybarite_whip", "hoa_agent", "hoa_agent"], false)["ok"],
		"Additional agents are legal")
	_check(not KTEngine.validate_roster(team, ["hoa_archsybarite_whip", "hoa_archsybarite_power"], false)["ok"],
		"Only one Archsybarite loadout may be selected")
	_check(not KTEngine.validate_roster(team, ["hoa_gunner_blaster", "hoa_gunner_shredder"], false)["ok"],
		"Gunner alternate loadouts are mutually exclusive")
	_check(not KTEngine.validate_roster(team, ["hoa_heavy_lance", "hoa_heavy_cannon"], false)["ok"],
		"Heavy gunner alternate loadouts are mutually exclusive")
	_check(not KTEngine.validate_roster(team, ["hoa_skysplinter", "hoa_skysplinter"], false)["ok"],
		"Other specialists are unique")
	_check(KTEngine.validate_roster(team, ["hoa_archsybarite_blaster", "hoa_gunner_blaster"], false)["ok"],
		"Two darklight weapons across roles are legal")
	_check(not KTEngine.validate_roster(team, ["hoa_archsybarite_blaster", "hoa_gunner_blaster", "hoa_heavy_lance"], false)["ok"],
		"The third darklight weapon is illegal across three distinct roles")
	_check(not KTEngine.validate_roster(team, ["hoa_agent", "hoa_agent", "hoa_agent", "hoa_agent", "hoa_agent",
		"hoa_agent", "hoa_agent", "hoa_agent", "hoa_agent"])["ok"], "A complete roster needs an Archsybarite")
	for op: Dictionary in team["operatives"]:
		_check(op["weapons"].size() == op["default_weapon_ids"].size() and op["weapons"].size() > 0,
			str(op["id"]) + " equips all and only its loadout profiles")
		_check(KTData.load_tex(op["portrait"]) != null and KTData.load_tex(op["cards"][0]) != null,
			str(op["id"]) + " uses a portrait and data card")
	_check(KTData.get_ploys(HOA, "战略计谋").size() == 4 and KTData.get_ploys(HOA, "交战计谋").size() == 4
		and KTData.get_ploys(HOA, "阵营装备").size() == 4, "The eight ploys and four equipment options are registered")
	_check_picker(team)
	await _check_title()
	_check_match(HOA, "IMP-KAS", KTData.DEFAULT_MAP_ID)
	_check_match("IMP-DW", HOA, KTData.TOMB_WORLD_MAP_ID)
	_check_match(HOA, HOA, "tomb_world_06_tts")
	print("Hand of the Archon setup: %d failed" % failures)
	quit(1 if failures else 0)


func _check_picker(team: Dictionary) -> void:
	var picker := ROSTER_PICKER.new()
	root.add_child(picker)
	var draft := ["hoa_archsybarite_blaster", "hoa_gunner_blaster"]
	picker.configure("A", team, draft)
	var leader := picker.find_child("Section_leader", true, false)
	_check(leader != null and leader.find_child("Operative_hoa_archsybarite_blaster", true, false) != null,
		"The darklight leader remains in the leader section")
	var darklight_lance := picker.find_child("Operative_hoa_heavy_lance", true, false) as Control
	if darklight_lance != null:
		var click := InputEventMouseButton.new()
		click.pressed = true
		click.button_index = MOUSE_BUTTON_LEFT
		darklight_lance.gui_input.emit(click)
	_check(draft.size() == 2 and picker._summary.text.contains("暗光武器"), "The picker explains a rejected third darklight weapon")
	picker.queue_free()


func _check_match(team_a: String, team_b: String, map_id: String) -> void:
	var engine := KTEngine.new(301)
	engine.start_match("hotseat", "A", "sharpshooter", "dueller", map_id, {"A": team_a, "B": team_b})
	engine.auto_deploy_all()
	_check(engine.state["phase"] == "INITIATIVE" and engine.state["operatives"].all(func(op): return op["deployed"]),
		"%s against %s deploys on %s" % [team_a, team_b, map_id])
	for side: String in ["A", "B"]:
		if engine.state["sides"][side]["team_id"] == HOA:
			_check(int(engine.state["start_counts"][side]) == 9, "The engine records nine Archon operatives")


func _check_title() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	(main.find_child("PlayAI", true, false) as Button).pressed.emit()
	(main.find_child("Training", true, false) as Button).pressed.emit()
	var own := main.find_child("Team_A_" + HOA, true, false) as Control
	var opponent := main.find_child("Team_B_" + HOA, true, false) as Control
	_check(own != null and own.is_visible_in_tree() and opponent != null and opponent.is_visible_in_tree(),
		"AI deployment allows Hand of the Archon in both columns")
	if opponent != null:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = true
		opponent.gui_input.emit(event)
		(main.find_child("StartMatch", true, false) as Button).pressed.emit()
		await create_timer(0.75).timeout
		_check(main.engine.state["sides"]["B"]["team_id"] == HOA, "The new faction remains selected when the battle starts")
	main.queue_free()
	await process_frame


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print(("PASS: " if ok else "FAIL: ") + message)
