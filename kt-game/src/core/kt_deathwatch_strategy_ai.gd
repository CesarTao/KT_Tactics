extends RefCounted
## Local strategy selection. Legality and resource changes stay in KTEngine.

const PREFERRED_CP_LIMIT := 3


static func decide(engine: KTEngine, side: String, intent: Dictionary = {}) -> Dictionary:
	var pass_step := {"kind": "pass_strategy"}
	if not engine._is_strategy_turn(side) or engine.needs_primary_op(side):
		return pass_step
	var enemy := "B" if side == "A" else "A"
	var tp: int = engine.state["tp"]
	var cp: int = engine.state["sides"][side]["cp"]
	var options := engine.get_strategic_ploy_options(side)
	var own_ploys := _used_ploy_count(options)
	var enemy_ploys := _used_ploy_count(engine.get_strategic_ploy_options(enemy))
	var minimum_ploys := maxi(0, enemy_ploys - 1)
	var needs_ploy := own_ploys < minimum_ploys
	var excess_cp := cp > PREFERRED_CP_LIMIT
	var final_tp := tp >= 4
	var budget := {
		"turning_point": tp,
		"own_ploys": own_ploys,
		"enemy_ploys": enemy_ploys,
		"minimum_ploys": minimum_ploys,
		"cp_before": cp,
		"cp_after": cp,
	}
	if tp == 1 and not needs_ploy and not excess_cp:
		return _with_budget(pass_step, budget, "opening_reserve", "目前已满足战略计谋数量和 CP 目标，首回合保留交战资源。")

	var legal: Array[Dictionary] = []
	var unaffordable := false
	for option: Dictionary in options:
		if option["used"] or not option.get("can_use", true):
			continue
		if int(option["cost"]) > cp:
			unaffordable = true
		else:
			legal.append(option)

	var friends: Array[Dictionary] = []
	var foes: Array[Dictionary] = []
	for op: Dictionary in engine.state["operatives"]:
		if engine._on_board(op):
			(friends if op["side"] == side else foes).append(op)

	var scrambler := engine.deathwatch_scrambler(side)
	var can_disrupt: bool = tp > 1 and foes.size() > 1 and not scrambler.get("used", true)
	var long_vigil := 0.0
	var shield := 0.0
	var no_fear := 0.0
	var attacks := {"conceal": 0.0, "engage": 0.0}
	var disruption := 0.0
	var disrupt_uid := ""
	var threatening := {}
	for foe: Dictionary in foes:
		var threat := 0.0
		var vigil_exposure := 0.0
		var shield_exposure := 0.0
		for friend: Dictionary in friends:
			var urgency := _importance(engine, friend, intent)
			var incoming := _ranged_threat(foe, friend, engine.state)
			if incoming["strength"] > 0.0:
				var shot_weight := clampf(float(incoming["strength"]) / 8.0, 0.45, 1.3) * urgency
				if KTGeometry.wholly_in_territory(friend, side, engine.state):
					vigil_exposure = maxf(vigil_exposure, shot_weight)
				if incoming["heavy"] and KTGeometry.wholly_in_territory(friend, enemy, engine.state):
					shield_exposure = maxf(shield_exposure, shot_weight)
			var outgoing := _ranged_threat(friend, foe, engine.state)
			var exchange := maxf(outgoing["strength"], _melee_threat(engine, friend, foe))
			if exchange >= 4.0:
				var order: String = foe["order"]
				var uid: String = friend["uid"]
				var key := "%s/%s" % [uid, order]
				threatening[key] = maxf(threatening.get(key, 0.0), clampf(exchange / 7.0, 0.5, 1.45))
			if can_disrupt and foe["uid"] in scrambler["targets"]:
				var melee := _melee_threat(engine, foe, friend)
				threat = maxf(threat, maxf(incoming["strength"], melee) * urgency)
		long_vigil += vigil_exposure
		shield += shield_exposure
		if threat > disruption:
			disruption = threat
			disrupt_uid = foe["uid"]
	if disruption >= 5.0:
		var action := {"kind": "scrambler", "uid": scrambler["source_uid"], "target_uid": disrupt_uid}
		return _with_budget(action, budget, "scrambler", "延后有直接威胁的敌方特工。干扰器无需 CP，不计入战略计谋数量。")

	if legal.is_empty():
		if unaffordable:
			return _with_budget(pass_step, budget, "insufficient_cp", "其余可用的战略计谋所需 CP 超过当前余额。")
		return _with_budget(pass_step, budget, "no_legal_ploy", "本回合暂无剩余可用的战略计谋。")

	if not (needs_ploy or excess_cp or final_tp) and own_ploys > enemy_ploys:
		return _with_budget(pass_step, budget, "preserve_reserve", "已达到战略计谋数量目标，保留 CP 供交战阶段使用。")

	for key: String in threatening:
		attacks[key.get_slice("/", 1)] += threatening[key]
	for friend: Dictionary in friends:
		var wounds: int = friend["wounds_cur"]
		var max_wounds: int = friend["wounds_max"]
		var can_heal := engine._cuff_available(friend, true) and (wounds + 2) * 2 >= max_wounds
		if wounds * 2 < max_wounds and not can_heal:
			no_fear += _importance(engine, friend, intent)

	# Rank usual plays by expected impact. Under a budget constraint, smaller benefits still
	# decide between the legal options that would otherwise rank below the threshold.
	var evaluations := {
		"dw_long_vigil": [long_vigil, 1.65, 30.0],
		"dw_shield": [shield, 1.15, 30.0],
		"know_no_fear": [no_fear, 1.15, 20.0],
		"dw_mission_conceal": [attacks["conceal"], 1.6, 10.0],
		"dw_mission_engage": [attacks["engage"], 1.6, 10.0],
	}
	var best_value := -1.0
	var best := {}
	for option: Dictionary in legal:
		var cost: int = option["cost"]
		var evidence: Array = evaluations[option["id"]]
		var minimum: float = evidence[1]
		if final_tp:
			minimum = 0.65 if cp > cost else 0.9
		var useful: bool = evidence[0] >= minimum
		var value: float = float(evidence[0]) + (float(evidence[2]) if useful else 0.0)
		if not needs_ploy and not excess_cp and (not useful or (not final_tp and cost > 0 and cost == cp and value < 32.5)):
			continue
		if value > best_value:
			best_value = value
			best = option
	if best.is_empty():
		return _with_budget(pass_step, budget, "no_worthwhile_ploy",
			"剩余计谋的预期收益不足，保留 CP 供本回合交战使用。" if final_tp else "剩余计谋的收益不足以动用预留的交战 CP。")
	budget["cp_after"] = cp - int(best["cost"])
	var action := {"kind": "strategy_ploy", "id": best["id"]}
	if needs_ploy:
		return _with_budget(action, budget, "ploy_floor", "缩小战略计谋数量差距，目标是己方至多落后对手一项。")
	if excess_cp:
		return _with_budget(action, budget, "cp_limit", "优先为本回合安排仍可用的战略计谋，尽量将交战前的 CP 降至 3。")
	if final_tp:
		return _with_budget(action, budget, "final_turn_value", "最后一回合使用当前预计能生效的战略计谋。")
	return _with_budget(action, budget, "useful_ploy", "当前局面预计能受益于此计谋，且开支符合 CP 预留。")


