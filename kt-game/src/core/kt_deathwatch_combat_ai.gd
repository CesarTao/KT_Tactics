extends RefCounted
const ShotPool := preload("res://src/core/kt_ai_shot_pool.gd")
const Damage := preload("res://src/core/kt_ai_damage.gd")
## Local Deathwatch combat choices. Estimates read public positions and combat pools without rolling.


static func equipment_action(engine: KTEngine, op: Dictionary, step: Dictionary) -> Dictionary:
	var cuff := engine.get_dw_cuff_choices(op)
	var hp: int = op["wounds_cur"]
	var max_hp: int = op["wounds_max"]
	if "dw_cuff_apl" in cuff and int(op["apl_mod"]) < 0:
		return {"kind": "unique", "ability_id": "dw_cuff_apl"}
	if "dw_cuff_poison" in cuff:
		return {"kind": "unique", "ability_id": "dw_cuff_poison"}
	if "dw_cuff_heal" in cuff and (hp * 2 < max_hp or (int(op.get("dominate_tokens", 0)) > 0 and hp <= max_hp - 2)):
		return {"kind": "unique", "ability_id": "dw_cuff_heal"}
	if int(engine.state["tp"]) >= 2 and engine._servo_available(op) and not engine._servo_armed(op):
		var projected := op.duplicate()
		projected["dw_servo_armed"] = true
		var secure: Dictionary = engine.get_available_actions(projected)["secure"]
		if engine.mission() != KTEngine.Crit.CELL and secure["enabled"] and (step.get("kind") == "secure" or not engine.get_available_actions(op)["secure"]["enabled"]):
			# An engaged or out-of-AP operative can secure once the servo is armed.
			return {"kind": "unique", "ability_id": "dw_servo"}
		if step.get("kind") == "unique" and str(step.get("ability_id", "")).begins_with("tac_"):
			return {"kind": "unique", "ability_id": "dw_servo"}
	return step


static func clear_activation_poison(engine: KTEngine, op: Dictionary) -> bool:
	return engine.can_dw_clear_activation_poison(op) and (int(op["apl_mod"]) >= 0 or int(op["wounds_cur"]) <= 3)


static func commit_shot(engine: KTEngine, op: Dictionary, target: Dictionary, action: Dictionary) -> Dictionary:
	if target.is_empty() or not engine._on_board(target) or target["side"] == op["side"]:
		return {}
	var weapon: Dictionary = action["weapon"]
	var shot := KTGeometry.evaluate_shot(op, target, weapon, engine.state)
	if not shot["valid"] or not engine.commit_shooting_action_cost(op, weapon):
		return {}
	return apply_scan(engine, op, target, weapon, shot, bool(action.get("auspex", false)))


static func apply_scan(engine: KTEngine, op: Dictionary, target: Dictionary, weapon: Dictionary, shot: Dictionary, requested: bool) -> Dictionary:
	if op["team_id"] != "IMP-DW" or not requested or not shot["obscured"]:
		return shot
	var projected := op.duplicate()
	projected["dw_auspex_active"] = true
	var cleared := KTGeometry.evaluate_shot(projected, target, weapon, engine.state, null, shot.get("point_blank", false))
	if not cleared["valid"] or cleared["obscured"]:
		return shot
	if engine.use_firefight_ploy(op["side"], "dw_advanced_auspex", op["uid"], false, target["uid"])["ok"]:
		return cleared
	return shot


