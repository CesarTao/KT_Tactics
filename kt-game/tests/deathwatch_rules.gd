extends SceneTree

const MAIN := preload("res://scenes/Main.tscn")

var failures := 0
var engine: KTEngine
var att: Dictionary
var def: Dictionary
var other: Dictionary

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	_check_strategies_and_shooting()
	_check_protector_melta()
	_check_equipment()
	await _check_cuff_picker()
	_check_melee()
	_check_marksman()
	_check_combat_controls()
	_check_sweep_after_guard()
	print("Deathwatch rules: %d failed" % failures)
	quit(1 if failures else 0)


func _setup(operative_id := "dw_sergeant", opposing_team := "CHAOS-PM") -> void:
	engine = KTEngine.new(37)
	engine.start_match("hotseat", "A", "sharpshooter", "dueller", KTData.DEFAULT_MAP_ID, {"A": "IMP-DW", "B": opposing_team})
	engine.auto_deploy_all()
	engine.state["phase"] = "FIREFIGHT"
	engine.state["turn_side"] = "A"
	engine.state["map"]["terrains"] = []
	att = engine.state["operatives"][0]
	def = engine.state["operatives"][5]
	other = engine.state["operatives"][6]
	for op: Dictionary in engine.state["operatives"]:
		op["deployed"] = op in [att, def, other]
	att["pos"] = Vector2(8, 8)
	def["pos"] = Vector2(13, 8)
	other["pos"] = Vector2(13, 11)
	_equip_profile(att, operative_id)
	engine.activate_operative(att["uid"], "engage")
	engine.state["sides"]["A"]["cp"] = 4
	engine.state["sides"]["B"]["cp"] = 4


func _equip_profile(op: Dictionary, id: String) -> void:
	for profile: Dictionary in KTData.get_team("IMP-DW")["operatives"]:
		if profile["id"] == id:
			op["op_id"] = id
			op["weapons"] = profile["weapons"].duplicate(true)
			return


