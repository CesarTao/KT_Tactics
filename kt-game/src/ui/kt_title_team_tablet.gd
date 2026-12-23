extends PanelContainer

signal tactic_selected(id: String)
signal team_selected(side: String, team_id: String)
signal operative_inspected(op: Dictionary)
signal rule_inspected(team_name: String, rule: Dictionary)
signal human_side_selected(side: String)
signal back_requested
signal launch_requested

const TeamBadge := preload("res://src/ui/kt_team_badge.gd")
const INK := Color("#0b171c")
const EDGE := Color("#34515b")
const TEAL := Color("#68e3d5")
const MINT := Color("#d9f0ec")
const MUTED := Color("#9bb8bd")
const BRASS := Color("#cfaf76")
const CORE_OPERATIVES := 5

var _browse := false
var _team_filter: OptionButton
var _tactics: HBoxContainer
var _mode := ""
var _own_side := ""
var _map_title: Label
var _map_hint: Label
var _mode_title: Label
var _side_switch: HBoxContainer
var _side_buttons: Dictionary = {}
var _columns: Dictionary = {}
var _team_rows: Dictionary = {}


class TabletGlass extends Control:
	func _ready() -> void:
		mouse_filter = MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		for y in range(4, int(size.y), 5):
			draw_line(Vector2(0, y), Vector2(size.x, y), Color(0.34, 0.78, 0.76, 0.022))
		var mark := Color(0.35, 0.86, 0.80, 0.75)
		for corner in [Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN, Vector2.ONE]:
			var origin: Vector2 = corner * (size - Vector2(14, 14)) + Vector2(7, 7)
			var inward: Vector2 = Vector2.ONE - corner * 2.0
			draw_line(origin, origin + Vector2(31 * inward.x, 0), mark, 2)
			draw_line(origin, origin + Vector2(0, 23 * inward.y), mark, 2)
		var center := size.x * 0.5
		draw_line(Vector2(center - 60, 3), Vector2(center + 60, 3), mark, 2)
		draw_line(Vector2(center - 60, size.y - 3), Vector2(center + 60, size.y - 3), mark, 2)


