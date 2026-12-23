extends RefCounted
## Owns one match's model budget. Callbacks can only store replies.

const AI := preload("res://src/core/kt_ai_interface.gd")
const Intent := preload("res://src/core/kt_deathwatch_intent_ai.gd")
const MatchPlan := preload("res://src/core/kt_ai_match_plan.gd")
const TacticalPlanner := preload("res://src/core/kt_ai_tactical_planner.gd")
const TIMEOUT_MS := 30_000
const ACTIVATION_TIMEOUT_MS := 35_000
const RETRY_EXTRA_MS := 5_000
const RETRY_DELAY_MS := 1_000
const RETRY_MIN_WINDOW_MS := 5_000
const MAX_MODEL_ACTIVATION_CHOICES := 12

var _model: Object
var _request_serial := 0
var _used := {}
var _pending := {}
var _reply := {}
var _turn_plan := {}
var _exposure := {}
var _plan_revision := ""
var _plan_evaluation := {}
var _activation_options: Array[Dictionary] = []
var _activation_context := {}
var _chosen_plan := {}
var _coordination := {}
var _background_planning := false
var _warm := preload("res://src/core/kt_ai_prewarm.gd").new()
var _planning_thread: Thread
var _planning_context := {}


func _init(model: Object = null, background_planning := false) -> void:
	_model = model
	_background_planning = background_planning


func prewarm(engine: KTEngine) -> void:
	if _background_planning and _planning_thread == null:
		_warm.poll(engine)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_warm.finish()
	if what == NOTIFICATION_PREDELETE and _planning_thread != null:
		_planning_thread.wait_to_finish()


func reset() -> void:
	cancel()
	_used.clear()


func is_thinking() -> bool:
	return _planning_thread != null or is_waiting_for_model()


func is_waiting_for_model() -> bool:
	return not _pending.is_empty()


func cancel(keep_match_plan := false) -> void:
	_warm.cancel()
	if not keep_match_plan:
		_turn_plan.clear()
		_exposure.clear()
		_coordination.clear()
	_plan_revision = ""
	_plan_evaluation.clear()
	_activation_options.clear()
	_activation_context.clear()
	_chosen_plan.clear()
	_planning_context.clear()
	_clear_request()


func _clear_request() -> void:
	if _pending.is_empty():
		return
	var in_flight := _pending.has("id")
	_pending.clear()
	_reply.clear()
	if in_flight:
		_model.cancel()


func step(engine: KTEngine, side: String, now_ms := -1, paused := false) -> Dictionary:
	if paused:
		return {"status": "inactive"}
	var observation := AI.observe(engine, side)
	if observation.get("window") != "primary" or observation["sides"][side]["team_id"] != "IMP-DW":
		if _pending.get("key") == "primary":
			_clear_request()
		return {"status": "inactive"}
	var evaluation := _evaluate_plan(observation)
	var options: Array = evaluation["options"]
	var input := _plan_input(observation, evaluation, "choose_primary", {})
	var result := _pick(input, observation["revision"], "primary", options[0]["id"], now_ms, TIMEOUT_MS, true)
	if result["status"] == "waiting":
		return result
	var plan := _option_by_id(options, result["id"])
	var primary: String = plan["primary_op"]
	var request := AI.command(observation, "", {"kind": "choose_primary", "op_id": primary})
	var submitted := AI.submit(engine, side, request)
	if not submitted["ok"]:
		return {"status": "rejected", "source": result["source"], "code": submitted["code"]}
	result["status"] = "committed"
	result["op_id"] = primary
	_record_plan(observation, plan, result)
	return result


