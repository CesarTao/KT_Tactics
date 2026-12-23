extends "res://src/ui/kt_setup_picker.gd"

signal operative_inspected(template: Dictionary)

var _team: Dictionary
var _draft: Array
var _card_controls: Dictionary = {}
var _last_clicked := ""
var _before_click: Array = []
var _revealing := false
var _revealed_rosters: Dictionary


func _ready() -> void:
	_build_sheet("RosterPicker", "OperativeScroll", "ConfirmRoster")


func configure(side_name: String, team: Dictionary, draft: Array) -> void:
	if _revealing or not is_same(_draft, draft):
		_revealing = false
		_revealed_rosters = {}
		_draft = draft
		_team = team
		_last_clicked = ""
		_before_click.clear()
		_heading.text = "%s  /  选择出战特工" % side_name
		_hint.text = "单击选择 · 双击详情"
		_confirm.text = "确认出战"
		_build_cards()
	_refresh_draft()
	show()


func configure_reveal(sides: Dictionary, rosters: Dictionary) -> void:
	if not _revealing or not is_same(_revealed_rosters, rosters):
		_revealing = true
		_revealed_rosters = rosters
		_clear_sections()
		_card_controls.clear()
		for side: String in ["A", "B"]:
			var entry: Dictionary = sides[side]
			var team := KTData.get_team(entry["team_id"])
			var ids: Array = rosters[side]
			var flow := _add_section(side, "%s 方 · %s · %d 名" % [side, entry["name"], ids.size()])
			var templates := {}
			for template: Dictionary in team["operatives"]:
				templates[template["id"]] = template
			var letters := KTEngine.roster_letters(ids, templates)
			for i in ids.size():
				var display: Dictionary = templates[ids[i]].duplicate()
				display.name += letters[i]
				_add_card(flow, display, 1)
	_heading.text = "出战名单"
	_summary.text = "双方名单已公开"
	_summary.add_theme_color_override("font_color", KTTheme.COL_TEXT)
	_hint.text = "双击详情"
	_confirm.text = "确认名单  [Space]"
	_confirm.disabled = false
	show()


func remember_hidden() -> void:
	_last_clicked = ""
	_before_click.clear()
	hide()


func _build_cards() -> void:
	_clear_sections()
	_card_controls.clear()

	var limit: Dictionary = _team.get("roster_keyword_limit", {})
	var separate_roles := limit.is_empty() or bool(limit.get("separate_roles", false))
	var limited_group := "limited" if separate_roles else "heavy"
	var groups := {"leader": [], "limited": [], "specialist": [], "warrior": []} if separate_roles else {"regular": [], "heavy": []}
	for template: Dictionary in _team.get("operatives", []):
		var group: String
		if separate_roles and template["role"] == "领袖":
			group = "leader"
		elif KTEngine.roster_counts_toward_keyword_limit(template, limit):
			group = limited_group
		elif not separate_roles:
			group = "regular"
		else:
			group = "warrior" if KTEngine.roster_allows_duplicate(_team, template) else "specialist"
		groups[group].append(template)

	var captions := {
		"regular": "常规特工 · 每种限 1",
		limited_group: "%s · 合计限 %d" % [str(limit.get("label", limit.get("keyword", ""))), int(limit.get("limit", 0))],
		"leader": "%s · 必选 %d" % [str(_team.get("leader_label", "领袖")), int(_team.get("required_leaders", 1))],
		"specialist": "专精特工 · 每种限 1",
		"warrior": "%s · 可重复选择" % str(_team.get("repeatable_label", "战士")),
	}
	for id: String in groups:
		if groups[id].is_empty():
			continue
		var flow := _add_section(id, captions[id])
		for template: Dictionary in groups[id]:
			_add_card(flow, template)


