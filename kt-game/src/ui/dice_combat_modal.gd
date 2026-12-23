class_name DiceCombatModal
extends Control

const DeathwatchCombat := preload("res://src/core/kt_deathwatch_combat_ai.gd")

## Dual-pane combat resolution, tabletop dice animation, initiative, and a read-only map preview.

signal combat_finished(session: Dictionary)
signal combat_vfx_triggered(ev: Dictionary)
signal combat_operation(side: String, title: String, summary: String, details: Array)
signal initiative_finished()
signal map_view_changed()

var engine: KTEngine = null
var _killzone: KillzoneView = null
var session: Dictionary = {}
var _init_result: Dictionary = {}
var _modal_mode: String = "shooting" # "initiative" | "shooting" | "melee"

var _top_vs_panel: PanelContainer
var _top_vs_hb: HBoxContainer
var _last_vs_key: String = ""

var _cmd_panel: PanelContainer
var _phase_lbl: Label
var _mini_dice_hb: HBoxContainer
var _ticker_lbl: Label
var _action_bar: HFlowContainer
var _fx_overlay: Control
const CombatSheet := preload("res://src/ui/kt_combat_sheet.gd")
var _sheet: CombatSheet
var _return_from_map: Button
var _command_rows: VBoxContainer
var _selected_dice: Array = []
var _rolling_pool := ""

# Rule timeline: one row per structured rule event (session["rule_events"]), revealed one beat at
# a time. Beat length comes from KTSettings "combat/rule_step_pause" (0 = everything at once).
var _timeline_vb: VBoxContainer
var _timeline_panel: PanelContainer
var _timeline_shown: int = 0
var _timeline_timer: float = 0.0
var _timeline_playing: bool = false

var _selected_pool: String = ""
var _selected_die_idx: int = -1
var _ai_timer: Timer
var _impact_played_for_session: bool = false

var _ui_sparks: Array[Dictionary] = []
var _ui_rings: Array[Dictionary] = []
var _entrance_tween: Tween = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	# --- 1. TOP BROADCAST VERSUS / INITIATIVE CLASH HEADER ---
	_top_vs_panel = PanelContainer.new()
	_top_vs_panel.anchor_left = 0.5
	_top_vs_panel.anchor_right = 0.5
	_top_vs_panel.anchor_top = 0.0
	_top_vs_panel.anchor_bottom = 0.0
	_top_vs_panel.offset_left = -408.0
	_top_vs_panel.offset_right = 408.0
	_top_vs_panel.offset_top = 8.0
	_top_vs_panel.offset_bottom = 98.0
	_top_vs_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_top_vs_panel.add_theme_stylebox_override(
		"panel",
		KTTheme.make_panel_style(Color(0.030, 0.038, 0.060, 0.94), KTTheme.COL_GOLD, 12, 2, 9, true, KTTheme.COL_GOLD_BRIGHT)
	)
	add_child(_top_vs_panel)

	_top_vs_hb = HBoxContainer.new()
	_top_vs_hb.add_theme_constant_override("separation", 14)
	_top_vs_panel.add_child(_top_vs_hb)

	# --- 2. SLEEK FLOATING COMMAND CONSOLE (Bottom-Left in Combat -> 0% Overlap with Right 3D Dice Tray!) ---
	_cmd_panel = PanelContainer.new()
	_cmd_panel.anchor_left = 0.0
	_cmd_panel.anchor_right = 0.0
	_cmd_panel.anchor_top = 1.0
	_cmd_panel.anchor_bottom = 1.0
	_cmd_panel.offset_left = 20.0
	_cmd_panel.offset_right = 776.0
	_cmd_panel.offset_top = -142.0
	_cmd_panel.offset_bottom = -14.0
	_cmd_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_cmd_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_cmd_panel.add_theme_stylebox_override(
		"panel",
		KTTheme.make_panel_style(Color(0.028, 0.036, 0.058, 0.94), KTTheme.COL_GOLD, 12, 2, 10, true, KTTheme.COL_GOLD_BRIGHT)
	)
	add_child(_cmd_panel)

	var root_vb := VBoxContainer.new()
	_command_rows = root_vb
	root_vb.add_theme_constant_override("separation", 6)
	_cmd_panel.add_child(root_vb)

	# Row 1: Phase Ribbon + Synced Quick-Select Mini-Die Chips + Hotkey Hint
	var hdr_hb := HBoxContainer.new()
	hdr_hb.add_theme_constant_override("separation", 8)
	root_vb.add_child(hdr_hb)

	var orn_l := Label.new()
	orn_l.text = "🎲"
	orn_l.add_theme_font_size_override("font_size", 15)
	hdr_hb.add_child(orn_l)

	_phase_lbl = Label.new()
	_phase_lbl.add_theme_font_size_override("font_size", 15)
	_phase_lbl.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
	hdr_hb.add_child(_phase_lbl)

	_mini_dice_hb = HBoxContainer.new()
	_mini_dice_hb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mini_dice_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	_mini_dice_hb.add_theme_constant_override("separation", 5)
	hdr_hb.add_child(_mini_dice_hb)

	var hint_hk := Label.new()
	hint_hk.text = "右键环绕 · 滚轮缩放 · [Space] 推进"
	hint_hk.add_theme_font_size_override("font_size", 11)
	hint_hk.add_theme_color_override("font_color", KTTheme.COL_MUTED)
	hdr_hb.add_child(hint_hk)

	# Row 2: Rule timeline (replaces the one-line ticker). Each row = icon · rule chip · what it did.
	_timeline_panel = PanelContainer.new()
	_timeline_panel.add_theme_stylebox_override(
		"panel",
		KTTheme.make_panel_style(Color(0.018, 0.024, 0.038, 0.90), Color(0.24, 0.28, 0.36, 0.65), 6, 1, 6)
	)
	root_vb.add_child(_timeline_panel)

	var timeline_scroll := ScrollContainer.new()
	timeline_scroll.custom_minimum_size.y = 146
	timeline_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_timeline_panel.add_child(timeline_scroll)
	var timeline_bar := timeline_scroll.get_v_scroll_bar()
	timeline_bar.changed.connect(func(): timeline_bar.value = timeline_bar.max_value)
	_timeline_vb = VBoxContainer.new()
	_timeline_vb.size_flags_horizontal = SIZE_EXPAND_FILL
	_timeline_vb.add_theme_constant_override("separation", 4)
	timeline_scroll.add_child(_timeline_vb)

	# Ticker label kept as the timeline's "empty state" hint row
	_ticker_lbl = Label.new()
	_ticker_lbl.clip_text = true
	_ticker_lbl.custom_minimum_size = Vector2(0, 18)
	_ticker_lbl.add_theme_font_size_override("font_size", 16)
	_ticker_lbl.add_theme_color_override("font_color", KTTheme.COL_MUTED)
	_timeline_vb.add_child(_ticker_lbl)

	# Row 3: Action Blades Bar
	_action_bar = HFlowContainer.new()
	_action_bar.alignment = FlowContainer.ALIGNMENT_END
	_action_bar.add_theme_constant_override("h_separation", 8)
	_action_bar.add_theme_constant_override("v_separation", 5)
	root_vb.add_child(_action_bar)

	_sheet = CombatSheet.new()
	_sheet.roll_requested.connect(_roll_sheet_pool)
	_sheet.selection_requested.connect(_select_sheet_dice)
	_sheet.reroll_requested.connect(_reroll_sheet_dice)
	_sheet.pass_requested.connect(_pass_sheet_reroll)
	_sheet.map_requested.connect(_set_map_preview.bind(true))
	add_child(_sheet)
	_sheet.hide()

	_return_from_map = Button.new()
	_return_from_map.name = "ReturnToCombat"
	_return_from_map.text = "返回结算  [Esc]"
	_return_from_map.focus_mode = FOCUS_NONE
	_return_from_map.add_theme_font_size_override("font_size", 17)
	KTTheme.apply_accent_button(_return_from_map, KTTheme.COL_BRASS, 0.24)
	add_child(_return_from_map)
	_return_from_map.set_anchors_and_offsets_preset(PRESET_CENTER_BOTTOM)
	_return_from_map.offset_left = -110
	_return_from_map.offset_right = 110
	_return_from_map.offset_top = -70
	_return_from_map.offset_bottom = -24
	_return_from_map.pressed.connect(_set_map_preview.bind(false))
	_return_from_map.hide()

	# 2D Spark & Shockwave Canvas Layer (strictly MOUSE_FILTER_IGNORE)
	_fx_overlay = Control.new()
	_fx_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fx_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx_overlay.draw.connect(_draw_ui_fx)
	add_child(_fx_overlay)

	_ai_timer = Timer.new()
	_ai_timer.one_shot = true
	_ai_timer.timeout.connect(_on_ai_combat_step)
	add_child(_ai_timer)


func bind_killzone(kz: KillzoneView) -> void:
	_killzone = kz
	if _killzone != null and not _killzone.tabletop_die_clicked.is_connected(on_tabletop_die_clicked):
		_killzone.tabletop_die_clicked.connect(on_tabletop_die_clicked)


func is_viewing_map() -> bool:
	return _return_from_map != null and _return_from_map.visible


func _set_map_preview(enabled: bool) -> void:
	if is_viewing_map() == enabled:
		return
	_return_from_map.visible = enabled
	_sheet.visible = not enabled
	_fx_overlay.visible = not enabled
	if _killzone != null:
		_killzone.set_combat_map_preview(enabled)
	_ai_timer.stop()
	if visible:
		if not enabled:
			_schedule_ai_melee_if_needed()
			_schedule_ai_shooting_next_if_needed()
		map_view_changed.emit()


func on_tabletop_die_clicked(pool_key: String, die_idx: int) -> void:
	if not visible or is_viewing_map() or _modal_mode != "shooting":
		return
	var step := str(session.get("step", ""))
	if step == "attack_reroll" and pool_key == "atk_dice":
		var atk_arr: Array = session.get("atk_dice", [])
		if die_idx >= 0 and die_idx < atk_arr.size():
			var ad_sel: Dictionary = atk_arr[die_idx]
			if not bool(ad_sel.get("rerolled", false)) and not bool(ad_sel.get("locked", false)):
				_selected_pool = pool_key
				_selected_die_idx = die_idx
				_selected_dice = [die_idx]
				if _killzone != null and _killzone.get_dice_3d() != null:
					_killzone.get_dice_3d().update_selection_highlight(_selected_pool, _selected_die_idx)
				_rebuild_ui()
	elif step == "defence_roll" and pool_key == "def_dice":
		var def_arr: Array = session.get("def_dice", [])
		if die_idx >= 0 and die_idx < def_arr.size():
			var dd_sel: Dictionary = def_arr[die_idx]
			if not bool(dd_sel.get("rerolled", false)) and not bool(dd_sel.get("locked", false)):
				_selected_pool = pool_key
				_selected_die_idx = die_idx
				_selected_dice = [die_idx]
				if _killzone != null and _killzone.get_dice_3d() != null:
					_killzone.get_dice_3d().update_selection_highlight(_selected_pool, _selected_die_idx)
				_rebuild_ui()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if is_viewing_map():
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			accept_event()
			_set_map_preview(false)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode in [KEY_SPACE, KEY_ENTER, KEY_KP_ENTER]:
			if _sheet.visible and is_instance_valid(_sheet.primary) and not _timeline_playing:
				accept_event()
				_sheet.primary.pressed.emit()
				return
			# Trigger explicit [Space] CTA button (never accidentally click melee duel parry buttons!)
			for c in _action_bar.get_children():
				if c is Button and not (c as Button).disabled and c.has_meta("space_cta"):
					accept_event()
					(c as Button).pressed.emit()
					return


func _process(delta: float) -> void:
	if not visible or is_viewing_map():
		return
	_advance_rule_timeline(delta)
	var dirty := false
	var i := _ui_sparks.size() - 1
	while i >= 0:
		var sp: Dictionary = _ui_sparks[i]
		var t_cur: float = float(sp["t"]) + delta
		sp["t"] = t_cur
		var vel: Vector2 = sp["vel"]
		vel.y += 520.0 * delta
		vel *= pow(0.18, delta)
		sp["vel"] = vel
		sp["pos"] = (sp["pos"] as Vector2) + vel * delta
		if t_cur >= float(sp["dur"]):
			_ui_sparks.remove_at(i)
		i -= 1
		dirty = true

	var j := _ui_rings.size() - 1
	while j >= 0:
		var rg: Dictionary = _ui_rings[j]
		var tr: float = float(rg["t"]) + delta
		rg["t"] = tr
		if tr >= float(rg["dur"]):
			_ui_rings.remove_at(j)
		j -= 1
		dirty = true

	if dirty:
		_fx_overlay.queue_redraw()


