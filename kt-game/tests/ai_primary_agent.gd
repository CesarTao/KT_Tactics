extends SceneTree

const AI := preload("res://src/core/kt_ai_interface.gd")
const Agent := preload("res://src/core/kt_ai_decision_agent.gd")
const Report := preload("res://src/ui/kt_ai_battle_report.gd")
const Transport := preload("res://src/ui/kt_llm_chat_transport.gd")
const MAIN := preload("res://scenes/Main.tscn")
var failures := 0


class FakeModel:
	extends RefCounted
	var callbacks: Array[Callable] = []
	var requests: Array[Dictionary] = []
	var cancellations := 0

	func is_enabled() -> bool:
		return true

	func request_decision(input: Dictionary, callback: Callable) -> bool:
		requests.append(input.duplicate(true))
		callbacks.append(callback)
		return true

	func cancel() -> void:
		cancellations += 1

	func reply(id: String, index := 0, patch: Variant = null) -> void:
		var decision := {"schema_version": 1, "request_id": requests[index]["request_id"],
			"candidate_id": id, "reason": "比较测试候选"}
		if patch != null:
			decision["win_plan_id"] = patch
		callbacks[index].call({"ok": true, "decision": decision})

	func primary_id(primary: String, index := 0) -> String:
		for candidate: Dictionary in requests[index]["candidates"]:
			if candidate.get("primary_op", candidate["id"]) == primary:
				return candidate["id"]
		return ""


class LoopbackTransport extends "res://src/ui/kt_llm_chat_transport.gd":
	var endpoint: String

	func _configuration() -> Dictionary:
		return {"enabled": true, "endpoint": endpoint, "model": "local-test"}


class FailoverTransport extends "res://src/ui/kt_llm_chat_transport.gd":
	var selected := "claude"
	var deepseek_key := "separate-test-key"
	var requests: Array[Dictionary] = []
	var callbacks: Array[Callable] = []

	func is_enabled() -> bool:
		return true

	func _selected_provider() -> String:
		return selected

	func _deepseek_key() -> String:
		return deepseek_key

	func request_decision(input: Dictionary, callback: Callable) -> bool:
		requests.append({"input": input.duplicate(true), "config": _attempt_configuration(input)})
		callbacks.append(callback)
		return true


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# Start the timed HTTP fixture before the long synchronous planning cases.
	if OS.get_cmdline_user_args().has("--loopback"):
		await _test_loopback()
	_test_valid_reply()
	_test_fallbacks()
	_test_request_recovery()
	_test_provider_failover()
	_test_cancellation()
	_test_turn_planning()
	_test_decision_scope()
	_test_activation_decisions()
	_test_transport()
	_test_tactical_report()
	await _test_main_game()
	print("AI primary agent: %d failed" % failures)
	quit(1 if failures else 0)


func _setup(engine: KTEngine) -> void:
	engine.start_match("ai", "B", "dueller", "hardy", "tomb_world_01", {"A": "IMP-DW", "B": "IMP-AOD"})
	engine.auto_deploy_all()
	engine.state["phase"] = "STRATEGY"
	engine.state["turn_side"] = "A"
	engine.state["sides"]["A"]["tac_op"] = "dominate"
	engine.state["sides"]["B"]["tac_op"] = "private_tac"
	engine.state["sides"]["B"]["primary_op"] = "private_primary"
	engine.add_log("private_log")