static func best_shot(engine: KTEngine, op: Dictionary, rank: Callable = Callable(), after_tracking := false, alternatives: Array = []) -> Dictionary:
	if not engine.get_available_actions(op)["shoot"]["enabled"]:
		return {}
	var best := {}
	var high_score := 0.0
	var per_target := {}
	for weapon: Dictionary in engine.get_usable_ranged_weapons(op):
		if weapon["rules"].get("hot", false) and int(op["wounds_cur"]) <= 6:
			continue
		for target: Dictionary in engine.state["operatives"]:
			if target["side"] == op["side"] or not engine._on_board(target):
				continue
			var option := _shot_option(engine, op, target, weapon, false, true, after_tracking)
			if option.is_empty():
				continue
			var score := float(rank.call(target, option)) if rank.is_valid() else float(option["utility"])
			if score > float(per_target.get(target["uid"],{}).get("score",0.0)):
				per_target[target["uid"]] = {"score":score,"option":option}
			if score > high_score:
				best = option
				high_score = score
	var ranked := per_target.values()
	ranked.sort_custom(func(a,b): return a["score"] > b["score"])
	for row: Dictionary in ranked:
		alternatives.append(row["option"])
	return best


static func _shot_option(engine: KTEngine, op: Dictionary, target: Dictionary, weapon: Dictionary, point_blank: bool, choose_ammo: bool, after_tracking := false) -> Dictionary:
	var shot := KTGeometry.evaluate_shot(op, target, weapon, engine.state, null, point_blank)
	if not shot["valid"]:
		return {}
	var gunner := op
	var auspex := false
	var base := _shot_value(engine, op, target, weapon, shot)
	var scan_id := "dw_advanced_auspex"
	if shot["obscured"] and _can_plan_scan(engine, op, target, after_tracking):
		var scanning := op.duplicate()
		scanning["dw_auspex_active"] = true
		var scan := KTGeometry.evaluate_shot(scanning, target, weapon, engine.state, null, point_blank)
		if scan["valid"] and not scan["obscured"]:
			var scanned := _shot_value(engine, scanning, target, weapon, scan)
			var final_tp: bool = engine.state["tp"] >= 4
			var cost := engine.deathwatch_firefight_cost(op["side"], scan_id, target["uid"])
			var threshold := final_cp_threshold(engine, op["side"], cost) if final_tp else 0.85
			threshold += tracking_reserve(engine,op["side"],cost)
			var damage_floor := 0.5 if final_tp else 2.0
			if float(scanned["damage"]) >= damage_floor and float(scanned["utility"]) - float(base["utility"]) >= threshold:
				base = scanned
				shot = scan
				gunner = scanning
				auspex = true
	var profile := weapon
	if choose_ammo:
		var minimum := float(base["utility"]) + 0.9
		for ammo: String in engine.get_special_ammo_choices(op, weapon):
			var armed := engine.apply_special_ammo(op, weapon, ammo)
			var adjusted := KTGeometry.evaluate_shot(gunner, target, armed, engine.state, null, point_blank)
			if not adjusted["valid"]:
				continue
			var improved := _shot_value(engine, gunner, target, armed, adjusted)
			if float(improved["utility"]) > minimum:
				profile = armed
				shot = adjusted
				base = improved
				minimum = float(improved["utility"])
	base["kind"] = "shoot"
	base["target_uid"] = target["uid"]
	base["weapon"] = profile
	base["shot_eval"] = shot
	base["auspex"] = auspex
	return base


static func _can_plan_scan(engine: KTEngine, op: Dictionary, target: Dictionary, after_tracking: bool) -> bool:
	var side: String = op["side"]
	if not engine.can_use_dw_combat_ploy(side, "dw_advanced_auspex", target["uid"]):
		return false
	if not after_tracking or engine._disruptor_grants_scan(side, target["uid"]):
		return true
	# Tracking takes the Sergeant's discount when available. A later scan then costs 1 CP.
	var tracking_cost := engine.deathwatch_firefight_cost(side, "auspex_tracking")
	return int(engine.state["sides"][side]["cp"]) >= tracking_cost + 1


