extends SceneTree

const RESPONSE_PATH := "res://src/core/kt_ai_enemy_response.gd"
const Combat := preload("res://src/core/kt_deathwatch_combat_ai.gd")
var _failures := 0
var _response: Script


func _initialize() -> void:
	if not ResourceLoader.exists(RESPONSE_PATH):
		_check(false, "Opponent response estimator exists")
	else:
		_response = load(RESPONSE_PATH)
		_check(_response.can_instantiate(), "Opponent response estimator compiles")
		if _response.can_instantiate():
			_test_screen()
			_test_reposition()
			_test_double_move()
			_test_hatch()
			_test_shared_lane()
			_test_tomb_six()
			_test_melta_lane()
			_test_breach_and_charge()
			_test_guard_and_counteract()
			_test_separate_later_risk()
			_test_kasrkin_fire_chain()
	print("AI enemy response: %d failed" % _failures)
	quit(int(_failures != 0))


func _test_tomb_six() -> void:
	var e=KTEngine.new(80)
	e.start_match("ai","A","sharpshooter","dueller","tomb_world_26_06",{"A":"XEN-HOA","B":"IMP-DW"})
	e.auto_deploy_all()
	e.auto_initiative()
	var m=e.state.map
	e.state.operatives=[]
	e._roster_override={"A":["hoa_heavy_lance","hoa_flayer","hoa_agent","hoa_gunner_blaster","hoa_archsybarite_power"],"B":["dw_sergeant","dw_disruptor"]}
	e._spawn_roster("A",e._teams.A,m.spawn_a)
	e._spawn_roster("B",e._teams.B,m.spawn_b)
	var ops=e.state.operatives
	var spots=[Vector2(15.5,3.3),Vector2(14.3,3.5),Vector2(4.540218,3.019689),Vector2(2.015002,3.489059),Vector2(6.04743,6.201062),Vector2(13.95718,14.77008),Vector2(6.700167,7.2812)]
	for i in ops.size():
		ops[i].deployed=true
		ops[i].pos=spots[i]
	e.state.phase="FIREFIGHT"
	e.state.turn_side="B"
	e.state.active_op_uid=ops[5].uid
	ops[5].order="conceal"
	var before=var_to_bytes(e.state)
	var first=_response.estimate(e,ops[5])
	_check(first.gate.get("gunner") == ops[0].uid and first.gate.get("kind") == "dash_shoot" and first.gate_risk > 0, "Hatch 3 exposes concealed Sergeant to a heavy dash and shot")
	_check(before == var_to_bytes(e.state), "Shared lane search leaves the board unchanged")
	e._set_passage_open(m,"breach_1",true)
	e.state.tp=2
	ops[6].wounds_cur=7
	ops[4].wounds_cur=3
	ops[4].ready=false
	e.state.active_op_uid=ops[6].uid
	var second=_response.estimate(e,ops[6])
	_check(second.details.any(func(d): return d.uid == ops[3].uid and d.kind == "charge_fight"), "Blaster gunner can charge Disruptor through the open breach")


func _board(own: Vector2, other: Vector2, map_id := "tomb_world_01", teams := {}) -> KTEngine:
	var engine := KTEngine.new(992)
	engine.start_match("hotseat", "A", "dueller", "hardy", map_id, teams)
	engine.auto_deploy_all()
	for actor: Dictionary in engine.state["operatives"]:
		actor["deployed"] = false
		actor["ready"] = false
	var defender: Dictionary = engine.state["operatives"][0]
	var enemy: Dictionary = engine.state["operatives"][-1]
	defender.merge({"pos": own, "deployed": true, "ready": true, "order": "engage"}, true)
	enemy.merge({"pos": other, "deployed": true, "ready": true, "order": "engage"}, true)
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "A"
	engine.state["tp"] = 2
	engine.state["active_op_uid"] = defender["uid"]
	engine.recalculate_objectives_and_kills()
	return engine


func _weapons(heavy := false) -> Array[Dictionary]:
	var weapon := {"kind": "ranged", "id": "test_rifle", "name": "Test Rifle", "rules": {"heavy": heavy},
		"attacks": 4, "hit": 3, "normal_dmg": 4, "crit_dmg": 5}
	return [weapon]