func _test_valid_reply() -> void:
	var engine := KTEngine.new(457)
	_setup(engine)
	var fake := FakeModel.new()
	var agent := Agent.new(fake)
	var observer := AI.observe(engine, "A")
	_check(observer["window"] == "primary" and observer["commands"]["choose_primary"].has("kill"), "Observation exposes the TP1 primary window")
	var invalid := AI.command(observer, "", {"kind": "choose_primary", "op_id": "bad_choice"})
	_check(AI.submit(engine, "A", invalid)["code"] == "invalid_command", "The shared boundary rejects an unknown objective")
	var before := var_to_bytes(engine.state)
	var rng_before := engine.rng.state
	_check(agent.step(engine, "A", 100)["status"] == "waiting" and agent.step(engine, "A", 120)["status"] == "waiting"
		and fake.requests.size() == 1 and before == var_to_bytes(engine.state), "One request waits asynchronously without changing the board")
	var sent := JSON.stringify(fake.requests[0])
	_check(not sent.contains("private_") and sent.contains("dominate") and not fake.requests[0].has("revision"), "Request carries own task and filters opponent secrets and engine revision")
	var candidates: Array = fake.requests[0]["candidates"]
	_check(candidates.size() <= 6 and candidates.all(func(c): return c.get("primary_op", "") in ["tac", "kill"])
		and not fake.primary_id("tac").is_empty() and not fake.primary_id("kill").is_empty(),
		"Opening supplies bounded win routes for both Deathwatch primary choices")
	_check(fake.requests[0]["facts"].has("positions") and fake.requests[0].has("score")
		and candidates.all(func(c): return c.has("roles")), "Opening supplies public deployment, scores, and operative roles")
	fake.reply(fake.primary_id("kill"))
	_check(before == var_to_bytes(engine.state), "A network callback cannot directly execute a move or a decision")
	var reply := agent.step(engine, "A", 200)
	_check(reply["status"] == "committed" and reply["source"] == "model" and engine.state["sides"]["A"]["primary_op"] == "kill"
		and engine.state["turn_side"] == "B" and engine.state["sides"]["A"]["cp"] == 2 and engine.rng.state == rng_before,
		"Valid model reply submits once, hands over and spends no CP or RNG")
	_check(agent.intent_for(engine, "A").get("match_plan", {}).get("id") == fake.primary_id("kill"),
		"The locked primary and the stored winning route come from the same response")
	engine.state["turn_side"] = "A"
	_check(agent.plan_turn(engine, "A", 205)["source"] == "model" and fake.requests.size() == 1,
		"The opening selection supplies TP1 strategy intent without an extra model request")
	agent.cancel(true)
	_check(agent.intent_for(engine, "A").get("match_plan", {}).get("id") == fake.primary_id("kill"),
		"Changing model settings preserves an accepted in-match route")
	engine.state["turn_side"] = "B"
	fake.reply("tac")
	_check(agent.step(engine, "A", 210)["status"] == "inactive" and engine.state["sides"]["A"]["primary_op"] == "kill", "A duplicate reply cannot change the choice")


func _test_fallbacks() -> void:
	for mode: String in ["disabled", "invalid", "timeout", "network", "stale", "truncated"]:
		var engine := KTEngine.new(471)
		_setup(engine)
		var fake := FakeModel.new()
		var agent := Agent.new(null if mode == "disabled" else fake)
		var result := agent.step(engine, "A", 100)
		if mode == "stale":
			engine.state["sides"]["A"]["cp"] += 1
			fake.reply("kill")
			result = agent.step(engine, "A", 200)
		elif mode == "timeout":
			var deadline := 100 + Agent.TIMEOUT_MS
			agent.step(engine, "A", deadline)
			agent.step(engine, "A", deadline + Agent.RETRY_DELAY_MS)
			result = agent.step(engine, "A", deadline + Agent.RETRY_DELAY_MS + Agent.TIMEOUT_MS)
		elif mode != "disabled":
			var failure := {"ok": false, "code": "network"}
			if mode == "truncated":
				failure = _chat_fixture('{"schema_version":1,', "length")
			for index in range(2):
				if fake.callbacks.size() <= index:
					break
				if mode == "invalid":
					fake.reply("key", index)
				else:
					fake.callbacks[index].call(failure)
				result = agent.step(engine, "A", 200 + index * (Agent.RETRY_DELAY_MS + 10))
				if index == 0 and result["status"] == "waiting":
					agent.step(engine, "A", 200 + Agent.RETRY_DELAY_MS)
		_check(result["status"] == "committed" and result["source"] == "local"
			and engine.state["sides"]["A"]["primary_op"] in ["tac", "kill"], "%s uses a legal local fallback" % mode)
		if mode == "truncated":
			_check(result.get("code") == "truncated_response" and result.get("diagnostics", {}).get("finish_reason") == "length"
				and fake.requests.size() == 2 and Transport.chat_body("test", fake.requests[1])["max_tokens"] == 4096,
				"Truncation keeps diagnostics and retries exactly once with a larger output budget")
		elif mode == "invalid":
			_check(result.get("diagnostics", {}).get("stage") == "decision_candidate", "An out-of-list candidate is identified after JSON parsing")


