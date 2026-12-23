extends "res://src/ui/kt_setup_picker.gd"

signal tac_op_inspected(entry: Dictionary)

var _options: Array = []
var _cards: Dictionary = {}
var _selected_id := ""
var _last_clicked := ""
var _before_click := ""
var _op_label := "次要任务"
var _card_prefix := "TacOp_"


func _ready() -> void:
	_build_picker("TacOpPicker", "TacOpScroll", "ConfirmTacOp", "次要任务", "TacOp_")


func _build_picker(
	picker_name: String, scroll_name: String, confirm_name: String, op_label: String, card_prefix: String, frame_size := Vector2.ZERO
) -> void:
	_op_label = op_label
	_card_prefix = card_prefix
	_build_sheet(picker_name, scroll_name, confirm_name, frame_size)
	_hint.text = "单击选择 · 双击放大"
	_confirm.text = "确认%s  [Space]" % op_label
	_confirm.disabled = true


func configure(side_name: String, options: Array) -> void:
	if _options != options:
		_options = options.duplicate()
		_build_cards()
		if not _cards.has(_selected_id):
			reset_selection()
	_heading.text = "%s  /  选择%s" % [side_name, _op_label]
	_refresh_selection()
	show()


func selected_id() -> String:
	return _selected_id


func select_card(id: String) -> bool:
	var entry: Dictionary = _cards.get(id, {}).get("entry", {})
	if not bool(entry.get("implemented", false)):
		return false
	_selected_id = id
	_refresh_selection()
	return true


func reset_selection() -> void:
	_selected_id = ""
	_last_clicked = ""
	_before_click = ""
	_refresh_selection()


func remember_hidden() -> void:
	_last_clicked = ""
	_before_click = ""
	hide()


func _build_cards() -> void:
	_clear_sections()
	_cards.clear()
	var grid := GridContainer.new()
	grid.name = "TacOpCards"
	grid.columns = 3
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 10)
	_sections.add_child(grid)
	var groups := {}
	for entry: Dictionary in _options:
		var archetype: String = entry.get("archetype", "")
		if not groups.has(archetype):
			groups[archetype] = []
		groups[archetype].append(entry)
	for group: Array in groups.values():
		for entry: Dictionary in group:
			_add_card(grid, entry)


func _add_card(grid: GridContainer, entry: Dictionary) -> void:
	var id: String = entry["id"]
	var card := PanelContainer.new()
	card.name = _card_prefix + id
	card.custom_minimum_size = Vector2(225, 314)
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.gui_input.connect(_on_card_input.bind(entry))
	grid.add_child(card)
	var layout := VBoxContainer.new()
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_theme_constant_override("separation", 6)
	card.add_child(layout)
	var face := TextureRect.new()
	face.name = "CardFace"
	face.mouse_filter = Control.MOUSE_FILTER_IGNORE
	face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	face.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	face.size_flags_vertical = Control.SIZE_EXPAND_FILL
	face.texture = KTData.load_tex(str(entry.get("card", "")))
	layout.add_child(face)
	if face.texture == null:
		face.hide()
		var rule := _label(str(entry.get("rule", "")), 16)
		rule.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rule.size_flags_vertical = Control.SIZE_EXPAND_FILL
		layout.add_child(rule)
	var caption := _label("", 16)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	layout.add_child(caption)
	_cards[id] = {"entry": entry, "panel": card, "caption": caption}


func _on_card_input(event: InputEvent, entry: Dictionary) -> void:
	if not (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed):
		return
	var id: String = entry["id"]
	if event.double_click:
		if _last_clicked == id:
			_selected_id = _before_click
			_refresh_selection()
		_last_clicked = ""
		tac_op_inspected.emit(entry)
	else:
		_before_click = _selected_id
		_last_clicked = id
		select_card(id)


func _refresh_selection() -> void:
	for id in _cards:
		var card: Dictionary = _cards[id]
		var selected: bool = id == _selected_id
		_style_card(card["panel"], selected)
		var caption: Label = card["caption"]
		var title: String = card["entry"]["name"]
		if not card["entry"].get("implemented", false):
			title += " · 暂不可选"
		caption.text = "✓ " + title if selected else title
		caption.add_theme_color_override("font_color", _card_stroke(true) if selected else KTTheme.COL_TEXT)
	_summary.text = "选择 1 张%s卡" % _op_label if _selected_id.is_empty() else "已选 · " + str(_cards[_selected_id]["entry"]["name"])
	_confirm.disabled = _selected_id.is_empty()
