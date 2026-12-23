extends ColorRect

signal roll_requested
signal selection_requested(pool: String, indices: Array)
signal reroll_requested(pool: String, mode: String)
signal pass_requested(pool: String)
signal map_requested

const ATTACK := Color("#ce9770")
const DEFENCE := Color("#9eafb9")
const INK := Color("#191519")
const RollTray := preload("res://src/ui/kt_combat_roll_tray.gd")
const FIREFIGHT_PLOYS := ["异形，决不饶恕", "先进鸟卜扫描", "超人体格", "腐烂诅咒", "恶心韧性", "震慑突袭"]

var footer: VBoxContainer
var primary: Button
var _title: Label
var _estimate: Label
var _panes: Array[VBoxContainer] = []
var _headers: Array[Label] = []
var _cp_labels: Array[Label] = []
var _roll_trays: Array[RollTray] = []
var _weapons: Array[Label] = []
var _weapon_stats: Array[Label] = []
var _weapon_rules: Array[Label] = []
var _status: Array[Label] = []


func _ready() -> void:
	name = "CombatResolution"
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	color = Color(0.012, 0.009, 0.013, 0.77)
	mouse_filter = MOUSE_FILTER_STOP
	var frame := PanelContainer.new()
	frame.name = "CombatWindow"
	add_child(frame)
	frame.set_anchor_and_offset(SIDE_RIGHT, 0.95, 0)
	frame.set_anchor_and_offset(SIDE_LEFT, 0.05, 0)
	frame.set_anchor_and_offset(SIDE_BOTTOM, 0.955, 0)
	frame.set_anchor_and_offset(SIDE_TOP, 0.045, 0)
	frame.add_theme_stylebox_override("panel", KTTheme.make_panel_style(INK, Color("#795845"), 7, 2, 16))
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 12)
	frame.add_child(body)
	var header := Control.new()
	header.custom_minimum_size.y = 44
	body.add_child(header)
	_title = _label("", 28, KTTheme.COL_GOLD_BRIGHT)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_title)
	_title.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var view_map := _button("查看地图", KTTheme.COL_BRASS)
	view_map.name = "ViewCombatMap"
	header.add_child(view_map)
	view_map.set_anchors_and_offsets_preset(PRESET_CENTER_RIGHT)
	view_map.offset_left = -128
	view_map.offset_right = 0
	view_map.offset_top = -19
	view_map.offset_bottom = 19
	view_map.pressed.connect(func(): map_requested.emit())
	var columns := HBoxContainer.new()
	columns.size_flags_vertical = SIZE_EXPAND_FILL
	columns.add_theme_constant_override("separation", 14)
	body.add_child(columns)
	_add_pane(columns, ATTACK, "AttackDice")
	_add_pane(columns, DEFENCE, "DefenceDice")
	footer = VBoxContainer.new()
	footer.add_theme_constant_override("separation", 6)
	body.add_child(footer)
	_estimate = _label("", 17, KTTheme.COL_GOLD_BRIGHT)
	_estimate.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.add_child(_estimate)


func _add_pane(columns: HBoxContainer, accent: Color, tray_name: String) -> void:
	var name_prefix := "Attack" if tray_name == "AttackDice" else "Defence"
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", KTTheme.make_panel_style(Color("#231e24"), accent.darkened(0.5), 5, 1, 12))
	columns.add_child(panel)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 5)
	panel.add_child(body)
	var headline := HBoxContainer.new()
	headline.add_theme_constant_override("separation", 12)
	body.add_child(headline)
	var header := _label("", 20, accent.lightened(0.24))
	header.size_flags_horizontal = SIZE_EXPAND_FILL
	header.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	headline.add_child(header)
	_headers.append(header)
	var cp := _label("", 18, KTTheme.COL_GOLD_BRIGHT)
	cp.name = name_prefix + "CP"
	headline.add_child(cp)
	_cp_labels.append(cp)
	var weapon := _label("", 14, KTTheme.COL_TEXT)
	weapon.name = name_prefix + "Weapon"
	weapon.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	weapon.mouse_filter = MOUSE_FILTER_PASS
	body.add_child(weapon)
	_weapons.append(weapon)
	var stats := _label("", 13, KTTheme.COL_TEXT)
	stats.name = name_prefix + "WeaponStats"
	stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(stats)
	_weapon_stats.append(stats)
	var rules := _label("", 13, KTTheme.COL_BRASS)
	rules.name = name_prefix + "WeaponRules"
	rules.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(rules)
	_weapon_rules.append(rules)
	var status := _label("", 13, accent)
	body.add_child(status)
	_status.append(status)
	var tray := RollTray.new()
	tray.name = name_prefix + "RollTray"
	tray.throw_requested.connect(roll_requested.emit)
	body.add_child(tray)
	_roll_trays.append(tray)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	var content := VBoxContainer.new()
	content.name = tray_name
	content.size_flags_horizontal = SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 4)
	scroll.add_child(content)
	_panes.append(content)


func render(title: String, left: Dictionary, right: Dictionary, estimate: String) -> void:
	primary = null
	_title.text = title
	_estimate.text = estimate
	_render_pane(0, left, ATTACK)
	_render_pane(1, right, DEFENCE)


