class_name MainGame
extends Control

## Master Scene Controller & Video-Game Tactical HUD Orchestrator for KT-Game:
## - 100% Edge-to-Edge Fullscreen 3D HD-2D Killzone Diorama (zero helper-app sidebar/form walls!)
## - Top team badges and scores + Floating Micro-Toolbar
## - Both squads' health medallions and the active operative card
## - Bottom action dock with operative portrait, stance, remaining AP and action shortcuts
## - Playable Lift-on-Hover Stratagem Card Hand and illustrated main menu

var engine: KTEngine = KTEngine.new()
const RuleDiceModal := preload("res://src/ui/kt_rule_dice_modal.gd")
var _rule_dice := RuleDiceModal.new()
const AIInterface := preload("res://src/core/kt_ai_interface.gd")
const DeathwatchCombat := preload("res://src/core/kt_deathwatch_combat_ai.gd")
const DeathwatchSetupAI := preload("res://src/core/kt_deathwatch_setup_ai.gd")
const AIDecisionAgent := preload("res://src/core/kt_ai_decision_agent.gd")
const AIBattleReport := preload("res://src/ui/kt_ai_battle_report.gd")
const DeathwatchStrategyAI := preload("res://src/core/kt_deathwatch_strategy_ai.gd")
const LlmChatTransport := preload("res://src/ui/kt_llm_chat_transport.gd")
const RosterPicker := preload("res://src/ui/kt_roster_picker.gd")
const EquipmentPicker := preload("res://src/ui/kt_equipment_picker.gd")
const TacOpPicker := preload("res://src/ui/kt_tac_op_picker.gd")
const PrimaryOpPicker := preload("res://src/ui/kt_primary_op_picker.gd")
const OperativeDetailsPanel := preload("res://src/ui/kt_operative_details.gd")
const KasrkinSkillPicker := preload("res://src/ui/kt_kasrkin_skill_picker.gd")
const StrategyPicker := preload("res://src/ui/kt_strategy_picker.gd")
const BattleScoreboard := preload("res://src/ui/kt_battle_scoreboard.gd")
const TeamBadge := preload("res://src/ui/kt_team_badge.gd")
const TitleTeamTablet := preload("res://src/ui/kt_title_team_tablet.gd")

var _killzone: KillzoneView

# Top Broadcast HUD & System Micro-Toolbar
var _top_crest: PanelContainer
var _opponent_thinking: PanelContainer
var _top_teams: Dictionary = {}
var _scoreboard: BattleScoreboard
var _expand_scoreboard_btn: Button

var _sys_bar: PanelContainer
var _undo_btn: Button

# Subtle Floating Tactical Objective / Hover Ticker Pill
var _tactical_pill: PanelContainer
var _guide_lbl: Label
var _hover_lbl: Label
var _hover_text_cache: String = ""

# Dramatic Phase Transition Banner
const PHASE_TOAST_DUR: float = 2.1
var _phase_toast: PanelContainer
var _phase_toast_lbl: Label
var _phase_toast_timer: float = 0.0
var _last_phase_sig: String = ""

# Left & Right Edge Sliding Squad Medallions (Persistent for Smooth Trauma Drain!)
var _left_squad_box: VBoxContainer
var _right_squad_box: VBoxContainer
var _medallions_by_uid: Dictionary = {}

# Bottom Video-Game HUD Stage
var _hero_panel: PanelContainer
var _operative_details: OperativeDetailsPanel
var _hero_overview: PanelContainer
var _overview_activation: HFlowContainer
var _hero_portrait: TextureRect
var _hero_name_lbl: Label
var _hero_stat_lbl: Label
var _hero_hp_bar: KTWidgets.TraumaBar
var _hero_hp_lbl: Label
var _hero_order_btn: Button
var _hero_card_btn: Button
var _hero_carried_lbl: Label
var _hero_effects_lbl: Label
var _hero_uid: String = ""
var _inspected_enemy_uid := ""
var _enemy_inspection: PanelContainer
var _enemy_portrait: TextureRect
var _enemy_name: Label
var _enemy_readout: Label
var _enemy_stats: Label
var _hero_activation_status: Label
var _hero_activate_conceal: Button
var _hero_activate_engage: Button
var _hero_pass_reaction: Button

var _skill_bar_panel: PanelContainer
var _skill_bar_hb: HBoxContainer
var _action_groups: Dictionary = {}
var _action_portrait: TextureRect
var _action_name: Label
var _action_ap: ApDiamondStrip
var _active_hotbar_slots: Dictionary = {} # int keycode -> KTWidgets.SkillSlot

var _weapon_strip: PanelContainer
var _weapon_hb: HBoxContainer

var _skill_tooltip: PanelContainer
var _tip_title_lbl: Label
var _tip_meta_lbl: Label
var _tip_desc_lbl: Label

var _context_stage: Control
var _context_hb: HBoxContainer

# Floating Battle Log Drawer, Modals & Main Menu
var _log_drawer: PanelContainer
var _log_rtl: RichTextLabel
var _dice_modal: DiceCombatModal
var _card_lightbox: CardLightbox
var _roster_picker: RosterPicker
var _equipment_picker: EquipmentPicker
var _tac_op_picker: TacOpPicker
var _tac_pick_side := ""
var _tac_on_map := false
var _primary_op_picker: PrimaryOpPicker
var _primary_pick_side := ""
var _primary_on_map := false
var _roster_on_map := false
var _help_modal: Control
var _guard_prompt: ColorRect
var _guard_prompt_title: Label
var _guard_prompt_detail: Label
var _guard_prompt_options: VBoxContainer
var _guard_prompt_decline: Button
var _cuff_picker: ColorRect
var _cuff_cards: HBoxContainer
var _kasrkin_skill_picker: KasrkinSkillPicker
var _strategy_picker: StrategyPicker
var _strategy_on_map := false
var _title_overlay: Control
var _btn_resume: Button

var _prewarm_delay := 0.0
var _ai_timer: Timer
var _llm_transport: LlmChatTransport
var _ai_decision_agent: AIDecisionAgent
var _ai_report := AIBattleReport.new()
var _pre_ai_undo_stack: Array[String] = []
var _in_ai_undo_guard: bool = false

# Hotseat secret-step privacy curtain (Rulebook p.105–106 secret selection steps)
var _hotseat_privacy_enabled: bool = true
var _hotseat_last_actor: String = ""
var _hotseat_acked_sig: String = ""

# Title screen selections
var _sel_mode: String = "ai"
var _sel_human_side: String = "A"
var _sel_teams := {"A": "IMP-AOD", "B": "CHAOS-PM"}
var _sel_primary_tactic: String = "sharpshooter"
var _sel_secondary_tactic: String = "dueller"
var _sel_map_id: String = KTData.DEFAULT_MAP_ID
var _title_pages: Dictionary = {}
var _title_page := "home"
var _title_setup_label: Label
var _title_map_choices: HFlowContainer
var _season_missions := {2025:1,2026:1}
var _mission_heading: Label
var _mission_id := 1
var _mission_preview := 1
var _mission_back := ""
var _mission_buttons: Array[Button] = []
var _mission_options: Array[Button] = []
var _mission_image: TextureRect
var _mission_text: Label
var _season := 2025
var _hotseat_tabs: HBoxContainer
var _season_cards: Dictionary = {}
var _season_tabs: Array[Button] = []
var _title_map_hint: Label
var _title_team_tablet: TitleTeamTablet
var _battle_team_browser: TitleTeamTablet
var _team_back_page := "home"
var _title_preview: KillzoneView
var _title_preview_engine: KTEngine
var _title_preview_source: Button
var _deploy_in_progress := false
## True once a real battle was started; the title-screen map picker must not wipe it (▶ 继续战局).
var _battle_in_progress: bool = false

# Pending weapon selection for active operative
var _selected_weapon_idx: int = 0


# ==============================================================================
# CUSTOM DRAWN AP INDICATOR
# ==============================================================================

class ApDiamondStrip extends Control:
	var ap_cur: int = 3
	var ap_max: int = 3

	func setup(p_cur: int, p_max: int) -> void:
		ap_cur = maxi(0, p_cur)
		ap_max = maxi(1, maxi(p_cur, p_max))
		custom_minimum_size = Vector2(maxi(96, ap_max * 17 + 44), 20)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		queue_redraw()

	func _draw() -> void:
		var font: Font = KTTheme.get_cjk_font()
		for i in range(ap_max):
			var c := Vector2(10.0 + float(i) * 17.0, 10.0)
			var r: float = 6.2
			var lit: bool = i < ap_cur
			var pts := PackedVector2Array([
				c + Vector2(0, -r), c + Vector2(r, 0), c + Vector2(0, r), c + Vector2(-r, 0)
			])
			if lit:
				draw_colored_polygon(pts, KTTheme.COL_GOLD_BRIGHT)
				draw_circle(c, 2.2, Color(1.0, 0.98, 0.86))
			else:
				draw_colored_polygon(pts, Color(0.12, 0.15, 0.22, 0.9))
				var loop_p := pts.duplicate()
				loop_p.append(pts[0])
				draw_polyline(loop_p, Color(0.38, 0.42, 0.52, 0.7), 1.2, true)
		var txt_x: float = 8.0 + float(ap_max) * 17.0
		draw_string(font, Vector2(txt_x, 14.5), "%d AP" % ap_cur, HORIZONTAL_ALIGNMENT_LEFT, 48.0, 12, KTTheme.COL_GOLD_BRIGHT if ap_cur > 0 else KTTheme.COL_MUTED)


# ==============================================================================
# LIFECYCLE & SCENE ASSEMBLY
# ==============================================================================

func _ready() -> void:
	theme = KTTheme.build_global_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	KTSfx.ensure_attached(self)
	add_child(_rule_dice)

	# 1. 100% Edge-to-Edge Fullscreen 3D HD-2D Tabletop World Layer
	_killzone = KillzoneView.new()
	_killzone.passage_clicked.connect(_on_terrain_action_pressed)
	_killzone.operative_clicked.connect(_on_board_operative_clicked)
	_killzone.ground_move_committed.connect(_on_board_move_committed)
	_killzone.shoot_target_clicked.connect(_on_board_shoot_target_clicked)
	_killzone.fight_target_clicked.connect(_on_board_fight_target_clicked)
	_killzone.hover_info_changed.connect(_on_board_hover_changed)
	_killzone.deploy_spot_clicked.connect(_on_board_deploy_spot_clicked)
	_killzone.equipment_spot_clicked.connect(_on_board_equipment_spot_clicked)
	_killzone.point_picked.connect(_on_board_point_picked)
	_killzone.enemy_picked.connect(_on_board_enemy_picked)
	_killzone.cancel_interaction_requested.connect(func():
		_hide_skill_tooltip()
		_refresh_all_ui()
	)
	add_child(_killzone)

	# 2. Floating Video-Game HUD Widgets (Zero Boxed Sidebar Walls!)
	_build_top_broadcast_crest()
	_build_sys_micro_toolbar()
	_build_tactical_pill()
	_build_edge_squad_medallions()
	_build_hero_unit_console()
	_build_skill_hotbar()
	_build_enemy_inspection()
	_build_weapon_cards_strip()
	_build_context_stage()
	_build_skill_tooltip()
	_build_log_drawer()
	_build_phase_toast()

	# 3. Combat Stage, Card Lightbox, Help & Asymmetric Main Menu
	_dice_modal = DiceCombatModal.new()
	_dice_modal.bind_killzone(_killzone)
	_dice_modal.combat_vfx_triggered.connect(_on_combat_vfx_triggered)
	_dice_modal.combat_finished.connect(_on_combat_modal_finished)
	_dice_modal.combat_operation.connect(func(side, title, summary, details):
		_ai_report.operation(engine, side, title, summary, details))
	_dice_modal.map_view_changed.connect(_refresh_all_ui)
	_dice_modal.initiative_finished.connect(_on_initiative_modal_finished)
	add_child(_dice_modal)

	_card_lightbox = CardLightbox.new()
	_card_lightbox.z_index = 120
	add_child(_card_lightbox)
	_operative_details = OperativeDetailsPanel.new()
	_operative_details.close_requested.connect(_close_operative_details)
	add_child(_operative_details)
	_roster_picker = RosterPicker.new()
	_roster_picker.map_requested.connect(_view_map_during_roster)
	_roster_picker.confirmed.connect(_confirm_roster_screen)
	_roster_picker.operative_inspected.connect(_card_lightbox.show_operative_cards)
	add_child(_roster_picker)
	_equipment_picker = EquipmentPicker.new()
	_equipment_picker.map_requested.connect(_view_map_during_equipment)
	_equipment_picker.confirmed.connect(_confirm_equipment_screen)
	_equipment_picker.equipment_inspected.connect(_show_equipment_details)
	add_child(_equipment_picker)
	_tac_op_picker = TacOpPicker.new()
	_tac_op_picker.map_requested.connect(_view_map_during_tac_op)
	_tac_op_picker.confirmed.connect(_confirm_tac_op)
	_tac_op_picker.tac_op_inspected.connect(_show_tac_op_details)
	add_child(_tac_op_picker)
	_primary_op_picker = PrimaryOpPicker.new()
	_primary_op_picker.map_requested.connect(_view_map_during_primary_op)
	_primary_op_picker.confirmed.connect(_confirm_primary_op)
	_primary_op_picker.tac_op_inspected.connect(_show_primary_op_details)
	add_child(_primary_op_picker)

	for arg in OS.get_cmdline_user_args():
		var arg_s: String = str(arg)
		if arg_s.begins_with("--map="):
			var mid: String = arg_s.substr(6)
			if KTData.selectable_map_ids().has(mid):
				_sel_map_id = mid

	_build_help_modal()
	_build_guard_prompt()
	_build_cuff_picker()
	_strategy_picker = StrategyPicker.new()
	_strategy_picker.map_requested.connect(_view_map_during_strategy)
	_strategy_picker.pass_requested.connect(_pass_strategy_turn)
	_strategy_picker.confirm_requested.connect(_confirm_strategy_end)
	_strategy_picker.card_requested.connect(_choose_strategy_card)
	add_child(_strategy_picker)
	_kasrkin_skill_picker = KasrkinSkillPicker.new()
	_kasrkin_skill_picker.confirmed.connect(_confirm_kasrkin_skills)
	add_child(_kasrkin_skill_picker)
	_scoreboard = BattleScoreboard.new()
	_scoreboard.mission_inspected.connect(func():
		var id := engine.mission()
		_card_lightbox.show_card_items("%d · %s"%[engine.state["season"],engine.mission_title()],[{"title":"规则书原卡","card":KTEngine.Crit.card(engine.state["season"],engine.state["mission_number"])},{"title":"任务介绍","body":KTEngine.Crit.HELP[id]}])
	)
	_scoreboard.close_requested.connect(_close_scoreboard)
	_scoreboard.team_inspected.connect(_open_side_rulebook)
	_scoreboard.tac_op_inspected.connect(_show_tac_op_details)
	_scoreboard.primary_op_inspected.connect(_show_primary_op_details)
	add_child(_scoreboard)
	_build_title_overlay()

	# 4. AI Step Timer
	_ai_timer = Timer.new()
	_ai_timer.one_shot = true
	_ai_timer.wait_time = 0.65
	_ai_timer.timeout.connect(_run_ai_step)
	add_child(_ai_timer)
	_llm_transport = LlmChatTransport.new()
	add_child(_llm_transport)
	_ai_decision_agent = AIDecisionAgent.new(_llm_transport, true)

	_card_lightbox.visibility_changed.connect(func():
		if _card_lightbox.visible:
			move_child(_card_lightbox, get_child_count() - 1)
			if _ai_timer != null:
				_ai_timer.stop()
		else:
			_refresh_all_ui()
	)

	_strip_button_focus_recursive(self)
	if get_tree() != null and not get_tree().node_added.is_connected(_on_tree_node_added):
		get_tree().node_added.connect(_on_tree_node_added)

	resized.connect(_on_viewport_resized)

	engine.start_match(_sel_mode, _sel_human_side, _sel_primary_tactic, _sel_secondary_tactic, _sel_map_id)
	engine.auto_deploy_all()
	_killzone.bind_engine(engine)
	_refresh_all_ui()
	call_deferred("_on_viewport_resized")

	var args := OS.get_cmdline_user_args()
	if args.has("--autotest-screenshots"):
		call_deferred("_run_autotest_screenshot_tour")
	elif args.has("--playtest-ui"):
		call_deferred("_run_playtest_ui")


func _exit_tree() -> void:
	if _ai_decision_agent != null:
		_ai_decision_agent.cancel()
	if get_tree() != null and get_tree().node_added.is_connected(_on_tree_node_added):
		get_tree().node_added.disconnect(_on_tree_node_added)


func _on_tree_node_added(n: Node) -> void:
	if n is BaseButton and not n.has_meta("title_keyboard_focus"):
		(n as Control).focus_mode = Control.FOCUS_NONE


func _strip_button_focus_recursive(root_node: Node) -> void:
	if root_node is BaseButton and not root_node.has_meta("title_keyboard_focus"):
		(root_node as Control).focus_mode = Control.FOCUS_NONE
	for ch in root_node.get_children():
		_strip_button_focus_recursive(ch)


func _is_any_modal_overlay_open() -> bool:
	if _title_overlay != null and _title_overlay.visible:
		return true
	if _dice_modal != null and _dice_modal.visible:
		return true
	if _guard_prompt != null and _guard_prompt.visible:
		return true
	if _cuff_picker != null and _cuff_picker.visible:
		return true
	if _kasrkin_skill_picker != null and _kasrkin_skill_picker.visible:
		return true
	if _battle_team_browser != null and _battle_team_browser.visible:
		return true
	if _scoreboard != null and _scoreboard.visible:
		return true
	if _card_lightbox != null and _card_lightbox.visible:
		return true
	if _operative_details != null and _operative_details.visible:
		return true
	if _roster_picker != null and _roster_picker.visible:
		return true
	if _equipment_picker != null and _equipment_picker.visible:
		return true
	if _tac_op_picker != null and _tac_op_picker.visible:
		return true
	if _primary_op_picker != null and _primary_op_picker.visible:
		return true
	if _help_modal != null and _help_modal.visible:
		return true
	if _settings_modal != null and _settings_modal.visible:
		return true
	return false


var _ai_tac_shown := false


func _show_ai_tac_reveal() -> void:
	if _ai_tac_shown or engine.state.get("mode") != "ai" or not _battle_in_progress:
		return
	var side := "B" if engine.state.human_side == "A" else "A"
	var id := engine.public_tac_op_of(side)
	if id.is_empty() or _is_any_modal_overlay_open() or _rule_dice.visible or not _rule_dice.pending.is_empty():
		return
	var info := KTEngine.tac_op_info(id).duplicate()
	if info.is_empty():
		return
	_ai_tac_shown = true
	info.name = "对手首次揭示战术任务 · 《%s》" % info.name
	_show_tac_op_details(info)


func _process(delta: float) -> void:
	if engine.state.has("t26_events") and not _title_overlay.visible and not _dice_modal.visible and not _rule_dice.visible and _rule_dice.pending.is_empty():
		var prompt := TacDecision.new()
		add_child(prompt)
		prompt.open(engine,_killzone,_refresh_all_ui)
		return
	_show_ai_tac_reveal()
	if _prewarm_delay > 0.0:
		_prewarm_delay -= delta
		if _prewarm_delay <= 0.0 and _ai_decision_agent != null:
			_ai_decision_agent.prewarm(engine)
	if _opponent_thinking != null:
		_opponent_thinking.visible = _top_crest.is_visible_in_tree() and _ai_decision_agent != null \
			and _ai_decision_agent.is_thinking() and engine.is_ai_turn()

	if _title_preview != null and _title_preview.is_visible_in_tree():
		_title_preview.target_yaw_deg += delta * 5.0

	if _phase_toast != null and _phase_toast.visible:
		_phase_toast_timer -= delta
		if _phase_toast_timer <= 0.0:
			_phase_toast.visible = false
		else:
			# Sweep in (first 0.35s): the label slides from the left edge to centre with ease-out.
			var elapsed: float = PHASE_TOAST_DUR - _phase_toast_timer
			var sweep: float = clampf(elapsed / 0.35, 0.0, 1.0)
			var ease_s: float = 1.0 - pow(1.0 - sweep, 3.0)
			var vpw: float = get_viewport_rect().size.x
			_phase_toast_lbl.position.x = lerpf(-vpw * 0.6, 0.0, ease_s)
			_phase_toast.modulate.a = minf(clampf(_phase_toast_timer / 0.45, 0.0, 1.0), clampf(elapsed / 0.15, 0.0, 1.0))


func _on_viewport_resized() -> void:
	var vp := get_viewport_rect().size
	if vp.x < 100 or vp.y < 100:
		vp = Vector2(1600, 960)
	if _title_overlay == null or not _title_overlay.visible:
		if _killzone.is_camera_default_isometric():
			var avail := Rect2(450.0, 84.0, maxf(640.0, vp.x - 478.0), maxf(420.0, vp.y - 232.0))
			_killzone.fit_board_to_rect(avail, true)
		else:
			_killzone.refresh_projection_only()
		if _dice_modal != null and _dice_modal.visible:
			_dice_modal.snap_entrance_for_capture()
		if _skill_tooltip != null and _skill_tooltip.visible:
			_hide_skill_tooltip()


func _unhandled_input(event: InputEvent) -> void:
	if _title_overlay != null and _title_overlay.visible:
		if _deploy_in_progress:
			return
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			if _settings_modal != null and _settings_modal.visible:
				_settings_modal.hide()
			elif _card_lightbox.visible:
				_card_lightbox.hide()
			elif _title_page == "missions":
				_show_title_page(_mission_back)
			elif _title_page == "setup":
				_back_from_title_setup()
			elif _title_page == "pick_teams":
				_show_title_page(_team_back_page)
			else:
				_show_title_page("home")
			accept_event()
		return
	if _battle_team_browser != null and _battle_team_browser.visible:
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			if _card_lightbox.visible:
				_card_lightbox.hide()
			else:
				_close_battle_team_browser()
		accept_event()
		return
	if _dice_modal != null and _dice_modal.is_viewing_map():
		return
	if _operative_details != null and _operative_details.visible:
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			_close_operative_details()
		accept_event()
		return
	if _scoreboard != null and _scoreboard.visible and not _card_lightbox.visible:
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			_close_scoreboard()
		accept_event()
		return
	if _cuff_picker != null and _cuff_picker.visible:
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			_close_cuff_picker()
		accept_event()
		return
	if _kasrkin_skill_picker != null and _kasrkin_skill_picker.visible:
		if event is InputEventKey and event.pressed and not event.echo:
			match event.keycode:
				KEY_ESCAPE:
					_kasrkin_skill_picker.hide()
				KEY_SPACE:
					_kasrkin_skill_picker.confirm_selection()
		accept_event()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_Z:
		var modal_block: bool = (_settings_modal != null and _settings_modal.visible) or (_help_modal != null and _help_modal.visible) or (_card_lightbox != null and _card_lightbox.visible)
		modal_block = modal_block or _primary_op_picker.visible
		if not modal_block:
			if engine.is_ai_turn():
				accept_event()
				_notify_illegal_click("敌方回合中无法撤回")
				return
			if _can_human_undo():
				accept_event()
				_on_undo_pressed()
				return
	if _dice_modal != null and _dice_modal.visible:
		return
	if _settings_modal != null and _settings_modal.visible:
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			_settings_modal.visible = false
			accept_event()
			_refresh_all_ui()
		return
	if _help_modal != null and _help_modal.visible:
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			_help_modal.visible = false
			accept_event()
			_refresh_all_ui()
		return
	if _card_lightbox != null and _card_lightbox.visible:
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			_card_lightbox.hide()
			accept_event()
		return
	if _primary_op_picker.visible:
		if event is InputEventKey and event.pressed and not event.echo:
			match event.keycode:
				KEY_ESCAPE:
					_view_map_during_primary_op()
				KEY_SPACE:
					_confirm_primary_op()
		accept_event()
		return
	if _strategy_picker != null and _strategy_picker.visible:
		if event is InputEventKey and event.pressed and not event.echo:
			match event.keycode:
				KEY_ESCAPE:
					_view_map_during_strategy()
				KEY_SPACE:
					if engine.strategy_end_pending():
						_confirm_strategy_end()
					else:
						_pass_strategy_turn()
				KEY_Z:
					if engine.strategy_end_pending() and _can_human_undo():
						_on_undo_pressed()
		accept_event()
		return
	if _roster_picker.visible and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		accept_event()
		_view_map_during_roster()
		return
	if _equipment_picker.visible and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		accept_event()
		_view_map_during_equipment()
		return
	if _tac_op_picker.visible and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		accept_event()
		_view_map_during_tac_op()
		return
	if engine.has_guard_interrupt():
		return

	if event is InputEventKey and event.pressed and not event.echo:
		var kc: int = event.keycode
		if kc == KEY_ESCAPE:
			if _killzone != null and _killzone.interaction_mode != "idle":
				accept_event()
				_killzone.clear_interaction()
				_hide_skill_tooltip()
				_refresh_all_ui()
				return
			if _enemy_inspection.visible:
				accept_event()
				_close_enemy_inspection()
				return
		elif kc == KEY_F:
			if _killzone != null and not engine.state.is_empty():
				accept_event()
				_killzone.reset_isometric_view(false)
				return
		elif kc == KEY_F1:
			accept_event()
			if _ai_timer != null:
				_ai_timer.stop()
			_open_side_rulebook("A")
			return
		elif kc == KEY_F2:
			accept_event()
			if _ai_timer != null:
				_ai_timer.stop()
			_open_side_rulebook("B")
			return

		if kc == KEY_SPACE and _strategy_on_map and engine.state.get("phase") == "STRATEGY" and engine.is_ai_turn():
			accept_event()
			_reopen_strategy()
			return
		if engine.state.is_empty() or engine.is_ai_turn():
			return
		if _enemy_inspection.visible and kc in [KEY_SPACE, KEY_C, KEY_TAB] and engine.state["phase"] == "FIREFIGHT":
			accept_event()
			return

		if kc == KEY_SPACE and _needs_hotseat_curtain():
			accept_event()
			_ack_hotseat_curtain()
			return

		var phase: String = str(engine.state["phase"])
		if kc in [KEY_Q, KEY_E] and phase == "EQDEPLOY" and _killzone.can_rotate_equipment():
			accept_event()
			_killzone.eq_deploy_rot = not _killzone.eq_deploy_rot
			return
		if kc == KEY_SPACE:
			if phase == "DROPZONE":
				accept_event()
				engine.choose_drop_zone(false)
				_refresh_all_ui()
				return
			elif phase in ["SELECT", "ROSTER_REVEAL"]:
				accept_event()
				if _roster_on_map:
					_reopen_roster()
				else:
					_confirm_roster_screen()
				return
			elif phase in ["EQUIP", "EQUIPMENT_REVEAL"]:
				accept_event()
				if _equip_on_map:
					_reopen_equipment()
				else:
					_confirm_equipment_screen()
				return
			elif phase == "TACOP":
				accept_event()
				if _tac_on_map:
					_reopen_tac_op()
				else:
					_confirm_tac_op()
				return
			elif phase == "INITIATIVE":
				accept_event()
				KTSfx.play("phase_horn", -5.0, 0.03)
				_roll_or_resume_initiative()
				return
			elif phase == "STRATEGY" and engine.needs_primary_op(str(engine.state["turn_side"])):
				accept_event()
				_reopen_primary_op()
				return
			elif phase == "STRATEGY":
				accept_event()
				_reopen_strategy()
				return
			elif phase == "FIREFIGHT" and not str(engine.state["active_op_uid"]).is_empty():
				accept_event()
				_end_human_activation()
				return

		if phase == "FIREFIGHT" and not str(engine.state["active_op_uid"]).is_empty():
			var aop: Dictionary = engine.get_op(str(engine.state["active_op_uid"]))
			if kc == KEY_TAB and not aop.is_empty():
				accept_event()
				KTSfx.play("card_lift", -5.0, 0.04)
				_card_lightbox.show_operative_cards(aop)
				return
			if kc == KEY_C and not aop.is_empty() and not _hero_order_btn.disabled:
				accept_event()
				KTSfx.play("order_servo", -4.0, 0.04)
				_on_order_button_pressed()
				return
			if _active_hotbar_slots.has(kc):
				var slot: KTWidgets.SkillSlot = _active_hotbar_slots[kc]
				if slot != null and not slot.disabled:
					accept_event()
					slot._press_t = 1.0
					KTSfx.play("ui_click", -3.5, 0.04)
					slot.triggered.emit()
					return


# ==============================================================================
# FLOATING VIDEO-GAME HUD CONSTRUCTION
# ==============================================================================

## Compact match score and a shortcut to the full score breakdown.
func _build_top_broadcast_crest() -> void:
	_top_crest = PanelContainer.new()
	_top_crest.anchor_left = 0.5
	_top_crest.anchor_right = 0.5
	_top_crest.offset_left = -370.0
	_top_crest.offset_right = 370.0
	_top_crest.offset_top = 6.0
	_top_crest.offset_bottom = 72.0
	_top_crest.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_top_crest.add_theme_stylebox_override("panel", KTTheme.panel("floating", KTTheme.COL_BRASS))
	add_child(_top_crest)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	_top_crest.add_child(row)
	row.add_child(_build_top_team("A", KTTheme.COL_IMPERIAL))

	_expand_scoreboard_btn = Button.new()
	_expand_scoreboard_btn.name = "ExpandScoreboard"
	_expand_scoreboard_btn.text = "展开"
	_expand_scoreboard_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	KTTheme.apply_accent_button(_expand_scoreboard_btn, KTTheme.COL_BRASS)
	_expand_scoreboard_btn.pressed.connect(_open_scoreboard)
	row.add_child(_expand_scoreboard_btn)
	row.add_child(_build_top_team("B", KTTheme.COL_NURGLE))

	_opponent_thinking = PanelContainer.new()
	_opponent_thinking.name = "OpponentThinking"
	_opponent_thinking.anchor_left = 0.5
	_opponent_thinking.anchor_right = 0.5
	_opponent_thinking.offset_left = -104.0
	_opponent_thinking.offset_right = 104.0
	_opponent_thinking.offset_bottom = 32.0
	_opponent_thinking.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_opponent_thinking.add_theme_stylebox_override("panel", KTTheme.make_panel_style(
		Color(0.03, 0.04, 0.06, 0.94), KTTheme.COL_BRASS_DIM, 4, 1, 5))
	var status := _top_score_label("OpponentThinkingText", 15, KTTheme.COL_GOLD_BRIGHT)
	status.text = "对手正在思考中"
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_opponent_thinking.add_child(status)
	_opponent_thinking.hide()
	add_child(_opponent_thinking)
	_top_crest.resized.connect(_place_opponent_thinking)
	_place_opponent_thinking()


func _place_opponent_thinking() -> void:
	_opponent_thinking.position.y = _top_crest.get_rect().end.y + 6.0


func _build_top_team(side: String, accent: Color) -> HBoxContainer:
	var left := side == "A"
	var panel := HBoxContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_constant_override("separation", 10)

	var crest := _make_crest_button(accent, _open_side_rulebook.bind(side))
	var badge := TeamBadge.new()
	badge.name = "TopBadge" + side
	crest.add_child(badge)
	badge.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	badge.offset_left = 3
	badge.offset_top = 3
	badge.offset_right = -3
	badge.offset_bottom = -3

	var readout := VBoxContainer.new()
	readout.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	readout.alignment = BoxContainer.ALIGNMENT_CENTER
	readout.add_theme_constant_override("separation", 0)
	var team_name := _top_score_label("TopTeam" + side, 19, accent.lightened(0.40))
	team_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if left else HORIZONTAL_ALIGNMENT_RIGHT
	team_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	team_name.mouse_filter = Control.MOUSE_FILTER_STOP
	team_name.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	team_name.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			team_name.accept_event()
			_open_side_rulebook(side))
	readout.add_child(team_name)

	var scores := HBoxContainer.new()
	scores.alignment = BoxContainer.ALIGNMENT_BEGIN if left else BoxContainer.ALIGNMENT_END
	scores.add_theme_constant_override("separation", 14)
	readout.add_child(scores)
	var vp := _top_score_label("TopVp" + side, 18, KTTheme.COL_GOLD_BRIGHT)
	var cp := _top_score_label("TopCp" + side, 18, KTTheme.COL_TEXT)
	scores.add_child(vp)
	scores.add_child(cp)

	panel.add_child(crest if left else readout)
	panel.add_child(readout if left else crest)
	_top_teams[side] = {"crest": crest, "badge": badge, "name": team_name, "vp": vp, "cp": cp}
	return panel


func _top_score_label(node_name: String, font_size: int, tint: Color) -> Label:
	var label := Label.new()
	label.name = node_name
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	return label


func _open_scoreboard() -> void:
	if engine.state.is_empty() or not engine.state.has("start_counts"):
		return
	var side: String = engine.state.get("human_side", "A")
	if engine.state.get("mode") == "hotseat":
		side = "" if _needs_hotseat_curtain() else str(engine.state.get("turn_side", "A"))
	_scoreboard.render(engine, side)
	move_child(_scoreboard, get_child_count() - 1)
	_scoreboard.show()
	_ai_timer.stop()


func _close_scoreboard() -> void:
	_scoreboard.hide()
	_refresh_all_ui()


func _make_crest_button(accent: Color, on_press: Callable) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(50, 49)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.flat = true
	b.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	b.add_theme_stylebox_override("hover", KTTheme.make_btn_style(Color(accent.r * 0.25, accent.g * 0.25, accent.b * 0.25, 0.9), accent, 6, 2, 2, true))
	b.add_theme_stylebox_override("pressed", KTTheme.make_btn_style(Color(accent.r * 0.4, accent.g * 0.4, accent.b * 0.4, 1.0), accent, 6, 2, 2, true))
	KTWidgets.attach_button_juice(b, 1.1, "card_lift")
	b.pressed.connect(on_press)
	return b


func _open_side_rulebook(side: String) -> void:
	if _battle_team_browser == null:
		_battle_team_browser = _make_team_tablet(true, self)
		_battle_team_browser.name = "BattleTeamBrowser"
		_battle_team_browser.z_index = 110
		_battle_team_browser.mouse_filter = Control.MOUSE_FILTER_STOP
		_battle_team_browser.mouse_force_pass_scroll_events = false
		_battle_team_browser.back_requested.connect(_close_battle_team_browser)
	_ai_timer.stop()
	move_child(_battle_team_browser, get_child_count() - 1)
	_battle_team_browser.browse_team(engine.state.sides[side].team_id)
	_battle_team_browser.show()


func _close_battle_team_browser() -> void:
	_battle_team_browser.hide()
	_refresh_all_ui()


