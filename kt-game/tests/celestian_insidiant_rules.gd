extends SceneTree

const TEAM := "IMP-CI"
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var game := KTEngine.new(732)
	game.start_match("hotseat", "A", "sharpshooter", "dueller", KTData.TOMB_WORLD_MAP_ID,
		{"A": TEAM, "B": "CHAOS-PM"})
	_check(game.state["sides"]["A"]["team_id"] == TEAM, "The engine instantiates the selected faction")
	if game.state["sides"]["A"]["team_id"] == TEAM:
		game.auto_deploy_all()
		game.state.merge({"phase": "FIREFIGHT", "tp": 2, "turn_side": "A"}, true)
		game.state["map"]["terrains"] = []
		var leader := _operative(game, "ci_superior_crossbow")
		var target := _operative(game, "ci_warrior")
		var censor := _operative(game, "ci_censor")
		var psyker := _operative(game, "pm_plaguecaster")
		leader["pos"] = Vector2(6, 5)
		censor["pos"] = Vector2(7.5, 5)
		target["pos"] = Vector2(6, 7.5)
		psyker["pos"] = Vector2(12, 5)
		_check(game.has_method("ci_offer"), "Faction interrupts have an engine entry point")
		_check(game.activate_operative(leader["uid"], "engage")["ok"], "The Superior can activate")
		var ap_before := int(leader["ap_left"])
		var mentored := game.execute_target_action(leader["uid"], "ci_soul_mentor", target["uid"])
		_check(mentored["ok"] and target.get("ci_inspired", false) and int(leader["ap_left"]) == ap_before - 1,
			"Soul Mentor costs 1 AP and inspires the selected visible ally")
		_check(not game.execute_target_action(leader["uid"], "ci_soul_mentor", target["uid"])["ok"],
			"The Mentor action is limited to once per turning point")
		game.end_operative_activation()
		game.state["turn_side"] = "A"
		game.activate_operative(censor["uid"], "engage")
		psyker["pos"] = Vector2(10.2, 5)
		var ritual := game.execute_unique_action(censor["uid"], "ci_null_rite")
		_check(ritual["ok"] and int(censor.get("ci_null_radius", 1)) == 2,
			"The Censor can expand its null field by one inch")
		_check(not game.get_usable_ranged_weapons(psyker).any(func(w): return w.get("rules", {}).get("psychic", false)),
			"A nearby psyker cannot use psychic ranged weapons")
		_check(game.get_effective_move_inches(psyker, "reposition") == float(psyker["move_base"]) - 2.0,
			"The expanded null field reduces a nearby enemy's movement")
		_test_embers(game, psyker, leader)
		_test_martyr(game, target, leader)
		_test_strategy(game, psyker)
		_test_pursuit(game, leader, psyker)
		_test_stride()
	print("Celestian Insidiant rules: %d failed" % failures)
	quit(1 if failures else 0)


func _test_embers(game: KTEngine, enemy: Dictionary, ally: Dictionary) -> void:
	var cremator := _operative(game, "ci_cremator")
	cremator["pos"] = Vector2(5, 5)
	var shot := {"kind": "shooting", "attacker_uid": cremator["uid"], "defender_uid": enemy["uid"],
		"weapon": {"id": "ci_hand_flamer_standard"}, "total_damage_dealt": 1}
	game.ci_after_combat(shot)
	_check(game.ci_offer().get("kind") == "embers", "A surviving victim of the hand flamer opens the Embers choice")
	game.ci_resolve_offer("", "skip")
	game.ci_after_combat(shot)
	_check(game.ci_offer().is_empty(), "Skipping Embers does not offer it again for the same shot")
	shot.erase("ci_embers_checked")
	game.ci_after_combat(shot)
	_check(game.ci_resolve_offer(ally["uid"]) and ally.get("ci_inspired", false),
		"A later qualifying impact can still Inspire a nearby ally")


func _test_martyr(game: KTEngine, fallen: Dictionary, ally: Dictionary) -> void:
	fallen["incapacitated"] = true
	fallen["wounds_cur"] = 0
	ally["wounds_cur"] = 3
	game.recalculate_objectives_and_kills()
	_check(game.ci_offer().get("kind") == "martyr", "An Inspired casualty opens Martyrdom")
	_check(game.ci_resolve_offer(ally["uid"], "heal") and int(ally["wounds_cur"]) in [6, 7, 8],
		"An eligible Superior receives the selected D3+2 healing blessing")
	var keeper := _operative(game, "ci_abjuror")
	keeper["pos"] = ally["pos"] + Vector2(1.5, 0)
	_check(game.ci_guardian(ally) == keeper and game.ci_guardian(ally, {"keywords": ["洪流 0″"]}).is_empty(),
		"Guardian can redirect a normal attack and rejects Torrent 0")
	game.ci_claim_guardian(keeper)
	_check(game.ci_guardian(ally).is_empty(), "Guardian is limited to once per turning point")