func _test_reposition() -> void:
	var engine := _board(Vector2(10, 8), Vector2(5, 8))
	var defender: Dictionary = engine.state["operatives"][0]
	var enemy: Dictionary = engine.state["operatives"][-1]
	engine.state["map"]["terrains"] = [{"id": "screen", "kind": "heavy_wall", "rect": Rect2(7.0, 7.0, 0.5, 2.0), "elevation": 3.0}]
	engine.state["map"]["passage_features"] = {}
	enemy["weapons"] = _weapons()
	var before := var_to_bytes(engine.state)
	var rng := engine.rng.state
	var shallow: Dictionary = _response.estimate(engine, defender, false)
	var deep: Dictionary = _response.estimate(engine, defender)
	_check(shallow["next_risk"] == 0.0 and deep["next_risk"] > 0.0
		and deep["details"].any(func(d): return d["kind"] in ["reposition_shoot", "dash_shoot"]),
		"Next activation detects an enemy moving around a wall to shoot")
	_check(var_to_bytes(engine.state) == before and engine.rng.state == rng,
		"Enemy response search preserves the input board and random stream")
	enemy["weapons"] = _weapons(true)
	var heavy: Dictionary = _response.estimate(engine, defender)
	_check(heavy["next_risk"] == 0.0,"No remaining friendly action means no trigger for a new Guard")
	var ally: Dictionary = engine.state["operatives"][1]
	ally.merge({"ready":true,"deployed":true,"pos":Vector2(14,8),"weapons":[]},true)
	var exposed: Dictionary = _response.estimate(engine,defender)
	_check(exposed["next_risk"] > 0 and exposed["details"].any(func(d): return d.get("delayed_guard",false)), "Heavy gun can move and Guard before a friendly action")
	ally["weapons"] = _weapons()
	ally["weapons"][0].merge({"attacks":9,"hit":2,"normal_dmg":15,"crit_dmg":15},true)
	var protected: Dictionary = _response.estimate(engine,defender)
	_check(protected["next_risk"] < exposed["next_risk"],"A ready ally can shoot the new watcher first")


func _test_hatch() -> void:
	var engine := _board(Vector2(9.5, 16.8), Vector2(9.5, 10.0))
	var defender: Dictionary = engine.state["operatives"][0]
	var enemy: Dictionary = engine.state["operatives"][-1]
	enemy["weapons"] = _weapons(true)
	var shallow: Dictionary = _response.estimate(engine, defender, false)
	var deep: Dictionary = _response.estimate(engine, defender)
	_check(shallow["next_risk"] == 0.0 and deep["next_risk"] > 0.0
		and deep["details"].any(func(d): return d["kind"] == "operate_hatch_shoot"),
		"Opening a nearby hatch allows a legal shot during the same activation")
	_check(engine.state["map"]["open_passages"].is_empty(), "The hypothetical hatch stays shut in the input board")


func _test_double_move() -> void:
	var engine := _board(Vector2(13.5, 5), Vector2(3, 5))
	var defender: Dictionary = engine.state["operatives"][0]
	var enemy: Dictionary = engine.state["operatives"][-1]
	engine.state["map"]["terrains"] = []
	engine.state["map"]["passage_features"] = {}
	enemy["move_base"] = 6
	enemy["apl_base"] = 3
	enemy["weapons"] = _weapons()
	enemy["weapons"][0]["rules"]["range"] = 2.5
	var deep: Dictionary = _response.estimate(engine, defender)
	_check(deep["next_risk"] > 0.0
		and deep["details"].any(func(d): return d["kind"] in ["reposition_dash_shoot", "dash_reposition_shoot"]),
		"A short-range gun threatens only after combining Reposition and Dash")
	enemy["apl_base"] = 2
	deep = _response.estimate(engine, defender)
	_check(deep["next_risk"] == 0.0, "The same double move cannot leave AP for shooting on a 2 AP operative")