func choose_opening(engine: KTEngine, side: String, kind: String, options: Array, now_ms := -1) -> Dictionary:
	if options.is_empty():
		return {"status": "ready", "choice": {}}
	if options.size() == 1:
		return {"status": "ready", "choice": options[0]}
	var observation := AI.observe(engine, side)
	if observation.is_empty() or engine.setup_side() != side:
		return {"status": "ready", "choice": options[0]}
	var summarized: Array[Dictionary] = []
	for option: Dictionary in options:
		summarized.append({"id": option["id"], "label": option["label"], "reason": option["reason"]})
	var opponent := "B" if side == "A" else "A"
	var input := {
		"schema_version": 1, "decision": "choose_" + kind, "tp": observation["tp"],
		"facts": {"opponent_team": observation["sides"][opponent]["name"], "map": observation["map"]["name"],
			"close_quarters": observation["map"].get("close_quarters", false)},
		"playbook": {"version": "deathwatch-setup-v1", "guidance": "仅比较候选所列战前方案，按场地、对手类型和队伍分工选择。"},
		"candidates": summarized,
	}
	var result := _pick(input, observation["revision"], "opening_" + kind, options[0]["id"], now_ms)
	if result["status"] != "waiting":
		for option: Dictionary in options:
			if option["id"] == result["id"]:
				result["choice"] = option
				break
	return result


func plan_turn(engine: KTEngine, side: String, now_ms := -1, online := true) -> Dictionary:
	var observation := AI.observe(engine, side)
	var prior := intent_for(engine, side)
	if observation.get("window") != "strategy":
		if str(_pending.get("key", "")).begins_with("turn-"):
			_clear_request()
		return {"status": "inactive", "intent": prior}
	if not prior.is_empty():
		return {"status": "ready", "source": prior["source"], "intent": prior}
	var evaluation := _evaluate_plan(observation)
	var options: Array = evaluation["options"]
	var fallback: String = options[0]["id"]
	var key := "turn-%s-%d" % [side, observation["tp"]]
	var result := _pick(_plan_input(observation, evaluation, "plan_turn", _turn_plan.get("match_plan", {})),
		observation["revision"], key, fallback, now_ms, TIMEOUT_MS, true) \
		if online else _selection(fallback, "local", "offline")
	if result["status"] == "waiting":
		return result
	_record_plan(observation, _option_by_id(options, result["id"]), result)
	return result


func intent_for(engine: KTEngine, side: String) -> Dictionary:
	if _turn_plan.get("side") == side and _turn_plan.get("tp") == engine.state["tp"]:
		return _turn_plan.duplicate(true)
	return {}


func _evaluate_plan(observation: Dictionary) -> Dictionary:
	if _plan_revision != observation["revision"]:
		var same_side: bool = _turn_plan.get("side") == observation["side"]
		var previous: Dictionary = _turn_plan.get("match_plan",{}) if same_side else {}
		var risk := {}
		for actor: Dictionary in observation["operatives"]:
			if actor["side"] != observation["side"] or actor["incapacitated"]:
				continue
			var projection: Dictionary = _exposure.get(actor["uid"],{})
			if projection.get("tp") == observation["tp"] and (not actor["ready"] or actor.get("dominate_tokens",0) > 0):
				risk[actor["uid"]] = projection["loss"]
		_plan_evaluation = MatchPlan.evaluate(observation, previous, risk)
		_plan_revision = observation["revision"]
	return _plan_evaluation


static func _option_by_id(options: Array, id: String) -> Dictionary:
	for option: Dictionary in options:
		if option["id"] == id:
			return option
	return {}


func _record_plan(observation: Dictionary, plan: Dictionary, result: Dictionary) -> void:
	var previous: Dictionary = _turn_plan.get("match_plan", {})
	_turn_plan = {"side": observation["side"], "tp": observation["tp"], "priority": plan["priority"],
		"source": result["source"], "match_plan": plan.duplicate(true)}
	result["intent"] = _turn_plan.duplicate(true)
	result["previous_plan_id"] = previous.get("id", "")
	result["match_plan_changed"] = previous != plan


func _plan_input(observation: Dictionary, evaluation: Dictionary, kind: String, current: Dictionary) -> Dictionary:
	var input := Intent.input_for(observation, Intent.situation(observation), _public_plans(evaluation["options"]))
	input["decision"] = kind
	input["playbook"]["guidance"] += "目标是在终局领先。win_target 是争胜目标，expected_total 是当前预期，attainable 仅为估算上限。优先选择能弥补 forecast_gap 的可执行路线。比较关键、战术、击杀及主要行动加分，衡量双方剩余得分和可达路线。"
	if kind == "choose_primary":
		input["playbook"]["guidance"] += "所选路线同时锁定其 primary_op。"
	input["facts"]["objectives"] = observation["objectives"]
	input["facts"]["positions"] = _public_positions(observation)
	_add_plan_context(input, evaluation, current)
	return input


