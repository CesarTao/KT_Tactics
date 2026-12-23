extends SceneTree

const Trade := preload("res://src/core/kt_ai_exchange.gd")
const Planner := preload("res://src/core/kt_ai_tactical_planner.gd")
const Report := preload("res://src/ui/kt_ai_battle_report.gd")
const Agent := preload("res://src/core/kt_ai_decision_agent.gd")
var failures := 0


func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
	print(("PASS: " if condition else "FAIL: ") + message)


func _initialize() -> void:
	var board := KTEngine.new(703)
	board.start_match("hotseat","A","dueller","hardy","tomb_world_06_tts",{"A":"IMP-KAS","B":"IMP-DW"})
	board.auto_deploy_all()
	board.state["phase"] = "FIREFIGHT"
	board.state["turn_side"] = "B"
	board.state["tp"] = 2
	var side: Dictionary = board.state["sides"]["B"]
	var enemy: Dictionary = board.state["sides"]["A"]
	side["primary_op"] = "kill"
	enemy.merge({"tac_op":"dominate","tac_revealed":false,"primary_op":"tac"},true)
	var kas := []
	var actor := {}
	for op: Dictionary in board.state["operatives"]:
		if op["side"] == "A":
			kas.append(op)
		elif actor.is_empty():
			actor = op
	var uid: String = kas[0]["uid"]
	var uid2: String = kas[1]["uid"]
	var first := {"uid":"first","window":"next","pool":{0:0.5,8:0.5}}
	var second := {"uid":"second","window":"next","pool":{0:0.5,8:0.5},"exposure":1.0}
	check(Trade.loss_probability(15,[first,second],{}) == 0.25,"Two nonlethal guns can combine for a lethal result")
	check(Trade.loss_probability(15,[first,second],{"second":true}) == 0.0,"Removing a gunner prevents the combined kill")
	var boosted := {"uid":"gun","window":"next","pool":{5:1.0},"vox":{"uid":"gun","source":"vox","pool":{9:1.0},"weight":0.5}}
	var radio := {"uid":"vox","window":"next","pool":{4:1.0},"exposure":1.0}
	check(Trade.loss_probability(10,[boosted,radio],{}) == 0,"Communication replaces the gun and Vox actions instead of adding free attacks")
	check(Trade.loss_probability(8,[boosted],{}) == 0.5 and Trade.loss_probability(8,[boosted],{"vox":true}) == 0,"Conditional shooter and source use a single shared probability")
	var damage := float(actor["wounds_cur"])
	var lethal := {"window":"next","damage":damage,"uid":uid,"kill_pressure":1.0,"pressure":damage + 3}
	var hidden := Trade.evaluate(board,actor,{},[lethal])
	check(hidden["loss"] == 1 and hidden["enemy_kill_vp"] == 1 and hidden["enemy_tokens_vp"] == 0,
		"Elite casualty costs a kill grade without reading a hidden mission")
	enemy["tac_revealed"] = true
	var exposed := Trade.evaluate(board,actor,{},[lethal])
	check(exposed["enemy_tokens_vp"] == 2 and exposed["net_vp"] == -3,"A revealed Dominate adds two tokens for the exposed elite")
	enemy["primary_op"] = "kill"
	check(exposed == Trade.evaluate(board,actor,{},[lethal]),"Hidden enemy primary cannot change exchange")
	kas[1]["dominate_tokens"] = 2
	check(Trade.evaluate(board,actor,{},[lethal])["enemy_tokens_vp"] == 1,"Three-token cap")
	kas[1]["dominate_tokens"] = 0
	enemy["vp_tac"] = 6
	check(Trade.evaluate(board,actor,{},[lethal])["enemy_tokens_vp"] == 0,"Six VP cap")
	enemy["vp_tac"] = 0
	var saved := Trade.evaluate(board,actor,{uid:1.0},[lethal])
	check(saved["loss"] == 0 and saved["kill_vp"] == 0 and saved["next"] == 0,"Removing the only shooter prevents a reply, first of ten gives no grade")
	var guard := lethal.duplicate()
	guard["window"] = "guard"
	check(Trade.evaluate(board,actor,{uid:1.0},[guard])["loss"] == 1,"A prior guard reaction is not erased")
	var pair := Trade.evaluate(board,actor,{uid:1.0,uid2:1.0},[])
	check(pair["kill_vp"] == 2 and pair["kills"] == 2,"Two distinct casualties cross one threshold and earn the primary bonus once")
	var uncertain := Trade.evaluate(board,actor,{uid:0.5,uid2:0.5},[lethal])
	check(uncertain["kill_vp"] == 0.5 and uncertain["loss"] == 0.5,"Joint probabilities retain kill/retaliation correlation")
	var basic: Dictionary = kas[0].duplicate(true)
	var specialist := basic.duplicate(true)
	basic["weapons"] = [{"id":"a","attacks":4,"hit":3,"normal_dmg":3,"crit_dmg":4,"rules":{}}]
	specialist["weapons"] = [{"id":"b","attacks":4,"hit":3,"normal_dmg":6,"crit_dmg":7,"rules":{"piercing":2}}]
	check(Trade.force(board,specialist) > Trade.force(board,basic),"Remaining contribution uses the profile, not the operative name")
	var even := {"kills":0,"starting_count":5,"grade":0}
	check(Trade.grade_delta(even,even,1,true,true,false) == Vector2(1,1),"Simultaneous exchange cannot award a false grade lead")
	check(Trade.grade_delta(even,even,1,false,true,true) == Vector2(3,0),"Last TP grade lead before primary rounding")
	var plan := {"vp":2.7,"score":16.2,"score_components":{"vp":16.2}}
	Planner._settle_projection(plan,{"team":[],"reply":"none","reply_goal":"","uid":"","goal":""},-2.7)
	check(is_zero_approx(plan["score"]) and is_zero_approx(plan["vp"]),"Losing 2.7 projected VP cancels all 16.2 points")
	plan["exchange"] = exposed
	var detail := Report._score_details(plan)
	check(detail.contains("交换预估") and detail.contains("回应前净 VP"),"Report shows exchange and settled projection")
	var before := var_to_bytes(board.state)
	var sample_plan := {"_board":board,"uid":actor["uid"],"steps":[],"risk_details":[lethal],
		"attack_forecast":{"target_uid":uid,"kill_probability":0.6}}
	var samples := Planner._settlement_samples(sample_plan)
	check(samples.size() == 2 and samples.any(func(s): return s["board"].get_op(uid)["incapacitated"] and is_equal_approx(s["weight"],0.6))
		and samples.any(func(s): return not s["board"].get_op(uid)["incapacitated"] and is_equal_approx(s["weight"],0.4)),
		"Casualty and survivor get separate control projections")
	check(before == var_to_bytes(board.state),"Exchange projection does not change live board")
	var lead := {"vp":2.0,"risk":0.2,"score":12.0,"uid":"test","goal":"","order":"engage","category":"combat","exchange":uncertain}
	check(Agent._local_activation_reason([lead,{"score":0.0}]).is_empty(),"Expected kill points are not guaranteed gains")
	for tp in [2,3,4]:
		contest(board.copy_for_ai_estimate(),actor["uid"],uid,tp)
	print("AI exchange: %d failed" % failures)
	quit(int(failures > 0))


