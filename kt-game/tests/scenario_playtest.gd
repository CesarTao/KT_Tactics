extends SceneTree
## Full-battle playtest: the AI drives BOTH sides from pre-battle setup to the end of turning point 4
## on every official map, with varied equipment / tac ops / primary ops per seed. After every step
## the state is checked against invariants. Not part of run_all.gd (it takes a while).
##   godot --headless --path . -s res://tests/scenario_playtest.gd -- --seeds=20
## Report: build/playtest/report.md. Exit code 1 if any battle fails.

const MAX_STEPS := 4000
const AIInterface := preload("res://src/core/kt_ai_interface.gd")
const DWCombat := preload("res://src/core/kt_deathwatch_combat_ai.gd")
const DWSetup := preload("res://src/core/kt_deathwatch_setup_ai.gd")
const DWStrategy := preload("res://src/core/kt_deathwatch_strategy_ai.gd")
const DecisionAgent := preload("res://src/core/kt_ai_decision_agent.gd")


class RecordedModel extends RefCounted:
	func is_enabled() -> bool:
		return true

	func request_decision(input: Dictionary, reply: Callable) -> bool:
		reply.call({"ok": true, "decision": {"schema_version": 1, "request_id": input["request_id"],
			"candidate_id": input["candidates"][0]["id"], "reason": "固定回包选本地排名首项"}})
		return true

	func cancel() -> void:
		pass

var _failures: Array[String] = []
var _warnings: Dictionary = {}
var _rows: Array[String] = []
var _tac_played: Dictionary = {}
var _tac_scored: Dictionary = {}
var _total_steps: int = 0
var _games: int = 0
## --all-tacs: assign tac ops from the whole 12-card catalogue (ignoring team archetypes) so the
## cards neither launch team can normally pick still get exercised end to end.
var _all_tacs: bool = false
## --vary-rosters: cycle through all 8 AoD Chapter Tactics and alternate leaders/warriors across seeds.
var _vary_rosters: bool = false
var _deathwatch_side := ""
var _planner_mode := "legacy"
var _planner_side := "both"
var _agent: DecisionAgent
var _bench := {}
var _activation_times: Array[float] = []
var _action_times: Array[float] = []

const ALL_TACTICS: Array[String] = [
	"aggressive", "dueller", "resolute", "stealthy",
	"mobile", "hardy", "sharpshooter", "siege_specialist",
]
const ALT_AOD_ROSTERS: Array = [
	["aod_captain", "aod_grenadier", "aod_sniper", "aod_gunner", "aod_heavy_gunner", "aod_assault_warrior"],
	["aod_sergeant", "aod_grenadier", "aod_sniper", "aod_gunner", "aod_warrior", "aod_assault_warrior"],
	["aod_assault_sergeant", "aod_grenadier", "aod_sniper", "aod_heavy_gunner", "aod_warrior", "aod_warrior"],
]
const ALT_PM_ROSTERS: Array = [
	["pm_champion", "pm_bombardier", "pm_fighter", "pm_heavy_gunner", "pm_icon_bearer", "pm_plaguecaster"],
	["pm_champion", "pm_bombardier", "pm_fighter", "pm_heavy_gunner", "pm_icon_bearer", "pm_warrior"],
	["pm_champion", "pm_bombardier", "pm_fighter", "pm_plaguecaster", "pm_icon_bearer", "pm_warrior"],
]