func _spawn_ui_burst(col: Color, count: int = 28) -> void:
	var origin := _cmd_panel.get_global_rect().get_center()
	if origin.length_squared() < 10.0:
		origin = Vector2(420, 880)
	for _k in range(count):
		var ang: float = randf() * TAU
		var spd: float = randf_range(120.0, 420.0)
		_ui_sparks.append({
			"pos": origin + Vector2(randf_range(-55.0, 55.0), randf_range(-16.0, 16.0)),
			"vel": Vector2(cos(ang), sin(ang)) * spd + Vector2(0.0, -95.0),
			"col": col.lightened(randf_range(0.05, 0.35)),
			"t": 0.0,
			"dur": randf_range(0.30, 0.58),
			"sz": randf_range(2.2, 4.8),
		})
	_ui_rings.append({
		"pos": origin,
		"col": col,
		"t": 0.0,
		"dur": 0.38,
		"r0": 16.0,
		"r1": 145.0,
	})
	_fx_overlay.queue_redraw()


func _draw_ui_fx() -> void:
	for rg in _ui_rings:
		var u: float = clampf(float(rg["t"]) / float(rg["dur"]), 0.0, 1.0)
		var rad: float = lerpf(float(rg["r0"]), float(rg["r1"]), 1.0 - pow(1.0 - u, 2.5))
		var rc: Color = rg["col"]
		_fx_overlay.draw_arc(rg["pos"] as Vector2, rad, 0.0, TAU, 40, Color(rc.r, rc.g, rc.b, (1.0 - u) * 0.68), lerpf(3.6, 1.0, u), true)

	for sp in _ui_sparks:
		var u2: float = clampf(float(sp["t"]) / float(sp["dur"]), 0.0, 1.0)
		var sc: Color = sp["col"]
		var p: Vector2 = sp["pos"]
		var v: Vector2 = sp["vel"]
		var tail: Vector2 = p - v.normalized() * 10.0
		var alpha: float = 1.0 - u2
		_fx_overlay.draw_line(tail, p, Color(sc.r, sc.g, sc.b, alpha * 0.9), float(sp["sz"]) * 0.65)
		_fx_overlay.draw_circle(p, float(sp["sz"]) * (1.0 - u2 * 0.5), Color(1.0, 0.98, 0.88, alpha))


func play_dice_sfx() -> void:
	KTSfx.play("dice_roll", -2.5, 0.05)


func _layout_cmd_panel_for_mode(instant: bool) -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if _entrance_tween != null and _entrance_tween.is_valid():
		_entrance_tween.kill()

	_top_vs_panel.offset_left = -408.0
	_top_vs_panel.offset_right = 408.0

	var tgt_top_t: float = 8.0
	var tgt_top_b: float = 98.0
	var tgt_cmd_l: float = 20.0
	var tgt_cmd_r: float = 776.0
	var tgt_cmd_t: float = -142.0
	var tgt_cmd_b: float = -14.0

	if _modal_mode == "initiative":
		_cmd_panel.anchor_left = 0.5
		_cmd_panel.anchor_right = 0.5
		tgt_cmd_l = -370.0
		tgt_cmd_r = 370.0
		tgt_cmd_t = -132.0
		tgt_cmd_b = -14.0
	else:
		_cmd_panel.anchor_left = 0.0
		_cmd_panel.anchor_right = 0.0

	if instant:
		_top_vs_panel.offset_top = tgt_top_t
		_top_vs_panel.offset_bottom = tgt_top_b
		_cmd_panel.offset_left = tgt_cmd_l
		_cmd_panel.offset_right = tgt_cmd_r
		_cmd_panel.offset_top = tgt_cmd_t
		_cmd_panel.offset_bottom = tgt_cmd_b
		return

	_top_vs_panel.offset_top = -60.0
	_top_vs_panel.offset_bottom = 30.0
	_cmd_panel.offset_left = tgt_cmd_l
	_cmd_panel.offset_right = tgt_cmd_r
	_cmd_panel.offset_top = 20.0
	_cmd_panel.offset_bottom = 148.0

	_entrance_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_entrance_tween.tween_property(_top_vs_panel, "offset_top", tgt_top_t, 0.24)
	_entrance_tween.tween_property(_top_vs_panel, "offset_bottom", tgt_top_b, 0.24)
	_entrance_tween.tween_property(_cmd_panel, "offset_top", tgt_cmd_t, 0.24)
	_entrance_tween.tween_property(_cmd_panel, "offset_bottom", tgt_cmd_b, 0.24)


func snap_entrance_for_capture() -> void:
	_layout_cmd_panel_for_mode(true)


func reset_for_new_match() -> void:
	visible = false
	_set_map_preview(false)
	_sheet.reset_roll_trays()
	if _ai_timer != null:
		_ai_timer.stop()
	if _entrance_tween != null and _entrance_tween.is_valid():
		_entrance_tween.kill()
		_entrance_tween = null
	session = {}
	_init_result = {}
	_modal_mode = "shooting"
	_selected_pool = ""
	_selected_die_idx = -1
	_selected_dice.clear()
	_rolling_pool = ""
	_impact_played_for_session = false
	_last_vs_key = ""
	_ui_sparks.clear()
	_ui_rings.clear()
	if _fx_overlay != null:
		_fx_overlay.queue_redraw()
	if _top_vs_hb != null:
		for c in _top_vs_hb.get_children():
			c.queue_free()
	if _mini_dice_hb != null:
		for c in _mini_dice_hb.get_children():
			c.queue_free()
	if _action_bar != null:
		for c in _action_bar.get_children():
			c.queue_free()
	if _timeline_vb != null:
		_reset_rule_timeline()
	if _killzone != null and _killzone.get_dice_3d() != null:
		_killzone.get_dice_3d().place_tray_idle(true)


# ==============================================================================
# PUBLIC ENTRYPOINTS: INITIATIVE / SHOOTING / MELEE
# ==============================================================================

func open_initiative(eng: KTEngine, init_res: Dictionary, instant: bool = false) -> void:
	engine = eng
	_init_result = init_res
	session = {"kind": "initiative"}
	_modal_mode = "initiative"
	_selected_pool = ""
	_selected_die_idx = -1
	_last_vs_key = ""
	visible = true
	play_dice_sfx()
	_layout_cmd_panel_for_mode(instant)
	if _killzone != null:
		_killzone.frame_initiative_dice_roll(
			int(init_res.get("roll_a", 4)),
			int(init_res.get("roll_b", 3)),
			str(init_res.get("winner", "A")),
			instant
		)
	_spawn_ui_burst(KTTheme.COL_GOLD_BRIGHT, 22)
	_rebuild_ui()
	_schedule_ai_initiative_if_needed()


func open_shooting(eng: KTEngine, sess: Dictionary, auto_fast_for_ai: bool = false) -> void:
	_sheet.reset_roll_trays()
	engine = eng
	session = sess
	session["ci_human_choices"] = true
	session["hoa_ploy_cost"] = engine.hoa_ploy_cost
	session["hoa_use_ploy"] = engine.use_hoa_ploy
	session["hoa_commit_ploy_payment"] = engine.hoa_commit_ploy_payment
	if engine.state["mode"] == "hotseat":
		session["damage_interceptor"] = engine.kasrkin_before_damage
	_modal_mode = "shooting"
	_selected_pool = ""
	_selected_die_idx = -1
	_impact_played_for_session = false
	_last_vs_key = ""
	visible = true
	_reset_rule_timeline()
	_spawn_ui_burst(KTTheme.COL_GOLD_BRIGHT, 20)

	var anim_pool: String = "atk_dice"
	if auto_fast_for_ai:
		_roll_ai_attack()
		anim_pool = "both" if session["step"] == "resolved" else "atk_dice"

	if _killzone != null and _killzone.get_dice_3d() != null:
		_killzone.get_dice_3d().sync_shooting_dice(session, _selected_pool, _selected_die_idx, anim_pool, -1, false)
	_rebuild_ui()
	_schedule_ai_shooting_next_if_needed()


func open_melee(eng: KTEngine, sess: Dictionary) -> void:
	_sheet.reset_roll_trays()
	engine = eng
	session = sess
	var initiator := eng.get_op(sess["attacker_uid"])
	var opponent := eng.get_op(sess["defender_uid"])
	if not initiator.is_empty() and not opponent.is_empty() and KTGeometry.is_in_enemy_control_range(initiator,initiator["pos"],eng.state).is_empty() and opponent in eng.fight_targets(initiator):
		eng.state["hatch_duel"] = [initiator["uid"],opponent["uid"]]
	session["ci_human_choices"] = true
	session["hoa_ploy_cost"] = engine.hoa_ploy_cost
	session["hoa_use_ploy"] = engine.use_hoa_ploy
	session["hoa_commit_ploy_payment"] = engine.hoa_commit_ploy_payment
	if engine.state["mode"] == "hotseat":
		session["damage_interceptor"] = engine.kasrkin_before_damage
	_modal_mode = "melee"
	_selected_pool = ""
	_selected_die_idx = -1
	_impact_played_for_session = false
	_last_vs_key = ""
	visible = true
	_reset_rule_timeline()
	_spawn_ui_burst(KTTheme.COL_CRIMSON, 24)
	if session["step"] == "duel" and _killzone != null and _killzone.get_dice_3d() != null:
		_killzone.get_dice_3d().sync_melee_dice(session, true, false)
	_rebuild_ui()
	_schedule_ai_melee_if_needed()


func _emit_ranged_impact_once() -> void:
	if _impact_played_for_session or session.get("step") != "resolved":
		return
	_impact_played_for_session = true
	engine.ci_after_combat(session)
	var def := engine.get_op(str(session.get("defender_uid", "")))
	var ret: Dictionary = session.get("retained_atk", {"crits": 0})
	var dmg := int(session.get("total_damage_dealt", 0))
	_spawn_ui_burst(KTTheme.COL_CRIMSON if dmg > 0 else KTTheme.COL_EMERALD, 36 if dmg > 0 else 22)
	combat_vfx_triggered.emit({
		"kind": "ranged_impact",
		"attacker_uid": str(session.get("attacker_uid", "")),
		"defender_uid": str(session.get("defender_uid", "")),
		"weapon": session.get("weapon", {}),
		"dmg": dmg,
		"crits": int(ret.get("crits", 0)),
		"killed": bool(def.get("incapacitated", false)),
		"poisoned": bool(def.get("poisoned", false)),
	})


func _execute_and_emit_melee_step(choice: String, prefer_normal: bool = false, shield_double := true, second_prefer_normal := -1) -> void:
	var is_att_turn: bool = str(session.get("turn", "attacker")) == "attacker"
	var actor_uid: String = str(session["attacker_uid"] if is_att_turn else session["defender_uid"])
	var target_uid: String = str(session["defender_uid"] if is_att_turn else session["attacker_uid"])
	var my_pool: Dictionary = session["att"] if is_att_turn else session["def"]
	var weapon_d: Dictionary = my_pool.get("weapon", {})

	var tgt_before := engine.get_op(target_uid)
	var hp_before: int = int(tgt_before.get("wounds_cur", 0))

	var result := KTCombat.execute_melee_step(session, choice, engine.state, engine.rng, prefer_normal, shield_double, second_prefer_normal)
	if not result["ok"] or result.get("deferred", false):
		return
	var actor := engine.get_op(actor_uid)
	var label: String = {"strike_norm": "普通出击", "strike_crit": "暴击出击", "parry_norm": "普通格挡",
		"parry_crit": "暴击格挡", "skip_ability": "跳过能力"}.get(choice, choice)
	var damage := maxi(0, hp_before - int(engine.get_op(target_uid).get("wounds_cur", 0)))
	combat_operation.emit(actor["side"], "近战操作", "%s · %s → %s" % [actor["name"], label,
		tgt_before.get("name", target_uid)], ["目标损失 %d 耐伤" % damage] if damage > 0 else [])
	if choice == "skip_ability":
		return
	if session.get("step") != "ci_decision":
		engine.recalculate_objectives_and_kills()

	var tgt_after := engine.get_op(target_uid)
	var hp_after: int = int(tgt_after.get("wounds_cur", 0))
	var dmg_dealt: int = maxi(0, hp_before - hp_after)
	var killed: bool = bool(tgt_after.get("incapacitated", false))

	if _killzone != null and _killzone.get_dice_3d() != null and not tgt_after.is_empty():
		var w_tgt := _killzone.inches_to_world(tgt_after["pos"], _killzone.elevation_at_inches(tgt_after["pos"]))
		_killzone.get_dice_3d().play_melee_step_clash(is_att_turn, choice, w_tgt, session)

	var burst_c := KTTheme.COL_IMPERIAL if choice.begins_with("parry") else (KTTheme.COL_GOLD_BRIGHT if choice.ends_with("crit") else KTTheme.COL_CRIMSON)
	_spawn_ui_burst(burst_c, 32 if choice.begins_with("strike") else 22)

	combat_vfx_triggered.emit({
		"kind": "melee_step",
		"actor_uid": actor_uid,
		"target_uid": target_uid,
		"action": choice,
		"weapon": weapon_d,
		"dmg": dmg_dealt,
		"killed": killed,
	})


