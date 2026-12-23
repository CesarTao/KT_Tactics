extends SceneTree

const Crit := KTEngine.Crit
const Planner := preload("res://src/core/kt_ai_tactical_planner.gd")
var failures := 0
var e: KTEngine
var op: Dictionary
var uid: String
var home: String
var far: String
var mid: String


func check(ok: bool, note: String) -> void:
	if not ok:
		failures += 1
		print("FAIL: ",note)


func setup(id: int, goal := "A", year := 2026) -> void:
	e = KTEngine.new(104)
	e.start_match("hotseat","A","sharpshooter","dueller","tomb_world_26_04",{"A":"IMP-DW"},id,year)
	e.auto_deploy_all()
	home = Crit.objective(e,"A")
	far = Crit.objective(e,"B")
	mid = Crit.objective(e,"")
	e.state.merge({"phase":"FIREFIGHT","tp":2,"turn_side":"A"},true)
	e.state["map"]["terrains"] = []
	op = e.state["operatives"][0]
	uid = op["uid"]
	for fighter in e.state["operatives"]:
		fighter["deployed"] = fighter == op
	for obj in e.state["map"]["objectives"]:
		if obj["id"] == Crit.objective(e,goal):
			op["pos"] = obj["pos"]
	e.recalculate_objectives_and_kills()
	check(e.activate_operative(uid,"engage")["ok"],"activate %d"%id)
	e.state["tp"] = 1
	check(not e.get_available_actions(op)["secure"]["enabled"],"no TP1 action %d"%id)
	e.state["tp"] = 2


func use_action(destination := "") -> void:
	var prior: int = op["ap_left"]
	check(e.execute_secure_objective(uid,destination)["ok"] and op["ap_left"] == prior-1,Crit.NAMES[e.mission()])
	check(not e.execute_secure_objective(uid)["ok"],"once per activation")