func _test_breach_and_charge() -> void:
	var engine := _board(Vector2(18.18, 16.8), Vector2(18.18, 10.0))
	var defender: Dictionary = engine.state["operatives"][0]
	var enemy: Dictionary = engine.state["operatives"][-1]
	enemy["apl_base"] = 3
	enemy["weapons"] = _weapons(true)
	var deep: Dictionary = _response.estimate(engine, defender)
	_check(deep["details"].any(func(d): return d["kind"] == "breach_shoot"),
		"Opening a breach and shooting is affordable with three AP")
	enemy["apl_base"] = 2
	deep = _response.estimate(engine, defender)
	_check(not deep["details"].any(func(d): return d["kind"] == "breach_shoot"),
		"Breaching with two AP leaves no action to shoot")
	engine.state["map"]["terrains"] = []
	engine.state["map"]["passage_features"] = {}
	enemy["pos"] = Vector2(18.18, 13)
	enemy["weapons"] = [{"kind": "melee", "id": "test_blade", "name": "Test Blade",
		"rules": {}, "attacks": 4, "hit": 3, "normal_dmg": 4, "crit_dmg": 5}]
	deep = _response.estimate(engine, defender)
	_check(deep["details"].any(func(d): return d["kind"] == "charge_fight"),
		"Charging and fighting is considered at the landing position")


func _test_guard_and_counteract() -> void:
	var engine := _board(Vector2(10, 8), Vector2(5, 8))
	var defender: Dictionary = engine.state["operatives"][0]
	var enemy: Dictionary = engine.state["operatives"][-1]
	engine.state["map"]["terrains"] = []
	engine.state["map"]["passage_features"] = {}
	enemy["weapons"] = _weapons()
	enemy["ready"] = false
	engine.state["sides"]["B"]["has_plague_bell"] = true
	enemy["guard_active"] = true
	enemy["guard_weapon"] = enemy["weapons"][0]
	var guard: Dictionary = _response.estimate(engine, defender)
	_check(guard["guard_risk"] > 0.0 and guard["next_risk"] == 0.0,
		"Only the guard interrupt is available when no ready operative remains")
	var shot := {"kind":"shoot","target_uid":enemy["uid"],"pool":{99:1.0}}
	var stopped: Dictionary = _response.after_first_shot(engine,defender,guard,[shot])
	_check(is_zero_approx(stopped["guard_risk"]) and guard["guard_risk"]>0,"Killing a watcher first cancels Guard without mutating cached risk")
	_check(_response.after_first_shot(engine,defender,guard,[{"kind":"move"},shot])["guard_risk"]==guard["guard_risk"],"A later shot cannot preempt a prior Guard trigger")
	shot["pool"] = {int(enemy["wounds_cur"])-1:1.0}
	var impaired: Dictionary = _response.after_first_shot(engine,defender,guard,[shot])
	_check(is_equal_approx(impaired["guard_risk"],guard["guard_risk"]),"Plague bell ignores the wound hit penalty")
	engine.state["sides"]["B"]["has_plague_bell"] = false
	impaired = _response.after_first_shot(engine,defender,guard,[shot])
	_check(impaired["guard_risk"] < guard["guard_risk"] and impaired["guard_risk"] > 0,"An injury before the interrupt reduces but does not remove fire")
	var hold: Dictionary = _response.estimate(engine, defender, true, false)
	_check(hold["guard_risk"] == 0.0, "Holding and ending the activation does not trigger immediate Guard")
	var still_ready: Dictionary = engine.state["operatives"][1]
	still_ready["deployed"] = true
	still_ready["ready"] = true
	still_ready["pos"] = Vector2(15, 6)
	var either: Dictionary = _response.estimate(engine,defender)
	_check(either["details"].filter(func(r): return r["uid"]==enemy["uid"]).size()==1,"Guard and Counteract are mutually exclusive for one enemy")
	var reaction: Dictionary = _response.estimate(engine, defender,true,false)
	_check(reaction["next_risk"] > 0.0
		and reaction["details"].any(func(d): return d["window"] == "counteract"),
		"An expended operative can threaten when Counteract is legal")


