extends Control

signal throw_requested

var prepared_count := 0
var shake_index := -1
var _theme_id := ""
var _held := false
var _shake_offset := Vector2.ZERO
var _shake_spin := Vector2.ZERO
var _tray: KTDice3D
var _expiry: Timer


func _ready() -> void:
	custom_minimum_size.y = 188
	_expiry = Timer.new()
	_expiry.one_shot = true
	_expiry.timeout.connect(reset)
	add_child(_expiry)
	visibility_changed.connect(func():
		if not is_visible_in_tree():
			_held = false)
	hide()


# The rule overlay uses only this control's shake and release gestures.
# Combat panes continue to create their own viewport and tray on demand.
func use_table_tray(physical: KTDice3D) -> void:
	_tray = physical


func prepare(count: int, theme_id: String) -> void:
	if prepared_count == count and _theme_id == theme_id:
		return
	reset()
	if _tray == null:
		_build_viewport()
	prepared_count = count
	_theme_id = theme_id
	_tray.prepare_combat_dice(count, theme_id)
	mouse_default_cursor_shape = CURSOR_POINTING_HAND
	show()


func play_throw(dice: Array, keep_visible := false) -> void:
	prepared_count = 0
	_held = false
	mouse_default_cursor_shape = CURSOR_ARROW
	_tray.throw_combat_dice(dice, _theme_id)
	if not keep_visible:
		_expiry.start(0.95)


func set_shake_index(index: int) -> void:
	shake_index = index
	_held = false
	_shake_offset = Vector2.ZERO
	_shake_spin = Vector2.ZERO


func reset() -> void:
	shake_index = -1
	prepared_count = 0
	_held = false
	_shake_offset = Vector2.ZERO
	_shake_spin = Vector2.ZERO
	_expiry.stop()
	if _tray != null:
		_tray.clear_active_roll()
		_tray.set_process(false)
	hide()


func _gui_input(event: InputEvent) -> void:
	if prepared_count == 0 or not is_visible_in_tree():
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		if event.pressed:
			_held = true
		elif _held:
			_held = false
			throw_requested.emit()
	elif event is InputEventMouseMotion and _held:
		accept_event()
		_shake_offset = (_shake_offset * 0.55 + event.relative * 0.02).limit_length(0.8)
		_shake_spin += event.relative * 0.035
		_tray.shake_combat_dice(_shake_offset, _shake_spin, shake_index)


func _build_viewport() -> void:
	var container := SubViewportContainer.new()
	container.stretch = true
	container.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(container)
	container.set_anchors_and_offsets_preset(PRESET_FULL_RECT)

	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	container.add_child(viewport)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color("#151118")
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color("#cbd0da")
	environment.environment.ambient_light_energy = 0.7
	viewport.add_child(environment)

	var lamp := DirectionalLight3D.new()
	lamp.rotation_degrees = Vector3(-60, -25, 0)
	lamp.light_energy = 0.9
	viewport.add_child(lamp)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 10.2
	camera.position = Vector3(0, 22, 0)
	camera.rotation_degrees.x = -90
	viewport.add_child(camera)
	camera.make_current()
	_tray = KTDice3D.new()
	viewport.add_child(_tray)
	_tray.move_tray_location(Vector3.ZERO, 0.0, true)