func _init(browse := false) -> void:
	_browse = browse
	name = "TeamBrowser" if browse else "TeamSelectionTablet"
	add_theme_stylebox_override("panel", _plate(Color("#081217"), BRASS.darkened(0.42), 18, 2))
	add_child(TabletGlass.new())

	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 12)
	add_child(layout)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	layout.add_child(header)
	var insignia := _texture(KTData.load_tex("res://assets/ui/header_winged_skull.png"), Vector2(67, 56))
	insignia.modulate = BRASS
	header.add_child(insignia)
	var mission := VBoxContainer.new()
	mission.size_flags_horizontal = SIZE_EXPAND_FILL
	mission.add_theme_constant_override("separation", 3)
	header.add_child(mission)
	if browse:
		mission.add_child(_label("浏览杀戮小队", 32))
		mission.add_child(_label("双击特工肖像或规则条目查看详情", 15, MUTED))
		_team_filter = OptionButton.new()
		_team_filter.name = "TeamFilter"
		_team_filter.custom_minimum_size = Vector2(192, 42)
		_team_filter.add_item("全部小队")
		for team_id in KTData.PLAYABLE_TEAM_IDS:
			_team_filter.add_item(KTData.get_team(team_id).name)
		_team_filter.item_selected.connect(func(index: int):
			browse_team("" if index == 0 else KTData.PLAYABLE_TEAM_IDS[index - 1]))
		header.add_child(_team_filter)
		var home := _button("返回", Vector2(112, 46), 19)
		home.name = "TeamBack"
		home.pressed.connect(func(): back_requested.emit())
		header.add_child(home)
		var catalog := HBoxContainer.new()
		catalog.size_flags_vertical = SIZE_EXPAND_FILL
		layout.add_child(catalog)
		_add_column(catalog, "TeamCatalog", TEAL)
		_fill_column("TeamCatalog", "Browse", "全部小队", "%d 支小队" % KTData.PLAYABLE_TEAM_IDS.size(), TEAL)
		return
	mission.add_child(_label("杀戮小队部署", 32))
	var map_line := HBoxContainer.new()
	map_line.add_theme_constant_override("separation", 16)
	mission.add_child(map_line)
	_map_title = _label("", 19, TEAL)
	map_line.add_child(_map_title)
	_map_hint = _label("", 14, MUTED)
	_map_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_map_hint.size_flags_horizontal = SIZE_EXPAND_FILL
	map_line.add_child(_map_hint)

	var controls := VBoxContainer.new()
	controls.alignment = BoxContainer.ALIGNMENT_CENTER
	controls.add_theme_constant_override("separation", 6)
	header.add_child(controls)
	_mode_title = _label("", 15, BRASS)
	_mode_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	controls.add_child(_mode_title)
	_side_switch = HBoxContainer.new()
	controls.add_child(_side_switch)
	var side_group := ButtonGroup.new()
	for side in ["A", "B"]:
		var button := _button("执掌 %s 方" % side, Vector2(84, 31), 15)
		button.name = "AISide" + side
		button.toggle_mode = true
		button.button_group = side_group
		button.pressed.connect(func(): human_side_selected.emit(side))
		_side_switch.add_child(button)
		_side_buttons[side] = button

	var board := HBoxContainer.new()
	board.size_flags_vertical = SIZE_EXPAND_FILL
	board.add_theme_constant_override("separation", 14)
	layout.add_child(board)
	_add_column(board, "OwnTeamColumn", TEAL)
	_add_column(board, "OpponentTeamColumn", BRASS)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 16)
	layout.add_child(footer)
	var back := _button("返回", Vector2(112, 46), 19)
	back.name = "TeamSelectBack"
	back.pressed.connect(func(): back_requested.emit())
	footer.add_child(back)
	_tactics = HBoxContainer.new()
	_tactics.name = "ChapterTactics"
	footer.add_child(_tactics)
	_tactics.add_child(_label("战团战术", 15, BRASS))
	for entry in KTData.CHAPTER_TACTICS:
		var tactic := _button(entry.short, Vector2(maxi(56, entry.short.length() * 14 + 12), 34), 14)
		tactic.name = entry.id
		tactic.tooltip_text = entry.name + " · " + entry.desc
		tactic.pressed.connect(tactic_selected.emit.bind(entry.id))
		_tactics.add_child(tactic)
	var hint := _label("点击选择小队  ·  双击肖像、装备或计谋查看详情", 15, MUTED)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	hint.size_flags_horizontal = SIZE_EXPAND_FILL
	footer.add_child(hint)
	var launch := _button("开始对战", Vector2(155, 46), 21)
	launch.name = "StartMatch"
	launch.add_theme_stylebox_override("normal", _plate(Color("#143f40"), TEAL.darkened(0.32), 5))
	launch.pressed.connect(func(): launch_requested.emit())
	footer.add_child(launch)


func browse_team(team_id: String) -> void:
	var index := KTData.PLAYABLE_TEAM_IDS.find(team_id)
	_team_filter.select(index + 1)
	var column: Dictionary = _columns.TeamCatalog
	column.title.text = "全部小队" if index < 0 else KTData.get_team(team_id).name
	column.controller.text = "%d 支小队" % KTData.PLAYABLE_TEAM_IDS.size() if index < 0 else "全部特工与规则"
	for id in _team_rows.Browse:
		_team_rows.Browse[id].visible = index < 0 or id == team_id
	column.scroll.scroll_vertical = 0


func configure(mode: String, map_label: String, hint: String, human_side: String, teams: Dictionary) -> void:
	_map_title.text = map_label
	_map_hint.text = hint
	_mode_title.text = "对战 AI" if mode == "ai" else "本地热座对战"
	_side_switch.visible = mode == "ai"
	_side_buttons[human_side].set_pressed_no_signal(true)

	var own_side := human_side if mode == "ai" else "A"
	if mode != _mode or own_side != _own_side:
		_mode = mode
		_own_side = own_side
		_team_rows.clear()
		var opponent := "B" if own_side == "A" else "A"
		_fill_column("OwnTeamColumn", own_side, "我方", "玩家" if mode == "ai" else "玩家 1", TEAL)
		_fill_column("OpponentTeamColumn", opponent, "对手", "AI" if mode == "ai" else "玩家 2", BRASS)
	refresh_selection(teams)