func _test_separate_later_risk() -> void:
	var engine := _board(Vector2(10, 8), Vector2(5, 8))
	var defender: Dictionary = engine.state["operatives"][0]
	engine.state["map"]["terrains"] = []
	var first: Dictionary = engine.state["operatives"][-1]
	first["weapons"] = _weapons()
	var original: Dictionary = _response.estimate(engine, defender, false)
	var second: Dictionary = engine.state["operatives"][-2]
	second.merge({"deployed": true, "ready": true, "order": "engage", "pos": Vector2(5, 11),
		"weapons": _weapons()}, true)
	var combined: Dictionary = _response.estimate(engine, defender, false)
	_check(is_equal_approx(combined["next_risk"], original["next_risk"])
		and combined["later_risk"] > 0.0 and combined["risk"] < 2.0 * combined["next_risk"],
		"Only one enemy acts in the next window, with the second recorded separately")


func _test_kasrkin_fire_chain() -> void:
	var engine := KTEngine.new(992)
	engine.start_match("hotseat", "A", "", "", "tomb_world_01", {"A": "IMP-DW", "B": "IMP-KAS"})
	engine.auto_deploy_all()
	var defender: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == "dw_sergeant")[0]
	var enemy: Dictionary = engine.state["operatives"].filter(func(op): return op["op_id"] == "kas_trooper")[0]
	for op: Dictionary in engine.state["operatives"]:
		op["deployed"] = op in [defender, enemy]
		op["ready"] = op["deployed"]
	defender.merge({"pos": Vector2(10, 8), "order": "engage"}, true)
	enemy.merge({"pos": Vector2(5, 8), "order": "engage"}, true)
	enemy["weapons"] = enemy["weapons"].filter(func(weapon): return weapon["id"] == "kas_lasgun")
	var weapon: Dictionary = enemy["weapons"][0]
	engine.state.merge({"phase": "FIREFIGHT", "turn_side": "A", "tp": 2, "active_op_uid": defender["uid"]}, true)
	engine.state["map"]["terrains"] = []
	engine.state["map"]["passage_features"] = {}
	engine.recalculate_objectives_and_kills()
	var clear := KTGeometry.evaluate_shot(enemy, defender, weapon, engine.state)
	var unmodified := Combat._shot_value(engine, enemy, defender, weapon, clear, false)
	var side: Dictionary = engine.state["sides"]["B"]
	side["active_ploys"] = ["灭敌弹幕"]
	side["kas_skills"] = ["focus"]
	var covered := clear.duplicate()
	covered.merge({"cover": "standard", "raw_cover": "standard"}, true)
	var scanned := covered.duplicate()
	scanned["kas_scanned"] = true
	var profile := KTCombat.shooting_profile(enemy, defender, weapon, clear, engine.state)
	var covered_profile := KTCombat.shooting_profile(enemy, defender, weapon, covered, engine.state)
	var scanned_profile := KTCombat.shooting_profile(enemy, defender, weapon, scanned, engine.state)
	_check(profile["rules"]["severe"] and profile["rules"]["piercing_crits"] == 1
		and not covered_profile["rules"].has("piercing_crits") and scanned_profile["rules"]["piercing_crits"] == 1
		and Combat._shot_value(engine, enemy, defender, weapon, clear, false)["damage"] > unmodified["damage"],
		"Fast shooting applies Focus and the clear or scanned target condition for Elimination Pattern")
	side["equipment"] = ["kas_scope"]
	var distant := covered.duplicate()
	distant["distance"] = 7.0
	var distant_profile := KTCombat.shooting_profile(enemy, defender, weapon, distant, engine.state)
	_check(distant_profile["cover_mode"] == "none" and distant_profile["rules"]["piercing_crits"] == 1
		and Combat._shot_value(engine, enemy, defender, weapon, distant, false)["damage"]
			> Combat._shot_value(engine, enemy, defender, weapon, covered, false)["damage"],
		"Long-range scope removes the retained cover save and enables Elimination Pattern")
	var protected := clear.duplicate()
	protected["protective"] = true
	_check(Combat._shot_value(engine, enemy, defender, weapon, protected, false)["damage"]
			< Combat._shot_value(engine, enemy, defender, weapon, clear, false)["damage"],
		"Fast shooting applies the protection save improvement to the rolled defence dice")
	var before := var_to_bytes(engine.state)
	var rng := engine.rng.state
	var dual: Dictionary = _response.estimate(engine, defender, true, false, 1)
	var fixed: Dictionary = _response.estimate(engine, defender, true, false, 0)
	var two_shots: bool = dual["details"].any(func(reply):
		return (reply["kind"] == "shoot_shoot" and reply["attack_count"] == 2
			and reply["attacks"][1]["target_hp"] < reply["attacks"][0]["target_hp"]))
	_check(two_shots
		and fixed["coverage"]["searched_actors"] == 0 and is_equal_approx(fixed["next_risk"], dual["next_risk"]),
		"Two legal stationary shots form one response, including in fixed-position coverage")
	_check(var_to_bytes(engine.state) == before and engine.rng.state == rng,
		"Forecasting both shots leaves battle state, equipment and RNG unspent")
	weapon["rules"]["limited"] = 1
	var limited: Dictionary = _response.estimate(engine, defender, false, false)
	_check(limited["details"].all(func(reply): return reply["attack_count"] == 1) and dual["next_risk"] > limited["next_risk"],
		"A limited rifle cannot reuse its only shot on the second action")
	weapon["rules"].erase("limited")
	enemy["apl_base"] = 3
	engine.state["map"]["terrains"] = [{"id": "screen", "kind": "heavy_wall", "rect": Rect2(7.0, 7.0, 0.5, 2.0), "elevation": 3.0}]
	var moved: Dictionary = _response.estimate(engine, defender, true, false, 1)
	_check(moved["details"].any(func(reply): return reply["kind"] in ["reposition_shoot", "dash_shoot"] and reply["attack_count"] == 1),
		"Reposition or Dash can open a shot but prevents Rapid Fire even with AP left")
	engine.state["map"]["terrains"] = []
	engine.state["active_op_uid"] = ""
	engine.state["initiative_side"] = "A"
	engine.state["sides"]["B"]["cp"] = 2
	var seize: Dictionary = _response.seize_reply(engine, defender)
	_check(seize.get("uid", "") == enemy["uid"] and seize.get("attack_count", 0) == 1
		and engine.state["sides"]["B"]["cp"] == 2,
		"Kasrkin can shoot once with Seize even when the defender wins initiative")
	enemy["order"] = "conceal"
	_check((_response.seize_reply(engine, defender) as Dictionary).is_empty(),
		"Seize does not switch a concealed Kasrkin to Engage for the forecast")


