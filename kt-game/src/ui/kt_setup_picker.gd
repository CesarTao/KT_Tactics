extends ColorRect

signal map_requested
signal confirmed

var _sections: VBoxContainer
var _scroll: ScrollContainer
var _heading: Label
var _summary: Label
var _hint: Label
var _confirm: Button


func _build_sheet(picker_name: String, scroll_name: String, confirmation_name: String, frame_size := Vector2.ZERO) -> void:
	name = picker_name
	z_index = 90
	color = Color(0.012, 0.018, 0.025, 0.84)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	hide()

	var panel := PanelContainer.new()
	panel.name = "PickerFrame"
	add_child(panel)
	if frame_size == Vector2.ZERO:
		panel.set_anchor_and_offset(SIDE_RIGHT, 0.955, 0.0)
		panel.set_anchor_and_offset(SIDE_BOTTOM, 0.945, 0.0)
		panel.set_anchor_and_offset(SIDE_LEFT, 0.045, 0.0)
		panel.set_anchor_and_offset(SIDE_TOP, 0.055, 0.0)
	else:
		panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
		panel.set_offset(SIDE_LEFT, -frame_size.x * 0.5)
		panel.set_offset(SIDE_RIGHT, frame_size.x * 0.5)
		panel.set_offset(SIDE_TOP, -frame_size.y * 0.5)
		panel.set_offset(SIDE_BOTTOM, frame_size.y * 0.5)
	panel.add_theme_stylebox_override("panel", KTTheme.make_panel_style(Color("#171e25"), Color("#57636f"), 8, 1, 23))

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 14)
	panel.add_child(body)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	body.add_child(header)
	_heading = _label("", 31)
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_heading)
	header.add_child(_button("ViewMap", "查看地图  [Esc]", func(): map_requested.emit()))

	_scroll = ScrollContainer.new()
	_scroll.name = scroll_name
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_scroll)
	_sections = VBoxContainer.new()
	_sections.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sections.add_theme_constant_override("separation", 16)
	_scroll.add_child(_sections)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 18)
	body.add_child(footer)
	_summary = _label("", 17)
	_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(_summary)
	_hint = _label("", 15)
	footer.add_child(_hint)
	_confirm = _button(confirmation_name, "", func(): confirmed.emit())
	footer.add_child(_confirm)


func _add_section(id: String, title: String) -> HFlowContainer:
	var section := VBoxContainer.new()
	section.name = "Section_" + id
	section.add_theme_constant_override("separation", 8)
	_sections.add_child(section)
	var caption := _label(title, 17)
	caption.add_theme_color_override("font_color", KTTheme.COL_BRASS)
	section.add_child(caption)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 12)
	flow.add_theme_constant_override("v_separation", 10)
	section.add_child(flow)
	return flow


func _clear_sections() -> void:
	_scroll.scroll_vertical = 0
	for child in _sections.get_children():
		_sections.remove_child(child)
		child.queue_free()


func _card_stroke(selected: bool) -> Color:
	return Color("#ed9657") if selected else Color("#55616d")


func _style_card(card: Control, selected: bool) -> void:
	card.add_theme_stylebox_override("panel", KTTheme.make_panel_style(Color("#242c35"), _card_stroke(selected), 4, 2, 5))


func _label(caption: String, font_size: int) -> Label:
	var label := Label.new()
	label.text = caption
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	return label


func _button(key: String, caption: String, action: Callable) -> Button:
	var button := Button.new()
	button.name = key
	button.text = caption
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(138, 41)
	button.pressed.connect(action)
	KTTheme.apply_accent_button(button, KTTheme.COL_BRASS)
	return button