func show_tactics(primary: String, secondary: String) -> void:
	for entry in KTData.CHAPTER_TACTICS:
		var button := _tactics.get_node(entry.id) as Button
		var active: bool = entry.id in [primary, secondary]
		button.add_theme_stylebox_override("normal", _plate(Color("#143f40") if active else Color("#14262e"), TEAL if active else EDGE, 3))
		button.add_theme_color_override("font_color", TEAL if active else MUTED)


func refresh_selection(teams: Dictionary) -> void:
	_tactics.visible = "IMP-AOD" in teams.values()
	for side in _team_rows:
		for team_id in _team_rows[side]:
			var row: PanelContainer = _team_rows[side][team_id]
			var selected: bool = teams[side] == team_id
			var accent: Color = row.get_meta("accent")
			row.set_meta("selected", selected)
			var status := row.find_child("TeamStatus", true, false) as Label
			status.text = "◆ 已选中" if selected else "◇ 可选"
			status.add_theme_color_override("font_color", accent if selected else MUTED)
			_style_row(row)


func _add_column(parent: HBoxContainer, column_name: String, accent: Color) -> void:
	var panel := PanelContainer.new()
	panel.name = column_name
	panel.size_flags_horizontal = SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _plate(Color("#0b1b22"), accent.darkened(0.62), 8))
	parent.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 9)
	panel.add_child(column)
	var header := HBoxContainer.new()
	column.add_child(header)
	var title := _label("", 25, accent)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	header.add_child(title)
	var controller := _label("", 15, MUTED)
	header.add_child(controller)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	column.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", 8)
	scroll.add_child(rows)
	_columns[column_name] = {"panel": panel, "title": title, "controller": controller, "scroll": scroll, "rows": rows}


func _fill_column(column_name: String, side: String, title: String, who: String, accent: Color) -> void:
	var column: Dictionary = _columns[column_name]
	column["panel"].set_meta("side", side)
	column["title"].text = title
	column["controller"].text = who if _browse else "%s 方 / %s" % [side, who]
	var rows: VBoxContainer = column["rows"]
	for child in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	column["scroll"].scroll_vertical = 0
	_team_rows[side] = {}
	for team_id in KTData.PLAYABLE_TEAM_IDS:
		var row := _build_team_row(side, team_id, accent)
		rows.add_child(row)
		_team_rows[side][team_id] = row


