extends SceneTree
const Routes := preload("res://src/core/kt_ai_routes.gd")
const Response := preload("res://src/core/kt_ai_enemy_response.gd")
const Warm := preload("res://src/core/kt_ai_prewarm.gd")
var failures := 0

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
	print("PASS: " if ok else "FAIL: ",label)


func compare(e: KTEngine, target: Dictionary, label: String, budget := 2) -> void:
	var memo := e._ai_responses
	var actual := Response.estimate(e,target,true,false,budget)
	var second := Response.estimate(e,target,true,false,budget)
	memo.enabled = false
	var fresh := Response.estimate(e,target,true,false,budget)
	memo.enabled = true
	check(var_to_bytes(actual)==var_to_bytes(fresh) and var_to_bytes(second)==var_to_bytes(fresh),label)


func _initialize() -> void:
	var e := KTEngine.new(110)
	e.start_match("ai","A","dueller","hardy","tomb_world_02_tts",{"A":"IMP-KAS","B":"IMP-DW"})
	e.auto_deploy_all()
	e.state["phase"] = "FIREFIGHT"
	e.state["turn_side"] = "A"
	e.state["tp"] = 2
	var gun: Dictionary = e.state["operatives"][0]
	var target: Dictionary = e.state["operatives"][-1]
	for unit: Dictionary in e.state["operatives"]:
		unit["deployed"] = unit == gun or unit == target
		unit["ready"] = unit["deployed"]
	gun["pos"] = Vector2(9,2.5)
	target["pos"] = Vector2(17,2.5)
	target["order"] = "engage"
	e.recalculate_objectives_and_kills()
	var before := var_to_bytes(e.state)
	var rng := e.rng.state
	var memo := e._ai_responses
	var warm := Warm.new()
	warm.poll(e)
	var deadline := Time.get_ticks_msec()+3000
	while warm._thread != null and warm._thread.is_alive() and Time.get_ticks_msec()<deadline:
		OS.delay_msec(5)
	warm.finish()
	var anchors := Routes.attack_anchors(gun,target,"reposition")
	var routes := Routes.routes(e,gun,"reposition",anchors,false)
	check(memo.stats().get("routes_hit",0)>0 and not routes.is_empty(),"Player-time worker prepares the same public routes")
	check(before==var_to_bytes(e.state) and rng==e.rng.state,"Prewarm does not consume game RNG or mutate the board")
	routes.clear()
	check(not Routes.routes(e,gun,"reposition",anchors,false).is_empty(),"Caller cannot mutate stored routes")
	var distant: Dictionary = e.state["operatives"][1]
	distant["deployed"] = true
	distant["pos"] = Vector2(25,19)
	var hits: int = memo.stats().get("routes_hit",0)
	e.state["tp"] = 3
	Routes.routes(e,gun,"reposition",anchors,false)
	check(memo.stats().get("routes_hit",0)>hits,"Same geometry survives a TP change and distant movement")
	distant["deployed"] = false
	e.state["active_op_uid"] = target["uid"]
	e.state["turn_side"] = "B"
	var old := e.state.duplicate(true)
	compare(e,target,"Closed gate")
	KTEngine._set_passage_open(e.state["map"],"hatch_80e743",true)
	compare(e,target,"Opening a gate invalidates routes")
	compare(e,target,"Larger search budget reuses pair without changing evidence",3)
	check(memo.stats().get("pair_hit",0)>0,"Per-enemy memo hit")
	var risk := Response.estimate(e,target,true,false,3)
	risk["details"].clear()
	risk["risk"] = -1
	compare(e,target,"Caller cannot mutate cached response",3)
	e.state["eq_markers"] = [{"kind":"smoke","side":"B","pos":target["pos"]}]
	compare(e,target,"Smoke changes shots while geometry survives")
	gun["apl_mod"] = 1
	gun["kas_vox"] = true
	compare(e,target,"Boosted AP cannot reuse an ordinary attack")
	target["pos"] += Vector2(0.35,0.2)
	target["order"] = "conceal"
	compare(e,target,"Changed target and order")
	e.state["eq_markers"].append({"kind":"kas_mine","side":"A","owner":"demo","pos":Vector2(11,2.5)})
	compare(e,target,"Mine on approach")
	gun["wounds_cur"] = 1
	compare(e,target,"Injury changes reach")
	e.state = old
	compare(e,e.get_op(target["uid"]),"Undo to original branch")
	e.start_match()
	check(e._ai_responses != memo and e._ai_responses.stats().is_empty(),"New match starts with an independent cache")
	print("Response cache: ",failures," failed")
	quit(int(failures>0))
