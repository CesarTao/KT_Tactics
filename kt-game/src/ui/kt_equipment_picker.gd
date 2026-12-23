extends "res://src/ui/kt_setup_picker.gd"

signal equipment_inspected(entry: Dictionary)

const GRENADE_CHOICES := {
	"UNI-EQ-utilitygrenades": {"key": "utility", "mix": "烟雾 ×1 ＋ 震荡 ×1", "smoke2": "烟雾 ×2", "stun2": "震荡 ×2"},
	"UNI-EQ-explosivegrenades": {"key": "explosive", "mix": "破片 ×1 ＋ 穿甲 ×1", "frag2": "破片 ×2", "krak2": "穿甲 ×2"},
}

var _draft: Array
var _options: Dictionary
var _limit: int
var _cards: Dictionary = {}
var _last_clicked := ""
var _before_click: Array = []
var _revealing := false
var _revealed_equipment: Dictionary


func _ready() -> void:
	_build_sheet("EquipmentPicker", "EquipmentScroll", "ConfirmEquipment")
	_hint.text = "单击选择 · 双击详情"
	_confirm.text = "确认装备  [Space]"


func configure(side_name: String, faction: Array, universal: Array, limit: int, draft: Array, options: Dictionary) -> void:
	_limit = limit
	_options = options
	if _revealing or not is_same(_draft, draft):
		_revealing = false
		_revealed_equipment = {}
		_draft = draft
		_clear_sections()
		_cards.clear()
		if not faction.is_empty():
			var flow := _add_section("faction", "阵营装备")
			for entry: Dictionary in faction:
				_add_card(flow, entry)
		var flow := _add_section("universal", "通用装备")
		for entry: Dictionary in universal:
			if bool(entry.get("implemented", false)):
				_add_card(flow, entry)
	_heading.text = "%s  /  选择战前装备" % side_name
	_hint.text = "单击选择 · 双击详情"
	_confirm.text = "确认装备  [Space]"
	_refresh_draft()
	show()


func configure_reveal(engine: KTEngine) -> void:
	var setup: Dictionary = engine.state["setup"]
	if not _revealing or not is_same(_revealed_equipment, setup["equipment"]):
		_revealing = true
		_revealed_equipment = setup["equipment"]
		_clear_sections()
		_cards.clear()
		for side: String in ["A", "B"]:
			var entries := engine.selected_equipment_entries(side)
			var side_name: String = engine.state["sides"][side]["name"]
			var flow := _add_section(side, "%s 方 · %s · %d 项" % [side, side_name, entries.size()])
			if entries.is_empty():
				flow.add_child(_label("未选择装备", 15))
			var mix: Dictionary = setup.get("grenade_mix", {}).get(side, {})
			for entry: Dictionary in entries:
				_add_card(flow, entry, mix)
			var omen: String = engine.state["sides"][side].get("hoa_omen_target", "")
			if not omen.is_empty():
				for choice in engine.hoa_omen_choices(side):
					if choice["uid"] == omen:
						flow.add_child(_label("预示 · " + str(choice["name"]), 15))
						break
	_heading.text = "战前装备"
	_summary.text = "双方装备已公开"
	_hint.text = "双击详情"
	_confirm.text = "继续  [Space]"
	_confirm.disabled = false
	show()


func remember_hidden() -> void:
	_last_clicked = ""
	_before_click.clear()
	hide()