func _check(condition: bool, label: String) -> void:
	if not condition:
		_failures += 1
		printerr("  [FAIL] " + label)
	else:
		print("  [PASS] " + label)

func _test_screen() -> void:
	var b := _board(Vector2(8,10),Vector2(20,10))
	b.state["map"]["terrains"] = []
	b.state["map"]["passage_features"] = {}
	var d: Dictionary = b.state["operatives"][0]
	var gun: Dictionary = b.state["operatives"][-1]
	var scout: Dictionary = b.state["operatives"][-2]
	b.state["sides"]["B"]["team_id"] = "IMP-KAS"
	gun.merge({"weapons":_weapons(true),"team_id":"IMP-KAS","apl_base":2},true)
	scout.merge({"pos":Vector2(8,21),"move_base":7,"op_id":"kas_recon","team_id":"IMP-KAS","weapons":[],"ready":true,"deployed":true,"apl_base":2},true)
	b.state["eq_markers"] = [{"kind":"smoke","pos":d["pos"],"side":"A"}]
	var before := var_to_bytes(b.state)
	var scanned: Dictionary = _response.estimate(b,d,true,false)
	_check(before == var_to_bytes(b.state),"Scan projection leaves live state intact")
	scout["ready"] = false
	var alone: Dictionary = _response.estimate(b,d,true,false)
	_check(scanned["details"].any(func(r): return r.has("scan_uid")) and scanned["risk"] > alone["risk"],"Move then scan reduces smoke protection only for an available scout")
	gun["pos"] = Vector2(14,10)
	gun["weapons"] = _weapons()
	var close: Dictionary = _response.estimate(b,d,true,false)
	_check(close["details"].any(func(r): return r["landing"].distance_to(d["pos"]) <= 2.0+float(gun["base_radius"])+float(d["base_radius"])),"Shooter can move inside the two-inch smoke boundary")
	d.merge({"wounds_cur":15,"wounds_max":15},true)
	b.state["tp"] = 1
	var light: float = _response.harm(b,d,3,true)
	b.state["tp"] = 4
	_check(_response.harm(b,d,3,true)<light and _response.harm(b,d,8,true)>_response.harm(b,d,7,true)+3,"Late light wounds are cheap but crossing injury is costly")

