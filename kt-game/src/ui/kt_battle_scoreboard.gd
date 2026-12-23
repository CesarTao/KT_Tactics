extends ColorRect

signal close_requested
signal team_inspected(side_id: String)
signal mission_inspected
var _mission_button: Button
signal tac_op_inspected(entry: Dictionary)
signal primary_op_inspected(entry: Dictionary)

const PrimaryOpPicker := preload("res://src/ui/kt_primary_op_picker.gd")
const TAC_OP_CARD_SIZE := Vector2(160, 224)

const FIREFIGHT_KEYS := {
	"IMP-AOD": {"调整条令": "adjust_doctrine", "超人体格": "transhuman_physiology",
		"震慑突袭": "shock_assault", "复仇之怒": "wrath_of_vengeance"},
	"CHAOS-PM": {"致命毒素": "virulent_poison", "剧毒破灭": "poisonous_demise",
		"恶心韧性": "disgustingly_resilient", "腐烂诅咒": "curse_of_rot"},
	"IMP-DW": {"异形，决不饶恕": "dw_xenos", "占卜仪追踪": "auspex_tracking",
		"先进鸟卜扫描": "dw_advanced_auspex", "超人体格": "dw_transhuman"},
}

var _title: Label
var _teams: HBoxContainer
var _scroll: ScrollContainer


func _ready() -> void:
	name = "BattleScoreboard"
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	color = Color(0.018, 0.021, 0.03, 0.79)
	mouse_filter = MOUSE_FILTER_STOP
	var frame := PanelContainer.new()
	add_child(frame)
	frame.set_anchor_and_offset(SIDE_RIGHT, 0.88, 0)
	frame.set_anchor_and_offset(SIDE_LEFT, 0.12, 0)
	frame.set_anchor_and_offset(SIDE_BOTTOM, 0.92, 0)
	frame.set_anchor_and_offset(SIDE_TOP, 0.08, 0)
	frame.add_theme_stylebox_override("panel", KTTheme.make_panel_style(KTTheme.COL_PANEL_ELEV, KTTheme.COL_BRASS, 9, 2, 20, true))
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 14)
	frame.add_child(body)
	var header := HBoxContainer.new()
	body.add_child(header)
	_title = _label(header, "", 25, KTTheme.COL_GOLD_BRIGHT)
	_title.size_flags_horizontal = SIZE_EXPAND_FILL
	_mission_button = Button.new()
	_mission_button.focus_mode = Control.FOCUS_NONE
	KTTheme.apply_accent_button(_mission_button, KTTheme.COL_GOLD_BRIGHT)
	_mission_button.pressed.connect(func(): mission_inspected.emit())
	header.add_child(_mission_button)
	var close_button := Button.new()
	close_button.name = "CollapseScoreboard"
	close_button.text = "收起  [Esc]"
	KTTheme.apply_accent_button(close_button, KTTheme.COL_BRASS)
	close_button.pressed.connect(func(): close_requested.emit())
	header.add_child(close_button)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	body.add_child(_scroll)
	_teams = HBoxContainer.new()
	_teams.add_theme_constant_override("separation", 16)
	_teams.size_flags_horizontal = SIZE_EXPAND_FILL
	_teams.size_flags_vertical = SIZE_EXPAND_FILL
	_scroll.add_child(_teams)
	hide()


func render(engine: KTEngine, player_side: String) -> void:
	_mission_button.text = "主任务 · " + engine.mission_title()
	_mission_button.tooltip_text = KTEngine.Crit.HELP[engine.mission()]
	var tp := int(engine.state["tp"])
	_title.text = "计分板   ·   TP %d / 4" % tp
	for child in _teams.get_children():
		_teams.remove_child(child)
		child.queue_free()
	_render_team(engine, "A", KTTheme.COL_IMPERIAL, player_side == "A")
	_render_team(engine, "B", KTTheme.COL_NURGLE, player_side == "B")
	_scroll.scroll_vertical = 0