func _test_request_recovery() -> void:
	var engine := KTEngine.new(487)
	_setup(engine)
	var fake := FakeModel.new()
	var agent := Agent.new(fake)
	agent.step(engine, "A", 100)
	var still_waiting := agent.step(engine, "A", 12_100)
	_check(still_waiting["status"] == "waiting" and fake.requests.size() == 1,
		"Primary selection waits beyond both old timeouts without dispatching again")
	if still_waiting["status"] != "waiting":
		return
	var primary := fake.primary_id("tac")
	fake.callbacks[0].call({"ok": false, "code": "http_503"})
	_check(agent.step(engine, "A", 12_200)["status"] == "waiting", "HTTP 503 can recover before local fallback")
	agent.step(engine, "A", 14_200)
	_check(fake.requests.size() == 2 and fake.requests[0]["request_id"] != fake.requests[-1]["request_id"],
		"A retry uses a fresh request ID")
	if fake.requests.size() != 2:
		return
	fake.reply(primary, 0)
	_check(agent.step(engine, "A", 14_300)["status"] == "waiting", "A late first-attempt reply cannot finish its retry")
	fake.reply(primary, 1)
	var result := agent.step(engine, "A", 25_200)
	_check(result["source"] == "model" and result["attempts"].size() == 2
		and result["attempts"][0]["code"] == "http_503", "The validated retry counts as a model reply with attempt history")

	_setup(engine)
	fake = FakeModel.new()
	agent = Agent.new(fake)
	agent.step(engine, "A", 100)
	fake.callbacks[0].call({"ok": false, "code": "http_401"})
	result = agent.step(engine, "A", 200)
	_check(result["source"] == "local" and result["code"] == "http_401" and fake.requests.size() == 1,
		"An authentication error falls back without retrying")


func _test_provider_failover() -> void:
	var engine := KTEngine.new(497)
	_setup(engine)
	var transport := FailoverTransport.new()
	var agent := Agent.new(transport)
	agent.step(engine, "A", 100)
	transport.callbacks[0].call({"ok": false, "code": "http_502"})
	var waiting := agent.step(engine, "A", 200)
	_check(waiting["status"] == "waiting" and transport.requests.size() == 2
		and transport.requests[0]["config"].get("provider") == "claude"
		and transport.requests[-1]["config"].get("provider") == "deepseek",
		"A Claude HTTP failure immediately sends the same decision to DeepSeek")
	if transport.requests.size() == 2:
		var input: Dictionary = transport.requests[1]["input"]
		transport.callbacks[1].call({"ok": true, "decision": {"schema_version": 1, "request_id": input["request_id"],
			"candidate_id": input["candidates"][0]["id"], "reason": "替代模型测试"}})
		var finished := agent.step(engine, "A", 300)
		_check(finished.get("source") == "model" and finished.get("diagnostics", {}).get("provider") == "deepseek"
			and finished.get("attempts", [])[0].get("provider") == "claude", "DeepSeek returns a validated decision with both providers recorded")
	var next_input := {"schema_version": 1, "candidates": [{"id": "a"}, {"id": "b"}]}
	agent._pick(next_input, "board", "next", "a", 1000, 10_000)
	_check(transport.requests[-1]["config"].get("provider") == "claude", "The next decision starts with Claude again")
	agent._pick(next_input, "board", "next", "a", 11_000, 10_000)
	_check(transport.requests[-1]["config"].get("provider") == "deepseek", "A timed out Claude attempt also uses DeepSeek")
	transport.callbacks[-1].call({"ok": false, "code": "http_503"})
	var local := agent._pick(next_input, "board", "next", "a", 11_100, 10_000)
	_check(local.get("source") == "local" and local.get("attempts", []).size() == 2,
		"If both providers fail, the decision falls back locally without another request")
	transport.session_key = "claude-test-key"
	transport.selected = "deepseek"
	var direct := transport._configuration()
	_check(direct.get("provider") == "deepseek" and direct.get("model") == "deepseek-v4-pro"
		and direct.get("endpoint") == "https://api.deepseek.com/chat/completions"
		and not transport.backup_available(), "The DeepSeek preference goes directly to the official completion route")
	var body := Transport.chat_body(direct["model"], next_input, "deepseek")
	_check(body["response_format"] == {"type": "json_object"} and body["thinking"] == {"type": "disabled"}
		and transport._request_key("deepseek") == "separate-test-key" and transport._request_key("claude") == "claude-test-key",
		"DeepSeek's JSON mode and credential are kept separate from Claude")
	transport.free()


func _test_cancellation() -> void:
	var engine := KTEngine.new(479)
	_setup(engine)
	var fake := FakeModel.new()
	var agent := Agent.new(fake)
	agent.step(engine, "A", 100)
	agent.cancel()
	fake.reply("kill")
	_check(agent.step(engine, "A", 200)["source"] == "local" and fake.cancellations == 1, "Leaving and returning cancels the old request and keeps the per-match limit")
	_setup(engine)
	agent.reset()
	agent.step(engine, "A", 300)
	fake.reply("kill")
	_check(agent.step(engine, "A", 320)["status"] == "waiting", "A late previous-match callback cannot finish the new request")
	fake.reply(fake.primary_id("tac", 1), 1)
	_check(agent.step(engine, "A", 400)["source"] == "model" and engine.state["sides"]["A"]["primary_op"] == "tac", "A new match can accept a fresh model suggestion")