static func _public_plans(options: Array) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for option: Dictionary in options:
		var row := option.duplicate(true)
		for role: Dictionary in row.get("roles", {}).values():
			for assignment: Dictionary in [role] + role.get("secondary_roles", []):
				for field: String in ["pos", "approach"]:
					if assignment.get(field) is Vector2:
						assignment[field] = _compact_position(assignment[field])
		rows.append(row)
	return rows


static func _add_plan_context(input: Dictionary, evaluation: Dictionary, current: Dictionary) -> void:
	input["score"] = evaluation["score"]
	input["enemy_outlook"] = evaluation["enemy"]
	input["map_notes"] = evaluation["map_notes"]
	if not current.is_empty():
		input["win_plan"] = _public_plans([current])[0]


## Compare complete activation plans once per board revision. Polling only checks the reply.
func choose_activation(engine: KTEngine, side: String, now_ms := -1, paused := false) -> Dictionary:
	var observation := AI.observe(engine, side, paused)
	if observation.get("window") != "activate":
		if str(_pending.get("key", "")).begins_with("activation-"):
			_clear_request()
		return {"status": "inactive", "choice": {}}

	var revision: String = observation["revision"]
	var tp: int = observation["tp"]
	var key := "activation-%s-%d-%d" % [side, tp, engine.state["sides"][side].get("activations_tp", 0)]
	if _activation_context.get("revision") != revision:
		if not _prepare_activation(engine, observation):
			return {"status": "waiting"}

	if _activation_options.is_empty():
		_chosen_plan.clear()
		_clear_request()
		return {"status": "ready", "source": "local", "code": "no_plan", "choice": {}, "intent": _turn_plan.duplicate()}

	var choices := _activation_options.filter(func(c): return not c.get("postponed",false)).slice(0, MAX_MODEL_ACTIVATION_CHOICES)
	var eligible: Dictionary = observation["commands"]["activate"]
	var normal := eligible.values().any(func(option): return not option["counteract"])
	var decision := _selection(choices[0]["id"], "local", "counteract")
	var evaluation := {}
	var local_reason := _local_activation_reason(choices)
	if normal and (local_reason.is_empty() or not _pending.is_empty()):
		var input := _activation_input(observation, _activation_context["facts"], choices)
		if observation["sides"][side]["team_id"] == "IMP-DW":
			evaluation = _evaluate_plan(observation)
			_add_plan_context(input, evaluation, _turn_plan.get("match_plan", {}))
			input["win_plan_options"] = _public_plans(evaluation["options"])
		decision = _pick(input, revision, key, choices[0]["id"], now_ms, ACTIVATION_TIMEOUT_MS)
	elif normal:
		decision = _selection(choices[0]["id"], "local", local_reason)
	else:
		_clear_request()
	if decision["status"] == "waiting":
		return decision
	if decision.has("win_plan_id"):
		_record_plan(observation, _option_by_id(evaluation["options"], decision["win_plan_id"]), decision)
	elif normal and _activation_context.has("local_plan"):
		var local_plan: Dictionary = _activation_context["local_plan"]
		if local_plan != _turn_plan.get("match_plan", {}):
			var refresh := {"source": "local"}
			_record_plan(observation, local_plan, refresh)
			decision["previous_plan_id"] = refresh["previous_plan_id"]
			decision["match_plan_changed"] = refresh["match_plan_changed"]

	for option: Dictionary in choices:
		if option["id"] == decision["id"]:
			_chosen_plan = option.duplicate(true)
			var carriers: Dictionary = option.get("dominate_forecast",{}).get("carriers",{})
			for carrier: String in carriers:
				if engine.get_op(carrier).get("side") == side:
					_exposure[carrier] = {"tp":tp,"loss":1.0-float(carriers[carrier])}
			_exposure[option["uid"]] = {"tp":tp,"loss":option.get("exchange",{}).get("loss",0.0)}
			break
	if normal:
		var follow: Dictionary = _chosen_plan.get("follow_up", {})
		_coordination = {"tp": tp, "side": side, "from": _chosen_plan["uid"], "team": follow.get("team", []).duplicate(true)}
	decision["choice"] = _chosen_plan.duplicate(true)
	decision["candidates"] = choices
	decision["urgency_threshold"] = TacticalPlanner.URGENCY_THRESHOLD
	decision["omitted"] = []
	for option: Dictionary in _activation_options:
		if not choices.has(option):
			decision["omitted"].append({"uid":option["uid"],"id":option["id"],"category":option["category"],
				"score":option["score"],"urgency_score":option.get("urgency_score",0.0),"review":option.get("review",{}),
				"postponed":option.get("postponed",false),"reason":"紧迫性推迟" if option.get("postponed",false) else "超出候选上限"})
	decision["intent"] = _turn_plan.duplicate(true)
	decision["planning_ms"] = _activation_context["planning_ms"]
	var totals := engine._ai_responses.stats()
	var previous: Dictionary = _activation_context.get("memo_start",{})
	var usage := {}
	for metric: String in totals:
		if not metric.ends_with("_size"):
			usage[metric] = totals[metric]-previous.get(metric,0)
	decision["memo_usage"] = usage
	return decision