func _is_side_ai(side_id: String) -> bool:
	return engine.is_ai_side(side_id)


func _schedule_ai_melee_if_needed() -> void:
	if not visible or is_viewing_map() or _modal_mode != "melee" or session.get("step") == "resolved":
		return
	var step: String = session["step"]
	var attacker_turn: bool = step in ["melee_attack_pending", "melee_pre_exchange"] or (step == "melee_reroll" and session["reroll_turn"] == "att") or (step == "duel" and session["turn"] == "attacker")
	var active_side := str(session["attacker_side"] if attacker_turn else session["defender_side"])
	if _is_side_ai(active_side):
		_ai_timer.start(0.58)


func _schedule_ai_shooting_next_if_needed() -> void:
	if not visible or is_viewing_map() or _modal_mode != "shooting" or str(session.get("step", "")) != "resolved":
		return
	if engine.ci_offer().get("kind") == "embers":
		return
	var pend: Array = session.get("pending_targets", [])
	if pend.is_empty():
		return
	if _is_side_ai(str(session.get("attacker_side", ""))):
		_ai_timer.start(0.65)


func _advance_to_pending_target(target_idx: int) -> void:
	var auto_ai: bool = _is_side_ai(str(session.get("attacker_side", "")))
	var guard := 0
	var advanced := false
	while guard < 12:
		guard += 1
		var use_i: int = target_idx if guard == 1 else 0
		if KTCombat.advance_next_shooting_target(session, use_i, engine.state, engine.rng):
			advanced = true
			break
		if (session.get("pending_targets", []) as Array).is_empty():
			break
	if not advanced:
		engine.recalculate_objectives_and_kills()
		_rebuild_ui()
		return

	_sheet.reset_roll_trays()
	_selected_pool = ""
	_selected_die_idx = -1
	_impact_played_for_session = false
	_last_vs_key = ""
	play_dice_sfx()
	_reset_rule_timeline()
	if _killzone != null:
		var att_u: String = str(session.get("attacker_uid", ""))
		var def_u: String = str(session.get("defender_uid", ""))
		var w_d: Dictionary = session.get("weapon", {})
		_killzone.frame_combat_duel(att_u, def_u, false)
		_killzone.play_ranged_salvo_vfx(att_u, def_u, w_d)

	var anim_pool: String = "atk_dice"
	if auto_ai:
		_roll_ai_attack()
		anim_pool = "both" if session["step"] == "resolved" else "atk_dice"
	if _killzone != null and _killzone.get_dice_3d() != null:
		_killzone.get_dice_3d().sync_shooting_dice(session, _selected_pool, _selected_die_idx, anim_pool, -1, false)
	_rebuild_ui()
	_schedule_ai_shooting_next_if_needed()


func _on_ai_combat_step() -> void:
	if is_viewing_map() or not engine.kasrkin_medic_offer().is_empty() or not engine.state.get("hoa_scheme_offer", {}).is_empty():
		return
	if visible and _modal_mode == "initiative":
		_on_ai_initiative_step()
		return
	if not engine.hoa_offer().is_empty():
		return
	if visible and _modal_mode == "shooting" and str(session.get("step", "")) == "resolved":
		if engine.ci_offer().get("kind") == "embers":
			return
		if not (session.get("pending_targets", []) as Array).is_empty() and _is_side_ai(str(session.get("attacker_side", ""))):
			_advance_to_pending_target(0)
		return
	if not visible or _modal_mode != "melee":
		return
	if session["step"] in ["melee_attack_pending", "melee_defence_pending"]:
		_roll_sheet_pool()
		return
	if session["step"] == "melee_reroll":
		var pool: String = session["reroll_turn"]
		var options := KTCombat.reroll_options(session, pool, engine.state)
		for mode in ["relentless", "ceaseless", "balanced"]:
			if mode not in options:
				continue
			var indices := KTCombat.best_free_reroll(KTCombat.combat_dice(session, pool), session[pool]["effective_hit"], mode)
			if not indices.is_empty():
				_selected_dice = indices
				_reroll_sheet_dice(pool, mode)
				return
		if KTCombat.auto_ci_reroll(session, pool, engine.state, engine.rng) or DeathwatchCombat.try_paid_reroll(engine, session, pool):
			_clear_sheet_selection()
			_rolling_pool = pool
			play_dice_sfx()
			_rebuild_ui()
			_schedule_ai_melee_if_needed()
			return
		_pass_sheet_reroll(pool)
		return
	if session["step"] == "melee_pre_exchange":
		_finish_melee_pre_exchange(DeathwatchCombat.use_digital_weapons(engine, session))
		return
	if session["step"] != "duel":
		return
	var choice := KTCombat.choose_ai_melee_action(session, engine.state)
	_execute_and_emit_melee_step(choice)
	_rebuild_ui()
	_schedule_ai_melee_if_needed()


# ==============================================================================
# TOP HEADER & BOTTOM COMMAND CONSOLE REBUILDERS
# ==============================================================================

func _rebuild_ui() -> void:
	for c in _mini_dice_hb.get_children():
		_mini_dice_hb.remove_child(c)
		c.queue_free()
	for c in _action_bar.get_children():
		_action_bar.remove_child(c)
		c.queue_free()
	var use_sheet := _modal_mode != "initiative"
	_sheet.visible = use_sheet and not is_viewing_map()
	_top_vs_panel.visible = not use_sheet
	_cmd_panel.visible = not use_sheet
	var target: VBoxContainer = _sheet.footer if use_sheet else _command_rows
	if _action_bar.get_parent() != target:
		_timeline_panel.reparent(target, false)
		_action_bar.reparent(target, false)
	_timeline_panel.visible = use_sheet

	if _modal_mode == "initiative":
		_build_initiative_ui()
		return

	var att := engine.get_op(str(session["attacker_uid"]))
	var def := engine.get_op(str(session["defender_uid"]))
	var flay: Array = session.get("hoa_flay_uids", [])
	var handled: Array = session.get("hoa_flay_offered", [])
	var pending_flay := flay.filter(func(uid): return uid not in handled)
	if not pending_flay.is_empty():
		engine.hoa_flay_rewards(pending_flay)
		session["hoa_flay_offered"] = flay.duplicate()
	_render_combat_sheet(att, def)
	if not engine.kasrkin_medic_offer().is_empty():
		_build_kasrkin_rescue()
		return
	var scheme: Dictionary = engine.state.get("hoa_scheme_offer", {})
	if not scheme.is_empty():
		var label := Label.new()
		label.text = "%s 方 · 可发动“邪恶计划”（%d CP）" % [scheme["side"], engine.hoa_ploy_cost(scheme["side"], "hoa_venomous_scheme")]
		_action_bar.add_child(label)
		for accept: bool in [true, false]:
			_add_melee_ability_button("发动邪恶计划" if accept else "跳过邪恶计划", func():
				engine.resolve_hoa_scheme(accept)
				_rebuild_ui()
				_schedule_ai_melee_if_needed()
				_schedule_ai_shooting_next_if_needed())
		return
	var offer := engine.hoa_offer()
	if not offer.is_empty():
		_build_hoa_pain_choice(offer)
		return
	if session.get("step") == "ci_decision":
		_build_ci_decision(session["ci_offer"])
		_rolling_pool = ""
		_sync_rule_timeline()
		return
	var ci_offer := engine.ci_offer()
	if _modal_mode == "shooting" and ci_offer.get("kind") == "embers" and not _is_side_ai(ci_offer["side"]):
		_phase_lbl.text = "圣勉烬火 · 选择获得圣勉的友方特工"
		for candidate: Dictionary in KTEngine.CelestianActions.choices(engine, ci_offer):
			_add_melee_ability_button(candidate["name"], _resolve_embers_choice.bind(candidate["uid"], ""))
		_add_melee_ability_button("跳过", _resolve_embers_choice.bind("", "skip"))
		_sync_rule_timeline()
		return

	if _modal_mode == "shooting":
		_build_shooting_ui(def)
	else:
		_build_melee_ui(att, def)
	var pool: String = "atk_dice" if _modal_mode == "shooting" else session.get("reroll_turn", "att")
	var relic_side: String = session["defender_side"] if pool == "def" else session["attacker_side"]
	if not _is_side_ai(relic_side):
		for id in KTCombat.legion_dice_choices(session, pool, engine.state):
			var label := "憎恶封印 · 2 失败换 1 普通" if id == "ld_seal" else "帝皇之怒 · %d CP" % engine.hoa_ploy_cost(relic_side,id)
			_add_melee_ability_button(label,func():
				KTCombat.legion_dice_use(session,pool,engine.state,id)
				_clear_sheet_selection()
				_rebuild_ui())
	if not _is_side_ai(relic_side) and KTCombat.can_use_kas_relic(session, pool, engine.state):
		_add_melee_ability_button("使用卡迪亚圣物", func():
			if KTCombat.apply_kas_relic(session, pool, engine.state):
				_clear_sheet_selection()
				_rebuild_ui())
	var darkness_pool: Dictionary = session if _modal_mode == "shooting" else session["att"]
	var allow_darkness: bool = session["step"] == "attack_reroll" or (session["step"] == "melee_reroll" and pool == "att")
	if allow_darkness and darkness_pool.get("hoa_darkness", false) and not darkness_pool.get("obscured", false) and not _is_side_ai(session["attacker_side"]):
		var darkness := CheckButton.new()
		darkness.name = "HoaDarkness"
		darkness.text = "死亡从暗中袭来 · 升格 1 普通成功"
		darkness.button_pressed = darkness_pool.get("hoa_darkness_selected", false)
		darkness.toggled.connect(func(enabled: bool):
			darkness_pool["hoa_darkness_selected"] = enabled
			_rebuild_ui())
		_action_bar.add_child(darkness)

	_rolling_pool = ""
	_sync_rule_timeline()


func _build_ci_decision(offer: Dictionary) -> void:
	var op := engine.get_op(offer["uid"])
	var data: Dictionary = offer["data"]
	match offer["kind"]:
		"ld_halo":
			_phase_lbl.text = "军士即将受到 %d 点普通伤害" % data["dmg"]
			_add_melee_ability_button("钢铁光环 · 无视此骰", _resolve_ci_choice.bind("use"))
		"ci_relic":
			_phase_lbl.text = "%s 即将受到 %d 点伤害" % [op["name"], data["dmg"]]
			var rolls := 2 if op.get("ci_inspired", false) else 1
			_add_melee_ability_button("使用圣徒遗物 · 掷 %dD6" % rolls, _resolve_ci_choice.bind("use"))
		"ci_martyrs_glory":
			_phase_lbl.text = "%s · 可发动殉道荣光" % op["name"]
			var pool: Dictionary = session["def" if data["attacking"] else "att"]
			var cost := KTCombat._ci_ploy_cost(session, engine.state, op, "ci_martyrs_glory")
			if int(pool["crits"]) > 0:
				_add_melee_ability_button("关键出击 · %d CP" % cost, _resolve_ci_choice.bind("strike_crit"))
			if int(pool["normals"]) > 0:
				_add_melee_ability_button("普通出击 · %d CP" % cost, _resolve_ci_choice.bind("strike_norm"))
		"ci_faith_and_fury":
			_phase_lbl.text = "%s · 可发动信仰与怒火" % op["name"]
			var cost := KTCombat._ci_ploy_cost(session, engine.state, op, "ci_faith_and_fury")
			_add_melee_ability_button("发动信仰与怒火 · %d CP" % cost, _resolve_ci_choice.bind("use"))
		"ci_faith_target":
			_phase_lbl.text = "信仰与怒火 · 选择下一名受伤害的敌方特工"
			for uid: String in data["targets"]:
				_add_melee_ability_button(str(engine.get_op(uid)["name"]) + " · D3 伤害", _resolve_ci_choice.bind(uid))
			return
	_add_melee_ability_button("跳过", _resolve_ci_choice.bind("skip"))


func _resolve_ci_choice(choice: String) -> void:
	if not KTCombat.resolve_ci_decision(session, choice, engine.state, engine.rng):
		return
	if session.get("step") != "ci_decision":
		engine.recalculate_objectives_and_kills()
		if _modal_mode == "shooting":
			_emit_ranged_impact_once()
	_rebuild_ui()
	_schedule_ai_melee_if_needed()
	_schedule_ai_shooting_next_if_needed()


func _resolve_embers_choice(uid: String, choice: String) -> void:
	if engine.ci_resolve_offer(uid, choice):
		_rebuild_ui()
		_schedule_ai_shooting_next_if_needed()


