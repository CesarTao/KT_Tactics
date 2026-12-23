extends SceneTree

var failures := 0
var rng := RandomNumberGenerator.new()


func _initialize() -> void:
	rng.seed = 40
	_test_rolls_and_ploys()
	_test_melee()
	_test_stinger()
	_test_painbringer_and_tax()
	print("Hand of the Archon combat: %d failed" % failures)
	quit(failures)


func _op(uid: String, side: String, x: float) -> Dictionary:
	return {"uid": uid, "side": side, "team_id": "XEN-HOA", "op_id": "hoa_agent", "name": uid,
		"pos": Vector2(x, 4), "base_radius": 0.55, "wounds_max": 8, "wounds_cur": 8,
		"deployed": true, "save": 4, "incapacitated": false}


func _state(att: Dictionary, def: Dictionary) -> Dictionary:
	return {"tp": 1, "sides": {
		"A": {"team_id": "XEN-HOA", "active_ploys": [], "cp": 2, "used_ploys_tp": []},
		"B": {"team_id": "XEN-HOA", "active_ploys": [], "cp": 2, "used_ploys_tp": []}},
		"map": {"terrains": []}, "operatives": [att, def], "active_op_uid": att["uid"]}


func _weapon(id: String, rules := {}) -> Dictionary:
	return {"id": id, "name": id, "attacks": 4, "hit": 3, "normal_dmg": 3, "crit_dmg": 4, "rules": rules}


func _test_rolls_and_ploys() -> void:
	var att := _op("A_1", "A", 3)
	var def := _op("B_1", "B", 9)
	att["hoa_pain"] = 2
	att["hoa_darkness_target"] = def["uid"]
	def["wounds_cur"] = 7
	var state := _state(att, def)
	state["sides"]["A"]["active_ploys"] = ["无情施虐者"]
	state["sides"]["B"]["active_ploys"] = ["夜之住民"]
	state["sides"]["A"]["hoa_omen_target"] = att["uid"]
	var session := KTCombat.create_shooting_session(att, def, _weapon("hoa_splinter_rifle"), {"raw_cover": "standard"}, state, rng, false, true)
	_check(session["auto_attack_normals"] == 1 and session["rules"].get("balanced", false), "Rifle retains Accurate and a hurt target activates Sadists")
	KTCombat.roll_shooting_pool(session, rng)
	session["atk_dice"] = [{"val": 1}, {"val": 2}, {"val": 2}]
	_check(KTCombat.reroll_options(session, "atk_dice", state).has("hoa_omen"), "Allied Omen enables rerolls of ones")
	_check(not KTCombat.reroll_combat_dice(session, "atk_dice", [0, 1], "hoa_sensory", state, rng)["ok"], "Sensory cannot combine dice of different faces")
	_check(KTCombat.reroll_combat_dice(session, "atk_dice", [1, 2], "hoa_sensory", state, rng)["ok"], "Sensory may reroll two same-face dice")
	_check(att["hoa_pain"] == 1 and not KTCombat.reroll_options(session, "atk_dice", state).has("hoa_sensory"), "Sensory spends one token and marks its own use")
	var paid: Array = []
	session["hoa_ploy_cost"] = func(_side: String, _id: String): return 2
	session["hoa_use_ploy"] = func(side: String, id: String):
		paid.append([side, id])
		return true
	_check(KTCombat.reroll_combat_dice(session, "atk_dice", [0], "hoa_prey", state, rng)["ok"] and paid == [["A", "hoa_prey"]], "Prey routes the paid ploy for the eligible shooter")
	session["atk_dice"] = [{"val": 3}]
	session["hoa_darkness_selected"] = true
	KTCombat.lock_in_shooting_attacks(session, state, rng, true)
	_check(session["retained_atk"]["crits"] == 1 and not att.has("hoa_darkness_target"), "Darkness converts a hit and consumes its target")
	KTCombat.roll_shooting_pool(session, rng)
	_check(KTCombat.reroll_options(session, "def_dice", state).has("hoa_dwellers"), "Dwellers enables a defence reroll beyond two inches with terrain interposed")
	state["sides"]["B"]["hoa_omen_target"] = att["uid"]
	var cursed := KTCombat.create_shooting_session(att, def, _weapon("test"), {}, state, rng, false, true)
	cursed["attack_dice_count"] = 50
	KTCombat.roll_shooting_pool(cursed, rng)
	_check(cursed["atk_dice"].any(func(die: Dictionary): return die.get("rerolled", false)), "Enemy Omen immediately rerolls sixes")


