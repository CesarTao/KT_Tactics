extends SceneTree

const LD := KTEngine.Legion
const MAIN := preload("res://scenes/Main.tscn")
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var e := KTEngine.new(534)
	e.start_match("hotseat","A","sharpshooter","dueller",KTData.TOMB_WORLD_MAP_ID,{"A":LD.TEAM,"B":LD.TEAM})
	e.auto_deploy_all()
	check(e.state.phase == "INITIATIVE", "部署结束")
	check(e.state.operatives.filter(func(o): return o.deployed).size() == 4, "两人部署")
	for tp in 3:
		e.auto_initiative()
		for attempt in 12:
			if e.state.phase != "STRATEGY":
				break
			var side: String = e.state.turn_side
			if e.needs_primary_op(side):
				e.choose_primary_op(side,"key")
			elif e.state.sides[side].ld_markers.size() < 2:
				check(LD.place(e,side,LD.zone(e.state,side).get_center()).ok, "放标识")
			else:
				e.pass_strategy(side)
		check(e.state.phase == "FIREFIGHT", "进入交战")
		for i in 30:
			if e.state.phase != "FIREFIGHT":
				break
			var sid: String = e.state.turn_side
			if not LD.reserves(e,sid).is_empty():
				check(LD.auto_arrive(e,sid),"具现")
				check(e.get_op(e.state.active_op_uid).actions_taken.size() == 1, "已免费移动")
			elif e.count_ready_operatives(sid) == 0:
				e.pass_counteract(sid)
				continue
			else:
				for o in e.state.operatives:
					if o.side == sid and o.ready:
						if not o.deployed:
							check(not e.can_operative_be_selected_for_turn(o).ok,"提前具现")
							continue
						check(e.activate_operative(o.uid,"engage").ok,"激活")
						check(o.ap_left == (3 if LD.level(o,e.state) >= 2 else 2),"业火 APL")
						break
			e.end_operative_activation()
		check(e.state.operatives.filter(func(o):return o.deployed).size() == 8 + tp*4, "每轮双方各具现两名")
	check_assets()
	check_combat()
	check_effects()
	await check_interface()
	print("Legion of the Damned: %d failed" % failures)
	quit(int(failures > 0))


func check_assets() -> void:
	var team := KTData.get_team(LD.TEAM)
	check(KTEngine.validate_roster(team,team.canonical_roster).ok,"标准编制")
	var invalid: Array = team.canonical_roster.duplicate()
	invalid[3] = "ld_plasma"
	check(not KTEngine.validate_roster(team,invalid).ok,"禁止两种炮手同时上场")
	check(KTData.get_ploys(LD.TEAM,"战略计谋").size() == 4,"战略计谋")
	for o in team.operatives:
		check(KTData.load_tex(o.portrait) != null and KTData.load_tex(o.cards[0]) != null,o.id+" 卡面")
	for k in ["sword","chain","ancient","flamer","melta","plasma","spectral","spectral2","spectral3","spectral4"]:
		var spec := KTModels3D._mini_entry("ld_"+k)
		var mesh := load(spec.mesh) as Mesh
		check(mesh != null and mesh.get_aabb().size.y > 1.0 and KTData.load_tex(spec.diffuse) != null,"TTS "+k)


