extends SceneTree

const LD := KTEngine.Legion
const Dice := preload("res://src/core/kt_rule_dice.gd")
const Modal := preload("res://src/ui/kt_rule_dice_modal.gd")
var failed := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failed += 1


func run() -> void:
	var e := KTEngine.new(32)
	e.start_match("hotseat","A","sharpshooter","dueller",KTData.TOMB_WORLD_MAP_ID,{"A": LD.TEAM,"B": LD.TEAM})
	e.auto_deploy_all()
	e.auto_initiative()
	e.state.phase = "FIREFIGHT"
	e.state.turn_side = "A"
	e.state.map.terrains = []
	var a: Dictionary = e.state.operatives[0]
	var b: Dictionary = e.state.operatives[8]
	var other: Dictionary = e.state.operatives[9]
	var gun: Dictionary = e.state.operatives[2]
	var side: Dictionary = e.state.sides.A
	for op in e.state.operatives:
		if op.deployed:
			op.ready = false
	var area := LD.zone(e.state,"A")
	var home := LD.zone(e.state,"A",false)
	var towards := (area.get_center()-home.get_center()).normalized()
	var edge := area.get_center()+towards * minf(area.size.x,area.size.y)*0.5
	var marker := edge - towards*0.5
	side.ld_markers = [marker]
	for op in e.state.operatives:
		if op.deployed:
			op.pos = Vector2(1,1)
	check(LD.marker_check(e,"A",marker).ok and not LD.marker_check(e,"A",edge).ok,"标识本身仍须完全在范围内")
	check(e.validate_deploy_pos(gun,edge+towards*1.1).ok,"仅底座边缘进入标识范围即可具现")
	check(not e.validate_deploy_pos(gun,edge+towards*1.7).ok,"超出标识范围")
	b.pos = edge+towards
	check(not e.validate_deploy_pos(gun,b.pos).ok,"不能与敌人重叠")
	for id in ["ld_sword","ld_chain","ld_ancient","ld_spectral"]:
		var holder := Node3D.new()
		var model := KTModels3D._build_painted_mini(holder,holder,{"op_id":id},0.63,0.08)
		var mesh: MeshInstance3D = model.standee_mesh
		var scale := 1.7291 if id == "ld_ancient" else (1.0 if id == "ld_spectral" else 1.2195)
		check(is_equal_approx(mesh.scale.y, scale) and is_zero_approx(mesh.position.y+mesh.mesh.get_aabb().position.y*scale),"模型缩放与贴底 "+id)
		check(is_equal_approx(model.token_h,mesh.mesh.get_aabb().size.y*scale),"高度 "+id)
		holder.free()

	var host := Control.new()
	root.add_child(host)
	var modal := Modal.new()
	host.add_child(modal)
	var board := KillzoneView.new()
	host.add_child(board)
	board.bind_engine(e)
	var table := board.get_dice_3d()
	table.roll_initiative_dice(4,2,"A",true)
	var original := table._dice_entries
	var camera := board._sv.get_camera_3d()
	modal.bind(e,board)
	side.equipment = ["ld_tarot"]
	var cp: int = side.cp
	LD.ready(e,"A")
	await process_frame
	check(modal.visible and modal.stage == Modal.Stage.READY and modal.tray.prepared_count == 3,"塔罗 3D6")
	check(not host.can_process() and modal.can_process(),"暂停棋盘且保留骰盘输入")
	check(modal.tray._tray == table and board._sv.get_camera_3d()==board._check_camera,"桌面实体骰盘和特写镜头")
	var unique := {}
	for v in modal.current.faces:
		unique[v] = true
	check(side.cp == cp + 3 - unique.size(),"塔罗结果")
	var saved := e.rng.state
	modal.tray.throw_requested.emit()
	modal.advance()
	check(modal.stage == Modal.Stage.THROWING,"防重复投掷")
	await create_timer(1.1).timeout
	check(modal.stage == Modal.Stage.RESULT and not modal._effect.text.is_empty(),"动画后提示结果")
	check(table._dice_entries.size()==3 and table._dice_entries.all(func(d):return d.settled and d.val==modal.current.faces[d.idx]),"主游戏暂停时实体骰子仍按原始点数落定")
	modal.advance()
	check(host.can_process() and not modal.visible and e.rng.state == saved,"不重掷且恢复对局")
	check(board._sv.get_camera_3d()==camera and table.active_mode=="initiative" and is_same(original,table._dice_entries),"恢复镜头和原骰池")

	a.pos = Vector2(8,8)
	b.pos = Vector2(12,8)
	other.pos = Vector2(13.5,8)
	a.ready = true
	e.state.active_op_uid = a.uid
	a.ap_left = 3
	side.grenades = {"stun":1}
	var result := e.use_stun_grenade(a.uid,b.uid)
	await process_frame
	check(result.ok and result.rolls.size() == 2 and modal.pending.size() == 1,"震荡手雷每个目标一枚")
	for hit in result.rolls:
		check(modal.current.uid == hit.uid and modal.current.faces[0] == hit.roll and not modal.current.outcome.is_empty(),"手雷逐项结算")
		finish(modal)
	check(not modal.visible and a.ap_left == 2 and side.grenades.stun == 0,"震荡只扣一次")
	e.state.tp = 4
	a.ld_kills = 5
	b.pos = Vector2(10,8)
	other.pos = Vector2(8,10)
	e.rng.seed = 37
	LD.finish(e,a)
	await process_frame
	check(modal.current.values.size() == 5 and modal.current.sides == 3,"消散判定数量")
	check(modal.current.values.has(1) == a.incapacitated,"消散规则")
	check(a.incapacitated and modal.pending.size() == 2,"每名可见敌人单独结算")
	for i in modal.current.faces.size():
		check(modal.current.values[i] == ceili(float(modal.current.faces[i])/2.0),"D3 折算")
	while modal.visible:
		finish(modal)
	e.state.mode = "ai"
	e.state.human_side = "A"
	Dice.one(e.rng,6,"过热",b,"3+")
	await process_frame
	check(not modal.visible and modal.pending.is_empty() and host.can_process(),"AI 单骰不打断玩家")
	Dice.pool(e.rng,2,6,"多骰",b,"3+")
	await process_frame
	check(not modal.visible and host.can_process(),"纯 AI 多骰跳过展示")
	var pair := Dice.contest(e.rng,"双方对抗",b,"双方各掷一枚")
	await process_frame
	while modal.visible and not modal.pending.is_empty():
		finish(modal)
	check(modal.visible and modal.current.opposed,"AI 发起的双方拼骰仍需展示")
	var fixed: Vector3 = table._dice_entries[1].node.position
	var own: Vector3 = table._dice_entries[0].node.position
	table.shake_combat_dice(Vector2.ONE,Vector2.ONE,modal.tray.shake_index)
	check(table._dice_entries[1].node.position == fixed and table._dice_entries[0].node.position != own,"玩家只能摇动自己的骰子")
	check(modal._heading.text.contains(e.state.sides.A.name) and modal._heading.text.contains(e.state.sides.B.name),"拼骰使用双方小队名称")
	modal.advance()
	check(table._dice_entries[0].val==pair[1] and table._dice_entries[1].val==pair[0],"双方拼骰按 A 左 B 右排列")
	modal.reset()
	check(host.can_process() and board._sv.get_camera_3d()==camera,"中断投掷恢复镜头")
	modal.reset()
	host.queue_free()
	await process_frame
	var main: MainGame = preload("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	check(not main._rule_dice.visible and main.can_process(),"标题预览不弹骰盘")
	main._title_overlay.hide()
	main._sel_mode = "hotseat"
	main._start_new_battle()
	await process_frame
	check(main._rule_dice.visible and main._rule_dice.current.title.begins_with("战前拼骰") and main._rule_dice.tray._tray==main._killzone.get_dice_3d(),"战前拼骰使用棋盘实体")
	check(main._rule_dice.tray.shake_index == 0,"热座先摇左侧骰子")
	main._rule_dice.advance()
	check(main._rule_dice.tray.shake_index == 1 and main._rule_dice.stage == Modal.Stage.READY,"热座换手只摇右侧骰子")
	for i in 12:
		if not main._rule_dice.visible:
			break
		finish(main._rule_dice)
	check(main.can_process(),"拼骰后恢复主界面")
	main._open_settings()
	var tabs := main.find_child("SettingsTabs",true,false) as TabContainer
	check(tabs != null and tabs.get_tab_title(1)=="操作键位","设置提供键位页")
	main._settings_modal.hide()
	main._refresh_all_ui()
	await process_frame
	var winner := main.engine.setup_side()
	var take := main._context_hb.find_child("TakeInitiativeReroll",true,false) as Button
	check(take!=null and take.is_visible_in_tree(),"拼骰胜方可选择重投卡")
	if take != null:
		var zones := main._context_hb.get_children().filter(func(c):return c is Button and c != take and c.visible and c.text.contains("降落区"))
		check(zones.size() == 2 and zones.all(func(c):return c.size == take.size),"重投卡和两张降落区选项同尺寸")
		take.pressed.emit()
		var chooser := main.engine.setup_side()
		check(chooser!=winner and not main.engine.yield_prebattle(chooser),"对手不可再次让出选区")
		main.engine.choose_drop_zone(true)
		check(main.engine.state.sides[winner].init_cards==[KTEngine.INIT_CARD_REROLL],"战前胜方获得重投卡")
	main.engine.auto_deploy_all()
	main.engine.state.mode = "ai"
	main.engine.state.human_side = "A"
	main.engine.state.sides.B.tac_op = "26_line"
	main.engine.state.sides.B.tac_revealed = false
	main._refresh_all_ui()
	main._show_ai_tac_reveal()
	check(not main._card_lightbox.visible,"不提前透露对手任务")
	main.engine._tac_reveal("B")
	main._show_ai_tac_reveal()
	check(main._card_lightbox.visible and main._card_lightbox._title_lbl.text.contains("巩固防线"),"首次揭示展示原卡")
	main._card_lightbox.hide()
	main._show_ai_tac_reveal()
	check(not main._card_lightbox.visible,"揭示提示只弹一次")
	main.queue_free()
	await process_frame
	print("Rule dice: %d failed" % failed)
	quit(int(failed != 0))


func finish(modal: Modal) -> void:
	modal.advance()
	if modal.stage == Modal.Stage.READY:
		modal.advance()
	modal._delay.stop()
	modal._tick()
	modal.advance()