func _init() -> void:
	var seeds: int = 20
	var only_map := ""
	for a in OS.get_cmdline_user_args():
		var s: String = str(a)
		if s.begins_with("--seeds="):
			seeds = int(s.substr(8))
		if s == "--all-tacs":
			_all_tacs = true
		if s == "--vary-rosters":
			_vary_rosters = true
		if s in ["--deathwatch=A", "--deathwatch=B"]:
			_deathwatch_side = s.right(1)
		if s.begins_with("--map="):
			only_map = s.substr(6)
		if s in ["--ai=legacy", "--ai=local", "--ai=mock"]:
			_planner_mode = s.substr(5)
		if s in ["--ai-side=A", "--ai-side=B", "--ai-side=both"]:
			_planner_side = s.substr(10)
	_agent = DecisionAgent.new(RecordedModel.new() if _planner_mode == "mock" else null)
	var mi: int = 0
	var maps: Array = KTData.MAP_IDS if only_map.is_empty() else [only_map]
	for map_id in maps:
		for k in range(seeds):
			_play(str(map_id), 1000 + mi * 100 + k)
		mi += 1
	_write_report()
	print("PLAYTEST: %d battles, %d failures, %d steps total" % [_games, _failures.size(), _total_steps])
	for f in _failures:
		printerr("  [FAIL] " + f)
	for w in _warnings.keys():
		print("  [warn] %s x%d" % [str(w), int(_warnings[w])])
	if _planner_mode != "legacy":
		print("TACTICAL AI %s %s: %s ; activation p95 %.0f ms ; action p95 %.0f ms" % [
			_planner_mode, _planner_side, _bench, _percentile(_activation_times, 0.95), _percentile(_action_times, 0.95)])
	quit(0 if _failures.is_empty() else 1)


func _fail(tag: String, msg: String) -> void:
	_failures.append("%s: %s" % [tag, msg])


func _warn(key: String) -> void:
	_warnings[key] = int(_warnings.get(key, 0)) + 1


