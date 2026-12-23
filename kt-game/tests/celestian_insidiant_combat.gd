extends SceneTree

var failures := 0
var rng := RandomNumberGenerator.new()


func _initialize() -> void:
	rng.seed = 452
	var sister := _operative("A1", "A", "IMP-CI", "ci_warrior", Vector2(4, 4))
	var target := _operative("B1", "B", "CHAOS-PM", "pm_malignant_plaguecaster", Vector2(5, 4))
	target["keywords"] = ["混沌", "灵能者"]
	var board := {
		"operatives": [sister, target], "map": {"terrains": []}, "tp": 1,
		"sides": {
			"A": {"team_id": "IMP-CI", "active_ploys": ["毅然怒火", "苦难与牺牲", "神圣韧性"], "cp": 2},
			"B": {"team_id": "CHAOS-PM", "active_ploys": [], "cp": 2},
		},
	}
	sister["ci_inspired"] = true
	sister["ci_fury"] = true
	sister["wounds_cur"] = 8
	target["ci_suspicion"] = {"A": 1}
	var gun := _weapon("ci_crossbow", {"anti_psyker": true, "rending": true, "devastating": 1, "piercing_crits": 1})
	var shot := KTCombat.create_shooting_session(sister, target, gun, {}, board, rng)
	_check(shot["rules"].get("severe", false), "Inspiration grants Severe")
	_check(shot["rules"].get("ceaseless", false), "Wrath grants Ceaseless")
	_check(shot["rules"].get("balanced", false), "Suffering & Sacrifice grants Balanced to a wounded operative")
	_check(shot["rules"].get("punishing", false), "Suspicion grants Punishing")
	_check(shot["lethal_thresh"] == 5 and shot["crit_dmg"] == 6, "Anti-Psyker and Inspired Strikes modify the Warrior's weapon")
	shot["atk_dice"] = [{"val": 3}, {"val": 4}, {"val": 1}]
	KTCombat.lock_in_shooting_attacks(shot, board, rng)
	_check(shot["retained_atk"] == {"crits": 1, "normals": 1, "devastating_mw": 1}
			and shot["def_total"] == 2, "Severe blocks Punishing/Rending only, allowing Devastating and Piercing Crits")
	var enemy_gun := _weapon("enemy_gun", {})
	var incoming := KTCombat.create_shooting_session(target, sister, enemy_gun, {}, board, rng)
	KTCombat.lock_in_shooting_attacks(incoming, board, rng)
	_check(KTCombat.reroll_options(incoming, "def_dice", board).has("ci_wrath"), "Wrathful Determination rerolls a defence die")
	var blade := _weapon("psy_blade", {"psychic": true, "shock": true, "lethal": 4})
	var duel := KTCombat.create_melee_session(target, sister, blade, _weapon("ci_null_maul", {}), board, rng, true)
	_check(duel["att"]["rules"].is_empty() and duel["att"]["normal_dmg"] == 3
			and duel["att"]["crit_dmg"] == 4, "Witch Hunter aura strips psychic melee rules and caps damage")
	sister["op_id"] = "ci_mortisanctus"
	sister["ci_oath_target"] = target["uid"]
	sister["ci_oath_accepted"] = true
	var sword := _weapon("ci_broadsword", {"brutal": true})
	duel = KTCombat.create_melee_session(target, sister, blade, sword, board, rng, true)
	_check(duel["def"]["weapon"]["attacks"] == 5, "Accepted Ultimatum improves Mortisanctus' broadsword")
	sister["ci_oath_accepted"] = false
	duel = KTCombat.create_melee_session(target, sister, blade, sword, board, rng, true)
	_check(duel["att"]["weapon"]["attacks"] == 3, "Refused Ultimatum removes an enemy attack")
	_finish_rolls(duel, board, [4, 3, 2], [6, 3, 3, 2])
	_check(duel["turn"] == "defender" and duel["opening_parries"] == ["defender"], "Mortisanctus can parry before the normal order")
	KTCombat.execute_melee_step(duel, "parry_crit", board, rng)
	_check(duel["turn"] == "attacker" and duel["opening_parries"].is_empty(), "Normal order resumes after the opening parry")
	_check_relic_and_glory(sister, target, board)
	_check_faith(sister, target, board)
	print("Celestian Insidiant combat: %d failed" % failures)
	quit(1 if failures else 0)