func _test_shared_lane() -> void:
	var b := _board(Vector2(13.55771,16.44868),Vector2(12.3,3.3),"tomb_world_05_tts")
	KTEngine._set_passage_open(b.state["map"],"hatch_dbbb14",true)
	var victim: Dictionary = b.state["operatives"][0]
	victim["order"] = "conceal"
	var shooter: Dictionary = b.state["operatives"][-1]
	var profile: Dictionary = KTData.get_team("IMP-KAS")["operatives"].filter(func(o): return o["id"]=="kas_gunner_plasma")[0]
	shooter.merge({"weapons":profile["weapons"].duplicate(true),"order":"conceal","team_id":"IMP-KAS","op_id":profile["id"],"base_radius":profile["base_radius_inches"],"apl_base":2},true)
	var opener: Dictionary = b.state["operatives"][-2]
	opener.merge({"pos":Vector2(14.6,3.7),"apl_base":2,"order":"conceal","base_radius":profile["base_radius_inches"],"ready":true,"deployed":true,"weapons":[]},true)
	var before := var_to_bytes(b.state)
	var report: Dictionary = _response.estimate(b,victim,true,false)
	_check(report.get("gate",{}).get("gate") == "hatch_6d6f59" and report["gate_risk"] > 0,"05 south approach exposed by another operative opening the north hatch")
	_check(before == var_to_bytes(b.state),"Shared lane estimation does not move live models")
	opener["ready"] = false
	_check(_response.estimate(b,victim,true,false)["gate_risk"] == 0,"Spent opener cannot enable the same crossfire")

func _test_melta_lane() -> void:
	var b := _board(Vector2(16.53319,13.03713),Vector2(7.01852,12.0613),"tomb_world_26_02",{"A":"IMP-DW","B":"IMP-KAS"})
	b.state["tp"] = 3
	var victim: Dictionary = b.state["operatives"][0]
	victim.merge({"order":"conceal","base_radius":0.63,"wounds_cur":15,"wounds_max":15},true)
	var gun: Dictionary = b.state["operatives"][-1]
	var profile: Dictionary = KTData.get_team("IMP-KAS")["operatives"].filter(func(o): return o["id"]=="kas_gunner_melta")[0]
	gun.merge({"weapons":profile["weapons"].duplicate(true),"order":"conceal","team_id":"IMP-KAS","op_id":profile["id"],"base_radius":profile["base_radius_inches"],"apl_base":2,"apl_mod":1,"move_base":7},true)
	var opener: Dictionary = b.state["operatives"][-2]
	opener.merge({"pos":Vector2(7.179693,9.705801),"apl_base":2,"order":"conceal","base_radius":profile["base_radius_inches"],"ready":true,"deployed":true,"weapons":[]},true)
	for id in ["hatch_6","hatch_13","breach_16","breach_5"]:
		KTEngine._set_passage_open(b.state["map"],id,true)
	var before := var_to_bytes(b.state)
	var report: Dictionary = _response.estimate(b,victim,true,false)
	_check(report["gate_risk"] > 0 and report["gate"].get("gate") == "hatch_17" and report["gate"].get("gunner") == gun["uid"],"26-02 teammate opens hatch for melta reposition, dash and shoot")
	_check(before == var_to_bytes(b.state),"Gate and double move forecast leaves live state intact")
	opener["ready"] = false
	_check(_response.estimate(b,victim,true,false)["gate_risk"] == 0,"Spent opener cannot enable melta")
	KTEngine._set_passage_open(b.state["map"],"hatch_17",true)
	var opened: Dictionary = _response.estimate(b,victim,true,false)
	_check(opened["next_risk"] > 0 and opened["details"].any(func(d): return d["kind"] == "reposition_dash_shoot"),"Open hatch allows the same melta route directly")
	gun["apl_mod"] = 0
	_check(_response.estimate(b,victim,true,false)["next_risk"] == 0,"Two AP cannot pay for the double move and shot")
