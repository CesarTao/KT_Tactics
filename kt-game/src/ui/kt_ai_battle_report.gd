extends RefCounted
## Per-match Markdown decision summaries with an append-only execution history.

const ACTION_NAMES := {
	"move": "移动", "reposition": "转移", "dash": "冲刺", "charge": "冲锋", "fall_back": "后撤", "barricade_move": "与掩体移动",
	"secure": "占领", "operate_hatch": "操作舱门", "breach": "破拆", "breach_fast": "快速破拆", "breach_charge": "破拆炸药",
	"end": "结束激活", "shoot": "射击", "fight": "近战",
	"activate": "激活", "unique": "特殊行动", "target_action": "目标行动", "guard": "戒备",
	"firefight_ploy": "交战计谋", "strategy_ploy": "战略计谋", "scrambler": "先进全相干扰器", "pass_strategy": "跳过战略行动",
	"smoke": "投掷烟雾弹",
}
const MODEL_STATUS := {
	"only_plan": "唯一候选", "clear_gain": "得分明显领先且风险低", "routine_position": "同一特工的常规走位",
	"ok": "通过校验", "offline": "本地评估", "model_limit": "已达该决策请求上限", "timeout": "模型超时，改用本地候选",
	"invalid_reply": "回复无效，改用本地候选", "stale_revision": "局面已变化，改用本地候选",
	"invalid_response": "服务未返回可解析的决定，改用本地候选", "truncated_response": "模型达到输出上限且决定不完整，改用本地候选",
	"model_refusal": "模型拒绝生成决定，改用本地候选", "network": "模型连接失败，改用本地候选",
	"request_failed": "请求未能启动，改用本地候选", "http_401": "模型鉴权失败，改用本地候选",
	"counteract": "反应激活采用本地方案",
}
const MODEL_DIAGNOSTICS := {
	"provider": "模型服务",
	"stage": "阶段", "http_status": "HTTP", "transport_result": "传输结果", "finish_reason": "结束原因",
	"response_bytes": "响应字节", "content_type": "正文类型", "content_chars": "正文字数", "content_format": "正文格式",
	"output_budget": "输出预算", "prompt_tokens": "输入 token", "completion_tokens": "输出 token", "reasoning_tokens": "思考 token",
	"retry_after_ms": "服务建议重试等待 ms",
}

var directory := "res://build/ai-reports" if FileAccess.file_exists("res://project.godot") else "user://ai-reports"
var path := ""
var _file: FileAccess
var _header := ""
var _enabled := false
var _ended := false
var _sequence := 0
var _model_decisions := 0
var _model_valid := 0
var _model_recovered := 0
var _live_engine: WeakRef


func stop() -> void:
	var previous: KTEngine = _live_engine.get_ref() if _live_engine != null else null
	if previous != null and previous.rule_event.is_connected(_record_rule_event):
		previous.rule_event.disconnect(_record_rule_event)
	_live_engine = null
	_file = null
	_enabled = false


func start(engine: KTEngine) -> void:
	stop()
	path = ""
	_header = ""
	_ended = false
	_sequence = 0
	_model_decisions = 0
	_model_valid = 0
	_model_recovered = 0
	_enabled = engine.state["mode"] == "ai"
	if not _enabled:
		return
	_live_engine = weakref(engine)
	engine.rule_event.connect(_record_rule_event)
	var state := engine.state
	var side := "B" if state["human_side"] == "A" else "A"
	var date := Time.get_datetime_string_from_system().replace("T", " ")
	var human: String = state["human_side"]
	_header = "# AI 战报\n\n- 地图  %s（%s）\n- 主任务  %s\n- 玩家方  %s（%s）\n- 电脑方  %s（%s）\n- 开始时间  %s\n\n## 对局时间线\n\n" % [
		_plain(state["map"]["name"]), _plain(state["map"]["id"]), "%d · %s"%[state["season"],engine.mission_title()], _plain(state["sides"][human]["name"]), human,
		_plain(state["sides"][side]["name"]), side, date]