static func _used_ploy_count(options: Array[Dictionary]) -> int:
	# Some ploys have multiple versions, such as Combat Doctrine and Mission Tactics.
	var used_keys := {}
	for option: Dictionary in options:
		if option["used"]:
			used_keys[option["ploy_key"]] = true
	return used_keys.size()


static func _with_budget(action: Dictionary, budget: Dictionary, reason: String, detail: String) -> Dictionary:
	budget["reason"] = reason
	budget["detail"] = detail
	action["cp_budget"] = budget
	return action


static func _ranged_threat(attacker: Dictionary, target: Dictionary, state: Dictionary) -> Dictionary:
	var firing := attacker.duplicate()
	firing["order"] = "engage"
	var strongest := 0.0
	var heavy := false
	for weapon: Dictionary in attacker["weapons"]:
		if weapon["kind"] != "ranged":
			continue
		var shot := KTGeometry.evaluate_shot(firing, target, weapon, state)
		if not shot["valid"]:
			continue
		var strength := float(weapon["attacks"]) * (7.0 - float(weapon["hit"])) / 6.0 * float(weapon["normal_dmg"])
		strength *= 0.68 if shot["obscured"] else 1.0
		strength *= 0.78 if shot["cover"] != "none" else 1.0
		strongest = maxf(strongest, strength)
		heavy = heavy or int(weapon["normal_dmg"]) >= 4
	return {"strength": strongest, "heavy": heavy}


static func _melee_threat(engine: KTEngine, op: Dictionary, target: Dictionary) -> float:
	var origin: Vector2 = op["pos"]
	var dest: Vector2 = target["pos"]
	var contact := float(op["base_radius"]) + float(target["base_radius"]) + 0.45
	var limit := engine.get_effective_move_inches(op, "charge")
	if origin.distance_to(dest) > limit + contact:
		return 0.0
	var danger := 0.0
	for weapon: Dictionary in op["weapons"]:
		if weapon["kind"] == "melee":
			danger = maxf(danger, float(weapon["attacks"]) * (7.0 - float(weapon["hit"])) / 6.0 * float(weapon["normal_dmg"]))
	if danger <= 0.0:
		return 0.0
	var engaged := KTGeometry.is_in_enemy_control_range(op, origin, engine.state)
	if not engaged.is_empty():
		return danger * 0.85 if engaged.has(target) else 0.0
	if engine._op_apl(op) < 2:
		return 0.0
	var direction := (dest - origin).normalized()
	var mobile := KTCombat.has_chapter_tactic(engine.state["sides"][op["side"]], op, "mobile")
	for angle: float in [0.0, 0.7, -0.7]:
		var path: Array[Vector2] = [origin, dest - direction.rotated(angle) * contact]
		var check := KTGeometry.validate_move_path(path, op, "charge", limit, engine.state, mobile)
		if check["ok"] and check["engaged_enemies"].has(target):
			return danger * 0.5
	return 0.0


static func _importance(engine: KTEngine, op: Dictionary, intent: Dictionary) -> float:
	var value := 1.0
	if op["op_id"] in ["dw_sergeant", "dw_bombard", "dw_breacher", "dw_disruptor"]:
		value += 0.15
	if int(op.get("dominate_tokens", 0)) > 0 and engine.state["tp"] >= 3:
		value += 0.5 if intent.get("priority") == "protect" else 0.3
	for objective: Dictionary in engine.state["map"]["objectives"]:
		if engine._op_contests_objective(op, objective):
			value += 0.2
			break
	return value
