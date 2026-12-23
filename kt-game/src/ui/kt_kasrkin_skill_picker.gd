extends ColorRect

signal confirmed(side: String, skills: Array[String])

const DETAILS := {
	"focus": ["射击", "进行射击时，武器获得「严重」。"],
	"move": ["移动", "执行转移时，移动距离 +1″。"],
	"calm": ["防御", "每次结算中，首次受到至少 3 点\n普通伤害时，减免其中 1 点。"],
	"cadia": ["近战", "近战攻击骰数 +1，最多 4 枚。\n首次出击伤害 +1。"],
}

var _side := ""
var _limit := 0
var _draft: Array[String] = []
var _cards: Dictionary = {}
var _count: Label
var _confirm: Button


func _ready() -> void:
	name = "KasrkinSkillPicker"
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	color = Color(0.016, 0.019, 0.028, 0.78)
	mouse_filter = MOUSE_FILTER_STOP
	hide()

	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	center.mouse_filter = MOUSE_FILTER_IGNORE
	var frame := PanelContainer.new()
	frame.add_theme_stylebox_override("panel", KTTheme.make_panel_style(KTTheme.COL_PANEL_ELEV, KTTheme.COL_BRASS, 8, 2, 22, true))
	center.add_child(frame)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 12)
	frame.add_child(body)

	var title := Label.new()
	title.text = "熟练技巧"
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
	body.add_child(title)

	var cards := HBoxContainer.new()
	cards.add_theme_constant_override("separation", 12)
	body.add_child(cards)
	for skill: String in KTEngine.KAS_SKILLS:
		var detail: Array = DETAILS[skill]
		var card := KTWidgets.StratagemCard.new()
		card.name = "Skill_" + skill
		card.setup(KTEngine.KAS_SKILLS[skill], detail[1], "0 CP", KTTheme.COL_BRASS, false,
			false, 0, detail[0], false)
		card.custom_minimum_size = Vector2(204, 174)
		card.pivot_offset = Vector2(102, 174)
		card.played.connect(_toggle_skill.bind(skill))
		cards.add_child(card)
		_cards[skill] = card

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	body.add_child(footer)
	_count = Label.new()
	_count.size_flags_horizontal = SIZE_EXPAND_FILL
	_count.add_theme_font_size_override("font_size", 16)
	_count.add_theme_color_override("font_color", KTTheme.COL_TEXT)
	footer.add_child(_count)

	var cancel := Button.new()
	cancel.text = "取消  [Esc]"
	cancel.focus_mode = FOCUS_NONE
	KTTheme.apply_accent_button(cancel, KTTheme.COL_MUTED, 0.22)
	cancel.pressed.connect(hide)
	footer.add_child(cancel)
	_confirm = Button.new()
	_confirm.name = "ConfirmSkills"
	_confirm.text = "确认  [Space]"
	_confirm.focus_mode = FOCUS_NONE
	KTTheme.apply_accent_button(_confirm, KTTheme.COL_BRASS)
	_confirm.pressed.connect(confirm_selection)
	footer.add_child(_confirm)


func open_for(side: String, limit: int) -> void:
	_side = side
	_limit = limit
	_draft.clear()
	_refresh_selection()
	show()


func confirm_selection() -> void:
	if visible and not _draft.is_empty():
		hide()
		confirmed.emit(_side, _draft.duplicate())


func _toggle_skill(skill: String) -> void:
	if not visible:
		return
	if _draft.has(skill):
		_draft.erase(skill)
	elif _draft.size() < _limit:
		_draft.append(skill)
	_refresh_selection()


func _refresh_selection() -> void:
	_count.text = "已选 %d / %d" % [_draft.size(), _limit]
	_confirm.disabled = _draft.is_empty()
	for skill: String in _cards:
		var card: KTWidgets.StratagemCard = _cards[skill]
		card.active_used = _draft.has(skill)
		card.disabled = not card.active_used and _draft.size() >= _limit
		card.cost_str = "已选" if card.active_used else "0 CP"
		card.mouse_default_cursor_shape = CURSOR_ARROW if card.disabled else CURSOR_POINTING_HAND
		card.queue_redraw()