func note(engine: KTEngine, title: String, summary: String, details: Array = [], tp := -1) -> void:
	if not _enabled:
		return
	if _file == null and not _open():
		return
	var turn := int(engine.state["tp"]) if tp < 0 else tp
	_sequence += 1
	_file.store_line("- **#%03d · TP%d · %s**  %s" % [_sequence, turn, _plain(title), _plain(summary)])
	for detail in details:
		_file.store_line("  - " + _plain(detail))
	_file.flush()


func _record_rule_event(message: String, tp: int) -> void:
	var engine: KTEngine = _live_engine.get_ref()
	if engine != null:
		note(engine, "规则事件", message, [], tp)


func operation(engine: KTEngine, side: String, title: String, summary: String, details: Array = [], tp := -1) -> void:
	if not _enabled or side not in ["A", "B"]:
		return
	var actor := "AI" if engine.is_ai_side(side) else "玩家"
	note(engine, "%s%s" % [actor, title], "[%s] %s" % [side, summary], details, tp)


func model_choice(engine: KTEngine, title: String, result: Dictionary) -> void:
	if not _enabled or not result.has("id"):
		return
	var code: String = result["code"]
	var source := "模型建议" if result["source"] == "model" else "本地策略"
	var reason: String = result.get("reason", "")
	var details: Array = [reason] if not reason.is_empty() else []
	if result.has("op_id"):
		details.append("主要行动 %s" % KTEngine.PRIMARY_OP_NAMES.get(result["op_id"], result["op_id"]))
	if result.get("elapsed_ms", -1) >= 0:
		details.append("模型等待 %d ms" % result["elapsed_ms"])
	var attempts: Array = result.get("attempts", [])
	if not attempts.is_empty():
		var timings := PackedStringArray()
		for attempt: Dictionary in attempts:
			var provider: String = attempt.get("provider", "")
			var result_label: String = attempt["code"] if provider.is_empty() else "%s %s" % [provider, attempt["code"]]
			timings.append("%s（%d ms）" % [result_label, attempt["elapsed_ms"]])
		details.append("请求尝试 · " + " → ".join(timings))
		if code != "stale_revision":
			_model_decisions += 1
			_model_valid += int(code == "ok")
			_model_recovered += int(code == "ok" and attempts.size() > 1)
	var diagnostics: Dictionary = result.get("diagnostics", {})
	var fields := PackedStringArray()
	for key: String in MODEL_DIAGNOSTICS:
		if diagnostics.has(key):
			fields.append("%s %s" % [MODEL_DIAGNOSTICS[key], diagnostics[key]])
	if not fields.is_empty():
		details.append("模型诊断 · " + " · ".join(fields))
	note(engine, title, "%s · %s · %s" % [source, result["id"], MODEL_STATUS.get(code, code)], details)


func match_plan(engine: KTEngine, result: Dictionary) -> void:
	if not result.get("match_plan_changed", false):
		return
	var plan: Dictionary = result["intent"]["match_plan"]
	var previous: String = result.get("previous_plan_id", "")
	var details: Array = ["预计关键 %s · 战术 %s · 击杀 %s（等级 %s）· 主要行动加分 %s · 合计 %s · 预计分差 %s" % [
		plan.get("key", 0), plan.get("tac", 0), plan.get("kill", 0), plan.get("kill_grade", 0),
		plan.get("primary_bonus", 0), plan.get("total", 0), plan.get("margin", 0)]]
	if not previous.is_empty():
		details.append("原计划 %s" % previous)
	var reason: String = result.get("reason", "")
	if not reason.is_empty():
		details.append(reason)
	var route_reason: String = plan.get("reason", "")
	if not route_reason.is_empty():
		details.append(route_reason)
	var roles: Dictionary = plan.get("roles", {})
	for uid: String in roles:
		var role: Dictionary = roles[uid]
		var assignments := PackedStringArray([str(role.get("kind", ""))])
		if role.get("stage") == "relieve":
			assignments.append("提前补位 " + str(role.get("cover_for","")))
		elif role.get("stage") == "approach":
			assignments.append("预计 %d 次激活接近" % role.get("eta",2))
		if role.get("retained",false):
			assignments.append("延续任务")
		for field: String in ["objective_id", "target_uid", "passage_id"]:
			if not str(role.get(field, "")).is_empty():
				assignments.append(str(role[field]))
		for secondary: Dictionary in role.get("secondary_roles", []):
			assignments.append("兼任 %s %s" % [secondary.get("kind", ""), secondary.get("target_uid",
				secondary.get("passage_id", secondary.get("objective_id", "")))])
		details.append("%s · %s" % [engine.get_op(uid).get("name", uid), " · ".join(assignments)])
	var source := "模型建议" if result["source"] == "model" else "本地策略"
	note(engine, "对局计划", "%s · %s · %s" % [source, plan["id"], _priority_text(plan["priority"])], details)


