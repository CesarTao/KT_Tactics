extends SceneTree

const TEAM := "IMP-CI"
const CROSSBOW := "ci_superior_crossbow"
const INFERNO := "ci_superior_inferno"
const CREMATOR := "ci_cremator"
const WARRIOR := "ci_warrior"
const MAIN := preload("res://scenes/Main.tscn")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_check(KTData.PLAYABLE_TEAM_IDS.has(TEAM), "Celestian Insidiant is a playable team")
	var team := KTData.get_team(TEAM)
	_check(not team.is_empty(), "Celestian Insidiant team data loads")
	if not team.is_empty():
		_check_roster(team)
		_check_cards(team)
		_check_match("hotseat", TEAM, "IMP-DW", KTData.TOMB_WORLD_MAP_ID)
		_check_match("ai", "IMP-AOD", TEAM, KTData.DEFAULT_MAP_ID)
		await _check_team_picker()
	print("Celestian Insidiant setup: %d failed" % failures)
	quit(1 if failures else 0)


func _check_roster(team: Dictionary) -> void:
	_check(team["operatives"].size() == 9 and int(team["roster_size"]) == 9,
		"Nine roster templates provide options for a nine-operative team")
	var canonical: Array = team["canonical_roster"]
	_check(KTEngine.validate_roster(team, canonical)["ok"], "The canonical roster is legal")
	var warriors := []
	warriors.resize(8)
	warriors.fill(WARRIOR)
	for superior: String in [CROSSBOW, INFERNO]:
		_check(KTEngine.validate_roster(team, [superior] + warriors)["ok"],
			"One %s and eight Warriors are legal" % superior)
	_check(not KTEngine.validate_roster(team, [CROSSBOW, INFERNO], false)["ok"],
		"Taking both Superior loadouts is illegal")
	_check(KTEngine.validate_roster(team, [CROSSBOW, CREMATOR, CREMATOR] + warriors.slice(0, 6))["ok"],
		"Two Cremators are legal")
	_check(not KTEngine.validate_roster(team, [CREMATOR, CREMATOR, CREMATOR], false)["ok"],
		"A third Cremator is illegal even in a partial draft")
	for specialist: String in ["ci_reliquarius", "ci_denuncia", "ci_mortisanctus", "ci_censor", "ci_abjuror"]:
		_check(not KTEngine.validate_roster(team, [specialist, specialist], false)["ok"],
			"A duplicate %s is illegal" % specialist)
	_check(not KTEngine.validate_roster(team, warriors + [WARRIOR])["ok"], "A full roster requires one Superior")
	_check(not KTEngine.validate_roster(team, canonical.slice(0, 8))["ok"], "Eight operatives cannot confirm")
	_check(not KTEngine.validate_roster(team, canonical + [WARRIOR])["ok"], "Ten operatives cannot confirm")


func _check_cards(team: Dictionary) -> void:
	var operatives := {}
	for op: Dictionary in team["operatives"]:
		operatives[op["id"]] = op
		_check(int(op["base_mm"]) == 32 and int(op["move_inches"]) == 6,
			"%s uses a 32 mm base and 6-inch move" % op["id"])
		_check(KTData.load_tex(op["portrait"]) != null and KTData.load_tex(op["cards"][0]) != null,
			"%s loads its portrait and card" % op["id"])
		_check(op["weapons"].map(func(weapon): return weapon["id"]) == op["default_weapon_ids"],
			"%s has exactly its assigned weapon profiles" % op["id"])
		if OS.get_cmdline_user_args().has("--expect-mini-assets"):
			var spec := KTModels3D._mini_entry(op["id"])
			var mesh: Mesh = load(spec["mesh"]) as Mesh if spec.has("mesh") else null
			# The raised sword and reliquary stand higher than the rest of the miniature.
			_check(mesh != null and mesh.get_aabb().size.y > 1.0 and mesh.get_aabb().size.y < 3.0
				and KTData.load_tex(spec.get("diffuse", "")) != null, op["id"] + " loads a painted TTS miniature")
	_check(operatives[CROSSBOW]["default_weapon_ids"] == ["ci_relic_crossbow", "ci_relic_bolt_pistol", "ci_null_maul"],
		"The crossbow Superior carries the relic pistol as well")
	_check(operatives[INFERNO]["default_weapon_ids"] == ["ci_inferno_pistol", "ci_null_maul"],
		"The inferno Superior uses the alternate loadout")
	_check(int(operatives["ci_abjuror"]["save"]) == 2 and int(operatives["ci_abjuror"]["wounds"]) == 11,
		"The Abjuror has a 2+ save and 11 wounds")
	_check(KTData.load_tex(team["splash"]) != null and KTData.team_mark(TEAM) != null,
		"The team preview and badge load")


func _check_match(mode: String, a: String, b: String, map_id: String) -> void:
	var engine := KTEngine.new(9341)
	engine.start_match(mode, "A", "sharpshooter", "dueller", map_id, {"A": a, "B": b})
	engine.auto_deploy_all()
	var side := "A" if a == TEAM else "B"
	_check(engine.state["sides"][side]["team_id"] == TEAM, "%s setup keeps the selected team" % mode)
	_check(engine.state["phase"] == "INITIATIVE" and engine.state["operatives"].all(func(op): return op["deployed"]),
		"%s setup deploys all operatives" % mode)
	_check(int(engine.state["start_counts"][side]) == 9, "%s setup scores kills against nine operatives" % mode)
	engine.auto_initiative()
	for attempt in 6:
		if engine.state["phase"] != "STRATEGY":
			break
		var turn: String = engine.state["turn_side"]
		if engine.needs_primary_op(turn):
			engine.choose_primary_op(turn, "key")
		else:
			engine.pass_strategy(turn)
	_check(engine.state["phase"] == "FIREFIGHT", "%s setup advances into Firefight" % mode)


func _check_team_picker() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	(main.find_child("PlayAI", true, false) as Button).pressed.emit()
	(main.find_child("Training", true, false) as Button).pressed.emit()
	var own := main.find_child("Team_A_" + TEAM, true, false) as Control
	var opponent := main.find_child("Team_B_" + TEAM, true, false) as Control
	_check(own != null and own.is_visible_in_tree() and opponent != null and opponent.is_visible_in_tree(),
		"Celestian Insidiant is offered in both team-picker columns")
	main.queue_free()
	await process_frame


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print(("PASS: " if ok else "FAIL: ") + message)