func _build_hoa_pain_choice(offer: Dictionary) -> void:
	var caption := Label.new()
	caption.text = "%s 方 · %s" % [offer["side"], "剥皮" if offer["kind"] == "flay" else "残暴竞争"]
	_action_bar.add_child(caption)
	var choices := OptionButton.new()
	var ids: Array[String] = []
	for uid in offer["choices"]:
		var op := engine.get_op(uid)
		if not op.is_empty() and not op["incapacitated"]:
			choices.add_item("%s · %s" % [op["name"], uid])
			ids.append(uid)
	if not ids.is_empty():
		_action_bar.add_child(choices)
		choices.select(0)
		_add_melee_ability_button("确认分配痛苦", func(): _resolve_hoa_pain_choice(ids[choices.selected]))
	else:
		choices.free()
	_add_melee_ability_button("跳过痛苦分配", func(): _resolve_hoa_pain_choice(""))


func _resolve_hoa_pain_choice(uid: String) -> void:
	engine.resolve_hoa_offer(uid, false)
	_rebuild_ui()
	_schedule_ai_melee_if_needed()
	_schedule_ai_shooting_next_if_needed()


func _build_kasrkin_rescue() -> void:
	var offer := engine.kasrkin_medic_offer()
	var target := engine.get_op(offer["target_uid"])
	var label := Label.new()
	label.text = "%s 方 · 医务兵可救下 %s" % [offer["side"], target["name"]]
	_action_bar.add_child(label)
	for accept: bool in [true, false]:
		_add_melee_ability_button("接受救援" if accept else "放弃救援", func():
			engine.resolve_kasrkin_medic(accept)
			if target["incapacitated"] and _modal_mode == "melee" and target["uid"] in [session["attacker_uid"], session["defender_uid"]]:
				session["step"] = "resolved"
			_rebuild_ui()
			_schedule_ai_melee_if_needed()
			_schedule_ai_shooting_next_if_needed())


func _render_combat_sheet(att: Dictionary, def: Dictionary) -> void:
	var shooting := _modal_mode == "shooting"
	var step: String = session["step"]
	var title := "射击" if shooting else "近战"
	var estimate: String
	if shooting:
		if int(session.get("multi_total", 1)) > 1:
			title += "  ·  目标 %d / %d" % [session["multi_index"], session["multi_total"]]
		var forecast := KTCombat.shooting_forecast(session, engine.state)
		if not forecast.is_empty():
			estimate = "预计伤害 %.1f  ·  击杀概率 %.1f%%  ｜  按当前攻骰与掩护，未计后续重投或计谋" % [forecast["damage"], 100.0 * float(forecast["kill"])]
		elif step == "attack_pending":
			estimate = "掷出攻击骰后显示伤害和击杀概率"
		elif step == "resolved":
			estimate = "实际伤害 %d  ·  %s剩余 %d / %d W" % [session["total_damage_dealt"], def["name"], def["wounds_cur"], def["wounds_max"]]
		else:
			estimate = "%s  ·  剩余 %d / %d W" % [def["name"], def["wounds_cur"], def["wounds_max"]]
	else:
		estimate = "%s  %d / %d W       ｜       %s  %d / %d W" % [att["name"], att["wounds_cur"], att["wounds_max"], def["name"], def["wounds_cur"], def["wounds_max"]]
	_sheet.render(title, _combat_pane(true, att, shooting), _combat_pane(false, def, shooting), estimate)


func _combat_pane(attack: bool, op: Dictionary, shooting: bool) -> Dictionary:
	var step: String = session["step"]
	var pool: String = ("atk_dice" if attack else "def_dice") if shooting else ("att" if attack else "def")
	var actor_ai := _is_side_ai(str(op["side"]))
	var dice := KTCombat.combat_dice(session, pool)
	var tags: Array = []
	var weapon_session: Dictionary = {}
	var status := ""
	var roll := false
	var count := 0
	var hit := 0
	var crit := 6
	var active := false
	if shooting:
		active = step == ("attack_reroll" if attack else "defence_roll")
		roll = step == ("attack_pending" if attack else "defence_pending")
		hit = int(session["effective_hit"] if attack else session["def_save"])
		crit = int(session["lethal_thresh"] if attack else session["def_crit_save"])
		if attack:
			weapon_session = session
			count = int(session.get("attack_dice_count", dice.size()))
			tags = _combat_tags(session["weapon"], session["rules"], session.get("mod_tags", []))
			if int(session["auto_attack_normals"]) > 0:
				tags.append("自动保留 %d 普通命中" % int(session["auto_attack_normals"]))
			if step in ["defence_pending", "defence_roll", "resolved"]:
				status = "已保留 %d 暴击 · %d 普通命中" % [session["retained_atk"]["crits"], session["retained_atk"]["normals"]]
		else:
			count = maxi(0, int(session["def_total"]) - int(session["auto_def_crits"]) - int(session["auto_def_normals"]))
			tags.append_array(session.get("def_mod_tags", []))
			var piercing := int(session["rules"].get("piercing", 0))
			var critical_piercing := int(session["rules"].get("piercing_crits", 0))
			if piercing > 0:
				tags.append("穿刺 %d" % piercing)
			if critical_piercing > piercing:
				tags.append("关键穿刺 %d" % critical_piercing)
			var side: Dictionary = engine.state["sides"][op["side"]]
			if side["active_ploys"].has("不屈不挠"):
				tags.append("不屈不挠")
			if op["team_id"] == "CHAOS-PM":
				tags.append("恶心韧性" if op.get("auto_resilient_active", false) else "恼人韧性")
			if session.get("transhuman_used", false):
				tags.append("超人体格")
			if session.get("long_vigil", false):
				tags.append("漫长警戒")
			if session["cover_mode"] != "none":
				tags.append("掩护")
			if int(session["auto_def_crits"]) + int(session["auto_def_normals"]) > 0:
				tags.append("自动保留 %d 暴击 · %d 普通豁免" % [session["auto_def_crits"], session["auto_def_normals"]])
			if crit < 6:
				tags.append("%d+ 暴击豁免" % crit)
			if step in ["attack_pending", "attack_reroll"]:
				status = "等待进攻方锁定骰池"
	else:
		var fighter: Dictionary = session[pool]
		weapon_session = fighter
		count = int(fighter["weapon"]["attacks"])
		hit = int(fighter["effective_hit"])
		crit = int(fighter["lethal_thresh"])
		roll = step == ("melee_attack_pending" if attack else "melee_defence_pending")
		active = step == "melee_reroll" and session["reroll_turn"] == pool
		tags = _combat_tags(fighter["weapon"], fighter["rules"], fighter["tags"])
		if step in ["melee_pre_exchange", "duel", "resolved"]:
			dice = KTCombat.remaining_melee_dice(fighter) if step != "resolved" else []
			status = "对决结束" if step == "resolved" else "剩余 %d 暴击 · %d 普通成功" % [fighter["crits"], fighter["normals"]]
			if attack and step == "melee_pre_exchange":
				status = "重投结束 · 可使用指间武器"
		elif not attack and step == "melee_attack_pending":
			status = "等待进攻方掷骰"
		elif step == "melee_reroll" and not active:
			status = "等待对方重投或跳过"
	if roll or active:
		if actor_ai:
			status = "正在掷骰" if roll else "正在重投"
		elif roll:
			status = "按住左键摇晃骰子，松开投掷" if count > 0 else "无骰子需要投掷"
		else:
			status = "当前重投方"
	var options := KTCombat.reroll_options(session, pool, engine.state)
	var xenos_mode := KTCombat.xenos_reroll_mode(session, pool, engine.state)
	if not xenos_mode.is_empty() and engine.can_use_dw_combat_ploy(op["side"], "dw_xenos"):
		options.append(xenos_mode)
	if (not engine.kasrkin_medic_offer().is_empty() or not engine.state.get("hoa_scheme_offer", {}).is_empty()
			or not engine.hoa_offer().is_empty()):
		active = false
		roll = false
		options.clear()
	var dice_theme := "imperial" if op["side"] == "A" else "nurgle"
	if shooting and attack:
		dice_theme = "attack"
	var weapon_name := "防御  ·  豁免 %d+" % hit
	var weapon_stats := ""
	var weapon_rules := ""
	if not weapon_session.is_empty():
		var weapon: Dictionary = weapon_session["weapon"]
		weapon_name = weapon["name"]
		weapon_stats = "攻击骰 %d　命中 %d+　普通伤害 %d　关键伤害 %d" % [
			weapon["attacks"], hit, weapon_session["normal_dmg"], weapon_session["crit_dmg"]]
		weapon_rules = "  /  ".join(weapon.get("keywords", []))
	return {"pool": pool, "dice": dice, "hit": hit, "crit": crit, "name": ("进攻方  ·  " if attack else "防守方  ·  ") + op["name"],
		"cp": int(engine.state["sides"][op["side"]]["cp"]), "dice_theme": dice_theme,
		"weapon": weapon_name, "weapon_stats": weapon_stats, "weapon_rules": weapon_rules,
		"status": status, "count": count, "roll": roll and not actor_ai,
		"selectable": active and not actor_ai, "selected": _selected_dice if _selected_pool == pool else [],
		"options": options, "pass": not shooting,
		"animate": _rolling_pool == pool, "tags": tags}


func _combat_tags(weapon: Dictionary, rules: Dictionary, modifiers: Array) -> Array:
	var tags: Array = weapon.get("keywords", []).filter(func(keyword: String):
		return not (keyword.begins_with("范围") or keyword.begins_with("过热") or keyword.begins_with("穿刺") or keyword.begins_with("关键穿刺"))
	)
	var labels := {"balanced": "平衡", "ceaseless": "无休", "relentless": "毫不留情", "saturate": "集中",
		"seek": "破遮", "seek_light": "破轻遮", "brutal": "残暴", "shock": "震荡", "stun": "晕眩", "shield": "护盾"}
	for key: String in labels:
		if rules.get(key, false) and not labels[key] in tags:
			tags.append(labels[key])
	for tag in modifiers:
		if tag not in tags:
			tags.append(tag)
	return tags


func _select_sheet_dice(pool: String, indices: Array) -> void:
	if _selected_pool == pool and indices.size() == 1 and Input.is_key_pressed(KEY_CTRL):
		if _selected_dice.has(indices[0]):
			_selected_dice.erase(indices[0])
		else:
			_selected_dice.append(indices[0])
		_selected_die_idx = int(_selected_dice[0]) if not _selected_dice.is_empty() else -1
	elif _selected_pool == pool and _selected_dice == indices:
		_clear_sheet_selection()
	else:
		_selected_pool = pool
		_selected_dice = indices.duplicate()
		_selected_die_idx = int(indices[0]) if not indices.is_empty() else -1
	_rebuild_ui()


func _clear_sheet_selection() -> void:
	_selected_pool = ""
	_selected_die_idx = -1
	_selected_dice = []


func _roll_sheet_pool() -> void:
	if session.is_empty() or is_viewing_map():
		return
	var step: String = session["step"]
	if _modal_mode == "shooting":
		if not KTCombat.roll_shooting_pool(session, engine.rng):
			return
		_rolling_pool = "atk_dice" if step == "attack_pending" else "def_dice"
		if _killzone != null and _killzone.get_dice_3d() != null:
			_killzone.get_dice_3d().sync_shooting_dice(session, "", -1, _rolling_pool, -1, false)
	else:
		if not KTCombat.roll_melee_pool(session, engine.state, engine.rng):
			return
		_rolling_pool = "att" if step == "melee_attack_pending" else "def"
	_record_pool_operation("掷骰", _rolling_pool, ["骰面 %s" % str(_report_faces(_rolling_pool))])
	_clear_sheet_selection()
	play_dice_sfx()
	_rebuild_ui()
	_schedule_ai_melee_if_needed()


func _reroll_sheet_dice(pool: String, mode: String) -> void:
	var before := _report_faces(pool)
	var side := _report_pool_side(pool)
	var cp: int = engine.state["sides"][side]["cp"]
	var result := engine.use_deathwatch_xenos(session, pool, _selected_dice, mode) if mode.begins_with("xenos") else KTCombat.reroll_combat_dice(session, pool, _selected_dice, mode, engine.state, engine.rng)
	if not result["ok"]:
		return
	_record_pool_operation("重投 · %s" % KTCombat.REROLL_NAMES.get(mode, mode), pool,
		["骰面 %s → %s · CP %d → %d" % [str(before), str(_report_faces(pool)), cp, engine.state["sides"][side]["cp"]]])
	_clear_sheet_selection()
	_rolling_pool = pool
	play_dice_sfx()
	if _modal_mode == "shooting" and _killzone != null and _killzone.get_dice_3d() != null:
		_killzone.get_dice_3d().sync_shooting_dice(session, "", -1, pool, -1, false)
	_rebuild_ui()
	_schedule_ai_melee_if_needed()


func _pass_sheet_reroll(pool: String) -> void:
	if not KTCombat.pass_melee_reroll(session, pool, engine.state):
		return
	_record_pool_operation("跳过重投", pool)
	_clear_sheet_selection()
	if session["step"] in ["melee_pre_exchange", "duel"] and _killzone != null and _killzone.get_dice_3d() != null:
		_killzone.get_dice_3d().sync_melee_dice(session, true, false)
	_rebuild_ui()
	_schedule_ai_melee_if_needed()