func _test_turn_planning() -> void:
	var engine := KTEngine.new(489)
	_setup(engine)
	var model := FakeModel.new()
	var agent := Agent.new(model)
	engine.state["tp"] = 3
	engine.state["sides"]["A"]["primary_op"] = "tac"
	var own: Dictionary = engine.state["operatives"][0]
	own["dominate_tokens"] = 2
	_check(agent.plan_turn(engine, "A", 100)["status"] == "waiting", "A fresh strategic phase requests a TP plan")
	var payload := JSON.stringify(model.requests[0])
	_check(model.requests[0]["decision"] == "plan_turn" and model.requests[0].has("score") and not payload.contains("private_"),
		"The TP plan compares public score and win routes without private enemy data")
	var chosen: String = model.requests[0]["candidates"][-1]["id"]
	model.reply(chosen)
	_check(agent.plan_turn(engine, "A", 120)["intent"].get("match_plan", {}).get("id") == chosen
		and agent.plan_turn(engine, "A", 130)["source"] == "model" and model.requests.size() == 1,
		"A confirmed plan is reused for the same strategic phase")
	engine.state["phase"] = "FIREFIGHT"
	engine.state["active_op_uid"] = ""
	engine.state["objectives_state"]["obj_1"]["secured_by"] = "B"
	_check(agent.plan_turn(engine, "A", 200)["status"] != "waiting" and model.requests.size() == 1,
		"Mid-turn board changes do not start a separate model request")
	engine.state["phase"] = "STRATEGY"
	engine.state["tp"] = 4
	_check(agent.plan_turn(engine, "A", 300)["status"] == "waiting" and model.requests.size() == 2,
		"TP4 gets one fresh plan before strategy")
	var deadline := 300 + Agent.TIMEOUT_MS
	agent.plan_turn(engine, "A", deadline)
	agent.plan_turn(engine, "A", deadline + Agent.RETRY_DELAY_MS)
	_check(agent.plan_turn(engine, "A", deadline + Agent.RETRY_DELAY_MS + Agent.TIMEOUT_MS)["code"] == "timeout"
		and agent.intent_for(engine, "A")["tp"] == 4
		and not agent.intent_for(engine, "A").get("match_plan", {}).is_empty(),
		"A timed-out plan still supplies a local win route for TP4")

func _test_transport() -> void:
	var request := {"request_id": "test", "schema_version": 1, "candidates": [{"id": "tac"}, {"id": "kill"}]}
	var payload := Transport.chat_body("custom-model", request)
	var decoded: Dictionary = JSON.parse_string(payload["messages"][1]["content"])
	_check(payload["model"] == "custom-model" and decoded["request_id"] == request["request_id"]
		and int(decoded["schema_version"]) == 1 and decoded["candidates"] == request["candidates"],
		"The Chat Completions envelope carries the configured model and data")
	var recovery := Transport.chat_body("custom-model", request.merged({"_transport": {"timeout_ms": 30_000,
		"expand_output": true}}))
	_check(recovery["max_tokens"] == 4096 and not str(recovery["messages"][1]["content"]).contains("_transport"),
		"Recovery raises the response budget without sending transport control data")
	var response := {"schema_version": 1, "request_id": "test", "candidate_id": "tac", "reason": "可兑现"}
	var raw := JSON.stringify({"choices": [{"message": {"content": JSON.stringify(response)}, "finish_reason": "stop"}]}).to_utf8_buffer()
	_check(Transport.parse_chat_response(200, raw)["ok"], "The transport parses a structured completion")
	_check(payload["max_tokens"] > 384, "The answer budget leaves more room for thinking and the final JSON")
	var activation_request := request.duplicate(true)
	activation_request["win_plan_options"] = [{"id": "route-2"}]
	var activation_prompt: String = Transport.chat_body("custom-model", activation_request)["messages"][0]["content"]
	_check(activation_prompt.contains("win_plan_id") and activation_prompt.contains("win_plan_options")
		and not str(payload["messages"][0]["content"]).contains("win_plan_id"), "Only an offered revision appears in the model response instructions")
	var fenced := _chat_fixture("```json\n" + JSON.stringify(response) + "\n```")
	_check(fenced["ok"] and fenced.get("diagnostics", {}).get("content_format") == "fenced_json",
		"A single fenced JSON object is accepted and labeled")
	var parts := _chat_fixture([{"type": "reasoning", "text": "private_reasoning"}, {"type": "text", "text": JSON.stringify(response)}])
	_check(parts["ok"] and not JSON.stringify(parts).contains("private_reasoning"), "Text parts are parsed without retaining reasoning")
	var truncated := _chat_fixture('{"schema_version":1,', "length")
	_check(truncated.get("code") == "truncated_response" and truncated.get("diagnostics", {}).get("completion_tokens") == 1200,
		"Truncated text is distinguished from malformed complete JSON")
	var empty := _chat_fixture(null)
	_check(empty.get("diagnostics", {}).get("stage") == "empty_content", "An empty completed reply is identified")
	var prose := _chat_fixture("explanation " + JSON.stringify(response))
	_check(not prose["ok"] and prose.get("diagnostics", {}).get("stage") == "decision_json",
		"A JSON fragment in surrounding prose is not silently selected")
	_check(not Transport.parse_chat_response(401, raw)["ok"] and not Transport.parse_chat_response(200, "{}".to_utf8_buffer())["ok"],
		"Unauthorized and malformed responses are rejected")
	_check(Transport.valid_endpoint("https://api.example.com/v1/chat/completions")
		and not Transport.valid_endpoint("http://api.example.com/v1/chat/completions")
		and not Transport.valid_endpoint("http://127.0.0.1:8000@example.com/v1/chat/completions"), "Remote configuration requires HTTPS")