func cp_choice(engine: KTEngine, action: Dictionary, applied: bool) -> void:
	var budget: Dictionary = action.get("cp_budget", {})
	if budget.is_empty():
		return
	var label: String = budget.get("detail", "")
	var details := ["己方已用 %s 项 · 对手已用 %s 项 · 本轮目标至少 %s 项 · CP %s → %s" % [
		budget.get("own_ploys", 0), budget.get("enemy_ploys", 0), budget.get("minimum_ploys", 0),
		budget.get("cp_before", 0), budget.get("cp_after", 0)]]
	if not label.is_empty():
		details.append(label)
	note(engine, "战略 CP 决策", "%s · %s" % [action_text(action), "已执行" if applied else "提交失败"], details)


static func _urgency_details(result: Dictionary) -> Array:
	var lines := []
	if not result.has("urgency_threshold"):
		return lines
	var highest := {}
	var passed := 0
	for plan: Dictionary in result.get("candidates",[]) + result.get("omitted",[]):
		if plan.get("postponed",false) and (highest.is_empty() or plan["score"] > highest["score"]):
			highest = plan
		var review: Dictionary = plan.get("review",{})
		if review.is_empty():
			continue
		passed += int(review["passed"])
		var comparison := "无非紧急备选"
		if review.has("alternative"):
			comparison = "同人最佳非紧急方案 %s %.2f" % [review["category"],review["alternative"]]
		lines.append("同人复核 %s %s · 紧迫 %.2f · 总分 %.2f · %s · %s" % [
			plan["id"],plan["uid"],plan["urgency_score"],plan["score"],comparison,"通过" if review["passed"] else "未通过"])
	var state := "未触发，全队比总分" if lines.is_empty() else ("全部未通过，恢复全队比总分" if passed == 0 else "触发，%d 个方案通过" % passed)
	lines.push_front("紧迫性阈值 %.2f · %s" % [result["urgency_threshold"],state])
	if not highest.is_empty():
		lines.append("推迟的最高分方案 %s %s · %s · 总分 %.2f" % [highest["id"],highest["uid"],highest["category"],highest["score"]])
	return lines