func _build_sys_micro_toolbar() -> void:
	_sys_bar = PanelContainer.new()
	_sys_bar.anchor_left = 1.0
	_sys_bar.anchor_right = 1.0
	_sys_bar.anchor_top = 0.0
	_sys_bar.anchor_bottom = 0.0
	_sys_bar.offset_left = -342.0
	_sys_bar.offset_right = -8.0
	_sys_bar.offset_top = 8.0
	_sys_bar.offset_bottom = 44.0
	_sys_bar.add_theme_stylebox_override("panel", KTTheme.panel("tag"))
	add_child(_sys_bar)

	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_END
	hb.add_theme_constant_override("separation", 4)
	_sys_bar.add_child(hb)

	# Icon-only system buttons. Camera orbit lives on Q/E + right-drag; the two orbit buttons stay for
	# mouse-only players but as glyphs. Everything is 28px tall so the strip reads as one quiet row.
	var specs: Array[Dictionary] = [
		{"t": "⟲", "ico": "sys_orbit_left", "tip": "左旋视角 [Q / 右键拖拽]", "cb": func(): _killzone.orbit_by(-35.0)},
		{"t": "◈", "ico": "sys_cam_iso", "tip": "等距俯视 [F]", "cb": func(): _killzone.set_camera_angle_preset("iso")},
		{"t": "◢", "ico": "sys_cam_low", "tip": "低角特写", "cb": func(): _killzone.set_camera_angle_preset("low")},
		{"t": "⟳", "ico": "sys_orbit_right", "tip": "右旋视角 [E]", "cb": func(): _killzone.orbit_by(35.0)},
		{"t": "↶", "ico": "sys_undo", "tip": "撤回上一步 [Z]", "cb": _on_undo_pressed, "undo": true},
		{"t": "≣", "ico": "sys_log", "tip": "战报", "cb": func(): _log_drawer.visible = not _log_drawer.visible},
		{"t": "?", "ico": "sys_help", "tip": "热键与规则指南", "cb": func():
			if _ai_timer != null:
				_ai_timer.stop()
			_help_modal.visible = true
			move_child(_help_modal, get_child_count() - 1)},
		{"t": "⚙", "ico": "sys_settings", "tip": "设置", "cb": func(): _open_settings()},
		{"t": "☰", "ico": "sys_menu", "tip": "返回主菜单", "cb": _return_to_main_menu},
	]
	for sp in specs:
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		var ico_tex := KTTheme.kit_tex_scaled(str(sp["ico"]), 20)
		if ico_tex != null:
			b.icon = ico_tex
			b.expand_icon = false
			b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
			b.add_theme_color_override("icon_normal_color", Color(0.88, 0.90, 0.95))
			b.add_theme_color_override("icon_hover_color", KTTheme.COL_GOLD_BRIGHT)
		else:
			b.text = str(sp["t"])
			b.add_theme_font_size_override("font_size", 14)
		b.tooltip_text = str(sp["tip"])
		b.custom_minimum_size = Vector2(30, 28)
		var kb := KTTheme.kit_button("normal", 5, 3)
		b.add_theme_stylebox_override("normal", kb if kb != null else KTTheme.make_btn_style(Color(0.08, 0.09, 0.12, 0.85), Color(KTTheme.COL_BRASS.r, KTTheme.COL_BRASS.g, KTTheme.COL_BRASS.b, 0.45), 5, 6, 3))
		KTWidgets.attach_button_juice(b, 1.1)
		var cb_fn: Callable = sp["cb"]
		b.pressed.connect(cb_fn)
		hb.add_child(b)
		if bool(sp.get("undo", false)):
			_undo_btn = b
			_undo_btn.gui_input.connect(func(ev: InputEvent):
				if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT and engine.is_ai_turn():
					_notify_illegal_click("敌方回合中无法撤回")
			)


## Guidance line: sits just under the top strip, no border, fades in only when the text changes
## and then settles to ~70% so it reads as a whisper rather than a second header.
func _build_tactical_pill() -> void:
	_tactical_pill = PanelContainer.new()
	_tactical_pill.anchor_left = 0.5
	_tactical_pill.anchor_right = 0.5
	_tactical_pill.anchor_top = 0.0
	_tactical_pill.anchor_bottom = 0.0
	_tactical_pill.offset_left = -330.0
	_tactical_pill.offset_right = 330.0
	_tactical_pill.offset_top = 52.0
	_tactical_pill.offset_bottom = 76.0
	_tactical_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tactical_pill.add_theme_stylebox_override("panel", KTTheme.panel("tag"))
	add_child(_tactical_pill)
	_tactical_pill.hide()

	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", 12)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tactical_pill.add_child(hb)

	_guide_lbl = Label.new()
	_guide_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_guide_lbl.add_theme_font_size_override("font_size", KTTheme.FS_CAPTION)
	_guide_lbl.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT.lerp(KTTheme.COL_TEXT, 0.35))
	hb.add_child(_guide_lbl)

	_hover_lbl = Label.new()
	_hover_lbl.add_theme_font_size_override("font_size", 12)
	_hover_lbl.add_theme_color_override("font_color", KTTheme.COL_EMERALD.lightened(0.25))
	_hover_lbl.visible = false
	hb.add_child(_hover_lbl)


func _build_edge_squad_medallions() -> void:
	_hero_overview = PanelContainer.new()
	_hero_overview.name = "FriendlyRoster"
	_hero_overview.offset_left = 14.0
	_hero_overview.offset_right = 254.0
	_hero_overview.offset_top = 82.0
	_hero_overview.add_theme_stylebox_override("panel", KTTheme.panel("floating", KTTheme.COL_BRASS))
	_hero_overview.hide()
	add_child(_hero_overview)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	_hero_overview.add_child(body)
	_left_squad_box = VBoxContainer.new()
	_right_squad_box = VBoxContainer.new()
	for roster: VBoxContainer in [_left_squad_box, _right_squad_box]:
		roster.mouse_filter = Control.MOUSE_FILTER_IGNORE
		body.add_child(roster)

	_overview_activation = HFlowContainer.new()
	_overview_activation.add_theme_constant_override("h_separation", 6)
	body.add_child(_overview_activation)
	_hero_activate_conceal = _add_status_button(_overview_activation, "隐匿激活", KTTheme.COL_IMPERIAL, _activate_status_operative.bind("conceal"))
	_hero_activate_engage = _add_status_button(_overview_activation, "交战激活", KTTheme.COL_BRASS, _activate_status_operative.bind("engage"))
	_hero_pass_reaction = _add_status_button(_overview_activation, "放弃反应", KTTheme.COL_MUTED, _pass_status_reaction)


func _operative_status_label(caption: String, font_size: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = caption
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	return label


func _build_hero_unit_console() -> void:
	_hero_panel = PanelContainer.new()
	_hero_panel.name = "OperativeStatus"
	_hero_panel.offset_left = 14.0
	_hero_panel.offset_right = 442.0
	_hero_panel.offset_top = 82.0
	_hero_panel.add_theme_stylebox_override("panel", KTTheme.panel("floating", KTTheme.COL_BRASS))
	_hero_panel.hide()
	add_child(_hero_panel)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	_hero_panel.add_child(hb)
	var port_frame := PanelContainer.new()
	port_frame.custom_minimum_size = Vector2(104, 128)
	port_frame.add_theme_stylebox_override("panel",
		KTTheme.make_panel_style(Color(0.06, 0.08, 0.12, 0.96), KTTheme.COL_BRASS, 8, 1, 3))
	hb.add_child(port_frame)
	_hero_portrait = TextureRect.new()
	_hero_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_hero_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	port_frame.add_child(_hero_portrait)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 6)
	hb.add_child(body)
	var headline := HBoxContainer.new()
	headline.add_theme_constant_override("separation", 6)
	body.add_child(headline)
	_hero_name_lbl = _operative_status_label("", KTTheme.FS_HEADING, KTTheme.COL_GOLD_BRIGHT)
	_hero_name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hero_name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	headline.add_child(_hero_name_lbl)
	_hero_activation_status = _operative_status_label("", 13, KTTheme.COL_GOLD_BRIGHT)
	_hero_activation_status.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	headline.add_child(_hero_activation_status)

	var health := HBoxContainer.new()
	health.add_theme_constant_override("separation", 8)
	body.add_child(health)
	_hero_hp_bar = KTWidgets.TraumaBar.new(14, 14, KTTheme.COL_EMERALD)
	_hero_hp_bar.custom_minimum_size.y = 11
	_hero_hp_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hero_hp_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	health.add_child(_hero_hp_bar)
	_hero_hp_lbl = _operative_status_label("", 14, KTTheme.COL_EMERALD.lightened(0.20))
	health.add_child(_hero_hp_lbl)
	_hero_stat_lbl = _operative_status_label("", 13, KTTheme.COL_TEXT)
	body.add_child(_hero_stat_lbl)

	_hero_carried_lbl = _operative_status_label("", 13, KTTheme.COL_GOLD_BRIGHT)
	_hero_carried_lbl.name = "OperativeMarkers"
	_hero_carried_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_hero_carried_lbl)
	_hero_effects_lbl = _operative_status_label("", 13, KTTheme.COL_TEXT)
	OperativeDetailsPanel.style_effects(_hero_effects_lbl)
	_hero_effects_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_hero_effects_lbl)

	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 6)
	body.add_child(tools)
	var details := Button.new()
	details.name = "OperativeDetails"
	details.text = "详细信息"
	details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	details.add_theme_font_size_override("font_size", 12)
	KTTheme.apply_accent_button(details, KTTheme.COL_BRASS)
	details.pressed.connect(_open_operative_details)
	tools.add_child(details)
	_hero_card_btn = Button.new()
	_hero_card_btn.text = "原卡 [Tab]"
	_hero_card_btn.icon = KTTheme.kit_tex_scaled("icon_card", 16)
	_hero_card_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hero_card_btn.add_theme_font_size_override("font_size", 12)
	KTTheme.apply_accent_button(_hero_card_btn, KTTheme.COL_BRASS)
	KTWidgets.attach_button_juice(_hero_card_btn, 1.05, "card_lift")
	_hero_card_btn.pressed.connect(func():
		var op := engine.get_op(_hero_uid)
		if not op.is_empty():
			_card_lightbox.show_operative_cards(op)
	)
	tools.add_child(_hero_card_btn)


func _open_operative_details(uid := "") -> void:
	if _is_any_modal_overlay_open():
		return
	var op := engine.get_op(_hero_uid if uid.is_empty() else uid)
	if op.is_empty():
		return
	_hide_skill_tooltip()
	_ai_timer.stop()
	move_child(_operative_details, get_child_count() - 1)
	_operative_details.show_for(op, engine.state["sides"][op["side"]]["name"], _operative_activation_status(op),
		_operative_carried_text(op), " · ".join(_operative_active_effects(op)))


func _close_operative_details() -> void:
	_operative_details.hide()
	_refresh_all_ui()


func _build_enemy_inspection() -> void:
	_enemy_inspection = PanelContainer.new()
	_enemy_inspection.name = "EnemyOperativeStatus"
	_enemy_inspection.anchor_top = 1.0
	_enemy_inspection.anchor_bottom = 1.0
	_enemy_inspection.offset_left = 14.0
	_enemy_inspection.offset_right = 416.0
	_enemy_inspection.offset_top = -136.0
	_enemy_inspection.offset_bottom = -12.0
	_enemy_inspection.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_enemy_inspection.add_theme_stylebox_override("panel",
		KTTheme.make_panel_style(Color("#14171e"), KTTheme.COL_CRIMSON, 8, 2, 10))
	_enemy_inspection.hide()
	add_child(_enemy_inspection)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_enemy_inspection.add_child(row)
	_enemy_portrait = TextureRect.new()
	_enemy_portrait.custom_minimum_size = Vector2(92, 92)
	_enemy_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_enemy_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(_enemy_portrait)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(body)
	_enemy_name = _operative_status_label("", 19, KTTheme.COL_GOLD_BRIGHT)
	_enemy_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_enemy_name)
	_enemy_readout = _operative_status_label("", 13, KTTheme.COL_TEXT)
	body.add_child(_enemy_readout)
	_enemy_stats = _operative_status_label("", 13, KTTheme.COL_MUTED)
	body.add_child(_enemy_stats)

	var buttons := HFlowContainer.new()
	buttons.add_theme_constant_override("h_separation", 6)
	body.add_child(buttons)
	var details := _add_status_button(buttons, "详细信息", KTTheme.COL_BRASS,
		func(): _open_operative_details(_inspected_enemy_uid))
	details.name = "EnemyOperativeDetails"
	_add_status_button(buttons, "返回 [Esc]", KTTheme.COL_MUTED, _close_enemy_inspection)


func _close_enemy_inspection() -> void:
	_inspected_enemy_uid = ""
	_refresh_all_ui()


func _add_status_button(row: HFlowContainer, title: String, tint: Color, callback: Callable) -> Button:
	var button := Button.new()
	button.text = title
	button.add_theme_font_size_override("font_size", 12)
	KTTheme.apply_accent_button(button, tint)
	button.pressed.connect(callback)
	row.add_child(button)
	return button


const TacDecision := preload("res://src/ui/kt_tac_decision.gd")
const T26 := preload("res://src/core/kt_tac_2026.gd")
const LD := preload("res://src/core/kt_legion.gd")


func _activate_status_operative(order: String) -> void:
	var uid: String = _killzone.selected_uid
	var op := engine.get_op(uid)
	if op.is_empty() or engine.is_ai_turn() or not engine.can_operative_be_selected_for_turn(op)["ok"]:
		return
	_killzone.focus_on_operative(uid)
	_activate_local_operative(uid, order)


func _pass_status_reaction() -> void:
	var side: String = engine.state["turn_side"]
	if engine.state["phase"] != "FIREFIGHT" or engine.is_ai_turn() or not engine.state["active_op_uid"].is_empty() or engine.count_ready_operatives(side) != 0 or engine.has_guard_interrupt():
		return
	engine.push_undo()
	engine.pass_counteract(side)
	_refresh_all_ui()


func _on_order_button_pressed() -> void:
	if not _has_local_active_operative(_hero_uid):
		return
	var op := engine.get_op(_hero_uid)
	if engine.is_auspex_tracking_window(op):
		var result := engine.use_firefight_ploy(op["side"], "auspex_tracking", _hero_uid)
		if not result["ok"]:
			_notify_illegal_click(result["msg"], op["pos"])
			return
	elif not engine.state["active_is_counteract"] and op["actions_taken"].is_empty():
		engine.set_active_order("engage" if op["order"] == "conceal" else "conceal")
	else:
		return
	_killzone.clear_interaction()
	_refresh_all_ui()


func _build_skill_hotbar() -> void:
	_skill_bar_panel = PanelContainer.new()
	_skill_bar_panel.name = "ActionDock"
	_skill_bar_panel.anchor_left = 0.0
	_skill_bar_panel.anchor_right = 1.0
	_skill_bar_panel.anchor_top = 1.0
	_skill_bar_panel.anchor_bottom = 1.0
	_skill_bar_panel.offset_left = 14.0
	_skill_bar_panel.offset_right = -14.0
	_skill_bar_panel.offset_top = -166.0
	_skill_bar_panel.offset_bottom = -12.0
	_skill_bar_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_skill_bar_panel.visible = false
	_skill_bar_panel.add_theme_stylebox_override("panel",
		KTTheme.make_panel_style(Color("#14171e"), KTTheme.COL_BRASS, 8, 2, 9, true))
	add_child(_skill_bar_panel)

	_skill_bar_hb = HBoxContainer.new()
	_skill_bar_hb.add_theme_constant_override("separation", 8)
	_skill_bar_panel.add_child(_skill_bar_hb)
	var portrait_panel := PanelContainer.new()
	portrait_panel.custom_minimum_size.x = 116
	portrait_panel.add_theme_stylebox_override("panel",
		KTTheme.make_panel_style(Color("#20252f"), KTTheme.COL_BRASS_DIM, 6, 1, 6))
	_skill_bar_hb.add_child(portrait_panel)
	var portrait_column := VBoxContainer.new()
	portrait_column.alignment = BoxContainer.ALIGNMENT_CENTER
	portrait_panel.add_child(portrait_column)
	_action_portrait = TextureRect.new()
	_action_portrait.name = "ActionPortrait"
	_action_portrait.custom_minimum_size = Vector2(98, 94)
	_action_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_action_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait_column.add_child(_action_portrait)
	_action_name = Label.new()
	_action_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_action_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_action_name.add_theme_font_size_override("font_size", 13)
	portrait_column.add_child(_action_name)
	_action_ap = ApDiamondStrip.new()
	_action_ap.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	portrait_column.add_child(_action_ap)
	_hero_order_btn = Button.new()
	_hero_order_btn.name = "ActionStance"
	_hero_order_btn.focus_mode = Control.FOCUS_NONE
	_hero_order_btn.expand_icon = true
	_hero_order_btn.add_theme_constant_override("icon_max_width", 20)
	_hero_order_btn.add_theme_font_size_override("font_size", 12)
	KTWidgets.attach_button_juice(_hero_order_btn, 1.04, "order_servo")
	_hero_order_btn.pressed.connect(_on_order_button_pressed)
	portrait_column.add_child(_hero_order_btn)

	_add_action_group("movement", "MovementActions", "移动行动", 5, KTTheme.COL_IMPERIAL)
	_add_action_group("combat", "CombatActions", "战斗行动", 4, KTTheme.COL_CRIMSON)
	_add_action_group("mission", "MissionActions", "任务行动", 4, KTTheme.COL_BRASS)
	_add_action_group("other", "OtherActions", "其他行动", 3, KTTheme.COL_VIOLET)
	_skill_bar_panel.minimum_size_changed.connect(_layout_action_dock)


func _add_action_group(id: String, node_name: String, caption: String, columns: int, tint: Color) -> void:
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = columns * 74 + (columns - 1) * 4 + 12
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", KTTheme.make_panel_style(Color("#1c2029"), tint.darkened(0.40), 5, 1, 6))
	_skill_bar_hb.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 5)
	panel.add_child(column)
	var title := Label.new()
	title.text = caption
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", tint.lightened(0.32))
	column.add_child(title)
	var grid := GridContainer.new()
	grid.name = node_name
	grid.columns = columns
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 5)
	column.add_child(grid)
	_action_groups[id] = grid


func get_hotbar_slots() -> Array[KTWidgets.SkillSlot]:
	var slots: Array[KTWidgets.SkillSlot] = []
	for grid: GridContainer in _action_groups.values():
		for slot: KTWidgets.SkillSlot in grid.get_children():
			slots.append(slot)
	return slots


func _build_weapon_cards_strip() -> void:
	_weapon_strip = PanelContainer.new()
	_weapon_strip.anchor_right = 1.0
	_weapon_strip.anchor_top = 1.0
	_weapon_strip.anchor_bottom = 1.0
	_weapon_strip.offset_left = 140.0
	_weapon_strip.offset_right = -14.0
	_weapon_strip.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_weapon_strip.visible = false
	_weapon_strip.add_theme_stylebox_override("panel", KTTheme.panel("floating", KTTheme.COL_CRIMSON))
	add_child(_weapon_strip)

	_weapon_hb = HBoxContainer.new()
	_weapon_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	_weapon_hb.add_theme_constant_override("separation", 8)
	_weapon_strip.add_child(_weapon_hb)
	_weapon_strip.minimum_size_changed.connect(_layout_action_dock)
	_layout_action_dock()


func _layout_action_dock() -> void:
	var dock_top := -12.0 - maxf(154.0, _skill_bar_panel.get_combined_minimum_size().y)
	_skill_bar_panel.offset_top = dock_top
	if _weapon_strip != null:
		var drawer_bottom := dock_top - 8.0
		_weapon_strip.offset_bottom = drawer_bottom
		_weapon_strip.offset_top = drawer_bottom - maxf(92.0, _weapon_strip.get_combined_minimum_size().y)


func _build_context_stage() -> void:
	_context_stage = Control.new()
	_context_stage.anchor_left = 0.5
	_context_stage.anchor_right = 0.5
	_context_stage.anchor_top = 1.0
	_context_stage.anchor_bottom = 1.0
	_context_stage.offset_left = -630.0
	_context_stage.offset_right = 630.0
	_context_stage.offset_top = -176.0
	_context_stage.offset_bottom = -12.0
	_context_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_context_stage)

	_context_hb = HBoxContainer.new()
	_context_hb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_context_hb.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_context_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	_context_hb.add_theme_constant_override("separation", 10)
	_context_hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_context_stage.add_child(_context_hb)


func _build_skill_tooltip() -> void:
	_skill_tooltip = PanelContainer.new()
	_skill_tooltip.visible = false
	_skill_tooltip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_skill_tooltip.z_index = 50
	_skill_tooltip.custom_minimum_size = Vector2(268, 76)
	_skill_tooltip.add_theme_stylebox_override(
		"panel",
		KTTheme.make_panel_style(Color(0.025, 0.034, 0.056, 0.97), KTTheme.COL_GOLD_BRIGHT, 9, 2, 10, true)
	)
	add_child(_skill_tooltip)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_skill_tooltip.add_child(vb)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 8)
	vb.add_child(hdr)

	_tip_title_lbl = Label.new()
	_tip_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tip_title_lbl.add_theme_font_size_override("font_size", 14)
	_tip_title_lbl.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
	hdr.add_child(_tip_title_lbl)

	_tip_meta_lbl = Label.new()
	_tip_meta_lbl.add_theme_font_size_override("font_size", 11)
	_tip_meta_lbl.add_theme_color_override("font_color", KTTheme.COL_EMERALD.lightened(0.25))
	hdr.add_child(_tip_meta_lbl)

	_tip_desc_lbl = Label.new()
	_tip_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tip_desc_lbl.custom_minimum_size = Vector2(248, 0)
	_tip_desc_lbl.add_theme_font_size_override("font_size", 12)
	_tip_desc_lbl.add_theme_color_override("font_color", KTTheme.COL_TEXT)
	vb.add_child(_tip_desc_lbl)

	# Rule keywords mentioned in the description, as glossary chips
	_tip_rules_flow = HFlowContainer.new()
	_tip_rules_flow.add_theme_constant_override("h_separation", 4)
	_tip_rules_flow.add_theme_constant_override("v_separation", 3)
	vb.add_child(_tip_rules_flow)


var _tip_rules_flow: HFlowContainer

func _show_skill_tooltip(slot: KTWidgets.SkillSlot) -> void:
	if _skill_tooltip == null or slot == null:
		return
	_tip_title_lbl.text = slot.full_title
	if slot.hotkey_str.is_empty():
		_tip_meta_lbl.text = "%d AP" % slot.ap_cost
	else:
		_tip_meta_lbl.text = "[%s] · %d AP" % [slot.hotkey_str, slot.ap_cost] if slot.ap_cost > 0 else "[%s]" % slot.hotkey_str
	_tip_desc_lbl.text = slot.desc_text
	for c in _tip_rules_flow.get_children():
		c.queue_free()
	var found := KTGlossary.find_in_text(slot.full_title + " " + slot.desc_text)
	_tip_rules_flow.visible = not found.is_empty()
	for e in found:
		var chip := KTRuleChip.new()
		chip.setup(str(e["name"]), Color(0, 0, 0, 0), 11)
		_tip_rules_flow.add_child(chip)
	# The tooltip itself must accept the mouse so chips inside it can be hovered/clicked
	_skill_tooltip.mouse_filter = Control.MOUSE_FILTER_PASS if not found.is_empty() else Control.MOUSE_FILTER_IGNORE
	_skill_tooltip.reset_size()
	_skill_tooltip.visible = true
	var gp: Vector2 = slot.global_position
	var tw: float = maxf(268.0, _skill_tooltip.size.x)
	var th: float = maxf(78.0, _skill_tooltip.size.y)
	var vp: Vector2 = get_viewport_rect().size
	var tx: float = clampf(gp.x + slot.size.x * 0.5 - tw * 0.5, 16.0, maxf(20.0, vp.x - tw - 16.0))
	var ty: float = maxf(68.0, gp.y - th - 12.0)
	_skill_tooltip.position = Vector2(tx, ty)


func _hide_skill_tooltip() -> void:
	if _skill_tooltip != null:
		_skill_tooltip.visible = false


func _build_phase_toast() -> void:
	# Cinematic phase banner: a full-width dark band with gold rules that sweeps in from the left,
	# holds, then fades. Replaces the old static pill so phase changes feel like a cut-scene beat.
	_phase_toast = PanelContainer.new()
	_phase_toast.anchor_left = 0.0
	_phase_toast.anchor_right = 1.0
	_phase_toast.anchor_top = 0.5
	_phase_toast.anchor_bottom = 0.5
	_phase_toast.offset_left = 0
	_phase_toast.offset_right = 0
	_phase_toast.offset_top = -150
	_phase_toast.offset_bottom = -78
	_phase_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_phase_toast.visible = false
	var banner_tex := KTTheme.kit_tex("banner_phase")
	if banner_tex != null:
		# Kit banner: 2048x512 with alpha fade at both ends; stretch only the centre so the fades stay crisp
		var sbt := StyleBoxTexture.new()
		sbt.texture = banner_tex
		sbt.texture_margin_left = 512
		sbt.texture_margin_right = 512
		sbt.texture_margin_top = 0
		sbt.texture_margin_bottom = 0
		sbt.content_margin_top = 10
		sbt.content_margin_bottom = 10
		_phase_toast.add_theme_stylebox_override("panel", sbt)
		_phase_toast.offset_top = -170
		_phase_toast.offset_bottom = -58
	else:
		var band := StyleBoxFlat.new()
		band.bg_color = Color(0.03, 0.025, 0.02, 0.88)
		band.border_color = KTTheme.COL_GOLD_BRIGHT
		band.border_width_top = 2
		band.border_width_bottom = 2
		band.content_margin_top = 10
		band.content_margin_bottom = 10
		_phase_toast.add_theme_stylebox_override("panel", band)
	add_child(_phase_toast)

	_phase_toast_lbl = Label.new()
	_phase_toast_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_phase_toast_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_phase_toast_lbl.add_theme_font_size_override("font_size", 30)
	_phase_toast_lbl.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
	_phase_toast_lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	_phase_toast_lbl.add_theme_constant_override("shadow_offset_x", 2)
	_phase_toast_lbl.add_theme_constant_override("shadow_offset_y", 2)
	_phase_toast.add_child(_phase_toast_lbl)


func _build_log_drawer() -> void:
	_log_drawer = PanelContainer.new()
	_log_drawer.anchor_left = 1.0
	_log_drawer.anchor_right = 1.0
	_log_drawer.anchor_top = 0.0
	_log_drawer.anchor_bottom = 1.0
	_log_drawer.offset_left = -400
	_log_drawer.offset_right = -14
	_log_drawer.offset_top = 64
	_log_drawer.offset_bottom = -168
	_log_drawer.visible = false
	_log_drawer.add_theme_stylebox_override(
		"panel",
		KTTheme.make_panel_style(Color(0.032, 0.042, 0.064, 0.94), KTTheme.COL_GOLD, 10, 2, 10, true)
	)
	add_child(_log_drawer)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	_log_drawer.add_child(vb)

	var hdr := HBoxContainer.new()
	vb.add_child(hdr)
	var lbl := Label.new()
	lbl.text = "📜 实时战斗行动日志"
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
	hdr.add_child(lbl)
	var close_b := Button.new()
	close_b.focus_mode = Control.FOCUS_NONE
	close_b.text = "✕"
	KTWidgets.attach_button_juice(close_b, 1.08)
	close_b.pressed.connect(func(): _log_drawer.visible = false)
	hdr.add_child(close_b)

	_log_rtl = RichTextLabel.new()
	_log_rtl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_rtl.scroll_following = true
	_log_rtl.add_theme_font_size_override("normal_font_size", 12)
	vb.add_child(_log_rtl)


# ==============================================================================
# ASYMMETRIC AAA VIDEO-GAME MAIN MENU OVERLAY & HELP MODAL
# ==============================================================================

func _build_title_overlay() -> void:
	_title_overlay = Control.new()
	_title_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_title_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_title_overlay)
	_title_overlay.visibility_changed.connect(func():
		_killzone.visible = not _title_overlay.visible
		if not _title_overlay.visible:
			_clear_title_preview()
	)
	_killzone.hide()

	var keyart := KTData.load_tex("res://assets/menu/home.jpg")
	_title_texture(_title_overlay, keyart)
	_title_overlay.add_child(_title_gradient(
		PackedFloat32Array([0.0, 0.34, 0.66, 1.0]),
		PackedColorArray([Color(0, 0, 0, 0.12), Color(0, 0, 0, 0.04), Color(0, 0, 0, 0.55), Color(0.025, 0.022, 0.020, 0.97)])
	))

	var home := _title_column("home", "HomeMenu", 6)
	var logo := TextureRect.new()
	logo.name = "HomeTitle"
	logo.texture = KTData.load_tex("res://assets/menu/kill-team.png")
	logo.custom_minimum_size = Vector2(560, 176)
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	home.add_child(logo)
	if logo.texture == null:
		logo.hide()
		_title_label(home, "WARHAMMER 40,000 · KILL TEAM", 44)
	var title_spacing := Control.new()
	title_spacing.custom_minimum_size.y = 22
	title_spacing.mouse_filter = Control.MOUSE_FILTER_IGNORE
	home.add_child(title_spacing)

	_btn_resume = _title_home_button(home, "ResumeMatch", "继续战局", _resume_from_title)
	_btn_resume.visible = _battle_in_progress
	_title_home_button(home, "PlayAI", "对战 AI", func(): _show_title_page("ai"))
	_title_home_button(home, "PlayHotseat", "本地热座对战", func(): _open_title_setup("hotseat"))
	_title_home_button(home, "BrowseTeams", "浏览杀戮小队", func(): _show_title_page("teams"))
	_title_home_button(home, "OpenSettings", "设置", func():
		var focused := get_viewport().gui_get_focus_owner()
		if focused != null:
			focused.release_focus()
		_open_settings()
	)

	var ai := _title_column("ai", "AIMenu", 12)
	_title_label(ai, "选择战区", 42)
	_make_season_tabs(ai, "AI")
	var cards := HBoxContainer.new()
	_season_cards[2025] = cards
	cards.add_theme_constant_override("separation", 20)
	ai.add_child(cards)
	_title_map_card(cards, "Training", "训练", "双廊交汇", "tomb_world_01", "training.jpg",
		_start_title_ai.bind("tomb_world_01"))
	_title_map_card(cards, "TombWorld", "墓穴世界", "%d 张地图" % KTData.TOMB_WORLD_MAP_IDS.size(), KTData.TOMB_WORLD_MAP_ID, "tomb-world.jpg",
		_open_title_setup.bind("ai", true), Rect2(570, 85, 1000, 1210))
	_title_map_card(cards, "Volkus", "沃库斯", "六张布局", KTData.DEFAULT_MAP_ID, "volkus.jpg",
		_open_title_setup.bind("ai"), Rect2(100, 0, 800, 615))

	var new_cards := HBoxContainer.new()
	new_cards.alignment = BoxContainer.ALIGNMENT_CENTER
	ai.add_child(new_cards)
	_season_cards[2026] = new_cards
	_title_map_card(new_cards, "TombWorld26", "墓穴世界", "六张布局", KTData.TOMB_WORLD_26_IDS[0], "tomb-world.jpg",
		_open_title_setup.bind("ai", true), Rect2(570, 85, 1000, 1210))
	_title_button(ai, "AIBack", "返回", func(): _show_title_page("home"), 132)

	var setup := _title_column("setup", "MatchSetup", 18)
	_title_setup_label = _title_label(setup, "", 42)
	_hotseat_tabs = _make_season_tabs(setup, "Hotseat")
	_select_season(_season)
	_title_map_choices = HFlowContainer.new()
	_title_map_choices.alignment = FlowContainer.ALIGNMENT_CENTER
	_title_map_choices.custom_minimum_size.x = 600
	_title_map_choices.add_theme_constant_override("h_separation", 8)
	_title_map_choices.add_theme_constant_override("v_separation", 8)
	setup.add_child(_title_map_choices)
	_title_map_hint = _title_label(setup, "", 18)
	_title_button(setup, "SetupBack", "返回", _back_from_title_setup, 132)

	_build_mission_page()
	_title_team_tablet = _make_team_tablet(false)
	_title_team_tablet.team_selected.connect(_select_title_team)
	_title_team_tablet.tactic_selected.connect(func(id: String):
		if id not in [_sel_primary_tactic, _sel_secondary_tactic]:
			_sel_secondary_tactic = _sel_primary_tactic
			_sel_primary_tactic = id
			_title_team_tablet.show_tactics(_sel_primary_tactic, _sel_secondary_tactic)
	)
	_title_team_tablet.human_side_selected.connect(func(side: String):
		_sel_human_side = side
		_refresh_title_team_tablet()
	)
	_title_team_tablet.back_requested.connect(func(): _show_title_page(_team_back_page))
	_title_team_tablet.launch_requested.connect(_play_deploy_transition)
	_title_pages["pick_teams"] = _title_team_tablet

	_show_title_page("home")


func _make_team_tablet(browse: bool, host: Control = null) -> TitleTeamTablet:
	var tablet := TitleTeamTablet.new(browse)
	var parent := _title_overlay if host == null else host
	parent.add_child(tablet)
	tablet.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if host == null:
		tablet.offset_left = 28
		tablet.offset_right = -28
		tablet.offset_top = 22
		tablet.offset_bottom = -22
	tablet.operative_inspected.connect(_card_lightbox.show_operative_cards)
	tablet.rule_inspected.connect(_card_lightbox.show_rule_entry)
	return tablet


func _select_title_team(side: String, team_id: String) -> void:
	_sel_teams[side] = team_id
	_title_team_tablet.refresh_selection(_sel_teams)


func _refresh_title_team_tablet() -> void:
	for side in ["A", "B"]:
		if not KTData.PLAYABLE_TEAM_IDS.has(str(_sel_teams[side])):
			_sel_teams[side] = "IMP-AOD" if side == "A" else "CHAOS-PM"
	_title_team_tablet.show_tactics(_sel_primary_tactic, _sel_secondary_tactic)
	_title_team_tablet.configure(_sel_mode, _title_map_name(_sel_map_id), KTData.map_deploy_hint(_sel_map_id),
		_sel_human_side, _sel_teams)


func _title_map_name(map_id: String) -> String:
	if map_id == "tomb_world_01":
		return "训练 · 双廊交汇"
	var short_name := KTData.map_short_label(map_id)
	return "沃库斯 · " + short_name if KTData.MAP_IDS.has(map_id) else short_name


func _title_texture(parent: Control, art: Texture2D) -> TextureRect:
	var texture_rect := TextureRect.new()
	texture_rect.texture = art
	texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(texture_rect)
	texture_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return texture_rect


func _title_gradient(offsets: PackedFloat32Array, colors: PackedColorArray) -> TextureRect:
	var gradient := Gradient.new()
	gradient.offsets = offsets
	gradient.colors = colors
	var texture := GradientTexture2D.new()
	texture.width = 8
	texture.height = 512
	texture.gradient = gradient
	texture.fill_to = Vector2(0, 1)
	var shade := TextureRect.new()
	shade.texture = texture
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return shade


func _title_column(page: String, node_name: String, spacing: int) -> VBoxContainer:
	var center := CenterContainer.new()
	center.name = node_name
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_overlay.add_child(center)
	_title_pages[page] = center
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", spacing)
	center.add_child(column)
	return column


func _title_label(parent: Control, caption: String, font_size: int) -> Label:
	var label := Label.new()
	label.text = caption
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color("#f3eddf"))
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.94))
	label.add_theme_constant_override("shadow_offset_y", 2)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(label)
	return label


func _title_button(parent: Control, node_name: String, caption: String, action: Callable, width := 320) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = caption
	button.set_meta("title_keyboard_focus", true)
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	button.custom_minimum_size = Vector2(width, 49)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_font_size_override("font_size", 23)
	button.add_theme_color_override("font_color", Color("#f3eddf"))
	button.add_theme_color_override("font_hover_color", Color("#ffffff"))
	button.add_theme_color_override("font_pressed_color", Color("#ffb778"))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.045, 0.038, 0.033, 0.56)
	var active := StyleBoxFlat.new()
	active.bg_color = Color(0.11, 0.08, 0.062, 0.94)
	active.border_color = Color("#e47c38")
	active.border_width_bottom = 3
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = active.border_color
	focus.set_border_width_all(2)
	button.add_theme_stylebox_override("normal", normal)
	for style in ["hover", "pressed", "hover_pressed"]:
		button.add_theme_stylebox_override(style, active)
	button.add_theme_stylebox_override("focus", focus)
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func _title_home_button(parent: Control, node_name: String, caption: String, action: Callable) -> Button:
	var button := _title_button(parent, node_name, caption, action)
	button.custom_minimum_size.y = 52.0
	KTTheme.apply_home_armor_button(button)
	return button