func _test_melee() -> void:
	var att := _op("A_2", "A", 3)
	var def := _op("B_2", "B", 4.2)
	var state := _state(att, def)
	state["sides"]["A"]["equipment"] = ["hoa_blades", "hoa_coating"]
	state["sides"]["A"]["active_ploys"] = ["刀艺师", "无情施虐者"]
	state["sides"]["B"]["active_ploys"] = ["无情施虐者"]
	att["wounds_cur"] = 7
	def["wounds_cur"] = 7
	def["op_id"] = "hoa_flayer"
	var blades := _weapon("hoa_blade_set", {"lash": true, "flay": true})
	var duel := KTCombat.create_melee_session(att, def, blades, blades, state, rng, true)
	_check(duel["att"]["weapon"]["attacks"] == 5 and blades["attacks"] == 4, "Blades adds one attack without mutating the profile")
	_check(duel["att"]["rules"].get("rending", false) and duel["att"]["rules"].get("balanced", false)
		and not duel["def"]["rules"].get("balanced", false), "Blade Artists and Sadists use the right melee contexts")
	duel["att"]["hoa_coating"] = true
	KTCombat.roll_melee_pool(duel, state, rng)
	KTCombat.roll_melee_pool(duel, state, rng)
	_check(duel["att"]["lethal_thresh"] == 5 and state["sides"]["A"]["hoa_coating_used"] == 1, "Coating applies and spends one use when rolled")
	duel["att"]["rolls"] = [{"val": 6}, {"val": 5}]
	duel["def"]["rolls"] = [{"val": 6}, {"val": 6}, {"val": 4}]
	KTCombat.pass_melee_reroll(duel, "att", state)
	KTCombat.pass_melee_reroll(duel, "def", state)
	var parry := KTCombat.execute_melee_step(duel, "parry_crit", state, rng, false, true, 1)
	_check(parry["removed"] == 2 and duel["def"]["crits"] == 1 and duel["def"]["normals"] == 0, "Lash can remove one critical and one normal")
	KTCombat.execute_melee_step(duel, "strike_crit", state, rng)
	KTCombat.execute_melee_step(duel, "strike_crit", state, rng)
	_check(def["wounds_cur"] == 4 and duel.get("hoa_flay_uids", []).has("A_2"), "Flayer reduces die damage and the first critical strike emits its reward hook")


func _test_stinger() -> void:
	var att := _op("A_3", "A", 1)
	var first := _op("B_3", "B", 9)
	var second := _op("B_4", "B", 11.5)
	var third := _op("A_4", "A", 14)
	for target in [first, second, third]:
		target["wounds_cur"] = 1
	var state := _state(att, first)
	state["operatives"].append_array([second, third])
	var shot := KTCombat.create_shooting_session(att, first, _weapon("hoa_stinger_pistol", {"stinger": true}), {}, state, rng, false, true)
	shot["atk_dice"] = [{"val": 6}]
	KTCombat.lock_in_shooting_attacks(shot, state, rng, true)
	KTCombat.finalize_shooting_resolution(shot, state, rng)
	_check(first["incapacitated"] and second["incapacitated"] and third["incapacitated"] and third["killed_by"] == "A_3",
		"Stinger propagates from subsequent casualties and includes friendlies")


func _test_painbringer_and_tax() -> void:
	var att := _op("A_5", "A", 1)
	var def := _op("B_5", "B", 8)
	def["hoa_drug"] = "painbringer"
	var state := _state(att, def)
	var shot := KTCombat.create_shooting_session(att, def, _weapon("test", {"piercing": 3}), {}, state, rng, false, true)
	KTCombat.roll_shooting_pool(shot, rng)
	shot["atk_dice"] = [{"val": 5, "id": 0}]
	var charged: Array = []
	shot["hoa_ploy_cost"] = func(_side: String, _id: String): return 2
	shot["hoa_commit_ploy_payment"] = func(side: String, id: String, base: int): charged.append([side, id, base])
	_check(KTCombat.reroll_combat_dice(shot, "atk_dice", [0], "cp", state, rng)["ok"] and state["sides"]["A"]["cp"] == 0
		and charged == [["A", "command_reroll", 1]], "Command Reroll pays and reports the scheme-adjusted cost")
	shot["atk_dice"] = [{"val": 5}]
	var result := KTCombat.shooting_forecast(shot, state)
	_check(is_equal_approx(float(result["damage"]), 17.0 / 6.0), "Forecast considers Painbringer's one-in-six reduction")
	var replay := RandomNumberGenerator.new()
	var seed_value := 0
	while true:
		replay.seed = seed_value
		if replay.randi_range(1, 6) == 6:
			break
		seed_value += 1
	rng.seed = seed_value
	KTCombat.lock_in_shooting_attacks(shot, state, rng, true)
	KTCombat.finalize_shooting_resolution(shot, state, rng)
	_check(def["wounds_cur"] == 6, "Painbringer reduces qualifying damage on a six")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
	print(("PASS: " if ok else "FAIL: ") + label)