func activation_choice(engine: KTEngine, result: Dictionary) -> void:
	var choice: Dictionary = result.get("choice", {})
	if choice.is_empty():
		note(engine, "激活规划", "未找到可评估的激活方案")
		return
	model_choice(engine, "激活决策来源", result)
	match_plan(engine, result)
	var details: Array = []
	var intent: Dictionary = result.get("intent", {})
	details.append("本轮优先级 %s · TP %s" % [_priority_text(intent.get("priority", "")), intent.get("tp", engine.state["tp"])])
	var usage: Dictionary = result.get("memo_usage",{})
	if not usage.is_empty():
		var fields := PackedStringArray()
		for layer: String in ["response","pair","routes","path","ray"]:
			var hits: int = usage.get(layer+"_hit",0)
			var total: int = hits+int(usage.get(layer+"_miss",0))
			if total > 0:
				var label: String = {"response":"完整回应","pair":"单人回应","routes":"路线集","path":"路径验证","ray":"射线"}[layer]
				fields.append("%s %d/%d" % [label,hits,total])
		details.append("缓存命中 · %s · 未命中计算耗时（含子调用）回应 %.0f ms、单人 %.0f ms、路线 %.0f ms" % [
			" · ".join(fields),usage.get("response_usec",0)/1000.0,usage.get("pair_usec",0)/1000.0,usage.get("routes_usec",0)/1000.0])
	var candidates: Array = result.get("candidates", [])
	if not candidates.is_empty():
		var local_top: Dictionary = candidates[0]
		var search: Dictionary = local_top.get("search",{})
		if not search.is_empty():
			details.append("行动链生成 %d · 初筛保留 %d · 精评 %d · 可选 %d" % [search["generated"],search["retained"],search["evaluated"],candidates.size()])
		details.append_array(_urgency_details(result))
		for skipped: Dictionary in result.get("omitted",[]):
			details.append("%s · %s %s · %s · 评分 %.2f" % [skipped["reason"],skipped["id"],skipped["uid"],skipped["category"],skipped["score"]])
		var rank := candidates.map(func(candidate): return candidate["id"]).find(choice["id"])
		details.append("本地首选 %s · 实际采用 %s（本地第 %d 名）· 分差 %+.2f" % [
			local_top["id"], choice["id"], rank + 1, float(choice["score"]) - float(local_top["score"])])
	for candidate: Dictionary in candidates:
		var actor := engine.get_op(candidate["uid"])
		var steps := PackedStringArray()
		for action: Dictionary in candidate["steps"]:
			steps.append(action_text(action))
		if steps.is_empty():
			steps.append("原地结束激活")
		details.append("%s %s · %s · %s · 目标 %s · 落点 %s · 预计净 VP %.2f · 评分 %.2f · 风险 %.2f" % [
			"已选" if candidate["id"] == choice["id"] else "候选", candidate["id"], actor.get("name", candidate["uid"]),
			" → ".join(steps), candidate["goal"], candidate["landing"], candidate["vp"], candidate["score"], candidate["risk"]])
		if candidate.get("conditional", false):
			details.append("包含待结算分支，激活后按实况重算")
		var components := _score_details(candidate)
		if not components.is_empty():
			details.append(components)
		for reply: Dictionary in candidate.get("risk_details", []).slice(0, 3):
			details.append("回应 %s" % _reply_text(reply))
		if not candidate.get("coverage", {}).is_empty():
			details.append("回应搜索 %s" % _reply_text(candidate["coverage"], false))
	note(engine, "激活规划", "%d 个方案 · 本地搜索 %d ms · %s" % [
		result.get("candidates", []).size(), result.get("planning_ms", 0), choice["label"]], details)


static func _reply_text(reply: Dictionary, limit_fields := true) -> String:
	if reply.get("window") == "vox":
		return "%s 需先获得通讯加成" % reply["uid"]
	var fields := PackedStringArray()
	for field: String in reply:
		if not limit_fields or field in ["uid", "name", "window", "kind", "weapon_id", "landing", "route",
				"first_route", "terrain_target", "attack_count", "damage", "kill_pressure"]:
			fields.append("%s %s" % [field, reply[field]])
	return " · ".join(fields)


