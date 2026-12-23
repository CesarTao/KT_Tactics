extends RefCounted
## Decision boundary shared by the UI and simulator. `side` comes from the host.

const MOVE_TYPES := ["reposition", "dash", "charge", "fall_back", "barricade_move"]
const DeathwatchCombat := preload("res://src/core/kt_deathwatch_combat_ai.gd")
const BOARD_COMMANDS := ["activate", "move", "secure", "operate_hatch", "breach", "breach_fast", "breach_charge", "end"]
const STRATEGY_COMMANDS := ["strategy_ploy", "scrambler", "pass_strategy"]
const PUBLIC_SIDE_FIELDS := ["claims","extracted","sequence","pulsed","unlock","team_id", "name", "cp", "vp_key", "vp_kill", "vp_tac", "vp_by_tp", "active_ploys", "used_ploys_tp", "equipment"]
const PUBLIC_OPERATIVE_FIELDS := ["uid", "side", "op_id", "name", "team_id", "keywords", "pos", "deployed", "base_radius",
	"order", "ready", "ap_left", "apl_base", "apl_mod", "move_base", "save", "wounds_cur", "wounds_max", "incapacitated",
	"guard_active", "counteracted_tp", "carried", "weapons"]
const MAP_FIELDS := ["id", "name", "width", "height", "drop_zone_a", "drop_zone_b", "terrains", "objectives",
	"close_quarters", "open_passages", "passage_features", "teleport_pads"]
const OBJECTIVE_FIELDS := ["data","compiled","compiler","carrier","downloaded","looted","signal","holy","aligned","controlled_by", "secured_by", "apl_a", "apl_b"]


static func observe(engine: KTEngine, side: String, board_paused := false) -> Dictionary:
	if engine.state.is_empty() or not _allowed_side(engine, side):
		return {}
	var state := engine.state
	var phase: String = state["phase"]
	var sides := {}
	for id: String in ["A", "B"]:
		var source: Dictionary = state["sides"][id]
		var view := _fields(source, PUBLIC_SIDE_FIELDS)
		view["vp"] = engine.get_total_vp(id)
		if id == side or source.get("tac_revealed", false):
			view["tac_op"] = source.get("tac_op", "")
		if id == side or phase == "GAME_OVER":
			view["primary_op"] = source.get("primary_op", "")
		if id == side:
			var setup: Dictionary = state["setup"]
			view["roster"] = setup["rosters"][id]
			view["equipment"] = setup["equipment"][id]
			view["grenades"] = source["grenades"]
		sides[id] = view

	var vox_targets := {}
	var vox_budget := {}
	for source: Dictionary in state["operatives"]:
		if source["op_id"] != "kas_vox" or not engine._on_board(source):
			continue
		var active: bool = state["active_op_uid"] == source["uid"]
		if active and state["active_is_counteract"] or not active and not source["ready"]:
			continue
		var capacity := mini(2,engine._op_apl(source))
		if active:
			capacity = mini(int(source["ap_left"]),2-source["actions_taken"].count("kas_vox"))
		if capacity <= 0 or engine._kas_engaged(source):
			continue
		vox_budget[source["side"]] = capacity
		for target: Dictionary in engine._kasrkin_friendly_targets(source,"kas_vox"):
			var enhanced := target.duplicate()
			enhanced["kas_vox"] = true
			vox_targets[target["uid"]] = engine._op_apl(enhanced)
	var operatives: Array[Dictionary] = []
	for op: Dictionary in state["operatives"]:
		var view := _fields(op, PUBLIC_OPERATIVE_FIELDS)
		view["effective_apl"] = engine._op_apl(op)
		view["marker_apl"] = engine._op_apl(op,true)
		view["potential_apl"] = vox_targets.get(op["uid"],view["effective_apl"])
		view["kas_vox"] = bool(op.get("kas_vox",false))
		if op["side"] == side:
			view["actions_taken"] = op["actions_taken"]
			view["opening_objective"] = op.get("dw_opening_objective","")
			view["poisoned"] = op["poisoned"]
		if op["side"] == side or state["sides"][op["side"]].get("tac_revealed", false):
			view["dominate_tokens"] = op.get("dominate_tokens", 0)
		operatives.append(view)

	var objectives := {}
	for id: String in state["objectives_state"]:
		objectives[id] = _fields(state["objectives_state"][id], OBJECTIVE_FIELDS)

	var window := _window(engine, side, board_paused)
	return {
		"season":state.get("season",2026),"orb":state.get("orb",""),"disabled_point":state.get("disabled_point",""),"mission":engine.mission(),"codes":state.get("codes",{}),"revision": engine.ai_revision(), "side": side, "phase": phase, "tp": state["tp"], "turn_side": state["turn_side"],
		"initiative_side": state["initiative_side"], "window": window, "active_uid": state["active_op_uid"],
		"counteract": state["active_is_counteract"], "map": _fields(state["map"], MAP_FIELDS), "sides": sides,
		"vox_budget":vox_budget,"operatives": operatives, "objectives": objectives, "commands": _options(engine, window),
	}.duplicate(true)


