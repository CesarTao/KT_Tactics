extends SceneTree

const Strategy := preload("res://src/core/kt_deathwatch_strategy_ai.gd")
const AI := preload("res://src/core/kt_ai_interface.gd")

var failures := 0


func _initialize() -> void:
	_test_disruption()
	_test_strategic_ploys()
	_test_strategy_ploy_budget()
	_test_strategy_cp_cap()
	_test_final_turn_spends_useful_cp()
	print("Deathwatch AI strategy: %d failed" % failures)
	quit(1 if failures else 0)


func _setup() -> KTEngine:
	var engine := KTEngine.new(2026)
	engine.start_match("ai", "B", "dueller", "hardy", KTData.DEFAULT_MAP_ID, {"A": "IMP-DW", "B": "IMP-AOD"})
	engine.auto_deploy_all()
	engine.state["map"]["terrains"] = []
	engine.state["phase"] = "STRATEGY"
	engine.state["turn_side"] = "A"
	engine.state["sides"]["A"]["primary_op"] = "kill"
	for op: Dictionary in engine.state["operatives"]:
		op["deployed"] = false
	return engine


func _test_disruption() -> void:
	var engine := _setup()
	var source: Dictionary = engine.state["operatives"][0]
	var threat: Dictionary = engine.state["operatives"][5]
	var reserve: Dictionary = engine.state["operatives"][6]
	source["op_id"] = "dw_disruptor"
	source["pos"] = Vector2(8, 8)
	threat["pos"] = Vector2(12, 8)
	reserve["pos"] = Vector2(24, 8)
	for op: Dictionary in [source, threat, reserve]:
		op["deployed"] = true
		op["order"] = "engage"
	threat["weapons"] = [{"kind": "ranged", "attacks": 4, "hit": 3, "normal_dmg": 4, "rules": {}}]
	reserve["weapons"] = []
	_check(Strategy.decide(engine, "A")["kind"] == "pass_strategy", "TP1 keeps the deployment plan and skips strategic actions")
	engine.state["tp"] = 2
	var view := AI.observe(engine, "A")
	var before := engine.ai_revision()
	var action := Strategy.decide(engine, "A")
	_check(action.get("target_uid") == threat["uid"] and engine.ai_revision() == before,
		"Disruption prioritizes the highest legal threat without changing the match")
	var illegal := AI.command(view, "wrong_uid", action)
	_check(AI.submit(engine, "A", illegal)["code"] == "invalid_command" and engine.ai_revision() == before,
		"The command boundary rejects an invalid scrambler source")
	var result := AI.submit(engine, "A", AI.command(view, "", action))
	_check(result["ok"] and threat.get("dw_disrupted_tp") == 2 and engine.state["turn_side"] == "B",
		"The engine rolls and hands over after a legal scrambler choice")


func _test_strategic_ploys() -> void:
	var engine := _setup()
	engine.state["tp"] = 2
	var friendly: Dictionary = engine.state["operatives"][0]
	var enemy: Dictionary = engine.state["operatives"][5]
	friendly["op_id"] = "dw_sergeant"
	friendly["deployed"] = true
	enemy["deployed"] = true
	friendly["pos"] = Vector2(8, 8)
	enemy["pos"] = Vector2(13, 8)
	enemy["weapons"] = []
	friendly["wounds_cur"] = 3
	engine.state["sides"]["A"]["cp"] = 2
	var chosen := Strategy.decide(engine, "A")
	_check(chosen.get("id") == "know_no_fear", "A seriously wounded Sergeant is a reason to ignore injury")
	var view := AI.observe(engine, "A")
	var result := AI.submit(engine, "A", AI.command(view, "", chosen))
	_check(result["ok"] and engine.state["sides"]["A"]["cp"] == 2,
		"The first applicable strategic ploy uses the Sergeant's discount")
	engine.state["turn_side"] = "A"
	_check(Strategy.decide(engine, "A")["kind"] == "pass_strategy",
		"With one extra ploy active, the AI reserves CP and passes")
	engine.state["consecutive_strategy_passes"] = 1
	view = AI.observe(engine, "A")
	result = AI.submit(engine, "A", AI.command(view, "", {"kind": "pass_strategy"}))
	_check(result["ok"] and engine.strategy_end_pending() and engine.state["phase"] == "STRATEGY",
		"Two passes keep the confirmation window open")


func _check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1


func _budget_setup() -> KTEngine:
	var engine := _setup()
	engine.state["tp"] = 3
	var friendly: Dictionary = engine.state["operatives"][0]
	var enemy: Dictionary = engine.state["operatives"][5]
	friendly["op_id"] = "dw_sergeant"
	enemy["op_id"] = "aod_sergeant"
	friendly["deployed"] = true
	enemy["deployed"] = true
	friendly["pos"] = Vector2(8, 8)
	enemy["pos"] = Vector2(24, 8)
	friendly["weapons"] = []
	enemy["weapons"] = []
	return engine


