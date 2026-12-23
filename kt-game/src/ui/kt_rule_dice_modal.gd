extends CanvasLayer
## The live engine commits rolls with the action. Reveal each committed pool once,
## ahead of the next input or AI step. Simulations and undo snapshots have no UI.

const RollTray := preload("res://src/ui/kt_combat_roll_tray.gd")
const Dice := preload("res://src/core/kt_rule_dice.gd")
enum Stage { IDLE, READY, THROWING, RESULT }

var stage := Stage.IDLE
var pending: Array[Dictionary] = []
var current := {}
var tray: RollTray
var _heading: Label
var _title: Label
var _prompt: Label
var _readout: Label
var _effect: Label
var _button: Button
var _delay: Timer
var _game: KTEngine
var _previous_mode: ProcessMode
var _board: KillzoneView
var _table: TextureRect


func _ready() -> void:
	name = "RuleDice"
	layer = 95
	process_mode = Node.PROCESS_MODE_ALWAYS
	hide()
	_table = TextureRect.new()
	_table.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_table.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_table)
	var layout := VBoxContainer.new()
	_table.add_child(layout)
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var body := _strip(layout)
	_heading = _label(body,15,KTTheme.COL_BRASS)
	_title = _label(body,25,KTTheme.COL_TEXT)
	_prompt = _label(body,17,KTTheme.COL_MUTED)
	tray = RollTray.new()
	tray.name = "RuleRollTray"
	tray.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(tray)
	tray.throw_requested.connect(advance)
	body = _strip(layout)
	_readout = _label(body,21,KTTheme.COL_GOLD_BRIGHT)
	_effect = _label(body,17,KTTheme.COL_TEXT)
	_button = Button.new()
	_button.name = "RuleRollButton"
	_button.custom_minimum_size.y = 44
	_button.focus_mode = Control.FOCUS_NONE
	KTTheme.apply_accent_button(_button,KTTheme.COL_BRASS)
	_button.pressed.connect(advance)
	body.add_child(_button)
	_delay = Timer.new()
	_delay.one_shot = true
	add_child(_delay)
	_delay.timeout.connect(_tick)


func _strip(layout: VBoxContainer) -> VBoxContainer:
	var center := CenterContainer.new()
	layout.add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel",KTTheme.make_panel_style(KTTheme.COL_PANEL,KTTheme.COL_BRASS,8,2,12,true))
	center.add_child(panel)
	var body := VBoxContainer.new()
	body.custom_minimum_size.x = 660
	body.add_theme_constant_override("separation",4)
	panel.add_child(body)
	return body


func _label(body: Control, size_px: int, tint: Color) -> Label:
	var label := Label.new()
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size",size_px)
	label.add_theme_color_override("font_color",tint)
	body.add_child(label)
	return label


func bind(game: KTEngine, board: KillzoneView) -> void:
	reset()
	_board = board
	_game = game
	_game.rng.set_meta(Dice.SINK, _enqueue)


func reset() -> void:
	if _game != null:
		_game.rng.remove_meta(Dice.SINK)
		_game.rng.remove_meta(&"last_rule_roll")
	_game = null
	_delay.stop()
	pending.clear()
	_close()


func _close() -> void:
	if stage != Stage.IDLE:
		tray.reset()
		tray.use_table_tray(null)
		_table.texture = null
		_board.finish_table_check()
		get_parent().process_mode = _previous_mode
	stage = Stage.IDLE
	current = {}
	hide()


func _enqueue(event: Dictionary) -> void:
	if not event.opposed and not event.side.is_empty() and _game.is_ai_side(event.side):
		return
	pending.append(event)
	if stage == Stage.IDLE and pending.size() == 1:
		_begin_pending.call_deferred()


func _begin_pending() -> void:
	# A match reset can invalidate a deferred callback in the same frame.
	if stage == Stage.IDLE and not pending.is_empty():
		_next()


