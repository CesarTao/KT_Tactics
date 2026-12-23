class_name KTCombat
extends RefCounted

const Dice := preload("res://src/core/kt_rule_dice.gd")
const LD := preload("res://src/core/kt_legion.gd")
const CI := preload("res://src/core/kt_celestian_rules.gd")

## Interactive & deterministic Shooting (9-rule pipeline) and Melee (Alternating Strike/Parry Duel)
## resolver with full Angels of Death (IMP-AOD) and Plague Marines (CHAOS-PM) hooks.


## Structured rule-trigger events, appended alongside `resolution_log` strings so the UI can play a
## timeline (one beat per rule) and highlight the dice each rule touched.
## ev = { "rule": "严重", "text": "...", "pool": "atk_dice"|"def_dice"|"", "dice": [idx...], "kind": "upgrade|convert|reroll|block|damage|status|info" }
static func _log_event(session: Dictionary, rule: String, text: String, pool: String = "", dice: Array = [], kind: String = "info") -> void:
	(session["resolution_log"] as Array).append(text)
	if not session.has("rule_events"):
		session["rule_events"] = []
	session["rule_events"].append({"rule": rule, "text": text, "pool": pool, "dice": dice, "kind": kind})


static func _roll_d6(rng: RandomNumberGenerator) -> int:
	return rng.randi_range(1, 6)


static func effective_apl(op: Dictionary, state: Dictionary) -> int:
	var side_state: Dictionary = state["sides"][op["side"]]
	var eff := int(op["apl_base"])
	if not has_chapter_tactic(side_state, op, "resolute"):
		eff = maxi(1, eff + int(op.get("apl_mod", 0)))
	if op.get("team_id") == "IMP-KAS":
		var mod := int(op.get("apl_mod", 0)) + int(op.get("kas_vox", false)) - int(op.get("kas_rescue_penalty", false))
		eff = maxi(1, int(op["apl_base"]) + clampi(mod, -1, 1))
		if op.get("kas_vox", false):
			eff = mini(3, eff)
	elif op.get("team_id") == "XEN-HOA":
		eff = maxi(1, int(op["apl_base"]) + clampi(int(op.get("apl_mod", 0)) + int(op.get("hoa_bonus_apl", false)), -1, 1))
	elif CI.is_celestian(op):
		eff = maxi(1, int(op["apl_base"]) + clampi(int(op.get("apl_mod", 0)) + int(op.get("ci_fervor", false)), -1, 1))
	return eff


static func has_chapter_tactic(side_state: Dictionary, op: Dictionary, tactic_id: String) -> bool:
	if str(side_state.get("team_id", "")) != "IMP-AOD":
		return false
	if str(side_state.get("primary_tactic", "")) == tactic_id:
		return true
	if str(side_state.get("secondary_tactic", "")) == tactic_id:
		return true
	if str(side_state.get("temp_tactic", "")) == tactic_id:
		return true
	if tactic_id == "stealthy" and bool(op.get("has_innate_stealthy", false)):
		return true
	return false


static func is_bolt_weapon(weapon_name: String) -> bool:
	return weapon_name.contains("爆矢")


static func is_contagion_affected(target: Dictionary, state: Dictionary) -> bool:
	# Plague Marines Strategic Ploy: 传染 (Contagion)
	var pm_side := ""
	for sid in ["A", "B"]:
		if str(state["sides"][sid]["team_id"]) == "CHAOS-PM" and state["sides"][sid]["active_ploys"].has("传染"):
			pm_side = sid
			break
	if pm_side == "" or str(target["side"]) == pm_side:
		return false

	var terrains: Array = state["map"]["terrains"]
	var z_t := KTGeometry.elevation_at(target["pos"], terrains)
	var poisoned := bool(target.get("poisoned", false))

	for op in state["operatives"]:
		if op["incapacitated"] or not bool(op.get("deployed", true)) or str(op["side"]) != pm_side:
			continue
		var z_o := KTGeometry.elevation_at(op["pos"], terrains)
		var d := KTGeometry.edge_distance_3d(op["pos"], float(op["base_radius"]), z_o, target["pos"], float(target["base_radius"]), z_t)
		if d > 3.05:
			continue
		var is_icon := str(op["op_id"]) == "pm_icon_bearer"
		if poisoned or is_icon:
			if KTGeometry.has_visibility(op["pos"], float(op["base_radius"]), z_o, target["pos"], float(target["base_radius"]), z_t, terrains):
				return true
	return false


## Has this side taken the faction equipment `key` (suffix of the rule entry id, e.g. "purityseals")?
static func has_equipment(side_state: Dictionary, key: String) -> bool:
	var equipment: Array = side_state.get("equipment", [])
	return equipment.has(key) or equipment.has("%s-EQ-%s" % [str(side_state.get("team_id", "")), key])


static func _hoa_omen(op: Dictionary, own: Dictionary, enemy: Dictionary) -> String:
	if enemy.get("hoa_omen_target", "") == op["uid"]:
		return "enemy"
	return "ally" if own.get("hoa_omen_target", "") == op["uid"] else ""


static func _hoa_apply_omen(dice: Array, omen: String, rng: RandomNumberGenerator) -> void:
	if omen != "enemy":
		return
	for die: Dictionary in dice:
		if die["val"] == 6 and not die.get("rerolled", false) and not die.get("locked", false):
			die["val"] = _roll_d6(rng)
			die["rerolled"] = true


static func _hoa_dwellers(defender: Dictionary, shot_eval: Dictionary, state: Dictionary) -> bool:
	var side: Dictionary = state["sides"][defender["side"]]
	if not side["active_ploys"].has("夜之住民"):
		return false
	var terrains: Array = state["map"]["terrains"]
	var pos: Vector2 = defender["pos"]
	var radius := float(defender["base_radius"])
	var z := KTGeometry.elevation_at(pos, terrains)
	for op: Dictionary in state["operatives"]:
		if op["side"] == defender["side"] or op.get("incapacitated", false) or not op.get("deployed", true):
			continue
		var other: Vector2 = op["pos"]
		if KTGeometry.edge_distance_3d(pos, radius, z, other, float(op["base_radius"]), KTGeometry.elevation_at(other, terrains)) <= 2.00001:
			return false
	if shot_eval.get("hoa_terrain_interposed", shot_eval.get("obscured", false) or shot_eval.get("raw_cover", shot_eval.get("cover", "none")) != "none"):
		return true
	for terrain: Dictionary in terrains:
		if terrain.get("kind") == "vantage" and float(terrain.get("elevation", 0.0)) > z + 0.01 and KTGeometry.circle_intersects_rect(pos, radius, terrain["rect"]):
			return true
	return false


static func has_kas_skill(side_state: Dictionary, op: Dictionary, skill: String) -> bool:
	return side_state.get("team_id") == "IMP-KAS" and (side_state.get("kas_skills", []).has(skill) or op.get("kas_bonus_skills", []).has(skill))


static func legion_dice_choices(session: Dictionary, pool: String, state: Dictionary) -> Array:
	if not (pool == "atk_dice" and session.get("step") == "attack_reroll") and not (pool in ["att","def"] and session.get("step") == "melee_reroll" and session["reroll_turn"] == pool):
		return []
	var op := _find_op(state, session["defender_uid" if pool == "def" else "attacker_uid"])
	if op.get("team_id") != LD.TEAM:
		return []
	var side: Dictionary = state["sides"][op["side"]]
	var options := []
	var dice := combat_dice(session,pool)
	if side["equipment"].has("ld_seal") and side.get("ld_seal_tp") != state["tp"] and _kas_relic_failures(session,pool).size() >= 2:
		options.append("ld_seal")
	var foe := _find_op(state,session["attacker_uid" if pool == "def" else "defender_uid"])
	var area := KTGeometry.territory_rect(op["side"],state["map"])
	if (area.grow(foe["base_radius"]).has_point(foe["pos"]) and not side["used_ploys_tp"].has("ld_wrath")
			and side["cp"] >= _combat_ploy_cost(session,op["side"],"ld_wrath") and not dice.is_empty()):
		options.append("ld_wrath")
	return options


static func legion_dice_use(session: Dictionary, pool: String, state: Dictionary, id: String) -> void:
	if id not in legion_dice_choices(session,pool,state):
		return
	var op := _find_op(state,session["defender_uid" if pool == "def" else "attacker_uid"])
	var side: Dictionary = state["sides"][op["side"]]
	if id == "ld_seal":
		var failures := _kas_relic_failures(session,pool)
		for i in 2:
			failures[i]["locked"] = true
		failures[0]["kas_relic_normal"] = true
		side["ld_seal_tp"] = state["tp"]
		_log_event(session,"憎恶封印","舍弃一枚失败，将另一枚改为普通成功",pool,[],"convert")
	else:
		_pay_combat_ploy(session,op["side"],id,side)
		var rule := "relentless" if op.get("ld_arrived",false) else "ceaseless"
		var scope: Dictionary = session if pool == "atk_dice" else session[pool]
		scope["rules"][rule] = true
		op["ld_wrath"] = rule
		_log_event(session,"帝皇之怒","获得毫不留情" if rule == "relentless" else "获得无休",pool,[],"rule")


static func has_iron_halo(op: Dictionary) -> bool:
	return (op.get("op_id") == "aod_captain" or op.get("op_id") in LD.SERGEANTS) and not op.get("iron_halo_used", false)


static func _legion_halo_offer(session: Dictionary, state: Dictionary, target: Dictionary, damage: int, action := "") -> bool:
	if target.get("op_id") not in LD.SERGEANTS or target.get("iron_halo_used",false) or session.has("ld_halo_next"):
		return false
	if not _ci_human_choice(session,state,target["side"]):
		session["ld_halo_next"] = true
		return false
	_ci_set_offer(session,"ld_halo",target,{"dmg":damage,"action":action})
	return true


static func _legion_block(session: Dictionary, target: Dictionary) -> bool:
	var block: bool = session.get("ld_halo_next",false)
	session.erase("ld_halo_next")
	if block:
		target["iron_halo_used"] = true
		_log_event(session,"钢铁光环","咒缚军士无视此枚攻击骰的普通伤害","",[],"block")
	return block