static func command(observation: Dictionary, uid: String, action: Dictionary) -> Dictionary:
	var request := action.duplicate(true)
	request["revision"] = observation["revision"]
	request["side"] = observation["side"]
	if not uid.is_empty():
		request["uid"] = uid
	return request


static func submit(engine: KTEngine, side: String, request: Dictionary, board_paused := false) -> Dictionary:
	var revision := engine.ai_revision()
	var window := _window(engine, side, board_paused)
	var result := _execute(engine, side, request, revision, window)
	result["revision"] = engine.ai_revision() if result.get("ok", false) or result.get("pending", false) else revision
	result["window"] = _window(engine, side, board_paused)
	return result


## Project a single operative's explicit path and terrain actions on an isolated board.
## Empty steps compare holding position. An optional activation uses the requested order.
static func estimate_movement(engine: KTEngine, side: String, request: Dictionary, board_paused := false) -> Dictionary:
	if not _allowed_side(engine, side):
		return _reject("wrong_side", "不能估算该阵营的行动")
	var revision := engine.ai_revision()
	var requested_revision = request.get("revision")
	if not requested_revision is String or requested_revision != revision:
		return _reject("stale_revision", "局面已变化，请重新读取")
	var window := _window(engine, side, board_paused)
	if window not in ["activate", "action"]:
		return _reject("wrong_window", "当前无法估算移动")
	var uid = request.get("uid")
	var steps = request.get("steps")
	if not uid is String or not steps is Array:
		return _reject("invalid_command", "须提供特工编号和行动列表")
	var op := engine.get_op(uid)
	if op.is_empty() or op["side"] != side or not engine._on_board(op) \
			or (window == "action" and uid != engine.state["active_op_uid"]):
		return _reject("wrong_operative", "不能估算该特工的行动")

	var scratch := engine.copy_for_ai_estimate()
	op = scratch.get_op(uid)
	var estimate := {"ok": true, "code": "ok", "revision": revision, "uid": uid,
		"landing": op["pos"], "ap_left": op["ap_left"], "distance": 0.0, "passage_cost": 0, "steps": []}
	var initial_rng := scratch.rng.state
	if window == "activate":
		var activation := {"kind": "activate", "uid": uid, "side": side, "revision": revision, "order": request.get("order")}
		var activated := _execute(scratch, side, activation, revision, window)
		if not activated["ok"]:
			return activated
		if scratch.rng.state != initial_rng:
			return _conditional_estimate(estimate, "random_effect", -1)
		if scratch.state["active_op_uid"] != uid:
			return _conditional_estimate(estimate, "activation_ended", -1)
	elif request.get("order", "") not in ["", op["order"]]:
		return _reject("invalid_command", "使用当前激活的姿态")
	estimate["ap_left"] = op["ap_left"]
	if _window(scratch, side, false) == "blocked":
		return _conditional_estimate(estimate, "blocked", -1)

	for index in range(steps.size()):
		var step = steps[index]
		var outcome := _estimate_movement_step(scratch, op, step)
		if scratch.rng.state != initial_rng:
			return _conditional_estimate(estimate, "random_effect", index)
		if outcome.get("pending", false):
			return _conditional_estimate(estimate, "blocked", index)
		if not outcome["ok"]:
			outcome["failed_step"] = index
			outcome["revision"] = revision
			return outcome
		var effect := {"kind": step["kind"], "landing": op["pos"],
			"ap_cost": int(estimate["ap_left"]) - int(op["ap_left"])}
		if step["kind"] == "move":
			effect.merge({"move_type": step["move_type"], "distance": outcome["distance"],
				"passage_cost": outcome["passage_cost"], "teleported": outcome["teleported"]})
			estimate["distance"] += outcome["distance"]
			estimate["passage_cost"] += outcome["passage_cost"]
		else:
			effect["target"] = outcome["target"]
			effect["open"] = scratch.state["map"]["passage_features"][outcome["target"]]["open"]
		estimate["steps"].append(effect)
		estimate["landing"] = op["pos"]
		estimate["ap_left"] = op["ap_left"]
		if _window(scratch, side, false) == "blocked":
			return _conditional_estimate(estimate, "blocked", index)
		if scratch.state["active_op_uid"] != uid and index + 1 < steps.size():
			return _conditional_estimate(estimate, "activation_ended", index)
	return _finish_movement_estimate(scratch, op, estimate)