func _play(map_id: String, seed_v: int) -> void:
	_agent.reset()
	_games += 1
	var tag: String = "%s seed %d" % [map_id, seed_v]
	var eng := KTEngine.new(seed_v)
	var t_prim: String = "dueller"
	var t_sec: String = "hardy"
	if _vary_rosters:
		t_prim = ALL_TACTICS[seed_v % ALL_TACTICS.size()]
		t_sec = ALL_TACTICS[(seed_v + 3) % ALL_TACTICS.size()]
	var teams := {} if _deathwatch_side.is_empty() else {"A": "IMP-AOD", "B": "CHAOS-PM"}
	if not _deathwatch_side.is_empty():
		teams[_deathwatch_side] = "IMP-DW"
	eng.start_match("hotseat", "A", t_prim, t_sec, map_id, teams, 1, 2026 if map_id.begins_with("tomb_world_26_") else 2025)
	eng.choose_drop_zone(seed_v % 2 == 1)
	var guard: int = 0
	while str(eng.state["phase"]) == "SELECT" and guard < 6:
		guard += 1
		var sd: String = eng.setup_side()
		var ros: Array = eng.default_roster(sd)
		if sd == _deathwatch_side:
			ros = DWSetup.roster_candidates(eng, sd)[0]["ids"]
		elif _vary_rosters:
			ros = (ALT_AOD_ROSTERS[seed_v % ALT_AOD_ROSTERS.size()] as Array) if sd == "A" else (ALT_PM_ROSTERS[seed_v % ALT_PM_ROSTERS.size()] as Array)
		var res_r: Dictionary = eng.confirm_roster(sd, ros)
		if not bool(res_r.get("ok", false)):
			_fail(tag, "confirm_roster %s rejected: %s" % [str(ros), str(res_r.get("msg", ""))])
			eng.confirm_roster(sd, eng.default_roster(sd))
	eng.confirm_roster_reveal()
	guard = 0
	while str(eng.state["phase"]) == "EQUIP" and guard < 6:
		guard += 1
		var es: String = eng.setup_side()
		var pool: Array = []
		for e in eng.equipment_options(es):
			pool.append(str(e["id"]))
		for u in KTEngine.universal_equipment_options():
			pool.append(str(u["id"]))
		var picks: Array = []
		var off: int = seed_v + (5 if es == "B" else 0)
		var j: int = 0
		while picks.size() < 4 and j < 40:
			var cand: String = str(pool[(off + j * 3) % pool.size()])
			if not picks.has(cand):
				picks.append(cand)
			j += 1
		var opts: Dictionary = {"utility": ["mix", "smoke2", "stun2"][seed_v % 3], "explosive": ["mix", "frag2", "krak2"][(seed_v / 3) % 3]}
		if es == _deathwatch_side:
			var choice: Dictionary = DWSetup.equipment_candidates(eng, es)[0]
			picks = choice["ids"]
			opts = choice["opts"]
		var res_e: Dictionary = eng.confirm_equipment(es, picks, opts)
		if not bool(res_e.get("ok", false)):
			_fail(tag, "confirm_equipment rejected %s: %s" % [str(picks), str(res_e.get("msg", ""))])
			eng.confirm_equipment(es, [])
	eng.confirm_equipment_reveal()
	guard = 0
	var tacs: Dictionary = {}
	while str(eng.state["phase"]) == "TACOP" and guard < 6:
		guard += 1
		var ts: String = eng.setup_side()
		var t_opts: Array = eng.tac_op_options(ts)
		var t_id: String = str(t_opts[(seed_v + (3 if ts == "B" else 0)) % t_opts.size()]["id"])
		if ts == _deathwatch_side:
			t_id = eng.default_tac_op(ts)
		var res_t: Dictionary = eng.choose_tac_op(ts, t_id)
		if not bool(res_t.get("ok", false)):
			_fail(tag, "choose_tac_op %s rejected: %s" % [t_id, str(res_t.get("msg", ""))])
			eng.choose_tac_op(ts, eng.default_tac_op(ts))
		tacs[ts] = eng.tac_op_of(ts)
	if _all_tacs:
		var cat: Array = KTEngine.tac_op_catalog(eng.state.season)
		for sid_f in ["A", "B"]:
			var f_id: String = str(cat[(seed_v + (5 if sid_f == "B" else 0)) % cat.size()]["id"])
			eng.state["sides"][sid_f]["tac_op"] = f_id
			tacs[sid_f] = f_id
	eng.auto_deploy_all()
	if str(eng.state["phase"]) != "INITIATIVE":
		_fail(tag, "setup did not reach INITIATIVE (stuck in %s)" % str(eng.state["phase"]))
		_rows.append("| %s | %d | - | - | - | - | ✘ setup |" % [map_id, seed_v])
		return

	var steps: int = 0
	var last_tp: int = 1
	var ok: bool = true
	while str(eng.state["phase"]) != "GAME_OVER" and ok:
		steps += 1
		if steps > MAX_STEPS:
			_fail(tag, "no GAME_OVER after %d steps (phase %s, tp %d, turn %s, active '%s')" % [MAX_STEPS, str(eng.state["phase"]), int(eng.state["tp"]), str(eng.state["turn_side"]), str(eng.state["active_op_uid"])])
			ok = false
			break
		ok = _step(eng, tag, seed_v)
		if ok:
			ok = _check(eng, tag, last_tp)
		last_tp = int(eng.state["tp"])
	_total_steps += steps
	var va: int = eng.get_total_vp("A")
	var vb: int = eng.get_total_vp("B")
	for sid in ["A", "B"]:
		var tid: String = str(tacs.get(sid, ""))
		_tac_played[tid] = int(_tac_played.get(tid, 0)) + 1
		if int(eng.state["sides"][sid]["vp_tac"]) > 0:
			_tac_scored[tid] = int(_tac_scored.get(tid, 0)) + 1
	var a: Dictionary = eng.state["sides"]["A"]
	var b: Dictionary = eng.state["sides"]["B"]
	_rows.append("| %s | %d | %s / %s | %d | %d : %d | %d/%d/%d : %d/%d/%d | %s |" % [
		map_id, seed_v, str(tacs.get("A", "")), str(tacs.get("B", "")), steps, va, vb,
		a["vp_key"], a["vp_tac"], a["vp_kill"], b["vp_key"], b["vp_tac"], b["vp_kill"], "✔" if ok else "✘"])