func _chat_fixture(content: Variant, finish := "stop") -> Dictionary:
	var raw := JSON.stringify({"choices": [{"message": {"content": content}, "finish_reason": finish}],
		"usage": {"completion_tokens": 1200, "completion_tokens_details": {"reasoning_tokens": 1100}}})
	return Transport.parse_chat_response(200, raw.to_utf8_buffer())


func _test_tactical_report() -> void:
	var details := Report._score_details({"score_components": {"actions": 0.0, "access": 1.5, "elimination": 2.0},
		"access": {"passage_id": "passage_fixture", "friendly": {"uid": "A1", "objective_id": "obj_1", "tp": 2, "estimated_ap_saved": 1.0},
			"enemy": {"uid": "B2", "objective_id": "obj_2", "tp": 3, "estimated_ap_saved": 0.5}},
		"attack_forecast": {"target_uid": "B2", "kill_probability": 0.45, "samples": 8}})
	_check(details.contains("passage_fixture") and details.contains("A1 → obj_1 · TP2") and details.contains("B2 → obj_2 · TP3")
		and details.contains("45%") and details.contains("8 次采样") and not details.contains("行动成本"),
		"Tactical reporting shows next-turn access and elimination evidence and omits zero action cost")
	details = Report._score_details({"melee_forecast": {"target_uid": "B2", "samples": 16,
		"outcomes": {"target_down": {"probability": 0.5, "own_hp": 4.0, "reply_risk": 8.0}}},
		"dominate_forecast": {"tp": 3, "own_before": 0.0, "own_after": 0.5, "enemy_before": 0.0,
			"enemy_after": 0.0, "carriers": {"A1": 0.25}}})
	_check(details.contains("击倒目标 50%") and details.contains("后续风险 8.00") and details.contains("《主宰》TP3")
		and details.contains("A1 保住标记的机会约 25%"), "AI reports expose melee branch risk and the probability of retaining Dominate")


func _test_decision_scope() -> void:
	var setup := preload("res://src/core/kt_deathwatch_setup_ai.gd")
	for id in KTData.selectable_map_ids() + ["tomb_world_01"]:
		var board := KTEngine.new(560)
		board.start_match("ai", "B", "dueller", "hardy", id, {"A": "IMP-DW"})
		var view := AI.observe(board, "A")
		var expected: bool = id.begins_with("tomb_world_")
		_check(view["map"].get("close_quarters") == expected and setup._close_quarters(board) == expected,
			id + " consistent local and model map facts")
	var engine := KTEngine.new(561)
	_setup(engine)
	engine.state["phase"] = "FIREFIGHT"
	engine.state["tp"] = 2
	var fake := FakeModel.new()
	var agent := Agent.new(fake)
	var observation := AI.observe(engine, "A")
	var uid: String = observation["commands"]["activate"].keys()[0]
	var top := {"id": "plan-1", "uid": uid, "order": "conceal", "score": 3.0, "vp": 0.0,
		"risk": 0.0, "goal": "obj_1", "category": "move"}
	var other := top.duplicate()
	other.merge({"id": "plan-2", "score": 2.9}, true)
	agent._activation_context = {"revision": observation["revision"], "planning_ms": 0}
	agent._activation_options.assign([top])
	var result := agent.choose_activation(engine, "A")
	_check(result["code"] == "only_plan" and fake.requests.is_empty(), "Single candidate avoids remote invocation")
	agent._activation_options.append(other)
	result = agent.choose_activation(engine, "A")
	_check(result["code"] == "routine_position" and fake.requests.is_empty(), "Equivalent moves stay local")
	top.merge({"score": 10.0, "vp": 1.0, "category": "objective"}, true)
	result = agent.choose_activation(engine, "A")
	_check(result["code"] == "clear_gain" and fake.requests.is_empty(), "A clear low-risk gain stays local")
	top["risk"] = 4.0
	_check(Agent._local_activation_reason([top, other]).is_empty(), "A risky objective trade still goes to the model")


