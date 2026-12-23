extends SceneTree

const Maps := preload("res://src/core/kt_ai_map_analysis.gd")
const Planner := preload("res://src/core/kt_ai_tactical_planner.gd")
var failures := 0


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		print("FAIL: ", message)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var fourth := KTEngine.new(17)
	fourth.start_match("hotseat","A","dueller","hardy","tomb_world_04_tts")
	var map: Dictionary = fourth.state["map"]
	var links := Maps.support_gates(map,"B",Maps.graph(fourth,{}))
	check(links.has("hatch_cf3089"), "04 home-to-center lateral gate identified")
	check(not Maps.support_gates(map,"A",Maps.graph(fourth,{})).has("hatch_cf3089"), "Enemy home gate is not a friendly shortcut")
	fourth.auto_deploy_all()
	var center: Vector2 = fourth.state["map"]["passage_features"]["hatch_cf3089"]["blocker"]["rect"].get_center()
	var user: Dictionary = fourth.state["operatives"][-1]
	for op: Dictionary in fourth.state["operatives"]:
		op["deployed"] = op["side"] == user["side"]
		op["pos"] = center+Vector2(1,1)
	var bonus := Maps.link_benefit(fourth,user,"hatch_cf3089")
	check(bonus > 0 and bonus <= 0.3,"Multiple allies cannot inflate speculative gate reward")
	verify_equipped(false)
	verify_equipped(true)
	verify_equipped(true,"tomb_world_26_02")
	for id: String in KTData.TOMB_WORLD_26_IDS + KTData.TOMB_WORLD_MAP_IDS:
		verify(id)
	for id in ["tomb_world_01", KTData.MAP_IDS[0]]:
		var e := KTEngine.new(7)
		e.start_match("hotseat", "A", "dueller", "hardy", id)
		check(Maps.graph(e,{}) == null, "no profile for " + id)
	await overlay("tomb_world_06_tts")
	await overlay("tomb_world_26_02")
	print("AI map analysis: %d failed" % failures)
	quit(int(failures > 0))


func verify_equipped(swap: bool, id := "tomb_world_06_tts") -> void:
	var e := KTEngine.new(909)
	e.start_match("hotseat","A","dueller","hardy",id,{"A":"IMP-KAS","B":"IMP-DW"})
	var cache := {}
	var before := Maps.graph(e,cache)
	e.choose_drop_zone(swap)
	while e.state["phase"] == "SELECT":
		var side := e.setup_side()
		if not e.confirm_roster(side,e.default_roster(side))["ok"]:
			check(false,"roster")
			return
	e.confirm_roster_reveal()
	var picks := {"A":["UNI-EQ-lightbarricades","UNI-EQ-razorwire"],"B":["UNI-EQ-heavybarricade"]}
	while e.state["phase"] == "EQUIP":
		var side := e.setup_side()
		if not e.confirm_equipment(side,picks[side])["ok"]:
			check(false,"equipment")
			return
	e.auto_setup()
	var board: Dictionary = e.state["map"]
	var count: int = board["terrains"].size()
	for i in 4:
		e.ai_eq_deploy_next()
	var placed: int = board["terrains"].size() - count
	check((placed > 0 if swap else placed == 4) and e.state["phase"] == "DEPLOY","equipment setup")
	check(board["id"] == id,"stable id after setup: "+str(board["id"]))
	var graph := Maps.graph(e,cache)
	check(graph != null and graph != before,"equipped graph refreshed")
	check(int(board.get("terrain_revision",0)) == placed + int(swap),"terrain refresh")
	if swap:
		if id == "tomb_world_26_02":
			check(Maps.support_gates(board,"B",graph).has("hatch_2"),"02 support follows swapped territory")
		return
	e.auto_deploy_all()
	e.state["phase"] = "FIREFIGHT"
	e.state["turn_side"] = "B"
	e.state["tp"] = 1
	var picked := false
	for actor: Dictionary in e.state["operatives"]:
		if actor["side"] == "B":
			actor["ready"] = not picked
			picked = true
	var plans := Planner.activation_options(e,"B")
	check(plans.any(func(plan): return plan.has("map_analysis")),"equipped live candidate includes map details")