func _check_strategies_and_shooting() -> void:
	_setup()
	var ploys := engine.get_strategic_ploy_options("A")
	_check(ploys.size() == 5, "Deathwatch offers four strategic ploys, including both Mission Tactics orders")
	engine.state["phase"] = "STRATEGY"
	_check(engine.use_strategic_ploy("A", "dw_mission_conceal")["ok"] and not engine.use_strategic_ploy("A", "dw_mission_engage")["ok"],
		"The two Mission Tactics orders spend a single strategic ploy use")
	engine.state["phase"] = "FIREFIGHT"
	def["order"] = "conceal"
	def["op_id"] = "dw_protector"
	def["team_id"] = "IMP-DW"
	var weapon := {"id": "test", "name": "Test", "attacks": 4, "hit": 3, "normal_dmg": 4, "crit_dmg": 5,
		"rules": {"piercing": 1, "piercing_crits": 2}}
	var shot := KTCombat.create_shooting_session(att, def, weapon, {"cover": "none"}, engine.state, engine.rng)
	_check(shot["rules"]["piercing"] == 0 and shot["rules"]["piercing_crits"] == 2, "Storm shield reduces Piercing but leaves Piercing Crits")
	_check(shot["rules"]["balanced"], "Mission Tactics grants Balanced against the selected order")
	var side: Dictionary = engine.state["sides"]["A"]
	var cp: int = side["cp"]
	for index in range(4):
		shot["atk_dice"][index]["val"] = [2, 2, 3, 4][index]
	def["keywords"] = ["帝国", "混沌"]
	_check(KTCombat.xenos_reroll_mode(shot, "atk_dice", engine.state).is_empty(), "Imperium takes priority over Chaos")
	def["keywords"] = []
	_check(KTCombat.xenos_reroll_mode(shot, "atk_dice", engine.state) == "xenos" and KTCombat.valid_reroll_selection(shot["atk_dice"], [0, 2], "xenos"), "Other factions allow any combination of dice")
	def["keywords"] = ["混沌"]
	_check(not engine.use_deathwatch_xenos(shot, "atk_dice", [0, 2], "xenos_face")["ok"], "Chaos disallows a mixed-face selection")
	_check(engine.use_deathwatch_xenos(shot, "atk_dice", [0], "xenos_face")["ok"] and shot["atk_dice"][0]["rerolled"] and not shot["atk_dice"][1]["rerolled"] and side["cp"] == cp,
		"Chaos allows a subset of one face, and the Sergeant pays for the first firefight ploy")
	_check(not engine.use_deathwatch_xenos(shot, "atk_dice", [1], "xenos_face")["ok"], "The Xenos ploy cannot be used a second time in the turning point")
	var melee := KTCombat.create_melee_session(def, att, KTAI.pick_best_melee_weapon(def), KTAI.pick_best_melee_weapon(att), engine.state, engine.rng, true)
	melee["step"] = "melee_reroll"
	melee["reroll_turn"] = "def"
	_check(KTCombat.xenos_reroll_mode(melee, "def", engine.state) == "xenos_face", "A Deathwatch retaliation checks the melee attacker's keywords")
	var b: Dictionary = engine.state["sides"]["B"]
	b["active_ploys"].append("漫长警戒")
	def["pos"] = engine.territory_rect("B").get_center()
	shot = KTCombat.create_shooting_session(att, def, weapon, {"cover": "none"}, engine.state, engine.rng)
	KTCombat.lock_in_shooting_attacks(shot, engine.state, engine.rng)
	_check(KTCombat.reroll_combat_dice(shot, "def_dice", [0], "long_vigil", engine.state, engine.rng)["ok"]
		and not KTCombat.reroll_options(shot, "def_dice", engine.state).has("long_vigil"), "Long Vigil grants one defence reroll per shot inside one's own territory")
	def["pos"] = Vector2(float(engine.state["map"]["width"]) * 0.5, float(engine.state["map"]["height"]) * 0.5)
	shot = KTCombat.create_shooting_session(att, def, weapon, {"cover": "none"}, engine.state, engine.rng)
	_check(not shot["long_vigil"], "A base straddling the centre line fails Long Vigil")
	b["active_ploys"].append("戮敌坚盾")
	def["pos"] = engine.territory_rect("A").get_center()
	_check(KTCombat._deathwatch_damage(def, 4, true, b, engine.state, shot) == 3 and KTCombat._deathwatch_damage(def, 5, false, b, engine.state, shot) == 5,
		"The Slaying Shield reduces only ordinary hits in enemy territory")

	_setup("dw_disruptor")
	weapon = att["weapons"][0]
	_check(engine.deathwatch_firefight_cost("A", "dw_advanced_auspex", def["uid"]) == 0 and engine.use_firefight_ploy("A", "dw_advanced_auspex", att["uid"], false, def["uid"])["ok"],
		"An unengaged Disruptor with line of sight grants a free scan")
	shot = KTCombat.create_shooting_session(att, def, weapon, {"cover": "standard", "obscured": true}, engine.state, engine.rng)
	_check(shot["rules"]["saturate"] and not engine.state["sides"]["A"].get("dw_command_used", []).has("firefight"), "The scan grants Saturate and leaves the Sergeant's discount unused")
	engine.end_operative_activation()
	_check(not att["dw_auspex_active"], "The scan expires with the current activation")


func _check_protector_melta() -> void:
	_setup("dw_protector", "IMP-KAS")
	att["wounds_cur"] = 15
	att["wounds_max"] = 15
	att["save"] = 2
	engine.state["sides"]["A"]["active_ploys"] = []
	engine.state["sides"]["B"]["equipment"] = ["kas_foregrip"]
	var profile: Dictionary = KTData.get_team("IMP-KAS")["operatives"].filter(func(op): return op["id"] == "kas_gunner_melta")[0]
	var melta: Dictionary = profile["weapons"][0]
	for defence: Array in [[2, 5], [2, 6], [6, 6]]:
		att["wounds_cur"] = 15
		att["incapacitated"] = false
		var shot := KTCombat.create_shooting_session(def, att, melta, {"cover": "none", "distance": 1.34}, engine.state, engine.rng, false)
		_check(shot["atk_dice"].size() == 3 and shot["auto_attack_normals"] == 1,
			"Foregrip supplies the fourth melta hit as an automatic normal")
		for index in range(3):
			shot["atk_dice"][index]["val"] = [5, 5, 6][index]
		KTCombat.lock_in_shooting_attacks(shot, engine.state, engine.rng)
		_check(shot["def_total"] == 2 and shot["def_dice"].size() == 2,
			"A Protector facing Piercing 2 rolls two defence dice")
		for index in range(2):
			shot["def_dice"][index]["val"] = defence[index]
		var forecast := KTCombat.shooting_forecast(shot, engine.state)
		KTCombat.finalize_shooting_resolution(shot, engine.state, engine.rng)
		_check(forecast["damage"] == 13.0 and forecast["kill"] == 0.0 and shot["total_damage_dealt"] == 13
			and att["wounds_cur"] == 2 and not att["incapacitated"],
			"The Protector survives the last report's melta shot with defence %s" % str(defence))