func _roll_ai_attack() -> void:
	if engine.get_op(session["attacker_uid"]).get("team_id") == "IMP-CI":
		KTCombat.roll_shooting_pool(session, engine.rng)
		for mode: String in ["relentless", "ceaseless", "balanced", "ammo"]:
			if mode in KTCombat.reroll_options(session, "atk_dice", engine.state):
				var indices := KTCombat.best_free_reroll(session["atk_dice"], session["effective_hit"], mode)
				if not indices.is_empty():
					KTCombat.reroll_combat_dice(session, "atk_dice", indices, mode, engine.state, engine.rng)
		while KTCombat.auto_ci_reroll(session, "atk_dice", engine.state, engine.rng):
			pass
		KTCombat.lock_in_shooting_attacks(session, engine.state, engine.rng, true)
	else:
		DeathwatchCombat.roll_attack(engine, session)
	if _is_side_ai(session["defender_side"]):
		_finish_ai_defence()


func _lock_shooting() -> void:
	if session["step"] != "attack_reroll":
		return
	_record_pool_operation("确认攻击骰", "atk_dice", ["骰面 %s" % str(_report_faces("atk_dice"))])
	_clear_sheet_selection()
	KTCombat.lock_in_shooting_attacks(session, engine.state, engine.rng, true)
	if _is_side_ai(session["defender_side"]):
		_finish_ai_defence()
	_rebuild_ui()
	_schedule_ai_shooting_next_if_needed()


func _report_pool_side(pool: String) -> String:
	return str(session["attacker_side"] if pool in ["att", "atk_dice"] else session["defender_side"])


func _report_faces(pool: String) -> Array:
	return KTCombat.combat_dice(session, pool).map(func(die): return die["val"])


func _record_pool_operation(title: String, pool: String, details := []) -> void:
	var attacking := pool in ["att", "atk_dice"]
	var op := engine.get_op(session["attacker_uid"] if attacking else session["defender_uid"])
	combat_operation.emit(_report_pool_side(pool), title,
		"%s · %s骰" % [op.get("name", ""), "攻击" if attacking or _modal_mode == "melee" else "防御"], details)


func _finish_ai_defence() -> void:
	if engine.get_op(session["defender_uid"]).get("team_id") == "IMP-CI":
		KTCombat.auto_choose_cover_option(session, engine.rng)
		KTCombat.roll_shooting_pool(session, engine.rng)
		while KTCombat.auto_ci_reroll(session, "def_dice", engine.state, engine.rng):
			pass
		KTCombat.finalize_shooting_resolution(session, engine.state, engine.rng)
	else:
		DeathwatchCombat.finish_defence(engine, session)
	if session.get("step") != "ci_decision":
		engine.recalculate_objectives_and_kills()
	_emit_ranged_impact_once()


# ------------------------------------------------------------------------------
# RULE TIMELINE
# ------------------------------------------------------------------------------

const _EVENT_KIND_COL := {
	"upgrade": Color(1.0, 0.84, 0.30), "convert": Color(0.42, 0.86, 1.0), "reroll": Color(0.30, 0.88, 0.60),
	"block": Color(0.56, 0.72, 1.0), "damage": Color(1.0, 0.40, 0.34), "status": Color(0.80, 0.52, 1.0), "info": Color(0.64, 0.68, 0.74),
}


func _reset_rule_timeline() -> void:
	_timeline_shown = 0
	_timeline_timer = 0.0
	_timeline_playing = false
	for c in _timeline_vb.get_children():
		if c != _ticker_lbl:
			_timeline_vb.remove_child(c)
			c.queue_free()
	_ticker_lbl.visible = true
	_ticker_lbl.text = "战斗日志"


## Called from _rebuild_ui. Reveals rule_events[_timeline_shown:] one beat at a time; while the
## timeline is still playing the primary CTA buttons are disabled so the player sees every rule land.
func _sync_rule_timeline() -> void:
	var events: Array = session.get("rule_events", [])
	if events.size() < _timeline_shown:
		_reset_rule_timeline()
	if events.size() > _timeline_shown and not _timeline_playing:
		_timeline_playing = true
		_timeline_timer = 0.0
	if _timeline_playing and KTSettings.rule_step_pause() <= 0.0:
		_advance_rule_timeline(0.0)
	_set_cta_enabled(not _timeline_playing)


func _advance_rule_timeline(delta: float) -> void:
	if not _timeline_playing:
		return
	var events: Array = session.get("rule_events", [])
	var pause := KTSettings.rule_step_pause()
	_timeline_timer -= delta
	while _timeline_shown < events.size() and (_timeline_timer <= 0.0 or pause <= 0.0):
		_append_timeline_row(events[_timeline_shown])
		_timeline_shown += 1
		_timeline_timer = pause
	if _timeline_shown >= events.size():
		_timeline_playing = false
		_set_cta_enabled(true)


func _append_timeline_row(ev: Dictionary) -> void:
	_ticker_lbl.visible = false
	var rule := str(ev.get("rule", ""))
	var kind := str(ev.get("kind", "info"))
	var col: Color = _EVENT_KIND_COL.get(kind, KTTheme.COL_MUTED)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_timeline_vb.add_child(row)

	var dot := Label.new()
	dot.text = "▸"
	dot.add_theme_font_size_override("font_size", 16)
	dot.add_theme_color_override("font_color", col)
	row.add_child(dot)

	var text := str(ev.get("text", ""))
	var rule_label := CombatSheet.format_rule_label(rule)
	if not rule.is_empty() and KTGlossary.has(rule):
		var chip := KTRuleChip.new()
		chip.setup(rule, col, 15)
		chip._lbl.text = rule_label
		row.add_child(chip)
		# strip the rule name / 【】 from the message to avoid saying it twice
		text = text.replace("【%s】" % rule, "").replace(rule + "：", "").replace(rule + ":", "").replace(rule, "").strip_edges()
		text = text.trim_prefix("词条触发：").trim_prefix("生效：").trim_prefix("触发！").strip_edges()
	elif rule_label != rule:
		text = rule_label + "  " + text.replace(rule, "").strip_edges()

	var lbl := Label.new()
	lbl.text = text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 16)
	lbl.add_theme_color_override("font_color", KTTheme.COL_TEXT if kind != "info" else KTTheme.COL_MUTED)
	row.add_child(lbl)

	# Fade/slide in (instant when rule_step_pause == 0 so rows are immediately readable)
	if KTSettings.rule_step_pause() <= 0.0:
		row.modulate.a = 1.0
	else:
		row.modulate.a = 0.0
		var tw := row.create_tween()
		tw.tween_property(row, "modulate:a", 1.0, 0.18)

	# Dice feedback: flash the pool the rule touched, with a badge
	if _killzone != null and _killzone.get_dice_3d() != null:
		var d3 := _killzone.get_dice_3d()
		var pool := str(ev.get("pool", ""))
		var dice: Array = ev.get("dice", [])
		if pool.is_empty():
			pool = _guess_pool_for_event(ev)
		if not pool.is_empty():
			var badge := rule_label if not rule.is_empty() else kind
			if dice.is_empty():
				d3.flash_rule_on_dice(pool, -1, badge, col, 1.4)
			else:
				for di in dice:
					d3.flash_rule_on_dice(pool, int(di), badge, col, 1.6)
		if kind in ["upgrade", "convert"]:
			KTSfx.play("crit_chime", -8.0, 0.05)
		elif kind == "block":
			KTSfx.play("parry", -10.0, 0.08)
		elif kind == "reroll":
			KTSfx.play("dice_clack", -7.0, 0.1)


## Rule events from the engine don't yet carry dice indices for everything; map rule -> pool by name.
func _guess_pool_for_event(ev: Dictionary) -> String:
	var rule := str(ev.get("rule", ""))
	if _modal_mode == "melee":
		return ""
	match rule:
		"严重", "撕裂", "重击", "纯洁印章", "重型遮挡", "毁灭", "平衡", "弹药储备", "指挥重掷", "无休":
			return "atk_dice"
		"不屈不挠", "超人体格", "穿刺", "恼人韧性", "恶心韧性", "钢铁光环":
			return "def_dice"
	return ""


func _set_cta_enabled(enabled: bool) -> void:
	for c in _action_bar.get_children():
		if c is Button:
			var b := c as Button
			if b.has_meta("locked_by_timeline"):
				if enabled:
					b.disabled = bool(b.get_meta("was_disabled", false))
					b.remove_meta("locked_by_timeline")
			elif not enabled:
				b.set_meta("was_disabled", b.disabled)
				b.set_meta("locked_by_timeline", true)
				b.disabled = true


func _init_card_name(c: int) -> String:
	return "重投" if c == KTEngine.INIT_CARD_REROLL else "+%d/-%d" % [c, c]


func _init_hand_text(side_id: String) -> String:
	var names := PackedStringArray()
	for c in engine.state["sides"][side_id].get("init_cards", []):
		names.append(_init_card_name(int(c)))
	return "无" if names.is_empty() else "、".join(names)


func _init_score_text(side_id: String, fallback: int) -> String:
	if not engine.state.has("init"):
		return "%d 点" % fallback
	var m: int = int(engine.state["init"]["mod"][side_id])
	if m == 0:
		return "%d 点" % engine.init_value(side_id)
	return "%d%+d=%d 点" % [int(engine.state["init"]["roll"][side_id]), m, engine.init_value(side_id)]


