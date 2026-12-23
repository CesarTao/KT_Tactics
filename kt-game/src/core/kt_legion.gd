extends RefCounted

const Dice := preload("res://src/core/kt_rule_dice.gd")
const TEAM := "IMP-LD"
const SERGEANTS := ["ld_sword", "ld_chain"]
const BOLTS := ["ld_pistol", "ld_bolt"]


static func level(op: Dictionary, state: Dictionary) -> int:
	var tp := int(state["tp"])
	var boost: bool = op["op_id"] in SERGEANTS or op.get("ld_banner_tp") == tp or op.get("ld_fire", false)
	return mini(4, tp + int(boost))


static func refresh(op: Dictionary, state: Dictionary) -> void:
	op["apl_base"] = 3 if level(op, state) >= 2 else 2


static func ready(engine, sid: String) -> void:
	var state: Dictionary = engine.state
	var side: Dictionary = state["sides"][sid]
	side["ld_markers"] = []
	side["ld_arrivals"] = 0
	side["ld_malice"] = 0
	for op in state["operatives"]:
		if op["side"] == sid:
			refresh(op, state)
	if side["equipment"].has("ld_tarot") and not side.has("ld_tarot_spent"):
		var dice := Dice.pool(engine.rng, 3, 6, "帝国塔罗占卜师", side, "就绪步骤 · 两枚相同获得 1 CP，三枚相同获得 2 CP 并停用本装备。", "", sid)
		var gain := 3
		for n in 6:
			gain -= int(dice.has(n + 1))
		side["cp"] += gain
		if gain == 2:
			side["ld_tarot_spent"] = true
		Dice.result(engine.rng, "获得 2 CP · 本场不再使用" if gain == 2 else ("获得 1 CP" if gain == 1 else "未获得 CP"))
		engine.add_log("帝国塔罗占卜师 %s · +%d CP" % [dice, gain])


static func reserves(engine, sid: String) -> Array:
	var side: Dictionary = engine.state["sides"][sid]
	if side["team_id"] != TEAM or side.get("ld_arrivals", 0) >= 2:
		return []
	var options := []
	for op in engine.state["operatives"]:
		if op["side"] == sid and not op["incapacitated"] and op["ready"]:
			if op["deployed"]:
				return []
			options.append(op)
	return options


static func zone(state: Dictionary, sid: String, extended := true) -> Rect2:
	var map: Dictionary = state["map"]
	var dz: Rect2 = map["drop_zone_a" if sid == "A" else "drop_zone_b"]
	if not extended:
		return dz
	var distance := 2.0 * int(state["tp"])
	var extension := Vector2.DOWN if dz.size.x >= dz.size.y else Vector2.RIGHT
	var expanded := Rect2(dz.position - extension * distance, dz.size + extension * distance * 2)
	return expanded.intersection(Rect2(0, 0, map["width"], map["height"]))


static func marker_check(engine, sid: String, pos: Vector2) -> Dictionary:
	var valid: bool = zone(engine.state, sid).grow(-engine.MINE_RADIUS).has_point(pos)
	return {"ok":valid, "reason":"" if valid else "标识须完全位于具现范围内"}


static func place(engine, sid: String, pos: Vector2) -> Dictionary:
	var state: Dictionary = engine.state
	var side: Dictionary = state["sides"][sid]
	if not engine._is_strategy_turn(sid) or engine.needs_primary_op(sid) or side["team_id"] != TEAM or state["tp"] > 3 or side["ld_markers"].size() >= 2:
		return {"ok": false, "msg": "本转折点不能再放置具现标识"}
	if not marker_check(engine,sid,pos).ok:
		return {"ok": false, "msg": "标识须完全位于具现范围内"}
	if side["ld_markers"].is_empty():
		engine.push_undo()
	side["ld_markers"].append(pos)
	if side["ld_markers"].size() == 2:
		state["consecutive_strategy_passes"] = 0
		state["turn_side"] = "B" if sid == "A" else "A"
		engine.add_log("%s 方 · 应援而至，放置两枚具现标识" % sid)
	return {"ok": true}


static func landing(engine, op: Dictionary, pos: Vector2) -> Dictionary:
	var sid: String = op["side"]
	var r: float = op["base_radius"]
	if not pos.is_finite() or not reserves(engine, sid).has(op):
		return {"ok": false, "reason": "请在场上特工全部行动后选择具现位置"}
	var stand := KTGeometry.is_valid_stand_pos(pos, r, op["uid"], engine.state)
	if not stand.ok:
		return stand
	var marker := -1
	if not zone(engine.state, sid, false).grow(-r).has_point(pos):
		var proxy := op.duplicate()
		proxy["pos"] = pos
		var markers: Array = engine.state["sides"][sid]["ld_markers"]
		for i in markers.size():
			if engine._op_reaches_marker(proxy, markers[i]):
				marker = i
				break
		if marker < 0:
			return {"ok": false, "reason": "降落区外须处于具现标识的控制范围内"}
	return {"ok": true, "marker": marker, "forced": marker >= 0 or not KTGeometry.is_in_enemy_control_range(op, pos, engine.state).is_empty()}