func _check_equipment() -> void:
	_setup("dw_breacher", "IMP-AOD")
	var side: Dictionary = engine.state["sides"]["A"]
	side["equipment"] = ["dw_rule_3", "dw_rule_4", "dw_rule_5", "dw_rule_6"]
	var melee := KTCombat.create_melee_session(att, def, KTAI.pick_best_melee_weapon(att), KTAI.pick_best_melee_weapon(def), engine.state, engine.rng, true)
	var hp: int = def["wounds_cur"]
	_check(not KTCombat.can_use_digital_weapons(melee, engine.state), "Digital Weapons is unavailable before either fighter rolls")
	KTCombat.roll_melee_pool(melee, engine.state, engine.rng)
	KTCombat.roll_melee_pool(melee, engine.state, engine.rng)
	KTCombat.pass_melee_reroll(melee, "att", engine.state)
	_check(not KTCombat.can_use_digital_weapons(melee, engine.state), "Digital Weapons waits for both fighters to pass rerolls")
	KTCombat.pass_melee_reroll(melee, "def", engine.state)
	var finished_rolls := var_to_str(melee["def"]["rolls"])
	_check(KTCombat.use_digital_weapons(melee, engine.state, engine.rng) and def["wounds_cur"] == hp - 1
		and not KTCombat.use_digital_weapons(melee, engine.state, engine.rng) and var_to_str(melee["def"]["rolls"]) == finished_rolls,
		"Digital Weapons does one damage after rerolls without replacing either pool")
	att["wounds_cur"] = 4
	_check(engine.execute_unique_action(att["uid"], "dw_cuff_heal")["ok"] and int(att["wounds_cur"]) in [5, 6, 7]
		and not engine.execute_unique_action(att["uid"], "dw_cuff_heal")["ok"], "The cuff rolls D3 healing and is used once per activation")
	var uid: String = att["uid"]
	_check(engine.pop_undo() and engine.get_op(uid)["wounds_cur"] == 4 and not engine.get_op(uid)["dw_cuff_used"], "Undo restores the cuff's use and wounds")
	att = engine.get_op(uid)
	side = engine.state["sides"]["A"]
	var weapon: Dictionary = att["weapons"][0]
	_check(engine.commit_shooting_action_cost(att, engine.apply_special_ammo(att, weapon, "severe")), "The first shot can spend special ammo")
	_check(not engine.get_special_ammo_choices(att, weapon).has("severe") and engine.commit_shooting_action_cost(att, engine.apply_special_ammo(att, weapon, "saturate"))
		and side["dw_ammo_reserve_used"], "Ammo Reserve allows a distinct second dose and spends its match use")
	var objective: Dictionary = engine.state["map"]["objectives"][0]
	att["pos"] = objective["pos"]
	def = engine.get_op(def["uid"])
	def["pos"] = att["pos"] + Vector2(2, 0)
	engine.state["tp"] = 2
	engine.state["objectives_state"][objective["id"]]["controlled_by"] = "A"
	att["ap_left"] = 0
	_check(not engine.get_available_actions(att)["secure"]["enabled"] and engine.execute_unique_action(uid, "dw_servo")["ok"], "Servo-thrall can be prepared without an AP or mission action")
	_check(engine.get_available_actions(att)["secure"]["cost"] == 0 and engine.execute_secure_objective(uid)["ok"]
		and side["dw_servo_used_tp"] == 2 and att["ap_left"] == 0, "Servo-thrall enables an engaged Secure at zero AP")

	_setup()
	engine.state["sides"]["A"]["equipment"] = ["dw_rule_5"]
	engine.state["active_op_uid"] = ""
	att["poisoned"] = true
	hp = att["wounds_cur"]
	_check(engine.activate_operative(att["uid"], "engage", true)["ok"] and not att["poisoned"] and att["wounds_cur"] == hp
		and att["dw_cuff_used"], "The cuff can clear poison before activation damage consumes a wound")