func _test_activation_decisions() -> void:
	var engine := KTEngine.new(475)
	_setup(engine)
	engine.state["phase"] = "FIREFIGHT"
	engine.state["tp"] = 2
	engine.state["sides"]["A"]["primary_op"] = "tac"
	var model := FakeModel.new()
	var agent := Agent.new(model)
	if not agent.has_method("choose_activation"):
		_check(false, "The decision agent exposes activation scheduling")
		return
	var before := var_to_bytes(engine.state)
	var tick: Dictionary = agent.call("choose_activation", engine, "A", 100)
	_check(tick["status"] == "waiting" and model.requests.size() == 1
		and var_to_bytes(engine.state) == before, "A normal activation starts one read-only model request")
	if model.requests.is_empty():
		return
	var waiting: Dictionary = agent.call("choose_activation", engine, "A", 110)
	_check(waiting["status"] == "waiting" and model.requests.size() == 1, "Polling an activation does not dispatch it twice")
	var payload: Dictionary = model.requests[0]
	var planned: Dictionary = payload["candidates"][-1]
	var offers: Array = payload.get("win_plan_options", [])
	_check(payload["decision"] == "choose_activation" and payload["facts"]["close_quarters"] and planned["landing"] is Array and not JSON.stringify(payload).contains("private_")
		and offers.size() > 1 and payload.has("win_plan"), "Activation includes bounded revisions of the current plan alongside legal outcomes")
	var patch_id: String = offers[-1]["id"] if not offers.is_empty() else "missing_patch"
	model.reply(planned["id"], 0, patch_id)
	var chosen: Dictionary = agent.call("choose_activation", engine, "A", 150)
	_check(chosen["source"] == "model" and chosen["choice"]["id"] == planned["id"]
		and var_to_bytes(engine.state) == before, "The model returns a validated plan for the host to execute")
	_check(agent.intent_for(engine, "A").get("match_plan", {}).get("id") == patch_id,
		"A validated patch is immediately available to local action planning")
	var view := AI.observe(engine, "A")
	var op: Dictionary = chosen["choice"]
	var submitted := AI.submit(engine, "A", AI.command(view, op["uid"], {"kind": "activate", "order": op["order"]}))
	_check(submitted["ok"], "The selected activation is legal through the ordinary command boundary")
	engine.end_operative_activation()
	engine.state["turn_side"] = "A"
	var next: Dictionary = agent.call("choose_activation", engine, "A", 200)
	_check(next["status"] == "waiting" and model.requests.size() == 2, "The next normal activation gets its own request")
	engine.state["sides"]["A"]["cp"] += 1
	model.reply(model.requests[1]["candidates"][0]["id"], 1)
	var changed: Dictionary = agent.call("choose_activation", engine, "A", 250)
	# After an activation the old route can disappear or fall behind on VP.
	# Only a better local shortfall (or a missing route) permits switching.
	var refreshed: Array = agent._evaluate_plan(AI.observe(engine,"A"))["options"]
	var expected_id: String = refreshed[0]["id"]
	for route in refreshed:
		if route.id == patch_id and route.shortfall <= refreshed[0].shortfall:
			expected_id = patch_id
	_check(changed["code"] == "stale_revision" and changed["source"] == "local"
		and not changed["choice"].is_empty() and changed["choice"].id == changed["candidates"][0].id
		and agent.intent_for(engine, "A").get("match_plan", {}).get("id") == expected_id,
		"A changed board receives a freshly scored legal activation without accepting a stale match-plan patch")
	engine.state["sides"]["A"]["activations_tp"] += 1
	agent.choose_activation(engine, "A", 260)
	model.reply(model.requests[2]["candidates"][-1]["id"], 2, "unoffered-route")
	_check(agent.choose_activation(engine, "A", 270)["status"] == "waiting", "An unoffered plan ID requests one correction")
	agent.choose_activation(engine, "A", 270 + Agent.RETRY_DELAY_MS)
	model.reply(model.requests[3]["candidates"][-1]["id"], 3, "unoffered-route")
	var rejected := agent.choose_activation(engine, "A", 280 + Agent.RETRY_DELAY_MS)
	_check(rejected.get("diagnostics", {}).get("stage") == "decision_win_plan" and rejected["source"] == "local"
		and rejected["choice"]["id"] == model.requests[2]["candidates"][0]["id"]
		and agent.intent_for(engine, "A").get("match_plan", {}).get("id") == expected_id,
		"An unoffered patch preserves the match plan and falls back to a legal local activation")

	for fighter: Dictionary in engine.state["operatives"]:
		if fighter["side"] == "A":
			fighter["ready"] = false
			fighter["order"] = "engage"
	var response: Dictionary = agent.call("choose_activation", engine, "A", 300 + Agent.RETRY_DELAY_MS)
	_check(response["status"] == "ready" and model.requests.size() == 4, "Counteract options use local decision-making")