func _render_team(engine: KTEngine, side_id: String, accent: Color, own_side: bool) -> void:
	var side: Dictionary = engine.state["sides"][side_id]
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", KTTheme.make_panel_style(Color("#1a222d"), accent.darkened(0.24), 7, 1, 16))
	_teams.add_child(panel)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 12)
	panel.add_child(body)

	var heading := HBoxContainer.new()
	body.add_child(heading)
	var team_name := _label(heading, side["name"], 22, accent.lightened(0.35))
	team_name.name = "ScoreTeam" + side_id
	team_name.size_flags_horizontal = SIZE_EXPAND_FILL
	team_name.tooltip_text = "查看全部特工与规则"
	team_name.mouse_filter = MOUSE_FILTER_STOP
	team_name.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	team_name.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			team_name.accept_event()
			team_inspected.emit(side_id))
	_label(heading, "%d VP   ·   %d CP" % [engine.get_total_vp(side_id), side["cp"]], 20, KTTheme.COL_GOLD_BRIGHT)
	var overview := HBoxContainer.new()
	overview.add_theme_constant_override("separation", 18)
	body.add_child(overview)
	var scores := VBoxContainer.new()
	scores.size_flags_horizontal = SIZE_EXPAND_FILL
	scores.add_theme_constant_override("separation", 10)
	overview.add_child(scores)
	_render_scores(scores, engine, side_id)
	if engine.mission() == 9:
		_label(scores,"代码 "+str(engine.state["sides"][side_id].get("sequence",[])),15,accent)
	if engine.mission() == 6:
		for op in engine.state["operatives"]:
			if op["side"] == side_id and KTEngine.Crit.carrying(op):
				_label(scores,"密钥 · "+op["name"],15,accent)
	var card_column := VBoxContainer.new()
	card_column.add_theme_constant_override("separation", 6)
	overview.add_child(card_column)
	_label(card_column, "次要任务", 16, KTTheme.COL_GOLD_BRIGHT)
	var include_secret: bool = own_side and engine.state.get("mode") == "ai"
	_render_tac_op(card_column, engine, side_id, include_secret)
	if own_side:
		var primary := PrimaryOpPicker.entry_for(side.get("primary_op", ""))
		if not primary.is_empty():
			var primary_column := VBoxContainer.new()
			primary_column.add_theme_constant_override("separation", 6)
			overview.add_child(primary_column)
			_label(primary_column, "主要行动 ×1.5", 16, KTTheme.COL_GOLD_BRIGHT)
			_render_op_card(primary_column, side_id + "PrimaryOp", primary, primary_op_inspected.emit.bind(primary))
	var progress_text := engine.tac_status_text(side_id, include_secret)
	if not progress_text.is_empty():
		var progress_label := _label(scores, progress_text, 14, KTTheme.COL_MUTED)
		progress_label.name = side_id + "TacOpProgress"
		progress_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	var ploys := HBoxContainer.new()
	ploys.add_theme_constant_override("separation", 8)
	body.add_child(ploys)
	_render_ploys(ploys, engine, side_id, "战略计谋", accent)
	_render_ploys(ploys, engine, side_id, "交战计谋", accent)

	if engine.state["phase"] == "GAME_OVER":
		_label(body, "主要行动加成  +%d VP" % engine.primary_bonus(side_id), 15, KTTheme.COL_TEXT)

	var spacer := Control.new()
	spacer.size_flags_vertical = SIZE_EXPAND_FILL
	body.add_child(spacer)
	body.add_child(HSeparator.new())
	var progress := engine.get_kill_score_progress(side_id)
	var score := "击杀 · %d VP   ｜   等级 %d   ｜   已击杀 %d/%d" % [
		side["vp_kill"], progress["grade"], progress["kills"], progress["starting_count"]]
	if int(side.get("kill_bonus", 0)) > 0:
		score += "   ·   含等级优势 +%d VP" % side["kill_bonus"]
	_label(body, score, 16, KTTheme.COL_GOLD_BRIGHT).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var next := "已达最高击杀等级" if int(progress["next"]) <= 0 else "再击杀 %d 名 → 等级 %d" % [progress["next"], int(progress["grade"]) + 1]
	_label(body, next, 16, KTTheme.COL_TEXT).name = side_id + "Kill"


func _render_scores(parent: VBoxContainer, engine: KTEngine, side_id: String) -> void:
	var table := GridContainer.new()
	table.columns = 3
	table.add_theme_constant_override("v_separation", 4)
	table.add_theme_constant_override("h_separation", 12)
	parent.add_child(table)
	for text in ["转折点", "关键 VP", "战术 VP"]:
		_label(table, text, 14, KTTheme.COL_MUTED).size_flags_horizontal = SIZE_EXPAND_FILL
	var side: Dictionary = engine.state["sides"][side_id]
	var history: Dictionary = side.get("vp_by_tp", {})
	var current_tp := int(engine.state["tp"])
	var assigned_key := 0
	var assigned_tac := 0
	for tp in range(1, 5):
		var score: Dictionary = history.get(tp, {})
		var key := int(score.get("key", 0))
		var tac := int(score.get("tac", 0))
		assigned_key += key
		assigned_tac += tac
		var color := KTTheme.COL_GOLD_BRIGHT if tp == current_tp else KTTheme.COL_TEXT
		_label(table, "TP %d" % tp, 16, color)
		_label(table, str(key) if tp <= current_tp else "—", 16, color).name = "%sKey%d" % [side_id, tp]
		_label(table, str(tac) if tp <= current_tp else "—", 16, color).name = "%sTac%d" % [side_id, tp]
	if int(side["vp_key"]) > assigned_key or int(side["vp_tac"]) > assigned_tac:
		_label(table, "旧记录", 14, KTTheme.COL_MUTED)
		_label(table, str(maxi(0, int(side["vp_key"]) - assigned_key)), 14, KTTheme.COL_MUTED)
		_label(table, str(maxi(0, int(side["vp_tac"]) - assigned_tac)), 14, KTTheme.COL_MUTED)
	_label(table, "合计", 16, KTTheme.COL_GOLD_BRIGHT)
	_label(table, str(side["vp_key"]), 16, KTTheme.COL_GOLD_BRIGHT)
	_label(table, str(side["vp_tac"]), 16, KTTheme.COL_GOLD_BRIGHT)