func _step(eng: KTEngine, tag: String, seed_v: int) -> bool:
	var phase: String = str(eng.state["phase"])
	if phase == "INITIATIVE":
		if not eng.init_pending():
			if not bool(eng.roll_initiative().get("ok", false)):
				_fail(tag, "roll_initiative refused")
				return false
			return true
		var t: String = str(eng.state["init"]["turn"])
		var dec_i: Dictionary = KTAI.decide_initiative_card(eng, t)
		var res_i: Dictionary = {}
		if dec_i["action"] == "choose":
			res_i = eng.choose_initiative(t,dec_i["first"])
		elif dec_i["action"] == "code":
			res_i = eng.assign_code(t,dec_i["number"])
		elif str(dec_i["action"]) == "card":
			res_i = eng.init_play_card(t, int(dec_i["card"]), int(dec_i["sign"]))
		else:
			res_i = eng.init_pass(t)
		if not bool(res_i.get("ok", false)):
			_fail(tag, "initiative card step refused: %s" % str(res_i.get("msg", "")))
			return false
		return true

	if phase == "STRATEGY":
		if eng.strategy_end_pending():
			return eng.confirm_strategy_end()["ok"]
		var side: String = str(eng.state["turn_side"])
		if not KTEngine.Tac26.plan(eng,side).is_empty() and KTEngine.Tac26.ai_plan(eng,side).ok:
			return true
		if side == _deathwatch_side and not eng.needs_primary_op(side):
			var choice := DWStrategy.decide(eng, side)
			var strategy_view := AIInterface.observe(eng, side)
			var result := AIInterface.submit(eng, side, AIInterface.command(strategy_view, "", choice))
			if result["ok"]:
				return true
			_fail(tag, "Deathwatch strategy refused: %s" % result.get("msg", ""))
			return false
		var dec: Dictionary = KTAI.decide_strategy_step(eng, side)
		var act: String = str(dec["action"])
		var res: Dictionary = {}
		if act == "primary":
			res = eng.choose_primary_op(side, "tac" if side == _deathwatch_side else ["key", "kill", "tac"][(seed_v + (1 if side == "B" else 0)) % 3])
		elif act == "envoy":
			res = eng.choose_envoy(side, str(dec["uid"]))
		elif act == "ploy":
			res = eng.use_strategic_ploy(side, str(dec["id"]))
		else:
			res = eng.pass_strategy(side)
		if not bool(res.get("ok", false)):
			_warn("strategy action '%s' refused" % act)
			res = eng.pass_strategy(side)
			if not bool(res.get("ok", false)):
				_fail(tag, "pass_strategy refused: %s" % str(res.get("msg", "")))
				return false
		return true

	if phase == "FIREFIGHT":
		if eng.has_guard_interrupt():
			_agent.discard_activation_steps()
			return _guard_response(eng, tag)
		var ai_side: String = str(eng.state["turn_side"])
		var tactical := _planner_mode != "legacy" and _planner_side in ["both", ai_side]
		var observation := AIInterface.observe(eng, ai_side)
		var active_uid: String = observation["active_uid"]
		if active_uid.is_empty():
			var pick: Dictionary
			if tactical:
				var started := Time.get_ticks_usec()
				var decision := _agent.choose_activation(eng, ai_side, 0)
				if decision["status"] == "waiting":
					decision = _agent.choose_activation(eng, ai_side, 1)
				_activation_times.append(float(Time.get_ticks_usec() - started) / 1000.0)
				pick = decision.get("choice", {})
				_count_metric(decision.get("code", "no_plan"))
				_count_exposure(decision)
			else:
				pick = KTAI.pick_operative_to_activate(eng, ai_side)
			if pick.is_empty():
				eng.pass_counteract(ai_side)
			else:
				var request := AIInterface.command(observation, pick["uid"], {"kind": "activate", "order": pick["order"]})
				var res_a := AIInterface.submit(eng, ai_side, request)
				if not bool(res_a.get("ok", false)):
					_fail(tag, "activate_operative refused: %s" % str(res_a.get("msg", "")))
					return false
			return true
		var op: Dictionary = eng.get_op(active_uid)
		if op.is_empty() or bool(op["incapacitated"]) or (int(op["ap_left"]) <= 0 and op["team_id"] != "IMP-DW"):
			if op.is_empty():
				eng.end_operative_activation()
				return true
			return _end_with_ai_command(eng, observation, tag)
		var started := Time.get_ticks_usec()
		var step_act := _agent.next_activation_action(eng, op) if tactical else KTAI.decide_next_operative_action(eng, op)
		if tactical:
			_action_times.append(float(Time.get_ticks_usec() - started) / 1000.0)
		if step_act.is_empty():
			return _end_with_ai_command(eng, observation, tag)
		var kind: String = str(step_act.get("kind", "end"))
		if kind == "move":
			var res_m := AIInterface.submit(eng, ai_side, AIInterface.command(observation, active_uid, step_act))
			if not bool(res_m.get("ok", false)):
				_agent.discard_activation_steps()
				_warn("AI move '%s' refused: %s" % [step_act["move_type"], res_m.get("msg", res_m["code"])])
				return _end_if_still_active(eng, active_uid, tag)
		elif kind in ["secure", "operate_hatch", "breach", "breach_charge"]:
			var res_secure := AIInterface.submit(eng, ai_side, AIInterface.command(observation, active_uid, step_act))
			if not res_secure["ok"]:
				_agent.discard_activation_steps()
				_warn("AI %s refused: %s" % [kind, res_secure.get("msg", res_secure["code"])])
				return _end_if_still_active(eng, active_uid, tag)
		elif kind == "unique":
			var res_u: Dictionary = eng.execute_unique_action(active_uid, str(step_act["ability_id"]))
			if not bool(res_u.get("ok", false)):
				_warn("AI unique '%s' refused" % str(step_act["ability_id"]))
				return _end_if_still_active(eng, active_uid, tag)
		elif kind == "target_action":
			var res_ta: Dictionary = eng.execute_target_action(active_uid, str(step_act["ability_id"]), str(step_act["target_uid"]))
			if not bool(res_ta.get("ok", false)):
				_warn("AI target_action '%s' refused" % str(step_act["ability_id"]))
				return _end_if_still_active(eng, active_uid, tag)
		elif kind == "guard" or kind == "firefight_ploy":
			var result := eng.execute_guard(active_uid, step_act["weapon_id"], step_act.get("ammo", "")) if kind == "guard" else eng.use_firefight_ploy(ai_side, step_act["id"], active_uid)
			if not result["ok"]:
				_fail(tag, "%s refused: %s" % [kind, result.get("msg", "")])
				return false
		elif kind == "shoot":
			_agent.discard_activation_steps()
			var def_s: Dictionary = eng.get_op(str(step_act["target_uid"]))
			var w_s: Dictionary = step_act["weapon"]
			var shot := DWCombat.commit_shot(eng, op, def_s, step_act)
			if shot.is_empty() or not _shoot(eng, op, def_s, w_s, shot, tag):
				_fail(tag, "shooting action refused or did not resolve")
				return false
			eng.complete_operative_action(op)
			_after_combat(eng)
		elif kind == "fight":
			_agent.discard_activation_steps()
			var def_f: Dictionary = eng.get_op(str(step_act["target_uid"]))
			if not eng.commit_melee_action_cost(op) or not _fight(eng, op, def_f, tag):
				_fail(tag, "fight rejected or did not resolve")
				return false
			eng.complete_operative_action(op)
			_after_combat(eng)
		else:
			return _end_with_ai_command(eng, observation, tag)
		return true

	_fail(tag, "unexpected phase %s" % phase)
	return false


