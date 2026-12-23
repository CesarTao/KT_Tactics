extends ColorRect

signal close_requested

var _title: Label
var _scroll: ScrollContainer
var _content: VBoxContainer


func _ready() -> void:
	name = "OperativeDetailsPanel"
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	color = Color(0.016, 0.021, 0.034, 0.84)
	mouse_filter = MOUSE_FILTER_STOP
	hide()

	var frame := PanelContainer.new()
	add_child(frame)
	frame.set_anchor_and_offset(SIDE_LEFT, 0.105, 0)
	frame.set_anchor_and_offset(SIDE_RIGHT, 0.895, 0)
	frame.set_anchor_and_offset(SIDE_TOP, 0.08, 0)
	frame.set_anchor_and_offset(SIDE_BOTTOM, 0.92, 0)
	frame.add_theme_stylebox_override("panel", KTTheme.make_panel_style(KTTheme.COL_PANEL_ELEV, KTTheme.COL_BRASS, 9, 2, 20, true))
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 14)
	frame.add_child(body)

	var header := HBoxContainer.new()
	body.add_child(header)
	_title = _label(header, "", 25, KTTheme.COL_GOLD_BRIGHT)
	_title.size_flags_horizontal = SIZE_EXPAND_FILL
	var close := Button.new()
	close.name = "CloseOperativeDetails"
	close.text = "关闭  [Esc]"
	close.focus_mode = FOCUS_NONE
	KTTheme.apply_accent_button(close, KTTheme.COL_BRASS)
	close.pressed.connect(close_requested.emit)
	header.add_child(close)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	body.add_child(_scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 16)
	_scroll.add_child(_content)


static func base_stats(op: Dictionary) -> String:
	return "APL %d   移动 %s″   豁免 %d+   耐伤 %d" % [
		op["apl_base"], str(op["move_base"]).trim_suffix(".0"), op["save"], op["wounds_max"]]


func show_for(op: Dictionary, team_name: String, activation: String, markers: String, effects: String) -> void:
	for child in _content.get_children():
		_content.remove_child(child)
		child.queue_free()
	_title.text = op["name"]
	_add_overview(op, team_name, activation, markers, effects)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 20)
	_content.add_child(columns)
	var weapons := VBoxContainer.new()
	weapons.name = "OperativeWeapons"
	weapons.size_flags_horizontal = SIZE_EXPAND_FILL
	weapons.add_theme_constant_override("separation", 8)
	columns.add_child(weapons)
	_add_weapons(weapons, op.get("weapons", []))

	var abilities := VBoxContainer.new()
	abilities.name = "OperativeAbilities"
	abilities.size_flags_horizontal = SIZE_EXPAND_FILL
	abilities.add_theme_constant_override("separation", 8)
	columns.add_child(abilities)
	_add_abilities(abilities, op.get("abilities", []))
	_scroll.scroll_vertical = 0
	show()