func _check_cuff_picker() -> void:
	_setup()
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	main.engine = engine
	main._title_overlay.hide()
	engine.state["sides"]["A"]["equipment"] = ["dw_rule_5"]
	att["poisoned"] = true
	att["apl_mod"] = -1
	main._refresh_all_ui()

	var slots := main.get_hotbar_slots().filter(func(slot):
		return str(slot.get_meta("ability_id", "")).begins_with("dw_cuff")
	)
	_check(slots.size() == 1, "The action bar offers one Bioscryer Cuff slot even when several effects apply")
	if slots.size() != 1:
		main.queue_free()
		return
	var hand: KTWidgets.SkillSlot = slots[0]
	var ap: int = att["ap_left"]
	_check(not engine.execute_unique_action(att["uid"], "dw_cuff")["ok"] and att["ap_left"] == ap,
		"An unselected Cuff slot cannot spend an action")
	hand.triggered.emit()
	var picker := main.find_child("BioscryerCuff", true, false) as Control
	_check(picker != null and picker.visible and not att["dw_cuff_used"], "Opening the Cuff picker does not use the equipment")
	if picker == null:
		main.queue_free()
		return
	await process_frame
	var window := picker.find_child("CuffWindow", true, false) as Control
	_check(window != null and window.get_global_rect().get_center().distance_to(main.get_viewport_rect().get_center()) < 2.0,
		"The Cuff window is centered in the viewport")
	var heal := picker.find_child("dw_cuff_heal", true, false) as KTWidgets.StratagemCard
	var poison := picker.find_child("dw_cuff_poison", true, false) as KTWidgets.StratagemCard
	var apl := picker.find_child("dw_cuff_apl", true, false) as KTWidgets.StratagemCard
	_check(heal != null and heal.disabled and poison != null and not poison.disabled and apl != null and not apl.disabled,
		"The picker shows all three cards and dims only the effect that does not apply")
	var cancel := picker.find_child("CancelCuff", true, false) as Button
	if cancel != null:
		cancel.pressed.emit()
	_check(not picker.visible and not att["dw_cuff_used"] and att["poisoned"] and att["apl_mod"] == -1,
		"Canceling the Cuff leaves its use and the operative's statuses intact")
	for slot in main.get_hotbar_slots():
		if slot.get_meta("ability_id", "") == "dw_cuff":
			slot.triggered.emit()
			break
	poison = picker.find_child("dw_cuff_poison", true, false) as KTWidgets.StratagemCard
	if poison != null:
		poison.played.emit()
	_check(not picker.visible and att["dw_cuff_used"] and not att["poisoned"] and att["apl_mod"] == -1 and att["ap_left"] == ap,
		"Selecting the poison card applies only that effect without spending AP")
	main.queue_free()