static func _estimate_movement_step(engine: KTEngine, op: Dictionary, step: Variant) -> Dictionary:
	if not step is Dictionary:
		return _reject("invalid_command", "行动格式无效")
	var kind = step.get("kind")
	if kind == "move":
		return _move(engine, op, step)
	if not kind is String or not KTEngine.TERRAIN_ACTIONS.has(kind):
		return _reject("invalid_command", "走位估算只接受移动或地形行动")
	var info: Dictionary = engine.get_available_actions(op).get(kind, {})
	if not info.get("enabled", false):
		return _reject("illegal_action", info.get("reason", "当前不能执行该地形行动"))
	var target = step.get("target",info["target"])
	if not target is String or target not in info["targets"]:
		return _reject("invalid_command", "请选择范围内可操作的地形")
	if kind == "operate_hatch":
		var open: bool = engine.state["map"]["passage_features"][target]["open"]
		if not step.get("close", false) is bool or step.get("close", false) != open:
			return _reject("illegal_action", "舱门状态与计划不符")
	return _action_result(engine.execute_terrain_action(op["uid"], kind,target))


static func _conditional_estimate(estimate: Dictionary, interruption: String, index: int) -> Dictionary:
	estimate["ok"] = false
	estimate["code"] = "conditional"
	estimate["interruption"] = interruption
	estimate["interruption_step"] = index
	return estimate


static func _finish_movement_estimate(engine: KTEngine, op: Dictionary, estimate: Dictionary) -> Dictionary:
	var engaged: Array[String] = []
	for enemy: Dictionary in KTGeometry.is_in_enemy_control_range(op, op["pos"], engine.state):
		engaged.append(enemy["uid"])
	estimate["engaged"] = engaged
	estimate["order"] = op["order"]
	estimate["secure"] = engine.get_available_actions(op)["secure"] if engine.state["active_op_uid"] == op["uid"] else {}
	var fire: Array[Dictionary] = []
	for enemy: Dictionary in engine.state["operatives"]:
		if enemy["side"] == op["side"] or not engine._on_board(enemy):
			continue
		for weapon: Dictionary in enemy["weapons"]:
			if weapon["kind"] != "ranged":
				continue
			# Fixed-position geometry, not a prediction that this enemy gets to shoot.
			var shot := KTGeometry.evaluate_shot(enemy, op, weapon, engine.state)
			var stance_allows: bool = enemy["ready"] or enemy["order"] == "engage" or weapon["rules"].get("silent", false)
			fire.append({"uid": enemy["uid"], "weapon_id": weapon["id"], "ready": enemy["ready"],
				"valid": shot["valid"] and stance_allows, "visible": shot["visible"], "distance": shot["distance"],
				"cover": shot["cover"], "obscured": shot["obscured"],
				"reason": shot["reason"] if stance_allows else "当前姿态不能用此武器射击"})
	estimate["incoming_fire"] = fire
	return estimate