func _add_overview(op: Dictionary, team_name: String, activation: String, markers: String, effects: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	_content.add_child(row)
	var portrait := TextureRect.new()
	portrait.texture = KTData.operative_headshot(op)
	portrait.custom_minimum_size = Vector2(112, 128)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(portrait)

	var facts := VBoxContainer.new()
	facts.size_flags_horizontal = SIZE_EXPAND_FILL
	facts.add_theme_constant_override("separation", 7)
	row.add_child(facts)
	var identity := HBoxContainer.new()
	facts.add_child(identity)
	var role: String = op.get("role", "")
	_label(identity, team_name if role.is_empty() else "%s · %s" % [team_name, role], 17, KTTheme.COL_TEXT).size_flags_horizontal = SIZE_EXPAND_FILL
	_label(identity, activation, 17, KTTheme.COL_GOLD_BRIGHT, false)
	var health := HBoxContainer.new()
	health.add_theme_constant_override("separation", 10)
	facts.add_child(health)
	var bar := KTWidgets.TraumaBar.new(op["wounds_cur"], op["wounds_max"], KTTheme.COL_EMERALD)
	bar.custom_minimum_size.y = 12
	bar.size_flags_horizontal = SIZE_EXPAND_FILL
	bar.size_flags_vertical = SIZE_SHRINK_CENTER
	health.add_child(bar)
	_label(health, "%d / %d" % [op["wounds_cur"], op["wounds_max"]], 17, KTTheme.COL_TEXT, false)
	_label(facts, base_stats(op), 18, KTTheme.COL_TEXT)
	var stance := "隐匿" if op["order"] == "conceal" else "交战"
	_label(facts, "%s姿态　剩余 AP %d　底盘 %d 毫米" % [stance, op["ap_left"], op["base_mm"]], 15, KTTheme.COL_MUTED.lightened(0.3))
	if not markers.is_empty():
		_label(facts, markers, 15, KTTheme.COL_TEXT)
	if not effects.is_empty():
		style_effects(_label(facts, effects, 15, KTTheme.COL_TEXT))
	if not op.get("keywords", []).is_empty():
		_label(facts, " · ".join(op["keywords"]), 15, KTTheme.COL_TEXT)


static func style_effects(label: Label) -> void:
	var font := FontVariation.new()
	font.base_font = KTTheme.get_cjk_font()
	font.variation_embolden = 0.55
	label.name = "OperativeEffects"
	label.add_theme_font_override("font", font)
	label.add_theme_color_override("font_color", KTTheme.COL_VIOLET.lightened(0.4))


func _add_weapons(column: VBoxContainer, weapons: Array) -> void:
	_label(column, "武器", 21, KTTheme.COL_GOLD_BRIGHT)
	for kind: String in ["ranged", "melee"]:
		var profiles := weapons.filter(func(weapon): return weapon["kind"] == kind)
		if profiles.is_empty():
			continue
		_label(column, "远程武器" if kind == "ranged" else "近战武器", 15, KTTheme.COL_BRASS)
		for weapon: Dictionary in profiles:
			var entry := _entry(column)
			_label(entry, weapon["name"], 17, KTTheme.COL_TEXT)
			_label(entry, "攻击骰 %d　命中 %d+　普通伤害 %d　关键伤害 %d" % [
				weapon["attacks"], weapon["hit"], weapon["normal_dmg"], weapon["crit_dmg"]], 15, KTTheme.COL_TEXT)
			var keywords: Array = weapon.get("keywords", [])
			if not keywords.is_empty():
				_label(entry, " · ".join(keywords), 15, KTTheme.COL_BRASS)
	if weapons.is_empty():
		_label(column, "无武器", 15, KTTheme.COL_MUTED)


func _add_abilities(column: VBoxContainer, abilities: Array) -> void:
	_label(column, "特殊能力", 21, KTTheme.COL_GOLD_BRIGHT)
	for ability: Dictionary in abilities:
		var entry := _entry(column)
		var heading := HBoxContainer.new()
		entry.add_child(heading)
		_label(heading, ability["name"], 17, KTTheme.COL_TEXT).size_flags_horizontal = SIZE_EXPAND_FILL
		if ability.has("ap"):
			_label(heading, "%s AP" % str(ability["ap"]), 15, KTTheme.COL_BRASS, false)
		_label(entry, ability["text"], 16, KTTheme.COL_TEXT)
	if abilities.is_empty():
		_label(column, "无特殊能力", 15, KTTheme.COL_MUTED)


func _entry(parent: VBoxContainer) -> VBoxContainer:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", KTTheme.make_panel_style(Color("#1a222d"), Color("#45505a"), 6, 1, 10))
	parent.add_child(card)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 4)
	card.add_child(body)
	return body


func _label(parent: Control, caption: String, font_size: int, tint: Color, wrap := true) -> Label:
	var label := Label.new()
	label.text = caption
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	parent.add_child(label)
	return label