func _add_card(flow: HFlowContainer, entry: Dictionary, revealed_options: Dictionary = {}) -> void:
	var id: String = entry["id"]
	var title: String = entry["title"]
	var pending := not bool(entry.get("implemented", true))
	var card := PanelContainer.new()
	card.name = "Equipment_" + id
	card.custom_minimum_size = Vector2(236, 132)
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.tooltip_text = str(entry.get("body", ""))
	card.gui_input.connect(_on_card_input.bind(card, entry))
	flow.add_child(card)

	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for edge in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 7)
	card.add_child(margin)
	var layout := VBoxContainer.new()
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_theme_constant_override("separation", 5)
	margin.add_child(layout)

	var name_label := _label(title, 16)
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.add_theme_color_override("font_color", KTTheme.COL_TEXT)
	layout.add_child(name_label)
	var body := str(entry.get("body", "")).strip_edges().split("\n", true, 1)[0]
	var summary := _label(body, 13)
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.max_lines_visible = 3
	summary.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	summary.size_flags_vertical = Control.SIZE_EXPAND_FILL
	summary.add_theme_color_override("font_color", KTTheme.COL_MUTED.lightened(0.25))
	layout.add_child(summary)
	var status := _label("", 12)
	status.custom_minimum_size.y = 17
	layout.add_child(status)
	if _revealing:
		_style_card(card, false)
		if pending:
			status.text = "局内效果待实现"
			status.add_theme_color_override("font_color", KTTheme.COL_MUTED)
		if GRENADE_CHOICES.has(id):
			var choices: Dictionary = GRENADE_CHOICES[id]
			var option: String = revealed_options.get(choices["key"], "mix")
			var mix_label := _label(str(choices.get(option, choices["mix"])), 13)
			mix_label.name = "RevealedMix"
			mix_label.add_theme_color_override("font_color", KTTheme.COL_BRASS)
			layout.add_child(mix_label)
		return
	var mix: OptionButton = null
	if GRENADE_CHOICES.has(id):
		mix = _add_grenade_options(layout, GRENADE_CHOICES[id])
	_cards[id] = {"card": card, "status": status, "pending": pending, "mix": mix}


func _add_grenade_options(layout: VBoxContainer, choices: Dictionary) -> OptionButton:
	var mix := OptionButton.new()
	mix.name = "GrenadeMix"
	mix.focus_mode = Control.FOCUS_NONE
	mix.add_theme_font_size_override("font_size", 13)
	for option: String in choices:
		if option == "key":
			continue
		mix.add_item(choices[option])
		mix.set_item_metadata(mix.item_count - 1, option)
	mix.item_selected.connect(func(index: int): _options[choices["key"]] = mix.get_item_metadata(index))
	layout.add_child(mix)
	return mix


func _on_card_input(event: InputEvent, card: Control, entry: Dictionary) -> void:
	if not event is InputEventMouseButton or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
		return
	card.accept_event()
	if _revealing:
		if event.double_click:
			equipment_inspected.emit(entry)
		return
	var id: String = entry["id"]
	if event.double_click:
		if _last_clicked == id:
			_draft.assign(_before_click)
		_last_clicked = ""
		_refresh_draft()
		equipment_inspected.emit(entry)
		return
	_last_clicked = id
	_before_click = _draft.duplicate()
	if _draft.has(id):
		_draft.erase(id)
	elif _draft.size() < _limit:
		_draft.append(id)
	else:
		_refresh_draft("装备名额已满")
		return
	KTSfx.play("card_lift", -6.0, 0.05)
	_refresh_draft()


func _refresh_draft(message := "") -> void:
	_summary.text = "已选 %d / %d" % [_draft.size(), _limit]
	if not message.is_empty():
		_summary.text += "  ·  " + message
	_confirm.disabled = _draft.size() > _limit
	for id: String in _cards:
		var entry: Dictionary = _cards[id]
		var selected := _draft.has(id)
		_style_card(entry["card"], selected)
		var status: Label = entry["status"]
		status.text = "已选" if selected else ""
		if entry["pending"]:
			status.text += " · 局内效果待实现" if selected else "局内效果待实现"
		status.add_theme_color_override("font_color", _card_stroke(selected) if selected else KTTheme.COL_MUTED)
		var mix: OptionButton = entry["mix"]
		if mix != null:
			mix.visible = selected
			var smoke_only := id == "UNI-EQ-utilitygrenades" and _draft.has("ci_psy_shock")
			mix.disabled = smoke_only
			if smoke_only and selected:
				_options["utility"] = "smoke2"
			var option: String = _options.get(GRENADE_CHOICES[id]["key"], "mix")
			for i in range(mix.item_count):
				if mix.get_item_metadata(i) == option:
					mix.select(i)
					break