func _check_melee() -> void:
	_setup("dw_blademaster", "IMP-AOD")
	def["pos"] = Vector2(10, 8)
	other["pos"] = Vector2(8, 10)
	att["wounds_cur"] = 4
	var sweep: Dictionary = att["weapons"][2]
	var melee := KTCombat.create_melee_session(att, def, att["weapons"][1], KTAI.pick_best_melee_weapon(def), engine.state, engine.rng, true)
	_check(KTCombat.choose_melee_profile(melee, "att", sweep, engine.state, engine.rng) and melee["att"]["effective_hit"] == sweep["hit"],
		"The phase sweep profile is selectable and Adaptive Swordsmanship ignores injury")
	KTCombat.roll_melee_pool(melee, engine.state, engine.rng)
	KTCombat.roll_melee_pool(melee, engine.state, engine.rng)
	for pool: String in ["att", "def"]:
		for die: Dictionary in melee[pool]["rolls"]:
			die["val"] = 6
		KTCombat.pass_melee_reroll(melee, pool, engine.state)
	_check(not KTCombat.execute_melee_step(melee, "strike_crit", engine.state, engine.rng)["ok"] and KTCombat.execute_melee_step(melee, "parry_crit", engine.state, engine.rng)["removed"] == 1,
		"Adaptive Swordsmanship grants a separate opening parry, followed by the normal exchange")
	melee["step"] = "resolved"
	_check(KTCombat.phase_sweep_targets(melee, engine.state) == [other] and att["dw_sweep_targets"] == [def["uid"]], "Phase Sweep finds only new enemies in control range")

	_setup("dw_protector", "IMP-AOD")
	melee = KTCombat.create_melee_session(att, def, KTAI.pick_best_melee_weapon(att), KTAI.pick_best_melee_weapon(def), engine.state, engine.rng, true)
	melee["step"] = "duel"
	melee["att"]["crits"] = 1
	melee["def"]["crits"] = 2
	_check(KTCombat.execute_melee_step(melee, "parry_crit", engine.state, engine.rng)["removed"] == 2, "Shield blocks two successes using one die")

	_setup("dw_crusher", "IMP-AOD")
	att["actions_taken"].append("charge")
	melee = KTCombat.create_melee_session(att, def, KTAI.pick_best_melee_weapon(att), KTAI.pick_best_melee_weapon(def), engine.state, engine.rng, true)
	_check(melee["att"]["rules"]["brutal"] and melee["att"]["rules"]["ceaseless"], "The Crusher's hammer gains Brutal and Ceaseless after a charge")
	_check(KTCombat._deathwatch_damage(att, 3, false, engine.state["sides"]["A"], engine.state, melee) == 2, "The Crusher reduces incoming melee critical weapon damage")

	_setup("dw_headhunter", "IMP-AOD")
	att["dw_headtaker_unseen"] = [def["uid"]]
	melee = KTCombat.create_melee_session(att, def, KTAI.pick_best_melee_weapon(att), KTAI.pick_best_melee_weapon(def), engine.state, engine.rng, true)
	melee["step"] = "duel"
	melee["att"]["normals"] = 2
	melee["def"]["normals"] = 2
	KTCombat.execute_melee_step(melee, "strike_norm", engine.state, engine.rng)
	_check(melee["dw_bonus_strike"] and melee["turn"] == "attacker" and KTCombat.execute_melee_step(melee, "skip_ability", engine.state, engine.rng)["ok"],
		"The Headtaker may resolve a second strike or pass it before the target acts")


func _check_marksman() -> void:
	_setup("dw_marksman")
	var uid: String = att["uid"]
	att["guard_active"] = true
	att["guard_weapon"] = att["weapons"][0]
	att["ap_left"] = 0
	engine.state["guard_combat_uid"] = uid
	engine.state["guard_combat_kind"] = "shoot"
	_check(engine.dw_guard_rearm_weapons(uid).is_empty(), "The Marksman cannot rearm in a non-Close-Quarters killzone")
	engine.state["map"] = KTData.load_map("tomb_world_01")
	_check(engine.dw_guard_rearm_weapons(uid).size() == 2, "After a Close-Quarters Guard shot the Marksman can choose the new weapon")
	engine.finish_guard_response("dw_marksman_heavy")
	_check(att["guard_active"] and att["guard_weapon"]["id"] == "dw_marksman_heavy" and att["ap_left"] == 0 and att["shoot_count"] == 0,
		"Rearming does not spend AP or a normal shot")
	_check(not engine._has_counteract_available("A"), "The rearmed Marksman cannot Counteract in the same turning point")


