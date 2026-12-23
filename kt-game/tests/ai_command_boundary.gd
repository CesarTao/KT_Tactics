extends SceneTree

const AI := preload("res://src/core/kt_ai_interface.gd")
const ENGINE_ARGS := ["ai", "B", "dueller", "hardy", "tomb_world_01", {"A": "IMP-DW", "B": "CHAOS-PM"}]
var failures := 0


func _initialize() -> void:
	var engine := KTEngine.new(1077)
	engine.start_match.callv(ENGINE_ARGS)
	var setup := AI.observe(engine, "A")
	_check(setup["commands"].is_empty(), "Setup offers no firefight commands")
	_check(AI.observe(engine, "B").is_empty(), "The AI cannot request the human player's perspective")
	_reject(engine, "A", AI.command(setup, "absent", {"kind": "activate", "order": "engage"}), "wrong_window")
	engine.auto_deploy_all()
	engine.state["phase"] = "FIREFIGHT"
	engine.state["tp"] = 2
	engine.state["turn_side"] = "A"
	var actors: Array = engine.state["operatives"]
	var op: Dictionary = actors[0]
	var enemy: Dictionary = actors[-1]
	for actor: Dictionary in actors:
		actor["deployed"] = false
	op["deployed"] = true
	op["pos"] = Vector2(2, 5)
	enemy["deployed"] = true
	enemy["pos"] = Vector2(22, 10)
	var map: Dictionary = engine.state["map"]
	map["terrains"] = []
	map["open_passages"] = []
	map["objectives"][0]["pos"] = Vector2(5, 5)
	engine.recalculate_objectives_and_kills()
	var side: Dictionary = engine.state["sides"]["A"]
	var opponent: Dictionary = engine.state["sides"]["B"]
	side["tac_op"] = "dominate"
	opponent["tac_op"] = "secret_tac"
	opponent["tac_revealed"] = false
	opponent["primary_op"] = "secret_primary"
	enemy["dominate_tokens"] = 3
	engine.state["objectives_state"]["obj_2"]["tac"] = {"secret_task_progress": true}
	engine.add_log("secret_log")
	var obs := AI.observe(engine, "A")
	var view := var_to_str(obs)
	_check(obs["sides"]["A"]["tac_op"] == "dominate" and not view.contains("secret_")
		and not obs.has("rng") and not obs.has("log"), "Observation carries the AI task and filters hidden choices, log and RNG")
	var enemy_view: Dictionary = obs["operatives"].filter(func(actor): return actor["side"] == "B")[0]
	_check(not enemy_view.has("dominate_tokens"), "Opponent's unrevealed tokens are filtered")
	opponent["tac_revealed"] = true
	_check(AI.observe(engine, "A")["sides"]["B"]["tac_op"] == "secret_tac", "Revealed opponent task appears")
	opponent["tac_revealed"] = false
	obs = AI.observe(engine, "A")
	obs["map"]["objectives"][0]["pos"] = Vector2.ZERO
	obs["operatives"][0]["weapons"].clear()
	_check(map["objectives"][0]["pos"] == Vector2(5, 5) and not op["weapons"].is_empty(), "Observation is detached from live data")
	_check(obs["commands"]["activate"].has(op["uid"]) and not obs["commands"]["activate"].has(enemy["uid"]), "Activation lists eligible friendly operatives")
	var activate := AI.command(obs, op["uid"], {"kind": "activate", "order": "engage"})
	_reject(engine, "B", activate, "wrong_side")
	var forged := activate.duplicate()
	forged["side"] = "B"
	_reject(engine, "A", forged, "wrong_side")
	forged["side"] = []
	_reject(engine, "A", forged, "wrong_side")
	forged["side"] = "A"
	forged["revision"] = {"value": obs["revision"]}
	_reject(engine, "A", forged, "stale_revision")
	_reject(engine, "A", AI.command(obs, enemy["uid"], {"kind": "activate", "order": "engage"}), "wrong_operative")
	_reject(engine, "A", AI.command(obs, op["uid"], {"kind": "activate", "order": "invalid"}), "invalid_command")
	var paused := AI.submit(engine, "A", activate, true)
	_check(paused.get("code") == "wrong_window" and engine.state["active_op_uid"].is_empty(), "An external combat window blocks board actions")
	var accepted := AI.submit(engine, "A", activate)
	_check(accepted["ok"] and accepted["window"] == "action" and engine.state["active_op_uid"] == op["uid"], "Activation opens the board action window")
	_reject(engine, "A", activate, "stale_revision")

	obs = AI.observe(engine, "A")
	var move_data := {"kind": "move", "move_type": "reposition", "waypoints": [op["pos"], Vector2(5, 5)]}
	var move := AI.command(obs, op["uid"], move_data)
	_reject(engine, "A", AI.command(obs, enemy["uid"], move_data), "wrong_operative")
	_reject(engine, "A", AI.command(obs, op["uid"], {"kind": "delete"}), "invalid_command")
	_reject(engine, "A", AI.command(obs, op["uid"], {"kind": "move", "move_type": "reposition", "waypoints": [Vector2(5, 5), Vector2(6, 5)]}), "invalid_command")
	_reject(engine, "A", AI.command(obs, op["uid"], {"kind": "move", "move_type": "reposition", "waypoints": [op["pos"], Vector2(NAN, 5)]}), "invalid_command")
	_reject(engine, "A", AI.command(obs, op["uid"], {"kind": "move", "move_type": "reposition", "waypoints": [op["pos"], Vector2(14, 5)]}), "illegal_action")
	_reject(engine, "A", AI.command(obs, op["uid"], {"kind": "move", "move_type": "reposition", "waypoints": [op["pos"], Vector2(1e7, 5), Vector2(5, 5)]}), "illegal_action")
	_reject(engine, "A", AI.command(obs, op["uid"], {"kind": "move", "move_type": "reposition", "waypoints": [op["pos"], Vector2(-0.3, 5)]}), "illegal_action")
	_reject(engine, "A", AI.command(obs, op["uid"], {"kind": "secure"}), "illegal_action")
	var initial_ap: int = op["ap_left"]
	_check(AI.submit(engine, "A", move)["ok"] and op["pos"] == Vector2(5, 5) and op["ap_left"] == initial_ap - 1, "Legal movement follows engine path and AP rules")
	_reject(engine, "A", move, "stale_revision")
	_check(engine.pop_undo(), "Movement can be undone")
	_reject(engine, "A", move, "stale_revision")
	op = engine.get_op(op["uid"])
	move = AI.command(AI.observe(engine, "A"), op["uid"], move_data)
	_check(AI.submit(engine, "A", move)["ok"], "Refreshed movement can be submitted after undo")

	engine.state.erase("eq_markers")
	side = engine.state["sides"]["A"]
	side.erase("tac_state")
	for task: String in ["sweep_clear", "plant_banner"]:
		side["tac_op"] = task
		obs = AI.observe(engine, "A")
		var before_planning := var_to_bytes(engine.state)
		engine.get_unique_actions(op)
		_check(var_to_bytes(engine.state) == before_planning and AI.observe(engine, "A")["revision"] == obs["revision"],
			"Querying mission actions leaves the position and command revision intact (%s)" % task)

	obs = AI.observe(engine, "A")
	var secure := AI.command(obs, op["uid"], {"kind": "secure", "objective_id": "obj_2"})
	_reject(engine, "A", secure, "illegal_action")
	secure["objective_id"] = "obj_1"
	var ap_before_secure: int = op["ap_left"]
	op["ap_left"] = 0
	_reject(engine, "A", secure, "stale_revision")
	_reject(engine, "A", AI.command(AI.observe(engine, "A"), op["uid"], {"kind": "secure"}), "illegal_action")
	op["ap_left"] = ap_before_secure
	secure = AI.command(AI.observe(engine, "A"), op["uid"], {"kind": "secure", "objective_id": "obj_1"})
	_check(AI.submit(engine, "A", secure)["ok"] and engine.state["objectives_state"]["obj_1"]["secured_by"] == "A"
		and op["ap_left"] == initial_ap - 2, "Secure uses the current legal target and costs AP once")
	_reject(engine, "A", secure, "stale_revision")
	var finish := AI.command(AI.observe(engine, "A"), op["uid"], {"kind": "end"})
	engine.state["guard_queue"] = [enemy["uid"]]
	_reject(engine, "A", finish, "stale_revision")
	_reject(engine, "A", AI.command(AI.observe(engine, "A"), op["uid"], {"kind": "end"}), "wrong_window")
	engine.state["guard_queue"] = []
	finish = AI.command(AI.observe(engine, "A"), op["uid"], {"kind": "end"})
	_check(AI.submit(engine, "A", finish)["ok"] and engine.state["active_op_uid"].is_empty() and engine.state["turn_side"] == "B", "End activation hands over through the engine")
	_reject(engine, "A", finish, "stale_revision")
	_reject(engine, "A", AI.command(AI.observe(engine, "A"), op["uid"], {"kind": "activate", "order": "engage"}), "wrong_window")
	engine.start_match.callv(ENGINE_ARGS)
	_reject(engine, "A", finish, "stale_revision")
	print("AI command boundary: %d failed" % failures)
	quit(1 if failures else 0)


func _reject(engine: KTEngine, side: String, command: Dictionary, code: String) -> void:
	var before := var_to_bytes(engine.state)
	var rng_before := engine.rng.state
	var undo_before := engine.undo_stack.duplicate()
	var result := AI.submit(engine, side, command)
	_check(not result["ok"] and result["code"] == code and var_to_bytes(engine.state) == before
		and engine.rng.state == rng_before and engine.undo_stack == undo_before,
		"%s leaves state, RNG and undo intact (%s)" % [code, command["kind"]])


func _check(condition: bool, message: String) -> void:
	if condition:
		print("PASS: " + message)
	else:
		failures += 1
		printerr("FAIL: " + message)
