extends ColorRect

signal map_requested
signal pass_requested
signal confirm_requested
signal card_requested(side: String, options: Array[Dictionary])

var _turn_status: Label
var _teams: VBoxContainer
var _pass: Button
var _confirm: Button


func _ready() -> void:
	name = "StrategyPicker"
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	color = Color(0.014, 0.018, 0.027, 0.83)
	mouse_filter = MOUSE_FILTER_STOP
	hide()

	var frame := PanelContainer.new()
	add_child(frame)
	frame.set_anchor_and_offset(SIDE_LEFT, 0.075, 0)
	frame.set_anchor_and_offset(SIDE_TOP, 0.055, 0)
	frame.set_anchor_and_offset(SIDE_RIGHT, 0.925, 0)
	frame.set_anchor_and_offset(SIDE_BOTTOM, 0.945, 0)
	frame.add_theme_stylebox_override("panel", KTTheme.make_panel_style(KTTheme.COL_PANEL_ELEV, KTTheme.COL_BRASS, 8, 2, 20, true))
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 13)
	frame.add_child(body)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	body.add_child(header)
	var title := _label("战略阶段", 28, KTTheme.COL_GOLD_BRIGHT)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	header.add_child(title)
	header.add_child(_button("ViewStrategyMap", "查看地图  [Esc]", map_requested.emit))
	body.add_child(HSeparator.new())

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	body.add_child(scroll)
	_teams = VBoxContainer.new()
	_teams.size_flags_horizontal = SIZE_EXPAND_FILL
	_teams.size_flags_vertical = SIZE_EXPAND_FILL
	_teams.add_theme_constant_override("separation", 16)
	scroll.add_child(_teams)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	body.add_child(HSeparator.new())
	body.add_child(footer)
	_turn_status = _label("", 16, KTTheme.COL_TEXT)
	_turn_status.size_flags_horizontal = SIZE_EXPAND_FILL
	footer.add_child(_turn_status)
	_pass = _button("PassStrategy", "跳过  [Space]", pass_requested.emit)
	footer.add_child(_pass)
	_confirm = _button("ConfirmStrategy", "进入交战  [Space]", confirm_requested.emit)
	footer.add_child(_confirm)


func render(turn: String, passes: int, can_act: bool, awaiting_confirmation: bool, teams: Array[Dictionary]) -> void:
	for child in _teams.get_children():
		_teams.remove_child(child)
		child.queue_free()
	for team in teams:
		_add_team(team)
	if awaiting_confirmation:
		_turn_status.text = "双方已连续跳过，确认后进入交战阶段。"
	else:
		var prompt := "双方连续跳过后可确认进入交战" if passes == 0 else "再跳过一次即可确认进入交战"
		_turn_status.text = "%s行动  ·  %s" % [turn, prompt]
	_pass.visible = not awaiting_confirmation
	_pass.disabled = not can_act
	_confirm.visible = awaiting_confirmation


func _add_team(team: Dictionary) -> void:
	var side: String = team["side"]
	var accent: Color = KTTheme.COL_IMPERIAL if side == "A" else KTTheme.COL_NURGLE
	var zone := VBoxContainer.new()
	zone.size_flags_vertical = SIZE_EXPAND_FILL
	zone.add_theme_constant_override("separation", 8)
	_teams.add_child(zone)
	var suffix := "  ·  行动中" if team["current"] else ""
	zone.add_child(_label("%s  ·  %d CP%s" % [team["name"], team["cp"], suffix], 22, accent.lightened(0.4)))
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 12)
	row.add_theme_constant_override("v_separation", 10)
	zone.add_child(row)
	for entry: Dictionary in team["cards"]:
		row.add_child(_make_card(side, entry, accent))


func _make_card(side: String, entry: Dictionary, accent: Color) -> Button:
	var card := Button.new()
	card.name = "Ploy_%s_%s" % [side, entry["id"]]
	card.set_meta("title", entry["title"])
	card.set_meta("status", entry["status"])
	card.custom_minimum_size = Vector2(175, 228)
	card.focus_mode = FOCUS_NONE
	card.disabled = entry["disabled"]
	card.mouse_default_cursor_shape = CURSOR_ARROW if card.disabled else CURSOR_POINTING_HAND
	var active: bool = entry["active"]
	var border := KTTheme.COL_GOLD_BRIGHT if active else accent.darkened(0.10)
	var stock := Color("#352b20") if active else Color("#1a2530")
	card.add_theme_stylebox_override("normal", KTTheme.make_panel_style(stock, border, 7, 2, 0))
	card.add_theme_stylebox_override("disabled", KTTheme.make_panel_style(stock if active else Color("#171c24"), border if active else accent.darkened(0.45), 7, 2, 0))
	card.add_theme_stylebox_override("hover", KTTheme.make_panel_style(stock.lightened(0.12), KTTheme.COL_GOLD_BRIGHT, 7, 2, 0))
	card.add_theme_stylebox_override("pressed", KTTheme.make_panel_style(stock.lightened(0.20), KTTheme.COL_GOLD_BRIGHT, 7, 2, 0))
	card.tooltip_text = entry["description"]
	if not card.disabled:
		card.pressed.connect(func(): card_requested.emit(side, entry["options"]))

	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 6)
	stack.mouse_filter = MOUSE_FILTER_IGNORE
	card.add_child(stack)
	stack.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	stack.offset_left = 12
	stack.offset_right = -12
	stack.offset_top = 10
	stack.offset_bottom = -10
	stack.add_child(_label(entry["cost"], 14, KTTheme.COL_BRASS))
	var title := _label(entry["title"], 19, KTTheme.COL_GOLD_BRIGHT if active else KTTheme.COL_TEXT)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stack.add_child(title)
	var divider := HSeparator.new()
	divider.mouse_filter = MOUSE_FILTER_IGNORE
	stack.add_child(divider)
	var desc := _label(entry["description"], 14, KTTheme.COL_TEXT if not card.disabled or active else KTTheme.COL_MUTED.lightened(0.25))
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.max_lines_visible = 5
	desc.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	desc.size_flags_vertical = SIZE_EXPAND_FILL
	stack.add_child(desc)
	var status := _label(entry["status"], 15, KTTheme.COL_GOLD_BRIGHT if active else KTTheme.COL_MUTED)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stack.add_child(status)
	return card


func _button(node_name: String, caption: String, action: Callable) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = caption
	button.focus_mode = FOCUS_NONE
	button.custom_minimum_size = Vector2(148, 42)
	KTTheme.apply_accent_button(button, KTTheme.COL_BRASS)
	button.pressed.connect(action)
	return button


func _label(caption: String, font_size: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = caption
	label.mouse_filter = MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	return label