static func _kas_relic_failures(session: Dictionary, pool: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var hit := int(session["effective_hit"] if pool == "atk_dice" else session[pool]["effective_hit"])
	for die: Dictionary in combat_dice(session, pool):
		if not die.get("locked", false) and int(die["val"]) < hit:
			result.append(die)
	return result


static func can_use_kas_relic(session: Dictionary, pool: String, state: Dictionary) -> bool:
	if not (pool == "atk_dice" and session.get("step") == "attack_reroll") and not (pool in ["att", "def"] and session.get("step") == "melee_reroll" and session.get("reroll_turn") == pool):
		return false
	var side: Dictionary = state["sides"][session["defender_side"] if pool == "def" else session["attacker_side"]]
	return has_equipment(side, "kas_relic") and not side.get("kas_relic_used", false) and _kas_relic_failures(session, pool).size() >= 2


static func apply_kas_relic(session: Dictionary, pool: String, state: Dictionary) -> bool:
	if not can_use_kas_relic(session, pool, state):
		return false
	var dice := _kas_relic_failures(session, pool)
	dice[0]["locked"] = true
	dice[0]["kas_relic_normal"] = true
	dice[1]["locked"] = true
	state["sides"][session["defender_side"] if pool == "def" else session["attacker_side"]]["kas_relic_used"] = true
	_log_event(session, "卡迪亚圣物", "舍弃一枚失败骰，将另一枚保留为普通成功。", pool, [], "convert")
	return true


static func _ci_keyword(op: Dictionary, chinese: String, english: String) -> bool:
	for keyword: String in op.get("keywords", []):
		if keyword == chinese or keyword.to_upper() == english:
			return true
	return false


static func _ci_weapon_rules(fighter: Dictionary, opponent: Dictionary, weapon: Dictionary, rules: Dictionary,
		tags: Array[String], state: Dictionary, can_punish: bool) -> int:
	if rules.get("anti_psyker", false) and _ci_keyword(opponent, "灵能者", "PSYKER"):
		rules["lethal"] = mini(5, int(rules.get("lethal", 6)))
		tags.append("针对灵能者：致命 5+")
	if not CI.is_celestian(fighter):
		return 0
	var datacard_weapon := str(weapon.get("id", "")).begins_with("ci_")
	if datacard_weapon and fighter.get("ci_inspired", false):
		rules["severe"] = true
		tags.append("圣勉：严重")
	if datacard_weapon and fighter.get("ci_fury", false):
		rules["ceaseless"] = true
		tags.append("怒火祷祝：无休")
	if can_punish and int(opponent.get("ci_suspicion", {}).get(fighter["side"], -1)) == int(state.get("tp", 0)):
		rules["punishing"] = true
		tags.append("怀疑与肃清：重击")
	var active: Array = state["sides"][fighter["side"]]["active_ploys"]
	if active.has("苦难与牺牲") and int(fighter["wounds_cur"]) < int(fighter["wounds_max"]):
		rules["balanced"] = true
		tags.append("苦难与牺牲：平衡")
	if datacard_weapon and fighter.get("op_id") == "ci_warrior" and fighter.get("ci_inspired", false):
		tags.append("圣勉打击：关键伤害 +1")
		return 1
	return 0


static func _ci_melee_attacks(fighter: Dictionary, opponent: Dictionary, weapon: Dictionary, state: Dictionary) -> int:
	var attacks := int(weapon["attacks"])
	if weapon.get("id") == "ci_broadsword":
		var bonus := int(fighter.get("ci_oath_victory", false))
		if fighter.get("ci_oath_accepted", false) and fighter.get("ci_oath_target") == opponent["uid"]:
			bonus += 1
		attacks = mini(5, attacks + bonus)
	if not CI.is_celestian(opponent):
		return attacks
	for op: Dictionary in state["operatives"]:
		if (op["side"] == opponent["side"] and op.get("op_id") == "ci_mortisanctus"
				and op.get("ci_oath_target") == fighter["uid"] and not op.get("ci_oath_accepted", false)):
			return maxi(1, attacks - 1)
	return attacks


## Resolve weapon and defence modifiers without spending equipment or rolling dice.
static func shooting_profile(
	attacker: Dictionary,
	defender: Dictionary,
	weapon: Dictionary,
	shot_eval: Dictionary,
	state: Dictionary
) -> Dictionary:
	var att_side: Dictionary = state["sides"][attacker["side"]]
	var def_side: Dictionary = state["sides"][defender["side"]]
	var w_rules: Dictionary = weapon.get("rules", {}).duplicate(true)
	var mod_tags: Array[String] = []
	var def_mod_tags: Array[String] = []
	var ci_crit_bonus := _ci_weapon_rules(attacker, defender, weapon, w_rules, mod_tags, state, true)
	if attacker.get("team_id") == LD.TEAM:
		if attacker.has("ld_wrath"):
			w_rules[attacker["ld_wrath"]] = true
		if weapon["id"] in LD.BOLTS:
			var target_apl := effective_apl(defender, state)
			if att_side["active_ploys"].has("咒缚爆矢") and LD.level(attacker,state) >= target_apl:
				w_rules["lethal"] = 5
				mod_tags.append("咒缚爆矢 · 致命 5+")
			if attacker.get("ld_shells_tp") == state["tp"]:
				w_rules["saturate"] = true
				w_rules["devastating"] = 1
				mod_tags.append("幽魂子弹 · 集中、毁灭 1")
	var ci_wrath: bool = CI.is_celestian(defender) and defender.get("order") == "engage" and def_side["active_ploys"].has("毅然怒火")
	if ci_wrath:
		def_mod_tags.append("毅然怒火：可重投 1 枚防御骰")
	var hoa_active: bool = state.get("active_op_uid") == attacker["uid"] and not state.get("active_is_counteract", false)
	if weapon.get("id") == "hoa_splinter_rifle" and hoa_active and not attacker.get("moved_reposition_or_charge", false):
		w_rules["accurate"] = mini(2, int(w_rules.get("accurate", 0)) + 1)
		mod_tags.append("步枪：精准 1")
	var hoa_wounded := int(defender["wounds_cur"]) < int(defender["wounds_max"])
	if att_side["active_ploys"].has("无情施虐者") and hoa_wounded:
		w_rules["balanced"] = true
		mod_tags.append("无情施虐者：平衡")
	var hoa_darkness: bool = hoa_active and attacker.get("hoa_darkness_target") == defender["uid"]
	var hoa_dwellers := _hoa_dwellers(defender, shot_eval, state)
	if hoa_dwellers:
		def_mod_tags.append("夜之住民：可重投 1 枚防御骰")
	var ks_attacker: bool = att_side.get("team_id") == "IMP-KAS"
	var kas_scanned := ks_attacker and bool(shot_eval.get("kas_scanned", false))
	var dist := float(shot_eval.get("distance", 10.0))
	var raw_cover := str(shot_eval.get("raw_cover", shot_eval.get("cover", "none")))
	var cover_mode := str(shot_eval.get("cover", "none"))
	var kas_camo: bool = defender.get("op_id") == "kas_sharpshooter"
	if ks_attacker:
		if has_kas_skill(att_side, attacker, "focus"):
			w_rules["severe"] = true
			mod_tags.append("集火目标：严重")
		if has_equipment(att_side, "kas_foregrip") and dist <= 3.0001 and not weapon.get("kas_pistol", false) and not str(weapon.get("id", "")).begins_with("eq_"):
			w_rules["accurate"] = mini(2, int(w_rules.get("accurate", 0)) + 1)
			mod_tags.append("前握把：精准 1")
		if weapon.get("kas_hotshot", false) and has_equipment(att_side, "kas_scope") and dist > 6.0001:
			w_rules["saturate"] = true
			mod_tags.append("长距离瞄具：集中")
		var sweep: Variant = att_side.get("kas_sweep")
		if sweep is Vector2 and (attacker["pos"] as Vector2).distance_to(sweep) <= 5.0 + float(attacker["base_radius"]) + 0.4 and (defender["pos"] as Vector2).distance_to(sweep) <= 5.0 + float(defender["base_radius"]) + 0.4:
			w_rules["ceaseless"] = true
			mod_tags.append("肃清扫荡：无休")
	if att_side.get("dw_mission_order", "") == defender.get("order", "engage"):
		w_rules["balanced"] = true
		mod_tags.append("任务战术：平衡")
	if attacker.get("dw_auspex_active", false):
		w_rules["saturate"] = true
		mod_tags.append("先进鸟卜扫描：集中、无视遮挡")
	if kas_camo:
		w_rules.erase("saturate")
		cover_mode = "kas_camo" if raw_cover == "standard" else raw_cover
		def_mod_tags.append("迷彩披风：忽略集中，普通掩护可保留 2 普或 1 暴")
	elif (ks_attacker or attacker.get("team_id") == LD.TEAM) and w_rules.get("saturate", false) and not defender.get("camo_cloak", false):
		cover_mode = "none"
	if weapon.get("kas_hotshot", false) and att_side["active_ploys"].has("灭敌弹幕") and (cover_mode == "none" or kas_scanned):
		var pierce := "piercing" if weapon.get("kas_volley", false) else "piercing_crits"
		if weapon.get("kas_volley", false):
			w_rules.erase("piercing_crits")
		w_rules[pierce] = maxi(int(w_rules.get(pierce, 0)), 1)
		def_mod_tags.append("灭敌弹幕：" + ("穿刺 1" if pierce == "piercing" else "关键穿刺 1"))
	if kas_scanned:
		mod_tags.append("扫描：目标不能拥有遮挡")
	var kas_def_reroll: bool = def_side["active_ploys"].has("利用掩体") and raw_cover != "none"
	var kas_demo_reroll: bool = defender.get("op_id") == "kas_demo" and (float(w_rules.get("blast", 0)) > 0.0 or float(w_rules.get("torrent", 0)) > 0.0) and not str(weapon.get("name", "")).contains("扫射")
	if kas_def_reroll:
		def_mod_tags.append("利用掩体：可重投 1 枚防御骰")
	if kas_demo_reroll:
		def_mod_tags.append("防爆内衬：可重投 1 枚防御骰")
	if defender.get("op_id") == "dw_protector" and int(w_rules.get("piercing", 0)) > 0:
		w_rules["piercing"] = int(w_rules["piercing"]) - 1
		def_mod_tags.append("风暴盾：穿刺 −1")

	# 占卜仪 (once per TP): enemies within 8" cannot be obscured until the end of this activation
	if bool(shot_eval.get("auspex", false)):
		mod_tags.append("占卜仪: 8\" 内目标不可被遮挡")

	# 烟雾手雷: shooting an operative wholly within smoke reduces Piercing 2 / Piercing Crits 2 to 1
	if bool(shot_eval.get("smoke", false)):
		var smoke_pierce_reduced := false
		if int(w_rules.get("piercing", 0)) == 2:
			w_rules["piercing"] = 1
			smoke_pierce_reduced = true
		if int(w_rules.get("piercing_crits", 0)) == 2:
			w_rules["piercing_crits"] = 1
			smoke_pierce_reduced = true
		if smoke_pierce_reduced:
			def_mod_tags.append("烟雾: 穿刺 2→1")

	# --- 1. Gather Faction / Ploy / Passive weapon rule modifiers ---
	var ignore_wounded_att: bool = bool(att_side["active_ploys"].has("他们无所畏惧")) or (str(att_side["team_id"]) == "CHAOS-PM" and bool(att_side.get("has_plague_bell", false)))
	var att_wounded: bool = (int(attacker["wounds_cur"]) * 2 < int(attacker["wounds_max"])) and not ignore_wounded_att

	var hit_delta: int = 0
	# Apply at most one penalty before adding any hit improvements.
	if bool(shot_eval.get("point_blank", false)):
		hit_delta += 1
		mod_tags.append("零距离射击: 命中恶化+1")
	elif att_wounded:
		hit_delta += 1
		mod_tags.append("受创: 命中恶化+1")
	elif CI.null_field_affects(state, attacker):
		hit_delta += 1
		mod_tags.append("虚无力场：命中恶化 +1")
	elif is_contagion_affected(attacker, state):
		hit_delta += 1
		mod_tags.append("传染毒雾: 命中恶化+1")

	# Grenadier ability (+1 hit improvement -> -1 target number):
	# Specialists' own datacard grenades (aod_grenadier_*, pm_bombardier_*) ALREADY bake 4+ -> 3+ in team JSON;
	# only apply -1 if a raw 4+ eq_* equipment grenade is somehow used.
	if (str(attacker["op_id"]) in ["aod_grenadier", "pm_bombardier"]) and str(weapon.get("id", "")).begins_with("eq_") and str(weapon["name"]).contains("手雷"):
		hit_delta -= 1
		mod_tags.append("掷弹兵专精: 命中改善-1")

	var effective_hit := clampi(int(weapon["hit"]) + clampi(hit_delta, -1, 1), 2, 6)

	var normal_dmg := int(weapon["normal_dmg"])
	var crit_dmg := int(weapon["crit_dmg"]) + ci_crit_bonus
	if attacker.get("team_id") == LD.TEAM and LD.level(attacker,state) == 4:
		normal_dmg += 1
		crit_dmg += 1
		mod_tags.append("焚身业火 IV · 伤害 +1/+1")
	if bool(w_rules.get("toxic", false)) and bool(defender.get("poisoned", false)):
		normal_dmg += 1
		crit_dmg += 1
		mod_tags.append("剧毒触发: 伤害 +1/+1")

	# Angels of Death: Sharpshooter (神射手)
	var moved_non_dash := bool(attacker.get("moved_reposition_or_charge", false))
	if has_chapter_tactic(att_side, attacker, "sharpshooter") and not moved_non_dash and is_bolt_weapon(str(weapon["name"])):
		w_rules["accurate"] = int(w_rules.get("accurate", 0)) + 1
		w_rules["severe"] = true
		mod_tags.append("神射手: 精准+1 & 严重")

	# Angels of Death: Combat Doctrine (战斗条令)
	var doctrine := str(att_side.get("combat_doctrine", ""))
	if doctrine == "devastator" and dist > 6.0:
		w_rules["balanced"] = true
		mod_tags.append("毁灭条令(>6\"): 平衡")
	elif doctrine == "tactical" and dist <= 6.0:
		w_rules["balanced"] = true
		mod_tags.append("战术条令(≤6\"): 平衡")

	# Plague Marines: Plodding Death / Lumbering Death (慢步死亡 — per-activation move <= 3", CHAOS-PM card)
	var att_moved_act: float = float(attacker.get("moved_distance_activation", attacker.get("moved_distance_tp", 0.0)))
	if att_side["active_ploys"].has("慢步死亡") and att_moved_act <= 3.05:
		w_rules["ceaseless"] = true
		mod_tags.append("慢步死亡(移动≤3\"): 无休")

	# Accurate total (Weapon + Vantage)
	var total_accurate := mini(2, int(w_rules.get("accurate", 0)) + int(shot_eval.get("vantage_accurate", 0)))
	if int(shot_eval.get("vantage_accurate", 0)) > 0:
		mod_tags.append("制高点加成: 精准 +%d" % int(shot_eval["vantage_accurate"]))

	var total_attacks := int(weapon["attacks"])
	var auto_normals := mini(total_attacks, total_accurate)
	var to_roll := maxi(0, total_attacks - auto_normals)

	# Defender traits
	var def_save := int(defender["save"])
	if bool(shot_eval.get("protective", false)):
		def_save = maxi(2, def_save - 1)
		def_mod_tags.append("保护: 豁免+1")

	var def_crit_save := 6
	if has_chapter_tactic(def_side, defender, "hardy") or str(defender["op_id"]) == "pm_warrior":
		def_crit_save = 5

	# IMP-AOD Stealthy (隐匿) & Sniper Camo Cloak (迷彩斗篷):
	# - Stealthy: on standard cover, choose 2 normal saves OR 1 crit save (does not stack with Vantage's improved cover,
	#   which already grants 2 normal OR 1 crit; DOES apply against Vantage Engage shots where cover_mode == "standard"!).
	# - Camo Cloak + team Stealthy: retains BOTH options simultaneously (1 crit + 1 normal cover save).
	var team_stealthy: bool = str(def_side.get("team_id", "")) == "IMP-AOD" and (
		str(def_side.get("primary_tactic", "")) == "stealthy"
		or str(def_side.get("secondary_tactic", "")) == "stealthy"
		or str(def_side.get("temp_tactic", "")) == "stealthy"
	)
	var camo_double: bool = bool(defender.get("has_innate_stealthy", false)) and team_stealthy
	var stealthy := has_chapter_tactic(def_side, defender, "stealthy")
	if camo_double and cover_mode in ["standard", "improved"]:
		cover_mode = "camo_double"
		def_mod_tags.append("迷彩斗篷+隐匿: 1暴+1普掩护豁免")
	elif stealthy and cover_mode == "standard":
		cover_mode = "stealth_choice"
		def_mod_tags.append("隐匿战术: 可选2普或1暴掩护豁免")

	var ammo_reroll: bool = int(attacker.get("ammo_resupply_tp", 0)) == int(state.get("tp", 1)) and not str(weapon.get("id", "")).begins_with("eq_")
	if ammo_reroll:
		mod_tags.append("弹药储备: 可重掷 1 枚攻击骰")

	return {
		"rules": w_rules,
		"attack_dice_count": to_roll,
		"auto_attack_normals": auto_normals,
		"effective_hit": effective_hit,
		"worst_effective_hit": effective_hit,
		"lethal_thresh": int(w_rules.get("lethal", 6)),
		"normal_dmg": normal_dmg,
		"crit_dmg": crit_dmg,
		"obscured": bool(shot_eval.get("obscured", false)) and not kas_scanned,
		"hoa_darkness": hoa_darkness,
		"hoa_dwellers": hoa_dwellers,
		"hoa_omen_att": _hoa_omen(attacker, att_side, def_side),
		"hoa_omen_def": _hoa_omen(defender, def_side, att_side),
		"hoa_wounded": hoa_wounded,
		"cover_mode": cover_mode,
		"kas_scanned": kas_scanned,
		"kas_def_reroll": kas_def_reroll,
		"kas_demo_reroll": kas_demo_reroll,
		"ci_wrath": ci_wrath,
		"ci_psychic_ranged": bool(w_rules.get("psychic", false)),
		"def_save": def_save,
		"def_crit_save": def_crit_save,
		"indomitus": def_side["active_ploys"].has("不屈不挠"),
		"point_blank": bool(shot_eval.get("point_blank", false)),
		"long_vigil": def_side["active_ploys"].has("漫长警戒") and KTGeometry.wholly_in_territory(defender, defender["side"], state),
		"ammo_reroll": ammo_reroll,
		"mod_tags": mod_tags,
		"def_mod_tags": def_mod_tags,
	}


static func create_shooting_session(
	attacker: Dictionary,
	defender: Dictionary,
	weapon: Dictionary,
	shot_eval: Dictionary,
	state: Dictionary,
	rng: RandomNumberGenerator,
	populate_secondary: bool = true,
	interactive: bool = false
) -> Dictionary:
	var profile := shooting_profile(attacker, defender, weapon, shot_eval, state)
	if bool(shot_eval.get("auspex", false)) and not bool(attacker.get("auspex_active", false)):
		attacker["auspex_active"] = true
		state["sides"][attacker["side"]]["auspex_used_tp"] = true
	var atk_dice := _roll_pool(profile["attack_dice_count"], rng) if not interactive else []
	var w_rules: Dictionary = profile["rules"]
	var pending_targets: Array[Dictionary] = []
	var multi_mode: String = ""
	if populate_secondary:
		var blast_x: float = float(w_rules.get("blast", 0.0))
		var torrent_x: float = float(w_rules.get("torrent", 0.0))
		if blast_x > 0.01:
			multi_mode = "blast"
			pending_targets = KTGeometry.get_blast_secondary_targets(attacker, defender, weapon, shot_eval, state)
		elif torrent_x > 0.01:
			multi_mode = "torrent"
			pending_targets = KTGeometry.get_torrent_secondary_targets(attacker, defender, weapon, state)

	var session := {
		"kind": "shooting",
		"step": "attack_pending" if interactive else "attack_reroll",
		"interactive": interactive,
		"attacker_uid": attacker["uid"],
		"defender_uid": defender["uid"],
		"attacker_side": attacker["side"],
		"defender_side": defender["side"],
		"weapon": weapon,
		"hoa_darkness_selected": false,
		"hoa_dwellers_used": false,
		"ci_wrath_used": false,
		"ci_embers_checked": false,
		"kas_shooting_targets": [defender["uid"]] + pending_targets.map(func(entry: Dictionary): return entry["defender_uid"]),
		"improved_cover_choice": "2norm", # "2norm" | "1crit" (Rulebook p.36 L1528-1529)
		"def_total": 3,
		"long_vigil_used": false,
		"atk_dice": atk_dice,
		"def_dice": [],
		"auto_def_normals": 0,
		"auto_def_crits": 0,
		"balanced_used": false,
		"ceaseless_used": false,
		"relentless_used": false,
		"ammo_reroll_used": false,
		"purity_seal_used": false,
		"transhuman_used": false,
		"indomitus_used": false,
		"curse_of_rot_used": false,
		"retained_atk": {"crits": 0, "normals": 0, "devastating_mw": 0},
		"resolution_log": [],
		"rule_events": [],
		"total_damage_dealt": 0,
		"fnp_rolls": [],
		"hot_self_dmg": 0,
		"hot_resolved": false,
		"multi_mode": multi_mode, # "" | "blast" | "torrent"
		"multi_index": 1,
		"multi_total": 1 + pending_targets.size(),
		"pending_targets": pending_targets,
	}
	session.merge(profile)
	_hoa_apply_omen(atk_dice, session["hoa_omen_att"], rng)
	return session


static func _roll_pool(count: int, rng: RandomNumberGenerator) -> Array:
	var pool: Array = []
	for i in range(count):
		pool.append({"id": i, "val": _roll_d6(rng), "rerolled": false, "locked": false})
	return pool


static func roll_shooting_pool(session: Dictionary, rng: RandomNumberGenerator) -> bool:
	match session.get("step"):
		"attack_pending":
			session["atk_dice"] = _roll_pool(session["attack_dice_count"], rng)
			_hoa_apply_omen(session["atk_dice"], session.get("hoa_omen_att", ""), rng)
			session["step"] = "attack_reroll"
		"defence_pending":
			var count := maxi(0, int(session["def_total"]) - int(session["auto_def_crits"]) - int(session["auto_def_normals"]))
			session["def_dice"] = _roll_pool(count, rng)
			_hoa_apply_omen(session["def_dice"], session.get("hoa_omen_def", ""), rng)
			session["step"] = "defence_roll"
		_:
			return false
	return true


const REROLL_NAMES := {
	"balanced": "平衡", "ceaseless": "无休", "relentless": "毫不留情", "cp": "指挥重投", "ammo": "弹药储备",
	"long_vigil": "漫长警戒", "xenos": "异形，决不饶恕", "xenos_face": "异形，决不饶恕",
	"kas_cover": "利用掩体", "kas_demo": "防爆内衬", "kas_neutralize": "“消灭目标” (1 CP)",
	"hoa_sensory": "感官刺激", "hoa_omen": "预示", "hoa_dwellers": "夜之住民", "hoa_prey": "“掠食伤者”",
	"ld_malice": "炽热恨意", "ci_wrath": "毅然怒火", "ci_hatred": "炽热憎恨 · 毫不留情", "ci_hatred_face": "炽热憎恨 · 无休",
}


static func combat_dice(session: Dictionary, pool: String) -> Array:
	if pool in ["att", "def"]:
		return session.get(pool, {}).get("rolls", [])
	return session.get(pool, [])


static func _combat_ploy_cost(session: Dictionary, side: String, id: String) -> int:
	var cost: Callable = session.get("hoa_ploy_cost", Callable())
	return int(cost.call(side, id)) if cost.is_valid() else 1


static func _pay_combat_ploy(session: Dictionary, side: String, id: String, side_state: Dictionary) -> void:
	side_state["cp"] = int(side_state["cp"]) - _combat_ploy_cost(session, side, id)
	var commit: Callable = session.get("hoa_commit_ploy_payment", Callable())
	if commit.is_valid():
		commit.call(side, id, 1)
	if id == "command_reroll":
		return
	var used: Array = side_state.get("used_ploys_tp", [])
	if not used.has(id):
		used.append(id)
		side_state["used_ploys_tp"] = used


static func reroll_options(session: Dictionary, pool: String, state: Dictionary) -> Array[String]:
	var options: Array[String] = []
	var step: String = session.get("step", "")
	if not ((step == "melee_reroll" and session.get("reroll_turn") == pool)
			or (step == "attack_reroll" and pool == "atk_dice")
			or (step == "defence_roll" and pool == "def_dice")):
		return options
	var use: Dictionary = session[pool] if pool in ["att", "def"] else session
	var rules: Dictionary = use.get("rules", {}) if pool != "def_dice" else {}
	for rule in ["balanced", "ceaseless", "relentless"]:
		if rules.get(rule, false) and not use.get(rule + "_used", false):
			options.append(rule)
	if pool == "atk_dice" and session.get("ammo_reroll", false) and not session.get("ammo_reroll_used", false):
		options.append("ammo")
	if pool == "def_dice" and session.get("long_vigil", false) and not session.get("long_vigil_used", false):
		options.append("long_vigil")
	var side: String = session["attacker_side"] if pool in ["att", "atk_dice"] else session["defender_side"]
	var side_state: Dictionary = state["sides"][side]
	var fighter := _find_op(state, session["attacker_uid"] if pool in ["att", "atk_dice"] else session["defender_uid"])
	if (fighter.get("team_id") == "XEN-HOA" and int(fighter.get("hoa_pain", 0)) > 0
			and not fighter.get("hoa_sensory_used", false) and not side_state.get("hoa_sensory_used", false)):
		options.append("hoa_sensory")
	var omen: String = use.get("hoa_omen", "") if pool in ["att", "def"] else session.get("hoa_omen_att" if pool == "atk_dice" else "hoa_omen_def", "")
	if omen == "ally":
		options.append("hoa_omen")
	if pool == "def_dice" and session.get("hoa_dwellers", false) and not session.get("hoa_dwellers_used", false):
		options.append("hoa_dwellers")
	var prey_cost: Callable = session.get("hoa_ploy_cost", Callable())
	if pool in ["att", "atk_dice"] and side_state.get("team_id") == "XEN-HOA" and use.get("hoa_wounded", false) and not side_state.get("used_ploys_tp", []).has("hoa_prey") and prey_cost.is_valid() and int(side_state["cp"]) >= int(prey_cost.call(side, "hoa_prey")):
		options.append("hoa_prey")
	if pool == "def_dice" and session.get("kas_def_reroll", false) and not session.get("kas_cover_used", false):
		options.append("kas_cover")
	if pool == "def_dice" and session.get("kas_demo_reroll", false) and not session.get("kas_demo_used", false):
		options.append("kas_demo")
	if pool == "def_dice" and session.get("ci_wrath", false) and not session.get("ci_wrath_used", false):
		options.append("ci_wrath")
	if pool != "def_dice" and side_state.get("ld_malice",0) > 0 and fighter.get("team_id") == LD.TEAM:
		var dice := combat_dice(session,pool)
		var successes := int(use.get("auto_attack_normals",0))
		for d in dice:
			if d.get("kas_relic_normal",false) or (not d.get("locked",false) and int(d.val) >= int(use.effective_hit)):
				successes += 1
		if not dice.any(func(d): return d.get("rerolled",false)) and successes < LD.level(fighter,state):
			options.append("ld_malice")
	var hatred := _ci_hatred_mode(session, pool, state, fighter)
	if not hatred.is_empty():
		options.append(hatred)
	if int(side_state["cp"]) >= _ci_ploy_cost(session, state, fighter, "command_reroll", side):
		options.append("cp")
	if int(side_state["cp"]) >= _combat_ploy_cost(session, side, "kas_neutralize") and pool == "atk_dice" and side_state.get("team_id") == "IMP-KAS" and not side_state.get("used_ploys_tp", []).has("kas_neutralize") and (session.get("kas_scanned", false) or session.get("cover_mode") == "none"):
		options.append("kas_neutralize")
	return options


static func valid_reroll_selection(dice: Array, indices: Array, mode: String) -> bool:
	if indices.is_empty() or (mode in ["ld_malice", "balanced", "cp", "ammo", "long_vigil", "kas_cover", "kas_demo", "hoa_dwellers", "ci_wrath"] and indices.size() != 1):
		return false
	var seen := {}
	var face := -1
	for i: int in indices:
		if i < 0 or i >= dice.size() or seen.has(i):
			return false
		var die: Dictionary = dice[i]
		if die.get("rerolled", false) or die.get("locked", false):
			return false
		if mode in ["ceaseless", "xenos_face", "hoa_sensory", "ci_hatred_face"] and face != -1 and die["val"] != face:
			return false
		if mode == "hoa_omen" and die["val"] != 1:
			return false
		face = int(die["val"])
		seen[i] = true
	return true


static func reroll_combat_dice(session: Dictionary, pool: String, indices: Array, mode: String, state: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var dice := combat_dice(session, pool)
	if mode not in reroll_options(session, pool, state) or not valid_reroll_selection(dice, indices, mode):
		return {"ok": false, "msg": "当前规则无法重投这些骰子"}
	if mode == "hoa_prey":
		var pay: Callable = session.get("hoa_use_ploy", Callable())
		if not pay.is_valid() or not pay.call(session["attacker_side"], "hoa_prey"):
			return {"ok": false, "msg": "当前无法发动掠食伤者"}
	if mode == "hoa_sensory":
		var wing := "attacker" if pool in ["att", "atk_dice"] else "defender"
		var fighter := _find_op(state, session[wing + "_uid"])
		fighter["hoa_pain"] = int(fighter["hoa_pain"]) - 1
		fighter["hoa_sensory_used"] = true
		state["sides"][session[wing + "_side"]]["hoa_sensory_used"] = true
	_apply_combat_reroll(session, pool, indices, mode, state, rng)
	return {"ok": true}


static func xenos_reroll_mode(session: Dictionary, pool: String, state: Dictionary) -> String:
	if not ((session.get("step") == "attack_reroll" and pool == "atk_dice")
			or (session.get("step") == "melee_reroll" and pool == session.get("reroll_turn"))):
		return ""
	var is_defender := pool == "def"
	var side: String = session["defender_side"] if is_defender else session["attacker_side"]
	if state["sides"][side]["team_id"] != "IMP-DW":
		return ""
	var target := _find_op(state, session["attacker_uid"] if is_defender else session["defender_uid"])
	var keywords: Array = target.get("keywords", [])
	if target.is_empty() or keywords.has("帝国"):
		return ""
	return "xenos_face" if keywords.has("混沌") else "xenos"


static func _apply_combat_reroll(session: Dictionary, pool: String, indices: Array, mode: String, state: Dictionary, rng: RandomNumberGenerator) -> void:
	var dice := combat_dice(session, pool)
	var side: String = session["attacker_side"] if pool in ["att", "atk_dice"] else session["defender_side"]
	var changes := PackedStringArray()
	for i: int in indices:
		var die: Dictionary = dice[i]
		var old: int = die["val"]
		die["val"] = _roll_d6(rng)
		die["rerolled"] = true
		changes.append("%d → %d" % [old, die["val"]])
	var use: Dictionary = session[pool] if pool in ["att", "def"] else session
	if mode == "ld_malice":
		state["sides"][side]["ld_malice"] -= 1
	elif mode == "cp":
		_ci_pay_ploy(session, state, _find_op(state, session["attacker_uid"] if pool in ["att", "atk_dice"] else session["defender_uid"]), "command_reroll", side)
	elif mode == "kas_neutralize":
		var side_state: Dictionary = state["sides"][side]
		_pay_combat_ploy(session, side, mode, side_state)
	elif mode in ["ci_hatred", "ci_hatred_face"]:
		_ci_pay_ploy(session, state, _find_op(state, session["attacker_uid"] if pool in ["att", "atk_dice"] else session["defender_uid"]), "ci_hatred", side)
		var granted := "ceaseless" if mode == "ci_hatred_face" else "relentless"
		use["rules"][granted] = true
		use[granted + "_used"] = true
	elif mode not in ["hoa_omen", "hoa_sensory", "hoa_prey"]:
		use[("ammo_reroll" if mode == "ammo" else mode) + "_used"] = true
	_log_event(session, str(REROLL_NAMES[mode]), "重投 " + "、".join(changes), pool, indices.duplicate(), "reroll")
	if pool in ["att", "def"]:
		session["reroll_passes"] = 0
		session["reroll_turn"] = "def" if pool == "att" else "att"


static func reroll_shooting_die(session: Dictionary, pool_key: String, die_idx: int, mode: String, state: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var dice: Array = session.get(pool_key, [])
	var indices: Array = [die_idx]
	if mode in ["ceaseless", "ci_hatred_face"] and valid_reroll_selection(dice, indices, mode):
		var face: int = dice[die_idx]["val"]
		indices.clear()
		for i in range(dice.size()):
			if dice[i]["val"] == face and valid_reroll_selection(dice, [i], mode):
				indices.append(i)
	return reroll_combat_dice(session, pool_key, indices, mode, state, rng)


static func _ci_ploy_cost(session: Dictionary, state: Dictionary, op: Dictionary, id: String, side := "") -> int:
	if CI.ploy_free(state, op):
		return 0
	# Martyr's Glory occurs after incapacitation and before removal.
	if (id == "ci_martyrs_glory" and CI.is_superior(op) and op.get("ci_inspired", false)
			and int(op.get("ci_exemplar_tp", 0)) != int(state["tp"])):
		return 0
	return _combat_ploy_cost(session, str(op.get("side", side)), id)


static func _ci_pay_ploy(session: Dictionary, state: Dictionary, op: Dictionary, id: String, side: String) -> void:
	if _ci_ploy_cost(session, state, op, id, side) > 0:
		_pay_combat_ploy(session, side, id, state["sides"][side])
		return
	var side_state: Dictionary = state["sides"][side]
	CI.consume_free(state, op)
	if id != "command_reroll":
		if not side_state.has("used_ploys_tp"):
			side_state["used_ploys_tp"] = []
		side_state["used_ploys_tp"].append(id)


static func _ci_can_pay_ploy(session: Dictionary, state: Dictionary, op: Dictionary, id: String) -> bool:
	if not CI.is_celestian(op):
		return false
	var side: Dictionary = state["sides"][op["side"]]
	return not side.get("used_ploys_tp", []).has(id) and int(side["cp"]) >= _ci_ploy_cost(session, state, op, id)


static func _ci_hatred_mode(session: Dictionary, pool: String, state: Dictionary, fighter: Dictionary) -> String:
	if pool == "def_dice" or not _ci_can_pay_ploy(session, state, fighter, "ci_hatred"):
		return ""
	var opponent := _find_op(state, session["attacker_uid"] if pool == "def" else session["defender_uid"])
	if opponent.is_empty() or _ci_keyword(opponent, "帝国", "IMPERIUM"):
		return ""
	var scope: Dictionary = session[pool] if pool in ["att", "def"] else session
	var rules: Dictionary = scope["rules"]
	if _ci_keyword(opponent, "混沌", "CHAOS") or _ci_keyword(opponent, "灵能者", "PSYKER"):
		return "" if rules.get("relentless", false) else "ci_hatred"
	return "" if rules.get("ceaseless", false) else "ci_hatred_face"


static func auto_ci_reroll(session: Dictionary, pool: String, state: Dictionary, rng: RandomNumberGenerator) -> bool:
	var fighter := _find_op(state, session["attacker_uid"] if pool in ["att", "atk_dice"] else session["defender_uid"])
	if not CI.is_celestian(fighter):
		return false
	var options := reroll_options(session, pool, state)
	var scope: Dictionary = session[pool] if pool in ["att", "def"] else session
	var hit := int(session["def_save"] if pool == "def_dice" else scope["effective_hit"])
	var dice := combat_dice(session, pool)
	for mode: String in ["ci_wrath", "ci_hatred", "ci_hatred_face", "cp"]:
		if mode not in options:
			continue
		var indices := best_free_reroll(dice, hit, mode)
		var ploy := "command_reroll" if mode == "cp" else "ci_hatred"
		if mode == "cp" and _ci_ploy_cost(session, state, fighter, ploy) > 0:
			continue
		if mode.begins_with("ci_hatred") and indices.size() < 2 and _ci_ploy_cost(session, state, fighter, ploy) > 0:
			continue
		if not indices.is_empty():
			return reroll_combat_dice(session, pool, indices, mode, state, rng)["ok"]
	return false


static func lock_in_shooting_attacks(session: Dictionary, state: Dictionary, rng: RandomNumberGenerator, defer_defence := false) -> void:
	## Evaluates Attack Retention (Lethal, Severe, Rending, Punishing isolated, Obscured, Devastating)
	## and rolls Defence Dice automatically with Piercing & Cover saves!
	var hit_req := int(session["effective_hit"])
	var lethal_req := int(session["lethal_thresh"])
	var obscured := bool(session["obscured"])
	var rules: Dictionary = session["rules"]

	var natural_crits: int = 0
	var rolled_normals: int = 0
	var failures: int = 0
	var relic_normals := 0

	for d in session["atk_dice"]:
		var v := int(d["val"])
		if d.get("kas_relic_normal", false):
			relic_normals += 1
		elif bool(d.get("locked", false)):
			# Curse of Rot: locked 3s cannot be retained as successes (so exclude from Purity Seals / Punishing!)
			continue
		elif v == 1:
			failures += 1
		elif v == 6 or (v >= hit_req and v >= lethal_req):
			# Rulebook p.93 & v11.5 §2.1: Lethal X+ only upgrades a SUCCESSFUL hit (natural 6 is always a crit).
			natural_crits += 1
		elif v >= hit_req:
			rolled_normals += 1
		else:
			failures += 1

	var retained_from_fail := int(session["auto_attack_normals"]) + relic_normals
	if session.get("hoa_darkness", false) and state.has("operatives"):
		_find_op(state, session["attacker_uid"]).erase("hoa_darkness_target")

	# Angels of Death Equipment: Purity Seals (纯洁印章) — 2+ fails -> discard 1, retain 1 normal
	var att_side: Dictionary = state["sides"][session["attacker_side"]]
	if has_equipment(att_side, "purityseals") and not bool(att_side.get("purity_used_tp", false)) and failures >= 2:
		failures -= 2
		retained_from_fail += 1
		att_side["purity_used_tp"] = true
		_log_event(session, "纯洁印章", "📜 纯洁印章自动生效：舍弃 2 枚失败骰，保底转化 1 枚普通命中！", "", [], "convert")

	if obscured:
		# KT3 Obscured: All crits become normals; Severe/Rending/Punishing cannot trigger; discard 1 success!
		var total_norm := natural_crits + rolled_normals + retained_from_fail
		natural_crits = 0
		if total_norm > 0:
			total_norm -= 1
			_log_event(session, "重型遮挡", "🌫️ 重型遮挡生效：暴击全部降为普通成功，并额外舍弃 1 枚命中！", "", [], "block")
		session["retained_atk"] = {"crits": 0, "normals": total_norm, "devastating_mw": 0}
	else:
		# Severe: if 0 crits and >=1 retained normal (rolled or auto-retained), upgrade 1 normal -> crit (disables Punishing/Rending)
		var used_severe := false
		if bool(rules.get("severe", false)) and natural_crits == 0 and (rolled_normals + retained_from_fail) > 0:
			if rolled_normals > 0:
				rolled_normals -= 1
			else:
				retained_from_fail -= 1
			natural_crits += 1
			used_severe = true
			_log_event(session, "严重", "🔥 【严重】词条触发：1 枚普通命中升格为暴击！", "", [], "upgrade")

		if session.get("hoa_darkness_selected", false) and rolled_normals + retained_from_fail > 0:
			if rolled_normals > 0:
				rolled_normals -= 1
			else:
				retained_from_fail -= 1
			natural_crits += 1
			_log_event(session, "死亡从暗中袭来", "一枚普通成功升为关键成功。", "atk_dice", [], "upgrade")
		if not used_severe:
			# Punishing: if >=1 crit and >=1 fail, convert 1 fail -> retained_from_fail (Audit Fix #3: cannot chain into Rending!)
			if bool(rules.get("punishing", false)) and natural_crits > 0 and failures > 0:
				failures -= 1
				retained_from_fail += 1
				_log_event(session, "重击", "🔨 【重击】词条触发：1 枚失败转化为普通命中！", "", [], "convert")
			# Rending: if >=1 crit and >=1 rolled_normal, upgrade 1 rolled_normal -> crit!
			if bool(rules.get("rending", false)) and natural_crits > 0 and rolled_normals > 0:
				rolled_normals -= 1
				natural_crits += 1
				_log_event(session, "撕裂", "⚡ 【撕裂】词条触发：1 枚自然普通命中升格为暴击！", "", [], "upgrade")

		var dev_x := int(rules.get("devastating", 0))
		var dev_mw := natural_crits * dev_x
		if dev_mw > 0:
			_log_event(session, "毁灭", "💥 【毁灭 %d】爆发：立即造成 %d 点致命伤害！" % [dev_x, dev_mw], "", [], "damage")

		session["retained_atk"] = {
			"crits": natural_crits,
			"normals": rolled_normals + retained_from_fail,
			"devastating_mw": dev_mw,
		}

	# --- Prepare & Roll Defence Pool ---
	var piercing := int(rules.get("piercing", 0))
	if int(session["retained_atk"]["crits"]) > 0:
		piercing = maxi(piercing, int(rules.get("piercing_crits", 0)))
	if piercing > 0:
		_log_event(session, "穿刺", "🎯 穿甲生效：防守方减少 %d 枚防御骰！" % piercing, "", [], "block")

	var pool := shooting_defence_pool(session["cover_mode"], piercing, session.get("improved_cover_choice", "2norm"))
	session["def_total"] = pool.x + pool.y + pool.z
	session["auto_def_normals"] = pool.x
	session["auto_def_crits"] = pool.y
	session["def_dice"] = [] if defer_defence else _roll_pool(pool.z, rng)
	_hoa_apply_omen(session["def_dice"], session.get("hoa_omen_def", ""), rng)
	session["step"] = "defence_pending" if defer_defence else "defence_roll"


## Counts of retained normal saves, retained critical saves, and dice to roll.
static func shooting_defence_pool(cover_mode: String, piercing: int, choice: String) -> Vector3i:
	var def_total := maxi(0, 3 - piercing)
	var auto_def_n := 0
	var auto_def_c := 0
	if cover_mode == "standard" and def_total > 0:
		auto_def_n = 1
	elif cover_mode in ["improved", "stealth_choice", "kas_camo"] and def_total > 0:
		# Rulebook p.36 L1528-1529 & IMP-AOD Stealthy: Defender chooses 1 Crit save OR 2 Normal saves.
		if choice == "1crit":
			auto_def_c = 1
		else:
			auto_def_n = mini(2, def_total)
	elif cover_mode == "camo_double" and def_total > 0:
		# IMP-AOD Sniper Camo Cloak + team Stealthy: retain BOTH options (1 Crit + 1 Normal cover save)
		auto_def_c = 1
		auto_def_n = 1 if def_total >= 2 else 0
	elif cover_mode == "stealth_upgraded" and def_total > 0:
		auto_def_c = 1
	return Vector3i(auto_def_n, auto_def_c, def_total - auto_def_n - auto_def_c)


## Rulebook p.36 L1528-1529 & IMP-AOD Stealthy: Switch Improved / Stealthy Cover save between "2norm" and "1crit"
## during defence_roll before any defence die reroll / Transhuman is used.
static func set_improved_cover_choice(session: Dictionary, choice: String, rng: RandomNumberGenerator) -> bool:
	if session.get("step") not in ["defence_pending", "defence_roll"] or session.get("cover_mode") not in ["improved", "stealth_choice", "kas_camo"]:
		return false
	if not (choice in ["2norm", "1crit"]):
		return false
	if str(session.get("improved_cover_choice", "2norm")) == choice:
		return true
	if bool(session.get("transhuman_used", false)):
		return false
	var cur_dice: Array = session.get("def_dice", [])
	for d_v in cur_dice:
		var dd: Dictionary = d_v
		if bool(dd.get("rerolled", false)) or bool(dd.get("locked", false)):
			return false
	var def_total: int = int(session.get("def_total", 3))
	if def_total <= 0:
		return false
	session["improved_cover_choice"] = choice
	var auto_n: int = 0
	var auto_c: int = 0
	if choice == "1crit":
		auto_c = 1
	else:
		auto_n = mini(2, def_total)
	var want_roll: int = maxi(0, def_total - auto_n - auto_c)
	if session["step"] == "defence_pending":
		want_roll = 0
	while cur_dice.size() > want_roll:
		cur_dice.pop_back()
	while cur_dice.size() < want_roll:
		cur_dice.append({
			"id": cur_dice.size(),
			"val": _roll_d6(rng),
			"rerolled": false,
			"locked": false,
		})
	_hoa_apply_omen(cur_dice, session.get("hoa_omen_def", ""), rng)
	session["auto_def_normals"] = auto_n
	session["auto_def_crits"] = auto_c
	return true


## CHAOS-PM Firefight Ploy: Curse of Rot (腐烂诅咒, 1CP, 1/TP)
## When a friendly PM is shooting against or shot by an enemy within 3" (or 7" if poisoned),
## after opponent rolls attack/defence dice: each rolled 3 inflicts 1 damage on that enemy and
## cannot be retained as a success or rerolled.
static func can_use_curse_of_rot(session: Dictionary, pool_key: String, state: Dictionary) -> Dictionary:
	if str(session.get("kind", "")) != "shooting" or bool(session.get("curse_of_rot_used", false)):
		return {"ok": false, "threes": 0, "pm_side": ""}
	var att := _find_op(state, str(session.get("attacker_uid", "")))
	var def := _find_op(state, str(session.get("defender_uid", "")))
	if att.is_empty() or def.is_empty():
		return {"ok": false, "threes": 0, "pm_side": ""}
	# pool_key == "atk_dice": opponent is attacker, PM is defender
	# pool_key == "def_dice": opponent is defender, PM is attacker
	var pm_op: Dictionary = def if pool_key == "atk_dice" else att
	var enemy_op: Dictionary = att if pool_key == "atk_dice" else def
	if bool(pm_op.get("incapacitated", false)) or bool(enemy_op.get("incapacitated", false)):
		return {"ok": false, "threes": 0, "pm_side": ""}
	if CI.is_celestian(enemy_op) or CI.witch_suppressed(state, pm_op) or CI.witch_suppressed(state, enemy_op):
		return {"ok": false, "threes": 0, "pm_side": ""}
	var pm_side_id := str(pm_op["side"])
	var pm_side: Dictionary = state["sides"][pm_side_id]
	if str(pm_side.get("team_id", "")) != "CHAOS-PM":
		return {"ok": false, "threes": 0, "pm_side": ""}
	var cost := _combat_ploy_cost(session, pm_side_id, "curse_of_rot")
	if (pm_side.get("used_ploys_tp", []) as Array).has("curse_of_rot") or int(pm_side.get("cp", 0)) < cost:
		return {"ok": false, "threes": 0, "pm_side": ""}
	var terrains: Array = state["map"]["terrains"]
	var z_pm := KTGeometry.elevation_at(pm_op["pos"], terrains)
	var z_en := KTGeometry.elevation_at(enemy_op["pos"], terrains)
	var dist := KTGeometry.edge_distance_3d(pm_op["pos"], float(pm_op["base_radius"]), z_pm, enemy_op["pos"], float(enemy_op["base_radius"]), z_en)
	var max_r := 7.05 if bool(enemy_op.get("poisoned", false)) else 3.05
	if dist > max_r:
		return {"ok": false, "threes": 0, "pm_side": ""}
	var threes := 0
	for d_v in session.get(pool_key, []):
		var dd: Dictionary = d_v
		if int(dd.get("val", 0)) == 3 and not bool(dd.get("locked", false)):
			threes += 1
	return {"ok": threes > 0, "threes": threes, "pm_side": pm_side_id, "enemy_uid": str(enemy_op["uid"]), "cost": cost}


static func apply_curse_of_rot(session: Dictionary, pool_key: String, state: Dictionary) -> Dictionary:
	var chk := can_use_curse_of_rot(session, pool_key, state)
	if not bool(chk["ok"]):
		return {"ok": false, "msg": "当前无法发动《腐烂诅咒》"}
	var pm_side_id := str(chk["pm_side"])
	var pm_side: Dictionary = state["sides"][pm_side_id]
	var enemy_op := _find_op(state, str(chk["enemy_uid"]))
	_pay_combat_ploy(session, pm_side_id, "curse_of_rot", pm_side)
	session["curse_of_rot_used"] = true
	var locked_indices: Array = []
	var dice: Array = session.get(pool_key, [])
	for i in range(dice.size()):
		var dd: Dictionary = dice[i]
		if int(dd.get("val", 0)) == 3 and not bool(dd.get("locked", false)):
			dd["locked"] = true
			locked_indices.append(i)
	var dmg := locked_indices.size()
	var before_hp: int = int(enemy_op["wounds_cur"])
	dmg = _intercept_damage(enemy_op, dmg, session)
	enemy_op["wounds_cur"] = maxi(0, before_hp - dmg)
	var lost: int = before_hp - int(enemy_op["wounds_cur"])
	_trigger_grandfathers_blessing_combat(enemy_op, lost, state, session)
	if int(enemy_op["wounds_cur"]) <= 0:
		enemy_op["incapacitated"] = true
		enemy_op["killed_by"] = str(session["defender_uid"] if pool_key == "atk_dice" else session["attacker_uid"])
	_log_event(session, "腐烂诅咒", "☠️ 腐烂诅咒生效：锁死 %d 枚 3 点骰（不可保留/重掷），对【%s】造成 %d 点伤害！" % [dmg, str(enemy_op["name"]), lost], pool_key, locked_indices, "damage")
	return {"ok": true, "dmg": lost, "locked": locked_indices}


static func finalize_shooting_resolution(session: Dictionary, state: Dictionary, rng: RandomNumberGenerator) -> void:
	## Optimal defence allocation + Disgustingly Resilient / Iron Halo / Poison / Hot resolution!
	var attacker := _find_op(state, str(session["attacker_uid"]))
	var defender := _find_op(state, str(session["defender_uid"]))
	if attacker.is_empty() or defender.is_empty():
		session["step"] = "resolved"
		return

	var def_side: Dictionary = state["sides"][session["defender_side"]]
	var save_req := int(session["def_save"])
	var crit_save_req := int(session["def_crit_save"])

	var def_crits := int(session["auto_def_crits"])
	var def_norms := int(session["auto_def_normals"])
	var def_fails := 0

	for d in session["def_dice"]:
		var v := int(d["val"])
		if bool(d.get("locked", false)):
			# Curse of Rot: locked 3s cannot be retained as successes (so exclude from Indomitus!)
			continue
		elif v == 1:
			def_fails += 1
		elif v >= crit_save_req:
			def_crits += 1
		elif v >= save_req:
			def_norms += 1
		else:
			def_fails += 1

	# Angels of Death Strategic Ploy: Indomitus (不屈不挠) — 2+ fails -> 1 normal save
	if def_side["active_ploys"].has("不屈不挠") and def_fails >= 2:
		def_fails -= 2
		def_norms += 1
		_log_event(session, "不屈不挠", "🛡️ 不屈不挠生效：防守方将 2 枚失败骰转化为 1 枚普通豁免！", "", [], "convert")

	# Angels of Death Firefight Ploy: Transhuman Physiology (超人体格) if applied
	if bool(session["transhuman_used"]) and def_norms > 0:
		def_norms -= 1
		def_crits += 1
		_log_event(session, "超人体格", "🧬 超人体格生效：1 枚普通豁免升格为暴击豁免！", "", [], "upgrade")

	var unblocked := _unblocked_shots(session, def_crits, def_norms)
	var atk_crits := unblocked.x
	var atk_norms := unblocked.y
	var c_dmg := int(session["crit_dmg"])
	var n_dmg := int(session["normal_dmg"])

	# Devastating resolves before unblocked attack dice.
	var hits: Array[Dictionary] = []
	var dev_mw := int(session["retained_atk"]["devastating_mw"])
	if dev_mw > 0:
		_queue_devastating_hits(hits, defender, dev_mw, state, session)
		for nearby: Dictionary in _area_devastating_targets(session, defender, state):
			_queue_devastating_hits(hits, nearby, dev_mw, state, session)
	for _i in range(atk_crits):
		hits.append({"uid": defender["uid"], "dmg": c_dmg, "normal": false, "devastating": false})
	for _i in range(atk_norms):
		hits.append({"uid": defender["uid"], "dmg": n_dmg, "normal": true, "devastating": false})
	session["ci_shot_hits"] = hits
	session["total_damage_dealt"] = 0
	_continue_shooting_damage(session, state, rng)


static func _queue_devastating_hits(hits: Array[Dictionary], target: Dictionary, total: int, state: Dictionary, session: Dictionary) -> void:
	var side: Dictionary = state["sides"][target["side"]]
	if CI.is_celestian(target) and has_equipment(side, "ci_relic"):
		var packet: int = session["rules"]["devastating"]
		for _i in range(int(session["retained_atk"]["crits"])):
			hits.append({"uid": target["uid"], "dmg": packet, "normal": false, "devastating": true})
	else:
		hits.append({"uid": target["uid"], "dmg": total, "normal": false, "devastating": true})


static func _continue_shooting_damage(session: Dictionary, state: Dictionary, rng: RandomNumberGenerator) -> void:
	var attacker := _find_op(state, session["attacker_uid"])
	var defender := _find_op(state, session["defender_uid"])
	var def_side: Dictionary = state["sides"][defender["side"]]
	var hits: Array = session["ci_shot_hits"]
	while not hits.is_empty():
		var hit: Dictionary = hits[0]
		var target := _find_op(state, hit["uid"])
		if target["incapacitated"]:
			hits.pop_front()
			continue
		if hit["normal"] and _legion_halo_offer(session,state,target,hit["dmg"]):
			return
		if hit["normal"] and _legion_block(session,target):
			hits.pop_front()
			continue
		if hit["normal"] and target.get("op_id") == "aod_captain" and not target.get("iron_halo_used", false):
			target["iron_halo_used"] = true
			_log_event(session, "钢铁光环", "✨ 钢铁光环触发！星际战士连长完全免疫了本次普通攻击骰伤害！", "", [], "block")
		elif _ci_relic_offer(session, state, target, hit["dmg"]):
			return
		else:
			var dealt := _apply_damage_instance(target, hit["dmg"], not hit["devastating"], state["sides"][target["side"]],
				state, session, rng, hit["normal"], bool(hit["devastating"]))
			if target["uid"] == defender["uid"]:
				session["total_damage_dealt"] += dealt
		hits.pop_front()
	session.erase("ci_shot_hits")
	var total_dealt: int = session["total_damage_dealt"]
	if defender["incapacitated"] and session["rules"].get("stinger", false) and defender["side"] != attacker["side"]:
		_hoa_resolve_stinger(attacker, defender, state, session, rng)

	# Poison weapon rule (毒素)
	if total_dealt > 0 and bool(session["rules"].get("poison", false)) and str(defender["team_id"]) != "CHAOS-PM":
		if not bool(defender.get("poisoned", false)):
			defender["poisoned"] = true
			_log_event(session, "毒素", "☣️ 【毒素】感染！【%s】获得纳垢毒素指示物！" % str(defender["name"]), "", [], "status")

	# Stun weapon rule on Crit hit (晕眩)
	if (int(session["retained_atk"]["crits"]) > 0 and bool(session["rules"].get("stun", false))
			and not defender["incapacitated"] and not (session.get("ci_psychic_ranged", false) and CI.is_celestian(defender))):
		if not has_chapter_tactic(def_side, defender, "resolute"):
			defender["apl_mod"] = maxi(-1, int(defender.get("apl_mod", 0)) - 1)
			defender["stun_skip_current_end"] = (str(state.get("active_op_uid", "")) == str(defender["uid"]))
			_log_event(session, "晕眩", "💫 【晕眩】暴击触发！【%s】APL -1！" % str(defender["name"]), "", [], "status")

	# Prune incapacitated targets from pending Blast / Torrent queue
	var pend: Array = session.get("pending_targets", [])
	var pi := pend.size() - 1
	while pi >= 0:
		var pt_d: Dictionary = pend[pi]
		var pop_op := _find_op(state, str(pt_d.get("defender_uid", "")))
		if pop_op.is_empty() or bool(pop_op.get("incapacitated", false)):
			pend.remove_at(pi)
		pi -= 1
	if attacker["incapacitated"]:
		pend.clear()

	# Hot weapon rule check (过热, Rulebook p.93 L2780-2782):
	# If the weapon is used multiple times in one action (e.g. Blast / Torrent), roll ONLY 1D6 at the end!
	if pend.is_empty():
		_resolve_hot_if_needed(session, attacker, state, rng)

	session["total_damage_dealt"] = total_dealt
	session["step"] = "resolved"
	if defender["incapacitated"]:
		_log_event(session, "击杀", "💀 【%s】耐伤归零，已被击杀残废！" % str(defender["name"]), "", [], "damage")


static func _ci_human_choice(session: Dictionary, state: Dictionary, side: String) -> bool:
	return session.get("ci_human_choices", false) and (state.get("mode") != "ai" or state.get("human_side") == side)


static func _ci_set_offer(session: Dictionary, kind: String, op: Dictionary, data: Dictionary = {}) -> void:
	session["ci_offer"] = {"kind": kind, "uid": op["uid"], "side": op["side"], "data": data}
	session["step"] = "ci_decision"


static func _ci_relic_offer(session: Dictionary, state: Dictionary, target: Dictionary, damage: int, data: Dictionary = {}) -> bool:
	if (damage <= 0 or not CI.is_celestian(target) or target.get("incapacitated", false)
			or session.get("ci_psychic_ranged", false) or session.has("ci_relic_next")
			or not _ci_human_choice(session, state, target["side"]) or not _ci_relic_available(session, state, target)):
		return false
	data["dmg"] = damage
	_ci_set_offer(session, "ci_relic", target, data)
	return true


static func _ci_relic_available(session: Dictionary, state: Dictionary, target: Dictionary) -> bool:
	var side: Dictionary = state["sides"][target["side"]]
	return (has_equipment(side, "ci_relic") and int(side.get("ci_relic_blocks", 0)) < 2
			and not session.get("ci_relic_sides", []).has(target["side"]))


static func _ci_roll_relic(session: Dictionary, state: Dictionary, target: Dictionary, rng: RandomNumberGenerator) -> bool:
	var faces := Dice.pool(rng,2 if target.get("ci_inspired",false) else 1,6,"圣徒遗物",target,"任一结果为 6 时忽略本枚攻击骰的伤害。")
	var blocked := faces.has(6)
	Dice.result(rng,"忽略本骰伤害" if blocked else "未能阻挡")
	if blocked:
		var side: Dictionary = state["sides"][target["side"]]
		side["ci_relic_blocks"] = int(side.get("ci_relic_blocks", 0)) + 1
		if not session.has("ci_relic_sides"):
			session["ci_relic_sides"] = []
		session["ci_relic_sides"].append(target["side"])
	_log_event(session, "圣徒遗物", "%s 掷出 %s。%s" % [target["name"], str(faces), "忽略本骰伤害。" if blocked else "检定未通过。"], "", [], "block")
	return blocked


static func resolve_ci_decision(session: Dictionary, choice: String, state: Dictionary, rng: RandomNumberGenerator) -> bool:
	var offer: Dictionary = session.get("ci_offer", {})
	if session.get("step") != "ci_decision" or offer.is_empty():
		return false
	var op := _find_op(state, offer["uid"])
	var data: Dictionary = offer["data"]
	match offer["kind"]:
		"ld_halo":
			if choice not in ["use","skip"]:
				return false
			session.erase("ci_offer")
			session["ld_halo_next"] = choice == "use"
			if session["kind"] == "shooting":
				_continue_shooting_damage(session,state,rng)
			else:
				session["step"] = "duel"
				execute_melee_step(session,data["action"],state,rng)
		"ci_relic":
			if choice not in ["use", "skip"]:
				return false
			session.erase("ci_offer")
			session["ci_relic_next"] = choice == "use" and _ci_roll_relic(session, state, op, rng)
			if session["kind"] == "shooting":
				_continue_shooting_damage(session, state, rng)
			else:
				session["step"] = "duel"
				execute_melee_step(session, data["action"], state, rng)
		"ci_faith_and_fury":
			if choice not in ["use", "skip"]:
				return false
			session.erase("ci_offer")
			if choice == "use":
				_ci_pay_ploy(session, state, op, "ci_faith_and_fury", op["side"])
				_ci_set_offer(session, "ci_faith_target", op, data)
			else:
				_ci_end_melee_strike(session, state, rng, data)
		"ci_faith_target":
			if choice not in data["targets"]:
				return false
			_ci_faith_damage(session, state, _find_op(state, choice), rng)
			data["targets"].erase(choice)
			if data["targets"].is_empty():
				session.erase("ci_offer")
				_ci_end_melee_strike(session, state, rng, data)
		"ci_martyrs_glory":
			var pool: Dictionary = session["def" if data["attacking"] else "att"]
			if choice not in ["skip", "strike_crit", "strike_norm"]:
				return false
			if choice != "skip":
				var key := "crits" if choice == "strike_crit" else "normals"
				if int(pool[key]) <= 0:
					return false
				_ci_pay_ploy(session, state, op, "ci_martyrs_glory", op["side"])
				session["ci_glory_strike"] = true
				session["turn"] = "defender" if data["attacking"] else "attacker"
				session["step"] = "duel"
				session.erase("ci_offer")
				execute_melee_step(session, choice, state, rng)
				return true
			(state.get("ci_delayed_martyrs", []) as Array).erase(op["uid"])
			session.erase("ci_offer")
			session["step"] = "duel"
			_advance_melee_turn(session, state)
		_:
			return false
	return true


static func _hoa_resolve_stinger(attacker: Dictionary, first: Dictionary, state: Dictionary, session: Dictionary, rng: RandomNumberGenerator) -> void:
	var queue: Array[Dictionary] = [first]
	var terrain: Array = state["map"]["terrains"]
	while not queue.is_empty():
		var origin: Dictionary = queue.pop_front()
		var pos: Vector2 = origin["pos"]
		var radius := float(origin["base_radius"])
		var z := KTGeometry.elevation_at(pos, terrain)
		for op: Dictionary in state["operatives"]:
			if op.get("incapacitated", false) or not op.get("deployed", true):
				continue
			var op_pos: Vector2 = op["pos"]
			var op_radius := float(op["base_radius"])
			var op_z := KTGeometry.elevation_at(op_pos, terrain)
			if KTGeometry.edge_distance_3d(pos, radius, z, op_pos, op_radius, op_z) > 2.00001 or not KTGeometry.has_visibility(pos, radius, z, op_pos, op_radius, op_z, terrain):
				continue
			var dealt := _apply_damage_instance(op, Dice.one(rng,3,"毒刺",op,"受到 D3 点波及伤害。",attacker["side"]), false, state["sides"][op["side"]], state, session, rng)
			_log_event(session, "毒刺", "%s 波及 %s，造成 %d 伤害。" % [origin["name"], op["name"], dealt], "", [], "damage")
			if op.get("incapacitated", false):
				op["killed_by"] = attacker["uid"]
				queue.append(op)


static func _unblocked_shots(session: Dictionary, def_crits: int, def_norms: int) -> Vector2i:
	var atk_crits := int(session["retained_atk"]["crits"])
	var atk_norms := int(session["retained_atk"]["normals"])
	var n_dmg := int(session["normal_dmg"])
	var c_dmg := int(session["crit_dmg"])

	# Exact optimal defence allocation (minimize total incoming damage; Rulebook p.16 & p.92 Brutal)
	var is_brutal_shot: bool = bool((session.get("rules", {}) as Dictionary).get("brutal", false))
	var eff_def_norms: int = 0 if is_brutal_shot else def_norms
	var best_rem_c: int = atk_crits
	var best_rem_n: int = atk_norms
	var best_dmg: int = 999999
	# Critical saves can cancel either hit type. Devastating damage was already set on retention.
	for crit_saves_on_crits in range(mini(def_crits, atk_crits) + 1):
		var crits_left := atk_crits - crit_saves_on_crits
		var normals_left := maxi(0, atk_norms - (def_crits - crit_saves_on_crits))
		# Two ordinary saves may cancel one remaining critical hit.
		var max_pairs := mini(crits_left, int(eff_def_norms / 2))
		for pairs in range(max_pairs + 1):
			var remaining_crits := crits_left - pairs
			var remaining_normals := maxi(0, normals_left - (eff_def_norms - pairs * 2))
			var damage := remaining_crits * c_dmg + remaining_normals * n_dmg
			if damage < best_dmg or (damage == best_dmg and remaining_crits < best_rem_c):
				best_dmg = damage
				best_rem_c = remaining_crits
				best_rem_n = remaining_normals
	return Vector2i(best_rem_c, best_rem_n)


## Conditional on the current attack dice and cover choice. This never advances match RNG or spends abilities.
static func shooting_forecast(session: Dictionary, state: Dictionary) -> Dictionary:
	if session.get("step") not in ["attack_reroll", "defence_pending", "defence_roll"]:
		return {}
	var shot := session
	if session["step"] == "attack_reroll":
		shot = session.duplicate(true)
		var snapshot := {"sides": state["sides"].duplicate(true)}
		lock_in_shooting_attacks(shot, snapshot, null, true)
	var defender := _find_op(state, str(shot["defender_uid"]))
	if defender.is_empty():
		return {}
	if shot.get("ci_psychic_ranged", false) and CI.is_celestian(defender):
		return {"damage": 0.0, "kill": 0.0, "injure": 0.0}
	var side: Dictionary = state["sides"][shot["defender_side"]]
	var hp: int = defender["wounds_cur"]
	var rolled := maxi(0, int(shot["def_total"]) - int(shot["auto_def_normals"]) - int(shot["auto_def_crits"]))
	var actual: bool = shot["step"] == "defence_roll"
	var combinations := 1 if actual else int(pow(6, rolled))
	var forced_sixes: bool = not actual and shot.get("hoa_omen_def", "") == "enemy"
	var total_weight := int(pow(36 if forced_sixes else 6, rolled))
	if actual:
		total_weight = 1
		rolled = shot["def_dice"].size()
	var weights := {}
	for code in range(combinations):
		var bits := code
		var crits := int(shot["auto_def_crits"])
		var normals := int(shot["auto_def_normals"])
		var fails := 0
		var face_weight := 1
		for i in range(rolled):
			if actual and shot["def_dice"][i].get("locked", false):
				continue
			var face := int(shot["def_dice"][i]["val"]) if actual else bits % 6 + 1
			bits = int(bits / 6)
			if forced_sixes and face != 6:
				face_weight *= 7
			if face > 1 and face >= int(shot["def_crit_save"]):
				crits += 1
			elif face > 1 and face >= int(shot["def_save"]):
				normals += 1
			else:
				fails += 1
		if fails >= 2 and side["active_ploys"].has("不屈不挠"):
			normals += 1
		if normals > 0 and shot["transhuman_used"]:
			normals -= 1
			crits += 1
		var unblocked := _unblocked_shots(shot, crits, normals)
		weights[unblocked] = int(weights.get(unblocked, 0)) + face_weight
	var expected := 0.0
	var kill := 0.0
	var injure := 0.0
	for outcome: Vector2i in weights:
		var normal_count := outcome.y
		if has_iron_halo(defender):
			normal_count = maxi(0, normal_count - 1)
		var distribution := {mini(hp, int(shot["retained_atk"]["devastating_mw"])): 1.0}
		var packets: Array[int] = []
		for i in range(outcome.x):
			packets.append(int(shot["crit_dmg"]))
		for i in range(normal_count):
			packets.append(_deathwatch_damage(defender, int(shot["normal_dmg"]), true, side, state, shot))
		for dmg: int in packets:
			var damage := _hoa_flayer_damage(defender, dmg)
			var reduction := 0.0
			if damage >= 3:
				if defender["team_id"] == "CHAOS-PM":
					reduction = 1.0 if defender.get("auto_resilient_active", false) else 0.5
				elif defender.get("hoa_drug") == "painbringer":
					reduction = 1.0 / 6.0
			var updated := {}
			for prior: int in distribution:
				var unm := mini(hp, prior + damage)
				var reduced := mini(hp, prior + damage - 1)
				var prob: float = distribution[prior]
				updated[unm] = float(updated.get(unm, 0.0)) + prob * (1.0 - reduction)
				if reduction > 0.0:
					updated[reduced] = float(updated.get(reduced, 0.0)) + prob * reduction
			distribution = updated
		var weight := float(weights[outcome]) / float(total_weight)
		for dealt: int in distribution:
			var probability: float = distribution[dealt] * weight
			expected += float(dealt) * probability
			if dealt >= hp:
				kill += probability
			elif hp * 2 >= int(defender["wounds_max"]) and (hp - dealt) * 2 < int(defender["wounds_max"]):
				injure += probability
	return {"damage": expected, "kill": clampf(kill, 0.0, 1.0), "injure": clampf(injure, 0.0, 1.0)}


static func _resolve_hot_if_needed(
	session: Dictionary,
	attacker: Dictionary,
	state: Dictionary,
	rng: RandomNumberGenerator
) -> void:
	if bool(session.get("hot_resolved", false)):
		return
	session["hot_resolved"] = true
	if bool(session["rules"].get("hot", false)) and not attacker.is_empty() and not bool(attacker["incapacitated"]):
		var hot_thresh: int = int(session.get("worst_effective_hit", session.get("effective_hit", 3)))
		var hot_roll := Dice.one(rng,6,"过热",attacker,"%d+ 安全，失败时受到骰面两倍的伤害。" % hot_thresh)
		Dice.result(rng, "反噬 · %d 点伤害" % (hot_roll*2) if hot_roll < hot_thresh else "通过 · 无反噬")
		if hot_roll < hot_thresh:
			var self_dmg := _intercept_damage(attacker, hot_roll * 2, session)
			var before_h := int(attacker["wounds_cur"])
			attacker["wounds_cur"] = maxi(0, before_h - self_dmg)
			var lost_h := before_h - int(attacker["wounds_cur"])
			session["hot_self_dmg"] = self_dmg
			_log_event(session, "过热", "⚠️ 等离子【过热】检定掷出 %d！%s 遭受 %d 点反噬灼伤！" % [hot_roll, str(attacker["name"]), self_dmg], "", [], "damage")
			_trigger_grandfathers_blessing_combat(attacker, lost_h, state, session)
			if int(attacker["wounds_cur"]) <= 0:
				attacker["incapacitated"] = true
				_log_event(session, "击杀", "💀 【%s】因等离子过热阵亡离场！" % str(attacker["name"]), "", [], "damage")
		else:
			_log_event(session, "过热", "✅ 等离子【过热】检定通过（掷出 %d）" % hot_roll, "", [], "damage")


## Advance a Blast / Torrent session to `pending_targets[target_idx]` (Rulebook p.92 L2728 & p.94 L2840).
static func advance_next_shooting_target(
	session: Dictionary,
	target_idx: int,
	state: Dictionary,
	rng: RandomNumberGenerator
) -> bool:
	var pend: Array = session.get("pending_targets", [])
	if target_idx < 0 or target_idx >= pend.size():
		return false
	var attacker := _find_op(state, str(session.get("attacker_uid", "")))
	if attacker.is_empty() or bool(attacker["incapacitated"]):
		pend.clear()
		return false
	var entry: Dictionary = pend[target_idx]
	pend.remove_at(target_idx)
	var next_def := _find_op(state, str(entry.get("defender_uid", "")))
	if next_def.is_empty() or bool(next_def["incapacitated"]):
		if pend.is_empty():
			_resolve_hot_if_needed(session, attacker, state, rng)
		return false
	var weapon: Dictionary = session.get("weapon", {})
	var next_eval: Dictionary = entry.get("shot_eval", {})
	var next_sess: Dictionary = create_shooting_session(attacker, next_def, weapon, next_eval, state, rng, false, bool(session.get("interactive", false)))
	var next_idx: int = int(session.get("multi_index", 1)) + 1
	var total_n: int = int(session.get("multi_total", next_idx))
	var m_mode: String = str(session.get("multi_mode", ""))
	var hot_done: bool = bool(session.get("hot_resolved", false))
	var kas_targets: Array = session.get("kas_shooting_targets", [])
	var worst_hit: int = maxi(int(session.get("worst_effective_hit", 3)), int(next_sess.get("effective_hit", 3)))
	for k in next_sess.keys():
		session[k] = next_sess[k]
	session["pending_targets"] = pend
	session["multi_mode"] = m_mode
	session["multi_index"] = next_idx
	session["multi_total"] = total_n
	session["hot_resolved"] = hot_done
	session["kas_shooting_targets"] = kas_targets
	session["worst_effective_hit"] = worst_hit
	return true


## End optional Torrent secondary targets early (Rulebook p.94 L2840: "选择任意数量的...作为次要目标").
static func skip_remaining_torrent_targets(
	session: Dictionary,
	state: Dictionary,
	rng: RandomNumberGenerator
) -> void:
	if str(session.get("multi_mode", "")) != "torrent":
		return
	(session.get("pending_targets", []) as Array).clear()
	var attacker := _find_op(state, str(session.get("attacker_uid", "")))
	_resolve_hot_if_needed(session, attacker, state, rng)


## AI / auto-resolver helper: pick 1 Crit cover save over 2 Normal cover saves whenever there is an incoming
## crit OR Piercing 2 leaves only 1 defence die (1 Crit strictly dominates 1 Normal).
static func auto_choose_cover_option(session: Dictionary, rng: RandomNumberGenerator) -> void:
	if not (str(session.get("cover_mode", "")) in ["improved", "stealth_choice"]):
		return
	var incoming_crits: int = int((session.get("retained_atk", {}) as Dictionary).get("crits", 0))
	if incoming_crits > 0 or int(session.get("def_total", 3)) <= 1:
		set_improved_cover_choice(session, "1crit", rng)


## Auto-resolve current + all pending Blast/Torrent targets for AI / headless playtests.
static func resolve_all_shooting_targets_auto(
	session: Dictionary,
	state: Dictionary,
	rng: RandomNumberGenerator
) -> void:
	var guard := 0
	while guard < 16:
		guard += 1
		if session["step"] in ["attack_pending", "defence_pending"]:
			roll_shooting_pool(session, rng)
		if str(session.get("step", "")) == "attack_reroll":
			lock_in_shooting_attacks(session, state, rng)
		if str(session.get("step", "")) == "defence_roll":
			auto_choose_cover_option(session, rng)
			finalize_shooting_resolution(session, state, rng)
		var pend: Array = session.get("pending_targets", [])
		if pend.is_empty():
			break
		if not advance_next_shooting_target(session, 0, state, rng):
			if (session.get("pending_targets", []) as Array).is_empty():
				break


static func _trigger_grandfathers_blessing_combat(
	victim: Dictionary,
	lost: int,
	state: Dictionary,
	session: Dictionary
) -> void:
	# Plague Marine Champion: Grandfather's Blessing (慈父赐福) — Poisoned enemy within 7" loses wounds -> heal up to 3/TP!
	if lost <= 0 or not bool(victim.get("poisoned", false)):
		return
	var terrains_gb: Array = state["map"]["terrains"]
	var z_tgt_gb := KTGeometry.elevation_at(victim["pos"], terrains_gb)
	for op in state["operatives"]:
		if not op["incapacitated"] and bool(op.get("deployed", true)) and str(op["op_id"]) == "pm_champion" and str(op["side"]) != str(victim["side"]):
			var z_op_gb := KTGeometry.elevation_at(op["pos"], terrains_gb)
			var d := KTGeometry.edge_distance_3d(op["pos"], float(op["base_radius"]), z_op_gb, victim["pos"], float(victim["base_radius"]), z_tgt_gb)
			var healed_tp := int(op.get("blessing_healed_tp", 0))
			if d <= 7.05 and healed_tp < 3 and int(op["wounds_cur"]) < int(op["wounds_max"]):
				var can_heal := mini(lost, mini(3 - healed_tp, int(op["wounds_max"]) - int(op["wounds_cur"])))
				if can_heal > 0:
					op["wounds_cur"] = int(op["wounds_cur"]) + can_heal
					op["blessing_healed_tp"] = healed_tp + can_heal
					_log_event(session, "慈父赐福", "💚 慈父赐福：瘟疫勇士吸收疫病恢复 +%d 耐伤！" % can_heal, "", [], "status")


static func _deathwatch_damage(target: Dictionary, raw_dmg: int, normal: bool, side: Dictionary, state: Dictionary, session: Dictionary) -> int:
	if session.get("kind") == "melee" and target.get("op_id") == "dw_crusher" and raw_dmg >= 3:
		return raw_dmg - 1
	var enemy_side := "B" if target["side"] == "A" else "A"
	if normal and raw_dmg >= 4 and side["active_ploys"].has("戮敌坚盾") and KTGeometry.wholly_in_territory(target, enemy_side, state):
		return raw_dmg - 1
	return raw_dmg


static func _hoa_flayer_damage(target: Dictionary, damage: int) -> int:
	return damage - 1 if damage >= 3 and target.get("op_id") == "hoa_flayer" else damage


static func ci_resilience_applies(target: Dictionary, state: Dictionary, weapon_damage: int) -> bool:
	return (weapon_damage >= 4 and CI.is_celestian(target) and target.get("ci_inspired", false)
		and state["sides"][target["side"]]["active_ploys"].has("神圣韧性"))


static func _apply_damage_instance(
	target: Dictionary,
	raw_dmg: int,
	is_attack_die: bool,
	target_side: Dictionary,
	state: Dictionary,
	session: Dictionary,
	rng: RandomNumberGenerator,
	normal := false,
	devastating := false,
	weapon_damage := -1
) -> int:
	if target["incapacitated"] or raw_dmg <= 0:
		return 0
	if session.get("ci_psychic_ranged", false) and CI.is_celestian(target):
		return 0
	if (is_attack_die or devastating) and CI.is_celestian(target):
		if session.has("ci_relic_next"):
			var blocked: bool = session["ci_relic_next"]
			session.erase("ci_relic_next")
			if blocked:
				return 0
		elif not _ci_human_choice(session, state, target["side"]) and _ci_relic_available(session, state, target):
			if _ci_roll_relic(session, state, target, rng):
				return 0
	var dmg := _deathwatch_damage(target, raw_dmg, normal, target_side, state, session) if is_attack_die else raw_dmg
	if dmg < raw_dmg:
		var rule := "勇猛好斗" if session.get("kind") == "melee" and target.get("op_id") == "dw_crusher" else "戮敌坚盾"
		_log_event(session, rule, "%d → %d 伤害" % [raw_dmg, dmg], "", [], "block")
	if is_attack_die and session.get("kind") == "melee" and ci_resilience_applies(target, state, raw_dmg if weapon_damage < 0 else weapon_damage):
		dmg -= 1
		_log_event(session, "神圣韧性", "%s 受到的武器伤害减少 1 点。" % target["name"], "", [], "block")

	# Plague Marines: Disgustingly Resilient (恼人韧性) — Attack die >= 3 dmg -> roll D6 4+ reduce by 1!
	if is_attack_die and str(target["team_id"]) == "CHAOS-PM" and dmg >= 3:
		if bool(target.get("auto_resilient_active", false)):
			dmg = maxi(2, dmg - 1)
			_log_event(session, "恶心韧性", "🦠 恶心韧性生效：免掷直接减免 1 点伤害（%d → %d）" % [raw_dmg, dmg], "", [], "block")
		else:
			var fnp := Dice.one(rng,6,"恼人韧性",target,"4+ 时本次武器伤害减少 1 点。")
			Dice.result(rng, "减免 1 点伤害" if fnp >= 4 else "未减免")
			session["fnp_rolls"].append(fnp)
			if fnp >= 4:
				dmg -= 1
				_log_event(session, "恼人韧性", "🦠 恼人韧性检定 %d (4+成功)：减免 1 点伤害（%d → %d）" % [fnp, raw_dmg, dmg], "", [], "block")
	if normal and dmg >= 3 and has_kas_skill(target_side, target, "calm"):
		var absorbed: Array = session.get("kas_calm_targets", [])
		if not absorbed.has(target["uid"]):
			absorbed.append(target["uid"])
			session["kas_calm_targets"] = absorbed
			dmg -= 1
			_log_event(session, "沉着冷静", "%s 本次流程首次受到的合格普通伤害减少 1 点。" % target["name"], "", [], "block")
	if is_attack_die:
		var reduced := _hoa_flayer_damage(target, dmg)
		if reduced < dmg:
			dmg = reduced
			_log_event(session, "不觉疼痛", "%s 减少 1 点武器伤害。" % target["name"], "", [], "block")
	if is_attack_die and dmg >= 3 and target.get("hoa_drug") == "painbringer":
		var dose_roll := Dice.one(rng,6,"痛苦使者",target,"掷出 6 时本次武器伤害减少 1 点。")
		Dice.result(rng,"减免 1 点伤害" if dose_roll == 6 else "未减免")
		if dose_roll == 6:
			dmg -= 1
		_log_event(session, "痛苦使者", "%s 掷出 %d，受到 %d 点伤害。" % [target["name"], dose_roll, dmg], "", [], "block")
	dmg = _intercept_damage(target, dmg, session)

	var before := int(target["wounds_cur"])
	target["wounds_cur"] = maxi(0, before - dmg)
	var lost := before - int(target["wounds_cur"])

	_trigger_grandfathers_blessing_combat(target, lost, state, session)

	if int(target["wounds_cur"]) <= 0:
		target["incapacitated"] = true
		# Remembered for tac ops that care who made the kill (主宰 / 击溃)
		var att_uid := str(session.get("attacker_uid", ""))
		target["killed_by"] = str(session.get("defender_uid", "")) if str(target["uid"]) == att_uid and session.get("kind") == "melee" else att_uid
		var killer := _find_op(state, target["killed_by"])
		if CI.is_celestian(killer) and killer["side"] != target["side"] and int(target["wounds_max"]) >= 6:
			killer["ci_inspired"] = true
	return lost


static func _intercept_damage(target: Dictionary, damage: int, session: Dictionary) -> int:
	var interceptor: Callable = session.get("damage_interceptor", Callable())
	return int(interceptor.call(target, damage, session)) if interceptor.is_valid() else damage


static func _area_devastating_targets(session: Dictionary, centre: Dictionary, state: Dictionary) -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	var radius := float(session["rules"].get("devastating_radius", 0.0))
	if radius <= 0.0:
		return targets
	var terrains: Array = state["map"]["terrains"]
	var height := KTGeometry.elevation_at(centre["pos"], terrains)
	for op: Dictionary in state["operatives"]:
		if op == centre or op["incapacitated"] or not op.get("deployed", true):
			continue
		var h := KTGeometry.elevation_at(op["pos"], terrains)
		if KTGeometry.edge_distance_3d(centre["pos"], centre["base_radius"], height, op["pos"], op["base_radius"], h) > radius + 0.0001:
			continue
		if not KTGeometry.has_visibility(centre["pos"], centre["base_radius"], height, op["pos"], op["base_radius"], h, terrains):
			continue
		if op.get("op_id") == "kas_demo":
			_log_event(session, "防爆内衬", "%s 免疫旁及的范围毁灭。" % op["name"], "", [], "block")
			continue
		targets.append(op)
	return targets


# ==============================================================================
# MELEE ALTERNATING DUEL ENGINE (Simultaneous Roll -> Strike / Parry Turn-by-Turn)
# ==============================================================================

static func create_melee_session(
	attacker: Dictionary,
	defender: Dictionary,
	att_weapon: Dictionary,
	def_weapon: Dictionary,
	state: Dictionary,
	rng: RandomNumberGenerator,
	interactive: bool = false
) -> Dictionary:
	if att_weapon["rules"].get("phase_sweep", false) and attacker.get("dw_sweep_targets", []).has(defender["uid"]):
		for profile: Dictionary in attacker["weapons"]:
			if profile["kind"] == "melee" and not profile["rules"].get("phase_sweep", false):
				att_weapon = profile
				break
	var att_pool := _build_melee_fighter_pool(attacker, defender, att_weapon, true, state, rng, interactive)
	var def_pool := _build_melee_fighter_pool(defender, attacker, def_weapon, false, state, rng, interactive)
	attacker["shock_assault_active"] = false
	var sess := {
		"kind": "melee",
		"step": "melee_attack_pending" if interactive else "duel",
		"turn": "attacker",
		"reroll_turn": "att",
		"reroll_passes": 0,
		"attacker_uid": attacker["uid"],
		"defender_uid": defender["uid"],
		"attacker_side": attacker["side"],
		"defender_side": defender["side"],
		"att": att_pool,
		"def": def_pool,
		"att_first_strike_done": false,
		"def_first_strike_done": false,
		"att_shock_done": false,
		"def_shock_done": false,
		"resolution_log": [],
		"fnp_rolls": [],
	}
	if not interactive:
		_record_phase_sweep(sess, state)
		_begin_melee_duel(sess, state)
	return sess


static func roll_melee_pool(session: Dictionary, state: Dictionary, rng: RandomNumberGenerator) -> bool:
	var step: String = session.get("step", "")
	if step not in ["melee_attack_pending", "melee_defence_pending"]:
		return false
	var attack := step == "melee_attack_pending"
	var pool: Dictionary = session["att"] if attack else session["def"]
	if attack:
		_record_phase_sweep(session, state)
	var opposing_side: String = session["defender_side"] if attack else session["attacker_side"]
	if pool.get("hoa_coating", false):
		var own: Dictionary = state["sides"][session["attacker_side"] if attack else session["defender_side"]]
		if int(own.get("hoa_coating_used", 0)) < 2:
			own["hoa_coating_used"] = int(own.get("hoa_coating_used", 0)) + 1
			pool["lethal_thresh"] = mini(int(pool["lethal_thresh"]), 5)
			pool["rules"]["lethal"] = pool["lethal_thresh"]
			_log_event(session, "剧毒涂层", "本次近战的武器获得致命 5+。", "att" if attack else "def", [], "info")
	_roll_melee_fighter(pool, state["sides"][opposing_side], rng)
	session["step"] = "melee_defence_pending" if attack else "melee_reroll"
	return true


static func choose_melee_profile(session: Dictionary, pool: String, weapon: Dictionary, state: Dictionary, rng: RandomNumberGenerator) -> bool:
	if session.get("step") != ("melee_attack_pending" if pool == "att" else "melee_defence_pending"):
		return false
	var fighter := _find_op(state, session["attacker_uid"] if pool == "att" else session["defender_uid"])
	var opponent := _find_op(state, session["defender_uid"] if pool == "att" else session["attacker_uid"])
	if weapon not in fighter["weapons"] or weapon["kind"] != "melee":
		return false
	if pool == "att" and weapon["rules"].get("phase_sweep", false) and fighter.get("dw_sweep_targets", []).has(opponent["uid"]):
		return false
	var source := fighter.duplicate()
	source["shock_assault_active"] = session[pool]["shock_assault"]
	var coating: bool = session[pool].get("hoa_coating", false)
	session[pool] = _build_melee_fighter_pool(source, opponent, weapon, pool == "att", state, rng, true)
	session[pool]["hoa_coating"] = coating
	return true


static func can_use_digital_weapons(session: Dictionary, state: Dictionary) -> bool:
	if session.get("step") != "melee_pre_exchange":
		return false
	var side: Dictionary = state["sides"][session["attacker_side"]]
	return has_equipment(side, "dw_rule_3") and int(side.get("dw_digital_used_tp", 0)) != int(state["tp"])


static func use_digital_weapons(session: Dictionary, state: Dictionary, rng: RandomNumberGenerator) -> bool:
	if not can_use_digital_weapons(session, state):
		return false
	var target := _find_op(state, session["defender_uid"])
	if target.is_empty() or target["incapacitated"]:
		return false
	state["sides"][session["attacker_side"]]["dw_digital_used_tp"] = state["tp"]
	_apply_damage_instance(target, 1, false, state["sides"][target["side"]], state, session, rng)
	_log_event(session, "指间武器", "重投结束后，对 %s 造成 1 点伤害。" % target["name"], "", [], "damage")
	if target["incapacitated"]:
		session["step"] = "resolved"
	else:
		_begin_melee_duel(session, state)
	return true


static func skip_melee_pre_exchange(session: Dictionary, state: Dictionary) -> bool:
	if session.get("step") != "melee_pre_exchange":
		return false
	_begin_melee_duel(session, state)
	return true


static func _record_phase_sweep(session: Dictionary, state: Dictionary) -> void:
	if not session["att"]["rules"].get("phase_sweep", false):
		return
	var actor := _find_op(state, session["attacker_uid"])
	var used: Array = actor.get("dw_sweep_targets", [])
	if not used.has(session["defender_uid"]):
		used.append(session["defender_uid"])
	actor["dw_sweep_targets"] = used


static func phase_sweep_targets(session: Dictionary, state: Dictionary) -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	if session.get("step") != "resolved" or not session["att"]["rules"].get("phase_sweep", false):
		return targets
	var actor := _find_op(state, session["attacker_uid"])
	if actor.is_empty() or actor["incapacitated"] or not (state.get("active_op_uid") == actor["uid"] or state.get("guard_combat_uid") == actor["uid"]):
		return targets
	var used: Array = actor.get("dw_sweep_targets", [])
	for target: Dictionary in KTGeometry.is_in_enemy_control_range(actor, actor["pos"], state):
		if not target["incapacitated"] and target["uid"] not in used and target["uid"] != session["defender_uid"]:
			targets.append(target)
	return targets


static func pass_melee_reroll(session: Dictionary, pool: String, state: Dictionary) -> bool:
	if session.get("step") != "melee_reroll" or session.get("reroll_turn") != pool:
		return false
	session["reroll_passes"] = int(session["reroll_passes"]) + 1
	if int(session["reroll_passes"]) == 2:
		_retain_melee_fighter(session["att"], state["sides"][session["attacker_side"]])
		_retain_melee_fighter(session["def"], state["sides"][session["defender_side"]])
		session["step"] = "melee_pre_exchange"
		if not can_use_digital_weapons(session, state):
			_begin_melee_duel(session, state)
	else:
		session["reroll_turn"] = "def" if pool == "att" else "att"
	return true


static func _begin_melee_duel(sess: Dictionary, state: Dictionary) -> void:
	sess["step"] = "duel"
	var attacker := _find_op(state, sess["attacker_uid"])
	var defender := _find_op(state, sess["defender_uid"])
	var att_pool: Dictionary = sess["att"]
	var def_pool: Dictionary = sess["def"]
	if att_pool.get("hoa_darkness", false):
		attacker.erase("hoa_darkness_target")
	var opening: Array[String] = []
	for pair in [["attacker", att_pool], ["defender", def_pool]]:
		if pair[1].get("opening_parry", false) and int(pair[1]["crits"]) + int(pair[1]["normals"]) > 0:
			opening.append(pair[0])
	if not opening.is_empty():
		sess["opening_parries"] = opening
		sess["turn"] = opening[0]
	sess["resolution_log"].append("⚔️ 近战搏杀开启！【%s】(%d暴/%d普) vs 【%s】(%d暴/%d普)" % [
		attacker["name"], att_pool["crits"], att_pool["normals"], defender["name"], def_pool["crits"], def_pool["normals"]
	])
	# Rulebook p.94 (L2837): Stun triggers in the Roll Attack Dice step whenever any Critical success is RETAINED.
	if int(att_pool["crits"]) > 0 and bool(att_pool["rules"].get("stun", false)) and not bool(defender["incapacitated"]) and not bool(def_pool["resolute"]):
		defender["apl_mod"] = maxi(-1, int(defender.get("apl_mod", 0)) - 1)
		defender["stun_skip_current_end"] = (str(state.get("active_op_uid", "")) == str(defender["uid"]))
		_log_event(sess, "晕眩", "💫 【晕眩】暴击保留触发：【%s】APL -1！" % str(defender["name"]), "", [], "status")
	if int(def_pool["crits"]) > 0 and bool(def_pool["rules"].get("stun", false)) and not bool(attacker["incapacitated"]) and not bool(att_pool["resolute"]):
		attacker["apl_mod"] = maxi(-1, int(attacker.get("apl_mod", 0)) - 1)
		attacker["stun_skip_current_end"] = (str(state.get("active_op_uid", "")) == str(attacker["uid"]))
		_log_event(sess, "晕眩", "💫 【晕眩】反击暴击保留触发：【%s】APL -1！" % str(attacker["name"]), "", [], "status")
	if opening.is_empty():
		_start_melee_exchange(sess, state)


static func _build_melee_fighter_pool(
	fighter: Dictionary,
	opponent: Dictionary,
	weapon: Dictionary,
	is_attacker: bool,
	state: Dictionary,
	rng: RandomNumberGenerator,
	interactive: bool = false
) -> Dictionary:
	var side_state: Dictionary = state["sides"][fighter["side"]]
	var opp_side: Dictionary = state["sides"][opponent["side"]]
	var rules: Dictionary = weapon.get("rules", {}).duplicate(true)
	var tags: Array[String] = []
	var ci_crit_bonus := _ci_weapon_rules(fighter, opponent, weapon, rules, tags, state, is_attacker)
	if side_state["active_ploys"].has("刀艺师"):
		rules["rending"] = true
		tags.append("刀艺师：撕裂")
	var hoa_wounded := int(opponent["wounds_cur"]) < int(opponent["wounds_max"])
	if is_attacker and side_state["active_ploys"].has("无情施虐者") and hoa_wounded:
		rules["balanced"] = true
		tags.append("无情施虐者：平衡")
	var hoa_darkness: bool = is_attacker and state.get("active_op_uid") == fighter["uid"] and not state.get("active_is_counteract", false) and fighter.get("hoa_darkness_target") == opponent["uid"]
	if weapon.get("id") == "hoa_blade_set" and has_equipment(side_state, "hoa_blades"):
		weapon = weapon.duplicate(true)
		weapon["attacks"] = int(weapon["attacks"]) + 1
		tags.append("凶险利刃：攻击 +1")
	if side_state.get("dw_mission_order", "") == opponent.get("order", "engage"):
		rules["balanced"] = true
		tags.append("任务战术：平衡")
	if str(weapon.get("id")) == "dw_crusher_hammer":
		if is_attacker:
			rules["brutal"] = true
			tags.append("残暴突袭：残暴")
		if state.get("active_op_uid") == fighter["uid"] and fighter.get("actions_taken", []).has("charge"):
			rules["ceaseless"] = true
			tags.append("残暴突袭：无休")

	# Chapter Tactics & Ploys
	if has_chapter_tactic(side_state, fighter, "aggressive"):
		rules["rending"] = true
		tags.append("猛攻: 撕裂")
	var dueller := has_chapter_tactic(side_state, fighter, "dueller")
	if dueller:
		tags.append("决斗家: 普骰可挡暴击")
	var resolute := has_chapter_tactic(side_state, fighter, "resolute")

	if str(side_state.get("combat_doctrine", "")) == "assault":
		rules["balanced"] = true
		tags.append("突击条令: 平衡")
	var fighter_moved_act: float = float(fighter.get("moved_distance_activation", fighter.get("moved_distance_tp", 0.0)))
	if side_state["active_ploys"].has("慢步死亡") and (not is_attacker or fighter_moved_act <= 3.05):
		rules["ceaseless"] = true
		tags.append("慢步死亡: 无休")

	var shock_assault := is_attacker and bool(fighter.get("shock_assault_active", false))
	if shock_assault:
		rules["shock"] = true
		tags.append("震慑突袭: 震荡 & 首击+1伤")

	# Combat Support (+1 hit per friendly engaged with opponent and not engaged with other enemies)
	var assists := 0
	if not has_chapter_tactic(opp_side, opponent, "siege_specialist"):
		var terrains: Array = state["map"]["terrains"]
		var z_opp := KTGeometry.elevation_at(opponent["pos"], terrains)
		for ally in state["operatives"]:
			if ally["incapacitated"] or not bool(ally.get("deployed", true)) or ally["side"] != fighter["side"] or ally["uid"] == fighter["uid"]:
				continue
			var z_ally := KTGeometry.elevation_at(ally["pos"], terrains)
			var r_ally := float(ally["base_radius"])
			if not KTGeometry.in_control_range_at(ally["pos"], r_ally, z_ally, opponent["pos"], float(opponent["base_radius"]), z_opp, terrains):
				continue
			var engaged_other := false
			for other_e in state["operatives"]:
				if other_e["incapacitated"] or not bool(other_e.get("deployed", true)) or other_e["side"] == fighter["side"] or other_e["uid"] == opponent["uid"]:
					continue
				var z_oe := KTGeometry.elevation_at(other_e["pos"], terrains)
				if KTGeometry.in_control_range_at(ally["pos"], r_ally, z_ally, other_e["pos"], float(other_e["base_radius"]), z_oe, terrains):
					engaged_other = true
					break
			if not engaged_other:
				assists += 1
	if assists > 0:
		tags.append("友方围攻协助 +%d" % assists)

	var ignore_wounded: bool = bool(side_state["active_ploys"].has("他们无所畏惧")) or (str(side_state["team_id"]) == "CHAOS-PM" and bool(side_state.get("has_plague_bell", false)))
	var wounded: bool = (int(fighter["wounds_cur"]) * 2 < int(fighter["wounds_max"])) and not ignore_wounded
	var hit_delta := -assists
	if wounded:
		hit_delta += 1
		tags.append("受创+1")
	elif CI.null_field_affects(state, fighter):
		hit_delta += 1
		tags.append("虚无力场：命中恶化 +1")
	elif is_contagion_affected(fighter, state):
		hit_delta += 1
		tags.append("传染+1")

	var effective_hit := clampi(int(weapon["hit"]) + hit_delta, 2, 6)
	if str(weapon.get("id", "")).begins_with("dw_blade_"):
		effective_hit = mini(int(weapon["hit"]), effective_hit)
		tags.append("适应性剑术")
	var n_dmg := int(weapon["normal_dmg"])
	var c_dmg := int(weapon["crit_dmg"]) + ci_crit_bonus
	if fighter.get("team_id") == LD.TEAM and LD.level(fighter,state) == 4:
		n_dmg += 1
		c_dmg += 1
		tags.append("焚身业火 IV · 伤害 +1/+1")
	if fighter.has("ld_wrath"):
		rules[fighter["ld_wrath"]] = true
	if bool(rules.get("toxic", false)) and bool(opponent.get("poisoned", false)):
		n_dmg += 1
		c_dmg += 1
		tags.append("剧毒 +1/+1")
	var kas_cadia := has_kas_skill(side_state, fighter, "cadia")
	if kas_cadia:
		weapon = weapon.duplicate(true)
		weapon["attacks"] = mini(4, int(weapon["attacks"]) + 1)
		tags.append("为了卡迪亚！ · 首次出击 +1 伤害")
	if fighter.get("team_id") == LD.TEAM and is_attacker and side_state["active_ploys"].has("超自然伟力"):
		weapon = weapon.duplicate(true)
		weapon["attacks"] = mini(5,weapon["attacks"]+1)
		tags.append("超自然伟力")
	var ci_attacks := _ci_melee_attacks(fighter, opponent, weapon, state)
	if ci_attacks != int(weapon["attacks"]):
		var attack_delta := ci_attacks - int(weapon["attacks"])
		weapon = weapon.duplicate(true)
		weapon["attacks"] = ci_attacks
		tags.append("炽誓绝谕：攻击 %+d" % attack_delta)
	if rules.get("psychic", false) and CI.witch_suppressed(state, fighter):
		rules.clear()
		n_dmg = mini(3, n_dmg)
		c_dmg = mini(4, c_dmg)
		tags.append("猎巫武器：压制灵能近战武器")

	var pool := {
		"weapon": weapon, "rules": rules, "rolls": [], "dice_raw": [],
		"effective_hit": effective_hit, "lethal_thresh": int(rules.get("lethal", 6)), "normal_dmg": n_dmg, "crit_dmg": c_dmg,
		"crits": 0, "normals": 0, "dueller": dueller, "resolute": resolute, "shock_assault": shock_assault, "kas_cadia": kas_cadia, "tags": tags,
		"hoa_wounded": hoa_wounded, "hoa_darkness": hoa_darkness, "hoa_darkness_selected": false,
		"hoa_omen": _hoa_omen(fighter, side_state, opp_side),
		"opening_parry": str(weapon.get("id", "")).begins_with("dw_blade_") or fighter.get("op_id") == "ci_mortisanctus",
	}
	if not interactive:
		_roll_melee_fighter(pool, opp_side, rng)
		_auto_melee_pool_rerolls(pool, rng)
		_retain_melee_fighter(pool, side_state)
	return pool


static func _roll_melee_fighter(pool: Dictionary, opp_side: Dictionary, rng: RandomNumberGenerator) -> void:
	pool["rolls"] = _roll_pool(pool["weapon"]["attacks"], rng)
	_hoa_apply_omen(pool["rolls"], pool.get("hoa_omen", ""), rng)
	var dice: Array = pool["rolls"].map(func(d): return int(d["val"]))
	var rules: Dictionary = pool["rules"]
	var effective_hit: int = pool["effective_hit"]
	var lethal_req: int = pool["lethal_thresh"]
	# 偏移肩盾 (once per TP, 2026 errata: after opponent rolls attack dice, before rerolls):
	# Only consume when the rolled dice actually threaten a <6 critical (Lethal / Severe / Rending)!
	var crit_below_6: bool = lethal_req < 6 or bool(rules.get("severe", false)) or bool(rules.get("rending", false))
	if crit_below_6 and has_equipment(opp_side, "pauldronshields") and not bool(opp_side.get("shields_used_tp", false)):
		var has_six := false
		var has_lt6_hit := false
		var has_lt6_lethal := false
		for dv_s in dice:
			if dv_s == 6:
				has_six = true
			elif dv_s >= effective_hit and dv_s < 6:
				has_lt6_hit = true
				if dv_s >= lethal_req:
					has_lt6_lethal = true
		var has_severe_threat := bool(rules.get("severe", false)) and not has_six and has_lt6_hit
		var has_rending_threat := bool(rules.get("rending", false)) and (has_six or has_lt6_lethal) and has_lt6_hit
		if has_lt6_lethal or has_severe_threat or has_rending_threat:
			opp_side["shields_used_tp"] = true
			lethal_req = 6
			rules["severe"] = false
			rules["rending"] = false
			pool["tags"].append("偏移肩盾: 仅 6 为关键成功")
	pool["lethal_thresh"] = lethal_req


static func best_free_reroll(dice: Array, hit: int, mode: String) -> Array:
	var failing: Array = []
	var by_face := {}
	for i in range(dice.size()):
		var d: Dictionary = dice[i]
		if d.get("rerolled", false) or d.get("locked", false) or int(d["val"]) >= hit:
			continue
		failing.append(i)
		var face: int = d["val"]
		if not by_face.has(face):
			by_face[face] = []
		by_face[face].append(i)
	if mode in ["ceaseless", "ci_hatred_face"]:
		var best: Array = []
		for indices: Array in by_face.values():
			if indices.size() > best.size():
				best = indices
		return best
	if mode in ["balanced", "ammo", "cp", "ci_wrath"]:
		return failing.slice(0, 1)
	return failing


static func _auto_melee_pool_rerolls(pool: Dictionary, rng: RandomNumberGenerator) -> void:
	for mode in ["relentless", "ceaseless", "balanced"]:
		if pool["rules"].get(mode, false):
			for i: int in best_free_reroll(pool["rolls"], pool["effective_hit"], mode):
				pool["rolls"][i]["val"] = _roll_d6(rng)
				pool["rolls"][i]["rerolled"] = true


static func _retain_melee_fighter(pool: Dictionary, side_state: Dictionary) -> void:
	var effective_hit: int = pool["effective_hit"]
	var lethal_req: int = pool["lethal_thresh"]
	var rules: Dictionary = pool["rules"]
	var crits: Array[Dictionary] = []
	var rolled_norms: Array[Dictionary] = []
	var retained_from_fail: Array[Dictionary] = []
	var fails: Array[Dictionary] = []
	for die: Dictionary in pool["rolls"]:
		var v: int = die["val"]
		if die.get("kas_relic_normal", false):
			retained_from_fail.append(die)
		elif die.get("locked", false):
			continue
		elif v == 1:
			fails.append(die)
		elif v == 6 or (v >= effective_hit and v >= lethal_req):
			# Rulebook p.93 & v11.5 §2.1: Lethal X+ only upgrades a successful hit (natural 6 always crits).
			crits.append(die)
		elif v >= effective_hit:
			rolled_norms.append(die)
		else:
			fails.append(die)

	# Purity Seals check (retained normal from failure cannot be upgraded by Rending per v1.5 FAQ)
	if has_equipment(side_state, "purityseals") and not bool(side_state.get("purity_used_tp", false)) and fails.size() >= 2:
		retained_from_fail.append(fails.pop_front())
		fails.pop_front()
		side_state["purity_used_tp"] = true
		pool["tags"].append("纯洁印章保底+1普")

	var severe := bool(rules.get("severe", false)) and crits.is_empty() and not (rolled_norms.is_empty() and retained_from_fail.is_empty())
	if severe:
		crits.append(retained_from_fail.pop_back() if rolled_norms.is_empty() else rolled_norms.pop_back())
	if pool.get("hoa_darkness_selected", false) and not (rolled_norms.is_empty() and retained_from_fail.is_empty()):
		crits.append(retained_from_fail.pop_back() if rolled_norms.is_empty() else rolled_norms.pop_back())
	if not severe:
		# Punishing (重击): if >=1 crit and >=1 fail, convert 1 fail -> retained_from_fail (isolated from Rending!)
		if bool(rules.get("punishing", false)) and not crits.is_empty() and not fails.is_empty():
			retained_from_fail.append(fails.pop_front())
		if bool(rules.get("rending", false)) and not crits.is_empty() and not rolled_norms.is_empty():
			crits.append(rolled_norms.pop_back())
	pool["dice_raw"] = pool["rolls"].map(func(d): return int(d["val"]))
	pool["retained_crits"] = crits
	pool["retained_normals"] = rolled_norms + retained_from_fail
	pool["crits"] = crits.size()
	pool["normals"] = pool["retained_normals"].size()


static func remaining_melee_dice(pool: Dictionary) -> Array[Dictionary]:
	var dice: Array[Dictionary] = []
	for kind: String in ["crits", "normals"]:
		var retained: Array = pool.get("retained_" + kind, [])
		for die: Dictionary in retained.slice(0, int(pool[kind])):
			var entry := die.duplicate()
			entry["kind"] = "crit" if kind == "crits" else "norm"
			dice.append(entry)
	return dice


static func execute_melee_step(
	session: Dictionary,
	action_type: String, # "strike_crit" | "strike_norm" | "parry_crit" | "parry_norm"
	state: Dictionary,
	rng: RandomNumberGenerator,
	prefer_normal: bool = false,
	shield_double: bool = true,
	second_prefer_normal: int = -1
) -> Dictionary:
	if str(session["step"]) != "duel":
		return {"ok": false, "msg": "近战已结束"}

	var is_att := str(session["turn"]) == "attacker"
	var actor := _find_op(state, str(session["attacker_uid"] if is_att else session["defender_uid"]))
	var target := _find_op(state, str(session["defender_uid"] if is_att else session["attacker_uid"]))
	var my_pool: Dictionary = session["att"] if is_att else session["def"]
	var opp_pool: Dictionary = session["def"] if is_att else session["att"]
	var target_side: Dictionary = state["sides"][target["side"]]
	var opening: Array = session.get("opening_parries", [])
	var extra_strike: bool = session.get("dw_bonus_strike", false)
	if action_type == "skip_ability":
		if not opening.is_empty():
			_advance_opening_parry(session, opening, state)
		elif extra_strike:
			session["dw_bonus_strike"] = false
			_advance_melee_turn(session, state)
		else:
			return {"ok": false, "msg": "当前没有可跳过的能力"}
		return {"ok": true, "msg": "已跳过", "removed": 0}
	if (not opening.is_empty() and not action_type.begins_with("parry_")) or (extra_strike and not action_type.begins_with("strike_")):
		return {"ok": false, "msg": "当前专属能力只允许指定的结算动作"}
	if is_att and not session.has("_observed_attack_block") and int(opp_pool["crits"])+int(opp_pool["normals"]) > 0:
		session["_observed_attack_block"] = action_type.begins_with("parry_")
	var first_strike: bool = action_type.begins_with("strike_") and not session["att_first_strike_done" if is_att else "def_first_strike_done"]

	if my_pool["crits"] + my_pool["normals"] <= 0:
		if not opening.is_empty():
			_advance_opening_parry(session, opening, state)
		else:
			_advance_melee_turn(session, state)
		return {"ok": true, "msg": "无可用成功骰，跳过", "removed": 0}

	var opp_brutal := bool(opp_pool["rules"].get("brutal", false))
	var removed := 0
	if action_type.begins_with("strike_"):
		var critical := action_type == "strike_crit"
		var key := "crits" if critical else "normals"
		var damage := int(my_pool["crit_dmg"] if critical else my_pool["normal_dmg"])
		if not critical and int(my_pool[key]) > 0 and _legion_halo_offer(session,state,target,damage,action_type):
			return {"ok":true,"msg":"等待钢铁光环","removed":0,"deferred":true}
		if int(my_pool[key]) > 0 and _ci_relic_offer(session, state, target, damage, {"action": action_type}):
			return {"ok": true, "msg": "等待圣徒遗物", "removed": 0, "deferred": true}

	if action_type == "strike_crit":
		if int(my_pool["crits"]) <= 0:
			return {"ok": false, "msg": "没有可用的暴击骰"}
		my_pool["crits"] = int(my_pool["crits"]) - 1
		var dmg := int(my_pool["crit_dmg"])
		if first_strike and my_pool.get("kas_cadia", false):
			dmg += 1
		if is_att and bool(my_pool["shock_assault"]) and not bool(session["att_first_strike_done"]):
			dmg = mini(7, dmg + 1)
		if is_att:
			session["att_first_strike_done"] = true
		else:
			session["def_first_strike_done"] = true

		# Shock (震荡): First crit strike in combat also discards 1 opponent normal (or crit if none)!
		var shock_key := "att_shock_done" if is_att else "def_shock_done"
		if bool(my_pool["rules"].get("shock", false)) and not bool(session[shock_key]) and not bool(opp_pool["resolute"]):
			session[shock_key] = true
			if int(opp_pool["normals"]) > 0:
				opp_pool["normals"] = int(opp_pool["normals"]) - 1
				_log_event(session, "震荡", "⚡ 【震荡】生效：震碎了【%s】的 1 枚普通成功骰！" % str(target["name"]), "", [], "block")
			elif int(opp_pool["crits"]) > 0:
				opp_pool["crits"] = int(opp_pool["crits"]) - 1
				_log_event(session, "震荡", "⚡ 【震荡】生效：震碎了【%s】的 1 枚暴击骰！" % str(target["name"]), "", [], "block")

		var dealt := _apply_damage_instance(target, dmg, true, target_side, state, session, rng, false, false, int(my_pool["crit_dmg"]))
		var flay_uids: Array = session.get("hoa_flay_uids", [])
		if my_pool["rules"].get("flay", false) and not flay_uids.has(actor["uid"]):
			flay_uids.append(actor["uid"])
			session["hoa_flay_uids"] = flay_uids
			session["hoa_flay_hit"] = true
		_log_event(session, "出击", "🗡️ 【%s】暴击出击！对【%s】造成 %d 点伤害！" % [str(actor["name"]), str(target["name"]), dealt], "", [], "damage")
		_apply_melee_post_hit_effects(actor, target, my_pool, opp_pool, dealt, true, state, session)

	elif action_type == "strike_norm":
		if int(my_pool["normals"]) <= 0:
			return {"ok": false, "msg": "没有可用的普通成功骰"}
		my_pool["normals"] = int(my_pool["normals"]) - 1
		var dmg_n := int(my_pool["normal_dmg"])
		if first_strike and my_pool.get("kas_cadia", false):
			dmg_n += 1
		if is_att and bool(my_pool["shock_assault"]) and not bool(session["att_first_strike_done"]):
			dmg_n = mini(7, dmg_n + 1)
		if is_att:
			session["att_first_strike_done"] = true
		else:
			session["def_first_strike_done"] = true

		var dealt_n := 0
		if _legion_block(session,target):
			dealt_n = 0
		elif str(target["op_id"]) == "aod_captain" and not bool(target.get("iron_halo_used", false)):
			target["iron_halo_used"] = true
			_log_event(session, "钢铁光环", "✨ 钢铁光环触发！星际战士连长免疫了本次普通近战伤害！", "", [], "block")
		else:
			dealt_n = _apply_damage_instance(target, dmg_n, true, target_side, state, session, rng, true, false, int(my_pool["normal_dmg"]))
			_log_event(session, "出击", "⚔️ 【%s】普通出击！对【%s】造成 %d 点伤害！" % [str(actor["name"]), str(target["name"]), dealt_n], "", [], "damage")
		_apply_melee_post_hit_effects(actor, target, my_pool, opp_pool, dealt_n, false, state, session)

	elif action_type == "parry_crit":
		if int(my_pool["crits"]) <= 0:
			return {"ok": false, "msg": "没有可用的暴击骰"}
		my_pool["crits"] = int(my_pool["crits"]) - 1
		if int(opp_pool["crits"]) + int(opp_pool["normals"]) <= 0:
			removed = 0
			_log_event(session, "格挡", "🛡️ 【%s】以暴击进行空格挡（对手无剩余成功骰）！" % str(actor["name"]), "", [], "block")
		elif prefer_normal and int(opp_pool["normals"]) > 0:
			opp_pool["normals"] = int(opp_pool["normals"]) - 1
			removed = 1
			_log_event(session, "格挡", "🛡️ 【%s】以暴击格挡了对手的 1 枚普通成功骰！" % str(actor["name"]), "", [], "block")
		elif int(opp_pool["crits"]) > 0:
			opp_pool["crits"] = int(opp_pool["crits"]) - 1
			removed = 1
			_log_event(session, "格挡", "🛡️ 【%s】以暴击格挡了对手的 1 枚暴击骰！" % str(actor["name"]), "", [], "block")
		else:
			opp_pool["normals"] = int(opp_pool["normals"]) - 1
			removed = 1
			_log_event(session, "格挡", "🛡️ 【%s】以暴击格挡了对手的 1 枚普通成功骰！" % str(actor["name"]), "", [], "block")

	elif action_type == "parry_norm":
		if int(my_pool["normals"]) <= 0:
			return {"ok": false, "msg": "没有可用的普通成功骰"}
		if opp_brutal:
			return {"ok": false, "msg": "对手武器带有【残暴】，不能用普通成功进行格挡！"}
		var can_parry_crit := bool(my_pool["dueller"]) and int(opp_pool["crits"]) > 0
		my_pool["normals"] = int(my_pool["normals"]) - 1
		if prefer_normal and int(opp_pool["normals"]) > 0:
			opp_pool["normals"] = int(opp_pool["normals"]) - 1
			removed = 1
			_log_event(session, "格挡", "🛡️ 【%s】格挡了对手的 1 枚普通成功骰！" % str(actor["name"]), "", [], "block")
		elif can_parry_crit:
			opp_pool["crits"] = int(opp_pool["crits"]) - 1
			removed = 1
			_log_event(session, "决斗家", "🤺 【决斗家】绝技！【%s】用普通成功格挡了对手的暴击骰！" % str(actor["name"]), "", [], "block")
		elif int(opp_pool["normals"]) > 0:
			opp_pool["normals"] = int(opp_pool["normals"]) - 1
			removed = 1
			_log_event(session, "格挡", "🛡️ 【%s】格挡了对手的 1 枚普通成功骰！" % str(actor["name"]), "", [], "block")
		else:
			removed = 0
			_log_event(session, "格挡", "🛡️ 【%s】进行空格挡（未抵消对手成功骰）！" % str(actor["name"]), "", [], "block")
	else:
		return {"ok": false, "msg": "未知近战动作"}

	var lash: bool = my_pool["rules"].get("lash", false)
	if removed > 0 and (lash or (shield_double and my_pool["rules"].get("shield", false))):
		var blocks_crit: bool = action_type == "parry_crit" or bool(my_pool["dueller"])
		var second_normal := prefer_normal if second_prefer_normal < 0 else second_prefer_normal == 1
		var next_kind := "crits" if blocks_crit and int(opp_pool["crits"]) > 0 and (not second_normal or int(opp_pool["normals"]) == 0) else "normals"
		if int(opp_pool[next_kind]) > 0:
			opp_pool[next_kind] = int(opp_pool[next_kind]) - 1
			removed += 1
			_log_event(session, "挥打" if lash else "护盾", "额外格挡一枚成功骰。", "", [], "block")
	if action_type.begins_with("strike_"):
		if session.get("ci_glory_strike", false):
			session.erase("ci_glory_strike")
			(state.get("ci_delayed_martyrs", []) as Array).erase(actor["uid"])
			_advance_melee_turn(session, state)
			return {"ok": true, "msg": "已执行", "removed": 0}
		var data := {"attacking": is_att, "actor_uid": actor["uid"], "target_uid": target["uid"]}
		if _ci_start_faith(session, state, rng, data, action_type == "strike_crit"):
			return {"ok": true, "msg": "已执行", "removed": 0}
		if _ci_offer_glory(session, state, rng, data):
			return {"ok": true, "msg": "已执行", "removed": 0}
	if not opening.is_empty():
		_advance_opening_parry(session, opening, state)
	else:
		session["dw_bonus_strike"] = false
		_advance_melee_turn(session, state)
		if is_att and first_strike and not extra_strike and session["step"] == "duel" and state.get("active_op_uid") == actor["uid"] and actor.get("op_id") == "dw_headhunter" and actor.get("dw_headtaker_unseen", []).has(target["uid"]) and int(my_pool["crits"]) + int(my_pool["normals"]) > 0:
			session["turn"] = "attacker" if is_att else "defender"
			session["dw_bonus_strike"] = true
			_log_event(session, "隐秘夺首者", "可立即额外出击一次。", "", [], "info")
	return {"ok": true, "msg": "已执行", "removed": removed}


static func _ci_start_faith(session: Dictionary, state: Dictionary, rng: RandomNumberGenerator, data: Dictionary, critical: bool) -> bool:
	if not (critical and data["attacking"]):
		return false
	var actor := _find_op(state, data["actor_uid"])
	if not _ci_can_pay_ploy(session, state, actor, "ci_faith_and_fury"):
		return false
	var targets: Array[String] = []
	for op: Dictionary in state["operatives"]:
		if (op["uid"] != data["target_uid"] and op["side"] != actor["side"] and CI.on_board(op)
				and CI.distance(state, actor, op) <= 2.0001 and CI.visible(state, actor, op)):
			targets.append(op["uid"])
	if targets.is_empty():
		return false
	if _ci_human_choice(session, state, actor["side"]):
		data["targets"] = targets
		_ci_set_offer(session, "ci_faith_and_fury", actor, data)
		return true
	_ci_pay_ploy(session, state, actor, "ci_faith_and_fury", actor["side"])
	for uid in targets:
		_ci_faith_damage(session, state, _find_op(state, uid), rng)
	return false


static func _ci_faith_damage(session: Dictionary, state: Dictionary, target: Dictionary, rng: RandomNumberGenerator) -> void:
	var dealt := _apply_damage_instance(target, Dice.one(rng,3,"信仰与怒火",target,"造成 D3 点伤害。","B" if target["side"] == "A" else "A"), false, state["sides"][target["side"]], state, session, rng)
	_log_event(session, "信仰与怒火", "对 %s 造成 %d 点伤害。" % [target["name"], dealt], "", [], "damage")


static func _ci_end_melee_strike(session: Dictionary, state: Dictionary, rng: RandomNumberGenerator, data: Dictionary) -> void:
	session["step"] = "duel"
	if not _ci_offer_glory(session, state, rng, data):
		_advance_melee_turn(session, state)


static func _ci_offer_glory(session: Dictionary, state: Dictionary, rng: RandomNumberGenerator, data: Dictionary) -> bool:
	var martyr := _find_op(state, data["target_uid"])
	if not martyr.get("incapacitated", false) or not _ci_can_pay_ploy(session, state, martyr, "ci_martyrs_glory"):
		return false
	var pool: Dictionary = session["def" if data["attacking"] else "att"]
	if int(pool["crits"]) + int(pool["normals"]) <= 0:
		return false
	var foe := _find_op(state, data["actor_uid"])
	var strike := "strike_crit" if int(pool["crits"]) > 0 else "strike_norm"
	if not _ci_human_choice(session, state, martyr["side"]):
		var damage := int(pool["crit_dmg"] if strike == "strike_crit" else pool["normal_dmg"])
		if int(foe["wounds_cur"]) > damage:
			return false
	if not state.has("ci_delayed_martyrs"):
		state["ci_delayed_martyrs"] = []
	state["ci_delayed_martyrs"].append(martyr["uid"])
	_ci_set_offer(session, "ci_martyrs_glory", martyr, data)
	if not _ci_human_choice(session, state, martyr["side"]):
		resolve_ci_decision(session, strike, state, rng)
	return true


static func _advance_opening_parry(session: Dictionary, opening: Array, state: Dictionary) -> void:
	opening.pop_front()
	if opening.is_empty():
		_start_melee_exchange(session, state)
	else:
		session["turn"] = opening[0]


static func _start_melee_exchange(session: Dictionary, state: Dictionary) -> void:
	if int(session["att"]["crits"]) + int(session["att"]["normals"]) > 0:
		session["turn"] = "attacker"
	else:
		_advance_melee_turn(session, state)


static func _apply_melee_post_hit_effects(
	actor: Dictionary,
	target: Dictionary,
	my_pool: Dictionary,
	_opp_pool: Dictionary,
	dealt: int,
	_is_crit: bool,
	_state: Dictionary,
	session: Dictionary
) -> void:
	if (target["incapacitated"] and actor.get("op_id") == "ci_mortisanctus"
			and actor.get("ci_oath_accepted", false) and actor.get("ci_oath_target") == target["uid"]):
		actor["ci_oath_victory"] = true
	if target["incapacitated"] and session.get("ci_glory_strike", false):
		actor["ci_inspired"] = true
	if dealt > 0 and bool(my_pool["rules"].get("poison", false)) and str(target["team_id"]) != "CHAOS-PM":
		if not bool(target.get("poisoned", false)):
			target["poisoned"] = true
			_log_event(session, "毒素", "☣️ 【%s】感染纳垢毒素！" % str(target["name"]), "", [], "status")


static func _advance_melee_turn(session: Dictionary, state: Dictionary) -> void:
	var att := _find_op(state, str(session["attacker_uid"]))
	var def := _find_op(state, str(session["defender_uid"]))
	if att.is_empty() or def.is_empty() or bool(att["incapacitated"]) or bool(def["incapacitated"]):
		if not att.is_empty() and bool(att["incapacitated"]):
			_log_event(session, "击杀", "💀 【%s】在近战中倒下！" % str(att["name"]), "", [], "damage")
		if not def.is_empty() and bool(def["incapacitated"]):
			_log_event(session, "击杀", "💀 【%s】被近战斩杀！" % str(def["name"]), "", [], "damage")
		session["step"] = "resolved"
		return

	var att_left := int(session["att"]["crits"]) + int(session["att"]["normals"])
	var def_left := int(session["def"]["crits"]) + int(session["def"]["normals"])
	if att_left <= 0 and def_left <= 0:
		_log_event(session, "结算", "⚔️ 双方攻击骰全部结算完毕，近战结束。", "", [], "info")
		session["step"] = "resolved"
		return

	if str(session["turn"]) == "attacker":
		session["turn"] = "defender" if def_left > 0 else "attacker"
	else:
		session["turn"] = "attacker" if att_left > 0 else "defender"


static func choose_ai_melee_action(session: Dictionary, state: Dictionary) -> String:
	# Both sides commit to one policy for this exchange. No live dice are
	# rolled while comparing lines, and a human retains control of their dice.
	var modes: Array = session.get("_ai_melee_modes",[])
	if modes.is_empty():
		modes = _duel_modes(session,state)
		if session.has("step"):
			session["_ai_melee_modes"] = modes
	var index := int(session["turn"] == "defender")
	return _policy_step(session,modes[index])


static func _policy_step(session: Dictionary, block: bool) -> String:
	var attacking: bool = session["turn"] == "attacker"
	var own: Dictionary = session["att" if attacking else "def"]
	var foe: Dictionary = session["def" if attacking else "att"]
	var opening: bool = not session.get("opening_parries",[]).is_empty()
	var bonus: bool = session.get("dw_bonus_strike",false)
	if block and not bonus:
		var ordinary: bool = own["normals"] > 0 and not foe["rules"].get("brutal",false)
		if foe["crits"] > 0:
			if ordinary and own.get("dueller",false):
				return "parry_norm"
			if own["crits"] > 0:
				return "parry_crit"
		if foe["normals"] > 0:
			if ordinary:
				return "parry_norm"
			if own["crits"] > 0:
				return "parry_crit"
	if opening or (bonus and own["crits"]+own["normals"] == 0):
		return "skip_ability"
	# No effective block remains, so surplus dice become strikes.
	return "strike_crit" if own["crits"] > 0 else "strike_norm"


static func _duel_modes(session: Dictionary, state: Dictionary) -> Array:
	var attacker := _find_op(state,session["attacker_uid"])
	var defender := _find_op(state,session["defender_uid"])
	var choices := []
	for block in [false,true]:
		var strike := _duel_line(session,state,attacker,defender,[block,false])
		var parry := _duel_line(session,state,attacker,defender,[block,true])
		# Second player: kill, otherwise survive by blocking, otherwise trade.
		var defend := false
		if strike.x > 0:
			defend = parry.x <= 0 or parry.y > 0
		elif parry.x <= 0:
			defend = parry.y > strike.y
		choices.append({"modes":[block,defend],"hp":parry if defend else strike})
	# Once a human opponent has acted, respond to the observed policy.
	if session["turn"] == "defender" and session.has("_observed_attack_block"):
		return choices[int(session["_observed_attack_block"])]["modes"]
	# First player compares both lines against the defender's response.
	var hit: Vector2i = choices[0]["hp"]
	var guard: Vector2i = choices[1]["hp"]
	if (hit.y <= 0) != (guard.y <= 0):
		return choices[int(guard.y <= 0)]["modes"]
	if hit.x != guard.x:
		return choices[int(guard.x > hit.x)]["modes"]
	return choices[int(guard.y < hit.y)]["modes"]


static func _duel_line(source: Dictionary, state: Dictionary, attacker: Dictionary, defender: Dictionary, modes: Array) -> Vector2i:
	var duel := source.duplicate()
	duel["att"] = source["att"].duplicate()
	duel["def"] = source["def"].duplicate()
	var opening: Array = source.get("opening_parries",[]).duplicate()
	duel["opening_parries"] = opening
	var pools := [duel["att"],duel["def"]]
	var units := [attacker,defender]
	var hp := Vector2i(attacker["wounds_cur"],defender["wounds_cur"])
	var struck := [source.get("att_first_strike_done",false),source.get("def_first_strike_done",false)]
	var shocked := [source.get("att_shock_done",false),source.get("def_shock_done",false)]
	var halo := [attacker.get("iron_halo_used",false),defender.get("iron_halo_used",false)]
	var calm: Array = source.get("kas_calm_targets",[]).duplicate()
	var turn := int(source["turn"] == "defender")
	var left := Vector2i(pools[0]["crits"]+pools[0]["normals"],pools[1]["crits"]+pools[1]["normals"])
	for step in range(left.x+left.y+opening.size()+1):
		if hp.x <= 0 or hp.y <= 0 or left.x+left.y <= 0:
			break
		var other := 1-turn
		var own: Dictionary = pools[turn]
		var foe: Dictionary = pools[other]
		var target: Dictionary = units[other]
		duel["turn"] = "attacker" if turn == 0 else "defender"
		var move := _policy_step(duel,modes[turn])
		var bonus: bool = duel.get("dw_bonus_strike",false)
		duel["dw_bonus_strike"] = false
		if move != "skip_ability" and left[turn] > 0:
			var crit := move.ends_with("_crit")
			own["crits" if crit else "normals"] -= 1
			left[turn] -= 1
			if move.begins_with("parry"):
				for i in (2 if own["rules"].get("shield",false) or own["rules"].get("lash",false) else 1):
					var blocks: bool = crit or own.get("dueller",false)
					var key := "crits" if blocks and foe["crits"] > 0 else "normals"
					if foe[key] > 0:
						foe[key] -= 1
						left[other] -= 1
			else:
				var base := int(own["crit_dmg" if crit else "normal_dmg"])
				var damage := base
				if not struck[turn]:
					damage += int(own.get("kas_cadia",false))
					if turn == 0 and own.get("shock_assault",false):
						damage = mini(7,damage+1)
					if turn == 0 and not bonus and attacker.get("op_id") == "dw_headhunter" and state.get("active_op_uid") == attacker["uid"] and attacker.get("dw_headtaker_unseen",[]).has(target["uid"]) and left[turn] > 0:
						duel["dw_bonus_strike"] = true
				struck[turn] = true
				if crit and own["rules"].get("shock",false) and not shocked[turn] and not foe.get("resolute",false) and left[other] > 0:
					foe["normals" if foe["normals"] > 0 else "crits"] -= 1
					left[other] -= 1
					shocked[turn] = true
				if not crit and has_iron_halo(target) and not halo[other]:
					damage = 0
					halo[other] = true
				elif state.has("sides"):
					var side: Dictionary = state["sides"][target["side"]]
					damage = _deathwatch_damage(target,damage,not crit,side,state,source)
					damage -= int(ci_resilience_applies(target,state,base))
					if damage >= 3 and target.get("auto_resilient_active",false):
						damage -= 1
					if not crit and damage >= 3 and not calm.has(target["uid"]) and has_kas_skill(side,target,"calm"):
						damage -= 1
						calm.append(target["uid"])
					damage = _hoa_flayer_damage(target,damage)
				hp[other] = maxi(0,hp[other]-damage)
		if not opening.is_empty():
			opening.pop_front()
			turn = int(opening[0] == "defender") if not opening.is_empty() else int(left.x == 0)
		elif not duel["dw_bonus_strike"] and left[other] > 0:
			turn = other
	return hp


static func _find_op(state: Dictionary, uid: String) -> Dictionary:
	for op in state["operatives"]:
		if str(op["uid"]) == uid:
			return op
	return {}