func _title_map_card(parent: HBoxContainer, key: String, caption: String, detail: String, map_id: String,
		image_file: String, action: Callable, crop := Rect2()) -> void:
	var card := _title_button(parent, key, "", action, 220)
	card.custom_minimum_size.y = 358
	card.clip_contents = true
	card.accessibility_name = caption
	var artwork := KTData.load_tex("res://assets/menu/" + image_file)
	if artwork != null and crop.has_area():
		var atlas := AtlasTexture.new()
		atlas.atlas = artwork
		atlas.region = crop
		artwork = atlas
	var poster := _title_texture(card, artwork)
	poster.name = "MapPoster"
	poster.offset_left = 3
	poster.offset_top = 3
	poster.offset_right = -3
	poster.offset_bottom = -4
	poster.modulate.a = 0.96
	card.add_child(_title_gradient(
		PackedFloat32Array([0.0, 0.50, 1.0]),
		PackedColorArray([Color(0, 0, 0, 0.03), Color(0, 0, 0, 0.12), Color(0.034, 0.030, 0.027, 0.98)])
	))
	var titles := VBoxContainer.new()
	card.add_child(titles)
	titles.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	titles.offset_top = -89
	titles.offset_bottom = -16
	titles.alignment = BoxContainer.ALIGNMENT_END
	titles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_label(titles, caption, 30)
	var subtitle := _title_label(titles, detail, 16)
	subtitle.add_theme_color_override("font_color", Color("#cfc1ae"))
	var card_hover := card.get_theme_stylebox("hover").duplicate() as StyleBoxFlat
	card_hover.draw_center = false
	card.add_theme_stylebox_override("hover", card_hover)
	_title_bind_preview(card, map_id)


func _title_bind_preview(button: Button, map_id: String) -> void:
	button.mouse_entered.connect(_show_title_preview.bind(button, map_id))
	button.mouse_exited.connect(func():
		if _title_preview_source == button:
			_clear_title_preview()
	)
	button.focus_entered.connect(_show_title_preview.bind(button, map_id))
	button.focus_exited.connect(func():
		if _title_preview_source == button and not button.get_global_rect().has_point(button.get_global_mouse_position()):
			_clear_title_preview()
	)


func _show_title_preview(source: Button, map_id: String) -> void:
	if _deploy_in_progress or not source.is_visible_in_tree():
		return
	if _title_preview_source != source:
		_clear_title_preview()
	if _title_preview == null:
		_title_preview_engine = KTEngine.new(419)
		_title_preview = KillzoneView.new()
		_title_preview.name = "MenuPreview"
		_title_overlay.add_child(_title_preview)
		_title_overlay.move_child(_title_preview, 1)
		_title_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_title_preview.set_hud_labels_visible(false)
		_title_preview._sv.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	if _title_preview._built_map_id != map_id:
		_title_preview_engine.start_match("hotseat", "A", _sel_primary_tactic, _sel_secondary_tactic, map_id)
		_title_preview_engine.auto_deploy_all()
		_title_preview.bind_engine(_title_preview_engine)
		_title_preview.reset_isometric_view(true)
	_title_preview_source = source
	_title_preview.show()
	var poster := source.get_node_or_null("MapPoster") as TextureRect
	if poster != null:
		poster.hide()


func _clear_title_preview() -> void:
	if is_instance_valid(_title_preview_source):
		var poster := _title_preview_source.get_node_or_null("MapPoster") as TextureRect
		if poster != null:
			poster.show()
	_title_preview_source = null
	if _title_preview != null:
		_title_preview.hide()


func _show_title_page(page: String) -> void:
	_clear_title_preview()
	if page == "ai":
		_sel_mode = "ai"
	if page == "teams" and not _title_pages.has(page):
		var browser := _make_team_tablet(true)
		browser.back_requested.connect(func(): _show_title_page("home"))
		_title_pages[page] = browser
	_title_page = page
	for key in _title_pages:
		_title_pages[key].visible = (key == page)


func _start_title_ai(map_id: String) -> void:
	_sel_mode = "ai"
	_open_title_team_selection(map_id, "ai")


func _open_title_team_selection(map_id: String, back_page: String) -> void:
	_sel_map_id = map_id
	_team_back_page = back_page
	_refresh_title_team_tablet()
	_show_title_page("pick_teams")


func _make_season_tabs(parent: Control, prefix: String) -> HBoxContainer:
	var tabs := HBoxContainer.new()
	tabs.alignment = BoxContainer.ALIGNMENT_CENTER
	parent.add_child(tabs)
	for year in [2025, 2026]:
		var tab := _title_button(tabs, prefix + str(year), "%d 赛季" % year, _select_season.bind(year), 180)
		tab.toggle_mode = true
		tab.set_meta("season", year)
		_season_tabs.append(tab)
	var choice := _title_button(tabs,prefix+"Mission","主任务 · 占领（确保） ▾",_open_missions,295)
	choice.add_theme_font_size_override("font_size",19)
	_mission_buttons.append(choice)
	return tabs


func _open_missions() -> void:
	_mission_back = _title_page
	_show_title_page("missions")
	_preview_mission(_mission_id)


func _build_mission_page() -> void:
	var column := _title_column("missions","CritOps",14)
	_mission_heading = _title_label(column,"选择主任务",32)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation",32)
	column.add_child(row)
	_mission_image = TextureRect.new()
	_mission_image.custom_minimum_size = Vector2(288,496)
	_mission_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_mission_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(_mission_image)
	var controls := VBoxContainer.new()
	controls.alignment = BoxContainer.ALIGNMENT_CENTER
	controls.add_theme_constant_override("separation",14)
	row.add_child(controls)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation",10)
	grid.add_theme_constant_override("v_separation",8)
	controls.add_child(grid)
	for id in range(1,10):
		var btn := _title_button(grid,"Crit%d"%id,"%02d  %s" % [id,KTEngine.Crit.NAMES[id]],_preview_mission.bind(id),226)
		btn.add_theme_font_size_override("font_size",19)
		btn.toggle_mode = true
		_mission_options.append(btn)
	var draw := _title_button(grid,"DrawMission","随机抽取",func(): _preview_mission(randi_range(1,9)),226)
	draw.add_theme_font_size_override("font_size",19)
	_mission_text = _title_label(controls,"",18)
	_mission_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mission_text.custom_minimum_size = Vector2(455,108)
	_mission_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	controls.add_child(buttons)
	_title_button(buttons,"CancelMission","返回",func(): _show_title_page(_mission_back),135)
	var confirm := _title_button(buttons,"ConfirmMission","确认主任务",_confirm_mission,255)
	KTTheme.apply_accent_button(confirm,KTTheme.COL_GOLD_BRIGHT,0.36)


func _preview_mission(id: int) -> void:
	_mission_preview = id
	_mission_heading.text = "%d 赛季 · 选择主任务"%_season
	_mission_image.texture = KTData.load_tex(KTEngine.Crit.card(_season,id))
	var rule := KTEngine.Crit.rules_id(_season,id)
	_mission_text.text = ("" if rule == KTEngine.Crit.REBOOT else "TP2 起  ·  ") + KTEngine.Crit.HELP[rule]
	for i in _mission_options.size():
		_mission_options[i].text = "%02d  %s"%[i+1,KTEngine.Crit.title(_season,i+1)]
		_mission_options[i].set_pressed_no_signal(i+1 == id)
		_mission_options[i].modulate = KTTheme.COL_GOLD_BRIGHT if i+1 == id else Color.WHITE


func _confirm_mission() -> void:
	_season_missions[_season] = _mission_preview
	_refresh_mission_buttons()
	_show_title_page(_mission_back)


func _refresh_mission_buttons() -> void:
	_mission_id = _season_missions[_season]
	for button in _mission_buttons:
		button.text = "主任务 · %s ▾" % KTEngine.Crit.title(_season,_mission_id)


func _select_season(year: int) -> void:
	_clear_title_preview()
	_season = year
	_refresh_mission_buttons()
	for tab in _season_tabs:
		tab.set_pressed_no_signal(tab.get_meta("season") == year)
	for season in _season_cards:
		_season_cards[season].visible = season == year
	if _title_page == "setup" and _sel_mode == "hotseat":
		_open_title_setup("hotseat")


func _open_title_setup(mode: String, tomb_world := false) -> void:
	_sel_mode = mode
	_hotseat_tabs.visible = true
	for tab in _hotseat_tabs.get_children():
		tab.visible = mode == "hotseat" or tab in _mission_buttons
	var map_ids := KTData.selectable_map_ids(_season)
	_title_setup_label.text = "本地热座 · 选择地图"
	if mode == "ai":
		if tomb_world:
			_title_setup_label.text = "%d · 墓穴世界" % _season
			map_ids = KTData.TOMB_WORLD_26_IDS if _season == 2026 else KTData.TOMB_WORLD_MAP_IDS
		else:
			_title_setup_label.text = "2025 · 沃库斯"
			map_ids = KTData.MAP_IDS
	_title_map_hint.text = "悬停查看 3D 预览"
	for child in _title_map_choices.get_children():
		_title_map_choices.remove_child(child)
		child.queue_free()
	for map_id in map_ids:
		var map_button := _title_button(_title_map_choices, "Map_" + map_id, _title_map_name(map_id),
			_open_title_team_selection.bind(map_id, "setup"), 180)
		var hint := KTData.map_deploy_hint(map_id)
		map_button.mouse_entered.connect(func(): _title_map_hint.text = hint)
		map_button.focus_entered.connect(func(): _title_map_hint.text = hint)
		_title_bind_preview(map_button, map_id)
	_show_title_page("setup")


func _back_from_title_setup() -> void:
	_show_title_page("ai" if _sel_mode == "ai" else "home")


func _resume_from_title() -> void:
	if not _battle_in_progress or _deploy_in_progress:
		return
	_title_overlay.hide()
	engine.tac_interactive = true
	_rule_dice.bind(engine,_killzone)
	_killzone.reset_isometric_view(false)
	_on_viewport_resized()
	_refresh_all_ui()


## Settings sheet: the handful of KTSettings keys, each with a plain control. Opened from ⚙.
var _settings_modal: Control = null

func _open_settings() -> void:
	if _ai_timer != null:
		_ai_timer.stop()
	if _killzone != null:
		_killzone.clear_interaction()
	_hide_skill_tooltip()
	if _settings_modal == null:
		_settings_modal = Control.new()
		_settings_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_settings_modal.z_index = 150
		add_child(_settings_modal)

		var bg := ColorRect.new()
		bg.color = Color(0.02, 0.025, 0.035, 0.80)
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg.gui_input.connect(func(ev: InputEvent):
			if ev is InputEventMouseButton and ev.pressed:
				_settings_modal.visible = false
				_refresh_all_ui()
		)
		_settings_modal.add_child(bg)

		var center := CenterContainer.new()
		center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		center.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_settings_modal.add_child(center)

		var card := PanelContainer.new()
		card.custom_minimum_size = Vector2(520, 0)
		card.add_theme_stylebox_override("panel", KTTheme.panel("primary", KTTheme.COL_GOLD))
		center.add_child(card)

		var frame := VBoxContainer.new()
		card.add_child(frame)
		var tabs := TabContainer.new()
		tabs.name = "SettingsTabs"
		tabs.custom_minimum_size = Vector2(560, 508)
		frame.add_child(tabs)
		var scroll := ScrollContainer.new()
		scroll.name = "游戏设置"
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		tabs.add_child(scroll)
		var vb := VBoxContainer.new()
		vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vb.add_theme_constant_override("separation", 14)
		scroll.add_child(vb)

		var keys := VBoxContainer.new()
		keys.name = "操作键位"
		keys.add_theme_constant_override("separation", 12)
		tabs.add_child(keys)
		for pair in [
			["Shift + 左键  ·  分段移动", "逐个添加途经点，松开 Shift 后左键确认终点。右键撤回上一个途经点。"],
			["Alt  ·  吸附门斗位置", "移动时按住 Alt 靠近已打开的门，左键确认。底盘边缘接触门中心，仍须满足移动限制。"],
			["Q / E  ·  旋转", "摆放可旋转的装备地形时改变朝向，平时旋转镜头。"],
			["W A S D / 方向键  ·  平移", "滚轮缩放，右键拖动旋转视角，中键拖动平移。F 重置视角。"],
			["Esc / Z  ·  取消与撤销", "Esc 取消当前操作。允许撤销时，按 Z 或 Ctrl + Z 回退。"],
			["F1 / F2  ·  小队资料", "分别查看 A、B 两方的阵营规则。"]
		]:
			_settings_row(keys, pair[0], pair[1])

		var hdr := Label.new()
		hdr.text = "设置"
		hdr.add_theme_font_override("font", KTTheme.get_display_font())
		hdr.add_theme_font_size_override("font_size", KTTheme.FS_DISPLAY)
		hdr.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
		vb.add_child(hdr)

		# Rule step pause
		var row1 := _settings_row(vb, "结算时每条规则停留", "骰子落定后，每条触发的规则依次显示并高亮对应骰子。0 为全部一次显示。")
		var pause_opt := OptionButton.new()
		pause_opt.focus_mode = Control.FOCUS_NONE
		for v in [0.0, 0.15, 0.3, 0.5, 0.8]:
			pause_opt.add_item(("关闭" if v == 0.0 else "%.2f 秒" % v).replace(".00", "").replace("0 秒", " 秒"), int(v * 100))
		var cur_p := int(round(KTSettings.rule_step_pause() * 100.0))
		for i in range(pause_opt.item_count):
			if pause_opt.get_item_id(i) == cur_p:
				pause_opt.select(i)
		pause_opt.item_selected.connect(func(i: int): KTSettings.set_value("combat/rule_step_pause", float(pause_opt.get_item_id(i)) / 100.0))
		row1.add_child(pause_opt)

		# Kill cam
		var row2 := _settings_row(vb, "击杀慢放镜头", "特工阵亡时短暂慢放并推近。")
		var kc := CheckButton.new()
		kc.focus_mode = Control.FOCUS_NONE
		kc.button_pressed = bool(KTSettings.get_value("combat/kill_cam"))
		kc.toggled.connect(func(on: bool): KTSettings.set_value("combat/kill_cam", on))
		row2.add_child(kc)

		# Miniature style
		var row_m := _settings_row(vb, "棋子表现", "3D 涂装模型（官方造型）或亚克力立牌（卡图胸像）。切换后重开一局生效。")
		var mini_opt := OptionButton.new()
		mini_opt.focus_mode = Control.FOCUS_NONE
		mini_opt.add_item("3D 涂装模型", 0)
		mini_opt.add_item("亚克力立牌", 1)
		mini_opt.select(0 if str(KTSettings.get_value("board/mini_style")) == "model" else 1)
		mini_opt.item_selected.connect(func(i: int):
			KTSettings.set_value("board/mini_style", "model" if i == 0 else "standee")
			_killzone.rebuild_operatives()
		)
		row_m.add_child(mini_opt)

		# Inch grid
		var row3 := _settings_row(vb, "显示英寸格线", "桌面上的 1\" 战术格与 6\" 铜线。")
		var grid := CheckButton.new()
		grid.focus_mode = Control.FOCUS_NONE
		grid.button_pressed = bool(KTSettings.get_value("hud/show_inch_grid"))
		grid.toggled.connect(func(on: bool):
			KTSettings.set_value("hud/show_inch_grid", on)
			_killzone.set_grid_visible(on)
		)
		row3.add_child(grid)
		var llm := preload("res://src/ui/kt_llm_settings.gd").new()
		llm.name = "AI 对手"
		tabs.add_child(llm)
		llm.setup(_llm_transport,func(): _ai_decision_agent.cancel(true))

		var ok := Button.new()
		ok.focus_mode = Control.FOCUS_NONE
		ok.text = "完成"
		KTTheme.apply_accent_button(ok, KTTheme.COL_GOLD_BRIGHT, 0.30)
		KTWidgets.attach_button_juice(ok, 1.04)
		ok.pressed.connect(func():
			_settings_modal.visible = false
			_refresh_all_ui()
		)
		frame.add_child(ok)
	_settings_modal.visible = true
	move_child(_settings_modal, get_child_count() - 1)
	_refresh_all_ui()


func _settings_row(parent: Control, title: String, hint: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.add_theme_constant_override("separation", 1)
	row.add_child(tv)
	var t := Label.new()
	t.text = title
	t.add_theme_font_size_override("font_size", KTTheme.FS_HEADING)
	t.add_theme_color_override("font_color", KTTheme.COL_TEXT)
	tv.add_child(t)
	var h := Label.new()
	h.text = hint
	h.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	h.add_theme_font_size_override("font_size", KTTheme.FS_CAPTION)
	h.add_theme_color_override("font_color", KTTheme.COL_MUTED)
	tv.add_child(h)
	return row


func _build_help_modal() -> void:
	_help_modal = Control.new()
	_help_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_help_modal.visible = false
	add_child(_help_modal)

	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.025, 0.035, 0.85)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed:
			_help_modal.visible = false
			_refresh_all_ui()
	)
	_help_modal.add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_help_modal.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(780, 520)
	card.add_theme_stylebox_override("panel", KTTheme.make_panel_style(KTTheme.COL_PANEL_ELEV, KTTheme.COL_GOLD, 12, 2, 22, true))
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	card.add_child(vb)

	var hdr := Label.new()
	hdr.text = "❓ 战棋操控热键与电子规则指南"
	hdr.add_theme_font_size_override("font_size", 22)
	hdr.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
	vb.add_child(hdr)

	var rtl := RichTextLabel.new()
	rtl.bbcode_enabled = true
	rtl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rtl.text = (
		"[color=#facc15]1. 战棋快捷键与镜头操控[/color]\n" +
		"  • [b]数字键 1 ~ 9[/b]：一键触发底部八角技能槽（转移 / 冲刺 / 冲锋 / 后撤 / 射击 / 近战 / 占领 / 特技 / 计谋）！\n" +
		"  • [b]Space 空格键[/b]：投掷先手骰 / 跳过战略出牌 / 结束当前特工激活 / 推进骰子结算。\n" +
		"  • [b]C 键[/b]：行动前一键切换【隐匿/交战】姿态； [b]Tab 键[/b]：弹出当前特工官方中文数据卡； [b]Z 键[/b]：无限步撤回。\n" +
		"  • [b]按住右键拖拽 / Q·E 键 / 滚轮 / WASD[/b]：360° 自由环绕与缩放 2.55D 立体杀戮区。\n\n" +
		"[color=#facc15]2. 三维高低差攀爬与落点视线预瞄[/color]\n" +
		"  • 按 [b][1] 转移[/b] 指向二层露台（+3.5\"）自动吸附并折算 +2\" 攀爬距离；[b]Shift+左键[/b] 添加绕墙拐点。\n\n" +
		"[color=#facc15]3. 真实 3D 桌面天鹅绒骰盘与交互重掷[/color]\n" +
		"  • 先攻权对抗、远程射击与近战格斗的所有 D6 骰子均真实抛投在战棋桌前沿的 3D 黄铜天鹅绒骰盘中！\n" +
		"  • 可直接[b]左键点击桌面上的 3D 骰子[/b]选中并执行平衡/指挥重掷，亦可右键拖拽环绕或滚轮微距检视骰面！"
	)
	vb.add_child(rtl)

	var ok_b := Button.new()
	ok_b.focus_mode = Control.FOCUS_NONE
	ok_b.text = "明白 · 返回杀戮区"
	KTTheme.apply_accent_button(ok_b, KTTheme.COL_GOLD_BRIGHT, 0.30)
	KTWidgets.attach_button_juice(ok_b, 1.04)
	ok_b.pressed.connect(func():
		_help_modal.visible = false
		_refresh_all_ui()
	)
	vb.add_child(ok_b)


# ==============================================================================
# GAMEPLAY ORCHESTRATION & DYNAMIC VIDEO-GAME HUD REFRESH
# ==============================================================================

var _deploy_fade: ColorRect = null

func _play_deploy_transition() -> void:
	if _deploy_in_progress:
		return
	_deploy_in_progress = true
	if _deploy_fade == null:
		_deploy_fade = ColorRect.new()
		_deploy_fade.color = Color(0, 0, 0, 0)
		_deploy_fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_deploy_fade.mouse_filter = Control.MOUSE_FILTER_STOP
		add_child(_deploy_fade)
	_deploy_fade.visible = true
	move_child(_deploy_fade, get_child_count() - 1)
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(_deploy_fade, "color:a", 1.0, 0.19)
	tw.tween_callback(func():
		_title_overlay.hide()
		_deploy_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_start_new_battle()
	)
	tw.tween_property(_deploy_fade, "color:a", 0.0, 0.38).set_ease(Tween.EASE_OUT)
	tw.tween_callback(func():
		_deploy_fade.hide()
		_deploy_in_progress = false
	)


func _return_to_main_menu() -> void:
	if _battle_team_browser != null:
		_battle_team_browser.hide()
	engine.tac_interactive = false
	_rule_dice.reset()
	_ai_decision_agent.cancel()
	_inspected_enemy_uid = ""
	_scoreboard.hide()
	_operative_details.hide()
	_strategy_picker.hide()
	_kasrkin_skill_picker.hide()
	_roster_picker.remember_hidden()
	_equipment_picker.remember_hidden()
	_tac_op_picker.remember_hidden()
	_primary_op_picker.remember_hidden()
	if _ai_timer != null:
		_ai_timer.stop()
	if _dice_modal != null:
		var was_combat: bool = _dice_modal.visible and _dice_modal._modal_mode in ["shooting", "melee"]
		_dice_modal.visible = false
		_dice_modal.reset_for_new_match()
		if was_combat and not engine.state.is_empty():
			var act_uid: String = str(engine.state.get("active_op_uid", ""))
			if not act_uid.is_empty():
				var active_op: Dictionary = engine.get_op(act_uid)
				if active_op.is_empty() or bool(active_op["incapacitated"]) or (bool(engine.state["active_is_counteract"]) and int(active_op["ap_left"]) <= 0):
					engine.end_operative_activation()
	if _killzone != null:
		_killzone.clear_transient_combat_fx()
		_killzone.clear_interaction()
	if _card_lightbox != null:
		_card_lightbox.hide()
	if _help_modal != null:
		_help_modal.visible = false
	if _settings_modal != null:
		_settings_modal.visible = false
	if _btn_resume != null:
		_btn_resume.visible = _battle_in_progress
	_show_title_page("home")
	_title_overlay.visible = true
	_on_viewport_resized()
	_refresh_all_ui()


func _start_new_battle() -> void:
	_ai_tac_shown = false
	_ai_decision_agent.reset()
	_inspected_enemy_uid = ""
	_ai_timer.stop()
	_operative_details.hide()
	_strategy_picker.hide()
	_strategy_on_map = false
	_kasrkin_skill_picker.hide()
	_pre_ai_undo_stack.clear()
	_in_ai_undo_guard = false
	_roster_pick = []
	_roster_pick_side = ""
	_roster_on_map = false
	_equip_pick = []
	_equip_pick_side = ""
	_equip_opts = {}
	_equip_on_map = false
	_tac_on_map = false
	_tac_pick_side = ""
	_tac_op_picker.reset_selection()
	_primary_pick_side = ""
	_primary_on_map = false
	_primary_op_picker.reset_selection()
	_primary_op_picker.remember_hidden()
	_hotseat_acked_sig = ""
	_hotseat_last_actor = ""
	if _dice_modal != null:
		_dice_modal.visible = false
		_dice_modal.reset_for_new_match()
	if _killzone != null:
		_killzone.clear_transient_combat_fx()
		_killzone.clear_interaction()
	if _card_lightbox != null:
		_card_lightbox.hide()
	if _help_modal != null:
		_help_modal.visible = false
	if _settings_modal != null:
		_settings_modal.visible = false
	_hide_skill_tooltip()
	_hero_uid = ""
	for m in _medallions_by_uid.values():
		if is_instance_valid(m):
			(m as Control).queue_free()
	_medallions_by_uid.clear()

	_battle_in_progress = true
	if _btn_resume != null:
		_btn_resume.visible = true
	_ai_report.stop()
	engine.tac_interactive = true
	_rule_dice.bind(engine,_killzone)
	engine.start_match(_sel_mode, _sel_human_side, _sel_primary_tactic, _sel_secondary_tactic, _sel_map_id, _sel_teams, _mission_id, _season)
	_ai_report.start(engine)
	_hotseat_last_actor = engine.setup_side()
	_killzone.bind_engine(engine)
	_killzone.reset_isometric_view(false)
	_on_viewport_resized()
	_refresh_all_ui()


func _sync_ai_undo_guard() -> void:
	if engine.state.is_empty() or str(engine.state.get("mode", "")) != "ai":
		_in_ai_undo_guard = false
		_pre_ai_undo_stack.clear()
		return
	if engine.is_ai_turn():
		if not _in_ai_undo_guard:
			_pre_ai_undo_stack = engine.undo_stack.duplicate()
			_in_ai_undo_guard = true
		else:
			engine.undo_stack = _pre_ai_undo_stack.duplicate()
	elif _in_ai_undo_guard:
		engine.undo_stack = _pre_ai_undo_stack.duplicate()
		_in_ai_undo_guard = false


func _can_human_undo() -> bool:
	if engine.state.is_empty() or engine.is_ai_turn():
		return false
	return engine.can_undo()


func _end_human_activation() -> void:
	if not engine.kasrkin_free_action().is_empty():
		engine.skip_kasrkin_followup()
		_killzone.clear_interaction()
		_refresh_all_ui()
		return
	if engine.state.is_empty() or engine.is_ai_turn() or engine.has_guard_interrupt():
		return
	if str(engine.state.get("active_op_uid", "")).is_empty():
		return
	KTSfx.play("move_confirm", -5.0, 0.04)
	_killzone.clear_interaction()
	_hide_skill_tooltip()
	engine.push_undo()
	var op := engine.get_op(engine.state["active_op_uid"])
	var tp: int = engine.state["tp"]
	engine.end_operative_activation()
	if engine.state["active_op_uid"] != op["uid"]:
		_ai_report.operation(engine, op["side"], "结束激活", op["name"], [], tp)
	_refresh_all_ui()


func _safe_board_pos(pos_in: Vector2) -> Vector2:
	var bounds := KTData.board_size(engine.state.get("map", {}))
	if pos_in != pos_in.clamp(Vector2.ZERO, bounds):
		var act_uid: String = str(engine.state.get("active_op_uid", "")) if not engine.state.is_empty() else ""
		if not act_uid.is_empty():
			var aop: Dictionary = engine.get_op(act_uid)
			if not aop.is_empty():
				var ap: Vector2 = aop.get("pos", Vector2(-99.0, -99.0))
				if ap == ap.clamp(Vector2.ZERO, bounds):
					return ap
		return bounds * 0.5
	return pos_in


func _notify_illegal_click(msg: String, pos_in: Vector2 = Vector2(-99.0, -99.0), col: Color = KTTheme.COL_CRIMSON) -> void:
	KTSfx.play("ui_hover", -14.0, 0.2)
	if _killzone != null and not msg.strip_edges().is_empty():
		_killzone.spawn_floating_text(_safe_board_pos(pos_in), msg, col)


func _on_undo_pressed() -> void:
	if engine.is_ai_turn():
		_notify_illegal_click("敌方回合中无法撤回")
		return
	_ai_timer.stop()
	_ai_decision_agent.cancel()
	if _dice_modal.visible:
		_dice_modal.visible = false
		_dice_modal.reset_for_new_match()
		_killzone.restore_post_combat_camera()
	_hide_skill_tooltip()
	var prev_state_snap: String = var_to_str(engine.state)
	var prev_stack: Array[String] = engine.undo_stack.duplicate()
	if engine.pop_undo():
		if str(engine.state.get("mode", "")) == "ai":
			while engine.is_ai_turn() and engine.can_undo():
				engine.pop_undo()
			if engine.is_ai_turn():
				var fallback = str_to_var(prev_state_snap)
				if typeof(fallback) == TYPE_DICTIONARY:
					engine.state = fallback
				engine.undo_stack = prev_stack
				return
		_in_ai_undo_guard = false
		_pre_ai_undo_stack.clear()
		_killzone.sync_visual_positions(true)
		_killzone.clear_interaction()
		_ai_report.undo(engine)
		_refresh_all_ui()


func _refresh_all_ui() -> void:
	_prewarm_delay = 0.35
	var on_title: bool = (_title_overlay != null and _title_overlay.visible)
	var in_combat: bool = (_dice_modal != null and _dice_modal.visible)
	var viewing_combat_map: bool = in_combat and _dice_modal.is_viewing_map()
	var hud_vis: bool = (not on_title) and (not in_combat)
	var phase: String = engine.state.get("phase", "")
	if _ai_decision_agent != null and phase == "FIREFIGHT" and (engine.has_guard_interrupt()
			or not engine.kasrkin_medic_offer().is_empty() or not engine.kasrkin_followup().is_empty()
			or not engine.hoa_offer().is_empty() or not engine.ci_offer().is_empty()
			or engine.state.has("hoa_chain_offer") or engine.state.has("hoa_scheme_offer")):
		_ai_decision_agent.discard_activation_steps("戒备或其他插入行动改变了当前窗口")
	if phase == "GAME_OVER":
		_ai_report.finish(engine)
	if phase != "STRATEGY":
		_strategy_on_map = false
	if not hud_vis or phase != "STRATEGY":
		_strategy_picker.hide()

	if _top_crest != null:
		_top_crest.visible = hud_vis
	if not hud_vis:
		_enemy_inspection.hide()
	if _sys_bar != null:
		_sys_bar.visible = not on_title and not viewing_combat_map
	if viewing_combat_map and _log_drawer != null:
		_log_drawer.hide()
	if _killzone != null:
		_killzone.set_hud_labels_visible(not on_title)
	if on_title:
		_hide_skill_tooltip()
		_hero_overview.hide()
		if _hero_panel != null:
			_hero_panel.visible = false
		if _skill_bar_panel != null:
			_skill_bar_panel.visible = false
		if _weapon_strip != null:
			_weapon_strip.visible = false
		if _context_stage != null:
			_context_stage.visible = false
		if _log_drawer != null:
			_log_drawer.visible = false
	elif in_combat:
		_hide_skill_tooltip()
		_hero_overview.hide()
		if _phase_toast != null:
			_phase_toast.visible = false
		if _hero_panel != null:
			_hero_panel.visible = false
		if _skill_bar_panel != null:
			_skill_bar_panel.visible = false
		if _weapon_strip != null:
			_weapon_strip.visible = false
		if _context_stage != null:
			_context_stage.visible = false

	if engine.state.is_empty():
		return

	_sync_ai_undo_guard()

	# U7: Clear stale interaction_mode when active operative ended / changed or turn handed off
	if _killzone != null:
		var imode: String = _killzone.interaction_mode
		if imode == "pick_enemy" and _killzone.pick_ability == "dw_omni_scrambler":
			var plan := engine.deathwatch_scrambler(str(engine.state["turn_side"]))
			if engine.is_ai_turn() or plan.get("source_uid") != _killzone.pick_uid or plan.get("used", false):
				_killzone.clear_interaction()
		elif imode == "pick_point" and _killzone.pick_ability in ["kas_sweep","ld_arrival","tac_26_plan"]:
			if phase != "STRATEGY" or engine.is_ai_turn() or _killzone.pick_uid != engine.state["turn_side"]:
				_killzone.clear_interaction()
		elif imode in ["move", "shoot", "fight", "guard", "pick_point", "pick_enemy"]:
			var cur_active_uid: String = str(engine.state.get("active_op_uid", ""))
			var armed_uid: String = _killzone.pick_uid if imode.begins_with("pick_") else _killzone.selected_uid
			if str(engine.state.get("phase", "")) != "FIREFIGHT" or engine.is_ai_turn() or cur_active_uid.is_empty() or cur_active_uid != armed_uid:
				_killzone.clear_interaction()
		elif imode == "deploy" and (phase not in ["DEPLOY","FIREFIGHT"] or engine.is_ai_turn() or (phase == "FIREFIGHT" and not LD.reserves(engine,engine.state["turn_side"]).has(engine.get_op(_killzone.deploy_uid)))):
			_killzone.clear_interaction()
		elif imode == "eq_deploy" and (str(engine.state.get("phase", "")) != "EQDEPLOY" or engine.is_ai_turn()):
			_killzone.clear_interaction()

	for side in ["A", "B"]:
		var team: Dictionary = engine.state["sides"][side]
		var readout: Dictionary = _top_teams[side]
		readout["badge"].set_team(team["team_id"])
		readout["crest"].tooltip_text = "%s · 查看全部特工与规则" % team["name"]
		readout["name"].tooltip_text = readout["crest"].tooltip_text
		readout["name"].text = team["name"]
		readout["vp"].text = "%d VP" % engine.get_total_vp(side)
		readout["cp"].text = "%d CP" % team["cp"]

	_expand_scoreboard_btn.disabled = not engine.state.has("start_counts")

	var tp: int = int(engine.state["tp"])
	var turn_side: String = str(engine.state["turn_side"])
	var turn_name: String = str(engine.state["sides"][turn_side]["name"])
	var phase_cn: String = str({
		"DROPZONE": "战前 · 选择降落区",
		"SELECT": "战前 · 选择特工",
		"ROSTER_REVEAL": "战前 · 揭示出战名单",
		"EQUIP": "战前 · 选择装备",
		"EQUIPMENT_REVEAL": "战前 · 揭示装备",
		"TACOP": "战前 · 选择次要任务",
		"EQDEPLOY": "战前 · 部署装备",
		"DEPLOY": "部署阶段 · " + (str(engine.state["sides"][engine.deploy_side()]["name"]) if not engine.deploy_side().is_empty() else ""),
		"INITIATIVE": "先攻权对抗",
		"STRATEGY": "战略阶段 · " + turn_name,
		"FIREFIGHT": "交战阶段 · " + turn_name,
		"GAME_OVER": "战局终了",
	}.get(phase, phase))
	_expand_scoreboard_btn.tooltip_text = "查看完整计分板 · TP %d/4 · %s" % [tp, phase_cn]
	var can_u: bool = _can_human_undo()
	_undo_btn.disabled = not can_u
	_undo_btn.modulate = Color(1, 1, 1, 1) if can_u else Color(0.50, 0.52, 0.58, 0.52)
	_undo_btn.tooltip_text = "敌方回合中无法撤回" if engine.is_ai_turn() else "撤回上一步 [Z]"
	_killzone.sync_table_props()

	var phase_sig: String = "%d_%s" % [tp, phase]
	if phase_sig != _last_phase_sig:
		_last_phase_sig = phase_sig
		if hud_vis and _phase_toast != null:
			KTSfx.play("phase_horn", -8.0, 0.04)
			_phase_toast_lbl.text = "⚜️  第 %d 转折点  ·  %s  ⚜️" % [tp, phase_cn]
			_phase_toast.visible = true
			_phase_toast.modulate.a = 0.0
			_phase_toast_timer = PHASE_TOAST_DUR

	# 2. Update operative portraits so the roster is current when it becomes visible.
	_sync_edge_squad_medallions()

	# 3. Update Tactical Ticker & Context-Sensitive Bottom Video-Game HUD
	if hud_vis:
		_update_tactical_pill()
		_refresh_operative_status()
		_rebuild_bottom_game_hud()
	if not hud_vis or phase not in ["SELECT", "ROSTER_REVEAL"] or engine.is_ai_turn() or _needs_hotseat_curtain():
		_roster_picker.remember_hidden()
	if not hud_vis or phase not in ["EQUIP", "EQUIPMENT_REVEAL"] or engine.is_ai_turn() or _needs_hotseat_curtain():
		_equipment_picker.remember_hidden()
	if not hud_vis or phase != "TACOP" or engine.is_ai_turn() or _needs_hotseat_curtain():
		_tac_op_picker.remember_hidden()
	if phase != "TACOP" and not _tac_pick_side.is_empty():
		_tac_pick_side = ""
		_tac_on_map = false
		_tac_op_picker.reset_selection()
	var choosing_primary := engine.needs_primary_op(turn_side)
	if not hud_vis or not choosing_primary or engine.is_ai_turn() or _needs_hotseat_curtain():
		_primary_op_picker.remember_hidden()
	if not choosing_primary and not _primary_pick_side.is_empty():
		_primary_pick_side = ""
		_primary_on_map = false
		_primary_op_picker.reset_selection()

	# 4. Update Battle Log Drawer
	if _log_rtl != null:
		var tail_logs: Array = engine.state["log"]
		var start_i: int = maxi(0, tail_logs.size() - 28)
		var lines: PackedStringArray = []
		for i in range(start_i, tail_logs.size()):
			lines.append(str(tail_logs[i]))
		_log_rtl.text = "\n".join(lines)

	_killzone.queue_redraw()
	_killzone.request_hud_redraw()

	var guard_offer := engine.get_guard_offer() if hud_vis and engine.ci_offer().is_empty() else {}
	_refresh_guard_prompt(guard_offer)
	# AI may respond to Guard even during the local player's activation.
	if not _is_any_modal_overlay_open() and (engine.is_ai_turn() or _guard_offer_is_ai(guard_offer)):
		if _ai_timer.is_stopped():
			_ai_timer.start(0.60)
	elif _ai_timer != null and not _ai_timer.is_stopped():
		_ai_timer.stop()