func activation_step(engine: KTEngine, op: Dictionary, action: Dictionary, audit: Dictionary, intent: Dictionary) -> void:
	var details: Array = []
	var goal: String = audit.get("objective", "")
	if not goal.is_empty():
		details.append("目标 %s · TP 优先级 %s" % [goal, intent.get("priority", "本地默认")])
	var plan: Dictionary = audit.get("plan", {})
	if not plan.is_empty():
		var ranked: Array = plan["candidates"].filter(func(candidate): return candidate.has("response_risk"))
		ranked.sort_custom(func(a, b): return a["score"] > b["score"])
		for candidate: Dictionary in ranked.slice(0, 3):
			details.append("评估 %s · 评分 %.2f · 即时风险 %.2f · 后续风险 %.2f · 可占领 %s" % [
				action_text(candidate["action"]), candidate["score"], candidate["immediate_risk"], candidate["response_risk"], "是" if candidate["secures"] else "否"])
	var remaining: Dictionary = audit.get("remaining",{})
	if not remaining.is_empty():
		details.append("%s · 余 %d AP · 原地风险 %.2f · 原地阵亡约 %.0f%% · 比较 %d 项" % [
			"战后复核" if remaining["post_combat"] else "后续行动复核",remaining["ap"],remaining["risk"],100.0*remaining["loss"],remaining["evaluated"]])
	if audit.has("end_reason"):
		details.append(audit["end_reason"])
	var tactical: Dictionary = audit.get("tactical", {})
	if not tactical.is_empty():
		details.append("投影落点 %s · 预计净 VP %.2f · 风险 %.2f" % [tactical["landing"], tactical["vp"], tactical["risk"]])
	if audit.get("replanned", false):
		details.append("已按最新实况重新规划 · %s" % audit.get("replan_reason", "先前行动链需要复核"))
		var components := _score_details(tactical)
		if not components.is_empty():
			details.append(components)
		for reply: Dictionary in tactical.get("risk_details", []).slice(0, 3):
			details.append("重规划回应 %s" % _reply_text(reply))
		if not tactical.get("coverage", {}).is_empty():
			details.append("重规划搜索 %s" % _reply_text(tactical["coverage"], false))
	if audit.has("baseline"):
		details.append("原方案 " + action_text(audit["baseline"]))
	for hatch in audit.get("hatches", []).slice(0, 6):
		details.append("舱门 " + str(hatch))
	note(engine, "行动计划", "%s（%s，剩余 %d AP） · %s" % [op["name"], op["uid"], op["ap_left"], action_text(action)], details)


static func _priority_text(value: String) -> String:
	return {"objectives": "争夺目标点", "hunt": "寻求击杀", "protect": "保护携带者"}.get(value, "本地默认")