## Rulebook p.106 step 4: roll-off, then (starting with the loser) players alternate playing an
## initiative card or passing until both pass in succession.
func _build_initiative_ui() -> void:
	var tp: int = int(engine.state.get("tp", 1))
	var pending: bool = engine.init_pending()
	var win: String = str(_init_result.get("winner", "A"))
	if engine.state.has("init"):
		win = engine.init_leader() if pending else str(engine.state["initiative_side"])
		if engine.code_pending():
			win = engine.state["initiative_side"]
	var side_a: Dictionary = engine.state["sides"]["A"]
	var side_b: Dictionary = engine.state["sides"]["B"]
	var win_name: String = str(engine.state["sides"][win]["name"])
	var star: String = "★暂时领先" if pending else "★夺得先手"
	var sa: String = _init_score_text("A", int(_init_result.get("roll_a", 4)))
	var sb: String = _init_score_text("B", int(_init_result.get("roll_b", 3)))

	if engine.init_choosing():
		star = "★拼骰胜方"
	elif engine.code_pending():
		star = "★先手"
	var vs_key: String = "init_%d_%s_%s_%s_%s" % [tp, sa, sb, win, str(pending)]
	vs_key += star
	if _last_vs_key != vs_key:
		_last_vs_key = vs_key
		for c in _top_vs_hb.get_children():
			c.queue_free()

		var crest_a := TextureRect.new()
		crest_a.texture = KTData.team_mark(str(side_a["team_id"]))
		crest_a.custom_minimum_size = Vector2(54, 54)
		crest_a.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		crest_a.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_top_vs_hb.add_child(crest_a)

		var lbl_a := Label.new()
		lbl_a.text = "%s  [%s]%s" % [side_a["name"], sa, (" " + star) if win == "A" else ""]
		lbl_a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl_a.add_theme_font_size_override("font_size", 17)
		lbl_a.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT if win == "A" else KTTheme.COL_IMPERIAL.lightened(0.28))
		_top_vs_hb.add_child(lbl_a)

		var mid_l := Label.new()
		mid_l.text = "⚜️ TP %d 先攻权拼骰 ⚜️" % tp
		mid_l.add_theme_font_size_override("font_size", 18)
		mid_l.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
		_top_vs_hb.add_child(mid_l)

		var lbl_b := Label.new()
		lbl_b.text = "%s[%s]  %s" % [(star + " ") if win == "B" else "", sb, side_b["name"]]
		lbl_b.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		lbl_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl_b.add_theme_font_size_override("font_size", 17)
		lbl_b.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT if win == "B" else KTTheme.COL_NURGLE.lightened(0.28))
		_top_vs_hb.add_child(lbl_b)

		var crest_b := TextureRect.new()
		crest_b.texture = KTData.team_mark(str(side_b["team_id"]))
		crest_b.custom_minimum_size = Vector2(54, 54)
		crest_b.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		crest_b.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_top_vs_hb.add_child(crest_b)

	var hands: String = "先手权卡 — %s：%s ｜ %s：%s" % [side_a["name"], _init_hand_text("A"), side_b["name"], _init_hand_text("B")]
	if pending:
		var t: String = str(engine.state["init"]["turn"])
		var t_name: String = str(engine.state["sides"][t]["name"])
		if engine.init_choosing() or engine.code_pending():
			var codes := engine.code_pending()
			_phase_lbl.text = "序列代码 · 就绪步骤" if codes else "拼骰结束 · 选择行动顺序"
			if codes and engine.mission() == KTEngine.Crit.CLAIM:
				_phase_lbl.text = "申索主张 · 计划步骤"
				var first := ""
				if engine.state["init"]["code_step"] == 1:
					for id in engine.state["sides"][engine.state["initiative_side"]]["claims"]:
						var claim: Dictionary = engine.state["sides"][engine.state["initiative_side"]]["claims"][id]
						if claim["tp"] == tp:
							first = "先手主张 %s · %s  ｜  "%[id,"控制" if claim["control"] else "敌方不争夺"]
				_ticker_lbl.text = first+t_name+" 请选择目标点和主张，排敌指轮末敌方不争夺"
			elif codes and engine.mission() == KTEngine.Crit.REBOOT:
				_phase_lbl.text = "重启 · 秘密选点"
				_ticker_lbl.text = "%s 秘密选择目标点。选同则该点钝化，选异则剩余点钝化。"%t_name
			elif codes:
				var goal := "中央" if engine.state["init"]["code_step"] == 2 else "己方"
				_ticker_lbl.text = "%s 为%s目标点指派代码  ·  本轮 %s\n已收集  A %s  ·  B %s" % [
					t_name,goal,engine.state["codes"],engine.state["sides"]["A"].get("sequence",[]),engine.state["sides"]["B"].get("sequence",[])]
			else:
				_ticker_lbl.text = "%s 赢得拼骰，可选择先手或后手。%s" % [t_name, "拼骰败方获得 ±%d 卡。" % tp if tp < 4 else ""]
			if _is_side_ai(t):
				_ticker_lbl.text += "  对手正在选择…"
				return
			for n: int in (engine.available_codes() if codes else [1,0]):
				var button := Button.new()
				button.focus_mode = Control.FOCUS_NONE
				button.text = str(n) if codes else ("我方先手" if n == 1 else "我方后手")
				button.custom_minimum_size = Vector2(64 if codes else 170,42)
				if codes and engine.mission() == KTEngine.Crit.CLAIM:
					button.text = "%d %s"%[(n-1)%3+1,"控制" if n<=3 else "排敌"]
					button.custom_minimum_size.x = 84
				elif codes and engine.mission() == KTEngine.Crit.REBOOT:
					button.text = "%d 号点"%n
					button.custom_minimum_size.x = 115
				KTTheme.apply_accent_button(button,KTTheme.COL_GOLD_BRIGHT,0.36)
				button.pressed.connect(_choose_order.bind(t,codes,n))
				_action_bar.add_child(button)
			return
		_phase_lbl.text = "第 %d 转折点 · 先手权卡步骤" % tp
		_ticker_lbl.text = "🎴 轮到【%s】：打出一张先手权卡或让过（双方连续让过后结算，平手不重投）\n%s" % [t_name, hands]
		if _is_side_ai(t):
			var wait_l := Label.new()
			wait_l.text = "🤖 【%s】正在考虑先手权卡…" % t_name
			wait_l.add_theme_font_size_override("font_size", 15)
			wait_l.add_theme_color_override("font_color", KTTheme.COL_NURGLE.lightened(0.28))
			_action_bar.add_child(wait_l)
			return
		var cards: Array = (engine.state["sides"][t]["init_cards"] as Array).duplicate()
		cards.sort()
		for c_v in cards:
			var c: int = int(c_v)
			if c == KTEngine.INIT_CARD_REROLL:
				_add_init_card_button("🔁 重投卡", t, c, 1)
			else:
				_add_init_card_button("🎴 +%d" % c, t, c, 1)
				_add_init_card_button("🎴 -%d" % c, t, c, -1)
		var btn_pass := Button.new()
		btn_pass.focus_mode = Control.FOCUS_NONE
		btn_pass.set_meta("space_cta", true)
		btn_pass.text = "⏭ 让过 [Space]"
		btn_pass.custom_minimum_size = Vector2(150, 38)
		KTTheme.apply_accent_button(btn_pass, KTTheme.COL_GOLD_BRIGHT, 0.36)
		KTWidgets.attach_button_juice(btn_pass)
		btn_pass.pressed.connect(func():
			if bool(engine.init_pass(t).get("ok", false)):
				_after_init_step(false)
		)
		_action_bar.add_child(btn_pass)
		return

	_phase_lbl.text = "第 %d 转折点 · 桌面先攻权拼骰" % tp
	var roll_winner: String = engine.state["init"]["winner"]
	_ticker_lbl.text = "A [%s]  ·  B [%s]  ｜  %s 赢得拼骰，%s 先手\n%s" % [sa,sb,engine.state["sides"][roll_winner]["name"],win_name,hands]

	if engine.mission() == KTEngine.Crit.REBOOT and engine.state.has("disabled_point"):
		_ticker_lbl.text = "%s 先手 · %s 钝化"%[win_name,engine.state["disabled_point"]]
	var btn_go := Button.new()
	btn_go.focus_mode = Control.FOCUS_NONE
	btn_go.set_meta("space_cta", true)
	btn_go.text = "✓ 确认桌面结果 · 进入战略阶段 [Space]"
	btn_go.custom_minimum_size = Vector2(320, 38)
	KTTheme.apply_accent_button(btn_go, KTTheme.COL_GOLD_BRIGHT, 0.36)
	KTWidgets.attach_button_juice(btn_go)
	btn_go.pressed.connect(func():
		visible = false
		initiative_finished.emit()
	)
	_action_bar.add_child(btn_go)


func _add_init_card_button(text: String, side_id: String, card: int, sign_i: int) -> void:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.text = text
	b.custom_minimum_size = Vector2(104, 38)
	KTTheme.apply_accent_button(b, KTTheme.COL_IMPERIAL if side_id == "A" else KTTheme.COL_NURGLE, 0.32)
	KTWidgets.attach_button_juice(b)
	b.pressed.connect(func():
		var res: Dictionary = engine.init_play_card(side_id, card, sign_i)
		if bool(res.get("ok", false)):
			_after_init_step(bool(res.get("reroll", false)))
	)
	_action_bar.add_child(b)


func _choose_order(side: String, codes: bool, n: int) -> void:
	if codes:
		engine.assign_code(side,n)
	else:
		engine.choose_initiative(side,n == 1)
	_after_init_step(false)


func _after_init_step(rerolled: bool) -> void:
	if rerolled and _killzone != null:
		play_dice_sfx()
		var st: Dictionary = engine.state["init"]
		var lead: String = engine.init_leader() if engine.init_pending() else str(st["winner"])
		_killzone.frame_initiative_dice_roll(int(st["roll"]["A"]), int(st["roll"]["B"]), lead, false)
	_rebuild_ui()
	_schedule_ai_initiative_if_needed()


func _schedule_ai_initiative_if_needed() -> void:
	if visible and _modal_mode == "initiative" and engine.init_pending() and _is_side_ai(str(engine.state["init"]["turn"])):
		_ai_timer.start(0.9)


func _on_ai_initiative_step() -> void:
	if not engine.init_pending():
		return
	var t: String = str(engine.state["init"]["turn"])
	if not _is_side_ai(t):
		return
	var saved_undo: Array[String] = engine.undo_stack.duplicate()
	var dec: Dictionary = KTAI.decide_initiative_card(engine, t)
	var forecast: Dictionary = dec.get("forecast", {})
	if not forecast.is_empty():
		engine.add_log("先手卡评估 · %s · 先行动 %.2f (%s) · 后行动 %.2f (对手：%s) · 胜率 %.0f%% → %.0f%%" % [
			"出牌" if dec["action"] == "card" else "保留", forecast["first"], forecast["first_action"],
			forecast["second"], forecast["second_action"], float(forecast["pass_win"]) * 100.0, float(forecast["chosen_win"]) * 100.0])
	var rerolled := false
	if dec["action"] == "choose":
		engine.choose_initiative(t,dec["first"])
	elif dec["action"] == "code":
		engine.assign_code(t,dec["number"])
	elif str(dec["action"]) == "card":
		var res: Dictionary = engine.init_play_card(t, int(dec["card"]), int(dec["sign"]))
		rerolled = bool(res.get("reroll", false))
	else:
		engine.init_pass(t)
	engine.undo_stack = saved_undo
	_after_init_step(rerolled)