func check_combat() -> void:
	var e := KTEngine.new(42)
	e.start_match("ai","A","sharpshooter","dueller",KTData.DEFAULT_MAP_ID,{"A":"IMP-DW","B":LD.TEAM})
	e.auto_deploy_all()
	check(e.state.phase == "INITIATIVE", "AI部署")
	e.auto_initiative()
	var side: Dictionary = e.state.sides.B
	var ops: Array = e.state.operatives.filter(func(o):return o.side == "B")
	var s: Dictionary = ops[0]
	var banner: Dictionary = ops[1]
	var gun: Dictionary = ops[2]
	var foe: Dictionary = e.state.operatives[0]
	check(e.count_ready_operatives("B") == 4,"TP1 只有四次激活")
	check(not KTGeometry.evaluate_shot(foe,gun,foe.weapons[0],e.state).valid,"不能射击预备队")
	e.state.phase = "FIREFIGHT"
	e.state.turn_side = "B"
	e.state.map.terrains = []
	banner.pos = Vector2(5,5)
	s.pos = Vector2(7,5)
	foe.pos = Vector2(10,5)
	check(not e._counter_order(banner) and e._counter_order(s),"一级隐匿不能反应，二级可反应")
	check(e.activate_operative(banner.uid,"engage",false,Vector2.INF,"",true).ok,"旌旗激活")
	check(banner.ap_left == 3 and e._op_apl(banner,true) == 4,"旗手标识 APL")
	check(e.commit_shooting_action_cost(banner,banner.weapons[0]),"首次射击")
	check(not e.commit_shooting_action_cost(banner,banner.weapons[0]),"二级不允许双射击")
	e.end_operative_activation()
	e.state.turn_side = "B"
	e.state.tp = 3
	s.ready = false
	var zone := LD.zone(e.state,"B")
	var home := LD.zone(e.state,"B",false)
	var point := zone.get_center() + (zone.get_center()-home.get_center()).normalized()*2.0
	for o in e.state.operatives:
		if o.deployed and o.pos.distance_to(point) < 2:
			o.pos = Vector2(1,1)
	check(not LD.landing(e,gun,point).ok,"区外缺少具现标识")
	side.ld_markers = [point,home.get_center()]
	check(e.activate_operative(gun.uid,"conceal",false,point).ok,"从标识具现")
	check(gun.order == "engage" and side.ld_markers.size() == 1 and gun.actions_taken.has("reposition"),"消耗标识且强制交战")
	var melta: Dictionary = gun.weapons[1]
	check(e.commit_shooting_action_cost(gun,melta),"三级热熔")
	check(not e.commit_shooting_action_cost(gun,melta),"禁止两次热熔")
	side.equipment = ["ld_shells","ld_seal"]
	var pistol: Dictionary = gun.weapons[0].duplicate(true)
	pistol.ld_shells = true
	check(e.commit_shooting_action_cost(gun,pistol),"第二枪爆矢")
	side.active_ploys = ["咒缚爆矢","超自然伟力"]
	side.ld_malice = 3
	e.state.tp = 4
	var shot := KTCombat.shooting_profile(gun,foe,pistol,{},e.state)
	check(shot.normal_dmg == 4 and shot.crit_dmg == 5 and shot.lethal_thresh == 5,"四级伤害和致命")
	check(not shot.rules.has("devastating"),"幽魂子弹不过轮")
	e.state.tp = 3
	var sess := KTCombat.create_shooting_session(gun,foe,pistol,{"cover":"standard"},e.state,e.rng,false)
	check(sess.rules.saturate and sess.rules.devastating == 1 and sess.cover_mode == "none","幽魂子弹取消掩护保留")
	for die in sess.atk_dice:
		die.val = 1
	check("ld_malice" in KTCombat.reroll_options(sess,"atk_dice",e.state),"恨意可用")
	check(KTCombat.reroll_combat_dice(sess,"atk_dice",[0],"ld_malice",e.state,e.rng).ok and side.ld_malice == 2,"消耗恨意")
	check("ld_malice" not in KTCombat.reroll_options(sess,"atk_dice",e.state),"重掷后不可再次使用")
	KTCombat.legion_dice_use(sess,"atk_dice",e.state,"ld_seal")
	check(sess.atk_dice.filter(func(d): return d.get("locked",false)).size() == 2,"憎恶封印")
	var melee := KTCombat.create_melee_session(gun,s,gun.weapons[2],s.weapons[1],e.state,e.rng)
	check(melee.att.weapon.attacks == 5 and melee.att.rules.brutal,"超自然伟力")
	check(melee.def.normal_dmg == 5 and melee.def.crit_dmg == 7,"军士 TP3 四级")
	var hit := {"resolution_log":[],"ci_human_choices":true,"kind":"shooting"}
	e.state.mode = "hotseat"
	check(KTCombat._legion_halo_offer(hit,e.state,s,4),"钢铁光环询问")
	hit.ld_halo_next = true
	check(KTCombat._legion_block(hit,s) and not KTCombat._legion_halo_offer(hit,e.state,s,4),"光环每场一次")