static func _score_details(plan: Dictionary) -> String:
	var score: Dictionary = plan.get("score_components", {})
	var risk: Dictionary = plan.get("risk_components", {})
	var parts := PackedStringArray()
	if plan.has("base_score"):
		parts.append("基础 %.2f · 紧迫 %.2f%s · 预计余 %d AP" % [plan["base_score"],plan["urgency_score"],"（可推迟）" if plan["deferred"] else "",plan.get("ap_left",0)])
	for vox: Dictionary in plan.get("vox_options",[]):
		parts.append("潜在通讯 %s → %s · %d APL · %s · 预计伤害 %.1f · 条件击倒 %.0f%% · %s" % [
			vox["source"],vox["uid"],vox["apl"],vox["kind"],vox["damage"],100.0*vox["kill"],
			"后续权重 %.2f" % vox["weight"] if vox.has("weight") else "备选未计入"])
	if not score.is_empty():
		parts.append("评分拆解 · 得分 %+.2f · 交战 %+.2f · 走位与姿态 %+.2f · 风险扣分 %+.2f" % [
			score.get("vp", 0.0), score.get("combat", 0.0), score.get("position", 0.0), score.get("risk", 0.0)])
		if plan.has("future_zone"):
			var zone: Dictionary = plan["future_zone"]
			parts.append("后续射击/机动射击/冲锋/近战 %d/%d/%d/%d · 准备收益 %+.2f" % [zone["shoot"].size(),zone["mobile_shot"].size(),zone["charge"].size(),zone["fight"].size(),score["opportunity"]])
		var action_cost: float = score.get("actions", 0.0)
		if plan.has("map_analysis"):
			var m: Dictionary = plan["map_analysis"]
			parts.append("地图 · %s · 路线推进 %+.2f · 布局 %+.2f · 预计射线/冲锋目标 %d/%d · 直接/机动威胁 %d/%d · 支援 %d" % [
				m["area"], m["progress"], m["value"], m["targets"], m["charge"], m["direct"], m["mobile"], m["support"]])
			if not m.get("swing","").is_empty():
				parts.append("可改变争夺的目标 %s · 未计自身的预计 APL 差 %+d" % [m["swing"],m["apl_margin"][m["swing"]]])
		if not is_zero_approx(action_cost):
			parts.append("行动成本 %+.2f" % action_cost)
		if score.has("access"):
			parts.append("通路收益 %+.2f" % score["access"])
		if score.has("elimination"):
			parts.append("剩余战力净值 %+.2f" % score["elimination"] if plan.has("exchange") else "消灭威胁收益 %+.2f" % score["elimination"])
		if plan.has("exchange"):
			var trade: Dictionary = plan["exchange"]
			parts.append("交换预估 · 击倒 %.2f 人 · 自身损失 %.0f%% · 双方击杀分变化 %+.2f / %+.2f · 回应额外送出主宰 %.2f VP" % [
				trade["kills"],trade["loss"] * 100.0,trade["kill_vp"],trade["enemy_kill_vp"],trade["enemy_tokens_vp"]])
		if score.has("survival"):
			parts.append("近战后损失特工风险 %+.2f" % score["survival"])
	var smoke: Dictionary = plan.get("smoke_forecast", {})
	if not smoke.is_empty():
		parts.append("烟雾保护 %s（%s） · 射击威胁降低 %.2f" % [
			smoke["uid"], "交战" if smoke["order"] == "engage" else "隐匿", smoke["saved"]])
	var conflict: Dictionary = plan.get("friendly_landing", {})
	if not conflict.is_empty():
		parts.append("占用队友 %s 的推进落点 · %+.2f" % [conflict["uid"], -float(conflict["cost"])])
	var delay: Dictionary = plan.get("delay_forecast", {})
	if not delay.is_empty():
		parts.append("可让 %s 晚一手交战 · 假设 %s 先行动 · 风险 %.2f → %.2f · %+.2f" % [
			delay["uid"], delay["enemy_uid"], delay["now"], delay["later"], delay["bonus"]])
	var access: Dictionary = plan.get("access", {})
	if not access.is_empty():
		parts.append("%s %s" % ["关门" if access.get("close", false) else "开路", access["passage_id"]])
		if access.get("close", false):
			parts.append("隔断射线收益 %+.2f" % access.get("protection", 0.0))
		for beneficiary: String in ["friendly", "enemy"]:
			var route: Dictionary = access.get(beneficiary, {})
			if not route.is_empty():
				parts.append("%s %s → %s · TP%d · 预计节省 %.1f AP" % [
					"己方" if beneficiary == "friendly" else "对手", route["uid"], route["objective_id"],
					route["tp"], route["estimated_ap_saved"]])
	var shot: Dictionary = plan.get("attack_forecast", {})
	var denial: Dictionary = plan.get("enemy_mission_forecast", {})
	if not denial.is_empty():
		parts.append("对手公开任务预估 %.2f → %.2f VP" % [denial["before"], denial["after"]])
	if plan.get("rescue",false):
		parts.append("生存规划")
	if plan.has("link"):
		parts.append("侧向支援 %s %+.2f" % [plan["link"]["id"],plan["link"]["value"]])
	var urgency: Dictionary = plan.get("activation_urgency", {})
	if not urgency.is_empty():
		parts.append("激活紧迫性 %+.2f · 延后风险 %.2f · 现在行动风险 %.2f · 威胁 %s" % [
			urgency["bonus"], urgency["wait_risk"], urgency["act_risk"], urgency["enemy_uid"]])
	var next_tp: Dictionary = plan.get("next_tp_forecast", {})
	if not next_tp.is_empty():
		parts.append("TP%d 跨轮威胁 · 失去先手 %.0f%%（无卡 %.0f%%）· 后手风险 %.2f · 先手插入风险 %.2f · 评分 %+.2f · %s" % [
			next_tp["tp"], float(next_tp["lose_initiative"]) * 100.0, float(next_tp["lose_without_cards"]) * 100.0,
			next_tp["risk_if_lost"], next_tp["risk_if_won"], next_tp["score_adjustment"], next_tp["threat_uid"]])
		if next_tp.get("conflict",0.0) > 0:
			parts.append("与 %s 争用首激活 · 额外压力 %.2f" % [next_tp["first_rival"],next_tp["conflict"]])
		if next_tp.get("repeat_attacker", false):
			parts.append("同一名敌人可能在连续两个转折点出手")
	if not shot.is_empty():
		for uid: String in shot.get("targets",{shot["target_uid"]:shot["kill_probability"]}):
			if shot.get("expected",{}).has(uid):
				parts.append("预计 %s 损失 %.2f 耐伤" % [uid,shot["expected"][uid]])
			parts.append("射击击倒 %s 约 %.0f%%" % [uid,100.0*float(shot.get("targets",{}).get(uid,shot["kill_probability"]))])
		if int(shot.get("samples",0)) > 0:
			parts.append("%d 次采样" % shot["samples"])
	var melee: Dictionary = plan.get("melee_forecast", {})
	if not melee.is_empty():
		parts.append("近战预估 · %s · %d 次结算采样" % [melee["target_uid"], melee["samples"]])
		if melee.has("received"):
			parts.append("近战预计敌方损失 %.2f · 己方损失 %.2f 耐伤" % [melee["damage"],melee["received"]])
		for kind: String in melee["outcomes"]:
			var outcome: Dictionary = melee["outcomes"][kind]
			var label: String = {"target_down": "击倒目标", "both_up": "双方存活", "actor_down": "己方阵亡", "both_down": "双方倒下"}[kind]
			parts.append("%s %.0f%% · 己方余 %.1f 耐伤 · 后续风险 %.2f" % [label,
				float(outcome["probability"]) * 100.0, outcome["own_hp"], outcome["reply_risk"]])
			var continuation: Dictionary = outcome.get("continuation", {})
			if not continuation.is_empty():
				var detail := " %s（击倒约 %.0f%%）" % [continuation["target_uid"],100*continuation["chance"]] if continuation.has("chance") else ""
				parts.append("若此结果发生，可接 %s%s" % [ACTION_NAMES.get(continuation["kind"], continuation["kind"]), detail])
	var dominate: Dictionary = plan.get("dominate_forecast", {})
	if not dominate.is_empty():
		parts.append("《主宰》TP%d 结算预估 · 己方 %.2f → %.2f VP · 对手 %.2f → %.2f VP" % [dominate["tp"],
			dominate["own_before"], dominate["own_after"], dominate["enemy_before"], dominate["enemy_after"]])
		for uid: String in dominate["carriers"]:
			parts.append("%s 保住标记的机会约 %.0f%%" % [uid, float(dominate["carriers"][uid]) * 100.0])
	var follow: Dictionary = plan.get("follow_up", {})
	if not follow.is_empty():
		if follow.has("before_response"):
			parts.append("回应前净 VP %+.2f → 推演后 %+.2f%s" % [follow["before_response"],follow["after_response"],
				"（战斗结果加权，列出代表分支）" if follow.get("sampled_combat",false) else ""])
		var reply: String = {"attack": "攻击", "objective": "争点", "idle": "无已知直接威胁", "none": "己方继续"}.get(follow["reply"], "")
		parts.append("TP 末推演 %+.2f · 对方回应 %s %s · 后续 %s %s · 预计净 VP %+.2f" % [
			score["follow_up"], reply, follow.get("reply_goal", ""), follow["uid"], follow["goal"], follow["net_vp"]])
		for branch: Dictionary in follow.get("branches", []):
			var gain: Dictionary = branch["key_gain"]
			var line := PackedStringArray()
			for step: Dictionary in branch["sequence"]:
				line.append("%s→%s" % [step["uid"], step["goal"]])
			var response: String = {"attack": "攻击", "objective": "争点", "idle": "等待", "none": "己方继续"}[branch["reply"]]
			parts.append("%s %s %s · %s · 预计关键行动 A+%d B+%d · 净变化 %+.2f" % [
				branch["enemy_uid"], response, branch["reply_goal"] if branch["reply"] == "objective" else branch["victim"],
				"、".join(line), gain["A"], gain["B"], branch["net_vp"]])
	if plan.has("coordination"):
		parts.append("接续 %s 争夺 %s · %+.2f" % [plan["coordination"]["from"], plan["coordination"]["goal"], score["coordination"]])
	if plan.get("forced_hold", false):
		parts.append("当前候选无法解除重复留守")
	if not risk.is_empty():
		parts.append("风险构成 · 戒备 %.2f · 下一次回应 %.2f · 较晚回应 %.2f（权重 0.18）" % [
			risk["guard"], risk["next"], risk["later"]])
		parts.append("开门协同 %.2f · 通讯增量 %.2f" % [risk.get("gate",0.0),risk.get("vox",0.0)])
		if risk.has("melee"):
			parts.append("近战伤亡风险 %.2f" % risk["melee"])
	return " · ".join(parts)