static func banner(engine, op: Dictionary, pos: Vector2) -> bool:
	if op["team_id"] != TEAM or level(op, engine.state) >= mini(4, engine.state["tp"] + 1):
		return false
	var proxy := op.duplicate()
	proxy["pos"] = pos
	for bearer in engine.state["operatives"]:
		if bearer["side"] == op["side"] and bearer["op_id"] == "ld_ancient" and bearer.get("ld_used") != engine.state["tp"]:
			if bearer == op or (engine._on_board(bearer) and engine._kas_distance(proxy, bearer) <= 6.0001 and engine._kas_visible(bearer, proxy)):
				return true
	return false


static func start(engine, op: Dictionary, pos: Vector2, check: Dictionary, choice: String, flag: bool) -> void:
	var side: Dictionary = engine.state["sides"][op["side"]]
	if flag:
		op["ld_banner_tp"] = engine.state["tp"]
		for bearer in engine.state["operatives"]:
			if bearer["side"] == op["side"] and bearer["op_id"] == "ld_ancient":
				bearer["ld_used"] = engine.state["tp"]
		engine.add_log("殁亡旌旗 · %s 本转折点业火等级 +1" % op["name"])
	if not op["deployed"]:
		op["deployed"] = true
		op["pos"] = pos
		op["ld_arrived"] = true
		op["ld_fire"] = choice == "fire"
		side["ld_arrivals"] += 1
		if check.marker >= 0:
			side["ld_markers"].remove_at(check.marker)
		if side["ld_arrivals"] >= 2:
			for other in engine.state["operatives"]:
				if other["side"] == op["side"] and not other["deployed"]:
					other["ready"] = false
		op["actions_taken"].append("dash" if choice == "dash" else "reposition")
		op["moved_reposition_or_charge"] = choice != "dash"
		engine.add_log("应援而至 · %s 具现，视为已%s" % [op["name"], "冲刺" if choice == "dash" else "转移"])
		engine.recalculate_objectives_and_kills()
	refresh(op, engine.state)


static func auto_arrive(engine, sid: String) -> bool:
	var pending := reserves(engine, sid)
	if pending.is_empty():
		return false
	var op: Dictionary = pending[0]
	var area := zone(engine.state, sid).grow(-float(op["base_radius"]))
	var points: Array = []
	for marker in engine.state["sides"][sid]["ld_markers"]:
		points.append(marker)
		for direction in [Vector2.LEFT,Vector2.RIGHT,Vector2.DOWN,Vector2.UP]:
			points.append(marker + direction * 1.4)
	for x in ceili(area.size.x * 2):
		for y in ceili(area.size.y * 2):
			points.append(area.position + Vector2(x,y) * 0.5)
	for p in points:
		if landing(engine, op, p).ok:
			return engine.activate_operative(op["uid"], "engage", false, p, "fire" if op["op_id"] == "ld_spectral" else "").ok
	return false


static func finish(engine, op: Dictionary) -> void:
	var count := int(op.get("ld_kills", 0))
	var failed := false
	if level(op, engine.state) == 4 and engine._on_board(op):
		if count > 0:
			var rolls := Dice.pool(engine.rng, count, 3, "焚身业火 · 消散测试", op, "本次击杀 %d 人，每人投一枚 D3。任一结果为 1 时消散，波及 2″ 内可见敌人。" % count)
			failed = rolls.has(1)
			Dice.result(engine.rng, "消散 · 结算范围伤害后自身残废" if failed else "通过 · 未消散")
			for roll in rolls:
				engine.add_log("消散测试 · %s 掷出 %d" % [op["name"], roll])
	var martyr: bool = not failed and op.get("ld_martyr", false) and op["order"] == "engage" and not engine.state["active_is_counteract"] and can_pay(engine,op,"ld_martyr")
	if martyr:
		pay(engine,op,"ld_martyr")
	if failed or martyr:
		for foe in engine.state["operatives"]:
			if foe["side"] != op["side"] and engine._on_board(foe) and engine._kas_distance(op, foe) <= 2.0001 and engine._kas_visible(op, foe):
				_burst_damage(engine, op, foe, failed)
		if failed:
			op["incapacitated"] = true
			op["wounds_cur"] = 0
			op["ready"] = false
			engine.add_log("%s 消散" % op["name"])
		else:
			_burst_damage(engine, op, op, false)
	for key in ["ld_arrived", "ld_fire", "ld_kills", "ld_form", "ld_martyr", "ld_wrath"]:
		op.erase(key)
	refresh(op, engine.state)