func _check_combat_controls() -> void:
	var modal := DiceCombatModal.new()
	root.add_child(modal)
	_setup("dw_blademaster", "IMP-DW")
	var melee := KTCombat.create_melee_session(att, def, att["weapons"][1], KTAI.pick_best_melee_weapon(def), engine.state, engine.rng, true)
	modal.open_melee(engine, melee)
	var picker := modal._action_bar.get_node_or_null("MeleeProfile") as OptionButton
	_check(picker != null and picker.item_count == 2, "The sheet offers two blade profiles before rolling")
	if picker != null:
		picker.item_selected.emit(1)
		_check(melee["att"]["rules"].get("phase_sweep", false), "Changing the weapon in the sheet swaps the live melee pool")
	var weapon: Dictionary = att["weapons"][0]
	var shot := KTCombat.create_shooting_session(att, def, weapon, KTGeometry.evaluate_shot(att, def, weapon, engine.state), engine.state, engine.rng, true, true)
	modal.open_shooting(engine, shot)
	var scan := modal._action_bar.get_node_or_null("AdvancedAuspex") as Button
	_check(scan != null, "The shot offers Advanced Auspex before rolling")
	if scan != null:
		scan.pressed.emit()
		_check(modal.session["rules"].get("saturate", false) and modal.session["step"] == "attack_pending", "The scan rebuilds the live shot without rolling it")
	shot = modal.session
	KTCombat.roll_shooting_pool(shot, engine.rng)
	for die: Dictionary in shot["atk_dice"]:
		die["val"] = 1
	shot["atk_dice"][0]["val"] = 6
	KTCombat.lock_in_shooting_attacks(shot, engine.state, engine.rng)
	for die: Dictionary in shot["def_dice"]:
		die["val"] = shot["def_save"]
	modal._rebuild_ui()
	for event in shot["rule_events"]:
		modal._advance_rule_timeline(1.0)
	var transhuman := modal._action_bar.get_node_or_null("TranshumanPhysiology") as Button
	_check(transhuman != null and not transhuman.disabled, "The defender can use Transhuman after rolling a normal save")
	if transhuman != null and not transhuman.disabled:
		transhuman.pressed.emit()
		KTCombat.finalize_shooting_resolution(shot, engine.state, engine.rng)
		_check(shot["transhuman_used"] and shot["total_damage_dealt"] == 0, "Transhuman converts the normal save to block a critical hit")

	_setup()
	var ploy_shot := KTCombat.create_shooting_session(att, def, att["weapons"][0], {"cover": "none"}, engine.state, engine.rng)
	modal.open_shooting(engine, ploy_shot)
	var xenos := modal._sheet.find_child("Reroll_xenos_face", true, false) as Button
	_check(xenos != null and xenos.text.contains("“异形，决不饶恕”"), "Firefight ploys appear in double quotes in the dice sheet")

	var side: Dictionary = engine.state["sides"]["A"]
	side["equipment"] = ["dw_rule_3"]
	melee = KTCombat.create_melee_session(att, def, KTAI.pick_best_melee_weapon(att), KTAI.pick_best_melee_weapon(def), engine.state, engine.rng, true)
	modal.open_melee(engine, melee)
	_check(modal._action_bar.get_node_or_null("DigitalWeapons") == null, "Digital Weapons does not appear while the attack pool is unrolled")
	modal._roll_sheet_pool()
	modal._roll_sheet_pool()
	for pool: String in ["att", "def"]:
		for die: Dictionary in melee[pool]["rolls"]:
			die["val"] = 5
		modal._pass_sheet_reroll(pool)
	var skip := modal._action_bar.get_node_or_null("SkipDigitalWeapons") as Button
	_check(modal._action_bar.get_node_or_null("DigitalWeapons") != null and skip != null, "The attacker receives an optional Digital Weapons prompt after both reroll passes")
	if skip != null:
		skip.pressed.emit()
		_check(melee["step"] == "duel" and not side.has("dw_digital_used_tp"), "Skipping Digital Weapons starts the exchange and preserves the use")
	modal.queue_free()


func _check_sweep_after_guard() -> void:
	_setup("dw_blademaster", "IMP-AOD")
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	main.engine = engine
	main._title_overlay.hide()
	def["pos"] = Vector2(10, 8)
	other["pos"] = Vector2(8, 10)
	other["order"] = "engage"
	other["guard_active"] = true
	other["guard_weapon"] = engine.get_usable_ranged_weapons(other)[0]
	var sweep: Dictionary = att["weapons"][2]
	var melee := KTCombat.create_melee_session(att, def, sweep, KTAI.pick_best_melee_weapon(def), engine.state, engine.rng, true)
	KTCombat.roll_melee_pool(melee, engine.state, engine.rng)
	melee["step"] = "resolved"
	melee["dw_sweep_next"] = other["uid"]
	var ap: int = att["ap_left"]
	main._on_combat_modal_finished(melee)
	_check(engine.get_guard_offer().get("uid") == other["uid"] and not main._dice_modal.visible, "Completing the first sweep offers enemy Guard before the free follow-up")
	if engine.has_guard_interrupt():
		main._guard_prompt_decline.pressed.emit()
		_check(main._dice_modal.visible and main._dice_modal.session.get("forced_sweep", false)
			and main._dice_modal.session["defender_uid"] == other["uid"] and att["ap_left"] == ap,
			"Declining Guard resumes the selected free sweep with no extra AP")
	main.queue_free()


func _check(ok: bool, title: String) -> void:
	if not ok:
		failures += 1
	print("%s: %s" % ["PASS" if ok else "FAIL", title])