func _test_strategy(game: KTEngine, enemy: Dictionary) -> void:
	game.state.merge({"phase": "STRATEGY", "turn_side": "A", "active_op_uid": ""}, true)
	game.state["sides"]["A"]["cp"] = 0
	var denuncia := _operative(game, "ci_denuncia")
	denuncia["pos"] = Vector2(6, 4)
	denuncia["ci_inspired"] = true
	var mortisanctus := _operative(game, "ci_mortisanctus")
	mortisanctus["pos"] = Vector2(6, 6)
	var result := game.use_strategic_ploy("A", "ci_suspicion", enemy["uid"])
	_check(result["ok"] and int(enemy.get("ci_suspicion", {}).get("A", 0)) == 2
		and int(game.state["sides"]["A"]["cp"]) == 0, "Inspired Denuncia makes an in-range Suspicion choice free")
	game.state["turn_side"] = "A"
	_check(game.ci_issue_ultimatum("A", enemy["uid"])["ok"] and game.ci_offer().get("side") == "B"
		and game.ci_resolve_offer("", "reject") and mortisanctus.has("ci_oath_accepted") and not mortisanctus["ci_oath_accepted"],
		"The opposing player can reject the Mortisanctus challenge")


func _test_pursuit(game: KTEngine, leader: Dictionary, enemy: Dictionary) -> void:
	game.state.merge({"phase": "FIREFIGHT", "turn_side": "A", "active_op_uid": ""}, true)
	for op: Dictionary in game.state["operatives"]:
		op["deployed"] = op in [leader, enemy]
	leader.merge({"ci_inspired": false, "ready": true, "pos": Vector2(5, 5)}, true)
	enemy["pos"] = Vector2(11, 5)
	game.activate_operative(leader["uid"], "engage")
	var reservation := game.execute_unique_action(leader["uid"], "ci_charge_pursuit")
	_check(reservation["ok"] and not leader["ci_inspired"] and game.get_effective_move_inches(leader, "charge") == 9.0,
		"The Superior may reserve free Pursuit for the charge that Inspires her")
	var waypoints: Array[Vector2] = [leader["pos"], Vector2(9, 5)]
	var charge := game.execute_move(leader["uid"], "charge", waypoints)
	_check(charge["ok"] and leader["ci_inspired"] and int(game.state["sides"]["A"]["cp"]) == 0
		and "ci_pursuit" in game.state["sides"]["A"]["used_ploys_tp"],
		"The legal charge Inspires the Superior before the reserved ploy is committed")


func _test_stride() -> void:
	var game := KTEngine.new(947)
	game.start_match("hotseat", "A", "sharpshooter", "dueller", KTData.DEFAULT_MAP_ID, {"A": TEAM})
	game.auto_deploy_all()
	game.state.merge({"phase": "FIREFIGHT", "tp": 2, "turn_side": "A"}, true)
	game.state["map"]["terrains"] = []
	var active := _operative(game, "ci_censor")
	var fallen := _operative(game, "ci_warrior")
	var runner := _operative(game, "ci_denuncia")
	for op: Dictionary in game.state["operatives"]:
		op["deployed"] = op in [active, fallen, runner]
	active["pos"] = Vector2(4, 5)
	fallen["pos"] = Vector2(7, 8)
	runner["pos"] = Vector2(7, 5)
	game.activate_operative(active["uid"], "engage")
	var ap := int(active["ap_left"])
	fallen.merge({"ci_inspired": true, "wounds_cur": 0, "incapacitated": true}, true)
	game.recalculate_objectives_and_kills()
	var chosen := game.ci_resolve_offer(runner["uid"], "dash")
	_check(chosen and game.begin_kasrkin_followup(runner["uid"])["ok"],
		"Stride opens a temporary free movement for the blessed ally")
	var away: Array[Vector2] = [runner["pos"], Vector2(7, 3.5)]
	var toward: Array[Vector2] = [runner["pos"], Vector2(7, 7)]
	_check(not game.execute_move(runner["uid"], "dash", away)["ok"], "Stride rejects a landing farther from the casualty")
	_check(game.execute_move(runner["uid"], "dash", toward)["ok"] and game.state["active_op_uid"] == active["uid"]
		and int(active["ap_left"]) == ap and game.kasrkin_free_action().is_empty(),
		"Stride restores the suspended activation and its AP after a legal move")


func _operative(game: KTEngine, id: String) -> Dictionary:
	for op: Dictionary in game.state["operatives"]:
		if op["op_id"] == id:
			return op
	return {}


func _check(ok: bool, message: String) -> void:
	if ok:
		print("PASS: " + message)
	else:
		failures += 1
		printerr("FAIL: " + message)