func control(id: String, side: String) -> void:
	e.state["objectives_state"][id]["controlled_by"] = side


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	setup(1)
	use_action()
	control(home,"B")
	check(e.secure_gains() == {"A":2,"B":0},"persistent secure")
	setup(2)
	var baseline := Planner._score_view(e,op)
	var snapshot := var_to_bytes(e.state)
	check(preload("res://src/core/kt_deathwatch_ai.gd")._key_projection(e,op,op,home)["A"] == 1 and snapshot == var_to_bytes(e.state),"loot prediction preserves live state")
	use_action()
	check(e.op_vp("A","key") == 1 and Planner._score_view(e,op) > baseline,"immediate loot in AI valuation")
	op["actions_taken"].clear()
	check(not e.execute_secure_objective(uid)["ok"],"loot shared lock")
	for id in [mid,far]:
		Crit.perform(e,op,id,"")
	check(e.op_vp("A","key") == 2,"loot cap")
	e.state["tp"] += 1
	check(e.get_available_actions(op)["secure"]["enabled"],"loot resets")
	setup(3)
	use_action()
	control(home,"B")
	check(e.secure_gains()["B"] == 2,"transmission follows control")
	e.state["tp"] = 3
	check(e.secure_gains()["B"] == 0,"transmission resets")
	setup(4)
	Crit.ready(e)
	check(e.secure_gains()["A"] == 1,"alignment on ready")
	e.state["objectives_state"][home]["aligned"] = "B"
	use_action()
	check(e.secure_gains() == {"A":0,"B":0},"neutralise before aligning")
	setup(5)
	e.state["objectives_state"][home]["holy"] = "B"
	e.state["objectives_state"][home]["apl_b"] = 1
	check(not e.execute_secure_objective(uid)["ok"],"contested shrine")
	e.state["objectives_state"][home]["apl_b"] = 0
	use_action()
	e._score_key_op_end_of_tp()
	check(e.op_vp("A","key") == 2 and e.state["objectives_state"][home]["holy"] == "A","desecrate then consecrate")
	setup(6,"B")
	use_action()
	check(Crit.carrying(op) and not e.get_available_actions(op)["dash"]["enabled"],"key prevents dash")
	e.state["tp"] = 4
	check(e.secure_gains()["A"] == 3,"carried key and majority")
	op["carried"].clear()
	e._eq_marks().append({"kind":"key","side":"A","pos":op["pos"]})
	check(e.execute_unique_action(uid,"tac_pickup")["ok"] and Crit.carrying(op),"recover dropped key")
	setup(7)
	control(mid,"A")
	control(far,"A")
	use_action()
	check(e.op_vp("A","key") == 2 and e.secure_gains()["A"] == 1,"pulse immediate and end")
	check(not Crit.legal(e,op,mid),"once per side")
	setup(8)
	check(not e.execute_secure_objective(uid,home)["ok"],"reject home unlock")
	use_action(mid)
	control(mid,"A")
	e.state["tp"] = 4
	check(e.op_vp("A","key") == 1 and e.secure_gains()["A"] == 3,"central unlock")
	setup(8)
	use_action(far)
	control(far,"A")
	e.state["tp"] = 4
	check(e.op_vp("A","key") == 2 and e.secure_gains()["A"] == 4,"far unlock")
	setup(9)
	e.state.merge({"phase":"INITIATIVE","tp":2,"active_op_uid":""},true)
	for s in e.state["sides"].values():
		s["init_cards"] = []
	var cp: int = e.state["sides"]["A"]["cp"]
	e.state["init"] = {"roll":{"A":6,"B":1},"mod":{"A":0,"B":0},"resolved":false}
	e._resolve_initiative()
	check(not e.choose_initiative("B",true)["ok"],"only winner chooses")
	check(e.choose_initiative("A",false)["ok"] and e.state["initiative_side"] == "B","yield initiative")
	check(e.state["sides"]["B"]["init_cards"] == [2] and e.state["sides"]["A"]["cp"] == cp+2,"card follows loser and CP follows order")
	check(e.assign_code("B",3)["ok"] and not e.assign_code("A",3)["ok"],"code uniqueness")
	check(e.assign_code("A",2)["ok"] and e.assign_code("B",1)["ok"] and e.state["phase"] == "STRATEGY","assign order")
	control(mid,"A")
	e._score_key_op_end_of_tp()
	check(e.state["sides"]["A"]["sequence"] == [1,2] and e.state["codes"].is_empty() and e.op_vp("A","key") == 0,"collect before final")
	e.state["tp"] = 4
	e.state["codes"] = {home:3}
	e._score_key_op_end_of_tp()
	check(e.op_vp("A","key") == 3 and Crit.longest([1,6,4,5,5]) == 3,"longest sequence")
	setup(1)
	e.state["sides"]["A"]["equipment"] = ["dw_rule_4","dw_rule_5"]
	op["wounds_cur"] = 1
	e.state["active_is_counteract"] = true
	check(not e._servo_available(op) and e.get_dw_cuff_choices(op).is_empty(),"no reaction equipment")
	for name in ["dw_servo","dw_cuff_heal","dw_cuff_poison","dw_cuff_apl"]:
		check(not e.execute_unique_action(uid,name)["ok"],"reaction rejects "+name)
	e.state["active_is_counteract"] = false
	var gates: Dictionary = e.state["map"]["passage_features"]
	var ids := gates.keys().filter(func(k): return gates[k]["kind"] == "hatch")
	for i in range(2):
		gates[ids[i]]["blocker"]["rect"] = Rect2(op["pos"]+Vector2(0.95+i*0.3,0),Vector2(0.1,1))
	check(e.get_available_actions(op)["operate_hatch"]["targets"].size() >= 2,"two valid gates")
	check(not e.execute_terrain_action(uid,"operate_hatch","bad")["ok"],"stale gate rejected")
	const Commands := preload("res://src/core/kt_ai_interface.gd")
	var request := Commands.command(Commands.observe(e,"A"),uid,{"kind":"operate_hatch","target":ids[1]})
	check(Commands.submit(e,"A",request)["ok"] and gates[ids[1]]["open"] and not gates[ids[0]]["open"],"explicit farther gate")
	for id in range(1,10):
		setup(id)
		e.state["mode"] = "ai"
		e.state["human_side"] = "B"
		var view := preload("res://src/core/kt_ai_interface.gd").observe(e,"A")
		var forecast := preload("res://src/core/kt_ai_match_plan.gd").evaluate(view)
		check(view.get("mission") == id and not forecast.is_empty(),"AI public mission and plan %d"%id)
	test_2025()
	await test_ui()
	print("Crit ops: %d failed"%failures)
	quit(int(failures > 0))