func _test_loopback() -> void:
	var server := TCPServer.new()
	var listening := server.listen(0, "127.0.0.1")
	_check(listening == OK, "Local HTTP fixture listens on loopback")
	if listening != OK:
		return
	var transport := LoopbackTransport.new()
	transport.endpoint = "http://127.0.0.1:%d/v1/chat/completions" % server.get_local_port()
	transport.session_key = "test-key"
	root.add_child(transport)
	var replies: Array[Dictionary] = []
	var request := {"request_id": "loopback", "schema_version": 1, "candidates": [{"id": "tac"}]}
	var started := transport.request_decision(request, func(reply: Dictionary): replies.append(reply))
	_check(started, "The HTTP transport accepts the loopback endpoint")
	var peer: StreamPeerTCP
	var bytes := PackedByteArray()
	var received := false
	var deadline := Time.get_ticks_msec() + 2500
	while started and replies.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
		if peer == null and server.is_connection_available():
			peer = server.take_connection()
		if peer == null or received:
			continue
		peer.poll()
		var available := peer.get_available_bytes()
		if available <= 0:
			continue
		bytes.append_array(peer.get_data(available)[1])
		var text := bytes.get_string_from_utf8()
		var split := text.find("\r\n\r\n")
		var parser := JSON.new()
		if split < 0 or parser.parse(text.substr(split + 4)) != OK:
			continue
		received = true
		_check(text.begins_with("POST /v1/chat/completions HTTP/") and text.to_lower().contains("authorization: bearer test-key")
			and parser.data["model"] == "local-test", "The HTTP transport posts to the configured route with its session key")
		var decision := {"schema_version": 1, "request_id": "loopback", "candidate_id": "tac", "reason": "fixture"}
		var body := JSON.stringify({"choices": [{"message": {"content": JSON.stringify(decision)}}]})
		var response := "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [body.to_utf8_buffer().size(), body]
		peer.put_data(response.to_utf8_buffer())
	_check(received and not replies.is_empty() and replies[0]["ok"] and replies[0]["decision"]["candidate_id"] == "tac",
		"A real loopback HTTP reply returns the model suggestion asynchronously (port=%d, request_bytes=%d, status=%s)"
		% [server.get_local_port(), bytes.size(), replies[0].get("code", "ok") if not replies.is_empty() else "no reply"])
	transport.cancel()
	transport.queue_free()
	server.stop()