func verify(id: String) -> void:
	var e := KTEngine.new(7)
	e.start_match("hotseat", "A", "dueller", "hardy", id, {"A":"IMP-DW", "B":"IMP-KAS"})
	e.auto_deploy_all()
	e.state["phase"] = "FIREFIGHT"
	e.state["tp"] = 1
	var board: Dictionary = e.state["map"]
	var cache := {}
	var start := Time.get_ticks_msec()
	var g := Maps.graph(e,cache)
	check(g != null, id)
	if g == null:
		return
	if id in KTData.TOMB_WORLD_26_IDS:
		for objective: Dictionary in board["objectives"]:
			var goal: String = objective["id"]
			check(g.nodes.any(func(n): return n["goal"] == goal and n["kind"] == "contest"),id+goal+" contest")
			check(g.nodes.any(func(n): return n["goal"] == goal and n["kind"] == "watch"),id+goal+" watch")
			check(g.nodes.any(func(n): return n["goal"] == goal and n["kind"] == "stage"),id+goal+" stage")
		var middle := "obj_3" if id.ends_with("_02") else "obj_2"
		for side in ["A","B"]:
			var links := Maps.support_gates(board,side,g)
			for gate in links:
				check(board["passage_features"][gate]["kind"] == "hatch" and links[gate][1] == middle,id+side+" support via hatch")
			if id.ends_with("_02") and side == "A":
				check(links.has("hatch_2") and links.has("hatch_6"),"02 multi-door route to southern centre")
			if id.ends_with("_05") and side == "A":
				check(links.is_empty(),"05 teleport shortcut needs no speculative hatch")
			if id.ends_with("_06") and side == "B":
				check(links.has("hatch_24"),"06 southern link toward eastern beacon")
	var empty := {"map":board,"operatives":[]}
	var field := g.field(g.nodes[0]["pos"],6.0,false)
	for i in g.nodes.size():
		var node: Dictionary = g.nodes[i]
		check(is_finite(field["cost"][i]), id + " disconnected " + str(i))
		check(KTGeometry.is_valid_stand_pos(node["pos"],0.79,"",empty)["ok"], id + " stand " + str(i))
		if node.has("watch"):
			check(KTGeometry.has_visibility(node["pos"],0.79,0,node["watch"],0.5,0,board["terrains"]),id+" watch "+str(i))
	check(is_equal_approx(field["cost"][1],6.0), id+" teleport")
	var gates := 0
	for edge: Array in g.links:
		if edge[2] in ["","teleport"]:
			continue
		gates += 1
		var a := int(edge[0])
		var b := int(edge[1])
		var ap := 2 if edge[2].begins_with("breach") else 1
		check(g.neighbors[a][0][0] == b and g.neighbors[a][0][2] == ap,id+" gate AP")
		var old := e.state
		e.state = e.preview_open_hatch(edge[2])
		var opened := Maps.graph(e,cache)
		check(opened != g and opened.neighbors[a][0][2] == 0, id+" open")
		e.state = old
		check(Maps.graph(e,cache) == g, id+" undo")
	check(gates == board["passage_features"].size(),id+" all passages")
	print(id," graph and door branches ms ",Time.get_ticks_msec()-start)
	if id.ends_with("06_tts") and "--bench" in OS.get_cmdline_user_args():
		e.state["turn_side"] = "A"
		for supported in [false,true]:
			board["id"] = id if supported else "profile_disabled"
			start = Time.get_ticks_msec()
			var options := Planner.activation_options(e,"A")
			print("full DW supported=",supported," ms ",Time.get_ticks_msec()-start," choices ",options.size()," top ",options[0]["landing"])
	for side in ["A","B"]:
		e.state["turn_side"] = side
		var op := {}
		for actor: Dictionary in e.state["operatives"]:
			if actor["side"] == side and op.is_empty():
				op = actor
		var goal := Planner._goal_for(e,op,[],cache)
		var routes := Planner._routes(e,op,"reposition",goal,1,cache)
		check(not routes.is_empty(), id+side+" routes")
		var info := Maps.evaluate(e,op,g,goal,cache)
		check(info.has("direct") and info.has("support"), id+side+" influence")
		if id in KTData.TOMB_WORLD_26_IDS and side == "A":
			var snapshot := e.copy_for_ai_estimate()
			for piece: Dictionary in snapshot.state["operatives"]:
				piece["ready"] = piece["uid"] == op["uid"]
				piece["deployed"] = piece["ready"]
			snapshot.recalculate_objectives_and_kills()
			var choices := Planner.activation_options(snapshot,side)
			check(choices.any(func(p): return p.has("map_analysis") and p["landing"] != op["pos"]),id+" graph used in activation")
		if id.ends_with("06_tts"):
			for actor: Dictionary in e.state["operatives"]:
				actor["ready"] = actor["side"] != side or actor == op
			var before := var_to_bytes(e.state)
			var rng := e.rng.state
			start = Time.get_ticks_msec()
			var plans := Planner.activation_options(e,side)
			print(side," one actor ms ",Time.get_ticks_msec()-start," choices ",plans.size())
			check(plans.any(func(p): return p.has("map_analysis") and p["landing"] != op["pos"]),side+" staged plan")
			if not plans.is_empty():
				print(op["pos"]," -> ",plans[0]["landing"]," ",plans[0].get("map_analysis"))
			check(before == var_to_bytes(e.state) and rng == e.rng.state,side+" pure")
	if id.ends_with("06_tts"):
		threats(e,g)


