extends RefCounted
## Celestian choices and timing. Pending choices live in the engine state for undo.

const Dice := preload("res://src/core/kt_rule_dice.gd")
const Rules := preload("res://src/core/kt_celestian_rules.gd")
const BLESSINGS := {"fervor": "热忱", "fury": "怒火", "heal": "复苏", "dash": "疾步 · 冲刺", "charge": "疾步 · 冲锋"}


static func options(engine: RefCounted, op: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not Rules.is_celestian(op) or not offer(engine).is_empty() or not engine.kasrkin_free_action().is_empty():
		return out
	var engaged: bool = not KTGeometry.is_in_enemy_control_range(op, op["pos"], engine.state).is_empty()
	var allowed: bool = int(op["ap_left"]) >= 1 and not engaged and not engine.state["active_is_counteract"]
	var tp: int = engine.state["tp"]
	if Rules.is_superior(op):
		out.append({"id": "ci_soul_mentor", "name": "灵魂导师", "cost": 1, "needs_target": true,
			"enabled": allowed and int(op.get("ci_mentor_tp", 0)) != tp,
			"desc": "令一名 6″ 内且可见的己方洁天使隐伏者进入圣勉状态，每个转折点一次。"})
	if op["op_id"] == "ci_censor":
		out.append({"id": "ci_null_rite", "name": "虚无仪式", "cost": 1,
			"enabled": allowed and int(op.get("ci_null_radius", 1)) < 5 and int(op.get("ci_rite_tp", 0)) != tp,
			"desc": "虚无力场半径增加 1″，最多 5″。每个转折点一次。"})
	if op["op_id"] == "ci_denuncia":
		out.append({"id": "ci_recount_deeds", "name": "传述她迹", "cost": 1, "needs_target": true,
			"enabled": allowed and not op["actions_taken"].has("ci_recount_deeds") and not targets(engine, op, "ci_recount_deeds").is_empty(),
			"desc": "移除一名可见且 6″ 内友军的圣勉，再为另一名合格友军选一项祷祝（疾步除外）。"})
	var side: Dictionary = engine.state["sides"][op["side"]]
	if not engine.state["active_is_counteract"] and not side["used_ploys_tp"].has("ci_pursuit"):
		var cost: int = engine.ci_firefight_cost(op["side"], op)
		out.append({"id": "ci_pursuit", "name": "穷追不舍", "cost": 0, "enabled": int(side["cp"]) >= cost,
			"desc": "%d CP。本次激活忽略移动修正，圣勉时移动 +1″。" % cost})
		if Rules.is_superior(op) and not op.get("ci_inspired", false) and int(op.get("ci_exemplar_tp", 0)) != tp:
			var reserved: bool = op.get("ci_charge_pursuit_reserved", false)
			out.append({"id": "ci_charge_pursuit", "name": "穷追不舍 · 冲锋时", "cost": 0,
				"enabled": reserved or engine.get_available_actions(op)["charge"]["enabled"],
				"desc": "取消预选。" if reserved else "预选在冲锋令长执进入圣勉后使用，消耗本转折点的免费交战计谋。"})
	return out


static func targets(engine: RefCounted, op: Dictionary, ability: String) -> Array[Dictionary]:
	if op.is_empty() or not Rules.is_celestian(op):
		return []
	var nearby := Rules.allies(engine.state, op, 6.0)
	if ability == "ci_recount_deeds":
		if nearby.size() < 2:
			return []
		nearby.assign(nearby.filter(func(ally): return ally.get("ci_inspired", false)))
	return nearby


static func use_action(engine: RefCounted, uid: String, ability: String, target_uid := "") -> Dictionary:
	var op: Dictionary = engine.get_op(uid)
	if op.is_empty() or engine.state["active_op_uid"] != uid or engine.has_guard_interrupt() \
			or not options(engine, op).any(func(entry): return entry["id"] == ability and entry["enabled"]):
		return {"ok": false, "msg": "当前无法执行此阵营行动"}
	if ability == "ci_pursuit":
		if not engine.ci_pay_firefight(op["side"], ability, op, true):
			return {"ok": false, "msg": "无法支付《穷追不舍》"}
		op["ci_pursuit_active"] = true
		return {"ok": true}
	if ability == "ci_charge_pursuit":
		engine.push_undo()
		op["ci_charge_pursuit_reserved"] = not op.get("ci_charge_pursuit_reserved", false)
		return {"ok": true}
	var target: Dictionary = engine.get_op(target_uid)
	if ability != "ci_null_rite" and (target.is_empty() or target not in targets(engine, op, ability)):
		return {"ok": false, "msg": "请选择满足条件的友方特工"}
	engine.push_undo()
	if ability == "ci_recount_deeds":
		var recipients := Rules.allies(engine.state, op, 6.0)
		recipients.erase(target)
		enqueue(engine, {"kind": "recount", "side": op["side"], "source": uid, "donor": target_uid,
			"choices": _uids(recipients)})
		return {"ok": true}
	op["ap_left"] -= 1
	op["actions_taken"].append(ability)
	if ability == "ci_null_rite":
		op["ci_null_radius"] = int(op.get("ci_null_radius", 1)) + 1
		op["ci_rite_tp"] = engine.state["tp"]
		engine.add_log("虚无仪式 · %s 的虚无力场扩展至 %d″。" % [op["name"], op["ci_null_radius"]])
	else:
		op["ci_mentor_tp"] = engine.state["tp"]
		inspire(engine, target)
	engine.complete_operative_action(op)
	return {"ok": true}


static func inspire(engine: RefCounted, op: Dictionary) -> void:
	if not Rules.is_celestian(op) or op.get("ci_inspired", false):
		return
	op["ci_inspired"] = true
	engine.add_log("圣勉 · %s 进入圣勉状态。" % op["name"])


static func offer(engine: RefCounted) -> Dictionary:
	var offers: Array = engine.state.get("ci_offers", [])
	return {} if offers.is_empty() else offers[0]


static func enqueue(engine: RefCounted, entry: Dictionary) -> void:
	if not engine.state.has("ci_offers"):
		engine.state["ci_offers"] = []
	engine.state["ci_offers"].append(entry)
	if engine.is_ai_side(entry["side"]) and offer(engine) == entry:
		_resolve_ai(engine, entry)


static func choices(engine: RefCounted, entry: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for uid: String in entry.get("choices", []):
		var op: Dictionary = engine.get_op(uid)
		if Rules.on_board(op):
			out.append(op)
	return out


static func blessings(engine: RefCounted, entry: Dictionary, target: Dictionary) -> Array[String]:
	var allowed: Array[String] = ["fury", "heal"]
	if not Rules.is_superior(target):
		allowed.push_front("fervor")
	if entry["kind"] == "martyr":
		var engaged := not KTGeometry.is_in_enemy_control_range(target, target["pos"], engine.state).is_empty()
		if not engaged:
			allowed.append("dash")
			if target["order"] == "engage":
				allowed.append("charge")
	return allowed


static func resolve(engine: RefCounted, uid: String, choice: String, record_undo := true) -> bool:
	var entry := offer(engine)
	if entry.is_empty():
		return false
	var kind: String = entry["kind"]
	var source: Dictionary = engine.get_op(entry["source"])
	var target: Dictionary = engine.get_op(uid)
	var available := choices(engine, entry)
	if choice == "dirge":
		if not entry.get("dirge", false):
			return false
		if record_undo:
			engine.push_undo()
		engine.state["sides"][entry["side"]]["ci_dirge_used"] = true
		entry["dirge"] = false
		entry["choices"] = _uids(Rules.allies(engine.state, source, INF, true, false))
		engine.add_log("已使用《殉道悼歌》。")
		return true
	if kind in ["martyr", "recount", "zealot", "embers"]:
		if uid.is_empty():
			if kind in ["martyr", "zealot"] and not available.is_empty():
				return false
		elif target not in available or (kind in ["martyr", "recount"] and choice not in blessings(engine, entry, target)):
			return false
	elif kind == "ultimatum" and choice not in ["accept", "reject"]:
		return false
	if record_undo:
		engine.push_undo()
	engine.state["ci_offers"].pop_front()
	match kind:
		"martyr":
			if not target.is_empty():
				_apply_blessing(engine, source, target, choice)
		"recount":
			if not target.is_empty():
				var donor: Dictionary = engine.get_op(entry["donor"])
				donor["ci_inspired"] = false
				source["ap_left"] -= 1
				source["actions_taken"].append("ci_recount_deeds")
				_apply_blessing(engine, source, target, choice)
				engine.complete_operative_action(source)
		"zealot", "embers":
			if not target.is_empty():
				if kind == "embers":
					source["ci_embers_tp"] = engine.state["tp"]
				inspire(engine, target)
		"flagellator":
			if choice == "use" and Rules.on_board(source):
				var roll := Dice.one(engine.rng,6,"自动苦行鞭",source,"4+ 获得圣勉，自身受到骰面一半的伤害（向上取整）。")
				Dice.result(engine.rng,"%s · 自身承受 %d 点基础伤害" % ["圣勉成功" if roll >= 4 else "未获得圣勉",ceili(float(roll)*0.5)])
				if roll >= 4 and not source.get("ci_inspired", false):
					engine.state["sides"][source["side"]]["ci_flagellant_tp"] = engine.state["tp"]
					inspire(engine, source)
				damage(engine, source, source, ceili(float(roll) * 0.5))
				engine.add_log("自动苦行鞭 · %s 掷出 %d。" % [source["name"], roll])
				if source["incapacitated"]:
					engine.state["ci_finish_activation"] = source["uid"]
		"ultimatum":
			source["ci_oath_accepted"] = choice == "accept"
			var opponent: Dictionary = engine.get_op(source["ci_oath_target"])
			engine.add_log("炽誓绝谕 · %s%s绝谕。" % [opponent["name"], "接受" if choice == "accept" else "拒绝"])
	var next := offer(engine)
	if not next.is_empty() and engine.is_ai_side(next["side"]):
		_resolve_ai(engine, next)
	return true


static func _resolve_ai(engine: RefCounted, entry: Dictionary) -> void:
	var selection := choices(engine, entry)
	match entry["kind"]:
		"martyr":
			if selection.is_empty() and entry.get("dirge", false):
				resolve(engine, "", "dirge", false)
				selection = choices(engine, entry)
			selection.sort_custom(func(a, b): return int(a["wounds_max"]) - int(a["wounds_cur"]) > int(b["wounds_max"]) - int(b["wounds_cur"]))
			if not selection.is_empty():
				var target: Dictionary = selection[0]
				resolve(engine, target["uid"], "heal" if target["wounds_cur"] < target["wounds_max"] else "fury", false)
				return
		"zealot", "embers":
			for op: Dictionary in selection:
				if not op.get("ci_inspired", false):
					resolve(engine, op["uid"], "", false)
					return
			if entry["kind"] == "zealot" and not selection.is_empty():
				resolve(engine, selection[0]["uid"], "", false)
				return
		"recount":
			if not selection.is_empty():
				resolve(engine, selection[0]["uid"], "fury", false)
				return
		"ultimatum":
			resolve(engine, "", "accept" if engine.rng.randi_range(1, 6) >= 4 else "reject", false)
			return
	resolve(engine, "", "skip", false)


static func _apply_blessing(engine: RefCounted, source: Dictionary, target: Dictionary, choice: String) -> void:
	match choice:
		"fervor":
			target["ci_fervor"] = true
		"fury":
			target["ci_fury"] = true
		"heal":
			Dice.heal(engine.rng, target, "殉道 · 复苏", 1, 2)
		"dash", "charge":
			engine._queue_kasrkin_followup("ci_stride_" + choice, target["side"], [target["uid"]], source["uid"])
	engine.add_log("祷祝 · %s 获得《%s》。" % [target["name"], BLESSINGS[choice]])
	engine.recalculate_objectives_and_kills()


static func damage(engine: RefCounted, source: Dictionary, target: Dictionary, amount: int) -> void:
	target["wounds_cur"] = maxi(0, int(target["wounds_cur"]) - amount)
	if int(target["wounds_cur"]) == 0:
		target["incapacitated"] = true
		target["ready"] = false
		target["killed_by"] = source["uid"] if source["side"] != target["side"] else ""
	engine.recalculate_objectives_and_kills()


static func martyrdom(engine: RefCounted, fallen: Dictionary) -> void:
	if not Rules.is_celestian(fallen) or not fallen.get("deployed", false) or not fallen.get("ci_inspired", false):
		return
	var side: Dictionary = engine.state["sides"][fallen["side"]]
	var near := Rules.allies(engine.state, fallen, 6.0, true, false)
	var dirge: bool = side.get("equipment", []).has("ci_dirge") and not side.get("ci_dirge_used", false)
	if not near.is_empty() or (dirge and not Rules.allies(engine.state, fallen, INF, true, false).is_empty()):
		enqueue(engine, {"kind": "martyr", "side": fallen["side"], "source": fallen["uid"], "choices": _uids(near), "dirge": dirge})


static func _uids(operatives: Array) -> Array:
	return operatives.map(func(op): return op["uid"])