func _next() -> void:
	if pending.is_empty():
		_close()
		return
	if stage == Stage.IDLE:
		_previous_mode = get_parent().process_mode
		get_parent().process_mode = Node.PROCESS_MODE_DISABLED
		_table.texture = _board.focus_table_check()
		tray.use_table_tray(_board.get_dice_3d())
	current = pending.pop_front()
	stage = Stage.READY
	var side: String = current.side
	var owner := "规则判定"
	if current.opposed:
		owner = "左 · %s    对    右 · %s" % [_game.state.sides.A.name,_game.state.sides.B.name]
	elif not side.is_empty():
		owner = _game.state.sides[side].name
	_heading.text = "%s     /     %dD%d" % [owner,current.faces.size(),current.sides]
	_prompt.text = current.prompt
	var subject: String = current.subject
	if not current.opposed and not current.uid.is_empty():
		var fields: PackedStringArray = current.uid.split("_")
		if fields.size() >= 2:
			subject += "  ·  %s%s" % [fields[0],fields[1]]
	_title.text = current.title + ("  /  " + subject if not subject.is_empty() and not current.uid.is_empty() else "")
	_readout.text = "D6 每两面折算一点 D3" if current.sides == 3 else "等待投掷"
	_effect.text = "按住桌面骰盘摇骰，松开投掷"
	_button.text = "投掷  [Space]"
	_button.disabled = false
	show()
	tray.prepare(current.faces.size(),"opposed" if current.opposed else ("nurgle" if side == "B" else "imperial"))


	if current.opposed:
		_prepare_side("B" if _game.is_ai_side("A") else "A")


func _prepare_side(side: String) -> void:
	tray.set_shake_index(0 if side == "A" else 1)
	_effect.text = "%s · 按住摇动%s骰子，松开确认" % [_game.state.sides[side].name,"左侧" if side == "A" else "右侧"]
	_button.text = "确认摇骰  [Space]" if side == "A" and _game.state.mode == "hotseat" else "投掷  [Space]"


func _input(event: InputEvent) -> void:
	if stage == Stage.IDLE or not event is InputEventKey:
		return
	get_viewport().set_input_as_handled()
	if event.pressed and not event.echo and event.keycode in [KEY_SPACE,KEY_ENTER,KEY_KP_ENTER]:
		advance()


func advance() -> void:
	if stage in [Stage.READY, Stage.RESULT]:
		_tick()


func _tick() -> void:
	match stage:
		Stage.READY:
			if current.opposed and _game.state.mode == "hotseat" and tray.shake_index == 0:
				_prepare_side("B")
				return
			stage = Stage.THROWING
			_button.disabled = true
			_button.text = "判定中…"
			_effect.text = ""
			KTSfx.play("dice_roll",-2.5,0.05)
			# The engine stores actor first, but the table always shows A on the left.
			var ordered: Array = current.faces.duplicate()
			if current.opposed and current.side == "B":
				ordered.reverse()
			tray.play_throw(ordered.map(func(face): return {"val":face}),true)
			_delay.start(maxf(0.84,0.70 + ordered.size()*0.02))
		Stage.THROWING:
			stage = Stage.RESULT
			var faces := "  ·  ".join(current.faces.map(func(v):return str(v)))
			if current.sides == 3:
				faces += "    →    D3  " + "  ·  ".join(current.values.map(func(v):return str(v)))
			elif current.opposed:
				var a := int(current.side == "B")
				faces = "%s  %d     对     %s  %d" % [_game.state.sides.A.name,current.faces[a],_game.state.sides.B.name,current.faces[1-a]]
			_readout.text = faces
			_effect.text = current.outcome if not current.outcome.is_empty() else ("平局 · 重新投掷" if current.opposed and current.faces[0]==current.faces[1] else "判定完成")
			_button.text = "下一项判定  [Space]" if not pending.is_empty() else "继续  [Space]"
			if not current.opposed and current.values.size() > 1 and current.outcome.is_empty():
				_effect.text = "合计 %d 点" % int(current.values.reduce(func(a,b):return a+b))
			_button.disabled = false
		Stage.RESULT:
			_next()