static func _shot_value(engine: KTEngine, op: Dictionary, target: Dictionary, weapon: Dictionary,
		shot: Dictionary, include_secondary := true) -> Dictionary:
	var profile := KTCombat.shooting_profile(op, target, weapon, shot, engine.state)
	var rules: Dictionary = profile["rules"]
	var hp := maxi(1, int(target["wounds_cur"]))
	var pool := ShotPool.distribution(engine,op,target,profile)
	var dealt := Damage.mean(pool)
	var chance := Damage.kill(pool,hp)
	var lethal := chance >= 0.5
	var to_injure := hp - int(ceilf(float(target["wounds_max"]) / 2.0)) + 1
	var utility := minf(float(hp), dealt) + 5.0 * chance
	if to_injure > 0:
		utility += 1.4 * (Damage.kill(pool,to_injure)-chance)
	if rules.get("hot", false):
		utility -= 1.4 + float(op.get("dominate_tokens", 0)) * 0.4
	utility -= float(engine.shooting_action_cost(op, weapon) - 1) * 0.7
	if include_secondary and float(rules.get("blast", 0.0)) > 0.0:
		for splash: Dictionary in KTGeometry.get_blast_secondary_targets(op, target, weapon, shot, engine.state):
			utility += -8.0 if splash["friendly"] else 3.0
	elif include_secondary and float(rules.get("torrent", 0.0)) > 0.0:
		utility += 2.0 * KTGeometry.get_torrent_secondary_targets(op, target, weapon, engine.state).size()
	return {"pool":pool,"kill_probability":chance,"damage": dealt, "lethal": lethal, "utility": utility}


static func guard_action(engine: KTEngine, op: Dictionary) -> Dictionary:
	if op["op_id"] != "dw_marksman" or not engine.get_available_actions(op)["guard"]["enabled"]:
		return {}
	var selected := {}
	var best := 0.0
	for weapon: Dictionary in engine.get_usable_ranged_weapons(op,false,true):
		if op["order"] == "conceal" and not weapon["rules"].get("silent", false):
			continue
		for target: Dictionary in engine.state["operatives"]:
			if target["side"] == op["side"] or not engine._on_board(target) or not target["ready"]:
				continue
			var shot := _shot_option(engine, op, target, weapon, false, true)
			var evaluation := KTGeometry.evaluate_shot(op, target, weapon, engine.state)
			var reach: float = weapon["rules"].get("range", 0.0)
			if not evaluation["visible"] or (reach > 0.0 and float(evaluation["distance"]) > reach + 3.0):
				continue
			var value := maxf(0.4, float(shot.get("utility", 0.0)))
			if value > best:
				best = value
				selected = {"kind": "guard", "weapon_id": weapon["id"], "ammo": shot.get("weapon", {}).get("special_ammo", "")}
	return selected


static func guard_response(engine: KTEngine, offer: Dictionary) -> Dictionary:
	var watcher := engine.get_op(offer["uid"])
	if watcher["team_id"] != "IMP-DW":
		return offer["options"][0]
	var best := {}
	var best_utility := 0.0
	var profile: Dictionary = offer["weapon"]
	if not profile.is_empty():
		var reserved := engine.apply_special_ammo(watcher, profile, watcher.get("dw_guard_ammo", ""))
		if not reserved.is_empty():
			profile = reserved
	for option: Dictionary in offer["options"]:
		var enemy := engine.get_op(option["target_uid"])
		var utility := 0.0
		if option["kind"] == "fight":
			utility = melee_value(engine,watcher,enemy)
		else:
			var shot := _shot_option(engine, watcher, enemy, profile, option["kind"] == "point_blank", false)
			utility = float(shot.get("utility", 0.0))
			option = option.duplicate()
			option["auspex"] = shot.get("auspex", false)
		if utility > best_utility:
			best_utility = utility
			best = option
	return best


static func rearm_weapon(engine: KTEngine, uid: String) -> String:
	var op := engine.get_op(uid)
	var best_id := ""
	var best := -1.0
	for weapon: Dictionary in engine.dw_guard_rearm_weapons(uid):
		if op["order"] == "conceal" and not weapon["rules"].get("silent", false):
			continue
		var score := float(weapon["attacks"]) * float(7 - int(weapon["hit"])) * float(weapon["normal_dmg"])
		if score > best:
			best = score
			best_id = weapon["id"]
	return best_id