func _update_tactical_pill() -> void:
	var phase: String = str(engine.state["phase"])
	if phase == "DROPZONE":
		var zs := engine.setup_side()
		if engine.state.setup.get("yielded",false):
			_guide_lbl.text = "🧭 对手已选择重投先手权卡，由【%s】选择降落区" % engine.state.sides[zs].name
		elif engine.is_ai_turn():
			_guide_lbl.text = "🤖 【%s】赢得战前拼骰，正在选择降落区…" % str(engine.state["sides"][zs]["name"])
		else:
			_guide_lbl.text = "🧭 【%s】赢得战前拼骰（%d : %d）：选择降落区，或领取重投先手权卡让对手选区" % [str(engine.state["sides"][zs]["name"]), int(engine.state["setup"]["roll_a"]), int(engine.state["setup"]["roll_b"])]
	elif phase == "SELECT":
		var ss := engine.setup_side()
		if engine.is_ai_turn():
			_guide_lbl.text = "🤖 【%s】正在秘密选择出战特工…" % str(engine.state["sides"][ss]["name"])
		else:
			var entry: Dictionary = engine.state["sides"][ss]
			var team := KTData.get_team(entry["team_id"])
			_guide_lbl.text = "📋 【%s】选择 %d 名出战特工" % [entry["name"], int(team.get("roster_size", 6))]
	elif phase == "ROSTER_REVEAL":
		_guide_lbl.text = "双方名单已公开，确认后进入装备选择"
	elif phase == "EQUIP":
		var eqs := engine.setup_side()
		if engine.is_ai_turn():
			_guide_lbl.text = "🤖 【%s】正在秘密选择装备…" % str(engine.state["sides"][eqs]["name"])
		else:
			_guide_lbl.text = "🎒 【%s】秘密选择最多 %d 件装备，双方选定后同时揭示" % [
				engine.state["sides"][eqs]["name"], engine.equipment_limit(eqs)]
	elif phase == "EQUIPMENT_REVEAL":
		_guide_lbl.text = "双方装备已公开，确认后选择次要任务"
	elif phase == "TACOP":
		var tcs := engine.setup_side()
		if engine.is_ai_turn():
			_guide_lbl.text = "🤖 【%s】正在秘密选择次要任务…" % str(engine.state["sides"][tcs]["name"])
		else:
			_guide_lbl.text = "🂡 【%s】根据小队原型秘密选择一项次要任务" % str(engine.state["sides"][tcs]["name"])
	elif phase == "EQDEPLOY":
		var eds := engine.eq_deploy_side()
		var edname := str(engine.state["sides"][eds]["name"]) if not eds.is_empty() else ""
		if engine.is_ai_turn():
			_guide_lbl.text = "🤖 【%s】正在部署装备…" % edname
		elif _killzone.interaction_mode == "eq_deploy":
			_guide_lbl.text = "🧱 在高亮区域内点击放置【%s】%s｜ 右键取消" % [
				KTEngine.equipment_item_name(_killzone.eq_deploy_kind), "｜ [Q/E] 旋转 90° " if _killzone.can_rotate_equipment() else ""]
		else:
			_guide_lbl.text = "🧱 【%s】部署战前装备：双方轮流、每次一件（还剩 %d 件）" % [edname, engine.eq_pending(eds).size()]
	elif phase == "INITIATIVE":
		_guide_lbl.text = "🎲 投掷转折点先攻权骰 [Space] — 决定先后手并领取命令点 CP"
	elif phase == "STRATEGY":
		if engine.strategy_end_pending():
			_guide_lbl.text = "双方已连续跳过。按 [Space] 返回战略阶段面板确认。"
		elif engine.is_ai_turn():
			_guide_lbl.text = "🤖 敌方统帅正在检视战略计谋手牌…"
		elif _killzone.pick_ability == "dw_omni_scrambler":
			_guide_lbl.text = "先进全相干扰器 · 点击可见或 6 寸内的高亮敌方特工 ｜ 右键取消"
		elif _killzone.pick_ability == "tac_26_plan":
			var task := T26.plan(engine,engine.state.turn_side)
			_guide_lbl.text = "%s · 放置标记 %d/%d ｜ 右键取消" % [_killzone.pick_point_label,1+_killzone.tac_draft.size(),task.get("count",0)]
		elif _killzone.pick_ability == "ld_arrival":
			_guide_lbl.text = "应援而至 · 在金线内放置第 %d 枚具现标识" % (1 + engine.state["sides"][engine.state["turn_side"]]["ld_markers"].size())
		elif _killzone.pick_ability == "kas_sweep":
			_guide_lbl.text = "肃清扫荡 · 点击地图放置标识 ｜ 右键取消"
		elif engine.needs_primary_op(str(engine.state["turn_side"])):
			_guide_lbl.text = "🂠 第一转折点战略计划：秘密选择你的主要行动 op（战斗结束时揭示，额外获得该行动 VP 的一半）"
		else:
			_guide_lbl.text = "按 [Space] 返回战略阶段面板"
	elif phase == "FIREFIGHT":
		if engine.is_ai_turn():
			_guide_lbl.text = "🤖 敌方特工机动交战中…"
		elif str(engine.state["active_op_uid"]).is_empty():
			_guide_lbl.text = "点击棋子，或在侧栏选择特工并在左上方激活"
		elif _killzone.is_picking_teleport_landing():
			_guide_lbl.text = "左键在高亮盘面内选择落点 ｜ 右键取消传送"
		elif _killzone.interaction_mode == "guard":
			_guide_lbl.text = "点击武器卡进入戒备 ｜ Esc 取消"
		elif _killzone.interaction_mode == "passage":
			_guide_lbl.text = "点选高亮的门或破拆墙 ｜ 右键取消"
		elif _killzone.interaction_mode == "choose_shoot_weapon":
			_guide_lbl.text = "选择射击武器 ｜ Esc 取消"
		elif _killzone.interaction_mode == "choose_special_ammo":
			_guide_lbl.text = "选择特制弹药，或使用常规弹药 ｜ Esc 取消"
		elif _killzone.interaction_mode == "move":
			_guide_lbl.text = "📏 左键落脚 ｜ Shift+左键添加拐点 ｜ 右键取消"
			if not engine.state["map"].get("open_passages",[]).is_empty():
				_guide_lbl.text += " ｜ Alt 吸附门斗位"
		elif _killzone.interaction_mode == "shoot":
			_guide_lbl.text = "🎯 悬停敌军查看锁定命中率与掩护锥，左键点击有效目标开火 ｜ 右键取消"
		elif _killzone.interaction_mode == "fight":
			_guide_lbl.text = "⚔️ 点击高亮敌人进行近战或舱门争斗 ｜ 右键取消"
		elif _killzone.pick_ability in T26.POINTS:
			_guide_lbl.text = "%s · 点击控制范围内的落点 ｜ 右键取消" % _killzone.pick_point_label
		elif _killzone.interaction_mode == "pick_point":
			var plbl: String = _killzone.pick_point_label if not _killzone.pick_point_label.is_empty() else "烟雾手雷"
			_guide_lbl.text = "点选控制范围内的电池落点 ｜ 右键取消" if _killzone.pick_ability == "place_battery" else "💨 放置：%s（在 6\" 内可见位置点击落点）｜ 右键取消" % plbl
		elif _killzone.interaction_mode == "pick_enemy":
			if _killzone.pick_ability == "tac_26_intercept":
				_guide_lbl.text = "拦截敌方计划 · 点击 3″ 内高亮的有效目标"
			elif _killzone.pick_ability == "tac_surveil":
				_guide_lbl.text = "📡 点击 6\" 外可见的敌方就绪特工进行侦查 ｜ 右键取消"
			else:
				_guide_lbl.text = "💫 点击 6\" 内可见的敌方特工投掷震荡手雷 ｜ 右键取消"
		else:
			var aop: Dictionary = engine.get_op(str(engine.state["active_op_uid"]))
			_guide_lbl.text = "⚡ 【%s】听候指令 — 按 [1]~[9] 触发技能槽，[Space] 结束激活" % str(aop.get("name", ""))
	else:
		var va: int = engine.get_total_vp("A")
		var vb: int = engine.get_total_vp("B")
		var res_str := "双方浴血平局！" if va == vb else "%s获胜！" % str(engine.state["sides"]["A" if va > vb else "B"]["name"])
		_guide_lbl.text = "🏆 %s  最终比分 %d : %d" % [res_str, va, vb]

	_hover_lbl.visible = not _hover_text_cache.is_empty()
	_hover_lbl.text = _hover_text_cache


func _sync_edge_squad_medallions() -> void:
	var active_uid: String = str(engine.state.get("active_op_uid", ""))
	var sel_uid: String = _killzone.selected_uid if _killzone != null else ""
	var live_uids := {}

	for op_v in engine.state["operatives"]:
		var op: Dictionary = op_v
		var uid: String = str(op["uid"])
		live_uids[uid] = true
		var is_left: bool = (str(op["side"]) == "A")
		var med: KTWidgets.SquadMedallion = null

		if _medallions_by_uid.has(uid) and is_instance_valid(_medallions_by_uid[uid]):
			med = _medallions_by_uid[uid]
		else:
			med = KTWidgets.SquadMedallion.new()
			_medallions_by_uid[uid] = med
			if is_left:
				_left_squad_box.add_child(med)
			else:
				_right_squad_box.add_child(med)
			var bound_uid: String = uid
			med.clicked_unit.connect(func():
				var cur_op: Dictionary = engine.get_op(bound_uid)
				if cur_op.is_empty():
					return
				if bool(cur_op["incapacitated"]):
					_notify_illegal_click("该特工已阵亡", cur_op.get("pos", Vector2(15.0, 11.0)))
					return
				if engine.is_ai_turn():
					_notify_illegal_click("敌方回合行动中", cur_op.get("pos", Vector2(15.0, 11.0)))
					return
				var ph: String = str(engine.state.get("phase", ""))
				if ph == "DEPLOY" and not bool(cur_op.get("deployed", false)):
					# Still in the drop zone: clicking the roster card picks it up for placement
					# instead of flying the camera to its off-board (-99,-99) parking spot.
					if str(cur_op["side"]) == engine.deploy_side():
						_killzone.start_deploy_mode(bound_uid)
						KTSfx.play("card_lift", -5.0, 0.05)
					else:
						var ds_now: String = engine.deploy_side()
						var ds_name: String = str(engine.state["sides"][ds_now]["name"]) if not ds_now.is_empty() else ""
						_notify_illegal_click(("轮到【%s】部署" % ds_name) if not ds_name.is_empty() else "当前不可部署该特工", Vector2(15.0, 11.0))
					_refresh_all_ui()
					return
				if _killzone.interaction_mode != "idle":
					_killzone.hovered_uid = bound_uid
					var cmd_uid: String = str(engine.state.get("active_op_uid", ""))
					if cmd_uid.is_empty():
						cmd_uid = _killzone.selected_uid
					var cmd_op: Dictionary = engine.get_op(cmd_uid)
					var hint_msg: String = ("正在指挥【%s】" % str(cmd_op["name"])) if not cmd_op.is_empty() else "请先完成当前操作"
					_notify_illegal_click(hint_msg, cur_op.get("pos", cmd_op.get("pos", Vector2(15.0, 11.0))), KTTheme.COL_GOLD_BRIGHT)
					_killzone.request_hud_redraw()
					return
				_killzone.focus_on_operative(bound_uid)
				if ph == "FIREFIGHT" and str(engine.state["active_op_uid"]).is_empty() and cur_op["side"] == engine.state["turn_side"]:
					_inspected_enemy_uid = ""
					_killzone.selected_uid = bound_uid
					_refresh_all_ui()
					return
				_on_board_operative_clicked(bound_uid)
			)
			med.card_requested.connect(_open_operative_details.bind(bound_uid))
			med.hover_unit_changed.connect(func(hov: bool):
				if _killzone != null:
					if hov:
						_killzone.hovered_uid = bound_uid
					elif _killzone.hovered_uid == bound_uid:
						_killzone.hovered_uid = ""
					_killzone.queue_redraw()
					_killzone.request_hud_redraw()
			)

		var st_tex := KTData.operative_headshot(op)
		var ready_flag: bool = bool(op["ready"])
		var ord_str: String = str(op["order"])
		var ord_tex: Texture2D = KTTheme.order_token_tex(ord_str, ready_flag)

		med.setup(op, is_left, uid == active_uid, uid == sel_uid, st_tex, ord_tex)
		# Not yet on the table: dim its card so it doesn't read as "click me to look at it".
		med.modulate.a = 1.0 if bool(op.get("deployed", true)) else 0.62
	for uid: String in _medallions_by_uid.keys():
		if not live_uids.has(uid):
			var med: KTWidgets.SquadMedallion = _medallions_by_uid[uid]
			if is_instance_valid(med):
				med.get_parent().remove_child(med)
				med.queue_free()
			_medallions_by_uid.erase(uid)


func _secret_step_info() -> Dictionary:
	if engine.state.is_empty() or str(engine.state.get("mode", "")) != "hotseat" or not _hotseat_privacy_enabled:
		return {}
	var phase: String = str(engine.state["phase"])
	if phase in ["SELECT", "EQUIP", "TACOP"]:
		var s: String = engine.setup_side()
		if s.is_empty():
			return {}
		var lbl_map: Dictionary = {
			"SELECT": "秘密选择出战特工",
			"EQUIP": "秘密选择战前装备",
			"TACOP": "秘密选择次要任务",
		}
		return {"side": s, "sig": "%s_%s" % [phase, s], "step": str(lbl_map.get(phase, phase))}
	if phase == "STRATEGY":
		var ts: String = str(engine.state["turn_side"])
		if engine.needs_primary_op(ts):
			return {"side": ts, "sig": "PRIMARY_%s" % ts, "step": "秘密选择主要行动"}
	return {}


func _needs_hotseat_curtain() -> bool:
	var info: Dictionary = _secret_step_info()
	if info.is_empty():
		return false
	var side: String = str(info["side"])
	return (not _hotseat_last_actor.is_empty()) and side != _hotseat_last_actor and _hotseat_acked_sig != str(info["sig"])


func _ack_hotseat_curtain() -> void:
	var info: Dictionary = _secret_step_info()
	if info.is_empty():
		return
	_hotseat_acked_sig = str(info["sig"])
	_hotseat_last_actor = str(info["side"])
	KTSfx.play("order_servo", -4.0, 0.04)
	_refresh_all_ui()


func _build_hotseat_curtain(info: Dictionary) -> void:
	var side: String = str(info["side"])
	var sname: String = str(engine.state["sides"][side]["name"])
	var acc: Color = KTTheme.COL_IMPERIAL if side == "A" else KTTheme.COL_NURGLE
	var pnl := PanelContainer.new()
	pnl.name = "hotseat_curtain_panel"
	pnl.size_flags_vertical = Control.SIZE_SHRINK_END
	pnl.add_theme_stylebox_override("panel", KTTheme.panel("primary", acc))
	_context_hb.add_child(pnl)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	pnl.add_child(vb)
	var lbl := Label.new()
	lbl.text = "🙈 同屏秘密阶段交接  ·  请将屏幕交给【%s】统帅（%s）" % [sname, str(info["step"])]
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 15)
	lbl.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
	vb.add_child(lbl)
	var ack_b := Button.new()
	ack_b.name = "hotseat_ack_btn"
	ack_b.focus_mode = Control.FOCUS_NONE
	ack_b.text = "👁️ 我是【%s】统帅 · 展开秘密面板 [Space]" % sname
	ack_b.custom_minimum_size = Vector2(360, 50)
	ack_b.add_theme_font_size_override("font_size", 15)
	KTTheme.apply_accent_button(ack_b, acc, 0.34)
	KTWidgets.attach_button_juice(ack_b, 1.04, "order_servo")
	ack_b.pressed.connect(_ack_hotseat_curtain)
	vb.add_child(ack_b)


func _rebuild_bottom_game_hud() -> void:
	_hide_skill_tooltip()
	_strategy_picker.hide()
	_enemy_inspection.hide()
	_active_hotbar_slots.clear()

	for c in _context_hb.get_children():
		_context_hb.remove_child(c)
		c.queue_free()
	for slot in get_hotbar_slots():
		slot.get_parent().remove_child(slot)
		slot.queue_free()
	for c in _weapon_hb.get_children():
		_weapon_hb.remove_child(c)
		c.queue_free()

	var phase: String = str(engine.state["phase"])
	var active_uid: String = str(engine.state.get("active_op_uid", ""))

	var sec_info: Dictionary = _secret_step_info()
	if not sec_info.is_empty():
		if _needs_hotseat_curtain():
			_hero_panel.visible = false
			_skill_bar_panel.visible = false
			_weapon_strip.visible = false
			_context_stage.visible = true
			_guide_lbl.text = "🙈 同屏秘密阶段：请【%s】统帅接手屏幕后点击确认或按 [Space]" % str(engine.state["sides"][str(sec_info["side"])]["name"])
			_build_hotseat_curtain(sec_info)
			return
		_hotseat_last_actor = str(sec_info["side"])
	elif str(engine.state.get("mode", "")) == "hotseat":
		if phase == "DROPZONE":
			_hotseat_last_actor = engine.setup_side()
		elif phase == "EQDEPLOY" and not engine.eq_deploy_side().is_empty():
			_hotseat_last_actor = engine.eq_deploy_side()
		elif phase == "DEPLOY" and not engine.deploy_side().is_empty():
			_hotseat_last_actor = engine.deploy_side()
		elif phase in ["STRATEGY", "FIREFIGHT"]:
			_hotseat_last_actor = str(engine.state["turn_side"])
	if engine.state.has("ld_fear") and not _dice_modal.visible:
		var offer_ld: Dictionary = engine.state["ld_fear"]
		_context_stage.show()
		_skill_bar_panel.hide()
		_weapon_strip.hide()
		_guide_lbl.text = "惊惧突袭 · 选择一名敌人，至其下次激活结束 APL -1"
		var finish := func(uid: String):
			LD.resolve_fear(engine,uid)
			if not active_uid.is_empty() and not engine.has_guard_interrupt():
				engine.complete_operative_action(engine.get_op(active_uid))
			_refresh_all_ui()
		var targets: Array = offer_ld.choices.map(func(uid):return engine.get_op(uid)).filter(func(o):return engine._on_board(o))
		if not targets.is_empty():
			_kasrkin_button("惊惧突袭 · %d CP" % engine.hoa_ploy_cost(engine.get_op(offer_ld.source).side,"ld_fear"),func():
				_kasrkin_operative_menu("惊惧突袭",targets,finish))
		_kasrkin_button("跳过",finish.bind(""))
		return
	if engine.state.has("ld_ghost_offer") and not _dice_modal.visible:
		_context_stage.show()
		_skill_bar_panel.hide()
		_weapon_strip.hide()
		var charged := engine.get_op(engine.state["ld_ghost_offer"])
		var charger := engine.get_op(active_uid)
		_guide_lbl.text = "幽火 · %s 方可对冲锋的 %s 造成 D3 点伤害" % [charged.side, charger.name]
		for fire in [true,false]:
			_kasrkin_button("发动幽火" if fire else "跳过",func():
				engine.state.erase("ld_ghost_offer")
				if fire:
					LD.ghost_damage(engine,charged,charger)
				engine.complete_operative_action(charger)
				_refresh_all_ui())
		return
	if not _dice_modal.visible and _build_ci_interruption():
		return
	if not engine.has_guard_interrupt() and not _dice_modal.visible:
		if _build_hoa_interruption():
			return
		if not engine.kasrkin_medic_offer().is_empty():
			_build_kasrkin_medic_offer()
			return
		if engine.kasrkin_free_action().is_empty() and not engine.kasrkin_followup().is_empty():
			_build_kasrkin_followup()
			return

	if _refresh_enemy_inspection() and phase == "FIREFIGHT":
		_skill_bar_panel.hide()
		_weapon_strip.hide()
		_context_stage.hide()
		return

	# Active operative actions stay in the bottom hotbar.
	if phase == "FIREFIGHT" and not active_uid.is_empty() and not engine.is_ai_turn():
		_context_stage.visible = false
		var op: Dictionary = engine.get_op(active_uid)
		_populate_hero_and_hotbar(op)
		return

	# The context stage is reserved for setup, initiative, strategy and the final result.
	_skill_bar_panel.visible = false
	_weapon_strip.visible = false
	_context_stage.visible = true

	if phase == "DROPZONE":
		_build_dropzone_choice()

	elif phase == "SELECT":
		_build_roster_select()

	elif phase == "ROSTER_REVEAL":
		_build_roster_reveal()

	elif phase == "EQUIP":
		_build_equip_select()

	elif phase == "EQUIPMENT_REVEAL":
		_build_equipment_reveal()

	elif phase == "TACOP":
		_build_tacop_choice()

	elif phase == "EQDEPLOY":
		_build_eq_deploy_cards()

	elif phase == "DEPLOY":
		_build_deploy_cards()

	elif phase == "INITIATIVE":
		var roll_btn := Button.new()
		roll_btn.focus_mode = Control.FOCUS_NONE
		roll_btn.text = ("🎴  继续第 %d 转折点先手权卡步骤  [Space]" if engine.init_pending() else "🎲  投掷第 %d 转折点先攻权对抗骰  [Space]") % int(engine.state["tp"])
		roll_btn.custom_minimum_size = Vector2(450, 62)
		roll_btn.size_flags_vertical = Control.SIZE_SHRINK_END
		roll_btn.add_theme_font_size_override("font_size", 18)
		KTTheme.apply_accent_button(roll_btn, KTTheme.COL_GOLD_BRIGHT, 0.36)
		KTWidgets.attach_button_juice(roll_btn, 1.05, "phase_horn")
		roll_btn.pressed.connect(_roll_or_resume_initiative)
		_context_hb.add_child(roll_btn)

	elif phase == "STRATEGY":
		var turn_s: String = str(engine.state["turn_side"])
		if not engine.is_ai_turn() and engine.needs_primary_op(turn_s):
			_build_primary_op_choice(turn_s)
		elif _strategy_on_map or _strategy_targeting():
			var reopen := _title_button(_context_hb, "ReopenStrategy", "返回战略阶段  [Space]", _reopen_strategy, 246)
			reopen.focus_mode = Control.FOCUS_NONE
		else:
			_show_strategy_picker(turn_s)
			_context_stage.hide()

	elif phase == "FIREFIGHT":
		var side: String = engine.state["turn_side"]
		var side_state: Dictionary = engine.state["sides"][side]
		var can_skip: bool = (not engine.is_ai_turn() and side_state["team_id"] == KTEngine.HOA_TEAM
			and engine.count_ready_operatives(side) > 0 and not side_state["used_ploys_tp"].has("hoa_arrogance")
			and int(side_state["cp"]) >= engine.hoa_ploy_cost(side, "hoa_arrogance"))
		var pending_ld := LD.reserves(engine,side)
		if not engine.is_ai_turn() and not pending_ld.is_empty() and engine.can_operative_be_selected_for_turn(pending_ld[0]).ok:
			_context_stage.visible = true
			_guide_lbl.text = "应援而至 · 选择预备队，底座完全在降落区内或接触标识控制范围即可"
			for reserve in pending_ld:
				var reserve_uid: String = reserve["uid"]
				_kasrkin_button("具现 · " + reserve["name"], func():
					_killzone.start_deploy_mode(reserve_uid)
					_refresh_all_ui())
			return
		_context_stage.visible = can_skip
		if can_skip:
			_kasrkin_button("可憎傲慢 · %d CP" % engine.hoa_ploy_cost(side, "hoa_arrogance"), func():
				_use_hoa_ploy(side, "hoa_arrogance"))

	else:
		var over_panel := PanelContainer.new()
		over_panel.size_flags_vertical = Control.SIZE_SHRINK_END
		over_panel.add_theme_stylebox_override(
			"panel",
			KTTheme.make_panel_style(Color(0.04, 0.05, 0.08, 0.95), KTTheme.COL_GOLD_BRIGHT, 12, 2, 16, true)
		)
		_context_hb.add_child(over_panel)

		var ohb := HBoxContainer.new()
		ohb.add_theme_constant_override("separation", 20)
		over_panel.add_child(ohb)

		var sum_l := Label.new()
		var a: Dictionary = engine.state["sides"]["A"]
		var b: Dictionary = engine.state["sides"]["B"]
		sum_l.text = "🏆 终局战果：%s %d VP  vs  %s %d VP\n🂠 揭示主要行动：%s【%s】+%d VP ｜ %s【%s】+%d VP" % [
			a["name"], engine.get_total_vp("A"), b["name"], engine.get_total_vp("B"),
			a["name"], str(KTEngine.PRIMARY_OP_NAMES.get(str(a["primary_op"]), "未选择")), engine.primary_bonus("A"),
			b["name"], str(KTEngine.PRIMARY_OP_NAMES.get(str(b["primary_op"]), "未选择")), engine.primary_bonus("B"),
		]
		sum_l.add_theme_font_size_override("font_size", 20)
		sum_l.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
		ohb.add_child(sum_l)

		var btn_again := Button.new()
		btn_again.focus_mode = Control.FOCUS_NONE
		btn_again.text = "🔄 重新空投再战"
		btn_again.custom_minimum_size = Vector2(180, 46)
		KTTheme.apply_accent_button(btn_again, KTTheme.COL_GOLD_BRIGHT, 0.34)
		KTWidgets.attach_button_juice(btn_again, 1.06, "phase_horn")
		btn_again.pressed.connect(func(): _start_new_battle())
		ohb.add_child(btn_again)


func _show_strategy_picker(turn_side: String) -> void:
	var own_side: String = engine.state["human_side"] if engine.state["mode"] == "ai" else turn_side
	var opposing_side := "B" if own_side == "A" else "A"
	var awaiting_confirmation := engine.strategy_end_pending()
	var can_act := not awaiting_confirmation and not engine.is_ai_turn() and not engine.needs_primary_op(turn_side)
	var teams: Array[Dictionary] = []
	for side: String in [own_side, opposing_side]:
		var state: Dictionary = engine.state["sides"][side]
		teams.append({"side": side, "name": state["name"], "cp": state["cp"], "current": not awaiting_confirmation and turn_side == side,
			"cards": _strategy_cards_for(side, can_act and turn_side == side)})
	_strategy_picker.render(engine.state["sides"][turn_side]["name"], int(engine.state["consecutive_strategy_passes"]), can_act, awaiting_confirmation, teams)
	_strategy_picker.show()


func _strategy_cards_for(side: String, can_act: bool) -> Array[Dictionary]:
	var state: Dictionary = engine.state["sides"][side]
	var groups: Dictionary = {}
	for option in engine.get_strategic_ploy_options(side):
		var key: String = option["ploy_key"]
		if not groups.has(key):
			var alternatives: Array[Dictionary] = []
			groups[key] = alternatives
		groups[key].append(option)

	var cards: Array[Dictionary] = []
	if can_act:
		var plan26 := T26.plan(engine,side)
		if not plan26.is_empty():
			var entry := KTEngine.tac_op_info(plan26.id)
			var reply: bool = plan26.get("reply",false)
			_add_strategy_plan(cards,side,"tac_26_plan",("复选 · " if reply else "战术 · ")+entry.name,
				"从对手提名的三人中选择两名。完成后轮到你使用战略计划。" if reply else entry.rule,false,true)
			if reply:
				return cards
	for key: String in groups:
		var options: Array[Dictionary] = groups[key]
		var desc: String = options[0]["desc"]
		if options.size() > 1:
			match key:
				"战斗条令":
					desc = "从毁灭、战术或突击条令中选择一种，对应的射击或近战获得「平衡」。"
				"任务战术":
					desc = "选择隐匿或交战命令。攻击或反击带该命令的目标时获得「平衡」。"
		cards.append(_strategy_card_entry(side, options, key, desc, can_act))
	for rule in KTData.get_ploys(state["team_id"], "战略计谋"):
		var title: String = rule["title"]
		if not groups.has(title):
			cards.append({"id": "unavailable_" + str(cards.size()), "title": title, "description": rule["body"],
				"cost": "", "disabled": true, "active": false, "status": "未接入"})

	if state["team_id"] == "IMP-KAS":
		var used := state.has("kas_skills")
		_add_strategy_plan(cards, side, "kas_skills", "熟练技巧",
			"选择本转折点适用的熟练技巧。军士在场时最多选两项。", used, can_act and engine.can_use_kasrkin_skills(side))
	if state["team_id"] == LD.TEAM and engine.state["tp"] <= 3:
		var done: bool = state["ld_markers"].size() == 2
		_add_strategy_plan(cards, side, "ld_arrival", "应援而至", "放置两枚具现标识。降落区向外延伸 %d″。" % (engine.state["tp"]*2), done, can_act and not done)
	if state["team_id"] == KTEngine.Celestian.TEAM:
		var used: bool = engine.state["operatives"].any(func(op): return op["side"] == side and op.has("ci_oath_target"))
		var plan := engine.ci_ultimatum(side)
		_add_strategy_plan(cards, side, "ci_ultimatum", "炽誓绝谕",
			"选择 8″ 内的一名敌方特工，由对方接受或拒绝绝谕。每场战斗一次。",
			used, can_act and not plan.get("targets", []).is_empty())
	if engine.state["operatives"].any(func(op):
		return op["side"] == side and op["op_id"] == "dw_disruptor" and not op["incapacitated"]):
		var plan := engine.deathwatch_scrambler(side)
		_add_strategy_plan(cards, side, "dw_omni_scrambler", "先进全相干扰器",
			"选择可见或 6 寸内的一名敌方特工，掷 D6 延后其激活。",
			int(state.get("dw_scrambler_used_tp", 0)) == int(engine.state["tp"]),
			can_act and not plan.get("targets", []).is_empty())
	if (can_act or state.get("tac_revealed", false)) and engine.tac_op_of(side) == "envoy" and int(engine.state["tp"]) >= 2:
		_add_strategy_plan(cards, side, "envoy", "指定特使",
			"指定一名本转折点的特使，不能连续两个转折点指定同一名特工。",
			int(state.get("envoy_tp", 0)) == int(engine.state["tp"]), can_act and engine.can_choose_envoy(side))
	return cards


func _add_strategy_plan(cards: Array[Dictionary], side: String, id: String, title: String,
		desc: String, used: bool, available: bool) -> void:
	var options: Array[Dictionary] = [{"id": id, "cost": 0, "can_use": available, "used": used}]
	cards.append(_strategy_card_entry(side, options, title, desc, available))


func _strategy_card_entry(side: String, options: Array[Dictionary], title: String, desc: String, can_act: bool) -> Dictionary:
	var cp: int = engine.state["sides"][side]["cp"]
	var minimum: int = options[0]["cost"]
	var maximum := minimum
	var active: bool = options[0]["used"]
	var available: Array[Dictionary] = []
	for option in options:
		minimum = mini(minimum, int(option["cost"]))
		maximum = maxi(maximum, int(option["cost"]))
		if can_act and not active and bool(option.get("can_use", true)) and int(option["cost"]) <= cp:
			available.append(option)
	var cost := "%d CP" % minimum if minimum == maximum else "%d–%d CP" % [minimum, maximum]
	var status := "已激活" if active else ("可激活" if not available.is_empty() else ("当前不可用" if can_act else ""))
	return {"id": options[0]["id"], "title": title, "description": desc, "cost": cost,
		"disabled": available.is_empty(), "active": active, "status": status, "options": available}


func _choose_strategy_card(side: String, options: Array[Dictionary]) -> void:
	if not _strategy_picker.visible or options.is_empty():
		return
	if options.size() > 1:
		_kasrkin_menu("选择计谋效果", options.map(func(option): return option["title"]), func(index):
			_play_strategy_option(side, options[index]["id"]), Callable(), "StrategyChoices")
	else:
		_play_strategy_option(side, options[0]["id"])


func _tac26_nominate(side: String, task: Dictionary, picked: Array) -> void:
	if picked.size()==task.count:
		_apply_kasrkin_result(T26.choose(engine,side,picked))
		return
	var pool: Array = task.pool.filter(func(uid):return uid not in picked).map(func(uid):return engine.get_op(uid))
	var caption := "%s · %s %d/%d" % [KTEngine.tac_op_info(task.id).name,"复选" if task.reply else "提名",picked.size()+1,task.count]
	_kasrkin_operative_menu(caption,pool,func(uid):_tac26_nominate.call_deferred(side,task,picked+[uid]))


func _play_strategy_option(side: String, id: String) -> void:
	match id:
		"tac_26_plan":
			var task := T26.plan(engine,side)
			if task.is_empty():
				return
			if task.has("pool"):
				_tac26_nominate(side,task,task.pool if task.pool.size()<=2 else [])
			elif task.count>0:
				_start_kasrkin_point(side,id,KTEngine.tac_op_info(task.id).name)
				_refresh_all_ui()
			else:
				_apply_kasrkin_result(T26.choose(engine,side))
		"ld_arrival":
			_start_kasrkin_point(side, id, "选择具现标识的位置")
			_refresh_all_ui()
		"ld_heal":
			_kasrkin_operative_menu("不灭精魂", engine.legion_wounded(side), func(uid):
				_apply_kasrkin_result(engine.use_strategic_ploy(side, id, uid)), "StrategyChoices")
		"kas_skills":
			_open_kasrkin_skills(side)
		"envoy":
			_kasrkin_operative_menu("指定特使", engine.envoy_candidates(side), func(uid):
				_apply_kasrkin_result(engine.choose_envoy(side, uid)), "StrategyChoices")
		"kas_relocate":
			_kasrkin_operative_menu("转移位置 · 选择起点", engine.kasrkin_relocate_targets(side), func(uid):
				_apply_kasrkin_result(engine.use_strategic_ploy(side, id, uid)), "StrategyChoices")
		"kas_sweep":
			_start_kasrkin_point(side, id, "放置肃清扫荡标识")
			_refresh_all_ui()
		"ci_suspicion":
			var cp: int = engine.state["sides"][side]["cp"]
			var options := engine.ci_suspicion_targets(side).filter(func(entry): return int(entry["cost"]) <= cp)
			var labels := options.map(func(entry): return "%s · %d CP" % [entry["label"], entry["cost"]])
			_kasrkin_menu("怀疑与肃清 · 选择敌方特工或标识", labels, func(index):
				_apply_kasrkin_result(engine.use_strategic_ploy(side, id, options[index]["id"])))
		"ci_ultimatum":
			_kasrkin_operative_menu("炽誓绝谕", engine.ci_ultimatum(side).get("targets", []), func(uid):
				_apply_kasrkin_result(engine.ci_issue_ultimatum(side, uid)))
		"dw_omni_scrambler":
			var plan := engine.deathwatch_scrambler(side)
			if not plan.get("targets", []).is_empty():
				_killzone.start_pick_enemy_mode(plan["source_uid"], plan["targets"])
				_killzone.pick_ability = id
				_refresh_all_ui()
		_:
			_apply_kasrkin_result(engine.use_strategic_ploy(side, id))