func _test_main_game() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	main._open_settings()
	var secret := main.find_child("LlmApiKey", true, false) as LineEdit
	var provider := main.find_child("LlmProvider", true, false) as OptionButton
	_check(provider != null and provider.item_count == 2 and provider.get_item_text(0) == "Claude"
		and provider.get_item_text(1) == "DeepSeek", "Settings offers both model providers")
	_check(main.find_child("LlmEndpoint", true, false) is LineEdit and main.find_child("LlmModel", true, false) is LineEdit
		and secret != null and secret.secret, "Settings has all API inputs and masks the session key")
	main._settings_modal.hide()
	main._title_overlay.hide()
	_setup(main.engine)
	var report = main.get("_ai_report")
	if report != null:
		report.directory = "res://build/playtest/ai-reports"
		report.start(main.engine)
	var fake := FakeModel.new()
	main._ai_decision_agent = Agent.new(fake, true)
	main._refresh_all_ui()
	main._run_ai_step()
	_check(fake.requests.size() == 1 and main.engine.needs_primary_op("A"), "The normal strategy dispatcher waits for the fake model")
	main._process(0.0)
	var thinking := main.find_child("OpponentThinking", true, false) as PanelContainer
	var thinking_text := main.find_child("OpponentThinkingText", true, false) as Label
	_check(thinking != null and thinking.is_visible_in_tree() and thinking_text != null
		and thinking_text.text == "对手正在思考中" and thinking.position.y > main._top_crest.get_rect().end.y
		and thinking.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"A pending model reply displays a non-interactive status below the compact scoreboard")
	var decision := {"schema_version": 1, "request_id": fake.requests[0]["request_id"],
		"candidate_id": fake.primary_id("tac"), "reason": "比较测试候选"}
	fake.callbacks[0].call(_chat_fixture(JSON.stringify(decision)))
	main._run_ai_step()
	main._process(0.0)
	_check(thinking != null and not thinking.visible, "The thinking status disappears after the reply is used")
	_check(main.engine.state["sides"]["A"]["primary_op"] == "tac" and main.engine.state["turn_side"] == "B", "The normal UI takes the validated model decision")
	var contents := FileAccess.get_file_as_string(report.path) if report != null else ""
	_check(contents.contains("# AI 战报") and contents.contains("主要行动") and contents.contains("对局计划") and contents.contains("比较测试候选")
		and not contents.contains("private_"), "The live dispatcher writes the validated model explanation and omits raw state")
	_check(contents.contains("模型诊断") and contents.contains("结束原因 stop") and contents.contains("思考 token 1100"),
		"The live report records sanitized completion metadata")
	main.engine.state["tp"] = 2
	main.engine.state["turn_side"] = "A"
	var strategy_before := var_to_bytes(main.engine.state)
	main._run_ai_step()
	_check(fake.requests.size() == 2 and fake.requests[1]["decision"] == "plan_turn"
		and var_to_bytes(main.engine.state) == strategy_before, "TP2 waits for its plan before selecting a strategy action")
	if fake.requests.size() == 2:
		fake.reply(fake.requests[1]["candidates"][0]["id"], 1)
		main._run_ai_step()
		contents = FileAccess.get_file_as_string(report.path)
		_check(contents.find("调整转折点目标") >= 0 and contents.find("战略 CP 决策") > contents.find("调整转折点目标")
			and contents.contains("本轮目标至少"), "The dispatcher records the TP decision before its strategic CP rationale")
	main.engine.state["phase"] = "FIREFIGHT"
	main.engine.state["turn_side"] = "A"
	main._run_ai_step()
	main._process(0.0)
	_check(fake.requests.size() == 2 and main.engine.state["active_op_uid"].is_empty(),
		"Background tactical planning releases the UI before the model request")
	_check(thinking != null and thinking.is_visible_in_tree(), "Thinking is visible during local tactical search before a request")
	var planning_deadline := Time.get_ticks_msec() + 20000
	while fake.requests.size() < 3 and Time.get_ticks_msec() < planning_deadline:
		await create_timer(0.05).timeout
		main._run_ai_step()
	_check(fake.requests.size() == 3 and main.engine.state["active_op_uid"].is_empty(),
		"The normal firefight dispatcher starts model selection before activating")
	if fake.requests.size() == 3:
		var pick: Dictionary = fake.requests[2]["candidates"][0]
		var patch: String = fake.requests[2]["win_plan_options"][-1]["id"]
		fake.reply(pick["id"], 2, patch)
		main._run_ai_step()
		_check(main.engine.state["active_op_uid"] == pick["uid"], "The live dispatcher activates the chosen operative")
		contents = FileAccess.get_file_as_string(report.path)
		_check(contents.contains("激活规划") and contents.contains("模型等待") and not contents.contains("private_"),
			"The activation report captures candidate and latency evidence without private state")
		_check(contents.contains("本地首选") and contents.contains("评分拆解") and contents.contains("风险构成"),
			"The report explains the selected plan against the local ranking")
		_check(contents.contains("对局计划") and contents.contains("原计划") and contents.contains(patch),
			"The activation report records the validated update and its prior plan")
		report.model_choice(main.engine, "重试测试", {"id": "fixture", "source": "model", "code": "ok",
			"attempts": [{"code": "http_503", "elapsed_ms": 200}, {"code": "ok", "elapsed_ms": 5100}]})
		report.model_choice(main.engine, "回退测试", {"id": "fixture", "source": "local", "code": "timeout",
			"attempts": [{"code": "timeout", "elapsed_ms": 30_000}]})
		report.finish(main.engine)
		contents = FileAccess.get_file_as_string(report.path)
		_check(contents.contains("http_503（200 ms） → ok（5100 ms）") and contents.contains("有效回复 4/5（80.0%）")
			and contents.contains("重试恢复 1"), "The report counts logical decisions and shows attempts without inflating the reply rate")
	main.queue_free()
	await process_frame


func _check(ok: bool, message: String) -> void:
	if ok:
		print("PASS: " + message)
	else:
		failures += 1
		printerr("FAIL: " + message)