func _build_team_row(side: String, team_id: String, accent: Color) -> PanelContainer:
	var team := KTData.get_team(team_id)
	var team_name := str(team["name"])
	var choose := func():
		if not _browse:
			team_selected.emit(side, team_id)
	var row := PanelContainer.new()
	row.name = "Team_%s_%s" % [side, team_id]
	row.set_meta("accent", accent)
	row.set_meta("selected", false)
	if not _browse:
		row.focus_mode = FOCUS_ALL
		row.mouse_filter = MOUSE_FILTER_STOP
		row.mouse_default_cursor_shape = CURSOR_POINTING_HAND
		row.gui_input.connect(func(event: InputEvent):
			if (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed) \
					or event.is_action_pressed("ui_accept"):
				row.grab_focus()
				choose.call()
				row.accept_event()
		)
	row.mouse_entered.connect(_style_row.bind(row))
	row.mouse_exited.connect(_style_row.bind(row))
	row.focus_entered.connect(_style_row.bind(row))
	row.focus_exited.connect(_style_row.bind(row))

	var layout := HBoxContainer.new()
	layout.mouse_filter = MOUSE_FILTER_IGNORE
	layout.add_theme_constant_override("separation", 11)
	row.add_child(layout)
	var identity := VBoxContainer.new()
	identity.mouse_filter = MOUSE_FILTER_IGNORE
	identity.custom_minimum_size.x = 99
	identity.alignment = BoxContainer.ALIGNMENT_CENTER
	identity.add_theme_constant_override("separation", 4)
	layout.add_child(identity)
	var badge := TeamBadge.new()
	badge.custom_minimum_size = Vector2(66, 57)
	badge.size_flags_horizontal = SIZE_SHRINK_CENTER
	badge.set_team(team_id)
	identity.add_child(badge)
	var title := _label(team_name, 20)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	identity.add_child(title)
	var status := _label("", 13)
	status.name = "TeamStatus"
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status.visible = not _browse
	identity.add_child(status)
	var divider := VSeparator.new()
	divider.mouse_filter = MOUSE_FILTER_IGNORE
	layout.add_child(divider)

	var info := VBoxContainer.new()
	info.mouse_filter = MOUSE_FILTER_IGNORE
	info.size_flags_horizontal = SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 5)
	layout.add_child(info)
	var archetypes := " / ".join(team.get("archetypes", []))
	_add_field(info, "任务原型", _label(archetypes, 15, MINT))
	var portraits := _flow()
	var operatives: Array = team.operatives if _browse else _core_operatives(team)
	for op in operatives:
		portraits.add_child(_operative_button(op, choose))
	_add_field(info, "全部特工" if _browse else "核心特工", portraits)
	var groups := _rule_groups(team)
	for category in groups:
		var rules := _flow()
		for rule in groups[category]:
			rules.add_child(_rule_button(team_name, rule, choose))
		if rules.get_child_count() > 0:
			_add_field(info, category, rules)
	if _browse:
		row.ready.connect(_style_row.bind(row))
	return row


func _rule_groups(team: Dictionary) -> Dictionary:
	var groups := {}
	if _browse:
		groups["阵营规则"] = []
	for category in ["阵营装备", "战略计谋", "交战计谋"]:
		groups[category] = []
	for entry in team.rule_entries:
		var category: String = entry.category
		if _browse:
			if category == "阵营完整规则":
				category = "阵营规则"
			elif category == "编成与武器选择":
				category = "小队编成"
			if not groups.has(category):
				groups[category] = []
		if groups.has(category):
			groups[category].append(entry)
	if _browse:
		if not groups.has("小队编成") and not team.get("composition_hint", "").is_empty():
			groups["小队编成"] = [{"id":"composition", "title":"编成要求", "category":"小队编成", "body":team.composition_hint}]
		for rule in team.get("weapon_rules", []):
			if not groups.has("武器规则"):
				groups["武器规则"] = []
			groups["武器规则"].append({"id":"weapon_"+rule.name, "title":rule.name, "category":"武器规则", "body":rule.text})
	return groups


func _style_row(row: PanelContainer) -> void:
	var accent: Color = row.get_meta("accent")
	var selected: bool = row.get_meta("selected")
	var bg := Color("#10262c") if selected else INK
	var stroke := accent if selected else EDGE
	if row.has_focus() or row.get_global_rect().has_point(get_global_mouse_position()):
		bg = bg.lightened(0.07)
		stroke = accent
	var style := _plate(bg, stroke, 8)
	style.border_width_left = 5
	style.content_margin_left = 12
	row.add_theme_stylebox_override("panel", style)


func _core_operatives(team: Dictionary) -> Array[Dictionary]:
	var by_id := {}
	for op in team.get("operatives", []):
		by_id[op["id"]] = op
	var core: Array[Dictionary] = []
	var included: Dictionary = {}
	for id in team.get("canonical_roster", []):
		if by_id.has(id) and not included.has(id):
			core.append(by_id[id])
			included[id] = true
			if core.size() == CORE_OPERATIVES:
				break
	return core


