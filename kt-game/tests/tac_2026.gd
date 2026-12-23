extends SceneTree
const T := KTEngine.Tac26
var failed := 0
var e: KTEngine
var a: Dictionary
var b: Dictionary
var c: Dictionary
var d: Dictionary
var h: Dictionary


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		failed += 1
		push_error(label)
	else:
		print("PASS ",label)


func setup(id: String) -> void:
	e = KTEngine.new(91)
	e.start_match("hotseat")
	e.auto_deploy_all()
	e.auto_initiative()
	var st := e.state
	st.tp = 2
	st.phase = "STRATEGY"
	st.turn_side = "A"
	st.consecutive_strategy_passes = 0
	st.map.terrains = []
	st.map.width = 30.0
	st.map.height = 22.0
	st.map.drop_zone_a = Rect2(0,0,4,22)
	st.map.drop_zone_b = Rect2(26,0,4,22)
	st.map.objectives[0].pos = Vector2(10,7)
	st.map.objectives[1].pos = Vector2(10,15)
	st.sides.A.tac_op = "26_"+id
	st.sides.B.tac_op = ""
	for op in st.operatives:
		op.pos = Vector2(2,2) if op.side=="A" else Vector2(28,20)
		op.order = "engage"
		op.ap_left = 3
		op.actions_taken = []
		op.base_radius = 0.6
		op.apl_base = 3
	var own := T.live(e,"A")
	var foes := T.live(e,"B")
	a = own[0]
	b = own[1]
	c = own[2]
	d = foes[0]
	h = foes[1]
	a.pos = Vector2(10,7)
	b.pos = Vector2(10,15)


func act(o: Dictionary, key: String, p := Vector2.INF, uid := "") -> bool:
	e.state.phase = "FIREFIGHT"
	e.state.turn_side = o.side
	e.state.active_op_uid = o.uid
	return T.perform(e,o,"tac_26_"+key,uid,p).ok


func points() -> int:
	e._score_tac_op_end_of_tp()
	return e.state.sides.A.vp_tac


func kill(o: Dictionary) -> void:
	o.killed_by = a.uid
	o.incapacitated = true
	o.wounds_cur = 0
	e.recalculate_objectives_and_kills()