func _count_metric(key: String) -> void:
	_bench[key] = int(_bench.get(key, 0)) + 1


func _count_exposure(decision: Dictionary) -> void:
	var choice: Dictionary = decision.get("choice", {})
	if float(choice.get("risk", 0.0)) <= 0.01:
		return
	_count_metric("exposed")
	for option: Dictionary in decision.get("candidates", []):
		if option["uid"] == choice["uid"] and option["risk"] + 0.5 < choice["risk"] \
				and option["vp"] >= choice["vp"] and option["score"] >= choice["score"] - 0.5:
			_count_metric("lower_risk_alternative")
			return


static func _percentile(samples: Array[float], quantile: float) -> float:
	if samples.is_empty():
		return 0.0
	var sorted := samples.duplicate()
	sorted.sort()
	return sorted[clampi(ceili(sorted.size() * quantile) - 1, 0, sorted.size() - 1)]


func _guard_response(engine: KTEngine, tag: String) -> bool:
	var offer := engine.get_guard_offer()
	if offer.is_empty():
		_fail(tag, "guard interrupt has no offer")
		return false
	var option := DWCombat.guard_response(engine, offer)
	if option.is_empty():
		engine.decline_guard_response()
		return true
	var response := engine.begin_guard_response(option["kind"], option["target_uid"])
	if response.is_empty():
		_fail(tag, "guard response refused")
		return false
	var watcher := engine.get_op(response["uid"])
	var target := engine.get_op(response["target_uid"])
	var resolved: bool
	if option["kind"] == "fight":
		watcher["dw_sweep_targets"] = []
		resolved = _fight(engine, watcher, target, tag)
	else:
		var shot := DWCombat.apply_scan(engine, watcher, target, response["weapon"], response["shot_eval"], option.get("auspex", false))
		resolved = _shoot(engine, watcher, target, response["weapon"], shot, tag)
	engine.finish_guard_response(DWCombat.rearm_weapon(engine, watcher["uid"]))
	return resolved