func _check_relic_and_glory(sister: Dictionary, target: Dictionary, board: Dictionary) -> void:
	sister["op_id"] = "ci_abjuror"
	sister["wounds_cur"] = 3
	target["wounds_cur"] = 4
	board["sides"]["A"]["equipment"] = ["ci_relic"]
	board["sides"]["A"]["cp"] = 2
	var shield := _weapon("ci_shield_defensive", {"shield": true})
	var duel := KTCombat.create_melee_session(target, sister, _weapon("enemy", {}), shield, board, rng, true)
	duel["ci_human_choices"] = true
	_finish_rolls(duel, board, [6, 4, 4, 4], [6, 5, 5, 5])
	KTCombat.execute_melee_step(duel, "strike_crit", board, rng)
	_check(duel.get("ci_offer", {}).get("kind") == "ci_relic" and sister["wounds_cur"] == 3,
		"Saintly Relics offer interrupts a strike before damage")
	KTCombat.resolve_ci_decision(duel, "skip", board, rng)
	_check(duel.get("ci_offer", {}).get("kind") == "ci_martyrs_glory" and sister["uid"] in board.get("ci_delayed_martyrs", []),
		"Martyr's Glory opens before the casualty is processed")
	KTCombat.resolve_ci_decision(duel, "strike_crit", board, rng)
	_check(duel["step"] == "resolved" and target["incapacitated"] and target["killed_by"] == sister["uid"]
		and sister["ci_inspired"] and not sister["uid"] in board["ci_delayed_martyrs"], "Martyr's Glory resolves the last strike and releases the casualty")
	sister["incapacitated"] = false
	sister["wounds_cur"] = 9
	target["incapacitated"] = false
	target["wounds_cur"] = 9
	var attack := _weapon("enemy_gun", {"devastating": 3})
	var shot := KTCombat.create_shooting_session(target, sister, attack, {}, board, rng)
	shot["ci_human_choices"] = true
	shot["atk_dice"] = _dice([6, 6, 1, 1])
	KTCombat.lock_in_shooting_attacks(shot, board, rng)
	shot["def_dice"] = _dice([6, 6, 6])
	KTCombat.finalize_shooting_resolution(shot, board, rng)
	_check(shot.get("ci_offer", {}).get("data", {}).get("dmg") == 3, "Relics can interrupt a single Devastating attack die")
	_seed_for_six()
	KTCombat.resolve_ci_decision(shot, "use", board, rng)
	_check(shot["step"] == "resolved" and sister["wounds_cur"] == 6 and board["sides"]["A"].get("ci_relic_blocks") == 1,
		"Relics ignore at most one attack die per action on a successful roll")


func _check_faith(sister: Dictionary, target: Dictionary, board: Dictionary) -> void:
	var nearby := _operative("B2", "B", "CHAOS-PM", "pm_warrior", Vector2(4, 5))
	nearby["wounds_cur"] = 1
	board["operatives"].append(nearby)
	sister["op_id"] = "ci_superior_crossbow"
	board["sides"]["A"]["cp"] = 0
	var duel := KTCombat.create_melee_session(sister, target, _weapon("ci_null_maul", {}), _weapon("enemy", {}), board, rng, true)
	duel["ci_human_choices"] = true
	_finish_rolls(duel, board, [6, 5, 5, 5], [4, 4, 4, 4])
	KTCombat.execute_melee_step(duel, "strike_crit", board, rng)
	_check(duel.get("ci_offer", {}).get("kind") == "ci_faith_and_fury", "Holy Example enables Faith & Fury without CP")
	KTCombat.resolve_ci_decision(duel, "use", board, rng)
	KTCombat.resolve_ci_decision(duel, nearby["uid"], board, rng)
	_check(nearby["incapacitated"] and nearby["killed_by"] == sister["uid"] and sister["ci_exemplar_tp"] == 1
		and duel["turn"] == "defender", "Faith & Fury resolves visible collateral and resumes the fight")


func _finish_rolls(duel: Dictionary, board: Dictionary, attack_faces: Array, defence_faces: Array) -> void:
	KTCombat.roll_melee_pool(duel, board, rng)
	KTCombat.roll_melee_pool(duel, board, rng)
	duel["att"]["rolls"] = _dice(attack_faces)
	duel["def"]["rolls"] = _dice(defence_faces)
	KTCombat.pass_melee_reroll(duel, "att", board)
	KTCombat.pass_melee_reroll(duel, "def", board)


func _dice(faces: Array) -> Array:
	return faces.map(func(face: int) -> Dictionary: return {"val": face})


func _seed_for_six() -> void:
	for seed_value in range(100):
		rng.seed = seed_value
		if rng.randi_range(1, 6) == 6:
			rng.seed = seed_value
			return


func _operative(uid: String, side: String, team: String, role: String, pos: Vector2) -> Dictionary:
	return {"uid": uid, "side": side, "team_id": team, "op_id": role, "name": uid, "pos": pos,
		"base_radius": 0.6, "deployed": true, "incapacitated": false, "wounds_max": 9, "wounds_cur": 9,
		"order": "engage", "save": 3, "keywords": []}


func _weapon(id: String, rules: Dictionary) -> Dictionary:
	return {"id": id, "name": id, "kind": "melee", "attacks": 4, "hit": 3,
		"normal_dmg": 4, "crit_dmg": 5, "rules": rules}


func _check(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		failures += 1