func finish(engine: KTEngine) -> void:
	if _ended:
		return
	_ended = true
	if _model_decisions > 0:
		note(engine, "模型链路汇总", "有效回复 %d/%d（%.1f%%）· 重试恢复 %d · 本地回退 %d" % [
			_model_valid, _model_decisions, 100.0 * _model_valid / _model_decisions,
			_model_recovered, _model_decisions - _model_valid])
	note(engine, "对局结束", "最终比分 A %d VP，B %d VP" % [engine.get_total_vp("A"), engine.get_total_vp("B")])


func undo(engine: KTEngine) -> void:
	_ended = false
	note(engine, "撤回", "后续决策从恢复后的局面重新计算。以上记录保留供排查。")


func _open() -> bool:
	var folder := ProjectSettings.globalize_path(directory)
	var error := DirAccess.make_dir_recursive_absolute(folder)
	if error == OK:
		var stamp := Time.get_datetime_string_from_system().replace(":", "-")
		path = folder.path_join("AI-%s-%d.md" % [stamp, Time.get_ticks_usec()])
		_file = FileAccess.open(path, FileAccess.WRITE)
	if _file == null:
		_enabled = false
		path = ""
		push_warning("无法写入 AI 战报目录：" + folder)
		return false
	_file.store_string(_header)
	return true