static func _execute(engine: KTEngine, side: String, request: Dictionary, revision: String, window: String) -> Dictionary:
	var state := engine.state
	var requested_side = request.get("side")
	if not _allowed_side(engine, side) or typeof(requested_side) != TYPE_STRING or requested_side != side:
		return _reject("wrong_side", "指令不属于该 AI 阵营")
	var requested_revision = request.get("revision")
	if typeof(requested_revision) != TYPE_STRING or requested_revision != revision:
		return _reject("stale_revision", "局面已变化，请重新读取")
	var kind = request.get("kind")
	if typeof(kind) == TYPE_STRING and kind == "choose_primary":
		if window != "primary":
			return _reject("wrong_window", "当前不能选择主要行动")
		var op_id = request.get("op_id")
		if typeof(op_id) != TYPE_STRING or not KTEngine.PRIMARY_OP_NAMES.has(op_id) or request.has("uid"):
			return _reject("invalid_command", "主要行动选项无效")
		return _action_result(engine.choose_primary_op(side, op_id))
	if typeof(kind) == TYPE_STRING and kind in STRATEGY_COMMANDS:
		if window != "strategy":
			return _reject("wrong_window", "当前不能执行战略行动")
		match kind:
			"strategy_ploy":
				var id = request.get("id")
				if typeof(id) != TYPE_STRING or not _options(engine, window)["strategy_ploy"].has(id):
					return _reject("invalid_command", "战略计谋选项无效")
				return _action_result(engine.use_strategic_ploy(side, id))
			"scrambler":
				var option := engine.deathwatch_scrambler(side)
				var uid = request.get("uid")
				var target = request.get("target_uid")
				if typeof(uid) != TYPE_STRING or uid != option.get("source_uid") or typeof(target) != TYPE_STRING \
						or target not in option.get("targets", []):
					return _reject("invalid_command", "干扰器的使用者或目标无效")
				return _action_result(engine.use_deathwatch_scrambler(uid, target))
			"pass_strategy":
				return _action_result(engine.pass_strategy(side, true))
	var uid = request.get("uid")
	if typeof(kind) != TYPE_STRING or kind not in BOARD_COMMANDS or typeof(uid) != TYPE_STRING or uid.is_empty():
		return _reject("invalid_command", "未知指令或缺少特工编号")
	if window != ("activate" if kind == "activate" else "action"):
		return _reject("wrong_window", "当前阶段或行动窗口不接受该指令")
	var op := engine.get_op(uid)
	if op.is_empty() or op["side"] != side or (kind != "activate" and state["active_op_uid"] != uid):
		return _reject("wrong_operative", "不能指挥该特工")
	if kind != "end" and not engine._on_board(op):
		return _reject("wrong_operative", "该特工已离场或尚未部署")

	match kind:
		"activate":
			var order = request.get("order")
			if typeof(order) != TYPE_STRING or order not in ["engage", "conceal"]:
				return _reject("invalid_command", "须指定交战或隐匿姿态")
			var clear_poison: bool = op["team_id"] == "IMP-DW" and DeathwatchCombat.clear_activation_poison(engine, op)
			return _action_result(engine.activate_operative(uid, order, clear_poison))
		"move":
			return _move(engine, op, request)
		"operate_hatch":
			var target = request.get("target")
			var available: Dictionary = engine.get_available_actions(op).get("operate_hatch", {})
			if typeof(target) != TYPE_STRING or target not in available.get("targets", []) or target.is_empty():
				return _reject("invalid_command", "指令必须指定可操作的舱门")
			return _estimate_movement_step(engine, op, request)
		"breach", "breach_fast", "breach_charge":
			return _estimate_movement_step(engine, op, request)
		"secure":
			var choice: Dictionary = engine.get_available_actions(op)["secure"]
			if request.has("objective_id") and typeof(request["objective_id"]) != TYPE_STRING:
				return _reject("invalid_command", "目标点编号无效")
			if not choice["enabled"] or request.get("objective_id", choice["obj_id"]) != choice["obj_id"]:
				return _reject("illegal_action", "该特工不能占领指定目标点")
			if not request.get("destination","") is String:
				return _reject("invalid_command","无效解锁点")
			return _action_result(engine.execute_secure_objective(uid,request.get("destination","")))
		"end":
			engine.end_operative_activation()
			if state["active_op_uid"] == uid:
				return _reject("wrong_window", "激活还不能结束")
			return {"ok": true, "code": "ok"}
	return _reject("invalid_command", "未知指令")