func _strategy_targeting() -> bool:
	return _killzone.pick_ability in ["kas_sweep", "dw_omni_scrambler","ld_arrival","tac_26_plan"]


func _view_map_during_strategy() -> void:
	_strategy_on_map = true
	_refresh_all_ui()


func _reopen_strategy() -> void:
	_strategy_on_map = false
	if _strategy_targeting():
		_killzone.clear_interaction()
	_refresh_all_ui()


func _pass_strategy_turn() -> void:
	if _strategy_picker.visible and not engine.is_ai_turn() and not engine.strategy_end_pending():
		KTSfx.play("ui_click", -4.0, 0.04)
		_apply_kasrkin_result(engine.pass_strategy(str(engine.state["turn_side"]), true))


func _confirm_strategy_end() -> void:
	if _strategy_picker.visible and engine.strategy_end_pending():
		KTSfx.play("ui_click", -4.0, 0.04)
		_apply_kasrkin_result(engine.confirm_strategy_end())


func _kasrkin_button(label: String, handler: Callable) -> void:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.text = label
	button.custom_minimum_size = Vector2(144, 48)
	KTTheme.apply_accent_button(button, KTTheme.COL_BRASS)
	button.pressed.connect(handler)
	_context_hb.add_child(button)


func _use_hoa_ploy(side: String, id: String) -> void:
	engine.push_undo()
	if not engine.use_hoa_ploy(side, id):
		engine.undo_stack.pop_back()
		_notify_illegal_click("当前无法使用此交战计谋")
	_refresh_all_ui()


func _build_ci_interruption() -> bool:
	var entry := engine.ci_offer()
	if entry.is_empty():
		return false
	_strategy_picker.hide()
	_guard_prompt.hide()
	_context_stage.visible = true
	_skill_bar_panel.visible = false
	_weapon_strip.visible = false
	var kind: String = entry["kind"]
	var title: String = {"martyr": "殉道", "recount": "传述她迹", "zealot": "热忱信徒",
		"embers": "圣勉烬火", "flagellator": "自动苦行鞭", "ultimatum": "炽誓绝谕"}[kind]
	var source := engine.get_op(entry["source"])
	_setup_wait_pill("%s 方 · %s · %s" % [entry["side"], title, source["name"]])
	if kind == "flagellator":
		_kasrkin_button("掷 D6 使用苦行鞭", _resolve_ci_choice.bind("", "use"))
		_kasrkin_button("跳过", _resolve_ci_choice.bind("", "skip"))
		return true
	if kind == "ultimatum":
		_kasrkin_button("接受绝谕", _resolve_ci_choice.bind("", "accept"))
		_kasrkin_button("拒绝绝谕", _resolve_ci_choice.bind("", "reject"))
		return true
	if entry.get("dirge", false):
		_kasrkin_button("使用殉道悼歌 · 扩大选择范围", _resolve_ci_choice.bind("", "dirge"))
	var targets := KTEngine.CelestianActions.choices(engine, entry)
	if not targets.is_empty():
		_kasrkin_button("选择特工", func():
			_kasrkin_operative_menu(title, targets, func(uid: String):
				if kind in ["martyr", "recount"]:
					var blessings := KTEngine.CelestianActions.blessings(engine, entry, engine.get_op(uid))
					var labels := blessings.map(func(id): return KTEngine.CelestianActions.BLESSINGS[id])
					_kasrkin_menu.call_deferred("选择祷祝", labels, func(index: int): _resolve_ci_choice(uid, blessings[index]))
				else:
					_resolve_ci_choice(uid, "")))
	if kind in ["embers", "recount"] or targets.is_empty():
		_kasrkin_button("跳过", _resolve_ci_choice.bind("", "skip"))
	return true


func _resolve_ci_choice(uid: String, choice: String) -> void:
	if not engine.ci_resolve_offer(uid, choice):
		_notify_illegal_click("当前抉择已不可用")
	_refresh_all_ui()


func _build_hoa_interruption() -> bool:
	var offer := engine.hoa_offer()
	var scheme: Dictionary = engine.state.get("hoa_scheme_offer", {})
	var chain := engine.hoa_chain_offer()
	if offer.is_empty() and scheme.is_empty() and chain.is_empty():
		return false
	_context_stage.visible = true
	_skill_bar_panel.visible = false
	_weapon_strip.visible = false
	if not scheme.is_empty():
		var rules := KTData.get_ploys(engine.state["sides"][scheme["enemy"]]["team_id"], "交战计谋")
		var title: String = scheme["id"]
		for rule in rules:
			if rule["id"] == scheme["id"]:
				title = rule["title"]
				break
		_setup_wait_pill("%s 方 · 邪恶计划：针对 %s" % [scheme["side"], title])
		for use_ploy: bool in [true, false]:
			_kasrkin_button("邪恶计划 · %d CP" % engine.hoa_ploy_cost(scheme["side"], "hoa_venomous_scheme") if use_ploy else "跳过", func():
				if use_ploy:
					engine.push_undo()
				if not engine.resolve_hoa_scheme(use_ploy) and use_ploy:
					engine.undo_stack.pop_back()
				_refresh_all_ui())
	elif not chain.is_empty():
		_setup_wait_pill("%s 方 · 链式陷阱" % chain["side"])
		for use_trap: bool in [true, false]:
			_kasrkin_button("使用链式陷阱" if use_trap else "允许后撤", func():
				var result := engine.resolve_hoa_chain(use_trap)
				_killzone.clear_interaction(bool(result.get("teleported", false)))
				_refresh_all_ui())
	else:
		var captions := {"competition": "残暴竞争", "trophy": "暴力演出", "momentum": "活力激发",
			"flay": "剥皮", "adrenalight": "肾上腺素"}
		var caption: String = captions[offer["kind"]]
		_setup_wait_pill("%s 方 · %s" % [offer["side"], caption])
		_kasrkin_button("确认免费冲刺" if offer["kind"] == "momentum" else "选择特工", func():
			if offer["kind"] == "momentum":
				_finish_hoa_choice(offer["source"])
				return
			var choices: Array = offer["choices"].map(func(uid): return engine.get_op(uid)).filter(func(op):
				return not op.is_empty() and not op["incapacitated"])
			_kasrkin_operative_menu(caption, choices, _finish_hoa_choice))
		if offer["kind"] != "adrenalight":
			_kasrkin_button("跳过", _finish_hoa_choice)
	return true


func _finish_hoa_choice(uid := "") -> void:
	engine.resolve_hoa_offer(uid)
	if engine.hoa_offer().is_empty() and engine.kasrkin_followup().is_empty() and not engine.has_guard_interrupt():
		engine._advance_guard_queue()
	_refresh_all_ui()


func _kasrkin_menu(caption: String, labels: Array, selected: Callable, cancelled := Callable(), popup_name := "") -> void:
	if labels.is_empty():
		return
	var menu := PopupMenu.new()
	if not popup_name.is_empty():
		menu.name = popup_name
	var chosen := [false]
	menu.add_theme_font_size_override("font_size", 19)
	add_child(menu)
	menu.add_separator(caption)
	for index in labels.size():
		menu.add_item(str(labels[index]), index)
	menu.id_pressed.connect(func(index):
		chosen[0] = true
		selected.call(index))
	menu.popup_hide.connect(func():
		if not chosen[0] and cancelled.is_valid():
			cancelled.call_deferred()
		menu.queue_free())
	menu.popup_centered(Vector2i(360, 0))


func _kasrkin_operative_menu(caption: String, choices: Array, selected: Callable, popup_name := "") -> void:
	var labels: Array = choices.map(func(op): return "%s · %s" % [op["name"], op["uid"]])
	_kasrkin_menu(caption, labels, func(index): selected.call(str(choices[index]["uid"])), Callable(), popup_name)


func _open_kasrkin_skills(side: String) -> void:
	if engine.is_ai_turn() or not engine.can_use_kasrkin_skills(side):
		return
	_hide_skill_tooltip()
	move_child(_kasrkin_skill_picker, get_child_count() - 1)
	_kasrkin_skill_picker.open_for(side, engine.kasrkin_skill_limit(side))


func _confirm_kasrkin_skills(side: String, skills: Array[String]) -> void:
	_apply_kasrkin_result(engine.use_kasrkin_skills(side, skills))


func _start_kasrkin_point(uid: String, ability: String, caption: String) -> void:
	_killzone.start_pick_point_mode(uid, caption)
	_killzone.pick_ability = ability
	_guide_lbl.text = caption


func _apply_kasrkin_result(result: Dictionary) -> void:
	if not result.get("ok", false):
		_notify_illegal_click(str(result.get("msg", "行动不可用")))
	else:
		_killzone.clear_interaction()
	_refresh_all_ui()


func _pick_kasrkin_command(uid: String) -> void:
	var labels := ["为一名特工追加技巧"]
	var op := engine.get_op(uid)
	if engine.state["sides"][op["side"]].has("kas_sweep"):
		labels.append("重新放置肃清扫荡标识")
	_kasrkin_menu("战术指挥", labels, func(branch):
		if branch == 1:
			_start_kasrkin_point(uid, "kas_tactical_command", "选择肃清扫荡标识的新位置")
			return
		var choices := engine.unique_action_targets(op, "kas_tactical_command")
		_kasrkin_operative_menu.call_deferred("战术指挥 · 选择特工", choices, func(target_uid):
			var skills := engine.kasrkin_tactical_skills(engine.get_op(target_uid))
			var names := skills.map(func(skill): return KTEngine.KAS_SKILLS[skill])
			_kasrkin_menu.call_deferred("战术指挥 · 追加技巧", names, func(index):
				_apply_kasrkin_result(engine.use_kasrkin_action(uid, "kas_tactical_command", target_uid, skills[index])))))


func _build_kasrkin_medic_offer() -> void:
	var offer := engine.kasrkin_medic_offer()
	var target := engine.get_op(offer["target_uid"])
	_context_stage.visible = true
	_skill_bar_panel.visible = false
	_weapon_strip.visible = false
	_setup_wait_pill("%s 方 · 医务兵可救下 %s" % [offer["side"], target["name"]])
	for accept: bool in [true, false]:
		_kasrkin_button("接受救援" if accept else "放弃救援", func():
			engine.resolve_kasrkin_medic(accept)
			engine.finish_kasrkin_damage_action()
			_refresh_all_ui())


func _build_kasrkin_followup() -> void:
	var offer := engine.kasrkin_followup()
	var hint: String = {"seize": "把握先机 · 1 CP", "relocate": "转移位置", "cover": "掩护撤退 · 1 CP", "hoa_dash": "活力激发 · 免费冲刺",
		"mine_dash": "热熔地雷 · 免费冲刺", "medic_dash": "医务兵 · 救援冲刺", "no_ground_end": "寸土不让 · 1 CP",
		"ci_stride_dash": "疾步 · 免费冲刺", "ci_stride_charge": "疾步 · 免费冲锋，最多 3″"}.get(offer["kind"], "插入行动")
	_context_stage.visible = true
	_skill_bar_panel.visible = false
	_weapon_strip.visible = false
	_setup_wait_pill("%s 方 · %s" % [offer["side"], hint])
	_kasrkin_button("选择标识" if offer["kind"] == "no_ground_end" else "选择特工", func():
		if offer["kind"] == "no_ground_end":
			_pick_kasrkin_tie(offer["side"], true)
			return
		var choices: Array[Dictionary] = []
		for uid: String in offer["uids"]:
			var op := engine.get_op(uid)
			if not op.is_empty() and not op["incapacitated"]:
				choices.append(op)
		_kasrkin_operative_menu(hint, choices, func(uid):
			if offer["kind"] == "cover" and engine.get_op(uid)["order"] == "conceal":
				_kasrkin_menu.call_deferred("掩护撤退 · 射击命令", ["切换为交战", "维持隐匿"], func(index):
					_apply_kasrkin_result(engine.begin_kasrkin_followup(uid, index == 0)))
			else:
				_apply_kasrkin_result(engine.begin_kasrkin_followup(uid))))
	_kasrkin_button("跳过", func():
		engine.skip_kasrkin_followup()
		_refresh_all_ui())


func _pick_kasrkin_tie(side: String, after_firefight: bool) -> void:
	var markers := engine.kasrkin_tie_markers(side, after_firefight)
	_kasrkin_menu("寸土不让 · 选择标识", markers.map(func(marker): return marker["label"]), func(index):
		_apply_kasrkin_result(engine.use_kasrkin_tie(side, markers[index], after_firefight)))


func _setup_wait_pill(msg: String) -> void:
	var wait_p := PanelContainer.new()
	wait_p.size_flags_vertical = Control.SIZE_SHRINK_END
	wait_p.add_theme_stylebox_override("panel", KTTheme.panel("floating", KTTheme.COL_NURGLE))
	var wl := Label.new()
	wl.text = msg
	wl.add_theme_font_size_override("font_size", 16)
	wl.add_theme_color_override("font_color", KTTheme.COL_NURGLE.lightened(0.26))
	wait_p.add_child(wl)
	_context_hb.add_child(wait_p)


## Human-readable edge name of a drop zone rectangle on the 30x22 board.
func _zone_label(dz: Rect2) -> String:
	var w: float = float(engine.state["map"]["width"])
	var h: float = float(engine.state["map"]["height"])
	if dz.size.x >= dz.size.y:
		return "北侧" if dz.get_center().y < h * 0.5 else "南侧"
	return "西侧" if dz.get_center().x < w * 0.5 else "东侧"


## Roll the TP initiative dice, or reopen the roll-off panel if the initiative-card step is still open.
func _roll_or_resume_initiative() -> void:
	if engine.init_pending():
		var st: Dictionary = engine.state["init"]
		_dice_modal.open_initiative(engine, {"roll_a": int(st["roll"]["A"]), "roll_b": int(st["roll"]["B"]), "winner": engine.init_leader()}, false)
	else:
		var res_i: Dictionary = engine.roll_initiative()
		if bool(res_i.get("ok", false)):
			_dice_modal.open_initiative(engine, res_i, false)
	_refresh_all_ui()


## Rulebook p.106: in TP1, as a strategic gambit, each player secretly picks their Primary Op.
func _build_primary_op_choice(side: String) -> void:
	if _primary_pick_side != side:
		_primary_pick_side = side
		_primary_on_map = false
		_primary_op_picker.reset_selection()
	if _primary_on_map:
		_title_button(_context_hb, "ReopenPrimaryOp", "返回主要行动选择  [Space]", _reopen_primary_op, 270).focus_mode = Control.FOCUS_NONE
	else:
		_primary_op_picker.configure(engine.state["sides"][side]["name"], PrimaryOpPicker.options())


func _view_map_during_primary_op() -> void:
	_primary_on_map = true
	_primary_op_picker.remember_hidden()
	_refresh_all_ui()


func _reopen_primary_op() -> void:
	_primary_on_map = false
	_refresh_all_ui()


func _confirm_primary_op() -> void:
	if not _primary_op_picker.visible or engine.is_ai_turn() or _needs_hotseat_curtain():
		return
	var id := _primary_op_picker.selected_id()
	if id.is_empty() or _primary_pick_side != engine.state["turn_side"] or not engine.needs_primary_op(_primary_pick_side):
		return
	var result := engine.choose_primary_op(_primary_pick_side, id)
	if result["ok"]:
		_ai_report.operation(engine, _primary_pick_side, "选择主要行动", KTEngine.PRIMARY_OP_NAMES[id])
		_primary_pick_side = ""
		_primary_on_map = false
		_primary_op_picker.reset_selection()
		_primary_op_picker.remember_hidden()
	else:
		_notify_illegal_click(result["msg"])
	_refresh_all_ui()


func _show_primary_op_details(entry: Dictionary) -> void:
	var body: String = entry["rule"] + "\n\n战斗结束时，额外获得该行动所得 VP 的一半（向上取整）。"
	_card_lightbox.show_card_items(entry["name"], [
		{"title": "规则书原卡", "card": entry["card"]},
		{"title": "游戏内规则", "body": body},
	])


func _dropzone_button(acc: Color) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(230,72)
	b.size_flags_vertical = Control.SIZE_SHRINK_END
	b.add_theme_font_size_override("font_size",15)
	KTTheme.apply_accent_button(b,acc,0.30)
	KTWidgets.attach_button_juice(b,1.05,"order_servo")
	return b



func _build_dropzone_choice() -> void:
	var side: String = engine.setup_side()
	if engine.is_ai_turn():
		_setup_wait_pill("🤖 【%s】正在选择降落区…" % str(engine.state["sides"][side]["name"]))
		return
	var own_rect: Rect2 = engine.state["map"]["drop_zone_a"] if side == "A" else engine.state["map"]["drop_zone_b"]
	var other_rect: Rect2 = engine.state["map"]["drop_zone_b"] if side == "A" else engine.state["map"]["drop_zone_a"]
	var acc: Color = KTTheme.COL_IMPERIAL if side == "A" else KTTheme.COL_NURGLE
	if not engine.state["setup"].get("yielded",false):
		var yield_button := _dropzone_button(acc)
		yield_button.name = "TakeInitiativeReroll"
		yield_button.text = "获得重投先手权卡\n由对手选降落区"
		yield_button.pressed.connect(func():
			engine.yield_prebattle(side)
			_refresh_all_ui()
		)
		_context_hb.add_child(yield_button)
	for opt in [[own_rect, false], [other_rect, true]]:
		var rect: Rect2 = opt[0]
		var swap: bool = opt[1]
		var b := _dropzone_button(acc)
		b.text = "🧭 选择%s降落区\n%.0f\" × %.0f\"" % [_zone_label(rect), rect.size.x, rect.size.y]
		b.pressed.connect(func():
			engine.choose_drop_zone(swap)
			_refresh_all_ui()
		)
		_context_hb.add_child(b)


## Rulebook p.106: each player secretly selects one tac op from their kill team's archetypes.
func _build_tacop_choice() -> void:
	var side: String = engine.setup_side()
	var sname: String = str(engine.state["sides"][side]["name"])
	if engine.is_ai_turn():
		_setup_wait_pill("🤖 【%s】正在秘密选择次要任务…" % sname)
		return
	if _tac_pick_side != side:
		_tac_pick_side = side
		_tac_on_map = false
		_tac_op_picker.reset_selection()
	if _tac_on_map:
		_title_button(_context_hb, "ReopenTacOp", "返回次要任务选择  [Space]", _reopen_tac_op, 270).focus_mode = Control.FOCUS_NONE
	else:
		_tac_op_picker.configure("%s · %d 赛季" % [sname,engine.state.season], engine.tac_op_options(side))


func _view_map_during_tac_op() -> void:
	_tac_on_map = true
	_tac_op_picker.remember_hidden()
	_refresh_all_ui()


func _reopen_tac_op() -> void:
	_tac_on_map = false
	_refresh_all_ui()


func _confirm_tac_op() -> void:
	if not _tac_op_picker.visible or engine.state["phase"] != "TACOP" or engine.is_ai_turn() or _needs_hotseat_curtain():
		return
	var id := _tac_op_picker.selected_id()
	if id.is_empty() or _tac_pick_side != engine.setup_side():
		return
	var result := engine.choose_tac_op(_tac_pick_side, id)
	if result["ok"]:
		_ai_report.operation(engine, _tac_pick_side, "选择次要任务", KTEngine.tac_op_info(id).get("name", id))
		_tac_pick_side = ""
		_tac_on_map = false
		_tac_op_picker.reset_selection()
		_tac_op_picker.remember_hidden()
	else:
		_notify_illegal_click(result["msg"])
	_refresh_all_ui()


func _show_tac_op_details(entry: Dictionary) -> void:
	var items: Array = []
	if not str(entry.get("card", "")).is_empty():
		items.append({"title": "规则书原卡", "card": entry["card"]})
	var body := "公开时机\n%s\n\n%s\n\n计分\n%s" % [entry["reveal"], entry["rule"], entry["scoring"]]
	items.append({"title": "游戏内规则", "body": body})
	_card_lightbox.show_card_items(entry["name"], items)


## Rulebook p.106: each player secretly selects up to 4 equipment options (each at most once).
var _equip_pick: Array = []
var _equip_pick_side: String = ""
var _equip_opts: Dictionary = {}
var _equip_on_map := false

func _build_equip_select() -> void:
	var side := engine.setup_side()
	var side_name: String = engine.state["sides"][side]["name"]
	if engine.is_ai_turn():
		_setup_wait_pill("【%s】正在秘密选择装备…" % side_name)
		return
	if _equip_pick_side != side:
		_equip_pick = engine.default_equipment(side)
		_equip_pick_side = side
		_equip_opts = {}
		_equip_on_map = false
	if _equip_on_map:
		_title_button(_context_hb, "ReopenEquipment", "返回装备选择  [Space]", _reopen_equipment, 246).focus_mode = Control.FOCUS_NONE
	else:
		_equipment_picker.configure(side_name, engine.equipment_options(side), KTEngine.universal_equipment_options(),
				engine.equipment_limit(side), _equip_pick, _equip_opts)


func _view_map_during_equipment() -> void:
	_equip_on_map = true
	_equipment_picker.remember_hidden()
	_refresh_all_ui()


func _reopen_equipment() -> void:
	_equip_on_map = false
	_refresh_all_ui()


func _build_equipment_reveal() -> void:
	if _equip_on_map:
		_title_button(_context_hb, "ReopenEquipmentReveal", "返回装备清单  [Space]", _reopen_equipment, 246).focus_mode = Control.FOCUS_NONE
	else:
		_equipment_picker.configure_reveal(engine)


func _confirm_equipment_screen() -> void:
	if engine.state["phase"] == "EQUIPMENT_REVEAL":
		if _equipment_picker.visible and engine.confirm_equipment_reveal():
			_equipment_picker.remember_hidden()
			_refresh_all_ui()
	else:
		_confirm_equipment_pick()


func _confirm_equipment_pick() -> void:
	if not _equipment_picker.visible or engine.state["phase"] != "EQUIP" or engine.is_ai_turn() or _needs_hotseat_curtain():
		return
	var side := engine.setup_side()
	var omen := engine.hoa_omen_choices(side)
	if not omen.is_empty():
		var labels: Array = omen.map(func(option): return option["name"])
		labels.append("跳过预示")
		_kasrkin_menu("预示 · 随装备公开", labels, func(index):
			_submit_equipment_pick(side, str(omen[index]["uid"]) if index < omen.size() else ""))
		return
	_submit_equipment_pick(side)


func _submit_equipment_pick(side: String, omen := "") -> void:
	var opts := _equip_opts.duplicate()
	if not omen.is_empty():
		opts["hoa_omen"] = omen
	var result := engine.confirm_equipment(side, _equip_pick, opts)
	if result["ok"]:
		_ai_report.operation(engine, side, "确认装备", ", ".join(_equip_pick) if not _equip_pick.is_empty() else "无装备")
		_equip_pick_side = ""
		_equip_opts = {}
		_equip_on_map = false
		_equipment_picker.remember_hidden()
		_refresh_all_ui()


func _show_equipment_details(entry: Dictionary) -> void:
	var title: String = entry["title"]
	var cards: Array = entry.get("cards", [])
	var body: String = entry.get("body", "")
	if not bool(entry.get("implemented", true)):
		body += "\n\n局内效果待实现。"
	_card_lightbox.show_card_items(title, [{"title": title, "body": body, "card": cards[0] if not cards.is_empty() else ""}])


## Rulebook p.105 step 2: each player secretly selects operatives per the team's selection rules.
var _roster_pick: Array = []
var _roster_pick_side: String = ""

func _build_roster_select() -> void:
	var side: String = engine.setup_side()
	var entry: Dictionary = engine.state["sides"][side]
	if engine.is_ai_turn():
		_setup_wait_pill("【%s】正在选择出战特工…" % entry["name"])
		return
	if _roster_pick_side != side:
		_roster_pick = engine.default_roster(side)
		_roster_pick_side = side
		_roster_on_map = false
	if _roster_on_map:
		var reopen := _title_button(_context_hb, "ReopenRoster", "返回特工选择  [Space]", _reopen_roster, 246)
		reopen.focus_mode = Control.FOCUS_NONE
	else:
		_roster_picker.configure(entry["name"], KTData.get_team(entry["team_id"]), _roster_pick)


func _build_roster_reveal() -> void:
	if _roster_on_map:
		_title_button(_context_hb, "ReopenRosterReveal", "返回出战名单  [Space]", _reopen_roster, 246).focus_mode = Control.FOCUS_NONE
	else:
		_roster_picker.configure_reveal(engine.state["sides"], engine.state["setup"]["rosters"])


func _confirm_roster_screen() -> void:
	if engine.state["phase"] == "ROSTER_REVEAL":
		if _roster_picker.visible and engine.confirm_roster_reveal():
			_roster_picker.remember_hidden()
			_refresh_all_ui()
	else:
		_confirm_roster_pick()


func _view_map_during_roster() -> void:
	_roster_on_map = true
	_roster_picker.remember_hidden()
	_refresh_all_ui()


func _reopen_roster() -> void:
	_roster_on_map = false
	_refresh_all_ui()


func _confirm_roster_pick() -> void:
	if not _roster_picker.visible or engine.state["phase"] != "SELECT" or engine.is_ai_turn() or _needs_hotseat_curtain():
		return
	var side := engine.setup_side()
	if "hoa_elixicant" in _roster_pick and KTEngine.validate_roster(KTData.get_team(KTEngine.HOA_TEAM), _roster_pick)["ok"]:
		var drugs := KTEngine.HOA_DRUGS.keys()
		_kasrkin_menu("战斗药剂 · 选择全队配方", drugs.map(func(drug): return KTEngine.HOA_DRUGS[drug]), func(index):
			_submit_roster_pick(side, drugs[index]))
		return
	_submit_roster_pick(side)


func _submit_roster_pick(side: String, drug := "agility") -> void:
	var result := engine.confirm_roster(side, _roster_pick, drug)
	if result["ok"]:
		_ai_report.operation(engine, side, "确认编成", ", ".join(_roster_pick))
		_roster_pick_side = ""
		_roster_on_map = false
		_roster_picker.remember_hidden()
		_refresh_all_ui()


## Deployment hand: one card per undeployed operative of the deploying side. Click a card to pick
## it up, then click a legal spot in the drop zone. Alternates sides automatically per the engine.
func _build_deploy_cards() -> void:
	var ds: String = engine.deploy_side()
	if ds.is_empty():
		return
	var sname: String = str(engine.state["sides"][ds]["name"])
	if engine.is_ai_turn():
		var wait_p := PanelContainer.new()
		wait_p.size_flags_vertical = Control.SIZE_SHRINK_END
		wait_p.add_theme_stylebox_override("panel", KTTheme.panel("floating", KTTheme.COL_NURGLE))
		var wl := Label.new()
		wl.text = "🤖 【%s】正在部署特工…" % sname
		wl.add_theme_font_size_override("font_size", 16)
		wl.add_theme_color_override("font_color", KTTheme.COL_NURGLE.lightened(0.26))
		wait_p.add_child(wl)
		_context_hb.add_child(wait_p)
		return

	var c_acc: Color = KTTheme.COL_IMPERIAL if ds == "A" else KTTheme.COL_NURGLE
	var picked: String = _killzone.deploy_uid if _killzone.interaction_mode == "deploy" else ""
	for op in engine.undeployed_ops(ds):
		var uid: String = str(op["uid"])
		var is_picked: bool = uid == picked
		var card := PanelContainer.new()
		card.custom_minimum_size = Vector2(132, 96)
		card.size_flags_vertical = Control.SIZE_SHRINK_END
		card.mouse_filter = Control.MOUSE_FILTER_STOP
		card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		card.add_theme_stylebox_override("panel", KTTheme.panel("primary" if is_picked else "floating", KTTheme.COL_GOLD_BRIGHT if is_picked else c_acc))
		_context_hb.add_child(card)

		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 4)
		cv.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(cv)

		var pr := TextureRect.new()
		pr.texture = KTData.load_tex(str(op.get("portrait", "")))
		pr.custom_minimum_size = Vector2(0, 48)
		pr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cv.add_child(pr)

		var nl := Label.new()
		nl.text = str(op["name"])
		nl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		nl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		nl.add_theme_font_size_override("font_size", 12)
		nl.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT if is_picked else KTTheme.COL_TEXT)
		nl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cv.add_child(nl)

		card.gui_input.connect(func(ev: InputEvent):
			if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
				KTSfx.play("card_lift", -5.0, 0.05)
				_killzone.start_deploy_mode(uid)
				_refresh_all_ui()
		)

	var hint := Label.new()
	hint.text = "本组还需部署 %d 名" % engine.deploy_remaining_in_group(ds)
	hint.size_flags_vertical = Control.SIZE_SHRINK_END
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", c_acc.lightened(0.3))
	_context_hb.add_child(hint)


## Rulebook p.106 step 3: starting with the initiative player, players alternate setting up one
## item of pre-battle equipment at a time (before operatives are deployed).
func _build_eq_deploy_cards() -> void:
	var side: String = engine.eq_deploy_side()
	if side.is_empty():
		return
	if engine.is_ai_turn():
		_setup_wait_pill("🤖 【%s】正在部署装备…" % str(engine.state["sides"][side]["name"]))
		return
	var acc: Color = KTTheme.COL_IMPERIAL if side == "A" else KTTheme.COL_NURGLE
	var picked: String = _killzone.eq_deploy_kind if _killzone.interaction_mode == "eq_deploy" else ""
	var counts := {}
	for k in engine.eq_pending(side):
		counts[k] = int(counts.get(k, 0)) + 1
	for k_v in counts.keys():
		var kind: String = str(k_v)
		var is_picked: bool = kind == picked
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.text = "🧱 %s ×%d\n%s" % [KTEngine.equipment_item_name(kind), int(counts[k_v]), "▶ 在棋盘上点击放置" if is_picked else "点击选择"]
		b.custom_minimum_size = Vector2(190, 72)
		b.size_flags_vertical = Control.SIZE_SHRINK_END
		b.add_theme_font_size_override("font_size", 14)
		KTTheme.apply_accent_button(b, KTTheme.COL_GOLD_BRIGHT if is_picked else acc, 0.34 if is_picked else 0.22)
		KTWidgets.attach_button_juice(b, 1.04, "card_lift")
		b.pressed.connect(func():
			_killzone.start_eq_deploy_mode(kind)
			_refresh_all_ui()
		)
		_context_hb.add_child(b)
	var rot_b := Button.new()
	rot_b.focus_mode = Control.FOCUS_NONE
	rot_b.text = "⟳ 旋转 90°\n[Q/E]"
	rot_b.custom_minimum_size = Vector2(110, 72)
	rot_b.size_flags_vertical = Control.SIZE_SHRINK_END
	var picked_spec: Dictionary = KTEngine.EQ_ITEM_SPECS.get(picked, {})
	rot_b.disabled = picked.is_empty() or str(picked_spec.get("terrain", "")) == ""
	KTTheme.apply_accent_button(rot_b, acc, 0.20)
	rot_b.pressed.connect(func(): _killzone.eq_deploy_rot = not _killzone.eq_deploy_rot)
	_context_hb.add_child(rot_b)
	var skip_b := Button.new()
	skip_b.focus_mode = Control.FOCUS_NONE
	skip_b.text = "✕ 不部署\n剩余装备"
	skip_b.custom_minimum_size = Vector2(110, 72)
	skip_b.size_flags_vertical = Control.SIZE_SHRINK_END
	KTTheme.apply_accent_button(skip_b, KTTheme.COL_CRIMSON, 0.20)
	skip_b.pressed.connect(func():
		_killzone.clear_interaction()
		engine.skip_equipment_deploy(side)
		_refresh_all_ui()
	)
	_context_hb.add_child(skip_b)


func _on_board_equipment_spot_clicked(kind: String, pos_in: Vector2, rot: bool) -> void:
	if engine.state.is_empty() or engine.is_ai_turn():
		_killzone.clear_interaction()
		_refresh_all_ui()
		return
	var res: Dictionary = engine.deploy_equipment(engine.eq_deploy_side(), kind, pos_in, rot)
	if bool(res.get("ok", false)):
		KTSfx.play("move_confirm", -5.0, 0.04)
		_killzone.clear_interaction()
	else:
		_killzone.spawn_floating_text(pos_in, str(res.get("msg", "")), KTTheme.COL_CRIMSON)
	_refresh_all_ui()


func _on_board_deploy_spot_clicked(uid: String, pos_in: Vector2) -> void:
	if engine.state.is_empty() or engine.is_ai_turn():
		_killzone.clear_interaction()
		_refresh_all_ui()
		return
	if engine.state["phase"] == "FIREFIGHT":
		_legion_arrival(engine.get_op(uid), pos_in)
		return
	var res: Dictionary = engine.deploy_operative(uid, pos_in)
	if bool(res.get("ok", false)):
		KTSfx.play("move_confirm", -5.0, 0.04)
		_killzone.clear_interaction()
		_killzone.sync_visual_positions(true)
	else:
		_killzone.spawn_floating_text(pos_in, str(res.get("msg", "")), KTTheme.COL_CRIMSON)
	_refresh_all_ui()


func _refresh_operative_status() -> void:
	var phase: String = engine.state["phase"]
	var active_uid: String = engine.state.get("active_op_uid", "")
	var op := engine.get_op(active_uid)
	var friendly_side: String = engine.state["human_side"] if engine.state["mode"] == "ai" else engine.state["turn_side"]
	_hero_panel.visible = phase == "FIREFIGHT" and op.get("side", "") == friendly_side
	_hero_overview.visible = not _hero_panel.visible and not engine.state["operatives"].is_empty() and phase in [
		"EQDEPLOY", "DEPLOY", "INITIATIVE", "STRATEGY", "FIREFIGHT", "GAME_OVER"]
	_hero_order_btn.visible = _hero_panel.visible and _has_local_active_operative(active_uid)

	if not _hero_panel.visible:
		_hero_uid = ""
		if _hero_overview.visible:
			_refresh_friendly_roster(friendly_side)
		return

	var previous_uid := _hero_uid
	_hero_uid = active_uid
	_hero_portrait.texture = KTData.operative_headshot(op)
	_hero_name_lbl.text = op["name"]
	_hero_activation_status.text = _operative_activation_status(op)
	_hero_hp_bar.set_hp(op["wounds_cur"], op["wounds_max"], previous_uid == active_uid)
	_hero_hp_lbl.text = "%d / %d" % [op["wounds_cur"], op["wounds_max"]]
	_hero_stat_lbl.text = OperativeDetailsPanel.base_stats(op)

	_hero_carried_lbl.text = _operative_carried_text(op)
	_hero_carried_lbl.visible = not _hero_carried_lbl.text.is_empty()

	var effects := _operative_active_effects(op)
	_hero_effects_lbl.visible = not effects.is_empty()
	_hero_effects_lbl.text = " · ".join(effects)
	_hero_panel.size.y = _hero_panel.get_combined_minimum_size().y