static func _burst_damage(engine, source: Dictionary, target: Dictionary, failed: bool) -> void:
	var title := "消散伤害" if failed else "永恒殉道者"
	var damage := Dice.one(engine.rng, 3, title, target, "对该特工单独结算 D3 点伤害。", source["side"])
	var before: int = target["wounds_cur"]
	engine._hoa_effect_damage(target, damage, source["uid"])
	var effect := "%s 失去 %d 点耐伤" % [target["name"], before - target["wounds_cur"]]
	Dice.result(engine.rng, effect)
	engine.add_log("%s · %s" % [title,effect])


static func can_pay(engine, op: Dictionary, id: String) -> bool:
	if op.get("team_id") != TEAM or not engine._on_board(op):
		return false
	var side: Dictionary = engine.state["sides"][op["side"]]
	return not side["used_ploys_tp"].has(id) and side["cp"] >= engine.hoa_ploy_cost(op["side"], id)


static func pay(engine, op: Dictionary, id: String) -> void:
	var side: Dictionary = engine.state["sides"][op["side"]]
	side["cp"] -= engine.hoa_ploy_cost(op["side"], id)
	engine.hoa_commit_ploy_payment(op["side"], id, 1)
	side["used_ploys_tp"].append(id)


static func can_shells(state: Dictionary, op: Dictionary, weapon: Dictionary) -> bool:
	var side: Dictionary = state["sides"][op["side"]]
	return weapon["id"] in BOLTS and side["equipment"].has("ld_shells") and side.get("ld_shells_tp") != state["tp"]


static func ghost(engine, enemy: Dictionary) -> Dictionary:
	for op in KTGeometry.is_in_enemy_control_range(enemy, enemy["pos"], engine.state):
		if op.get("team_id") != TEAM:
			continue
		var side: Dictionary = engine.state["sides"][op["side"]]
		if side["equipment"].has("ld_ghost") and side.get("ld_ghost_tp") != engine.state["tp"]:
			return op
	return {}


static func ghost_damage(engine, source: Dictionary, enemy: Dictionary) -> void:
	if source.is_empty() or ghost(engine, enemy) != source:
		return
	engine.state["sides"][source["side"]]["ld_ghost_tp"] = engine.state["tp"]
	var damage := Dice.one(engine.rng, 3, "幽火", enemy, "冲锋结束 · 对冲锋者造成 D3 点伤害。",source["side"])
	engine._hoa_effect_damage(enemy, damage, source["uid"])
	engine.add_log("幽火 · %s 受到 %d 点伤害" % [enemy["name"], damage])
	engine.recalculate_objectives_and_kills()


static func fear_targets(engine, victim: Dictionary) -> Array:
	var targets := []
	for op in engine.state["operatives"]:
		if op["side"] == victim["side"] and engine._on_board(op) and engine._kas_distance(op, victim) <= 3.0001 and engine._kas_visible(victim, op):
			targets.append(op)
	return targets


static func casualty(engine, killer: Dictionary, victim: Dictionary) -> void:
	if killer.get("team_id") != TEAM or killer["side"] == victim["side"]:
		return
	var state: Dictionary = engine.state
	if state.get("active_op_uid") == killer["uid"]:
		killer["ld_kills"] = int(killer.get("ld_kills",0)) + 1
	if engine.is_ai_side(killer["side"]) or not can_pay(engine,killer,"ld_fear"):
		return
	var targets := fear_targets(engine,victim)
	if targets.is_empty():
		return
	if not state.has("ld_fear"):
		state["ld_fear"] = {"source":killer["uid"],"choices":[]}
	for target in targets:
		if not state["ld_fear"]["choices"].has(target["uid"]):
			state["ld_fear"]["choices"].append(target["uid"])


static func resolve_fear(engine, uid: String) -> void:
	var offer: Dictionary = engine.state.get("ld_fear",{})
	if offer.is_empty():
		return
	var source: Dictionary = engine.get_op(offer.source)
	var target: Dictionary = engine.get_op(uid)
	if uid in offer.choices and engine._on_board(target) and can_pay(engine,source,"ld_fear"):
		pay(engine,source,"ld_fear")
		target["apl_mod"] = maxi(-1,int(target["apl_mod"]) - 1)
		target["stun_skip_current_end"] = engine.state["active_op_uid"] == uid and not engine.state["active_is_counteract"]
		engine.add_log("惊惧突袭 · %s 至下次激活结束 APL -1" % target.name)
	engine.state.erase("ld_fear")