func _shoot(engine: KTEngine, attacker: Dictionary, defender: Dictionary, weapon: Dictionary, shot: Dictionary, tag: String) -> bool:
	var deathwatch: bool = attacker["team_id"] == "IMP-DW" or defender["team_id"] == "IMP-DW"
	var session := KTCombat.create_shooting_session(attacker, defender, weapon, shot, engine.state, engine.rng, not shot.get("point_blank", false), deathwatch)
	if deathwatch:
		for i in range(16):
			DWCombat.roll_attack(engine, session)
			DWCombat.finish_defence(engine, session)
			if not KTCombat.advance_next_shooting_target(session, 0, engine.state, engine.rng):
				break
	else:
		KTCombat.resolve_all_shooting_targets_auto(session, engine.state, engine.rng)
	engine.recalculate_objectives_and_kills()
	if session["step"] == "resolved" and session.get("pending_targets", []).is_empty():
		return true
	_fail(tag, "shooting session did not resolve (step %s)" % session["step"])
	return false


func _fight(engine: KTEngine, attacker: Dictionary, defender: Dictionary, tag: String) -> bool:
	var deathwatch: bool = attacker["team_id"] == "IMP-DW" or defender["team_id"] == "IMP-DW"
	var session := KTCombat.create_melee_session(attacker, defender, KTAI.pick_best_melee_weapon(attacker), KTAI.pick_best_melee_weapon(defender), engine.state, engine.rng, deathwatch)
	for i in range(60):
		match session["step"]:
			"melee_attack_pending", "melee_defence_pending":
				KTCombat.roll_melee_pool(session, engine.state, engine.rng)
			"melee_reroll":
				var pool: String = session["reroll_turn"]
				var rerolled := false
				var options := KTCombat.reroll_options(session, pool, engine.state)
				for mode in ["relentless", "ceaseless", "balanced"]:
					if mode in options:
						var indices := KTCombat.best_free_reroll(KTCombat.combat_dice(session, pool), session[pool]["effective_hit"], mode)
						if not indices.is_empty():
							rerolled = KTCombat.reroll_combat_dice(session, pool, indices, mode, engine.state, engine.rng)["ok"]
							break
				if not rerolled and not DWCombat.try_paid_reroll(engine, session, pool):
					KTCombat.pass_melee_reroll(session, pool, engine.state)
			"melee_pre_exchange":
				if DWCombat.use_digital_weapons(engine, session):
					KTCombat.use_digital_weapons(session, engine.state, engine.rng)
				else:
					KTCombat.skip_melee_pre_exchange(session, engine.state)
			"duel":
				var choice := KTCombat.choose_ai_melee_action(session, engine.state)
				if not KTCombat.execute_melee_step(session, choice, engine.state, engine.rng)["ok"]:
					_fail(tag, "melee step '%s' refused" % choice)
					return false
			"resolved":
				engine.recalculate_objectives_and_kills()
				return true
	_fail(tag, "melee duel did not resolve in 60 steps")
	return false


func _end_if_still_active(eng: KTEngine, uid: String, tag: String) -> bool:
	if str(eng.state.get("active_op_uid", "")) != uid:
		return true
	return _end_with_ai_command(eng, AIInterface.observe(eng, eng.state["turn_side"]), tag)


func _end_with_ai_command(eng: KTEngine, observation: Dictionary, tag: String) -> bool:
	var request := AIInterface.command(observation, observation["active_uid"], {"kind": "end"})
	var result := AIInterface.submit(eng, observation["side"], request)
	if not result["ok"]:
		_fail(tag, "end activation refused: %s" % result["msg"])
	return result["ok"]


## Mirrors MainGame._on_combat_modal_finished().
func _after_combat(eng: KTEngine) -> void:
	var act_uid: String = str(eng.state.get("active_op_uid", ""))
	if act_uid.is_empty():
		return
	var a_op: Dictionary = eng.get_op(act_uid)
	if a_op.is_empty() or bool(a_op["incapacitated"]) or (bool(eng.state["active_is_counteract"]) and int(a_op["ap_left"]) <= 0):
		eng.end_operative_activation()