# Keep genuine trade-offs, including close team plans and alternative attacks, for the model.
static func _local_activation_reason(choices: Array) -> String:
	if choices.size() == 1:
		return "only_plan"
	var top: Dictionary = choices[0]
	if top.get("conditional", false):
		return ""
	var lead := float(top["score"]) - float(choices[1]["score"])
	# Forecast VP can depend on a kill roll or another activation. It is
	# not a secured low-risk gain just because the expected margin is high.
	var exchange: Dictionary = top.get("exchange",{})
	var follow: Dictionary = top.get("follow_up",{})
	var contingent: bool = float(exchange.get("kills",0.0)) > 0.0 or float(exchange.get("loss",0.0)) > 0.0 \
		or not follow.get("team",[]).is_empty() or follow.get("sampled_combat",false)
	if not contingent and lead >= 6.0 and float(top["vp"]) > 0.0 and float(top["risk"]) <= 1.0:
		return "clear_gain"
	for candidate: Dictionary in choices:
		if candidate["uid"] != top["uid"] or candidate["goal"] != top["goal"] or candidate["order"] != top["order"]:
			return ""
		if candidate["category"] not in ["move", "hold"] or candidate.get("conditional", false) or candidate.has("follow_up") and not candidate["follow_up"].get("team", []).is_empty():
			return ""
		if not is_equal_approx(candidate["vp"], top["vp"]) or absf(candidate["risk"] - top["risk"]) > 0.5:
			return ""
	return "routine_position"


func _prepare_activation(engine: KTEngine, observation: Dictionary) -> bool:
	_warm.cancel()
	var revision: String = observation["revision"]
	if _planning_thread != null:
		if _planning_thread.is_alive():
			return false
		var plans: Array[Dictionary] = _planning_thread.wait_to_finish()
		_planning_thread = null
		if _planning_context.get("revision") == revision:
			_activation_options = plans
			_activation_context = _planning_context
			_activation_context["planning_ms"] = Time.get_ticks_msec() - int(_planning_context["started"])
			_planning_context = {}
			return true
		_planning_context = {}

	var side: String = observation["side"]
	var tp: int = observation["tp"]
	var facts := Intent.situation(observation)
	var started := Time.get_ticks_msec()
	var context := {"revision": revision, "facts": facts, "started": started,"memo_start":engine._ai_responses.stats()}
	var planning_intent := intent_for(engine, side).duplicate(true)
	if observation["sides"][side]["team_id"] == "IMP-DW":
		var normal := (observation["commands"]["activate"] as Dictionary).values().any(func(option): return not option["counteract"])
		if normal or planning_intent.is_empty():
			var options: Array = _evaluate_plan(observation)["options"]
			var fresh := _option_by_id(options, planning_intent.get("match_plan", {}).get("id", ""))
			if fresh.is_empty() or fresh.get("shortfall",0) > options[0].get("shortfall",0):
				fresh = options[0]
			if planning_intent.is_empty():
				_record_plan(observation, fresh, _selection(fresh["id"], "local", "offline"))
			planning_intent = {"side": side, "tp": tp, "priority": fresh["priority"], "match_plan": fresh.duplicate(true)}
			context["local_plan"] = fresh
	else:
		var priorities := Intent.candidates(facts, tp)
		_turn_plan = {"side": side, "tp": tp, "priority": priorities[0]["id"], "source": "local"}
		planning_intent = _turn_plan.duplicate(true)
	planning_intent["coordination"] = _coordination.duplicate(true)
	if _background_planning:
		var snapshot := engine.copy_for_ai_estimate()
		var thread := Thread.new()
		var build := func(): return TacticalPlanner.activation_options(snapshot, side, planning_intent)
		if thread.start(build) == OK:
			_planning_thread = thread
			_planning_context = context
			return false
	_activation_options = TacticalPlanner.activation_options(engine, side, planning_intent)
	context["planning_ms"] = Time.get_ticks_msec() - started
	_activation_context = context
	return true