static func melee_value(engine: KTEngine, op: Dictionary, enemy: Dictionary) -> float:
	var forecast := melee_estimate(engine,op,enemy)
	return float(forecast["damage"])+3.0*float(forecast["kill"])-float(forecast["received"])-5.0*float(forecast["loss"])


static func headtaker_strike_value(op: Dictionary, enemy: Dictionary) -> float:
	var pool := _melee_damage(op)
	if pool.y < 2.0:
		return 0.0
	var reduction := 1.0 if enemy.get("op_id") in ["dw_crusher", "hoa_flayer"] else (0.5 if enemy["team_id"] == "CHAOS-PM" else 0.0)
	return maxf(0.0, 2.0 * (pool.x - reduction))


static func _melee_damage(op: Dictionary) -> Vector2:
	var best := Vector2.ZERO
	for weapon: Dictionary in op["weapons"]:
		if weapon["kind"] != "melee":
			continue
		var hit := int(weapon["hit"]) + int(int(op["wounds_cur"]) * 2 < int(op["wounds_max"]))
		var result := Vector2(lerpf(float(weapon["normal_dmg"]), float(weapon["crit_dmg"]), 0.3), float(weapon["attacks"]) * float(7 - hit) / 6.0)
		if result.x * result.y > best.x * best.y:
			best = result
	return best


static func roll_attack(engine: KTEngine, session: Dictionary) -> void:
	KTCombat.roll_shooting_pool(session, engine.rng)
	var options := KTCombat.reroll_options(session, "atk_dice", engine.state)
	for mode: String in ["relentless", "ceaseless", "balanced", "ammo"]:
		if mode in options:
			var indices := KTCombat.best_free_reroll(session["atk_dice"], session["effective_hit"], mode)
			if not indices.is_empty():
				KTCombat.reroll_combat_dice(session, "atk_dice", indices, mode, engine.state, engine.rng)
	while try_paid_reroll(engine, session, "atk_dice"):
		pass
	KTCombat.lock_in_shooting_attacks(session, engine.state, engine.rng, true)


static func finish_defence(engine: KTEngine, session: Dictionary) -> void:
	KTCombat.auto_choose_cover_option(session, engine.rng)
	KTCombat.roll_shooting_pool(session, engine.rng)
	if "long_vigil" in KTCombat.reroll_options(session, "def_dice", engine.state):
		var indices := KTCombat.best_free_reroll(session["def_dice"], session["def_save"], "balanced")
		if not indices.is_empty():
			KTCombat.reroll_combat_dice(session, "def_dice", indices, "long_vigil", engine.state, engine.rng)
	use_transhuman(engine, session)
	while try_paid_reroll(engine, session, "def_dice"):
		pass
	if engine.state["tp"] >= 4:
		# A reroll can create the ordinary save needed for Transhuman.
		use_transhuman(engine, session)
	KTCombat.finalize_shooting_resolution(session, engine.state, engine.rng)


static func use_transhuman(engine: KTEngine, session: Dictionary) -> void:
	var defender := engine.get_op(session["defender_uid"])
	var ploy := "dw_transhuman"
	if session.get("step") != "defence_roll" or session.get("transhuman_used", false) or not engine.can_use_dw_combat_ploy(defender["side"], ploy):
		return
	var original := KTCombat.shooting_forecast(session, engine.state)
	var boosted := session.duplicate()
	boosted["transhuman_used"] = true
	var after := KTCombat.shooting_forecast(boosted, engine.state)
	var saved := _forecast_value(original) - _forecast_value(after)
	var cost := engine.deathwatch_firefight_cost(defender["side"], ploy)
	var threshold := 0.3 if cost == 0 else 2.5
	if engine.state["tp"] >= 4:
		threshold = final_cp_threshold(engine, defender["side"], cost)
	if saved >= threshold and engine.use_firefight_ploy(defender["side"], ploy, defender["uid"], false)["ok"]:
		session["transhuman_used"] = true