func run() -> void:
	for season in [2025,2026]:
		var catalog := KTEngine.tac_op_catalog(season)
		var seen := {}
		for entry in catalog:
			seen[entry.archetype] = int(seen.get(entry.archetype,0))+1
			check(entry.implemented and KTData.load_tex(entry.card)!=null,"card "+entry.id)
		check(seen.size()==4 and seen.values().all(func(n):return n==3),"4x3 catalog")
		for team in KTData.PLAYABLE_TEAM_IDS:
			var game := KTEngine.new(2)
			game.start_match("hotseat","A","sharpshooter","dueller",KTData.DEFAULT_MAP_ID,{"A":team},1,season)
			var opts := game.tac_op_options("A")
			check(opts.size()==6 and opts.all(func(t):return t.id.begins_with("26_")==(season==2026)),"%s season %d"%[team,season])
	for key in ["seekers","scouts","eliminate"]:
		setup(key)
		var pool := [d.uid,h.uid,T.live(e,"B")[2].uid] if key=="eliminate" else [a.uid,b.uid,c.uid]
		check(T.choose(e,"A",pool).ok and not e.pass_strategy("B").ok and not T.choose(e,"B",[pool[0],pool[0]]).ok,"nomination "+key)
		check(T.choose(e,"B",pool.slice(0,2)).ok and e.state.turn_side=="B","reply "+key)
		if key=="seekers":
			check("seeker" in KTTheme.status_kinds_for(a,e.state) and KTTheme.is_seeker(b,e.state) and not KTTheme.is_seeker(c,e.state) and KTTheme.status_token_tex("seeker","A") != null,"Only confirmed seekers have security tokens")
			e.state.tp += 1
			check(not KTTheme.is_seeker(a,e.state),"Seeker status expires next TP")
			e.state.tp -= 1
		if key=="eliminate":
			kill(d)
			kill(h)
		if key=="scouts":
			a.pos = Vector2(23,6)
			b.pos = Vector2(23,15)
		check(points()==2,key)
	setup("line")
	a.pos = Vector2(14,10)
	check(T.choose(e,"A").ok and points()==2,"line")
	setup("ritual")
	check(not T.choose(e,"A",[],[Vector2(16,4)]).ok and T.choose(e,"A",[],[Vector2(18,9)]).ok,"ritual bounds")
	a.pos = Vector2(18,9)
	check(points()==2,"ritual")
	setup("flares")
	check(not T.choose(e,"A",[],[Vector2(19,5),Vector2(20,6)]).ok,"flare spacing")
	check(T.choose(e,"A",[],[Vector2(19,5),Vector2(21,15)]).ok,"flare plan")
	a.pos = Vector2(19,5)
	b.pos = Vector2(21,15)
	check(act(a,"flares") and not act(c,"flares") and act(b,"flares") and points()==2,"flares")
	setup("blood")
	check(T.choose(e,"A",[],[Vector2(10,7),Vector2(10,15),Vector2(16,9)]).ok,"three markers")
	d.pos = Vector2(12,7)
	kill(d)
	check(act(a,"blood") and points()==0,"anoint")
	e.state.tp=4
	check(points()==2,"blood end")
	setup("spoils")
	d.pos = Vector2(11,7)
	e.state.tp=1
	kill(d)
	check(not act(a,"spoils") and e.public_tac_op_of("A")=="26_spoils","TP1 drop only")
	e.state.tp=2
	check(act(a,"spoils") and points()==1 and a.ap_left==2,"spoils")
	setup("scan")
	d.pos = Vector2(13,7)
	h.pos = Vector2(13,15)
	d.apl_base = 4
	h.apl_base = 4
	h.apl_mod = -1
	check(act(a,"scan",a.pos) and not act(b,"scan",Vector2(10,13.1)) and act(b,"scan",b.pos),"scan distance")
	d.pos = Vector2(27,3)
	check(points()==2 and T.marks(e,"A","26_scan").is_empty(),"scan recorded base APL")
	setup("devices")
	d.pos = Vector2(10,7)
	a.pos = Vector2(7,7)
	b.pos = Vector2(7,8)
	check(act(a,"devices",a.pos) and act(b,"devices",b.pos) and points()==1,"devices distinct")
	a.pos = Vector2(1,1)
	b.pos = Vector2(1,1)
	d.pos = Vector2(7,7)
	check(act(d,"destroy") and T.marks(e,"A","26_devices").size()==1,"destroy")
	setup("sabotage")
	e.state.map.terrains = [{"kind":"heavy_wall","id":"wall","rect":Rect2(18,5,0.5,6),"elevation":3.0}]
	a.pos = Vector2(17,7)
	b.pos = Vector2(17,10)
	check(act(a,"sabotage",a.pos) and not act(b,"sabotage",b.pos) and points()==1,"sabotage")
	a.pos = Vector2(1,1)
	d.pos = Vector2(17,7)
	e.state.tp=3
	check(points()==1,"disabled")
	d.pos = Vector2(26,1)
	a.pos = Vector2(17,7)
	e.state.tp=4
	check(points()==2,"restored")
	setup("intercept")
	d.pos = Vector2(13,7)
	check(act(a,"intercept",Vector2.INF,d.uid) and T.targets(e,a).is_empty(),"intercept")
	check(points()==1 and a.carried.is_empty(),"plans cleanup")
	for key in ["line","flares","ritual","blood","seekers","scouts","eliminate"]:
		setup(key)
		check(T.ai_plan(e,"A").ok and (not e.state.has("t26_reply") or T.ai_plan(e,"B").ok),"AI "+key)
	for map_id in KTData.selectable_map_ids(2026):
		for side in ["A","B"]:
			for key in ["blood","flares","ritual"]:
				setup(key)
				e.state.map = KTData.load_map(map_id).duplicate(true)
				e.state.sides[side].tac_op = "26_"+key
				e.state.turn_side = side
				check(T.ai_plan(e,side).ok and T.marks(e,side,"26_"+key).size()==T.PLACES["26_"+key],map_id+" "+side+" "+key)
			check(T.same_room(e.state.map,Vector2(1,1),Vector2(2,1)),map_id+" nearby")
	setup("spoils")
	e.state.phase = "TACOP"
	e.state.sides.A.tac_op = ""
	e.state.setup.tac_side = "A"
	check(not e.choose_tac_op("A","dominate").ok and e.choose_tac_op("A","26_spoils").ok,"reject old card")
	setup("line")
	e.state.phase = "TACOP"
	e.state.season = 2025
	e.state.sides.A.tac_op = ""
	e.state.setup.tac_side = "A"
	check(not e.choose_tac_op("A","26_line").ok and e.choose_tac_op("A","dominate").ok,"reject new card")
	var main: MainGame = preload("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main._title_overlay.hide()
	setup("blood")
	main.engine = e
	main._killzone.bind_engine(e)
	main._refresh_all_ui()
	await process_frame
	var card := main._strategy_picker.find_child("Ploy_A_tac_26_plan",true,false) as Button
	check(card!=null and not card.disabled,"strategy card")
	if card!=null:
		card.pressed.emit()
		main._on_board_point_picked("A",Vector2(10,7))
		main._on_board_point_picked("A",Vector2(10,13))
		check(main._killzone.tac_draft.size()==2 and T.marks(e,"A","26_blood").is_empty(),"atomic draft")
		main._on_board_point_picked("A",Vector2(17,10))
		check(T.marks(e,"A","26_blood").size()==3 and e.state.turn_side=="B","board placement")
		e.tac_interactive = true
		d.pos = Vector2(10,10)
		kill(d)
		check(e.state.has("t26_events") and T.decide(e,Vector2.INF,[1]) and T.marks(e,"A","26_blood")[1].bloody,"choose blood")
	setup("spoils")
	main.engine = e
	main._killzone.bind_engine(e)
	e.tac_interactive = true
	e.state.phase = "FIREFIGHT"
	d.pos = Vector2(11,7)
	kill(d)
	main._refresh_all_ui()
	await process_frame
	await process_frame
	var prompt = main.get_children().filter(func(n):return n is MainGame.TacDecision)
	check(prompt.size()==1 and not main.can_process(),"spoils prompt")
	if not prompt.is_empty():
		prompt[0]._resolve(Vector2(21,7))
		check(e.state.has("t26_events"),"reject far spoils")
		prompt[0]._resolve(Vector2(11.6,7))
		check(main.can_process() and T.marks(e,"A","26_spoils")[0].pos==Vector2(11.6,7),"manual spoils")
	await process_frame
	setup("scan")
	main.engine = e
	main._killzone.bind_engine(e)
	e.tac_interactive = true
	e.state.phase = "FIREFIGHT"
	e._eq_marks().append({"side":"A","kind":"26_scan","points":8,"pos":a.pos})
	e._eq_marks().append({"side":"A","kind":"26_scan","points":2,"pos":b.pos})
	e._finish_turning_point()
	check(e.state.tp==2 and e.state.has("t26_events"),"pause scan scoring")
	await process_frame
	await process_frame
	prompt = main.get_children().filter(func(n):return n is MainGame.TacDecision)
	if not prompt.is_empty():
		var toggle: Button = prompt[0].find_child("ScanOption0",true,false)
		toggle.button_pressed = true
		check(prompt[0].selected==[0] and prompt[0].confirm.text.contains("2 VP"),"scan UI selects exact marker")
		prompt[0].confirm.pressed.emit()
	check(e.state.tp==3 and e.state.sides.A.vp_tac==2 and T.marks(e,"A","26_scan").size()==1,"selective scan redemption")
	setup("scan")
	e.tac_interactive = true
	e._eq_marks().append({"side":"A","kind":"26_scan","points":3,"pos":a.pos})
	e._eq_marks().append({"side":"B","kind":"26_scan","points":3,"pos":b.pos})
	e._eq_marks().append({"side":"A","kind":"26_scan","points":8,"pos":d.pos})
	e._finish_turning_point()
	check(e.state.t26_events[0].options.size()==2 and e.state.t26_events[0].blocked.size()==1,"scan uses control not ownership")
	check(not T.decide(e,Vector2.INF,[1,1]) and T.decide(e,Vector2.INF,[0,1]),"reject repeated selection and redeem both")
	check(e.state.sides.A.vp_tac==1 and e._eq_marks().size()==1 and e._eq_marks()[0].points==8,"two 3-point scans score once and leave uncontrolled marker")
	main.queue_free()
	await process_frame
	print("Tac 2026: %d failed"%failed)
	quit(int(failed>0))