func contest(board: KTEngine, uid: String, rival: String, tp: int) -> void:
	board.state["tp"] = tp
	board.state["map"]["terrains"] = []
	board.state["map"]["objectives"] = [board.state["map"]["objectives"][0]]
	var goal: Dictionary = board.state["map"]["objectives"][0]
	goal["pos"] = Vector2(12,12)
	for op: Dictionary in board.state["operatives"]:
		op["deployed"] = op["uid"] in [uid,rival]
		op["ready"] = op["deployed"]
	board.get_op(uid).merge({"pos":Vector2(10.5,12),"apl_base":2},true)
	board.get_op(rival).merge({"pos":Vector2(17,12),"apl_base":3},true)
	board.recalculate_objectives_and_kills()
	board.activate_operative(uid,"conceal")
	board.state["objectives_state"][goal["id"]]["secured_by"] = "B"
	var plan := {"uid":uid,"_board":board,"vp":2.0,"score":12.0,"steps":[],"conditional":false,
		"score_components":{"vp":12.0},"risk_details":[]}
	Planner._rank_follow_ups([plan],{"tp":tp})
	check(plan.get("follow_up",{}).get("reply") == "objective" and is_equal_approx(plan["vp"],-2.0)
		and is_equal_approx(plan["score"],-12.0),"TP%d opponent flipping secured point and majority changes +2 to -2" % tp)