func threats(e: KTEngine, g) -> void:
	var own: Dictionary = e.state["operatives"][0]
	var foe := {}
	for actor: Dictionary in e.state["operatives"]:
		actor["deployed"] = false
		if actor["side"] == "B" and foe.is_empty():
			foe = actor
	for actor: Dictionary in [own,foe]:
		actor["deployed"] = true
		actor["ready"] = true
		actor["order"] = "engage"
	var edge: Array = g.links[1]
	var a: Vector2 = g.nodes[int(edge[0])]["pos"]
	var b: Vector2 = g.nodes[int(edge[1])]["pos"]
	own["pos"] = a.move_toward(b,-0.5)
	foe["pos"] = b.move_toward(a,-0.5)
	e.state["turn_side"] = "A"
	var cache := {}
	var closed := Maps.evaluate(e,own,g,{},cache)
	check(closed["direct"] == 0 and closed["charge"] == 0, "wall prevents direct pressure")
	e.state = e.preview_open_hatch(edge[2])
	var opened := Maps.graph(e,cache)
	var exposed := Maps.evaluate(e,own,opened,{},cache)
	check(exposed["direct"] == 1 and exposed["charge"] == 1, "opening exposes both sides")
	foe["ready"] = false
	foe["counteracted_tp"] = true
	var later := Maps.evaluate(e,own,opened,{},cache)
	check(later["direct"] == 0 and later["later"] == 1,"spent threat deferred")
	e.state["tp"] = 4
	var point: Dictionary = e.state["map"]["objectives"][1]
	foe["pos"] = point["pos"]
	var contested := Maps.pressure(e,own,opened,cache)
	check(contested[point["id"]] < 0,"opposing holder counts")
	foe["deployed"] = false
	check(Maps.pressure(e,own,opened,cache)[point["id"]] == 0,"removed holder invalidates pressure")
	check(Maps.evaluate(e,own,opened,{},cache)["value"] == 0.0,"no TP5 staging")


func overlay(id: String) -> void:
	var main: MainGame = preload("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	main._sel_map_id = id
	main._sel_mode = "hotseat"
	main._title_overlay.hide()
	main._start_new_battle()
	await process_frame
	main.engine.auto_deploy_all()
	var view := main._killzone
	view.selected_uid = main.engine.state["operatives"][0]["uid"]
	var key := InputEventKey.new()
	key.keycode = KEY_F8
	key.pressed = true
	for mode in [1,2,3,0]:
		view._unhandled_key_input(key)
		check(view.ai_map_overlay.mode == mode, "overlay mode "+str(mode))
		await process_frame
		await process_frame
		if mode == 3:
			check(view.ai_map_overlay._cursor > 0, "overlay samples tactical nodes")
	main.queue_free()
	await process_frame