func _build_shooting_ui(def: Dictionary) -> void:
	var step := str(session["step"])
	var m_total: int = int(session.get("multi_total", 1))
	var m_idx: int = int(session.get("multi_index", 1))
	var m_mode: String = str(session.get("multi_mode", ""))
	var m_prefix: String = ""
	if m_total > 1:
		var m_cn: String = "爆炸" if m_mode == "blast" else "洪流"
		m_prefix = "[%s %d/%d] " % [m_cn, m_idx, m_total]
	var special_ammo := str(session["weapon"].get("special_ammo", ""))
	if KTEngine.DW_SPECIAL_AMMO.has(special_ammo):
		m_prefix += "[%s] " % KTEngine.DW_SPECIAL_AMMO[special_ammo]["label"]
	_phase_lbl.text = m_prefix + "远程交火 · " + (
		"桌面攻击投骰" if step == "attack_reroll" else ("桌面护甲豁免" if step == "defence_roll" else "弹道战果")
	)

	var save_req := int(session["def_save"])
	var crit_save_req := int(session["def_crit_save"])
	if step == "attack_pending":
		_add_advanced_auspex_button(def)
		return
	if step == "attack_reroll":
		var cor_atk := KTCombat.can_use_curse_of_rot(session, "atk_dice", engine.state)
		if bool(cor_atk["ok"]) and not _is_side_ai(str(cor_atk["pm_side"])):
			var b_cor_a := Button.new()
			b_cor_a.focus_mode = Control.FOCUS_NONE
			b_cor_a.text = "☠️ “腐烂诅咒” (%dCP·-%dW)" % [int(cor_atk["cost"]), int(cor_atk["threes"])]
			KTTheme.apply_accent_button(b_cor_a, KTTheme.COL_NURGLE, 0.34)
			KTWidgets.attach_button_juice(b_cor_a)
			b_cor_a.pressed.connect(func():
				if bool(KTCombat.apply_curse_of_rot(session, "atk_dice", engine.state).get("ok", false)):
					engine.recalculate_objectives_and_kills()
					_selected_pool = ""
					_selected_die_idx = -1
					_spawn_ui_burst(KTTheme.COL_NURGLE, 24)
					if _killzone != null and _killzone.get_dice_3d() != null:
						_killzone.get_dice_3d().sync_shooting_dice(session, "", -1, "atk_dice", -1, false)
					_rebuild_ui()
			)
			_action_bar.add_child(b_cor_a)
		var lock := Button.new()
		lock.focus_mode = Control.FOCUS_NONE
		lock.set_meta("space_cta", true)
		lock.text = "锁定命中  [Space]"
		KTTheme.apply_accent_button(lock, KTTheme.COL_IMPERIAL, 0.34)
		lock.pressed.connect(_lock_shooting)
		_action_bar.add_child(lock)

	elif step in ["defence_pending", "defence_roll"]:
		var def_dice: Array = session["def_dice"]
		# Rulebook p.36 L1528-1529 & IMP-AOD Stealthy: Defender with Improved / Stealthy Cover chooses 2 Normal OR 1 Crit save
		var cm_ui: String = str(session.get("cover_mode", ""))
		if cm_ui in ["improved", "stealth_choice", "kas_camo"] and int(session.get("def_total", 3)) > 0:
			var any_def_mutated := false
			for dd_chk in def_dice:
				var ddc: Dictionary = dd_chk
				if bool(ddc.get("rerolled", false)) or bool(ddc.get("locked", false)):
					any_def_mutated = true
					break
			var cur_ic: String = str(session.get("improved_cover_choice", "2norm"))
			var next_ic: String = "1crit" if cur_ic == "2norm" else "2norm"
			var cm_label: String = {"improved": "强化掩护", "kas_camo": "迷彩披风"}.get(cm_ui, "隐匿战术")
			var b_ic := Button.new()
			b_ic.focus_mode = Control.FOCUS_NONE
			b_ic.text = "🛡️ %s: 2普豁免 (切1暴)" % cm_label if cur_ic == "2norm" else "🛡️ %s: 1暴豁免 (切2普)" % cm_label
			b_ic.disabled = any_def_mutated or bool(session.get("transhuman_used", false))
			KTTheme.apply_accent_button(b_ic, KTTheme.COL_GOLD_BRIGHT, 0.28)
			KTWidgets.attach_button_juice(b_ic)
			b_ic.pressed.connect(func():
				if KTCombat.set_improved_cover_choice(session, next_ic, engine.rng):
					_record_pool_operation("选择强化掩护", "def_dice", ["预留 %d 暴击 · %d 普通" % [
						session["auto_def_crits"], session["auto_def_normals"]]])
					_selected_pool = ""
					_selected_die_idx = -1
					play_dice_sfx()
					if _killzone != null and _killzone.get_dice_3d() != null:
						_killzone.get_dice_3d().sync_shooting_dice(session, "", -1, "def_dice", -1, false)
					_rebuild_ui()
			)
			_action_bar.add_child(b_ic)
		if step == "defence_pending":
			return

		var def_side_st: Dictionary = engine.state["sides"][def["side"]]
		var th_used_tp: bool = (def_side_st.get("used_ploys_tp", []) as Array).has("transhuman_physiology")
		var th_free_captain: bool = str(def.get("op_id", "")) == "aod_captain" and not bool(def_side_st.get("heroic_used_tp", false))
		var th_base: int = 0 if th_free_captain else 1
		var th_cost := engine.hoa_ploy_cost(def["side"], "transhuman_physiology", th_base)
		var dw_transhuman := engine.can_use_dw_combat_ploy(def["side"], "dw_transhuman") and not _is_side_ai(def["side"])
		if dw_transhuman:
			th_cost = engine.deathwatch_firefight_cost(def["side"], "dw_transhuman")
		var cur_def_norms: int = int(session.get("auto_def_normals", 0))
		for dd_th in def_dice:
			var d_th_d: Dictionary = dd_th
			var v_th: int = int(d_th_d["val"])
			if not bool(d_th_d.get("locked", false)) and v_th > 1 and v_th >= save_req and v_th < crit_save_req:
				cur_def_norms += 1
		if not bool(session["transhuman_used"]) and (dw_transhuman or (def_side_st["team_id"] == "IMP-AOD" and not th_used_tp and int(def_side_st["cp"]) >= th_cost)):
			var b_th := Button.new()
			b_th.name = "TranshumanPhysiology"
			b_th.focus_mode = Control.FOCUS_NONE
			b_th.text = "“超人体格” (%d CP)" % th_cost
			b_th.disabled = cur_def_norms <= 0
			KTTheme.apply_accent_button(b_th, KTTheme.COL_IMPERIAL)
			KTWidgets.attach_button_juice(b_th)
			b_th.pressed.connect(func():
				if dw_transhuman:
					if not engine.use_firefight_ploy(def["side"], "dw_transhuman", def["uid"], false)["ok"]:
						return
				else:
					if th_free_captain:
						def_side_st["heroic_used_tp"] = true
					def_side_st["cp"] = int(def_side_st["cp"]) - th_cost
					(def_side_st["used_ploys_tp"] as Array).append("transhuman_physiology")
					engine.hoa_commit_ploy_payment(def["side"], "transhuman_physiology", th_base)
				session["transhuman_used"] = true
				_record_pool_operation("使用超人体格", "def_dice", ["剩余 %d CP" % def_side_st["cp"]])
				_spawn_ui_burst(KTTheme.COL_IMPERIAL, 22)
				_rebuild_ui()
			)
			_action_bar.add_child(b_th)

		# CHAOS-PM Firefight Ploy: Sickening Resilience (恶心韧性, 1CP, 1/TP) — auto -1 dmg on DR without rolling!
		var dr_used_tp: bool = (def_side_st.get("used_ploys_tp", []) as Array).has("disgustingly_resilient")
		if str(def_side_st["team_id"]) == "CHAOS-PM" and not bool(def.get("auto_resilient_active", false)) and not dr_used_tp and int(def_side_st["cp"]) >= 1 and not _is_side_ai(str(def["side"])):
			var b_dr := Button.new()
			b_dr.focus_mode = Control.FOCUS_NONE
			b_dr.text = "🦠 “恶心韧性” (1CP·免骰减伤)"
			KTTheme.apply_accent_button(b_dr, KTTheme.COL_NURGLE, 0.32)
			KTWidgets.attach_button_juice(b_dr)
			b_dr.pressed.connect(func():
				# record_undo = false so pressing [Z] inside DiceCombatModal still cleanly undoes the whole Shoot action
				if bool(engine.use_firefight_ploy(str(def["side"]), "disgustingly_resilient", str(def["uid"]), false).get("ok", false)):
					_spawn_ui_burst(KTTheme.COL_NURGLE, 22)
					_rebuild_ui()
			)
			_action_bar.add_child(b_dr)

		# CHAOS-PM Firefight Ploy: Curse of Rot (腐烂诅咒, 1CP, 1/TP) when PM shoots enemy within 3"/7"p and enemy rolled 3s!
		var cor_def := KTCombat.can_use_curse_of_rot(session, "def_dice", engine.state)
		if bool(cor_def["ok"]) and not _is_side_ai(str(cor_def["pm_side"])):
			var b_cor_d := Button.new()
			b_cor_d.focus_mode = Control.FOCUS_NONE
			b_cor_d.text = "☠️ “腐烂诅咒” (%dCP·-%dW)" % [int(cor_def["cost"]), int(cor_def["threes"])]
			KTTheme.apply_accent_button(b_cor_d, KTTheme.COL_NURGLE, 0.34)
			KTWidgets.attach_button_juice(b_cor_d)
			b_cor_d.pressed.connect(func():
				if bool(KTCombat.apply_curse_of_rot(session, "def_dice", engine.state).get("ok", false)):
					engine.recalculate_objectives_and_kills()
					_selected_pool = ""
					_selected_die_idx = -1
					_spawn_ui_burst(KTTheme.COL_NURGLE, 24)
					if _killzone != null and _killzone.get_dice_3d() != null:
						_killzone.get_dice_3d().sync_shooting_dice(session, "", -1, "def_dice", -1, false)
					_rebuild_ui()
			)
			_action_bar.add_child(b_cor_d)

		var btn_res := Button.new()
		btn_res.focus_mode = Control.FOCUS_NONE
		btn_res.set_meta("space_cta", true)
		btn_res.text = "锁定防御并结算  [Space]"
		KTTheme.apply_accent_button(btn_res, KTTheme.COL_CRIMSON, 0.36)
		KTWidgets.attach_button_juice(btn_res)
		btn_res.pressed.connect(func():
			_record_pool_operation("锁定防御", "def_dice", ["骰面 %s · 掩护预留 %d 暴击 / %d 普通" % [
				str(_report_faces("def_dice")), session["auto_def_crits"], session["auto_def_normals"]]])
			KTCombat.finalize_shooting_resolution(session, engine.state, engine.rng)
			if session.get("step") != "ci_decision":
				engine.recalculate_objectives_and_kills()
			_emit_ranged_impact_once()
			_rebuild_ui()
			_schedule_ai_shooting_next_if_needed()
		)
		_action_bar.add_child(btn_res)

	else:
		var dealt := int(session["total_damage_dealt"])
		var res_col := KTTheme.COL_CRIMSON if dealt > 0 else KTTheme.COL_EMERALD
		var sum_lbl := Label.new()
		sum_lbl.text = "💥 造成 %d 点总伤害！%s" % [
			dealt,
			"💀 目标已被击杀！" if bool(def["incapacitated"]) else ("目标剩余 %d/%d W" % [int(def["wounds_cur"]), int(def["wounds_max"])])
		]
		sum_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sum_lbl.add_theme_font_size_override("font_size", 15)
		sum_lbl.add_theme_color_override("font_color", res_col.lightened(0.32))
		_action_bar.add_child(sum_lbl)

		var pend_list: Array = session.get("pending_targets", [])
		if not pend_list.is_empty():
			if _is_side_ai(str(session.get("attacker_side", ""))):
				var b_ai_next := Button.new()
				b_ai_next.focus_mode = Control.FOCUS_NONE
				b_ai_next.set_meta("space_cta", true)
				b_ai_next.text = "▶ 结算下一波及目标 [Space]"
				KTTheme.apply_accent_button(b_ai_next, KTTheme.COL_GOLD_BRIGHT, 0.34)
				KTWidgets.attach_button_juice(b_ai_next)
				b_ai_next.pressed.connect(func():
					_ai_timer.stop()
					_advance_to_pending_target(0)
				)
				_action_bar.add_child(b_ai_next)
			else:
				for pi in range(pend_list.size()):
					var p_entry: Dictionary = pend_list[pi]
					var p_op: Dictionary = engine.get_op(str(p_entry.get("defender_uid", "")))
					if p_op.is_empty():
						continue
					var is_fr: bool = bool(p_entry.get("friendly", false))
					var idx_bind: int = pi
					var b_next := Button.new()
					b_next.focus_mode = Control.FOCUS_NONE
					if pi == 0:
						b_next.set_meta("space_cta", true)
					var short_p: String = str(p_op["name"]).replace("星际战士", "").replace("仲裁者", "").replace("瘟疫战士", "瘟疫")
					b_next.text = "%s%s%s" % [
						"⚠️误伤: " if is_fr else "💥下一目标: ",
						short_p,
						" [Space]" if pi == 0 else ""
					]
					KTTheme.apply_accent_button(b_next, KTTheme.COL_CRIMSON if is_fr else KTTheme.COL_GOLD_BRIGHT, 0.34)
					KTWidgets.attach_button_juice(b_next)
					b_next.pressed.connect(func():
						_advance_to_pending_target(idx_bind)
					)
					_action_bar.add_child(b_next)
				if m_mode == "torrent":
					var b_stop := Button.new()
					b_stop.focus_mode = Control.FOCUS_NONE
					b_stop.text = "✓ 结束扫射"
					KTTheme.apply_accent_button(b_stop, KTTheme.COL_EMERALD, 0.28)
					KTWidgets.attach_button_juice(b_stop)
					b_stop.pressed.connect(func():
						KTCombat.skip_remaining_torrent_targets(session, engine.state, engine.rng)
						engine.recalculate_objectives_and_kills()
						if not engine.kasrkin_medic_offer().is_empty():
							_rebuild_ui()
							return
						visible = false
						combat_finished.emit(session)
					)
					_action_bar.add_child(b_stop)
		else:
			var btn_done := Button.new()
			btn_done.focus_mode = Control.FOCUS_NONE
			btn_done.set_meta("space_cta", true)
			btn_done.text = "✓ 收起骰盘 · 继续战斗 [Space]"
			KTTheme.apply_accent_button(btn_done, KTTheme.COL_EMERALD, 0.36)
			KTWidgets.attach_button_juice(btn_done)
			btn_done.pressed.connect(func():
				visible = false
				combat_finished.emit(session)
			)
			_action_bar.add_child(btn_done)
			if session.get("guard_response", false) and not _is_side_ai(session["attacker_side"]):
				for weapon in engine.dw_guard_rearm_weapons(session["attacker_uid"]):
					var weapon_id: String = weapon["id"]
					var rearmer := Button.new()
					rearmer.focus_mode = Control.FOCUS_NONE
					rearmer.text = "再次戒备 · " + str(weapon["name"])
					rearmer.tooltip_text = "机警神射手：免费再次戒备，本转折点不能反应。"
					KTTheme.apply_accent_button(rearmer, KTTheme.COL_BRASS)
					rearmer.pressed.connect(func():
						session["dw_rearm_guard"] = weapon_id
						visible = false
						combat_finished.emit(session)
					)
					_action_bar.add_child(rearmer)


func _add_advanced_auspex_button(def: Dictionary) -> void:
	var att := engine.get_op(session["attacker_uid"])
	if int(session.get("multi_index", 1)) != 1 or _is_side_ai(att["side"]) or not engine.can_use_dw_combat_ploy(att["side"], "dw_advanced_auspex", def["uid"]):
		return
	var button := Button.new()
	button.name = "AdvancedAuspex"
	button.focus_mode = Control.FOCUS_NONE
	button.text = "“先进鸟卜扫描” (%d CP)" % engine.deathwatch_firefight_cost(att["side"], "dw_advanced_auspex", def["uid"])
	KTTheme.apply_accent_button(button, KTTheme.COL_BRASS)
	button.pressed.connect(func():
		if session["step"] != "attack_pending" or not engine.use_firefight_ploy(att["side"], "dw_advanced_auspex", att["uid"], false, def["uid"])["ok"]:
			return
		var weapon: Dictionary = session["weapon"]
		var point_blank: bool = session.get("point_blank", false)
		var guard_response: bool = session.get("guard_response", false)
		var shot := KTGeometry.evaluate_shot(att, def, weapon, engine.state, null, point_blank)
		session = KTCombat.create_shooting_session(att, def, weapon, shot, engine.state, engine.rng, not point_blank, true)
		session["guard_response"] = guard_response
		KTCombat._log_event(session, "先进鸟卜扫描", "本次激活或反应的射击获得集中，目标不能被遮挡。")
		_rebuild_ui()
	)
	_action_bar.add_child(button)