func next_activation_action(engine: KTEngine, op: Dictionary, audit: Dictionary = {}) -> Dictionary:
	if _chosen_plan.get("uid") != op["uid"] or _turn_plan.get("tp") != engine.state["tp"]:
		_chosen_plan.clear()
	var action := TacticalPlanner.next_action(engine, op, _chosen_plan, intent_for(engine, op["side"]), audit)
	if _chosen_plan.get("conditional",false):
		audit["replanned"] = true
		audit["replan_reason"] = audit.get("replan_reason",_chosen_plan.get("replan_reason","条件分支已进入执行"))
	if audit.has("remaining") and audit.has("tactical"):
		var current: Dictionary = audit["tactical"]
		_exposure[op["uid"]] = {"tp":engine.state["tp"],"loss":current.get("exchange",{}).get("loss",0.0)}
		_chosen_plan = current.duplicate(true)
	var steps: Array = _chosen_plan.get("steps", [])
	if not steps.is_empty():
		if _same_action(steps[0], action):
			steps.pop_front()
		else:
			discard_activation_steps()
	return action


func discard_activation_steps(reason := "原定行动链与实况不一致") -> void:
	if not _chosen_plan.is_empty():
		_chosen_plan["steps"] = []
		_chosen_plan["conditional"] = true
		_chosen_plan["replan_reason"] = reason


static func _same_action(planned: Dictionary, actual: Dictionary) -> bool:
	if planned.get("kind") != actual.get("kind"):
		return false
	for field: String in ["move_type", "waypoints", "teleport", "close", "target", "target_uid", "objective_id", "ability_id", "id", "weapon_id", "pos"]:
		if planned.get(field) != actual.get(field):
			return false
	return planned.get("weapon", {}).get("id") == actual.get("weapon", {}).get("id")