static func _move(engine: KTEngine, op: Dictionary, request: Dictionary) -> Dictionary:
	var move_type = request.get("move_type")
	var waypoints = request.get("waypoints")
	var teleport = request.get("teleport", false)
	if typeof(move_type) != TYPE_STRING or move_type not in MOVE_TYPES or typeof(waypoints) != TYPE_ARRAY or waypoints.size() < 2 or typeof(teleport) != TYPE_BOOL:
		return _reject("invalid_command", "移动方式或路径无效")
	var route: Array[Vector2] = []
	for point in waypoints:
		if typeof(point) != TYPE_VECTOR2 or not point.is_finite():
			return _reject("invalid_command", "路径航点坐标无效")
		route.append(point)
	if not route[0].is_equal_approx(op["pos"]):
		return _reject("invalid_command", "路径必须从特工当前位置开始")
	route[0] = op["pos"]
	if not teleport:
		# Reject oversized requests before geometry samples the route at quarter-inch intervals.
		var distance := 0.0
		var limit := engine.get_effective_move_inches(op, move_type)
		for i in range(1, route.size()):
			distance += route[i - 1].distance_to(route[i])
			if distance > limit + 0.04:
				return _reject("illegal_action", "路径超出最大移动距离")
	return _action_result(engine.execute_move(op["uid"], move_type, route, teleport))


static func _window(engine: KTEngine, side: String, board_paused: bool) -> String:
	var state := engine.state
	if state.get("turn_side") != side or not _allowed_side(engine, side):
		return "unavailable"
	var primary := engine.needs_primary_op(side) and not engine.strategy_end_pending()
	var strategy: bool = engine._is_strategy_turn(side) and state["sides"][side]["team_id"] == "IMP-DW"
	if not primary and not strategy and state.get("phase") != "FIREFIGHT":
		return "unavailable"
	if board_paused or engine.has_guard_interrupt() or not engine.kasrkin_medic_offer().is_empty() \
			or not engine.kasrkin_followup().is_empty() or not engine.kasrkin_free_action().is_empty() \
			or not engine.hoa_offer().is_empty() or not engine.ci_offer().is_empty() \
			or state.has("hoa_chain_offer") or state.has("hoa_scheme_offer") or state.has("dw_pending_sweep"):
		return "blocked"
	if primary:
		return "primary"
	if strategy:
		return "strategy"
	return "activate" if state["active_op_uid"].is_empty() else "action"


static func _allowed_side(engine: KTEngine, side: String) -> bool:
	return side in ["A", "B"] and (engine.state.get("mode") == "hotseat" or (engine.state.get("mode") == "ai" and engine.is_ai_side(side)))


static func _options(engine: KTEngine, window: String) -> Dictionary:
	if window == "primary":
		return {"choose_primary": KTEngine.PRIMARY_OP_NAMES.keys()}
	if window == "strategy":
		var side: String = engine.state["turn_side"]
		var cp: int = engine.state["sides"][side]["cp"]
		var ploys: Array[String] = []
		for option: Dictionary in engine.get_strategic_ploy_options(side):
			if not option["used"] and option.get("can_use", true) and option["cost"] <= cp:
				ploys.append(option["id"])
		return {"strategy_ploy": ploys, "scrambler": engine.deathwatch_scrambler(side), "pass_strategy": true}
	if window == "activate":
		var eligible := {}
		for op: Dictionary in engine.state["operatives"]:
			if not engine._on_board(op):
				continue
			var check := engine.can_operative_be_selected_for_turn(op)
			if check["ok"]:
				eligible[op["uid"]] = {"counteract": check["counteract"]}
		return {"activate": eligible}
	if window == "action":
		var op := engine.get_op(engine.state["active_op_uid"])
		if not op.is_empty() and engine._on_board(op):
			var actions := engine.get_available_actions(op)
			var options := {"move": _fields(actions, MOVE_TYPES), "secure": actions["secure"], "end": true}
			if actions.has("operate_hatch"):
				var hatch: Dictionary = actions["operate_hatch"]
				if hatch.get("enabled", false):
					options["operate_hatch"] = hatch.duplicate()
					options["operate_hatch"]["close"] = engine.state["map"]["passage_features"][hatch["target"]]["open"]
			for action: String in ["breach", "breach_fast", "breach_charge"]:
				if actions.get(action, {}).get("enabled", false):
					options[action] = actions[action]
			return options
		return {"end": true}
	return {}


static func _fields(source: Dictionary, fields: Array) -> Dictionary:
	var result := {}
	for field: String in fields:
		if source.has(field):
			result[field] = source[field]
	return result


static func _action_result(result: Dictionary) -> Dictionary:
	result["code"] = "ok" if result["ok"] else ("pending" if result.get("pending", false) else "illegal_action")
	return result


static func _reject(code: String, msg: String) -> Dictionary:
	return {"ok": false, "code": code, "msg": msg}