static func action_text(action: Dictionary) -> String:
	var kind: String = action.get("kind", "")
	var title: String = ACTION_NAMES.get(action.get("move_type", kind), kind)
	if kind == "secure":
		title = KTEngine.Crit.ACTIONS[action.get("mission",1)]
		if action.get("destination") == "upload":
			title = "传输数据"
		elif action.has("destination") and action["destination"] != "compile":
			title += " → " + action["destination"]
	if kind == "operate_hatch":
		title = "关闭舱门" if action.get("close", false) else "打开舱门"
	var route: Array = action.get("waypoints", [])
	if not route.is_empty():
		var landing: Vector2 = route[-1]
		return "%s → (%.1f, %.1f)%s" % [title, landing.x, landing.y, "（传送）" if action.get("teleport", false) else ""]
	if kind == "smoke":
		var point: Vector2 = action["pos"]
		return "%s → (%.1f, %.1f) · 保护 %s" % [title, point.x, point.y, action.get("protected_uid", "")]
	var target: String = action.get("target_uid", action.get("target", action.get("objective_id", "")))
	var option: String = action.get("weapon", {}).get("name", action.get("weapon_id", action.get("ability_id", action.get("id", ""))))
	var pieces := PackedStringArray([title])
	if not option.is_empty():
		pieces.append(option)
	if not target.is_empty():
		pieces.append(target)
	return " · ".join(pieces)


static func _plain(value: Variant) -> String:
	return str(value).replace("\r", " ").replace("\n", " ").replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;") \
		.replace("\\", "\\\\").replace("*", "\\*").replace("[", "\\[").replace("]", "\\]").replace("`", "\\`")