func _activation_input(observation: Dictionary, facts: Dictionary, choices: Array[Dictionary]) -> Dictionary:
	var input := Intent.input_for(observation, facts, [])
	var side: String = observation["side"]
	var own: Dictionary = observation["sides"][side]
	input["decision"] = "choose_activation"
	input["facts"]["priority"] = _turn_plan["priority"]
	input["facts"]["close_quarters"] = observation["map"].get("close_quarters", false)
	input["facts"]["team"] = own["name"]
	input["facts"]["own_side"] = side
	input["facts"]["opponent_team"] = observation["sides"]["B" if side == "A" else "A"]["name"]
	input["facts"]["objectives"] = observation["objectives"]
	input["facts"]["positions"] = _public_positions(observation)
	if own["team_id"] == "IMP-DW":
		input["playbook"]["guidance"] += "神射手封锁通路，庇护者争中点。优先保住可兑现的主宰标识。留意敌人下一次可激活的特工及绕射、冲锋。"
		input["playbook"]["guidance"] += "每个目标点最多一名留守特工。争点时可临时增援，一人足以守住后让其余特工去推进或支援。"
		input["playbook"]["guidance"] += "纯走位保持隐匿。比较开门或破拆给后续队友和敌人的通行收益；及时收掉可消灭的威胁。"
	else:
		input["playbook"] = {"version": "tactical-activation-v1", "guidance":
			"比较预期净得分、目标归属与下一次敌人回应。若本次无法得分或交战，优先保住有后续价值的特工。"}
	input["playbook"]["guidance"] += "优先延续负责区域和补位任务。future_zone 是落点后续机会，不保证命中，也不计作已得分。改变任务时比较队友接替和失分代价。"
	input["playbook"]["guidance"] += "比较不同敌方回应下的TP末关键行动得分和队友接续。follow_up为有限推演的最差分支，已计入评分。close=true表示关门。"
	input["candidates"] = []
	for choice: Dictionary in choices:
		var landing: Vector2 = choice["landing"]
		var steps: Array[Dictionary] = []
		for step: Dictionary in choice["steps"]:
			var action := {"kind": step["kind"]}
			for field: String in ["move_type", "teleport", "close", "target", "objective_id", "target_uid", "weapon_id", "ability_id", "id", "protected_uid"]:
				if step.has(field):
					action[field] = step[field]
			if step.has("weapon"):
				action["weapon_id"] = step["weapon"]["id"]
			if not step.get("waypoints", []).is_empty():
				var destination: Vector2 = step["waypoints"][-1]
				action["landing"] = [snappedf(destination.x, 0.01), snappedf(destination.y, 0.01)]
			elif step.get("pos") is Vector2:
				action["landing"] = _compact_position(step["pos"])
			steps.append(action)
		input["candidates"].append({"id": choice["id"], "uid": choice["uid"], "order": choice["order"],
			"goal": choice["goal"], "label": choice["label"], "category": choice["category"], "steps": steps,
			"landing": [snappedf(landing.x, 0.01), snappedf(landing.y, 0.01)], "estimated_net_vp": choice["vp"],
			"remaining_ap": choice.get("ap_left", 0), "score": snappedf(choice["score"], 0.01),
			"risk": snappedf(choice["risk"], 0.01), "conditional": choice.get("conditional", false),
			"vox_options":choice.get("vox_options",[]),"future_zone": choice.get("future_zone",{}),
			"reply_coverage": choice.get("coverage", {}), "reply": _public_reply_details(choice["risk_details"])})
		if choice.has("follow_up"):
			var follow: Dictionary = choice["follow_up"]
			var summary := {"team": follow["team"], "reply": follow["reply"], "net_vp": follow["net_vp"],
				"key_gain": follow["key_gain"], "branches": []}
			for key in ["before_response","after_response","sampled_combat"]:
				if follow.has(key):
					summary[key] = follow[key]
			for branch: Dictionary in follow["branches"]:
				summary["branches"].append([branch["reply"], branch["enemy_uid"], branch["reply_goal"], branch["net_vp"]])
			input["candidates"][-1]["follow_up"] = summary
		if choice.has("access"):
			input["candidates"][-1]["access"] = choice["access"]
		if choice.has("attack_forecast"):
			input["candidates"][-1]["attack_forecast"] = choice["attack_forecast"]
		if choice.has("melee_forecast"):
			input["candidates"][-1]["melee_forecast"] = choice["melee_forecast"]
		if choice.has("dominate_forecast"):
			input["candidates"][-1]["dominate_forecast"] = choice["dominate_forecast"]
		for field in ["rescue","link"]:
			if choice.has(field):
				input["candidates"][-1][field] = choice[field]
		if choice.has("activation_urgency"):
			input["candidates"][-1]["activation_urgency"] = choice["activation_urgency"]
		if choice.has("next_tp_forecast"):
			input["candidates"][-1]["next_tp_forecast"] = choice["next_tp_forecast"]
		if choice.has("enemy_mission_forecast"):
			input["candidates"][-1]["enemy_mission_forecast"] = choice["enemy_mission_forecast"]
		for field: String in ["smoke_forecast", "friendly_landing", "delay_forecast", "coordination", "map_analysis", "exchange"]:
			if choice.has(field):
				input["candidates"][-1][field] = choice[field]
	return input


static func _public_positions(observation: Dictionary) -> Array[Dictionary]:
	var positions: Array[Dictionary] = []
	for fighter: Dictionary in observation["operatives"]:
		if fighter["incapacitated"] or not fighter["deployed"]:
			continue
		positions.append({"uid": fighter["uid"], "name": fighter["name"],
			"side": "own" if fighter["side"] == observation["side"] else "enemy", "pos": _compact_position(fighter["pos"]),
			"apl":fighter.get("effective_apl",fighter["apl_base"]),"ready": fighter["ready"], "wounds": fighter["wounds_cur"], "order": fighter["order"], "guard": fighter["guard_active"]})
	return positions