func _operative_activation_status(op: Dictionary) -> String:
	if op["incapacitated"]:
		return "阵亡"
	if not op.get("deployed", false):
		return "预备队" if op["team_id"] == LD.TEAM and engine.state["phase"] != "DEPLOY" else "待部署"
	if op["uid"] == engine.state["active_op_uid"]:
		return "反应中" if engine.state["active_is_counteract"] else "激活中"
	return "就绪" if op["ready"] else "已行动"


func _operative_carried_text(op: Dictionary) -> String:
	var markers: PackedStringArray = []
	var names := {"banner": "旗帜", "retrieval": "回收标记", "intel": "情报标记", "26_intercept":"敌方计划"}
	for marker: Dictionary in op.get("carried", []):
		markers.append(names.get(marker["item"], "任务标记"))
	var dominate := int(op.get("dominate_tokens", 0))
	if dominate > 0:
		markers.append("压制标记 ×%d" % dominate)
	return "" if markers.is_empty() else "携带标识　" + "、".join(markers)


func _can_inspect_enemy(op: Dictionary) -> bool:
	var local_side: String = engine.state["human_side"] if engine.state["mode"] == "ai" else engine.state["turn_side"]
	return not op.is_empty() and op["side"] != local_side and engine._on_board(op) \
		and engine.state["phase"] in ["DEPLOY", "INITIATIVE", "STRATEGY", "FIREFIGHT", "GAME_OVER"] \
		and _killzone.interaction_mode == "idle" and not engine.has_guard_interrupt()


func _refresh_enemy_inspection() -> bool:
	if _inspected_enemy_uid.is_empty():
		return false
	var op := engine.get_op(_inspected_enemy_uid)
	if not _can_inspect_enemy(op):
		_inspected_enemy_uid = ""
		return false
	_enemy_name.text = op["name"]
	_enemy_portrait.texture = KTData.operative_headshot(op)
	_enemy_readout.text = "%s · %s姿态 · 耐伤 %d / %d" % [_operative_activation_status(op),
		"隐匿" if op["order"] == "conceal" else "交战", op["wounds_cur"], op["wounds_max"]]
	_enemy_stats.text = OperativeDetailsPanel.base_stats(op)
	_enemy_inspection.show()
	return true


func _refresh_friendly_roster(friendly_side: String) -> void:
	_left_squad_box.visible = friendly_side == "A"
	_right_squad_box.visible = friendly_side == "B"

	var selected := engine.get_op(_killzone.selected_uid)
	var side: String = engine.state["turn_side"]
	var may_activate: bool = engine.state["phase"] == "FIREFIGHT" and not engine.is_ai_turn() and not engine.has_guard_interrupt()
	var check := engine.can_operative_be_selected_for_turn(selected) if may_activate and not selected.is_empty() else {}
	var can_select: bool = check.get("ok", false)
	var reacting: bool = check.get("counteract", false)
	_hero_activate_conceal.visible = can_select and not reacting
	_hero_activate_engage.visible = can_select
	_hero_activate_engage.text = ("放弃戒备并反应" if selected.get("guard_active",false) else "反应") if reacting else "交战激活"
	_hero_pass_reaction.visible = may_activate and engine.count_ready_operatives(side) == 0
	_overview_activation.visible = can_select or _hero_pass_reaction.visible
	_hero_overview.size.y = _hero_overview.get_combined_minimum_size().y


func _operative_active_effects(op: Dictionary) -> PackedStringArray:
	var effects: PackedStringArray = []
	if KTTheme.is_seeker(op,engine.state):
		effects.append("追踪者")
	if op.get("team_id") == LD.TEAM:
		effects.append("焚身业火 %d" % LD.level(op,engine.state))
		if op.get("ld_arrived",false):
			effects.append("具现")
	if int(op["wounds_cur"]) * 2 < int(op["wounds_max"]):
		effects.append("受创")
	if op["poisoned"] or op.has("hoa_poison"):
		effects.append("中毒")
	var apl_change := engine._op_apl(op) - int(op["apl_base"])
	if apl_change != 0:
		effects.append("%+d APL" % apl_change)
	if op.get("guard_active", false):
		effects.append("戒备")
	if op.get("ci_inspired", false):
		effects.append("圣勉")
	if op.get("ci_fury", false):
		effects.append("怒火")
	if op.get("op_id") == "ci_censor":
		effects.append("虚无力场 %d″" % int(op.get("ci_null_radius", 1)))
	if KTEngine.Celestian.null_field_affects(engine.state, op):
		effects.append("受虚无力场影响")
	if int(engine.state["tp"]) in op.get("ci_suspicion", {}).values():
		effects.append("怀疑")
	if engine.disruption_remaining(op) > 0:
		effects.append("受干扰")
	if KTCombat.is_contagion_affected(op, engine.state):
		effects.append("传染")
	if not op.get("surveilled_by", []).is_empty():
		effects.append("受监控")
	if int(op.get("hoa_intimidated_tp", 0)) == int(engine.state["tp"]):
		effects.append("受恐吓")
	var enemy_side := "B" if op["side"] == "A" else "A"
	var sides: Dictionary = engine.state["sides"]
	if not KTCombat._hoa_omen(op, sides[op["side"]], sides[enemy_side]).is_empty():
		effects.append("预示")
	if KTGeometry.kasrkin_target_scanned({"side": enemy_side, "team_id": sides[enemy_side]["team_id"]}, op, engine.state):
		effects.append("受到扫描")
	var drug: String = KTEngine.HOA_DRUGS.get(op.get("hoa_drug", ""), "")
	if not drug.is_empty():
		effects.append(drug)
	for skill: String in op.get("kas_bonus_skills", []):
		effects.append(KTEngine.KAS_SKILLS.get(skill, skill))
	return effects


func _update_action_stance(op: Dictionary) -> void:
	var ord_str: String = op["order"]
	var can_flip_order: bool = op["actions_taken"].is_empty() and not bool(engine.state["active_is_counteract"])
	_hero_order_btn.disabled = not can_flip_order
	var ord_ico: Texture2D = KTTheme.order_token_tex(ord_str, true)
	_hero_order_btn.icon = ord_ico
	var ico_prefix := "" if ord_ico != null else ("🔵 " if ord_str == "conceal" else "🟠 ")
	if ord_str == "conceal":
		_hero_order_btn.text = ico_prefix + ("隐匿姿态 [C切换]" if can_flip_order else "隐匿姿态 (已锁定)")
		KTTheme.apply_accent_button(_hero_order_btn, KTTheme.COL_IMPERIAL, 0.30 if can_flip_order else 0.14)
	else:
		_hero_order_btn.text = ico_prefix + ("交战姿态 [C切换]" if can_flip_order else "交战姿态 (已锁定)")
		KTTheme.apply_accent_button(_hero_order_btn, Color(0.95, 0.52, 0.18), 0.32 if can_flip_order else 0.14)
	_hero_order_btn.tooltip_text = ""
	if engine.is_auspex_tracking_window(op):
		var side_state: Dictionary = engine.state["sides"][op["side"]]
		var used: bool = side_state["used_ploys_tp"].has("auspex_tracking")
		var cost := engine.deathwatch_ploy_cost(op["side"], "firefight")
		_hero_order_btn.disabled = used or int(side_state["cp"]) < cost
		_hero_order_btn.text = "占卜仪追踪（已用）" if used else "占卜仪追踪 · %d CP" % cost
		_hero_order_btn.tooltip_text = "反应首个行动前切换为%s命令 [C]。每转折点一次。" % ("交战" if ord_str == "conceal" else "隐匿")
		KTTheme.apply_accent_button(_hero_order_btn, KTTheme.COL_GOLD_BRIGHT, 0.30 if not _hero_order_btn.disabled else 0.14)


func _populate_hero_and_hotbar(op: Dictionary) -> void:
	if op.is_empty():
		_skill_bar_panel.hide()
		_weapon_strip.hide()
		return
	var uid: String = op["uid"]
	var is_deathwatch: bool = op.get("team_id") == "IMP-DW"
	var fcol := KTTheme.COL_IMPERIAL if op["side"] == "A" else KTTheme.COL_NURGLE
	_skill_bar_panel.visible = true
	_action_portrait.texture = KTData.operative_headshot(op)
	_action_name.text = op["name"]
	_action_ap.setup(int(op["ap_left"]), int(op["apl_base"]))
	_update_action_stance(op)
	var acts: Dictionary = engine.get_available_actions(op)
	var usable_ranged: Array = engine.get_usable_ranged_weapons(op,false,_killzone.interaction_mode == "guard")
	var on_teleport_pad := not KTGeometry.teleport_destination(op["pos"], engine.state).is_empty()

	_add_hotbar_move_slot(uid, "reposition", "转移", "战术转移 (Reposition)", KEY_1, "1", acts["reposition"], KTTheme.COL_IMPERIAL, on_teleport_pad)
	_add_hotbar_move_slot(uid, "dash", "冲刺", "高速冲刺 (Dash · 3\")", KEY_2, "2", acts["dash"], Color(0.24, 0.78, 0.95))
	_add_hotbar_move_slot(uid, "charge", "冲锋", "突击冲锋 (Charge)", KEY_3, "3", acts["charge"], Color(0.96, 0.55, 0.18), on_teleport_pad)
	_add_hotbar_move_slot(uid, "fall_back", "后撤", "脱离近战 (Fall Back)", KEY_4, "4", acts["fall_back"], KTTheme.COL_VIOLET, on_teleport_pad)
	if acts.has("barricade_move"):
		_add_hotbar_move_slot(uid, "barricade_move", "与掩体移动", "与掩体移动",
			0, "", acts["barricade_move"], KTTheme.COL_IMPERIAL)

	# [5] Shoot Slot
	var shoot_info: Dictionary = acts["shoot"]
	var shoot_dis: bool = not bool(shoot_info["enabled"]) or usable_ranged.is_empty()
	var shoot_armed: bool = _killzone.interaction_mode in ["shoot", "choose_shoot_weapon", "choose_special_ammo"]
	var slot_shoot := _make_skill_slot(
		"combat", "shoot", "射击", "远程射击 (Shoot)",
		str(shoot_info["reason"]) if shoot_dis else "投射三维高低差激光视线并锁定敌军目标开火！",
		"5", int(shoot_info["cost"]), KTTheme.COL_CRIMSON, shoot_dis, shoot_armed, KEY_5
	)
	slot_shoot.triggered.connect(func():
		var choose_weapon: bool = is_deathwatch or op["team_id"] == KTEngine.HOA_TEAM
		if shoot_armed or choose_weapon:
			_killzone.clear_interaction()
		if not shoot_armed and choose_weapon:
			_killzone.selected_uid = uid
			_killzone.interaction_mode = "choose_shoot_weapon"
		elif not shoot_armed and not usable_ranged.is_empty():
			_selected_weapon_idx = clampi(_selected_weapon_idx, 0, usable_ranged.size() - 1)
			_killzone.start_shoot_mode(uid, usable_ranged[_selected_weapon_idx])
		_refresh_all_ui()
	)

	var guard_info: Dictionary = acts["guard"]
	var guard_armed := _killzone.interaction_mode == "guard"
	var slot_guard := _make_skill_slot("combat", "guard", "戒备", "戒备",
			str(guard_info["reason"]), "", int(guard_info["cost"]), KTTheme.COL_GOLD,
			not bool(guard_info["enabled"]), guard_armed, 0)
	slot_guard.triggered.connect(func():
		if not _has_local_active_operative(uid):
			return
		_killzone.clear_interaction()
		if not guard_armed:
			_killzone.selected_uid = uid
			_killzone.interaction_mode = "guard"
		_refresh_all_ui()
	)

	# [6] Melee Fight Slot
	var fight_info: Dictionary = acts["fight"]
	var fight_dis: bool = not bool(fight_info["enabled"])
	var fight_armed: bool = (_killzone.interaction_mode == "fight")
	var hatch_fight: bool = fight_info.get("hatch",false)
	var slot_fight := _make_skill_slot(
		"combat", "fight", "舱门争斗" if hatch_fight else "近战", "舱门争斗" if hatch_fight else "白刃搏杀 (Fight)",
		str(fight_info["reason"]) if fight_dis or hatch_fight else "与控制区内的敌军展开战锤交替出击/招架对决！",
		"6", 1, Color(0.95, 0.28, 0.34), fight_dis, fight_armed, KEY_6
	)
	slot_fight.triggered.connect(func():
		var enemies: Array = engine.fight_targets(op)
		if enemies.size() == 1:
			var e0: Dictionary = enemies[0]
			_on_board_fight_target_clicked(str(e0["uid"]))
		elif fight_armed:
			_killzone.clear_interaction()
			_refresh_all_ui()
		else:
			_killzone.start_fight_mode(uid)
			_refresh_all_ui()
	)

	# [7] Secure Objective Slot
	var sec_info: Dictionary = acts["secure"]
	if engine.mission() == KTEngine.Crit.CELL and KTEngine.Crit.battery(op) != "":
		sec_info = {"enabled":op["ap_left"] >= 1 and not op["actions_taken"].has("tac_pickup") and not op["actions_taken"].has("place_battery"),
			"cost":1,"reason":"将电池放在控制范围内，拾取当次激活不能放置"}
	var sec_dis: bool = not bool(sec_info["enabled"])
	var slot_sec := _make_skill_slot(
		"mission", "secure", KTEngine.Crit.action_name(engine), engine.mission_title(),
		str(sec_info["reason"]), "7", int(sec_info["cost"]), KTTheme.COL_GOLD_BRIGHT, sec_dis, false, KEY_7
	)
	slot_sec.triggered.connect(_perform_mission.bind(uid,""))
	_add_terrain_action_buttons(uid, acts)

	# [8] Unique Action Slot(s)
	var u_idx: int = 0
	for ua_v in engine.get_unique_actions(op):
		var ua: Dictionary = ua_v
		var ab_id: String = str(ua["id"])
		var ab_nm: String = str(ua["name"])
		var hk_num: String = "8" if u_idx == 0 else ("9" if u_idx == 1 else "")
		var kc_u: int = KEY_8 if u_idx == 0 else (KEY_9 if u_idx == 1 else 0)
		var u_cost: int = 0 if ab_id == "eq_resupply" else int(ua.get("cost", 1))
		var needs_pt: bool = bool(ua.get("needs_point", false))
		var needs_tgt: bool = bool(ua.get("needs_target", false))
		var u_armed: bool = (needs_pt and _killzone.interaction_mode == "pick_point" and _killzone.pick_ability == ab_id) or (needs_tgt and _killzone.interaction_mode == "pick_enemy" and _killzone.pick_ability == ab_id)
		var short_u: String = "手环" if ab_id == "dw_cuff" else ab_nm.split("(")[0].split("（")[0].strip_edges().substr(0, 4)
		var group := _group_for_unique_action(ab_id)
		var icon := "grenade" if group == "combat" else ("secure" if ab_id in ["tac_plant_banner", "tac_grab_banner"] else "unique")
		var tint := KTTheme.COL_CRIMSON if group == "combat" else (KTTheme.COL_BRASS if group == "mission" else KTTheme.COL_VIOLET)
		var slot_u := _make_skill_slot(
			group, icon, short_u, ab_nm, str(ua["desc"]),
			hk_num, u_cost, tint, not bool(ua["enabled"]), u_armed, kc_u
		)
		slot_u.name = ab_id
		slot_u.set_meta("ability_id", ab_id)
		slot_u.triggered.connect(func():
			if ab_id in ["tac_26_spoils","tac_26_flares","tac_26_blood","tac_26_destroy"]:
				var near := T26.local_marks(engine,op,ab_id.trim_prefix("tac_"))
				if near.size()>1:
					_kasrkin_menu(ab_nm,near.map(func(m):return "%s · %s"%[T26.label(m),m.pos]),func(i):
						_apply_kasrkin_result(T26.perform(engine,op,ab_id,"",Vector2.INF,i)))
					return
			if ab_id == "dw_cuff":
				_open_cuff_picker(uid)
				return
			if ab_id == "kas_tactical_command":
				_pick_kasrkin_command(uid)
				return
			if ab_id == "kas_no_ground":
				_pick_kasrkin_tie(op["side"], false)
				return
			if needs_pt:
				if u_armed:
					_killzone.clear_interaction()
				else:
					var pt_lbl: String = ab_nm.split("(")[0].split("（")[0].strip_edges()
					_killzone.start_pick_point_mode(uid, pt_lbl)
					_killzone.pick_ability = ab_id
				_refresh_all_ui()
				return
			if needs_tgt:
				if u_armed:
					_killzone.clear_interaction()
				else:
					var cur_op: Dictionary = engine.get_op(uid)
					var t_uids: Array = []
					for st_op in engine.unique_action_targets(cur_op, ab_id):
						t_uids.append(str(st_op["uid"]))
					_killzone.start_pick_enemy_mode(uid, t_uids)
					_killzone.pick_ability = ab_id
				_refresh_all_ui()
				return
			var res: Dictionary = engine.execute_unique_action(uid, ab_id)
			if not bool(res["ok"]):
				_killzone.spawn_floating_text(op["pos"], str(res.get("msg", "")), KTTheme.COL_CRIMSON)
			else:
				KTSfx.play("order_servo", -3.5, 0.05)
				_killzone.spawn_floating_text(op["pos"], "✨ " + ab_nm, KTTheme.COL_VIOLET)
			_refresh_all_ui()
		)
		u_idx += 1

	# [0] Firefight Ploy Slot
	var side_st: Dictionary = engine.state["sides"][op["side"]]
	if side_st["team_id"] == KTEngine.HOA_TEAM and engine.kasrkin_free_action().is_empty():
		_add_hoa_hotbar(op, side_st)
	if side_st["team_id"] == LD.TEAM:
		_legion_hotbar(op)
	var is_aod: bool = side_st["team_id"] == "IMP-AOD"
	var cap_free_ploy: bool = str(op["op_id"]) == "aod_captain" and not bool(side_st.get("heroic_used_tp", false))
	if is_aod and bool(engine.state.get("active_is_counteract", false)) and not side_st["used_ploys_tp"].has("wrath_of_vengeance"):
		var rel_free: bool = str(op["order"]) == "engage" and KTCombat.has_equipment(side_st, "chapterreliquaries")
		var wov_cost: int = 0 if (rel_free or cap_free_ploy) else 1
		var wov_dis: bool = int(side_st["cp"]) < wov_cost
		var slot_wov := _make_skill_slot(
			"other", "ploy", "复仇", "交战计谋：复仇之怒 (%dCP)" % wov_cost,
			"反应期间额外获得 1AP 执行另一项不同行动（持战团圣物且交战姿态 0CP）！",
			"0", 0, KTTheme.COL_GOLD_BRIGHT, wov_dis, false, KEY_0
		)
		slot_wov.triggered.connect(func():
			var res_wov: Dictionary = engine.use_firefight_ploy(str(op["side"]), "wrath_of_vengeance", uid)
			if not bool(res_wov.get("ok", false)):
				_notify_illegal_click(str(res_wov.get("msg", "无法发动复仇之怒")), op["pos"])
			_refresh_all_ui()
		)
	elif is_aod and bool(op["charged_this_tp"]) and not side_st["used_ploys_tp"].has("shock_assault"):
		var sa_cost: int = 0 if cap_free_ploy else 1
		var sa_dis: bool = int(side_st["cp"]) < sa_cost
		var slot_sa := _make_skill_slot(
			"other", "ploy", "突袭", "交战计谋：震慑突袭 (%dCP)" % sa_cost,
			"冲锋后近战获得【震荡】且首次出击伤害 +1（连长每回合首张免费）！",
			"0", 0, KTTheme.COL_GOLD_BRIGHT, sa_dis, false, KEY_0
		)
		slot_sa.triggered.connect(func():
			var res_sa: Dictionary = engine.use_firefight_ploy(str(op["side"]), "shock_assault", uid)
			if not bool(res_sa.get("ok", false)):
				_notify_illegal_click(str(res_sa.get("msg", "无法发动震慑突袭")), op["pos"])
			_refresh_all_ui()
		)
	elif side_st["team_id"] == "CHAOS-PM" and not side_st["used_ploys_tp"].has("virulent_poison") and int(side_st["cp"]) >= 1:
		var has_vp_tgt: bool = not engine._find_virulent_poison_target(str(op["side"]), op).is_empty()
		var slot_vp := _make_skill_slot(
			"other", "ploy", "剧毒", "交战计谋：致命毒素 (1CP)",
			"立即令本特工 3\" 内或 7\" 内可见的最近未中毒敌军感染纳垢毒素！" if has_vp_tgt else "3\" 内或 7\" 内可见范围内无未中毒敌军",
			"0", 0, KTTheme.COL_NURGLE, not has_vp_tgt, false, KEY_0
		)
		slot_vp.triggered.connect(func():
			var res_vp: Dictionary = engine.use_firefight_ploy(str(op["side"]), "virulent_poison", uid)
			if not bool(res_vp.get("ok", false)):
				_notify_illegal_click(str(res_vp.get("msg", "无法发动致命毒素")), op["pos"])
			_refresh_all_ui()
		)

	# [Space] End Activation Slot
	var slot_end := _make_skill_slot(
		"other", "end", "结束", "结束当前特工激活 [Space]",
		"完成本名特工的行动并交还回合控制权。",
		"␣", 0, KTTheme.COL_EMERALD, false, false, 0
	)
	slot_end.triggered.connect(func():
		_end_human_activation()
	)

	# 3. Weapon cards above the hotbar when Shoot Mode is armed. Each card: name + stat line + keyword chips
	#    (hover a chip for the rule's effect, click for the rulebook text).
	if _killzone.interaction_mode == "choose_special_ammo":
		_build_special_ammo_choices(op, _killzone.active_shoot_weapon)
	elif _killzone.interaction_mode in ["shoot", "guard", "choose_shoot_weapon"] and not usable_ranged.is_empty():
		var choose_guard := _killzone.interaction_mode == "guard"
		_selected_weapon_idx = clampi(_selected_weapon_idx, 0, usable_ranged.size() - 1)
		_weapon_strip.visible = true
		for wi in range(usable_ranged.size()):
			var w: Dictionary = usable_ranged[wi]
			var is_sel_w: bool = _killzone.interaction_mode == "shoot" and wi == _selected_weapon_idx
			var idx_w: int = wi
			var card := KTWidgets.WeaponCard.new()
			var shown: Dictionary = _killzone.active_shoot_weapon if is_sel_w and (is_deathwatch or op["team_id"] == KTEngine.HOA_TEAM) else w
			card.setup(shown, is_sel_w, fcol, engine.shooting_action_cost(op, w) if is_deathwatch else 0)
			card.selected.connect(func():
				if choose_guard:
					_choose_guard_weapon(uid, w)
					return
				_selected_weapon_idx = idx_w
				_choose_shoot_weapon(op, w)
			)
			_weapon_hb.add_child(card)
	else:
		_weapon_strip.visible = false
	_layout_action_dock.call_deferred()


func _add_hoa_hotbar(op: Dictionary, side: Dictionary) -> void:
	var uid: String = op["uid"]
	var reaction: bool = engine.state["active_is_counteract"]
	var pain: int = op.get("hoa_pain", 0)
	if pain > 0 and not side.get("hoa_boost_used", false):
		if not reaction:
			var hatred := _make_skill_slot("other", "unique", "黑暗仇恨", "黑暗仇恨 · 痛苦 %d" % pain,
				"支付一枚痛苦，提升 1 APL 直到下一次激活。", "", 0, KTTheme.COL_VIOLET, false, false, 0)
			hatred.triggered.connect(func():
				engine.use_hoa_invigoration(uid, "apl")
				_refresh_all_ui())
		if int(op["wounds_cur"]) < int(op["wounds_max"]):
			var heal := _make_skill_slot("other", "unique", "加速恢复", "加速恢复 · 痛苦 %d" % pain,
				"支付一枚痛苦，恢复 D3+1 耐伤。", "", 0, KTTheme.COL_VIOLET, false, false, 0)
			heal.triggered.connect(func():
				engine.use_hoa_invigoration(uid, "heal")
				_refresh_all_ui())
	var cost := engine.hoa_ploy_cost(op["side"], "hoa_cruel")
	if not reaction and not op["actions_taken"].has("fall_back") and not side["used_ploys_tp"].has("hoa_cruel") and int(side["cp"]) >= cost:
		var cruel := _make_skill_slot("other", "ploy", "残酷诡计", "残酷诡计 · %d CP" % cost,
			"本次激活的后撤少花 1 AP。", "", 0, KTTheme.COL_GOLD_BRIGHT, false, false, 0)
		cruel.triggered.connect(_use_hoa_ploy.bind(op["side"], "hoa_cruel"))


func _group_for_unique_action(ability_id: String) -> String:
	if ability_id in ["eq_smoke", "eq_stun", "hoa_grenade"]:
		return "combat"
	if ability_id.begins_with("tac_") and ability_id not in ["tac_pickup", "tac_plant_device"]:
		return "mission"
	return "other"


func _choose_shoot_weapon(op: Dictionary, weapon: Dictionary) -> void:
	var uid: String = op["uid"]
	if not _has_local_active_operative(uid):
		return
	if engine.can_use_hoa_refined(op, weapon):
		_kasrkin_menu("精炼毒药", ["使用 · 普通伤害 +1", "普通弹药"], func(choice):
			var picked := engine.apply_hoa_refined(op, weapon) if choice == 0 else weapon
			if not picked.is_empty() and _has_local_active_operative(uid):
				_killzone.start_shoot_mode(uid, picked)
				_refresh_all_ui())
		return
	if engine.get_special_ammo_choices(op, weapon).is_empty():
		_killzone.start_shoot_mode(uid, weapon)
	else:
		_killzone.clear_interaction()
		_killzone.selected_uid = uid
		_killzone.active_shoot_weapon = weapon
		_killzone.interaction_mode = "choose_special_ammo"
	_refresh_all_ui()


func _build_special_ammo_choices(op: Dictionary, weapon: Dictionary) -> void:
	var grid := GridContainer.new()
	grid.name = "SpecialAmmo"
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	_weapon_hb.add_child(grid)
	var choices := engine.get_special_ammo_choices(op, weapon)
	choices.push_front("")
	for ammo: String in choices:
		var button := Button.new()
		button.name = ammo if not ammo.is_empty() else "NoAmmo"
		button.text = KTEngine.DW_SPECIAL_AMMO[ammo]["label"] if not ammo.is_empty() else "不使用特制弹药"
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size = Vector2(132, 32)
		KTTheme.apply_accent_button(button, KTTheme.COL_GOLD_BRIGHT, 0.24)
		button.pressed.connect(func():
			if not _has_local_active_operative(op["uid"]) or _killzone.interaction_mode != "choose_special_ammo":
				return
			var profile := engine.apply_special_ammo(op, weapon, ammo)
			if not profile.is_empty():
				_killzone.start_shoot_mode(op["uid"], profile)
			_refresh_all_ui()
		)
		grid.add_child(button)
	_weapon_strip.visible = true


func _perform_mission(uid: String, destination: String) -> void:
	if not _has_local_active_operative(uid):
		return
	var op := engine.get_op(uid)
	var before: int = op["ap_left"]
	var oid: String = engine.get_available_actions(op)["secure"]["obj_id"]
	if engine.mission() == KTEngine.Crit.CELL and KTEngine.Crit.battery(op) != "":
		_killzone.start_pick_point_mode(uid,"能量电池")
		_killzone.pick_ability = "place_battery"
		_guide_lbl.text = "点选控制范围内的电池落点 ｜ 右键取消"
		return
	if destination == "" and oid != "":
		var choices := []
		var labels := []
		var foe := "B" if op["side"] == "A" else "A"
		match engine.mission():
			8:
				choices = [KTEngine.Crit.objective(engine,""),KTEngine.Crit.objective(engine,foe)]
				labels = ["中央点 · 1 VP","敌方点 · 2 VP"]
			KTEngine.Crit.ORB:
				choices = KTEngine.Crit.orb_destinations(engine,oid)
				for goal in choices:
					labels.append("移至 %s"%goal)
			KTEngine.Crit.DATA:
				choices = KTEngine.Crit.data_options(engine,op,oid)
				for choice in choices:
					labels.append("编译数据" if choice == "compile" else "传输 · %d VP"%engine.state["objectives_state"][oid]["data"])
		if choices.size() == 1:
			destination = choices[0]
		elif choices.size() == 2:
			var dialog := ConfirmationDialog.new()
			dialog.title = engine.mission_title()
			dialog.dialog_text = "请选择任务行动"
			dialog.ok_button_text = labels[0]
			dialog.cancel_button_text = "取消"
			dialog.add_button(labels[1],true,"alternate")
			add_child(dialog)
			dialog.confirmed.connect(_perform_mission.bind(uid,choices[0]))
			dialog.custom_action.connect(func(_id):
				dialog.hide()
				_perform_mission(uid,choices[1])
			)
			dialog.visibility_changed.connect(func():
				if not dialog.visible:
					dialog.queue_free()
			)
			dialog.popup_centered()
			return
	var result := engine.execute_secure_objective(uid,destination)
	if result["ok"]:
		var label: String = "传输数据" if destination == "upload" else KTEngine.Crit.ACTIONS[engine.mission()]
		_ai_report.operation(engine,op["side"],label,"%s · %s" % [op["name"],oid],["AP %d → %d" % [before,op["ap_left"]]])
		_killzone.spawn_floating_text(op["pos"],label,KTTheme.COL_GOLD_BRIGHT)
		_refresh_all_ui()
	else:
		_notify_illegal_click(result["msg"],op["pos"])


func _add_terrain_action_buttons(uid: String, actions: Dictionary) -> void:
	for action: String in KTEngine.TERRAIN_ACTIONS:
		if not actions.has(action):
			continue
		var spec: Dictionary = KTEngine.TERRAIN_ACTIONS[action]
		var info: Dictionary = actions[action]
		var slot := _make_skill_slot("mission", action, spec["label"], spec["label"], info["reason"],
			"", int(info["cost"]), KTTheme.COL_BRASS, not info["enabled"], false, 0)
		slot.triggered.connect(_on_terrain_action_pressed.bind(uid, action))


func _on_terrain_action_pressed(uid: String, action: String, target := "") -> void:
	if not _has_local_active_operative(uid):
		return
	var op_pos: Vector2 = engine.get_op(uid)["pos"]
	var ap_before: int = engine.get_op(uid)["ap_left"]
	if target.is_empty():
		var info: Dictionary = engine.get_available_actions(engine.get_op(uid)).get(action,{})
		if info.get("targets",[]).size() > 1:
			_killzone.clear_interaction()
			_killzone.pick_uid = uid
			_killzone.pick_ability = action
			_killzone.passage_choices = info["targets"]
			_killzone.interaction_mode = "passage"
			_guide_lbl.text = "点选高亮的门或破拆墙 ｜ 右键取消"
			return
	var result := engine.execute_terrain_action(uid, action,target)
	if result["ok"]:
		var op := engine.get_op(uid)
		_ai_report.operation(engine, op["side"], "地形行动", "%s · %s · %s" % [op.get("name", uid),
			AIBattleReport.action_text({"kind": action, "target": result["target"]}), result["msg"]],
			["AP %d → %d" % [ap_before, op["ap_left"]]])
		_killzone.clear_interaction()
		_killzone.sync_visual_positions()
		KTSfx.play("order_servo", -3.5, 0.05)
		_killzone.spawn_floating_text(op_pos, result["msg"], KTTheme.COL_GOLD_BRIGHT)
	else:
		_notify_illegal_click(result["msg"], op_pos)
	_refresh_all_ui()


func _toggle_move_mode(uid: String, kind: String, use_teleport: bool) -> void:
	var armed := _killzone.interaction_mode == "move" and _killzone.move_action_kind == kind
	if armed and _killzone.is_picking_teleport_landing() == use_teleport:
		_killzone.clear_interaction()
	else:
		_killzone.start_move_mode(uid, kind, use_teleport)
	_refresh_all_ui()


func _add_hotbar_move_slot(
	uid: String,
	kind: String,
	short_lbl: String,
	full_title: String,
	keycode: int,
	hk_str: String,
	info: Dictionary,
	col: Color,
	show_teleport: bool = false
) -> void:
	var dis: bool = not bool(info["enabled"])
	var armed := _killzone.interaction_mode == "move" and _killzone.move_action_kind == kind
	var picking_teleport := _killzone.is_picking_teleport_landing()
	var cost: int = int(info.get("cost", 1))
	var desc: String = str(info["reason"])
	var slot := _make_skill_slot("movement", kind, short_lbl, full_title, desc, hk_str, cost, col, dis, armed and not picking_teleport, keycode)
	slot.triggered.connect(_toggle_move_mode.bind(uid, kind, false))
	if show_teleport and not dis:
		var label := short_lbl + "（传送）"
		var teleport_slot := _make_skill_slot("movement", kind, label, label, "镜头转向配对传送台，在盘面选择合法落点。",
				"", cost, col, false, armed and picking_teleport, 0)
		teleport_slot.name = "teleport_" + kind
		teleport_slot.triggered.connect(_toggle_move_mode.bind(uid, kind, true))


func _make_skill_slot(
	group: String,
	icon_id: String,
	short_lbl: String,
	full_title: String,
	desc: String,
	hk_str: String,
	ap_cost: int,
	col: Color,
	dis: bool,
	armed: bool,
	keycode: int
) -> KTWidgets.SkillSlot:
	var slot := KTWidgets.SkillSlot.new()
	slot.name = icon_id
	slot.setup(icon_id, short_lbl, full_title, desc, hk_str, ap_cost, col, dis, armed)
	slot.hovered_changed.connect(func(hov: bool, ctrl: Control):
		if hov:
			_show_skill_tooltip(ctrl as KTWidgets.SkillSlot)
		else:
			_hide_skill_tooltip()
	)
	_action_groups[group].add_child(slot)
	if keycode != 0:
		assert(not _active_hotbar_slots.has(keycode), "Duplicate hotbar keycode: %d" % keycode)
		_active_hotbar_slots[keycode] = slot
	return slot


# ==============================================================================
# BOARD SIGNALS & COMBAT LAUNCHERS
# ==============================================================================

func _has_local_active_operative(expected_uid: String = "") -> bool:
	if engine.state.is_empty() or engine.is_ai_turn() or engine.has_guard_interrupt():
		return false
	if not engine.kasrkin_medic_offer().is_empty() or (not engine.kasrkin_followup().is_empty() and engine.kasrkin_free_action().is_empty()):
		return false
	if not engine.hoa_offer().is_empty() or not engine.ci_offer().is_empty() \
			or engine.state.has("hoa_scheme_offer") or engine.state.has("hoa_chain_offer"):
		return false
	if str(engine.state.get("phase", "")) != "FIREFIGHT":
		return false
	var act_uid: String = str(engine.state.get("active_op_uid", ""))
	if act_uid.is_empty():
		return false
	if not expected_uid.is_empty() and act_uid != expected_uid:
		return false
	return true


func _on_board_hover_changed(info: String) -> void:
	_hover_text_cache = info
	if _hover_lbl != null:
		_hover_lbl.visible = not info.is_empty()
		_hover_lbl.text = info