func _add_card(flow: HFlowContainer, template: Dictionary, revealed_count := 0) -> void:
	var id: String = template["id"]
	var card := PanelContainer.new()
	card.name = "Operative_" + id
	card.custom_minimum_size = Vector2(153, 211)
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.tooltip_text = "%s · APL %d  移动 %.0f″  豁免 %d+  耐伤 %d" % [
		template["name"], template["apl"], template["move_inches"], template["save"], template["wounds"]]
	var template_tags: Array = template.get("roster_tags", [])
	if not template_tags.is_empty():
		card.tooltip_text += "\n" + "、".join(template_tags)
	flow.add_child(card)
	card.gui_input.connect(_on_card_input.bind(card, template))

	var layout := VBoxContainer.new()
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_theme_constant_override("separation", 4)
	card.add_child(layout)
	var portrait := TextureRect.new()
	portrait.size_flags_vertical = Control.SIZE_EXPAND_FILL
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	portrait.texture = _portrait_for(template)
	if not template.has("portrait_focus_x"):
		portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	layout.add_child(portrait)
	var caption := _label(str(template["name"]), 15)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	layout.add_child(caption)
	var count := _label("", 12)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count.custom_minimum_size.y = 17
	layout.add_child(count)
	if revealed_count > 0:
		_style_card(card, false)
		count.text = "×%d" % revealed_count if revealed_count > 1 else ""
	else:
		_card_controls[id] = {"card": card, "count": count}


func _portrait_for(template: Dictionary) -> Texture2D:
	var texture := KTData.load_tex(str(template.get("portrait", "")))
	if texture == null or not template.has("portrait_focus_x"):
		return texture
	var art_size := texture.get_size()
	var width := minf(art_size.x, art_size.y * 1.08)
	var focus_x := art_size.x * float(template["portrait_focus_x"])
	var crop := AtlasTexture.new()
	crop.atlas = texture
	crop.region = Rect2(clampf(focus_x - width * 0.5, 0.0, art_size.x - width), 2.0, width, art_size.y - 4.0)
	crop.filter_clip = true
	return crop


func _on_card_input(event: InputEvent, card: Control, template: Dictionary) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	if _revealing:
		if event.button_index == MOUSE_BUTTON_LEFT and event.double_click:
			operative_inspected.emit(template)
			card.accept_event()
		return
	var id: String = template["id"]
	if event.button_index == MOUSE_BUTTON_RIGHT:
		_draft.erase(id)
		_last_clicked = ""
	elif event.button_index == MOUSE_BUTTON_LEFT:
		if event.double_click:
			if _last_clicked == id:
				_draft.assign(_before_click)
			_last_clicked = ""
			_refresh_draft()
			operative_inspected.emit(template)
			card.accept_event()
			return
		_before_click = _draft.duplicate()
		_last_clicked = id
		if _draft.has(id) and not KTEngine.roster_allows_duplicate(_team, template):
			_draft.erase(id)
		else:
			var candidate := _draft.duplicate()
			candidate.append(id)
			var result := KTEngine.validate_roster(_team, candidate, false)
			if not result["ok"]:
				_refresh_draft(result["reason"])
				card.accept_event()
				return
			_draft.append(id)
	else:
		return
	KTSfx.play("card_lift", -6.0, 0.05)
	_refresh_draft()
	card.accept_event()


func _refresh_draft(message := "") -> void:
	var check := KTEngine.validate_roster(_team, _draft)
	_confirm.disabled = not check["ok"]
	var status := str(check["reason"]) if not check["ok"] else "编成合法"
	_summary.text = "已选 %d / %d  ·  %s" % [
		_draft.size(), int(_team.get("roster_size", 6)), status if message.is_empty() else message]
	_summary.add_theme_color_override("font_color", KTTheme.COL_TEXT if check["ok"] else KTTheme.COL_GOLD_BRIGHT)
	for id: String in _card_controls:
		var components: Dictionary = _card_controls[id]
		var card: PanelContainer = components["card"]
		var count: Label = components["count"]
		var selected := _draft.count(id)
		_style_card(card, selected > 0)
		count.text = ("已选 ×%d" % selected if selected > 1 else "已选") if selected > 0 else ""
		count.add_theme_color_override("font_color", _card_stroke(selected > 0))