static func _compact_position(pos: Vector2) -> Array[float]:
	return [snappedf(pos.x, 0.01), snappedf(pos.y, 0.01)]


static func _public_reply_details(details: Array) -> Array[Dictionary]:
	var summary: Array[Dictionary] = []
	for detail: Dictionary in details.slice(0, 4):
		var entry := {}
		for field: String in ["uid", "name", "window", "kind", "weapon_id", "damage", "kill_pressure", "attack_count"]:
			var value = detail.get(field)
			if typeof(value) in [TYPE_STRING, TYPE_BOOL, TYPE_INT, TYPE_FLOAT]:
				entry[field] = value
		if not entry.is_empty():
			if detail.get("landing") is Vector2:
				var pos: Vector2 = detail["landing"]
				entry["landing"] = [snappedf(pos.x, 0.01), snappedf(pos.y, 0.01)]
			summary.append(entry)
	return summary


func _pick(input: Dictionary, revision: String, key: String, fallback: String, now_ms: int, timeout_ms := TIMEOUT_MS, allow_single := false) -> Dictionary:
	var clock := Time.get_ticks_msec() if now_ms < 0 else now_ms
	var ids: Array = input["candidates"].map(func(option): return option["id"])
	var patch_ids: Array = input.get("win_plan_options", []).map(func(option): return option["id"])
	if not _pending.is_empty():
		if _pending["key"] == key:
			if _pending["revision"] != revision or _pending["ids"] != ids or _pending["patch_ids"] != patch_ids:
				return _finish_request(fallback, "stale_revision", clock)
			return _poll_request(input, fallback, clock)
		_clear_request()
	if _used.has(key) or (ids.size() < 2 and not allow_single) or not is_instance_valid(_model) or not _model.is_enabled():
		return _selection(fallback, "local", "model_limit" if _used.has(key) else "offline")

	_used[key] = true
	_pending = {"key": key, "revision": revision, "started": clock, "real_clock": now_ms < 0,
		"limit": clock + 2 * timeout_ms + RETRY_EXTRA_MS, "timeout": timeout_ms,
		"ids": ids, "patch_ids": patch_ids, "history": []}
	return _launch_attempt(input, fallback, clock)


func _launch_attempt(input: Dictionary, fallback: String, clock: int, backup := false) -> Dictionary:
	_request_serial += 1
	var id := "%s-%d" % [_pending["key"], _request_serial]
	var timeout := mini(_pending["timeout"], int(_pending["limit"]) - clock)
	var history: Array = _pending["history"]
	var request := input.duplicate()
	request["request_id"] = id
	request["_transport"] = {"timeout_ms": timeout, "backup": backup,
		"expand_output": not backup and not history.is_empty() and history[-1]["code"] == "truncated_response"}
	_pending["id"] = id
	_pending["attempt_started"] = clock
	_pending["deadline"] = clock + timeout
	_pending["provider"] = _model.active_provider(backup) if _model.has_method("active_provider") else ""
	if not _model.request_decision(request, _receive.bind(id)):
		var diagnostics := {}
		_record_attempt("request_failed", 0, diagnostics)
		if _can_try_backup(clock):
			return _launch_attempt(input, fallback, clock, true)
		return _finish_request(fallback, "request_failed", clock, diagnostics)
	return {"status": "waiting"}