func _render_tac_op(parent: VBoxContainer, engine: KTEngine, side_id: String, include_secret: bool) -> void:
	var side: Dictionary = engine.state["sides"][side_id]
	var entry := {}
	if include_secret or bool(side.get("tac_revealed", false)):
		entry = KTEngine.tac_op_info(engine.tac_op_of(side_id))
	_render_op_card(parent, side_id + "TacOp", entry, tac_op_inspected.emit.bind(entry))


func _render_op_card(parent: VBoxContainer, node_prefix: String, entry: Dictionary, inspect: Callable) -> void:
	var card := PanelContainer.new()
	card.name = node_prefix + "Card"
	card.custom_minimum_size = TAC_OP_CARD_SIZE
	card.add_theme_stylebox_override("panel", KTTheme.make_panel_style(Color.BLACK, KTTheme.COL_BRASS.darkened(0.5), 5, 1, 4))
	parent.add_child(card)

	if entry.is_empty():
		var status := _label(card, "暂未揭示", 16, KTTheme.COL_MUTED)
		status.name = node_prefix + "Status"
		status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		return

	var open := Button.new()
	open.name = node_prefix + "Inspect"
	open.flat = true
	open.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	open.tooltip_text = "%s · 点击查看大图" % entry["name"]
	open.pressed.connect(inspect)
	card.add_child(open)
	var art := KTData.load_tex(entry.get("card", ""))
	if art == null:
		open.text = entry["name"]
		return
	var face := TextureRect.new()
	face.name = node_prefix + "Face"
	face.texture = art
	face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	face.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	face.mouse_filter = MOUSE_FILTER_IGNORE
	open.add_child(face)
	face.set_anchors_and_offsets_preset(PRESET_FULL_RECT)


func _render_ploys(parent: HBoxContainer, engine: KTEngine, side_id: String, category: String, accent: Color) -> void:
	var side: Dictionary = engine.state["sides"][side_id]
	var column := VBoxContainer.new()
	column.size_flags_horizontal = SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 6)
	parent.add_child(column)
	_label(column, category, 17, accent.lightened(0.35))
	var team_id: String = side["team_id"]
	var strategic := category == "战略计谋"
	var current: bool = engine.state["phase"] in ["STRATEGY", "FIREFIGHT", "GAME_OVER"]
	for rule: Dictionary in KTData.get_ploys(team_id, category):
		var title: String = rule["title"]
		var key: String = FIREFIGHT_KEYS.get(team_id, {}).get(title, "")
		var marked: bool = current and (side["active_ploys"].has(title) if strategic else side["used_ploys_tp"].has(key))
		var text := title
		if marked and title == "战斗条令":
			text += " · " + str({"tactical": "战术", "assault": "突击", "devastator": "毁灭"}.get(side["combat_doctrine"], ""))
		if marked and title == "任务战术":
			text += " · " + ("隐匿" if side.get("dw_mission_order") == "conceal" else "交战")
		_ploy_label(column, side_id, title, text, marked, "已开启" if strategic else "已使用", rule.get("body", ""))


func _ploy_label(parent: VBoxContainer, side_id: String, title: String, text: String, marked: bool, status: String, detail: String) -> void:
	var label := _label(parent, text + ("  ·  " + status if marked else ""), 15, KTTheme.COL_GOLD_BRIGHT if marked else KTTheme.COL_MUTED)
	label.name = side_id + title
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if not detail.is_empty():
		label.mouse_filter = MOUSE_FILTER_PASS
		label.tooltip_text = detail


func _label(parent: Control, value: String, size_px: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", size_px)
	label.add_theme_color_override("font_color", tint)
	parent.add_child(label)
	return label