func check_effects() -> void:
	var e := KTEngine.new(718)
	e.start_match("hotseat","A","sharpshooter","dueller",KTData.TOMB_WORLD_MAP_ID,{"A":LD.TEAM,"B":LD.TEAM})
	e.auto_deploy_all()
	e.auto_initiative()
	e.state.phase = "FIREFIGHT"
	e.state.turn_side = "A"
	var s: Dictionary = e.state.operatives[0]
	var victim: Dictionary = e.state.operatives[8]
	var enemy: Dictionary = e.state.operatives[9]
	var side: Dictionary = e.state.sides.A
	e.state.map.terrains = []
	e.state.map.open_passages = []
	side.cp = 6
	side.equipment = ["ld_ghost"]
	s.pos = Vector2(5,5)
	victim.pos = Vector2(11,5)
	enemy.pos = Vector2(12.5,5)
	check(e.activate_operative(s.uid,"engage").ok,"激活军士")
	var wall := {"kind":"heavy_wall","name":"墙","rect":Rect2(6.5,3,0.2,4)}
	e.state.map.terrains = [wall]
	var route: Array[Vector2] = [s.pos,Vector2(8,5)]
	check(not e.execute_move(s.uid,"reposition",route).ok,"无法直接穿墙")
	s.ld_form = true
	check(e.get_effective_move_inches(s,"reposition") == 4,"诡影形体移动属性")
	check(e.execute_move(s.uid,"reposition",route).ok and side.cp == 5 and not s.has("ld_form"),"穿墙后支付一次")
	e.state.map.terrains = []
	victim.pos = Vector2(9.5,5)
	var before: int = victim.wounds_cur
	LD.ghost_damage(e,s,victim)
	check(victim.wounds_cur < before and LD.ghost(e,victim).is_empty(),"幽火每轮一次")
	victim.wounds_cur = 0
	victim.incapacitated = true
	victim.killed_by = s.uid
	e.recalculate_objectives_and_kills()
	e.recalculate_objectives_and_kills()
	check(s.get("ld_kills",0) == 1 and e.state.has("ld_fear"),"击杀只统计一次")
	LD.resolve_fear(e,enemy.uid)
	check(side.cp == 4 and enemy.apl_mod == -1,"惊惧突袭")
	enemy.pos = Vector2(10,5)
	before = enemy.wounds_cur
	s.ld_martyr = true
	e.end_operative_activation()
	check(enemy.wounds_cur < before and s.wounds_cur < s.wounds_max and side.cp == 3,"永恒殉道者")
	e.state.tp = 4
	s.ld_kills = 50
	s.ld_martyr = true
	before = enemy.wounds_cur
	LD.finish(e,s)
	check(s.incapacitated and enemy.wounds_cur < before and side.cp == 3,"消散覆盖殉道者")


func check_interface() -> void:
	var main: MainGame = MAIN.instantiate()
	root.add_child(main)
	await process_frame
	(main.find_child("PlayAI",true,false) as Button).pressed.emit()
	(main.find_child("Training",true,false) as Button).pressed.emit()
	for sid in ["A","B"]:
		var picker := main.find_child("Team_"+sid+"_"+LD.TEAM,true,false) as Control
		check(picker != null and picker.is_visible_in_tree(),"选队 "+sid)
	main._title_overlay.hide()
	var eng := main.engine
	eng.start_match("hotseat","A","sharpshooter","dueller",KTData.TOMB_WORLD_MAP_ID,{"A":LD.TEAM,"B":LD.TEAM})
	eng.auto_deploy_all()
	eng.auto_initiative()
	main._killzone.bind_engine(eng)
	for side in ["A","B"]:
		eng.state.sides[side].primary_op = "key"
	var sid: String = eng.state.turn_side
	main._refresh_all_ui()
	check(main._strategy_cards_for(sid,true).any(func(c):return c.id == "ld_arrival" and not c.disabled),"战略卡")
	main._play_strategy_option(sid,"ld_arrival")
	await process_frame
	check(main._killzone.pick_ability == "ld_arrival","战略点选")
	var point := LD.zone(eng.state,sid).get_center()
	main._killzone.point_picked.emit(sid, point)
	check(eng.state.sides[sid].ld_markers.size() == 1 and main._killzone.pick_ability == "ld_arrival","连续放置")
	main._killzone.point_picked.emit(sid,point + Vector2(0.5,0.5))
	check(eng.state.turn_side != sid and main._killzone.pick_ability.is_empty(),"标识放置后交接")
	eng.state.phase = "FIREFIGHT"
	eng.state.turn_side = sid
	for op in eng.state.operatives:
		if op.deployed:
			op.ready = false
	main._refresh_all_ui()
	await process_frame
	var reserves := LD.reserves(eng,sid)
	check(reserves.size() == 6 and main._context_stage.visible,"预备队按钮")
	main._activate_local_operative(reserves[0].uid)
	check(main._killzone.interaction_mode == "deploy","地图具现入口")
	eng.state.sides[sid].cp = 3
	check(LD.auto_arrive(eng,sid),"从具现入口进入激活")
	main._killzone.clear_interaction()
	main._killzone.selected_uid = eng.state.active_op_uid
	main._refresh_all_ui()
	await process_frame
	check(main._skill_bar_panel.visible,"具现后显示行动栏")
	var active := eng.get_op(eng.state.active_op_uid)
	check(active.deployed and active.ap_left == 2 and active.actions_taken.has("reposition"),"具现不扣除 AP")
	main.queue_free()
	await process_frame