func _poll_request(input: Dictionary, fallback: String, clock: int) -> Dictionary:
	var history: Array = _pending["history"]
	if _pending.has("retry_at"):
		if clock + RETRY_MIN_WINDOW_MS > int(_pending["limit"]):
			return _finish_request(fallback, history[-1]["code"], clock, _pending["last_diagnostics"])
		if clock < int(_pending["retry_at"]):
			return {"status": "waiting"}
		_pending.erase("retry_at")
		return _launch_attempt(input, fallback, clock)
	var received := int(_reply.get("received_at_ms", clock))
	var deadline: int = _pending["deadline"]
	if _reply.is_empty() and clock < deadline:
		return {"status": "waiting"}
	var diagnostics: Dictionary = _reply.get("diagnostics", {}).duplicate()
	var code := "timeout"
	var decision: Variant = null
	if not _reply.is_empty() and received <= deadline:
		code = str(_reply.get("code", "network"))
		if _reply.get("ok", false):
			decision = _reply.get("decision")
			var rejection := _decision_rejection(decision, _pending["id"], _pending["ids"], _pending["patch_ids"])
			code = "ok" if rejection.is_empty() else "invalid_reply"
			if not rejection.is_empty():
				diagnostics["stage"] = rejection
	_pending.erase("id")
	_reply.clear()
	_model.cancel()
	_record_attempt(code, maxi(0, mini(received, deadline) - int(_pending["attempt_started"])), diagnostics)
	if code == "ok":
		return _finish_request(decision["candidate_id"], code, clock, diagnostics, decision)
	if _can_try_backup(clock):
		return _launch_attempt(input, fallback, clock, true)
	var retry_at := clock + maxi(RETRY_DELAY_MS, int(diagnostics.get("retry_after_ms", 0)))
	if history.size() == 1 and _retryable(code) and retry_at + RETRY_MIN_WINDOW_MS <= int(_pending["limit"]):
		_pending["retry_at"] = retry_at
		_pending["last_diagnostics"] = diagnostics
		return {"status": "waiting"}
	return _finish_request(fallback, code, clock, diagnostics)


func _can_try_backup(clock: int) -> bool:
	return _pending["provider"] == "claude" and _pending["history"].size() == 1 \
		and clock + RETRY_MIN_WINDOW_MS <= int(_pending["limit"]) \
		and _model.has_method("backup_available") and _model.backup_available()


func _record_attempt(code: String, elapsed_ms: int, diagnostics: Dictionary) -> void:
	var attempt := {"code": code, "elapsed_ms": elapsed_ms}
	var provider: String = _pending["provider"]
	if not provider.is_empty():
		attempt["provider"] = provider
		diagnostics["provider"] = provider
	_pending["history"].append(attempt)


static func _retryable(code: String) -> bool:
	return code in ["network", "timeout", "invalid_reply", "invalid_response", "truncated_response",
		"http_408", "http_425", "http_429"] or code.begins_with("http_5")


func _finish_request(id: String, code: String, clock: int, diagnostics: Dictionary = {}, decision: Dictionary = {}) -> Dictionary:
	var model := code == "ok"
	var result := _selection(id, "model" if model else "local", code, decision.get("reason", ""),
		maxi(0, clock - int(_pending["started"])), diagnostics)
	result["attempts"] = _pending["history"]
	if decision.has("win_plan_id"):
		result["win_plan_id"] = decision["win_plan_id"]
	_clear_request()
	return result


func _receive(reply: Dictionary, request_id: String) -> void:
	if _pending.get("id", "") == request_id and _reply.is_empty():
		_reply = reply.duplicate(true)
		if _pending["real_clock"]:
			_reply["received_at_ms"] = Time.get_ticks_msec()


func _decision_rejection(data: Variant, request_id: String, ids: Array, patch_ids: Array) -> String:
	if typeof(data) != TYPE_DICTIONARY or data.size() != (5 if data.has("win_plan_id") else 4):
		return "decision_schema"
	var version = data.get("schema_version")
	var id = data.get("request_id")
	var candidate = data.get("candidate_id")
	var reason = data.get("reason")
	if typeof(version) not in [TYPE_INT, TYPE_FLOAT] or version != 1:
		return "decision_version"
	if typeof(id) != TYPE_STRING or id != request_id:
		return "decision_request_id"
	if typeof(candidate) != TYPE_STRING or candidate not in ids:
		return "decision_candidate"
	if typeof(reason) != TYPE_STRING or reason.strip_edges().is_empty() or reason.length() > 160:
		return "decision_reason"
	if data.has("win_plan_id") and (not data["win_plan_id"] is String or data["win_plan_id"] not in patch_ids):
		return "decision_win_plan"
	return ""


func _selection(id: String, source: String, code: String, reason := "", elapsed := -1, diagnostics: Dictionary = {}) -> Dictionary:
	print_verbose("AI decision source=%s status=%s" % [source, code])
	return {"status": "ready", "id": id, "source": source, "code": code, "reason": reason, "elapsed_ms": elapsed,
		"diagnostics": diagnostics}