func _build_melee_ui(att: Dictionary, def: Dictionary) -> void:
	var step := str(session["step"])
	if step in ["melee_attack_pending", "melee_defence_pending"]:
		_build_melee_pre_roll(att, def, step == "melee_attack_pending")
		var fighter: Dictionary = att if step == "melee_attack_pending" else def
		var current_pool: Dictionary = session["att" if step == "melee_attack_pending" else "def"]
		var own: Dictionary = engine.state["sides"][fighter["side"]]
		if not _is_side_ai(fighter["side"]) and KTCombat.has_equipment(own, "hoa_coating") and int(own.get("hoa_coating_used", 0)) < 2:
			var coating := CheckButton.new()
			coating.name = "HoaCoating"
			coating.text = "剧毒涂层 · 致命 5+（剩余 %d）" % (2 - int(own.get("hoa_coating_used", 0)))
			coating.button_pressed = current_pool.get("hoa_coating", false)
			coating.toggled.connect(func(enabled: bool): current_pool["hoa_coating"] = enabled)
			_action_bar.add_child(coating)
	if step == "melee_pre_exchange" and not _is_side_ai(att["side"]):
		var use := _add_melee_ability_button("使用指间武器 · 造成 1 点伤害", _finish_melee_pre_exchange.bind(true))
		use.name = "DigitalWeapons"
		var skip := _add_melee_ability_button("跳过指间武器  [Space]", _finish_melee_pre_exchange.bind(false))
		skip.name = "SkipDigitalWeapons"
		skip.set_meta("space_cta", true)
	if step not in ["duel", "resolved"]:
		return
	var att_p: Dictionary = session["att"]
	var def_p: Dictionary = session["def"]

	_phase_lbl.text = "白刃死斗 · " + ("交替选骰挥砍 / 招架" if step == "duel" else "对决结束")

	var pool_tag := Label.new()
	pool_tag.text = "攻方剩 [%d★/%d●]  vs  守方剩 [%d★/%d●]" % [
		int(att_p["crits"]), int(att_p["normals"]),
		int(def_p["crits"]), int(def_p["normals"])
	]
	pool_tag.add_theme_font_size_override("font_size", 13)
	pool_tag.add_theme_color_override("font_color", KTTheme.COL_TEXT)
	_mini_dice_hb.add_child(pool_tag)

	if step == "duel":
		var is_att := str(session["turn"]) == "attacker"
		var actor := att if is_att else def
		var active_side := str(actor["side"])
		var my_p: Dictionary = att_p if is_att else def_p
		var opp_p: Dictionary = def_p if is_att else att_p

		if _is_side_ai(active_side):
			var ai_l := Label.new()
			ai_l.text = "🤖 【%s】正在从桌面骰盘抓骰出招…" % str(actor["name"])
			ai_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			ai_l.add_theme_color_override("font_color", KTTheme.COL_NURGLE.lightened(0.3))
			_action_bar.add_child(ai_l)
		else:
			var opening: bool = not session.get("opening_parries", []).is_empty()
			var extra_strike: bool = session.get("dw_bonus_strike", false)
			if opening or extra_strike:
				var ability := "适应性剑术 · 开场格挡" if opening else "隐秘夺首者 · 额外出击"
				if opening and actor.get("op_id") == "ci_mortisanctus":
					ability = "横刀招架 · 开场格挡"
				_phase_lbl.text = ability + " · " + str(actor["name"])
				_add_melee_ability_button("跳过" + ability, func(): _run_human_melee_step("skip_ability"))
			var opp_brutal := bool(opp_p["rules"].get("brutal", false))
			var opp_total := int(opp_p["crits"]) + int(opp_p["normals"])
			if not extra_strike and my_p["rules"].get("shield", false) and opp_total > 1:
				var shield := CheckButton.new()
				shield.text = "护盾 · 格挡两骰"
				shield.button_pressed = session.get("dw_shield_double", true)
				shield.toggled.connect(func(enabled: bool): session["dw_shield_double"] = enabled)
				_action_bar.add_child(shield)
			var bonus_1st: int = 1 if (is_att and bool(my_p["shock_assault"]) and not bool(session["att_first_strike_done"])) else 0

			var disp_c_dmg: int = mini(7, int(my_p["crit_dmg"]) + bonus_1st) if bonus_1st > 0 else int(my_p["crit_dmg"])
			var disp_n_dmg: int = mini(7, int(my_p["normal_dmg"]) + bonus_1st) if bonus_1st > 0 else int(my_p["normal_dmg"])
			var opponent := def if is_att else att
			var opponent_side: Dictionary = engine.state["sides"][opponent["side"]]
			disp_c_dmg = KTCombat._deathwatch_damage(opponent, disp_c_dmg, false, opponent_side, engine.state, session)
			disp_n_dmg = KTCombat._deathwatch_damage(opponent, disp_n_dmg, true, opponent_side, engine.state, session)
			disp_c_dmg -= int(KTCombat.ci_resilience_applies(opponent, engine.state, my_p["crit_dmg"]))
			disp_n_dmg -= int(KTCombat.ci_resilience_applies(opponent, engine.state, my_p["normal_dmg"]))

			var b_sc := Button.new()
			b_sc.focus_mode = Control.FOCUS_NONE
			b_sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b_sc.text = "🗡️ 暴击斩击 (-%dW%s)" % [disp_c_dmg, "·震荡" if bool(my_p["rules"].get("shock", false)) else ""]
			b_sc.disabled = opening or int(my_p["crits"]) <= 0
			KTTheme.apply_accent_button(b_sc, KTTheme.COL_GOLD_BRIGHT, 0.34)
			KTWidgets.attach_button_juice(b_sc, 1.04, "slash")
			b_sc.pressed.connect(func(): _run_human_melee_step("strike_crit"))
			_action_bar.add_child(b_sc)

			var b_sn := Button.new()
			b_sn.focus_mode = Control.FOCUS_NONE
			b_sn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b_sn.text = "⚔️ 普通出击 (-%dW)" % disp_n_dmg
			b_sn.disabled = opening or int(my_p["normals"]) <= 0
			KTTheme.apply_accent_button(b_sn, KTTheme.COL_CRIMSON, 0.32)
			KTWidgets.attach_button_juice(b_sn, 1.04, "slash")
			b_sn.pressed.connect(func(): _run_human_melee_step("strike_norm"))
			_action_bar.add_child(b_sn)

			# Rulebook p.18 L886-898: Empty parry allowed even when opp_total == 0; Crit parry can choose to discard Normal instead of Crit!
			var opp_c: int = int(opp_p["crits"])
			var opp_n: int = int(opp_p["normals"])
			if not extra_strike and my_p["rules"].get("lash", false) and int(my_p["crits"]) > 0 and opp_c > 0 and opp_n > 0:
				_add_melee_ability_button("挥打 · 同时格挡 1 暴、1 普", func(): _run_human_melee_step("parry_crit", false, 1))
			var b_pc := Button.new()
			b_pc.focus_mode = Control.FOCUS_NONE
			b_pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b_pc.text = "🛡️ 暴击空格挡" if opp_total <= 0 else ("🛡️ 暴击弹反 (碎敌暴)" if opp_c > 0 else "🛡️ 暴击弹反 (碎敌普)")
			b_pc.disabled = extra_strike or int(my_p["crits"]) <= 0
			KTTheme.apply_accent_button(b_pc, KTTheme.COL_IMPERIAL, 0.30)
			KTWidgets.attach_button_juice(b_pc, 1.04, "parry")
			b_pc.pressed.connect(func(): _run_human_melee_step("parry_crit", false))
			_action_bar.add_child(b_pc)

			if not extra_strike and int(my_p["crits"]) > 0 and opp_c > 0 and opp_n > 0:
				var b_pc_norm := Button.new()
				b_pc_norm.focus_mode = Control.FOCUS_NONE
				b_pc_norm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				b_pc_norm.text = "🛡️ 暴击挡普骰"
				KTTheme.apply_accent_button(b_pc_norm, KTTheme.COL_IMPERIAL, 0.22)
				KTWidgets.attach_button_juice(b_pc_norm, 1.04, "parry")
				b_pc_norm.pressed.connect(func(): _run_human_melee_step("parry_crit", true))
				_action_bar.add_child(b_pc_norm)

			var can_pn: bool = not extra_strike and int(my_p["normals"]) > 0 and not opp_brutal
			var pn_is_empty: bool = (opp_n <= 0) and not (bool(my_p["dueller"]) and opp_c > 0)
			var b_pn := Button.new()
			b_pn.focus_mode = Control.FOCUS_NONE
			b_pn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			if opp_brutal:
				b_pn.text = "🤺 普通招架(残暴禁)"
			elif pn_is_empty:
				b_pn.text = "🤺 普通空格挡"
			elif bool(my_p["dueller"]) and opp_c > 0:
				b_pn.text = "🤺 决斗家挡暴"
			else:
				b_pn.text = "🤺 普通招架"
			b_pn.disabled = not can_pn
			KTTheme.apply_accent_button(b_pn, KTTheme.COL_EMERALD, 0.28)
			KTWidgets.attach_button_juice(b_pn, 1.04, "parry")
			b_pn.pressed.connect(func(): _run_human_melee_step("parry_norm", false))
			_action_bar.add_child(b_pn)

			if can_pn and bool(my_p["dueller"]) and opp_c > 0 and opp_n > 0:
				var b_pn_norm := Button.new()
				b_pn_norm.focus_mode = Control.FOCUS_NONE
				b_pn_norm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				b_pn_norm.text = "🤺 招架普骰"
				KTTheme.apply_accent_button(b_pn_norm, KTTheme.COL_EMERALD, 0.20)
				KTWidgets.attach_button_juice(b_pn_norm, 1.04, "parry")
				b_pn_norm.pressed.connect(func(): _run_human_melee_step("parry_norm", true))
				_action_bar.add_child(b_pn_norm)
	else:
		var end_lbl := Label.new()
		end_lbl.text = "⚔️ 近战白刃对决结算完毕"
		end_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		end_lbl.add_theme_font_size_override("font_size", 14)
		end_lbl.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
		_action_bar.add_child(end_lbl)
		if not _is_side_ai(att["side"]):
			for target in KTCombat.phase_sweep_targets(session, engine.state):
				var target_uid: String = target["uid"]
				_add_melee_ability_button("相位横扫 · 免费近战 " + str(target["name"]), func(): _continue_phase_sweep(target_uid))

		var btn_done := Button.new()
		btn_done.focus_mode = Control.FOCUS_NONE
		btn_done.set_meta("space_cta", true)
		btn_done.text = "✓ 收起骰盘 · 结束对决 [Space]"
		KTTheme.apply_accent_button(btn_done, KTTheme.COL_EMERALD, 0.36)
		KTWidgets.attach_button_juice(btn_done)
		btn_done.pressed.connect(func():
			visible = false
			combat_finished.emit(session)
		)
		_action_bar.add_child(btn_done)


func _add_melee_ability_button(title: String, callback: Callable) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.text = title
	KTTheme.apply_accent_button(button, KTTheme.COL_GOLD_BRIGHT, 0.24)
	button.pressed.connect(callback)
	_action_bar.add_child(button)
	return button


func _finish_melee_pre_exchange(use_equipment: bool) -> void:
	if use_equipment:
		if not KTCombat.use_digital_weapons(session, engine.state, engine.rng):
			return
		_record_pool_operation("使用指间武器", "att")
		engine.recalculate_objectives_and_kills()
	elif not KTCombat.skip_melee_pre_exchange(session, engine.state):
		return
	if session["step"] == "resolved" and _killzone != null and _killzone.get_dice_3d() != null:
		_killzone.get_dice_3d().clear_active_roll()
	_rebuild_ui()
	_schedule_ai_melee_if_needed()


func _build_melee_pre_roll(att: Dictionary, def: Dictionary, attack: bool) -> void:
	var fighter := att if attack else def
	var opponent := def if attack else att
	if _is_side_ai(fighter["side"]):
		return
	if attack and session.get("forced_sweep", false):
		return
	var pool := "att" if attack else "def"
	var picker := OptionButton.new()
	picker.name = "MeleeProfile"
	for weapon: Dictionary in fighter["weapons"]:
		if weapon["kind"] != "melee":
			continue
		if attack and weapon["rules"].get("phase_sweep", false) and fighter.get("dw_sweep_targets", []).has(opponent["uid"]):
			continue
		picker.add_item(weapon["name"])
		var index := picker.item_count - 1
		picker.set_item_metadata(index, weapon)
		if session[pool]["weapon"]["id"] == weapon["id"]:
			picker.select(index)
	if picker.item_count < 2:
		picker.free()
		return
	picker.tooltip_text = "选择本次近战武器"
	picker.item_selected.connect(func(index: int):
		if KTCombat.choose_melee_profile(session, pool, picker.get_item_metadata(index), engine.state, engine.rng):
			_rebuild_ui()
	)
	_action_bar.add_child(picker)


func _continue_phase_sweep(defender_uid: String) -> void:
	var defender := engine.get_op(defender_uid)
	if defender not in KTCombat.phase_sweep_targets(session, engine.state):
		return
	session["dw_sweep_next"] = defender_uid
	visible = false
	combat_finished.emit(session)


func _run_human_melee_step(act: String, prefer_normal: bool = false, second_prefer_normal := -1) -> void:
	_execute_and_emit_melee_step(act, prefer_normal, session.get("dw_shield_double", true), second_prefer_normal)
	_rebuild_ui()
	_schedule_ai_melee_if_needed()