func test_ui() -> void:
	var main: MainGame = preload("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	main._title_overlay.hide()
	main._sel_mode = "hotseat"
	main._sel_map_id = "tomb_world_26_04"
	main._season = 2026
	main._mission_id = 9
	main._start_new_battle()
	e = main.engine
	e.auto_deploy_all()
	e.state["tp"] = 2
	e.state["phase"] = "INITIATIVE"
	e.state["init"] = {"roll":{"A":6,"B":1},"mod":{"A":0,"B":0},"resolved":false}
	e._resolve_initiative()
	var modal := main._dice_modal
	modal.open_initiative(e,{"roll_a":6,"roll_b":1,"winner":"A"},true)
	await process_frame
	check(modal._action_bar.get_child_count() == 2,"winner gets both choices")
	var decision := KTAI.decide_initiative_card(e,"A")
	check(decision.get("action") == "choose" and e.init_choosing(),"AI compares orders without mutation")
	modal._choose_order("A",false,0)
	for i in 3:
		await process_frame
		check(modal._action_bar.get_child_count() == 6-i,"code buttons exclude used digits")
		var side: String = e.state["init"]["turn"]
		var choice := KTAI.decide_initiative_card(e,side)
		modal._choose_order(side,true,choice["number"])
	check(e.state["phase"] == "STRATEGY" and e.state["turn_side"] == "B","choice and codes enter strategy")
	modal.hide()
	main._on_initiative_modal_finished()
	e.state.merge({"phase":"FIREFIGHT","turn_side":"A"},true)
	op = e.state["operatives"][0]
	uid = op["uid"]
	op["pos"] = Vector2(14,12)
	e.activate_operative(uid,"engage")
	var gates: Dictionary = e.state["map"]["passage_features"]
	var ids := gates.keys().filter(func(k): return gates[k]["kind"] == "hatch")
	for i in 2:
		gates[ids[i]]["blocker"]["rect"] = Rect2(12.7 if i==0 else 15.2,11.65,0.15,0.7)
	main._refresh_all_ui()
	var view := main._killzone
	var ap: int = op["ap_left"]
	main._on_terrain_action_pressed(uid,"operate_hatch")
	check(view.interaction_mode == "passage" and op["ap_left"] == ap,"wait for model selection")
	await process_frame
	var click := view._cam.unproject_position(view.inches_to_world(Vector2(15.275,12),1.2))
	view._handle_left_click(click,false)
	check(gates[ids[1]]["open"] and not gates[ids[0]]["open"] and op["ap_left"] == ap-1,"ray picks only clicked gate")
	for n in [5,9]:
		main._season = 2025
		main._mission_id = n
		main._sel_map_id = "tomb_world_01_tts"
		main._start_new_battle()
		e = main.engine
		e.auto_deploy_all()
		planning(2 if n == 5 else 1)
		modal.open_initiative(e,{"roll_a":5,"roll_b":1,"winner":"A"},true)
		for i in 2:
			await process_frame
			check(modal._action_bar.get_child_count() == (6 if n==5 else 3),"2025 planning choices %d"%n)
			var side: String = e.state["init"]["turn"]
			var choice := KTAI.decide_initiative_card(e,side)
			check(choice["number"] in e.available_codes(),"AI planning selection")
			modal._choose_order(side,true,choice["number"])
		check(e.state["phase"] == "STRATEGY" and not e.state.has("secret_choice"),"2025 planning resolves")
		modal.hide()
		main._on_initiative_modal_finished()
	main.queue_free()
	await process_frame

func planning(tp: int) -> void:
	e.state.merge({"phase":"INITIATIVE","tp":tp,"active_op_uid":""},true)
	e.state["init"] = {"roll":{"A":5,"B":1},"mod":{"A":0,"B":0},"resolved":false}
	e._resolve_initiative()
	check(e.choose_initiative("A",true)["ok"] and e.code_pending(),"mission planning pending")


func test_2025() -> void:
	for n in range(1,10):
		setup(n,"A",2025)
		check(e.mission() == Crit.rules_id(2025,n) and e.mission_title() == Crit.title(2025,n),"2025 route %d"%n)
		var view := preload("res://src/core/kt_ai_interface.gd").observe(e,"A")
		check(not preload("res://src/core/kt_ai_match_plan.gd").evaluate(view).is_empty(),"AI outlook 2025 %d"%n)
	setup(4,"",2025)
	check(e.secure_gains()["A"] == 0 and not e.execute_secure_objective(uid,mid)["ok"],"orb excludes center")
	use_action(far)
	check(e.secure_gains()["A"] == 1 and e.state["orb"] == far,"move orb to enemy")
	check(e.pop_undo() and e.state["orb"] == mid,"undo orb")
	setup(5,"A",2025)
	planning(2)
	check(e.assign_code("A",1)["ok"] and e.assign_code("B",6)["ok"],"claim choices")
	control("obj_1","A")
	check(e.secure_gains()["A"] == 2 and e.secure_gains()["B"] == 1,"majority plus claims")
	planning(3)
	check(not e.assign_code("A",4)["ok"] and e.available_codes().size() == 4,"claim limited per marker")
	setup(6,"A",2025)
	op["ap_left"] = 2
	e.state["sides"]["A"]["equipment"] = ["dw_rule_4"]
	op["dw_servo_armed"] = true
	check(not e.execute_secure_objective(uid)["ok"],"no discount on battery")
	op["ap_left"] = 3
	check(e.execute_secure_objective(uid)["ok"] and op["ap_left"] == 0 and Crit.battery(op) == home,"battery TP2")
	op["pos"] = Vector2(13,10)
	e.recalculate_objectives_and_kills()
	e.state["tp"] = 4
	check(e.secure_gains()["A"] == 2,"carried marker scores")
	op["ap_left"] = 2
	check(not e.place_battery(op,op["pos"])["ok"],"cannot drop immediately")
	op["actions_taken"].clear()
	check(e.place_battery(op,Vector2(13,11))["ok"] and Crit.battery(op) == "","place battery")
	check(e.execute_secure_objective(uid)["ok"] and op["ap_left"] == 0,"TP4 costs one")
	op["incapacitated"] = true
	e.recalculate_objectives_and_kills()
	check(not e.state["objectives_state"][home].has("carrier") and e.secure_gains()["A"] == 0,"death drops battery")
	setup(7,"",2025)
	check(not e.execute_secure_objective(uid)["ok"],"download unavailable TP2")
	e.state["tp"] = 3
	use_action()
	check(e.op_vp("A","key") == 1 and e.secure_gains()["A"] == 0,"download excluded from majority")
	e.state["tp"] = 4
	op["actions_taken"].clear()
	check(not e.execute_secure_objective(uid)["ok"],"download only once")
	setup(8,"A",2025)
	use_action("compile")
	check(e.secure_gains()["A"] == 1,"compile lead")
	op["actions_taken"].clear()
	check(not e.execute_secure_objective(uid)["ok"],"shared compile limit")
	e.state["tp"] = 4
	op["ap_left"] = 2
	check(e.execute_secure_objective(uid,"compile")["ok"] and e.execute_secure_objective(uid,"upload")["ok"],"TP4 compile then upload")
	check(e.op_vp("A","key") == 2 and e.secure_gains()["A"] == 0,"upload all")
	setup(9,"A",2025)
	planning(1)
	e.assign_code("A",1)
	check(not e.state.has("disabled_point"),"secret until both")
	e.assign_code("B",2)
	check(e.state["disabled_point"] == "obj_3" and e.secure_gains()["A"] == 0,"different choices TP1")
	planning(2)
	var number := int(home.right(1))
	e.assign_code("A",number)
	e.assign_code("B",number)
	e.state.merge({"phase":"FIREFIGHT","active_op_uid":uid,"turn_side":"A"},true)
	op["ap_left"] = 2
	check(e.secure_gains()["A"] == 0 and e.execute_secure_objective(uid)["ok"] and op["ap_left"] == 0 and e.secure_gains()["A"] == 1,"same choices and reboot")