func _check(eng: KTEngine, tag: String, last_tp: int) -> bool:
	var w: float = float(eng.state["map"]["width"])
	var h: float = float(eng.state["map"]["height"])
	var tp: int = int(eng.state["tp"])
	if tp < last_tp or tp < 1 or tp > 4:
		_fail(tag, "turning point went %d -> %d" % [last_tp, tp])
		return false
	for o in eng.state["operatives"]:
		var od: Dictionary = o
		var p: Vector2 = od["pos"]
		if not is_finite(p.x) or not is_finite(p.y):
			_fail(tag, "%s has a non-finite position" % str(od["uid"]))
			return false
		var off_board: bool = p.x < 0.0 or p.y < 0.0 or p.x > w or p.y > h
		if off_board and not (is_equal_approx(p.x, -99.0) and is_equal_approx(p.y, -99.0)):
			_fail(tag, "%s is off the board at %s" % [str(od["uid"]), str(p)])
			return false
		if int(od["ap_left"]) < 0:
			_fail(tag, "%s has negative AP (%d)" % [str(od["uid"]), int(od["ap_left"])])
			return false
		if int(od["wounds_cur"]) < 0 or int(od["wounds_cur"]) > int(od["wounds_max"]):
			_fail(tag, "%s wounds out of range (%d/%d)" % [str(od["uid"]), int(od["wounds_cur"]), int(od["wounds_max"])])
			return false
		if not bool(od["incapacitated"]) and int(od["wounds_cur"]) <= 0:
			_fail(tag, "%s has 0 wounds but is not incapacitated" % str(od["uid"]))
			return false
	for sid in ["A", "B"]:
		var ss: Dictionary = eng.state["sides"][sid]
		if int(ss["cp"]) < 0:
			_fail(tag, "side %s has negative CP" % str(sid))
			return false
		for k in ["vp_key", "vp_kill", "vp_tac"]:
			if int(ss[k]) < 0 or int(ss[k]) > 6:
				_fail(tag, "side %s %s out of range: %d" % [str(sid), str(k), int(ss[k])])
				return false
	return true


func _write_report() -> void:
	var dir: String = ProjectSettings.globalize_path("res://build/playtest")
	DirAccess.make_dir_recursive_absolute(dir)
	var basename := "report" if _planner_mode == "legacy" else "report-%s-%s" % [_planner_mode, _planner_side]
	var f := FileAccess.open(dir + "/" + basename + ".md", FileAccess.WRITE)
	if f == null:
		return
	f.store_line("# 全程对局测试报告")
	f.store_line("")
	f.store_line("- 对局数：%d，失败：%d，总步数：%d（平均 %d 步/局）" % [_games, _failures.size(), _total_steps, _total_steps / maxi(1, _games)])
	f.store_line("- 决策模式 %s，阵营 %s，激活决策 P95 %.0f ms，后续动作 P95 %.0f ms" % [
		_planner_mode, _planner_side, _percentile(_activation_times, 0.95), _percentile(_action_times, 0.95)])
	f.store_line("- 决策计数 %s" % _bench)
	f.store_line("")
	f.store_line("## 战术行动覆盖（选用次数 / 至少得 1VP 的次数）")
	f.store_line("")
	for t in _tac_played.keys():
		f.store_line("- %s：%d / %d" % [str(t), int(_tac_played[t]), int(_tac_scored.get(t, 0))])
	f.store_line("")
	f.store_line("## 警告（AI 的决定被引擎拒绝，已跳过）")
	f.store_line("")
	for wk in _warnings.keys():
		f.store_line("- %s × %d" % [str(wk), int(_warnings[wk])])
	f.store_line("")
	f.store_line("## 失败")
	f.store_line("")
	for fl in _failures:
		f.store_line("- " + fl)
	f.store_line("")
	f.store_line("## 明细")
	f.store_line("")
	f.store_line("| 地图 | 种子 | 战术行动 A / B | 步数 | VP A : B | 关键/战术/击杀 A : B | 结果 |")
	f.store_line("|---|---|---|---|---|---|---|")
	for r in _rows:
		f.store_line(r)
	f.close()
