extends CanvasLayer

const T := preload("res://src/core/kt_tac_2026.gd")
var game: KTEngine
var board: KillzoneView
var selected := []
var previous: ProcessMode
var caption: Label
var confirm: Button
var event: Dictionary
var finished: Callable


func open(e: KTEngine, view: KillzoneView, refresh: Callable) -> void:
	game = e
	board = view
	finished = refresh
	event = e.state.t26_events[0]
	previous = get_parent().process_mode
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_parent().process_mode = Node.PROCESS_MODE_DISABLED
	layer = 91
	var shade := ColorRect.new()
	shade.color = Color(0.02,0.02,0.04,0.20)
	add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel",KTTheme.make_panel_style(KTTheme.COL_PANEL,KTTheme.COL_BRASS,8,2,16,true))
	var body := VBoxContainer.new()
	panel.add_child(body)
	body.add_theme_constant_override("separation",8)
	caption = Label.new()
	caption.add_theme_color_override("font_color",KTTheme.COL_GOLD_BRIGHT)
	body.add_child(caption)
	var title := "%s 方 · %s" % [event.side,KTEngine.tac_op_info(event.id).name]
	if event.id=="26_spoils":
		shade.gui_input.connect(_spot)
		caption.text = title+" · 点击倒下特工控制范围内的落点"
		var victim := e.get_op(event.uid)
		var anchor := board.inches_to_world(event.pos,board.elevation_at_inches(event.pos)+0.1)
		var screen := board._cam.unproject_position(anchor)
		var pointer := Label.new()
		pointer.text = "▼ "+victim.name
		pointer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pointer.position = screen-Vector2(6,24)
		pointer.add_theme_color_override("font_color",KTTheme.COL_GOLD_BRIGHT)
		shade.add_child(pointer)
		var button := Button.new()
		button.text = "放在倒下处 · "+victim.name
		body.add_child(button)
		button.pressed.connect(func():_resolve(event.pos))
	else:
		caption.text = title+" · 选择一枚标记染血"
		var scroll := ScrollContainer.new()
		scroll.custom_minimum_size = Vector2(408,mini(320,(event.options.size()+event.get("blocked",[]).size())*48))
		body.add_child(scroll)
		var list := VBoxContainer.new()
		list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(list)
		for i in event.options.size():
			var mark: Dictionary = event.options[i]
			var button := Button.new()
			button.text = "%s  ·  (%.1f, %.1f)"%[T.label(mark),mark.pos.x,mark.pos.y]
			button.custom_minimum_size.y = 40
			list.add_child(button)
			if event.id=="26_blood":
				button.pressed.connect(func():
					selected = [i]
					_resolve())
			else:
				button.name = "ScanOption%d"%i
				button.text = "%s 方 · "%mark.side + button.text
				button.toggle_mode = true
				button.toggled.connect(func(on):
					if on:
						selected.append(i)
					else:
						selected.erase(i)
					_update_total())
		if event.id=="26_scan":
			for reason in event.get("blocked",[]):
				var blocked := Button.new()
				blocked.disabled = true
				blocked.text = "未控制 · "+reason
				blocked.custom_minimum_size.y = 40
				list.add_child(blocked)
			confirm = Button.new()
			confirm.name = "ConfirmScan"
			confirm.custom_minimum_size.y = 44
			_update_total()
			body.add_child(confirm)
			confirm.pressed.connect(_resolve)
	shade.add_child(panel)
	panel.position = Vector2(18,86)
	if event.id=="26_spoils" and board._cam.unproject_position(board.inches_to_world(event.pos)).x<480:
		panel.position.x = maxf(18,board.size.x-panel.get_combined_minimum_size().x-18)


func _update_total() -> void:
	var total := 0
	for i in selected:
		total += event.options[i].points
	caption.text = "%s 方 · 扫描敌阵 · 已选 %d 点（6/8 点得 1/2 VP）"%[event.side,total]
	confirm.text = "全部保留，结束结算" if selected.is_empty() else "移除选中的 %d 枚 · %d VP"%[selected.size(),2 if total>=8 else int(total>=6)]


func _spot(input: InputEvent) -> void:
	if input is InputEventMouseButton and input.button_index==MOUSE_BUTTON_LEFT and input.pressed:
		_resolve(board._ray_pick_board_inches(input.position))


func _input(input: InputEvent) -> void:
	if input is InputEventKey:
		get_viewport().set_input_as_handled()


func _resolve(pos := Vector2.INF) -> void:
	if is_queued_for_deletion():
		return
	if not T.decide(game,pos,selected):
		caption.text = "标记选择无效，请重新选择" if event.id=="26_scan" else "请在倒下特工的控制范围内放置标记"
		return
	get_parent().process_mode = previous
	hide()
	queue_free()
	finished.call()