func _build_cuff_picker() -> void:
	_cuff_picker = ColorRect.new()
	_cuff_picker.name = "BioscryerCuff"
	_cuff_picker.color = Color(0.016, 0.019, 0.028, 0.78)
	add_child(_cuff_picker)
	_cuff_picker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_cuff_picker.hide()

	var center := CenterContainer.new()
	_cuff_picker.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var panel := PanelContainer.new()
	panel.name = "CuffWindow"
	panel.add_theme_stylebox_override("panel", KTTheme.make_panel_style(KTTheme.COL_PANEL_ELEV, KTTheme.COL_BRASS, 8, 2, 22, true))
	center.add_child(panel)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 12)
	panel.add_child(body)

	var title := Label.new()
	title.text = "圣图斯-V 型生物监测手环"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
	body.add_child(title)

	_cuff_cards = HBoxContainer.new()
	_cuff_cards.add_theme_constant_override("separation", 12)
	body.add_child(_cuff_cards)

	var cancel := Button.new()
	cancel.name = "CancelCuff"
	cancel.text = "取消  [Esc]"
	cancel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	KTTheme.apply_accent_button(cancel, KTTheme.COL_MUTED, 0.22)
	cancel.pressed.connect(_close_cuff_picker)
	body.add_child(cancel)


func _open_cuff_picker(uid: String) -> void:
	if not _has_local_active_operative(uid):
		return
	var op := engine.get_op(uid)
	var available := engine.get_dw_cuff_choices(op)
	if available.is_empty():
		return
	for child in _cuff_cards.get_children():
		_cuff_cards.remove_child(child)
		child.queue_free()

	var descriptions := {
		"dw_cuff_heal": ["恢复 D3 点耐伤，上限为最大耐伤。", "耐伤已满", KTTheme.COL_EMERALD],
		"dw_cuff_poison": ["移除该特工的毒素指示物。", "当前未中毒", KTTheme.COL_VIOLET],
		"dw_cuff_apl": ["清除该特工的 APL 修正。", "当前无 APL 修正", KTTheme.COL_BRASS],
	}
	for option: String in KTEngine.DW_CUFF_ACTIONS:
		var info: Array = descriptions[option]
		var enabled := option in available
		var card := KTWidgets.StratagemCard.new()
		card.name = option
		card.setup(KTEngine.DW_CUFF_OPTIONS[option], info[0] if enabled else info[1], "0 AP",
			info[2], not enabled, false, _cuff_cards.get_child_count(), "每次激活限一次", false)
		card.custom_minimum_size.x = 210
		card.pivot_offset.x = 105
		card.played.connect(_select_cuff_effect.bind(uid, option))
		_cuff_cards.add_child(card)

	_hide_skill_tooltip()
	move_child(_cuff_picker, get_child_count() - 1)
	_cuff_picker.show()
	_refresh_all_ui()


func _select_cuff_effect(uid: String, option: String) -> void:
	if not _cuff_picker.visible:
		return
	var result := engine.execute_unique_action(uid, option)
	if result["ok"]:
		_killzone.spawn_floating_text(engine.get_op(uid)["pos"], KTEngine.DW_CUFF_OPTIONS[option], KTTheme.COL_VIOLET)
	_close_cuff_picker()


func _close_cuff_picker() -> void:
	_cuff_picker.hide()
	_refresh_all_ui()


func _legion_arrival(op: Dictionary, pos: Vector2) -> void:
	var landing := LD.landing(engine, op, pos)
	if not landing.ok:
		return
	var choices := [""]
	var labels := ["免费转移"]
	if op["op_id"] == "ld_spectral":
		choices.append("dash")
		labels.append("改为免费冲刺")
		if LD.level(op, engine.state) < mini(4,engine.state["tp"] + 1):
			choices.append("fire")
			labels.append("免费转移 · 业火 +1")
	var ways := []
	var options := []
	for order in (["engage"] if landing.forced else ["engage","conceal"]):
		for i in choices.size():
			ways.append([order, choices[i]])
			options.append(("交战" if order == "engage" else "隐匿") + " · " + labels[i])
	_kasrkin_menu("应援而至 · " + op["name"], options, func(i):
		_legion_activate(op, ways[i][0], pos, ways[i][1]))


func _legion_activate(op: Dictionary, order: String, pos: Vector2, ability := "") -> void:
	var act := func(flag: bool):
		var result := engine.activate_operative(op["uid"], order, false, pos, ability, flag)
		if result.ok:
			_killzone.clear_interaction()
			_killzone.selected_uid = op["uid"]
			_killzone.sync_visual_positions(true)
			_inspected_enemy_uid = ""
		else:
			engine.add_log(result.msg)
		_refresh_all_ui()
	if ability != "fire" and LD.banner(engine, op, pos):
		_kasrkin_menu("殁亡旌旗", ["本转折点业火 +1", "保留旌旗"], func(i): act.call(i == 0))
	else:
		act.call(false)


func _legion_hotbar(op: Dictionary) -> void:
	if engine.state["active_is_counteract"]:
		return
	for key in ["ld_form", "ld_martyr"]:
		if not LD.can_pay(engine, op, key):
			continue
		var form: bool = key == "ld_form"
		if not form and op["order"] != "engage":
			continue
		var title := ("取消穿越" if op.get("ld_form", false) else "诡影形体") if form else "永恒殉道者"
		var desc := "下一次移动属性 -2″，可以穿过地形，落点须合法。移动时支付。" if form else "结束激活，未消散时对自身和 2″ 内可见敌人分别造成 D3 点伤害。"
		var slot := _make_skill_slot("other","unique", title, "%s · %d CP" % [title, engine.hoa_ploy_cost(op["side"], key)], desc, "", 0, KTTheme.COL_VIOLET, false, false, 0)
		slot.triggered.connect(func():
			if form:
				op["ld_form"] = not op.get("ld_form", false)
				_refresh_all_ui()
			else:
				_kasrkin_menu(title, ["发动并结束激活","取消"], func(i):
					if i == 0:
						op["ld_martyr"] = true
						_end_human_activation()))


func _activate_local_operative(uid: String, order := "") -> void:
	var op := engine.get_op(uid)
	var check := engine.can_operative_be_selected_for_turn(op)
	if not check["ok"]:
		return
	if op.get("team_id") == LD.TEAM:
		if not op["deployed"]:
			_killzone.start_deploy_mode(uid)
			_refresh_all_ui()
		elif check.counteract and op["op_id"] in LD.SERGEANTS:
			_kasrkin_menu("紧握现实 · 反应命令", ["交战","隐匿"], func(i):
				_commit_local_activation(uid, "engage" if i == 0 else "conceal")
				_refresh_all_ui())
		elif not check.counteract:
			_legion_activate(op, order, op["pos"])
		else:
			_commit_local_activation(uid, "")
			_refresh_all_ui()
		return
	if not check["counteract"]:
		var targets := engine.hoa_darkness_targets(op)
		if not targets.is_empty():
			var labels: Array = targets.map(func(target): return str(target["name"]) + " · " + str(target["uid"]))
			labels.append("跳过")
			_kasrkin_menu("死亡从暗中袭来", labels, func(index):
				var result := _commit_local_activation(uid, order)
				if result["ok"] and index < targets.size() and not result.get("died_to_poison", false):
					engine.get_op(uid)["hoa_darkness_target"] = targets[index]["uid"]
				_refresh_all_ui())
			return
	if check["counteract"] or not engine.can_dw_clear_activation_poison(op):
		_commit_local_activation(uid, order)
		_refresh_all_ui()
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = "圣图斯-V 型生物监测手环"
	dialog.dialog_text = "在毒素结算前使用手环，为 %s 移除毒素？" % op["name"]
	dialog.ok_button_text = "移除毒素后激活"
	dialog.cancel_button_text = "返回"
	dialog.add_button("保留毒素并激活", false, "continue")
	add_child(dialog)
	dialog.confirmed.connect(func():
		_commit_local_activation(uid, order, true)
		dialog.queue_free()
		_refresh_all_ui()
	)
	dialog.custom_action.connect(func(_action):
		_commit_local_activation(uid, order)
		dialog.queue_free()
		_refresh_all_ui()
	)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()


func _commit_local_activation(uid: String, order: String, clear_poison := false) -> Dictionary:
	var tp: int = engine.state["tp"]
	var result := engine.activate_operative(uid, order, clear_poison)
	if result["ok"]:
		_inspected_enemy_uid = ""
		var op := engine.get_op(uid)
		var stance := "交战" if op["order"] == "engage" else "隐匿"
		_ai_report.operation(engine, op["side"], "激活", "%s · %s · %d AP%s" % [op["name"], stance, op["ap_left"],
			" · 反应激活" if result.get("counteract", false) else ""], [], tp)
	return result


func _on_board_operative_clicked(uid: String) -> void:
	if engine.has_guard_interrupt():
		return
	var op: Dictionary = engine.get_op(uid)
	if op.is_empty():
		return
	if _can_inspect_enemy(op):
		_inspected_enemy_uid = uid
		_refresh_all_ui()
		return
	var was_inspecting := not _inspected_enemy_uid.is_empty()
	_inspected_enemy_uid = ""
	if engine.is_ai_turn():
		if was_inspecting:
			_refresh_all_ui()
		_notify_illegal_click("敌方回合行动中", op.get("pos", Vector2(15.0, 11.0)))
		return
	_killzone.selected_uid = uid
	if str(engine.state["phase"]) == "FIREFIGHT":
		var active_uid: String = str(engine.state["active_op_uid"])
		if active_uid.is_empty():
			var chk: Dictionary = engine.can_operative_be_selected_for_turn(op)
			if bool(chk["ok"]):
				KTSfx.play("order_servo", -4.0, 0.04)
				_activate_local_operative(uid)
				return
			_notify_illegal_click(str(chk.get("reason", "当前不可激活该特工")), op.get("pos", Vector2(15.0, 11.0)))
		elif uid != active_uid:
			var act_op: Dictionary = engine.get_op(active_uid)
			_killzone.selected_uid = active_uid
			var act_msg: String = ("请先结束【%s】激活" % str(act_op["name"])) if not act_op.is_empty() else "已有激活特工"
			_notify_illegal_click(act_msg, op.get("pos", Vector2(15.0, 11.0)), KTTheme.COL_GOLD_BRIGHT)
	_refresh_all_ui()


func _on_board_move_committed(waypoints: Array[Vector2]) -> void:
	if not _has_local_active_operative(_killzone.selected_uid):
		_killzone.clear_interaction()
		_refresh_all_ui()
		return
	var uid: String = str(engine.state["active_op_uid"])
	var ap_before: int = engine.get_op(uid)["ap_left"]
	var res: Dictionary = engine.execute_move(uid, _killzone.move_action_kind, waypoints, _killzone.is_picking_teleport_landing())
	if bool(res["ok"]):
		KTSfx.play("move_confirm", -4.0, 0.05)
		var teleported := bool(res.get("teleported", false))
		var moved := engine.get_op(uid)
		if not moved.is_empty():
			_ai_report.operation(engine, moved["side"], "移动", "%s · %s · 实际落点 %s" % [moved["name"], AIBattleReport.action_text({
				"kind": "move", "move_type": _killzone.move_action_kind, "waypoints": waypoints, "teleport": teleported,
			}), moved["pos"]], ["航点 %s" % str(waypoints), "AP %d → %d · 距离 %.2f″（通行附加 %d″）" % [
				ap_before, moved["ap_left"], res.get("distance", 0.0), res.get("passage_cost", 0)]])
		_killzone.clear_interaction(teleported)
		if teleported:
			_killzone.sync_visual_positions(true)
	elif not waypoints.is_empty() and not str(res.get("msg", "")).is_empty():
		_killzone.spawn_floating_text(waypoints[-1], str(res.get("msg", "")), KTTheme.COL_CRIMSON)
	_refresh_all_ui()


func _on_board_point_picked(uid: String, pos_in: Vector2) -> void:
	if _killzone.pick_ability=="tac_26_plan":
		var task := T26.plan(engine,uid)
		if task.is_empty() or engine.is_ai_turn():
			return
		var draft: Array = _killzone.tac_draft+[pos_in]
		if draft.size()==task.count:
			_apply_kasrkin_result(T26.choose(engine,uid,[],draft))
		else:
			_killzone.tac_draft = draft
			_refresh_all_ui()
		return
	if _killzone.pick_ability in T26.POINTS and _has_local_active_operative(uid):
		_apply_kasrkin_result(T26.perform(engine,engine.get_op(uid),_killzone.pick_ability,"",pos_in))
		return
	if _killzone.pick_ability == "place_battery" and _has_local_active_operative(uid):
		engine.place_battery(engine.get_op(uid),pos_in)
		_killzone.clear_interaction()
		_refresh_all_ui()
		return
	if _killzone.pick_ability == "ld_arrival":
		var placed := LD.place(engine,uid,pos_in)
		if not placed.ok:
			_killzone.spawn_floating_text(pos_in,placed.msg,KTTheme.COL_CRIMSON)
		elif engine.state["turn_side"] != uid:
			_killzone.clear_interaction()
		_refresh_all_ui()
		return
	if _killzone.pick_ability == "kas_sweep":
		_apply_kasrkin_result(engine.use_strategic_ploy(uid, "kas_sweep", pos_in))
		return
	if _killzone.pick_ability in ["kas_tactical_command", "kas_place_mine"]:
		_apply_kasrkin_result(engine.use_kasrkin_action(uid, _killzone.pick_ability, "", pos_in))
		return
	if not _has_local_active_operative(uid):
		_killzone.clear_interaction()
		_refresh_all_ui()
		return
	var res: Dictionary = engine.use_smoke_grenade(uid, pos_in)
	if bool(res.get("ok", false)):
		_killzone.clear_interaction()
		KTSfx.play("order_servo", -3.5, 0.05)
		_killzone.spawn_floating_text(pos_in, "💨 烟雾手雷", KTTheme.COL_TEXT)
	else:
		_killzone.spawn_floating_text(pos_in, str(res.get("msg", "")), KTTheme.COL_CRIMSON)
	_refresh_all_ui()


func _on_board_enemy_picked(uid: String, target_uid: String) -> void:
	if _killzone.pick_ability == "dw_omni_scrambler" and not engine.is_ai_turn():
		var result := engine.use_deathwatch_scrambler(uid, target_uid)
		if result["ok"]:
			_killzone.clear_interaction()
			_killzone.spawn_floating_text(engine.get_op(target_uid)["pos"], "受干扰 · D6 = %d" % result["roll"], KTTheme.COL_GOLD_BRIGHT)
		else:
			_notify_illegal_click(result["msg"])
		_refresh_all_ui()
		return
	if not _has_local_active_operative(uid):
		_killzone.clear_interaction()
		_refresh_all_ui()
		return
	var pick_ab: String = _killzone.pick_ability if not _killzone.pick_ability.is_empty() else "eq_stun"
	if pick_ab == "hoa_elixir":
		var target := engine.get_op(target_uid)
		var choices := KTEngine.HOA_DRUGS.keys().filter(func(drug): return drug != target.get("hoa_drug", ""))
		var labels := choices.map(func(drug): return "改用" + KTEngine.HOA_DRUGS[drug])
		choices.push_front("heal")
		labels.push_front("恢复 2D3 耐伤")
		_kasrkin_menu("阴谋团酏剂师", labels, func(index):
			_apply_kasrkin_result(engine.use_hoa_action(uid, "hoa_elixir", target_uid, choices[index])))
		return
	if pick_ab in ["hoa_mark", "hoa_grenade"]:
		_apply_kasrkin_result(engine.execute_target_action(uid, pick_ab, target_uid))
		return
	var res: Dictionary = engine.execute_target_action(uid, pick_ab, target_uid)
	if bool(res.get("ok", false)):
		_killzone.clear_interaction()
		KTSfx.play("order_servo", -3.5, 0.05)
		if pick_ab == "tac_surveil":
			var sv_op: Dictionary = engine.get_op(target_uid)
			if not sv_op.is_empty():
				_killzone.spawn_floating_text(sv_op["pos"], "📡 已被监控", KTTheme.COL_GOLD_BRIGHT)
		var rolls: Array = res.get("rolls", [])
		for r_v in rolls:
			var r_d: Dictionary = r_v
			var v_op: Dictionary = engine.get_op(str(r_d["uid"]))
			if v_op.is_empty():
				continue
			var roll_i: int = int(r_d["roll"])
			var stunned: bool = bool(r_d["stunned"])
			var txt: String = ("💫 震荡 %d：APL-1" % roll_i) if stunned else ("震荡 %d：无效" % roll_i)
			_killzone.spawn_floating_text(v_op["pos"], txt, KTTheme.COL_GOLD_BRIGHT if stunned else KTTheme.COL_MUTED)
	else:
		var t_op: Dictionary = engine.get_op(target_uid)
		var f_pos: Vector2 = t_op["pos"] if not t_op.is_empty() else Vector2(15.0, 11.0)
		_killzone.spawn_floating_text(f_pos, str(res.get("msg", "")), KTTheme.COL_CRIMSON)
	_refresh_all_ui()


func _on_board_shoot_target_clicked(defender_uid: String, shot_eval: Dictionary) -> void:
	if _killzone.interaction_mode != "shoot" or not _has_local_active_operative(_killzone.selected_uid):
		_killzone.clear_interaction()
		_refresh_all_ui()
		return
	var att: Dictionary = engine.get_op(str(engine.state["active_op_uid"]))
	var def: Dictionary = engine.get_op(defender_uid)
	if att.is_empty() or def.is_empty():
		return
	var chosen: Dictionary = _killzone.active_shoot_weapon
	var acts_sh: Dictionary = engine.get_available_actions(att)
	var weapon: Dictionary = {}
	for uw: Dictionary in engine.get_usable_ranged_weapons(att):
		if uw["id"] == chosen.get("id"):
			weapon = engine.apply_special_ammo(att, uw, str(chosen.get("special_ammo", "")))
			if chosen.get("hoa_refined", false):
				weapon = engine.apply_hoa_refined(att, weapon)
			break
	if not bool(acts_sh["shoot"]["enabled"]) or weapon.is_empty():
		_killzone.clear_interaction()
		_notify_illegal_click("当前武器或弹药已不可用" if weapon.is_empty() else str(acts_sh["shoot"]["reason"]), def["pos"])
		_refresh_all_ui()
		return
	if att.get("team_id") == "IMP-DW" or engine.state["map"].has("passage_features"):
		shot_eval = KTGeometry.evaluate_shot(att, def, weapon, engine.state)
		if not shot_eval["valid"]:
			_killzone.clear_interaction()
			_notify_illegal_click(str(shot_eval["reason"]), def["pos"])
			_refresh_all_ui()
			return
	_choose_ci_guardian(def, weapon, func(guardian: Dictionary):
		_choose_hoa_pain_vision(att, _begin_local_shot.bind(att, def, weapon, shot_eval, guardian)))


func _begin_local_shot(use_vision: bool, att: Dictionary, def: Dictionary, weapon: Dictionary, shot_eval: Dictionary, guardian := {}, shell_choice := -1) -> void:
	if not _has_local_active_operative(att["uid"]):
		return
	if shell_choice < 0 and LD.can_shells(engine.state, att, weapon):
		_kasrkin_menu("幽魂子弹",["集中 · 毁灭 1","保留"],func(i):
			_begin_local_shot(use_vision,att,def,weapon,shot_eval,guardian,i))
		return
	var ap_before: int = att["ap_left"]
	engine.push_undo()
	if shell_choice == 0:
		weapon = weapon.duplicate(true)
		weapon["ld_shells"] = true
	if use_vision:
		engine.hoa_pain_vision(att)
	if not engine.commit_shooting_action_cost(att, weapon):
		engine.undo_stack.pop_back()
		return
	if not guardian.is_empty():
		shot_eval = _ci_redirect_shot(att, shot_eval, guardian)
		def = guardian
	var details := ["AP %d → %d · 掩护 %s · 遮挡 %s" % [ap_before, att["ap_left"], shot_eval.get("cover", "none"),
		"有" if shot_eval.get("obscured", false) else "无"]]
	var ammo: String = weapon.get("special_ammo", "")
	if not ammo.is_empty():
		details.append("特制弹药 " + str(KTEngine.DW_SPECIAL_AMMO.get(ammo, {}).get("label", ammo)))
	_ai_report.operation(engine, att["side"], "射击", "%s → %s · %s" % [att["name"], def["name"], weapon["name"]], details)
	_killzone.clear_interaction()
	_hide_skill_tooltip()
	_killzone.play_ranged_salvo_vfx(str(att["uid"]), str(def["uid"]), weapon)

	var sess: Dictionary = KTCombat.create_shooting_session(att, def, weapon, shot_eval, engine.state, engine.rng, true, true)
	_dice_modal.open_shooting(engine, sess, false)
	_refresh_all_ui()


func _on_board_fight_target_clicked(defender_uid: String) -> void:
	var expected_f_uid: String = _killzone.selected_uid if _killzone.interaction_mode == "fight" else ""
	if not _has_local_active_operative(expected_f_uid):
		_killzone.clear_interaction()
		_refresh_all_ui()
		return
	var att: Dictionary = engine.get_op(str(engine.state["active_op_uid"]))
	var def: Dictionary = engine.get_op(defender_uid)
	if att.is_empty() or def.is_empty():
		return
	var fight_info: Dictionary = engine.get_available_actions(att)["fight"]
	if not fight_info["enabled"] or def not in engine.fight_targets(att):
		_notify_illegal_click(str(fight_info["reason"]) if not fight_info["enabled"] else "目标不在近战控制范围内", def["pos"])
		return
	_choose_ci_guardian(def, {}, func(guardian: Dictionary):
		_choose_hoa_pain_vision(att, _begin_local_melee.bind(att, def, guardian)))


func _begin_local_melee(use_vision: bool, att: Dictionary, def: Dictionary, guardian := {}) -> void:
	if not _has_local_active_operative(att["uid"]):
		return
	var ap_before: int = att["ap_left"]
	engine.push_undo()
	if use_vision:
		engine.hoa_pain_vision(att)
	if not engine.commit_melee_action_cost(att):
		engine.undo_stack.pop_back()
		return
	if not guardian.is_empty():
		engine.ci_claim_guardian(guardian)
		def = guardian
	_killzone.clear_interaction()
	_hide_skill_tooltip()
	_killzone.play_melee_engage_vfx(str(att["uid"]), str(def["uid"]))

	var att_w: Dictionary = KTAI.pick_best_melee_weapon(att)
	var def_w: Dictionary = KTAI.pick_best_melee_weapon(def)
	_ai_report.operation(engine, att["side"], "舱门争斗" if KTGeometry.is_in_enemy_control_range(att,att["pos"],engine.state).is_empty() else "近战", "%s → %s" % [att["name"], def["name"]],
		["武器 %s / %s · AP %d → %d" % [att_w.get("name", ""), def_w.get("name", ""), ap_before, att["ap_left"]]])
	var sess: Dictionary = KTCombat.create_melee_session(att, def, att_w, def_w, engine.state, engine.rng, true)
	_dice_modal.open_melee(engine, sess)
	_refresh_all_ui()


func _choose_hoa_pain_vision(op: Dictionary, begin: Callable) -> void:
	if not engine.can_hoa_pain_vision(op):
		begin.call(false)
		return
	_kasrkin_menu("痛苦视界", ["获得一枚痛苦指示物", "直接结算"], func(index): begin.call(index == 0))


func _choose_ci_guardian(target: Dictionary, weapon: Dictionary, begin: Callable) -> void:
	var guardian := engine.ci_guardian(target, weapon)
	if guardian.is_empty() or engine.is_ai_side(target["side"]):
		begin.call({})
		return
	_kasrkin_menu("%s 方 · 守圣者" % target["side"], ["由%s代挡" % guardian["name"], "维持原目标"], func(index: int):
		begin.call(guardian if index == 0 else {}), func(): begin.call({}), "CelestianGuardian")


func _ci_redirect_shot(attacker: Dictionary, original_shot: Dictionary, guardian: Dictionary) -> Dictionary:
	engine.ci_claim_guardian(guardian)
	var shot := original_shot.duplicate(true)
	shot["distance"] = KTEngine.Celestian.distance(engine.state, attacker, guardian)
	return shot


func _choose_guard_weapon(uid: String, weapon: Dictionary) -> void:
	if _killzone.interaction_mode != "guard" or not _has_local_active_operative(uid):
		return
	var ammo := engine.get_special_ammo_choices(engine.get_op(uid), weapon)
	if ammo.is_empty():
		_confirm_guard_weapon(uid, weapon)
		return
	ammo.push_front("")
	var labels := ammo.map(func(id: String): return KTEngine.DW_SPECIAL_AMMO[id]["label"] if not id.is_empty() else "不使用特制弹药")
	_kasrkin_menu("选择戒备弹药", labels, func(index): _confirm_guard_weapon(uid, weapon, ammo[index]), Callable(), "GuardSpecialAmmo")


func _confirm_guard_weapon(uid: String, weapon: Dictionary, ammo := "") -> void:
	if _killzone.interaction_mode != "guard" or not _has_local_active_operative(uid):
		return
	var result := engine.execute_guard(uid, str(weapon["id"]), ammo)
	if not result["ok"]:
		_notify_illegal_click(str(result["msg"]), engine.get_op(uid)["pos"])
	else:
		var op := engine.get_op(uid)
		var ammo_details: Array = ["预留弹药 " + str(KTEngine.DW_SPECIAL_AMMO[ammo]["label"])] if not ammo.is_empty() else []
		_ai_report.operation(engine, op["side"], "戒备", "%s · %s" % [op["name"], weapon["name"]], ammo_details)
		KTSfx.play("order_servo", -3.5, 0.05)
		_killzone.clear_interaction()
	_refresh_all_ui()


func _build_guard_prompt() -> void:
	_guard_prompt = ColorRect.new()
	_guard_prompt.name = "GuardPrompt"
	_guard_prompt.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_guard_prompt.color = Color(0.02, 0.025, 0.04, 0.64)
	_guard_prompt.hide()
	add_child(_guard_prompt)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_guard_prompt.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 470.0
	panel.add_theme_stylebox_override("panel", KTTheme.make_panel_style(KTTheme.COL_PANEL_ELEV, KTTheme.COL_GOLD, 12, 2, 20, true))
	center.add_child(panel)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 12)
	panel.add_child(body)
	_guard_prompt_title = Label.new()
	_guard_prompt_title.add_theme_font_size_override("font_size", 22)
	_guard_prompt_title.add_theme_color_override("font_color", KTTheme.COL_GOLD_BRIGHT)
	body.add_child(_guard_prompt_title)
	_guard_prompt_detail = Label.new()
	_guard_prompt_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_guard_prompt_detail)

	var scroll := ScrollContainer.new()
	scroll.follow_focus = true
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	_guard_prompt_options = VBoxContainer.new()
	_guard_prompt_options.name = "Options"
	_guard_prompt_options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_guard_prompt_options.add_theme_constant_override("separation", 5)
	scroll.add_child(_guard_prompt_options)

	_guard_prompt_decline = Button.new()
	_guard_prompt_decline.name = "Decline"
	_guard_prompt_decline.custom_minimum_size.y = 34.0
	_guard_prompt_decline.focus_mode = Control.FOCUS_NONE
	KTTheme.apply_accent_button(_guard_prompt_decline, KTTheme.COL_MUTED, 0.22)
	_guard_prompt_decline.pressed.connect(func():
		var offer := engine.get_guard_offer()
		if not offer.is_empty():
			var watcher := engine.get_op(offer["uid"])
			_ai_report.operation(engine, watcher["side"], "戒备选择",
				"%s · %s" % [watcher["name"], "结束戒备" if offer["engaged"] else "保留戒备"])
		engine.decline_guard_response()
		_resume_phase_sweep()
		_refresh_all_ui()
	)
	body.add_child(_guard_prompt_decline)


func _guard_offer_is_ai(offer: Dictionary) -> bool:
	return not offer.is_empty() and engine.state.get("mode") == "ai" and offer["side"] != engine.state["human_side"]


func _refresh_guard_prompt(offer: Dictionary) -> void:
	_guard_prompt.visible = not offer.is_empty() and not _guard_offer_is_ai(offer)
	if not _guard_prompt.visible:
		return
	_hide_skill_tooltip()
	var watcher := engine.get_op(offer["uid"])
	var weapon: Dictionary = offer["weapon"]
	_guard_prompt_title.text = "%s · 戒备反应" % watcher["name"]
	if offer["engaged"]:
		_guard_prompt_detail.text = "控制范围内有敌人。选择近战、零距离射击，或结束戒备。"
	else:
		_guard_prompt_detail.text = "用%s对一个有效目标开火，或保留戒备。" % weapon.get("name", "")
	_guard_prompt_decline.text = "放弃并结束戒备" if offer["engaged"] else "暂不开火，保留戒备"
	for child in _guard_prompt_options.get_children():
		_guard_prompt_options.remove_child(child)
		child.queue_free()
	var labels := {"shoot": "射击", "fight": "近战", "point_blank": "零距离射击"}
	var options: Array = offer["options"]
	(_guard_prompt_options.get_parent() as ScrollContainer).custom_minimum_size.y = minf(282.0, options.size() * 40.0)
	for option: Dictionary in options:
		var kind: String = option["kind"]
		var target := engine.get_op(option["target_uid"])
		var target_pos: Vector2 = target["pos"]
		var button := Button.new()
		button.name = "%s_%s" % [kind, option["target_uid"]]
		button.text = "%s · %s" % ["舱门争斗" if option.get("hatch",false) else labels[kind], target["name"]]
		button.tooltip_text = "目标位置 (%.1f″, %.1f″)" % [target_pos.x, target_pos.y]
		button.custom_minimum_size.y = 35.0
		button.focus_mode = Control.FOCUS_NONE
		KTTheme.apply_accent_button(button, KTTheme.COL_GOLD, 0.18)
		button.pressed.connect(_play_guard_response.bind(kind, str(option["target_uid"])))
		_guard_prompt_options.add_child(button)


func _play_guard_response(kind: String, target_uid: String, scan := false) -> void:
	var auto_attack := _guard_offer_is_ai(engine.get_guard_offer())
	var response := engine.begin_guard_response(kind, target_uid)
	if response.is_empty():
		_refresh_all_ui()
		return
	var attacker := engine.get_op(response["uid"])
	var defender := engine.get_op(target_uid)
	_guard_prompt.hide()
	_choose_ci_guardian(defender, response.get("weapon", {}) if kind != "fight" else {}, func(guardian: Dictionary):
		_open_guard_combat(kind, scan, auto_attack, response, attacker, defender, guardian))


func _open_guard_combat(kind: String, scan: bool, auto_attack: bool, response: Dictionary,
		attacker: Dictionary, defender: Dictionary, guardian: Dictionary) -> void:
	var weapon: Dictionary = response.get("weapon", {})
	var shot: Dictionary = response.get("shot_eval", {})
	if kind != "fight":
		shot = DeathwatchCombat.apply_scan(engine, attacker, defender, weapon, shot, scan)
	if not guardian.is_empty():
		if kind == "fight":
			engine.ci_claim_guardian(guardian)
		else:
			shot = _ci_redirect_shot(attacker, shot, guardian)
		defender = guardian
	var target_uid: String = defender["uid"]
	_ai_report.operation(engine, attacker["side"], "戒备触发", "%s → %s · %s" % [
		attacker["name"], defender["name"], {"fight": "近战", "shoot": "射击", "point_blank": "零距离射击"}.get(kind, kind)])
	_guard_prompt.hide()
	_killzone.clear_interaction()
	var session: Dictionary
	if kind == "fight":
		attacker["dw_sweep_targets"] = []
		_killzone.play_melee_engage_vfx(attacker["uid"], target_uid)
		session = KTCombat.create_melee_session(attacker, defender, KTAI.pick_best_melee_weapon(attacker),
				KTAI.pick_best_melee_weapon(defender), engine.state, engine.rng, true)
		session["guard_response"] = true
		_dice_modal.open_melee(engine, session)
	else:
		_killzone.play_ranged_salvo_vfx(attacker["uid"], target_uid, weapon)
		session = KTCombat.create_shooting_session(attacker, defender, weapon, shot, engine.state, engine.rng, kind != "point_blank", true)
		session["guard_response"] = true
		_dice_modal.open_shooting(engine, session, auto_attack)
	_refresh_all_ui()


func _on_combat_vfx_triggered(ev: Dictionary) -> void:
	var kind: String = str(ev.get("kind", ""))
	if kind == "ranged_impact":
		var w_d: Dictionary = ev.get("weapon", {})
		_killzone.play_ranged_resolution_vfx(
			str(ev.get("attacker_uid", "")),
			str(ev.get("defender_uid", "")),
			w_d,
			int(ev.get("dmg", 0)),
			int(ev.get("crits", 0)),
			bool(ev.get("killed", false)),
			bool(ev.get("poisoned", false))
		)
		_refresh_all_ui()
	elif kind == "melee_step":
		var wm_d: Dictionary = ev.get("weapon", {})
		_killzone.play_melee_step_vfx(
			str(ev.get("actor_uid", "")),
			str(ev.get("target_uid", "")),
			str(ev.get("action", "strike_norm")),
			wm_d,
			int(ev.get("dmg", 0)),
			bool(ev.get("killed", false))
		)
		_refresh_all_ui()


func _on_initiative_modal_finished() -> void:
	_killzone.restore_post_combat_camera()
	_refresh_all_ui()


func _on_combat_modal_finished(sess: Dictionary) -> void:
	engine.state.erase("hatch_duel")
	_killzone.restore_post_combat_camera()
	_ai_decision_agent.discard_activation_steps("交战结算完毕，按实际伤亡重新评估")
	engine.finish_kasrkin_damage_action()
	engine.ci_after_combat(sess)
	var def: Dictionary = engine.get_op(str(sess.get("defender_uid", "")))
	var att: Dictionary = engine.get_op(str(sess.get("attacker_uid", "")))
	if not att.is_empty() and not def.is_empty():
		var combat := "射击" if sess.get("kind") == "shooting" else "近战"
		_ai_report.note(engine, "交战结果", "%s · %s 剩余 %d 耐伤，%s 剩余 %d 耐伤" % [combat, att["name"], att["wounds_cur"], def["name"], def["wounds_cur"]])
	if str(sess.get("kind", "")) == "shooting":
		var dmg: int = int(sess.get("total_damage_dealt", 0))
		var m_total: int = int(sess.get("multi_total", 1))
		if m_total > 1:
			engine.add_log("💥 【%s】%s扫射结算完毕（共 %d 个目标，末目标伤害 %d）" % [
				str(att.get("name", "")),
				"爆炸" if str(sess.get("multi_mode", "")) == "blast" else "洪流",
				int(sess.get("multi_index", m_total)),
				dmg
			])
		elif not def.is_empty():
			engine.add_log("🎯 【%s】射击【%s】造成 %d 点伤害%s" % [
				str(att.get("name", "")), str(def["name"]), dmg,
				"（已击杀！）" if bool(def["incapacitated"]) else ""
			])
	else:
		if not def.is_empty() and bool(def["incapacitated"]):
			_killzone.spawn_floating_text(def["pos"], "💀 近战斩杀!", KTTheme.COL_CRIMSON)
		if not att.is_empty() and bool(att["incapacitated"]):
			_killzone.spawn_floating_text(att["pos"], "💀 反击倒下!", KTTheme.COL_CRIMSON)

	var sweep_uid: String = sess.get("dw_sweep_next", "")
	var sweep := {} if sweep_uid.is_empty() else {"source": att["uid"], "target": sweep_uid, "weapon": sess["att"]["weapon"]}
	if sess.get("guard_response", false):
		if not sweep.is_empty() and _play_phase_sweep(sweep, true):
			_refresh_all_ui()
			return
		var rearm: String = sess.get("dw_rearm_guard", "")
		if engine.is_ai_side(sess["attacker_side"]):
			rearm = DeathwatchCombat.rearm_weapon(engine, sess["attacker_uid"])
		engine.finish_guard_response(rearm)
	else:
		if not sweep.is_empty():
			engine.state["dw_pending_sweep"] = sweep
		engine.complete_operative_action(att)
	_resume_phase_sweep()
	engine.finish_kasrkin_forced_activation()

	_refresh_all_ui()