static func try_paid_reroll(engine: KTEngine, session: Dictionary, pool: String) -> bool:
	var attacking := pool in ["att", "atk_dice"]
	var side: String = session["attacker_side" if attacking else "defender_side"]
	var resources: Dictionary = engine.state["sides"][side]
	if resources["team_id"] != "IMP-DW":
		return false
	var dice := KTCombat.combat_dice(session, pool)
	var scope: Dictionary = session[pool] if pool in ["att", "def"] else session
	var hit := int(session["def_save"] if pool == "def_dice" else scope["effective_hit"])
	var failed := KTCombat.best_free_reroll(dice, hit, "relentless")
	var xenos := KTCombat.xenos_reroll_mode(session, pool, engine.state)
	var can_xenos := not xenos.is_empty() and engine.can_use_dw_combat_ploy(side, "dw_xenos")
	var final_tp: bool = engine.state["tp"] >= 4
	var modes: Array[String] = []
	if can_xenos and not final_tp:
		modes.append(xenos)
	if "cp" in KTCombat.reroll_options(session, pool, engine.state):
		modes.append("cp")
	if can_xenos and final_tp:
		modes.append(xenos)
	if modes.is_empty():
		return false
	var candidates := failed.duplicate()
	if candidates.is_empty():
		for i in range(dice.size()):
			if not dice[i].get("locked", false) and not dice[i].get("rerolled", false) and int(dice[i]["val"]) < 6:
				candidates.append(i)
	if candidates.is_empty():
		return false
	var original := _pool_value(engine, session, pool)
	var best := 0.0
	var chosen := ""
	var indices: Array = []
	for mode: String in modes:
		var selections: Array = [candidates.slice(0, 1)]
		if mode == "xenos" and not failed.is_empty():
			selections = [failed]
		elif mode == "xenos_face" and (final_tp or not failed.is_empty()):
			var faces := {}
			for index: int in candidates:
				var face: int = dice[index]["val"]
				if not faces.has(face):
					faces[face] = []
				faces[face].append(index)
			selections = faces.values()
		elif final_tp:
			# Same-face unlocked dice give identical forecasts for a single reroll.
			var faces := {}
			selections = []
			for index: int in candidates:
				var face: int = dice[index]["val"]
				if not faces.has(face):
					faces[face] = true
					selections.append([index])
		var cost := KTCombat._combat_ploy_cost(session, side, "command_reroll") if mode == "cp" else engine.deathwatch_firefight_cost(side, "dw_xenos")
		var threshold := 0.4 if cost == 0 else 1.25
		if final_tp:
			threshold = final_cp_threshold(engine, side, cost)
		elif cost > 0 and int(resources["cp"]) <= cost:
			threshold += 0.45
		threshold += tracking_reserve(engine,side,cost)
		for selection: Array in selections:
			if not KTCombat.valid_reroll_selection(dice, selection, mode):
				continue
			var value := _reroll_value(engine, session, pool, selection) - original - threshold
			if value > best:
				best = value
				chosen = mode
				indices = selection
	if chosen == "cp":
		return KTCombat.reroll_combat_dice(session, pool, indices, chosen, engine.state, engine.rng)["ok"]
	elif not chosen.is_empty():
		return engine.use_deathwatch_xenos(session, pool, indices, chosen)["ok"]
	return false


# A marginal reroll or scan may consume the last way to conceal a spent frontliner.
static func tracking_reserve(engine: KTEngine, side: String, cost: int) -> float:
	var team: Dictionary = engine.state["sides"][side]
	if team["team_id"] != "IMP-DW" or team["used_ploys_tp"].has("auspex_tracking"):
		return 0.0
	if int(team["cp"]) > cost or engine.count_ready_operatives("B" if side == "A" else "A") == 0:
		return 0.0
	for ally: Dictionary in engine.state["operatives"]:
		if ally["side"] != side or not engine._on_board(ally) or ally["counteracted_tp"] or ally["order"] != "engage":
			continue
		if ally["ready"] and engine.state["active_op_uid"] != ally["uid"]:
			continue
		if ally["wounds_cur"] <= 0.5*ally["wounds_max"] or ally.get("dominate_tokens",0) > 0:
			return 0.8
	return 0.0