func reset_roll_trays() -> void:
	for tray in _roll_trays:
		tray.reset()


func _render_pane(index: int, data: Dictionary, accent: Color) -> void:
	_headers[index].text = data["name"]
	_cp_labels[index].text = "剩余 %d CP" % data["cp"]
	_weapons[index].text = data["weapon"]
	_weapons[index].tooltip_text = data["weapon"]
	_weapon_stats[index].text = data["weapon_stats"]
	_weapon_stats[index].visible = not _weapon_stats[index].text.is_empty()
	_weapon_rules[index].text = data["weapon_rules"]
	_weapon_rules[index].visible = not _weapon_rules[index].text.is_empty()
	_status[index].text = data["status"]
	_status[index].visible = not _status[index].text.is_empty()
	var content := _panes[index]
	for child in content.get_children():
		content.remove_child(child)
		child.queue_free()
	var pool: String = data["pool"]
	var dice: Array = data["dice"]
	var selected: Array = data["selected"]
	var active: bool = data["selectable"]
	var tray := _roll_trays[index]
	var count: int = data["count"]
	if data["roll"] and count > 0:
		tray.prepare(count, data["dice_theme"])
	elif tray.prepared_count > 0:
		if data["animate"] and not dice.is_empty():
			tray.play_throw(dice)
		else:
			tray.reset()
	if data["roll"]:
		var roll := _button("投掷 %d 枚骰子  [Space]" % count if count > 0 else "确认骰池  [Space]", accent)
		roll.name = "RollAttack" if index == 0 else "RollDefence"
		roll.custom_minimum_size.y = 42
		roll.pressed.connect(func(): roll_requested.emit())
		content.add_child(roll)
		primary = roll
	for face in range(1, 7):
		var row := HBoxContainer.new()
		row.name = "Face%d" % face
		row.custom_minimum_size.y = 48
		row.add_theme_constant_override("separation", 6)
		content.add_child(row)
		var same_face: Array = []
		for i in range(dice.size()):
			if int(dice[i]["val"]) == face and not dice[i].get("locked", false) and not dice[i].get("rerolled", false):
				same_face.append(i)
		var face_btn := _button(str(face), accent)
		face_btn.name = "SelectFace%d" % face
		face_btn.custom_minimum_size = Vector2(38, 30)
		face_btn.disabled = not active or same_face.is_empty()
		face_btn.tooltip_text = "选择所有可重投的 %d 点骰子" % face
		face_btn.pressed.connect(func(): selection_requested.emit(pool, same_face))
		row.add_child(face_btn)
		for i in range(dice.size()):
			var d: Dictionary = dice[i]
			if int(d["val"]) != face:
				continue
			var marked := bool(d.get("rerolled", false)) or bool(d.get("locked", false))
			var kind := "fail"
			if not d.get("locked", false) and face >= int(data["hit"]) and face > 1:
				kind = "crit" if face >= int(data["crit"]) else "norm"
			var die := KTWidgets.GraphicDie.new()
			die.name = "Die%d" % int(d.get("id", i))
			die.setup(face, d.get("kind", kind), marked, selected.has(i), active, float(i) * 0.025 if data["animate"] else -1.0, 39.0)
			die.tooltip_text = "已锁定" if d.get("locked", false) else ("已重投" if d.get("rerolled", false) else "%d 点 · Ctrl＋单击可多选" % face)
			die.die_clicked.connect(func(): selection_requested.emit(pool, [i]))
			row.add_child(die)
	var tags: Array = data["tags"]
	if not tags.is_empty():
		var mods := _label("增益与修正  ·  " + "  /  ".join(tags.map(format_rule_label)), 13, KTTheme.COL_TEXT)
		mods.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		content.add_child(mods)
	if active:
		var actions := HFlowContainer.new()
		actions.add_theme_constant_override("h_separation", 5)
		actions.add_theme_constant_override("v_separation", 5)
		content.add_child(actions)
		for mode: String in data["options"]:
			var use := _button("指挥重投" if mode == "cp" else "利用%s重投" % format_rule_label(KTCombat.REROLL_NAMES[mode]), accent)
			use.name = "Reroll_" + mode
			use.disabled = not KTCombat.valid_reroll_selection(dice, selected, mode)
			use.pressed.connect(func(): reroll_requested.emit(pool, mode))
			actions.add_child(use)
		if data["pass"]:
			var skip := _button("跳过重投  [Space]", accent)
			skip.name = "PassReroll"
			skip.pressed.connect(func(): pass_requested.emit(pool))
			actions.add_child(skip)
			primary = skip


static func format_rule_label(value: String) -> String:
	for ploy: String in FIREFIGHT_PLOYS:
		if value == ploy or value.begins_with(ploy + "：") or value.begins_with(ploy + ":"):
			return "“%s”%s" % [ploy, value.substr(ploy.length())]
	return value


func _label(value: String, size_px: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", size_px)
	label.add_theme_color_override("font_color", tint)
	return label


func _button(value: String, accent: Color) -> Button:
	var button := Button.new()
	button.text = value
	button.focus_mode = FOCUS_NONE
	button.add_theme_font_size_override("font_size", 13)
	KTTheme.apply_accent_button(button, accent, 0.19)
	return button