func _resume_phase_sweep() -> void:
	if not engine.state.has("dw_pending_sweep") or engine.has_guard_interrupt():
		return
	var followup: Dictionary = engine.state["dw_pending_sweep"]
	engine.state.erase("dw_pending_sweep")
	if not _play_phase_sweep(followup):
		engine._advance_guard_queue()


func _play_phase_sweep(followup: Dictionary, within_guard := false) -> bool:
	var attacker := engine.get_op(followup["source"])
	var target := engine.get_op(followup["target"])
	var current_uid: String = engine.state.get("guard_combat_uid" if within_guard else "active_op_uid", "")
	if current_uid != followup["source"] or attacker.is_empty() or attacker["incapacitated"] or target not in KTGeometry.is_in_enemy_control_range(attacker, attacker["pos"], engine.state):
		return false
	var next := KTCombat.create_melee_session(attacker, target, followup["weapon"],
		KTAI.pick_best_melee_weapon(target), engine.state, engine.rng, true)
	next["forced_sweep"] = true
	next["guard_response"] = within_guard
	_killzone.play_melee_engage_vfx(attacker["uid"], target["uid"])
	_dice_modal.open_melee(engine, next)
	return true


# ==============================================================================
# AI TURN CHOREOGRAPHER
# ==============================================================================

func _run_ai_step() -> void:
	if engine.state.has("t26_events") or _is_any_modal_overlay_open() or not engine.ci_offer().is_empty():
		return
	var guard_offer := engine.get_guard_offer()
	if _guard_offer_is_ai(guard_offer):
		var option := DeathwatchCombat.guard_response(engine, guard_offer)
		_ai_report.note(engine, "戒备判定", "%s · %s" % [guard_offer["uid"], "继续等待或结束戒备" if option.is_empty() else AIBattleReport.action_text(option)])
		if option.is_empty():
			engine.decline_guard_response()
			_refresh_all_ui()
		else:
			_play_guard_response(option["kind"], option["target_uid"], option.get("auspex", false))
		return
	if engine.has_guard_interrupt() or not engine.is_ai_turn():
		return
	if not engine.kasrkin_medic_offer().is_empty() or not engine.kasrkin_followup().is_empty():
		return
	if not engine.hoa_offer().is_empty() or engine.state.has("hoa_scheme_offer") or engine.state.has("hoa_chain_offer"):
		return
	_sync_ai_undo_guard()

	var ai_side: String = str(engine.state["turn_side"])
	var phase: String = str(engine.state["phase"])

	if phase == "DROPZONE":
		# AI keeps the zone the map assigns it (both are mirror images on the official layouts)
		engine.choose_drop_zone(false)
		_ai_report.note(engine, "选择降落区", "保留地图分配的降落区")
		_refresh_all_ui()
		return

	if phase == "SELECT":
		var sel_side: String = engine.setup_side()
		var candidates := DeathwatchSetupAI.roster_candidates(engine, sel_side)
		if candidates.is_empty():
			engine.confirm_roster(sel_side, engine.default_roster(sel_side))
		else:
			var decision := _ai_decision_agent.choose_opening(engine, sel_side, "roster", candidates)
			if decision["status"] == "waiting":
				_ai_timer.start(0.1)
				return
			var choice: Dictionary = decision.get("choice", candidates[0])
			_ai_report.model_choice(engine, "编成模型决策", decision)
			if not engine.confirm_roster(sel_side, choice["ids"]).get("ok", false):
				engine.confirm_roster(sel_side, candidates[0]["ids"])
		_ai_report.note(engine, "确认编成", ", ".join(engine.state["setup"]["rosters"][sel_side]))
		_refresh_all_ui()
		return

	if phase == "EQUIP":
		var eq_side: String = engine.setup_side()
		var candidates := DeathwatchSetupAI.equipment_candidates(engine, eq_side)
		if candidates.is_empty():
			engine.confirm_equipment(eq_side, engine.default_equipment(eq_side))
		else:
			var decision := _ai_decision_agent.choose_opening(engine, eq_side, "equipment", candidates)
			if decision["status"] == "waiting":
				_ai_timer.start(0.1)
				return
			var choice: Dictionary = decision.get("choice", candidates[0])
			_ai_report.model_choice(engine, "装备模型决策", decision)
			if not engine.confirm_equipment(eq_side, choice["ids"], choice["opts"]).get("ok", false):
				engine.confirm_equipment(eq_side, candidates[0]["ids"], candidates[0]["opts"])
		_ai_report.note(engine, "确认装备", ", ".join(engine.state["setup"]["equipment"][eq_side]))
		_refresh_all_ui()
		return

	if phase == "TACOP":
		var tc_side: String = engine.setup_side()
		if engine.state["sides"][tc_side]["team_id"] == DeathwatchSetupAI.TEAM:
			DeathwatchSetupAI.choose_tac_op(engine, tc_side)
		else:
			engine.choose_tac_op(tc_side, engine.default_tac_op(tc_side))
		_ai_report.note(engine, "选择次要任务", engine.tac_op_of(tc_side))
		_refresh_all_ui()
		return

	if phase == "EQDEPLOY":
		var deployer := engine.eq_deploy_side()
		var result := DeathwatchSetupAI.equipment_deploy_next(engine, deployer) \
				if engine.state["sides"][deployer]["team_id"] == DeathwatchSetupAI.TEAM else engine.ai_eq_deploy_next()
		if bool(result.get("ok", false)):
			KTSfx.play("move_confirm", -8.0, 0.05)
			var item := KTEngine.equipment_item_name(result["kind"])
			var location := "无合法落点" if result.get("skipped", false) else str(result["pos"])
			_ai_report.note(engine, "部署装备", "%s · %s" % [item, location])
		else:
			_ai_report.note(engine, "部署装备", str(result.get("msg", "部署失败")))
		_refresh_all_ui()
		return

	if phase == "DEPLOY":
		var deployer := engine.deploy_side()
		var res_d := DeathwatchSetupAI.deploy_next(engine, deployer) \
				if engine.state["sides"][deployer]["team_id"] == DeathwatchSetupAI.TEAM else engine.ai_deploy_next()
		if bool(res_d.get("ok", false)):
			KTSfx.play("move_confirm", -8.0, 0.05)
			var deployed := engine.get_op(res_d["uid"])
			_ai_report.note(engine, "部署特工", "%s · %s" % [deployed["name"], deployed["pos"]],
				["分工 %s · 目标 %s" % [deployed["dw_opening_role"], deployed["dw_opening_objective"]]] if deployed.has("dw_opening_role") else [])
		else:
			_ai_report.note(engine, "部署特工", str(res_d.get("msg", "部署失败")))
		_refresh_all_ui()
		return

	if phase == "INITIATIVE":
		# AI owes an initiative-card decision but the roll-off panel is closed (e.g. after an undo)
		_roll_or_resume_initiative()
		return

	var deathwatch: bool = engine.state["sides"][ai_side]["team_id"] == "IMP-DW"
	if phase == "STRATEGY":
		if not T26.plan(engine,ai_side).is_empty() and T26.ai_plan(engine,ai_side).ok:
			_refresh_all_ui()
			return
		if deathwatch:
			if engine.needs_primary_op(ai_side):
				var primary := _ai_decision_agent.step(engine, ai_side)
				if primary["status"] == "waiting":
					_ai_timer.start(0.1)
					return
				_ai_report.model_choice(engine, "选择主要行动", primary)
				_ai_report.match_plan(engine, primary)
				_refresh_all_ui()
				return
			var decision := _ai_decision_agent.plan_turn(engine, ai_side)
			if decision["status"] == "waiting":
				_ai_timer.start(0.1)
				return
			_ai_report.model_choice(engine, "调整转折点目标", decision)
			_ai_report.match_plan(engine, decision)
			var view := AIInterface.observe(engine, ai_side)
			var action := DeathwatchStrategyAI.decide(engine, ai_side, decision.get("intent", {}))
			var res := _submit_ai_action(view, "", action)
			_ai_report.cp_choice(engine, action, res["ok"])
			if not res["ok"] and res["window"] == "strategy":
				_submit_ai_action(view, "", {"kind": "pass_strategy"})
			_refresh_all_ui()
			return
		var ai_state: Dictionary = engine.state["sides"][ai_side]
		if ai_state["team_id"] == LD.TEAM and engine.state["tp"] <= 3 and ai_state["ld_markers"].is_empty() and not engine.needs_primary_op(ai_side):
			var area := LD.zone(engine.state,ai_side).grow(-0.8)
			var horizontal := area.size.x > area.size.y
			var towards := Vector2(engine.state["map"]["width"], engine.state["map"]["height"]) * 0.5 - area.get_center()
			for offset in [-0.20,0.20]:
				var edge := Vector2(offset, signf(towards.y)*0.5) if horizontal else Vector2(signf(towards.x)*0.5,offset)
				LD.place(engine,ai_side,area.get_center() + area.size * edge)
			_refresh_all_ui()
			return
		var dec: Dictionary = KTAI.decide_strategy_step(engine, ai_side)
		if str(dec["action"]) == "primary":
			engine.choose_primary_op(ai_side, str(dec["op"]))
		elif str(dec["action"]) == "envoy":
			engine.choose_envoy(ai_side, str(dec["uid"]))
		elif str(dec["action"]) == "ploy":
			engine.use_strategic_ploy(ai_side, str(dec["id"]))
		else:
			engine.pass_strategy(ai_side, true)
		_ai_report.note(engine, "战略行动", str(dec.get("id", dec.get("op", dec["action"]))))
		_refresh_all_ui()
		return

	if phase == "FIREFIGHT":
		if engine.state["active_op_uid"] == "" and not engine.has_guard_interrupt() and LD.auto_arrive(engine,ai_side):
			_killzone.selected_uid = engine.state["active_op_uid"]
			_killzone.sync_visual_positions(true)
			_refresh_all_ui()
			return
		var observation := AIInterface.observe(engine, ai_side)
		if observation.get("window") not in ["activate", "action"]:
			return
		var active_uid: String = observation["active_uid"]
		if active_uid.is_empty():
			var decision := _ai_decision_agent.choose_activation(engine, ai_side)
			if decision["status"] == "waiting":
				_ai_timer.start(0.1)
				return
			_ai_report.activation_choice(engine, decision)
			var pick: Dictionary = decision.get("choice", {})
			_killzone.ai_map_overlay.plan = {"uid": pick.get("uid",""), "steps": pick.get("steps",[]).duplicate(true)}
			if pick.is_empty():
				pick = KTAI.pick_operative_to_activate(engine, ai_side, decision.get("intent", {}))
			if pick.is_empty():
				engine.pass_counteract(ai_side)
				_ai_report.note(engine, "激活选择", "跳过反应")
			else:
				var uid: String = pick["uid"]
				_ai_report.note(engine, "激活选择", "%s · %s" % [engine.get_op(uid)["name"], "交战" if pick["order"] == "engage" else "隐匿"])
				if _submit_ai_action(observation, uid, {"kind": "activate", "order": pick["order"]})["ok"]:
					_killzone.selected_uid = uid
			_refresh_all_ui()
			return

		var op: Dictionary = engine.get_op(active_uid)
		if op.is_empty() or bool(op["incapacitated"]) or (int(op["ap_left"]) <= 0 and op["team_id"] != "IMP-DW"):
			if op.is_empty():
				engine.end_operative_activation()
			else:
				_submit_ai_action(observation, active_uid, {"kind": "end"})
			_refresh_all_ui()
			return

		var intent := _ai_decision_agent.intent_for(engine, ai_side)
		var audit := {}
		var step_act := _ai_decision_agent.next_activation_action(engine, op, audit)
		_ai_report.activation_step(engine, op, step_act, audit, intent)
		var kind: String = str(step_act.get("kind", "end"))
		var ai_col: Color = KTTheme.COL_IMPERIAL if ai_side == "A" else KTTheme.COL_NURGLE

		if kind == "move":
			var mtype: String = str(step_act["move_type"])
			var res_mv := _submit_ai_action(observation, active_uid, step_act)
			if bool(res_mv.get("ok", false)):
				KTSfx.play("move_confirm", -6.0, 0.06)
				if res_mv.get("teleported", false):
					_killzone.sync_visual_positions(true)
				var mv_cn: String = str({"reposition": "转移", "dash": "冲刺", "charge": "冲锋", "fall_back": "后撤", "barricade_move": "与掩体移动"}.get(mtype, mtype))
				_killzone.spawn_floating_text(op["pos"], "🤖 " + mv_cn, ai_col)
			elif res_mv["code"] in ["illegal_action", "invalid_command"]:
				_end_ai_activation_if_current(ai_side, active_uid)
			_refresh_all_ui()
		elif kind in ["secure", "operate_hatch", "breach", "breach_fast", "breach_charge"]:
			var result := _submit_ai_action(observation, active_uid, step_act)
			if result["ok"]:
				if kind != "secure":
					_killzone.sync_visual_positions()
					KTSfx.play("order_servo", -3.5, 0.05)
				_killzone.spawn_floating_text(op["pos"], result.get("msg",KTEngine.Crit.ACTIONS[engine.mission()]), ai_col)
			elif result["code"] in ["illegal_action", "invalid_command"]:
				_end_ai_activation_if_current(ai_side, active_uid)
			_refresh_all_ui()
		elif kind == "unique":
			var ab_id_ai: String = str(step_act["ability_id"])
			if bool(engine.execute_unique_action(active_uid, ab_id_ai).get("ok", false)):
				_killzone.spawn_floating_text(op["pos"], "✨ 特技发动!", KTTheme.COL_VIOLET)
			else:
				_end_ai_activation_if_current(ai_side, active_uid)
			_refresh_all_ui()
		elif kind == "firefight_ploy":
			if not engine.use_firefight_ploy(ai_side, step_act["id"], active_uid)["ok"]:
				_end_ai_activation_if_current(ai_side, active_uid)
			_refresh_all_ui()
		elif kind == "guard":
			if engine.execute_guard(active_uid, step_act["weapon_id"], step_act.get("ammo", ""))["ok"]:
				KTSfx.play("order_servo", -3.5, 0.05)
			else:
				_end_ai_activation_if_current(ai_side, active_uid)
			_refresh_all_ui()
		elif kind == "smoke":
			var point: Vector2 = step_act["pos"]
			if engine.use_smoke_grenade(active_uid, point)["ok"]:
				_killzone.spawn_floating_text(point, "烟雾弹", KTTheme.COL_GOLD_BRIGHT)
			else:
				_end_ai_activation_if_current(ai_side, active_uid)
			_refresh_all_ui()
		elif kind == "target_action":
			var tab_id: String = str(step_act["ability_id"])
			var tgt_uid: String = str(step_act["target_uid"])
			if bool(engine.execute_target_action(active_uid, tab_id, tgt_uid).get("ok", false)):
				var t_op: Dictionary = engine.get_op(tgt_uid)
				var fpos: Vector2 = t_op.get("pos", op["pos"]) if not t_op.is_empty() else op["pos"]
				_killzone.spawn_floating_text(fpos, "拦截计划" if tab_id == "tac_26_intercept" else ("📡 监控!" if tab_id == "tac_surveil" else "💫 震荡手雷!"), KTTheme.COL_GOLD_BRIGHT)
			else:
				_end_ai_activation_if_current(ai_side, active_uid)
			_refresh_all_ui()
		elif kind == "shoot":
			var def_s_uid: String = str(step_act["target_uid"])
			var def_s: Dictionary = engine.get_op(def_s_uid)
			var w_s: Dictionary = step_act["weapon"]
			var shot := DeathwatchCombat.commit_shot(engine, op, def_s, step_act)
			if shot.is_empty():
				_ai_report.note(engine, "执行结果", "射击提交失败")
				_end_ai_activation_if_current(ai_side, active_uid)
				_refresh_all_ui()
				return
			_choose_ci_guardian(def_s, w_s, func(guardian: Dictionary):
				var defender := def_s if guardian.is_empty() else guardian
				var evaluation := shot if guardian.is_empty() else _ci_redirect_shot(op, shot, guardian)
				_killzone.play_ranged_salvo_vfx(active_uid, defender["uid"], w_s)
				var sess_s := KTCombat.create_shooting_session(op, defender, w_s, evaluation, engine.state, engine.rng, true, true)
				_dice_modal.open_shooting(engine, sess_s, true)
				_refresh_all_ui())
		elif kind == "fight":
			var def_f_uid: String = str(step_act["target_uid"])
			var def_f: Dictionary = engine.get_op(def_f_uid)
			if def_f not in engine.fight_targets(op) or not engine.commit_melee_action_cost(op):
				_ai_report.note(engine, "执行结果", "近战提交失败")
				_end_ai_activation_if_current(ai_side, active_uid)
				_refresh_all_ui()
				return
			_choose_ci_guardian(def_f, {}, func(guardian: Dictionary):
				var defender := def_f if guardian.is_empty() else guardian
				if not guardian.is_empty():
					engine.ci_claim_guardian(guardian)
				_killzone.play_melee_engage_vfx(active_uid, defender["uid"])
				var sess_m := KTCombat.create_melee_session(op, defender, KTAI.pick_best_melee_weapon(op), KTAI.pick_best_melee_weapon(defender), engine.state, engine.rng, true)
				_dice_modal.open_melee(engine, sess_m)
				_refresh_all_ui())
		else:
			_submit_ai_action(observation, active_uid, {"kind": "end"})
			_refresh_all_ui()


func _submit_ai_action(observation: Dictionary, uid: String, action: Dictionary) -> Dictionary:
	var op := engine.get_op(uid)
	var ap_before := int(op.get("ap_left", 0))
	var result := AIInterface.submit(engine, observation["side"], AIInterface.command(observation, uid, action))
	var verdict: String = "成功" if result["ok"] else ("等待插入行动" if result.get("pending", false) else "拒绝 · " + result["code"])
	var details: Array[String] = []
	if result.has("msg"):
		details.append(result["msg"])
	if action["kind"] in ["move", "secure", "operate_hatch", "breach", "breach_fast", "breach_charge"] and result["ok"]:
		details.append("AP %d → %d" % [ap_before, int(op.get("ap_left", 0))])
	if action["kind"] == "move" and result["ok"]:
		details.append("航点 %s · 实际落点 %s" % [str(action["waypoints"]), op.get("pos", "")])
	if not result["ok"]:
		_ai_decision_agent.discard_activation_steps("动作结果为 %s" % result["code"])
	_ai_report.note(engine, "执行结果", "%s · %s" % [AIBattleReport.action_text(action), verdict], details, observation["tp"])
	return result


func _end_ai_activation_if_current(side: String, uid: String) -> void:
	var observation := AIInterface.observe(engine, side)
	if observation["active_uid"] == uid:
		_submit_ai_action(observation, uid, {"kind": "end"})


# ==============================================================================
# AUTOMATED VISUAL QA SCREENSHOT TOUR (`-- --autotest-screenshots`)
# ==============================================================================

func _run_autotest_screenshot_tour() -> void:
	_hotseat_privacy_enabled = false
	var out_dir: String = ProjectSettings.globalize_path("res://build/screenshots")
	DirAccess.make_dir_recursive_absolute(out_dir)

	await get_tree().process_frame
	await get_tree().process_frame
	_on_viewport_resized()
	await get_tree().create_timer(0.28).timeout
	_save_vp_png(out_dir + "/01_title_setup.png")

	# 2. Enter Hotseat battlefield -> Roll TP1 Initiative on the Close-Up 3D Tabletop Velvet Dice Tray!
	_sel_mode = "hotseat"
	_title_overlay.visible = false
	_start_new_battle()
	# Pre-battle step 2 capture: operative selection hand
	engine.choose_drop_zone(false)
	_refresh_all_ui()
	_phase_toast.visible = false
	await get_tree().create_timer(0.24).timeout
	_save_vp_png(out_dir + "/00a_roster_select.png")
	while str(engine.state["phase"]) == "SELECT":
		var rs: String = engine.setup_side()
		engine.confirm_roster(rs, engine.default_roster(rs))
	engine.confirm_roster_reveal()
	engine.state["setup"]["equip_side"] = str(engine.state["human_side"])
	_refresh_all_ui()
	_phase_toast.visible = false
	await get_tree().create_timer(0.24).timeout
	_save_vp_png(out_dir + "/00b_equipment_select.png")
	while str(engine.state["phase"]) == "EQUIP":
		var eqs_t: String = engine.setup_side()
		var eq_ids: Array = []
		if eqs_t == str(engine.state["human_side"]):
			eq_ids = ["UNI-EQ-razorwire", "UNI-EQ-portablebarricade", "UNI-EQ-ammocache", "UNI-EQ-utilitygrenades"]
		else:
			eq_ids = ["UNI-EQ-lightbarricades", "UNI-EQ-heavybarricade", "UNI-EQ-mines", "UNI-EQ-explosivegrenades"]
		engine.confirm_equipment(eqs_t, eq_ids)
	engine.confirm_equipment_reveal()
	engine.state["setup"]["tac_side"] = str(engine.state["human_side"])
	_refresh_all_ui()
	_phase_toast.visible = false
	await get_tree().create_timer(0.24).timeout
	_save_vp_png(out_dir + "/00c_tac_op_select.png")
	engine.auto_setup()
	if str(engine.state["phase"]) == "EQDEPLOY":
		engine.ai_eq_deploy_next()
		engine.ai_eq_deploy_next()
		var eq_s: String = engine.eq_deploy_side()
		if not eq_s.is_empty() and not engine.eq_pending(eq_s).is_empty():
			var eq_k: String = str(engine.eq_pending(eq_s)[0])
			var eq_spot: Dictionary = engine.ai_equipment_spot(eq_s, eq_k)
			_killzone.start_eq_deploy_mode(eq_k)
			_killzone.eq_deploy_rot = bool(eq_spot.get("rot", false))
			_killzone.hovered_board_inches = eq_spot.get("pos", Vector2(15.0, 11.0))
		_refresh_all_ui()
		_phase_toast.visible = false
		await get_tree().create_timer(0.3).timeout
		_save_vp_png(out_dir + "/00d_equipment_deploy.png")
		_killzone.clear_interaction()
		while str(engine.state["phase"]) == "EQDEPLOY":
			if not bool(engine.ai_eq_deploy_next().get("ok", false)):
				break
		_refresh_all_ui()
	# Capture the deployment phase with half the teams placed, then auto-complete it
	for _i in range(6):
		engine.ai_deploy_next()
	_refresh_all_ui()
	_phase_toast.visible = false
	await get_tree().create_timer(0.24).timeout
	_save_vp_png(out_dir + "/00_deployment.png")
	while str(engine.state["phase"]) == "DEPLOY":
		if not bool(engine.ai_deploy_next().get("ok", false)):
			break
	var init_res: Dictionary = engine.auto_initiative()
	init_res["roll_a"] = 6
	init_res["roll_b"] = 3
	init_res["winner"] = "A"
	engine.state["init"]["roll"] = {"A": 6, "B": 3}
	engine.state["init"]["mod"] = {"A": 0, "B": 0}
	engine.state["init"]["winner"] = "A"
	engine.state["initiative_side"] = "A"
	engine.state["turn_side"] = "A"
	_dice_modal.open_initiative(engine, init_res, true)
	_refresh_all_ui()
	_phase_toast.visible = false
	await get_tree().create_timer(0.24).timeout
	_save_vp_png(out_dir + "/07_initiative_3d_dice.png")

	# 2b. Primary Op selection and the strategy sheet with active ploys.
	_dice_modal.visible = false
	_on_initiative_modal_finished()
	_killzone.reset_isometric_view(true)
	_phase_toast.visible = false
	await get_tree().create_timer(0.24).timeout
	_save_vp_png(out_dir + "/02a_primary_op.png")
	engine.choose_primary_op("A", "kill")
	engine.choose_primary_op("B", "key")
	engine.state["turn_side"] = "A"
	if not engine.state.has("eq_markers"):
		engine.state["eq_markers"] = []
	(engine.state["eq_markers"] as Array).append({"kind": "smoke", "side": "A", "pos": Vector2(20.0, 17.5), "tp_placed": 1, "acts_left": -1})
	engine.use_strategic_ploy("A", "doctrine_devastator")
	engine.use_strategic_ploy("B", "contagion")
	_refresh_all_ui()
	_phase_toast.visible = false
	await get_tree().create_timer(0.24).timeout
	_save_vp_png(out_dir + "/02_strategy_phase.png")

	# 3. Firefight + 3D Climb Ruler + Orbit Camera (+142 deg) + Bottom-Left Hero Console + Octagonal Skill Hotbar + Tooltip Popover!
	engine.pass_strategy("A")
	engine.pass_strategy("B")
	engine.state["turn_side"] = "A"
	_phase_toast.visible = false
	var first_op: Dictionary = engine.state["operatives"][0]
	var cap_uid: String = str(first_op["uid"])
	# Map 4: stand just north of the SW large ruin (deck Rect2(4.5, 15.5, 6.5, 4.0), open to the
	# north) and aim the ruler onto the deck: 3" along the ground + 2" climb.
	first_op["pos"] = Vector2(7.0, 13.6)
	_killzone.sync_visual_positions(true)
	engine.activate_operative(cap_uid, "engage")
	_killzone.start_move_mode(cap_uid, "reposition")
	_killzone.hovered_board_inches = Vector2(7.0, 16.6)
	_killzone.target_focus = _killzone.inches_to_world(Vector2(7.4, 15.4), 1.3)
	_killzone.target_yaw_deg = 142.0
	_killzone.target_pitch_deg = 31.0
	_killzone.target_dist = 31.0
	_killzone.cam_focus = _killzone.target_focus
	_killzone.cam_yaw_deg = _killzone.target_yaw_deg
	_killzone.cam_pitch_deg = _killzone.target_pitch_deg
	_killzone.cam_dist = _killzone.target_dist
	_refresh_all_ui()
	_phase_toast.visible = false
	await get_tree().process_frame
	if _active_hotbar_slots.has(KEY_1):
		var s1: KTWidgets.SkillSlot = _active_hotbar_slots[KEY_1]
		s1._is_hov = true
		s1._hover_t = 1.0
		s1.queue_redraw()
		_show_skill_tooltip(s1)
	await get_tree().create_timer(0.26).timeout
	_save_vp_png(out_dir + "/03_move_vantage_ruler.png")

	# 4. Heroic 2.55D Isometric View: Sniper on +3.5" 2F Stronghold + Rotating XCOM Target-Lock Reticle & Hit% Forecast + Floating Weapon Strip!
	_hide_skill_tooltip()
	_killzone.reset_isometric_view(true)
	var sniper_uid: String = ""
	var assault_uid: String = ""
	var pm_enemy_uid: String = ""
	var pm_fighter_uid: String = ""
	var pm_count: int = 0
	for op_v in engine.state["operatives"]:
		var op: Dictionary = op_v
		var oid: String = str(op["op_id"])
		if oid == "aod_sniper":
			sniper_uid = str(op["uid"])
			op["pos"] = Vector2(25.0, 5.0) # NE large ruin deck (+3.0"), map 4
		elif oid in ["aod_assault_warrior", "aod_assault_sergeant"] and assault_uid.is_empty():
			assault_uid = str(op["uid"])
		elif str(op["side"]) == "B":
			pm_count += 1
			if oid == "pm_fighter" and pm_fighter_uid.is_empty():
				pm_fighter_uid = str(op["uid"])
			if pm_count == 1:
				pm_enemy_uid = str(op["uid"])
				op["pos"] = Vector2(23.6, 10.7) # behind light rubble (x 23..25, y 6.5..10): standard cover
				op["order"] = "engage"
			elif pm_count == 2:
				op["pos"] = Vector2(22.6, 13.4)
				op["order"] = "engage"
			elif pm_count == 3:
				op["pos"] = Vector2(19.0, 5.5)
				op["order"] = "engage"
	if assault_uid.is_empty():
		assault_uid = cap_uid
	if pm_fighter_uid.is_empty():
		pm_fighter_uid = pm_enemy_uid

	_killzone.sync_visual_positions(true)
	engine.recalculate_objectives_and_kills()
	engine.end_operative_activation()
	engine.state["turn_side"] = "A"
	engine.activate_operative(sniper_uid, "engage")
	var sniper_op: Dictionary = engine.get_op(sniper_uid)
	var usable: Array = engine.get_usable_ranged_weapons(sniper_op)
	var mortis_idx: int = mini(3, usable.size() - 1)
	_selected_weapon_idx = mortis_idx
	_killzone.start_shoot_mode(sniper_uid, usable[mortis_idx])
	_killzone.hovered_uid = pm_enemy_uid
	_on_board_hover_changed("🎯 锁定【%s】 · 制高点精准1 / 普通掩护" % str(engine.get_op(pm_enemy_uid)["name"]))
	_refresh_all_ui()
	_phase_toast.visible = false
	await get_tree().create_timer(0.26).timeout
	_save_vp_png(out_dir + "/04_shoot_cover_cone.png")

	# 5. RANGED CLASH + PHYSICAL 3D TABLETOP DICE TRAY: Fighters & 3D Explosion on Left/Center + 3D Crimson/Emerald Dice in Foreground-Right Velvet Box!
	var shot_ev: Dictionary = _killzone.cached_shot_evals[pm_enemy_uid]
	_on_board_shoot_target_clicked(pm_enemy_uid, shot_ev)
	_killzone.cam_focus = _killzone.target_focus
	_killzone.cam_yaw_deg = _killzone.target_yaw_deg
	_killzone.cam_pitch_deg = _killzone.target_pitch_deg
	_killzone.cam_dist = _killzone.target_dist
	_killzone._apply_camera_transform()
	_dice_modal.session["atk_dice"] = [
		{"val": 6, "rerolled": false},
		{"val": 5, "rerolled": false},
		{"val": 4, "rerolled": false},
		{"val": 6, "rerolled": false},
	]
	KTCombat.lock_in_shooting_attacks(_dice_modal.session, engine.state, engine.rng)
	_dice_modal.session["def_dice"] = [
		{"val": 5, "rerolled": false},
		{"val": 2, "rerolled": false},
		{"val": 1, "rerolled": false},
	]
	KTCombat.finalize_shooting_resolution(_dice_modal.session, engine.state, engine.rng)
	engine.recalculate_objectives_and_kills()
	_dice_modal._animate_next_roll = false
	_dice_modal.snap_entrance_for_capture()
	if _killzone.get_dice_3d() != null:
		_killzone.get_dice_3d().sync_shooting_dice(_dice_modal.session, "", -1, "", -1, true)
	_dice_modal._emit_ranged_impact_once()
	_dice_modal._rebuild_ui()
	_killzone.play_ranged_salvo_vfx(sniper_uid, pm_enemy_uid, usable[0])
	_killzone.cam_focus = _killzone.target_focus
	_killzone.cam_yaw_deg = _killzone.target_yaw_deg
	_killzone.cam_pitch_deg = _killzone.target_pitch_deg
	_killzone.cam_dist = _killzone.target_dist
	_killzone._apply_camera_transform()
	await get_tree().create_timer(0.12).timeout
	_save_vp_png(out_dir + "/05_dice_combat_modal.png")

	# 6. MELEE DUEL + PHYSICAL 3D TABLETOP DICE TRAY: 3D Crescent Slash & Sparks + Dual-Bay 3D Melee Dice & Flying Clash Die!
	_dice_modal.visible = false
	_killzone.clear_transient_combat_fx()
	engine.end_operative_activation()
	var att_m: Dictionary = engine.get_op(assault_uid)
	var def_m: Dictionary = engine.get_op(pm_fighter_uid)
	att_m["incapacitated"] = false
	def_m["incapacitated"] = false
	att_m["wounds_cur"] = int(att_m["wounds_max"])
	def_m["wounds_cur"] = int(def_m["wounds_max"])
	att_m["ready"] = true
	att_m["ap_left"] = 3
	att_m["actions_taken"] = []
	att_m["pos"] = Vector2(10.6, 12.0) # open ground west of the central stronghold, map 4
	def_m["pos"] = Vector2(12.0, 11.7)
	_killzone.sync_visual_positions(true)
	engine.state["turn_side"] = "A"
	engine.activate_operative(assault_uid, "engage")
	_on_board_fight_target_clicked(pm_fighter_uid)
	_killzone.cam_focus = _killzone.target_focus
	_killzone.cam_yaw_deg = _killzone.target_yaw_deg
	_killzone.cam_pitch_deg = _killzone.target_pitch_deg
	_killzone.cam_dist = _killzone.target_dist
	_killzone._apply_camera_transform()
	_dice_modal._animate_next_roll = false
	_dice_modal.snap_entrance_for_capture()
	_dice_modal.session["att"]["crits"] = maxi(2, int(_dice_modal.session["att"]["crits"]))
	_dice_modal.session["att"]["normals"] = maxi(2, int(_dice_modal.session["att"]["normals"]))
	_dice_modal.session["def"]["crits"] = maxi(1, int(_dice_modal.session["def"]["crits"]))
	_dice_modal.session["def"]["normals"] = maxi(2, int(_dice_modal.session["def"]["normals"]))
	if _killzone.get_dice_3d() != null:
		_killzone.get_dice_3d().sync_melee_dice(_dice_modal.session, false, true)
	_dice_modal._run_human_melee_step("strike_crit")
	await get_tree().create_timer(0.16).timeout
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	_save_vp_png(out_dir + "/06_melee_particles_duel.png")

	# 7. Tac Ops 3D Board Showcase (`r4b_tacops_ui.md`): Flank line & tint + Banner + Device & Sweep on Objective + Carried Intel + Surveilled!
	_dice_modal.visible = false
	_killzone.clear_transient_combat_fx()
	engine.end_operative_activation()
	_killzone.reset_isometric_view(true)
	engine.state["sides"]["A"]["tac_op"] = "flank"
	engine.state["sides"]["A"]["tac_revealed"] = true
	if not engine.state.has("eq_markers"):
		engine.state["eq_markers"] = []
	(engine.state["eq_markers"] as Array).append({"kind": "banner", "side": "A", "pos": Vector2(13.2, 11.0), "tp_placed": 2})
	(engine.state["eq_markers"] as Array).append({"kind": "intel", "side": "B", "pos": Vector2(16.8, 10.6), "tp_placed": 2})
	var obj_keys: Array = (engine.state["objectives_state"] as Dictionary).keys()
	if not obj_keys.is_empty():
		var ok0: String = str(obj_keys[0])
		if not (engine.state["objectives_state"][ok0] as Dictionary).has("tac"):
			engine.state["objectives_state"][ok0]["tac"] = {}
		engine.state["objectives_state"][ok0]["tac"]["device_A"] = true
		engine.state["objectives_state"][ok0]["tac"]["sweep_B"] = true
	att_m["carried"] = [{"item": "intel", "team": "A"}, {"item": "intel", "team": "A"}]
	def_m["surveilled_by"] = ["A"]
	engine.state["turn_side"] = "A"
	engine.activate_operative(assault_uid, "engage")
	engine.recalculate_objectives_and_kills()
	_killzone.sync_visual_positions(true)
	_refresh_all_ui()
	_phase_toast.visible = false
	await get_tree().create_timer(0.22).timeout
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	_save_vp_png(out_dir + "/08_tacops_board.png")

	print("AUTOTEST_SCREENSHOTS_COMPLETE")
	get_tree().quit(0)


func _run_playtest_ui() -> void:
	var runner = load("res://src/ui/kt_ui_playtest.gd")
	await runner.run(self)


func _save_vp_png(path: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(path)