func _test_strategy_ploy_budget() -> void:
	var engine := _budget_setup()
	var own: Dictionary = engine.state["sides"]["A"]
	var enemy: Dictionary = engine.state["sides"]["B"]
	own["cp"] = 0
	enemy["cp"] = 1
	engine.state["turn_side"] = "B"
	var doctrine := engine.use_strategic_ploy("B", "doctrine_tactical")
	engine.state["turn_side"] = "B"
	var indomitus := engine.use_strategic_ploy("B", "indomitus")
	enemy["active_ploys"].append("额外战略活动")
	enemy["used_ploys_tp"].append("wrath_of_vengeance")
	var action := Strategy.decide(engine, "A")
	var budget: Dictionary = action.get("cp_budget", {})
	_check(doctrine["ok"] and indomitus["ok"] and enemy["cp"] == 0
		and action.get("kind") == "strategy_ploy" and budget.get("enemy_ploys") == 2 and budget.get("minimum_ploys") == 1,
		"Two actual enemy ploys including a free doctrine trigger the floor, excluding other activity")
	if action.get("kind") != "strategy_ploy":
		return
	var applied := AI.submit(engine, "A", AI.command(AI.observe(engine, "A"), "", action))
	_check(applied["ok"] and own["cp"] == 0, "A legal free ploy closes the count gap even at 0 CP")
	engine.state["turn_side"] = "A"
	action = Strategy.decide(engine, "A")
	_check(action.get("kind") == "pass_strategy" and action.get("cp_budget", {}).get("own_ploys") == 1,
		"The free Deathwatch ploy also counts toward the floor")
	enemy["cp"] = 1
	engine.state["turn_side"] = "B"
	var no_fear := engine.use_strategic_ploy("B", "know_no_fear")
	action = Strategy.decide(engine, "A")
	_check(no_fear["ok"] and action.get("kind") == "pass_strategy"
		and action.get("cp_budget", {}).get("minimum_ploys") == 2
		and not action.get("cp_budget", {}).get("detail", "").is_empty(),
		"With the floor unmet and all remaining ploys unaffordable, explain the pass")


func _test_strategy_cp_cap() -> void:
	var engine := _budget_setup()
	var own: Dictionary = engine.state["sides"]["A"]
	own["cp"] = 4
	own["dw_command_used"] = ["strategy"]
	var action := Strategy.decide(engine, "A")
	var budget: Dictionary = action.get("cp_budget", {})
	_check(action.get("kind") == "strategy_ploy" and budget.get("cp_before") == 4 and budget.get("cp_after") == 3,
		"At 4 CP, prefer the best affordable strategic ploy even if its immediate impact is low")
	if action.get("kind") != "strategy_ploy":
		return
	var applied := AI.submit(engine, "A", AI.command(AI.observe(engine, "A"), "", action))
	engine.state["turn_side"] = "A"
	_check(applied["ok"] and own["cp"] == 3 and Strategy.decide(engine, "A")["kind"] == "pass_strategy",
		"Once at 3 CP, resume conserving CP when no remaining ploy is useful")
	own["cp"] = 8
	for option: Dictionary in engine.get_strategic_ploy_options("A"):
		if not option["used"]:
			engine.use_strategic_ploy("A", option["id"])
			engine.state["turn_side"] = "A"
	action = Strategy.decide(engine, "A")
	budget = action.get("cp_budget", {})
	_check(action.get("kind") == "pass_strategy" and budget.get("cp_before", 0) > 3
		and budget.get("cp_before") == budget.get("cp_after") and not budget.get("detail", "").is_empty(),
		"If no strategic ploy remains, pass with the excess CP and explain the limit")


func _test_final_turn_spends_useful_cp() -> void:
	var engine := _budget_setup()
	var own: Dictionary = engine.state["sides"]["A"]
	own["cp"] = 1
	own["dw_command_used"] = ["strategy"]
	engine.state["operatives"][0]["wounds_cur"] = 3
	_check(Strategy.decide(engine, "A")["kind"] == "pass_strategy", "Before TP4 a discretionary ploy can preserve the last paid CP")
	engine.state["tp"] = 4
	var action := Strategy.decide(engine, "A")
	_check(action.get("id") == "know_no_fear" and action.get("cp_budget", {}).get("cp_after") == 0,
		"TP4 spends the last CP to restore the seriously wounded Sergeant's stats")