static func final_cp_threshold(engine: KTEngine, side: String, cost: int) -> float:
	if cost == 0:
		return 0.2
	var balance: int = engine.state["sides"][side]["cp"]
	return 0.25 + 0.3 * float(cost) / float(maxi(1, balance))


static func _reroll_value(engine: KTEngine, session: Dictionary, pool: String, indices: Array) -> float:
	var projection := session.duplicate(true)
	var dice := KTCombat.combat_dice(projection, pool)
	var samples := 6 if indices.size() == 1 else 36
	var value := 0.0
	for sample in range(samples):
		for index in range(indices.size()):
			# First two dice enumerate all faces. More dice use stratified rotations of those faces.
			var face := sample % 6 if index == 0 else (int(sample / 6) + (sample % 6) * (index - 1) + index - 1) % 6
			dice[indices[index]]["val"] = face + 1
		value += _pool_value(engine, projection, pool)
	return value / samples


static func _pool_value(engine: KTEngine, session: Dictionary, pool: String) -> float:
	if pool in ["atk_dice", "def_dice"]:
		var forecast := KTCombat.shooting_forecast(session, engine.state)
		return _forecast_value(forecast) * (-1.0 if pool == "def_dice" else 1.0)
	var hero := engine.get_op(session["attacker_uid" if pool == "att" else "defender_uid"])
	var foe := engine.get_op(session["defender_uid" if pool == "att" else "attacker_uid"])
	var own: Dictionary = session[pool].duplicate(true)
	var counter: Dictionary = session["def" if pool == "att" else "att"].duplicate(true)
	KTCombat._retain_melee_fighter(own, engine.state["sides"][hero["side"]].duplicate(true))
	KTCombat._retain_melee_fighter(counter, engine.state["sides"][foe["side"]].duplicate(true))
	var hp: int = foe["wounds_cur"]
	var total: int = own["crits"] * own["crit_dmg"] + own["normals"] * own["normal_dmg"]
	var lethal := 4.0 if total >= hp else 0.0
	var injury := 1.5 if hp * 2 >= int(foe["wounds_max"]) and (hp - total) * 2 < int(foe["wounds_max"]) else 0.0
	var parry := 0.0
	if int(own["crits"]) > 0 and int(counter["crits"]) > 0 and int(counter["crit_dmg"]) >= int(hero["wounds_cur"]):
		parry = 4.0
	var can_parry: bool = int(counter["crits"]) + int(counter["normals"]) > 0
	return minf(total, hp + (4 if can_parry else 0)) * 0.5 + lethal + injury + parry


static func _forecast_value(forecast: Dictionary) -> float:
	return float(forecast.get("damage", 0.0)) + 6.0 * float(forecast.get("kill", 0.0)) + 2.0 * float(forecast.get("injure", 0.0))


static func use_digital_weapons(engine: KTEngine, session: Dictionary) -> bool:
	if not KTCombat.can_use_digital_weapons(session, engine.state):
		return false
	var defender := engine.get_op(session["defender_uid"])
	var hp: int = defender["wounds_cur"]
	if hp <= 1 or (hp * 2 >= int(defender["wounds_max"]) and (hp - 1) * 2 < int(defender["wounds_max"])):
		return true
	var own: Dictionary = session["att"]
	var sum := 0
	for key: String in ["crit", "normal"]:
		for i in range(int(own["crits" if key == "crit" else "normals"])):
			sum += int(own[key + "_dmg"])
			if sum >= hp - 1:
				return sum == hp - 1
	return false


static func melee_estimate(engine: KTEngine, actor: Dictionary, target: Dictionary) -> Dictionary:
	var result := preload("res://src/core/kt_ai_duel.gd").simulate(engine,actor,target)
	if result.is_empty():
		return {"pool":{0:1.0},"damage":0.0,"kill":0.0,"loss":0.0,"received":0.0}
	return result
