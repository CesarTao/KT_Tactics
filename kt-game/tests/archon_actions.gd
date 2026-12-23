extends SceneTree

const TEAM := "XEN-HOA"
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var engine := KTEngine.new(1731)
	_check(TEAM in KTData.PLAYABLE_TEAM_IDS, "Hand of the Archon is playable")
	if TEAM not in KTData.PLAYABLE_TEAM_IDS:
		quit(1)
		return
	engine.start_match("hotseat", "A", "sharpshooter", "dueller", KTData.DEFAULT_MAP_ID, {"A": TEAM})
	engine.auto_deploy_all()
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "A"
	var leader: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"].begins_with("hoa_archsybarite"))[0]
	var foe: Dictionary = engine.state["operatives"].filter(func(op): return op["side"] == "B")[0]
	_check(engine.activate_operative(leader["uid"], "engage")["ok"], "Leader activates")
	foe["wounds_cur"] = 1
	engine.complete_operative_action(leader)
	_check(leader.get("hoa_pain", 0) == 1, "Injuring an enemy generates one pain token")
	foe["wounds_max"] = 12
	foe["wounds_cur"] = 0
	foe["incapacitated"] = true
	engine.complete_operative_action(leader)
	_check(leader.get("hoa_pain", 0) == 3, "Incapacitating a twelve-wound enemy generates two pain tokens")
	while not engine.hoa_offer().is_empty():
		engine.resolve_hoa_offer()
	_check(engine.use_hoa_invigoration(leader["uid"], "apl"), "Dark Hatred spends a pain token")
	_check(not engine.use_hoa_invigoration(leader["uid"], "apl"), "The second non-Sensory invigoration is disallowed")
	_check(engine.spend_hoa_pain(leader["uid"], true), "Sensory is available separately")
	var agent: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == "hoa_agent")[0]
	agent["hoa_pain"] = 1
	_check(not engine.spend_hoa_pain(agent["uid"], true), "Changing operatives cannot bypass the Sensory limit")
	_check(_next_activation_resets_sensory(engine, agent["uid"]), "The next activation resets the Sensory limit")
	_check_setup_choices()
	_check_chain_and_refined()
	print("Hand of the Archon actions: %d failed" % failures)
	quit(1 if failures else 0)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print(("PASS: " if ok else "FAIL: ") + message)


func _next_activation_resets_sensory(engine: KTEngine, uid: String) -> bool:
	engine.end_operative_activation()
	engine.state["turn_side"] = "A"
	return engine.activate_operative(uid, "engage")["ok"] and engine.spend_hoa_pain(uid, true)


func _check_setup_choices() -> void:
	var engine := KTEngine.new(1731)
	engine.start_match("hotseat", "A", "sharpshooter", "dueller", KTData.DEFAULT_MAP_ID, {"A": TEAM})
	engine.choose_drop_zone(false)
	for _index in range(2):
		var side := engine.setup_side()
		engine.confirm_roster(side, engine.default_roster(side), "adrenalight")
	engine.confirm_roster_reveal()
	var targets := engine.hoa_omen_choices("A")
	var own_target: String = targets[0]["uid"]
	_check(not targets.any(func(entry): return str(entry["uid"]).ends_with("_hoa_skysplinter")),
		"Presage prohibits selecting the Skysplinter himself")
	for _index in range(2):
		var side := engine.setup_side()
		var opts := {"hoa_omen": own_target} if side == "A" else {}
		_check(engine.confirm_equipment(side, [], opts)["ok"], "The equipment stage accepts a legal Presage selection")
	_check(engine.state["phase"] == "EQUIPMENT_REVEAL" and engine.state["sides"]["A"]["hoa_omen_target"] == own_target,
		"Presage is committed before the equipment reveal")
	engine.auto_deploy_all()
	engine.auto_initiative()
	var offer := engine.hoa_offer()
	_check(offer.get("kind") == "adrenalight" and not engine.resolve_hoa_offer(),
		"The selected combat drug calls for an operative at the ready step")
	if not offer.is_empty():
		var pick: String = offer["choices"][0]
		_check(engine.resolve_hoa_offer(pick) and int(engine.get_op(pick).get("hoa_pain", 0)) == 1,
			"Adrenalight grants one token to the chosen operative")


func _check_chain_and_refined() -> void:
	var engine := KTEngine.new(191)
	engine.start_match("hotseat", "A", "sharpshooter", "dueller", KTData.DEFAULT_MAP_ID, {"A": TEAM})
	engine.auto_deploy_all()
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "B"
	engine.state["map"]["terrains"] = []
	engine.state["sides"]["A"]["equipment"] = ["hoa_chain_trap", "hoa_refined"]
	var trapper: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == "hoa_agent")[0]
	var enemy: Dictionary = engine.state["operatives"].filter(func(op): return op["side"] == "B")[0]
	trapper["pos"] = Vector2(10.0, 10.0)
	enemy["pos"] = Vector2(11.1, 10.0)
	engine.activate_operative(enemy["uid"], "engage")
	var path: Array[Vector2] = [enemy["pos"], Vector2(13.5, 10.0)]
	var held := engine.execute_move(enemy["uid"], "fall_back", path)
	_check(held.get("pending", false) and int(enemy["ap_left"]) == int(enemy["apl_base"]), "Chain Snare offers an interruption before AP is spent")
	_check(engine.resolve_hoa_chain(false)["ok"] and enemy["pos"] == path[-1], "Declining the trap resumes the original move")
	_check(engine.pop_undo(), "The resumed move can be undone")
	if not engine.hoa_chain_offer().is_empty():
		engine.resolve_hoa_chain(false)
	else:
		var retry := engine.execute_move(enemy["uid"], "fall_back", path)
		_check(retry.get("pending", false), "Undo leaves the chain-snare offer available on a retry")

	var rifle: Dictionary = trapper["weapons"].filter(func(weapon): return weapon["id"] == "hoa_splinter_rifle")[0]
	var refined := engine.apply_hoa_refined(trapper, rifle)
	_check(refined.get("normal_dmg", 0) == int(rifle["normal_dmg"]) + 1 and not rifle.has("hoa_refined"),
		"Refined Poison changes only the selected profile copy")