func _operative_button(op: Dictionary, choose: Callable) -> Button:
	var title := str(op["name"])
	var button := _button("", Vector2(116, 112) if _browse else Vector2(69, 69), 13)
	button.name = "Operative_" + str(op["id"])
	button.tooltip_text = title
	var stack := VBoxContainer.new()
	stack.mouse_filter = MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override("separation", 0)
	button.add_child(stack)
	stack.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	stack.offset_left = 3
	stack.offset_top = 3
	stack.offset_right = -3
	stack.offset_bottom = -2
	var portrait := _texture(KTData.operative_headshot(op), Vector2(0, 0))
	portrait.size_flags_vertical = SIZE_EXPAND_FILL
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	stack.add_child(portrait)
	var caption := _label(title, 12)
	if _browse:
		caption.text = title.replace(" · ", "\n").replace("（", "\n").trim_suffix("）")
		caption.custom_minimum_size.y = 34
		caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	stack.add_child(caption)
	_bind_card(button, choose, func(): operative_inspected.emit(op))
	return button


func _rule_button(team_name: String, rule: Dictionary, choose: Callable) -> Button:
	var title := str(rule["title"])
	var button := _button(title.get_slice("（", 0).strip_edges(), Vector2(136, 32) if _browse else Vector2(103, 24), 13)
	button.name = "Rule_" + str(rule["id"])
	button.tooltip_text = title
	_bind_card(button, choose, func(): rule_inspected.emit(team_name, rule))
	return button


func _bind_card(button: Button, choose: Callable, inspect: Callable) -> void:
	button.pressed.connect(choose)
	button.gui_input.connect(func(event: InputEvent):
		var double_click: bool = event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT \
				and event.pressed and event.double_click
		var enter: bool = event is InputEventKey and event.pressed and not event.echo \
				and event.keycode in [KEY_ENTER, KEY_KP_ENTER]
		if double_click or enter:
			button.accept_event()
			choose.call()
			inspect.call()
	)


func _add_field(parent: VBoxContainer, title: String, content: Control) -> void:
	var line := HBoxContainer.new()
	line.mouse_filter = MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", 7)
	parent.add_child(line)
	var heading := _label(title, 13, MUTED)
	heading.custom_minimum_size.x = 54
	line.add_child(heading)
	content.size_flags_horizontal = SIZE_EXPAND_FILL
	line.add_child(content)


func _button(title: String, minimum: Vector2, font_size: int) -> Button:
	var button := Button.new()
	button.text = title
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.set_meta("title_keyboard_focus", true)
	button.custom_minimum_size = minimum
	button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	button.add_theme_font_size_override("font_size", font_size)
	button.add_theme_color_override("font_color", MINT)
	button.add_theme_color_override("font_hover_color", Color.WHITE)
	button.add_theme_color_override("font_pressed_color", Color.WHITE)
	button.add_theme_stylebox_override("normal", _plate(Color("#14262e"), EDGE, 3))
	button.add_theme_stylebox_override("hover", _plate(Color("#204046"), TEAL.darkened(0.25), 3))
	button.add_theme_stylebox_override("pressed", _plate(Color("#235354"), TEAL, 3))
	button.add_theme_stylebox_override("hover_pressed", _plate(Color("#235354"), TEAL, 3))
	var focus := _plate(Color.TRANSPARENT, BRASS, 3, 2)
	focus.draw_center = false
	button.add_theme_stylebox_override("focus", focus)
	return button


func _flow() -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.mouse_filter = MOUSE_FILTER_IGNORE
	flow.add_theme_constant_override("h_separation", 4)
	flow.add_theme_constant_override("v_separation", 4)
	return flow


func _label(value: String, font_size: int, color := MINT) -> Label:
	var label := Label.new()
	label.text = value
	label.mouse_filter = MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _texture(texture: Texture2D, minimum: Vector2) -> TextureRect:
	var image := TextureRect.new()
	image.texture = texture
	image.custom_minimum_size = minimum
	image.mouse_filter = MOUSE_FILTER_IGNORE
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	return image


func _plate(bg: Color, stroke: Color, inset: int, width := 1) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = stroke
	style.set_border_width_all(width)
	style.content_margin_left = inset
	style.content_margin_right = inset
	style.content_margin_top = inset
	style.content_margin_bottom = inset
	return style
