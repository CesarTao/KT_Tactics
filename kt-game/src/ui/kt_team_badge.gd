extends TextureRect

const SHIELD_SIZE := Vector2(62, 57)

var _team_id := ""


func _init() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	expand_mode = EXPAND_IGNORE_SIZE
	stretch_mode = STRETCH_KEEP_ASPECT_CENTERED


func set_team(team_id: String) -> void:
	if _team_id == team_id:
		return
	_team_id = team_id
	texture = KTData.team_mark(team_id)
	queue_redraw()


func _draw() -> void:
	if _team_id.is_empty() or texture != null:
		return
	var scale_factor := minf(size.x / SHIELD_SIZE.x, size.y / SHIELD_SIZE.y)
	draw_set_transform((size - SHIELD_SIZE * scale_factor) * 0.5, 0.0, Vector2.ONE * scale_factor)
	var deathwatch := _team_id == "IMP-DW"
	var alloy := Color("#bfccd4") if deathwatch else Color("#c6b680")
	var shield := PackedVector2Array([
		Vector2(6, 6), Vector2(56, 6), Vector2(56, 32),
		Vector2(47, 43), Vector2(31, 54), Vector2(15, 43), Vector2(6, 32),
	])
	draw_colored_polygon(shield, Color("#1c252e") if deathwatch else Color("#303729"))
	shield.append(shield[0])
	draw_polyline(shield, alloy, 1.5, true)
	if deathwatch:
		draw_rect(Rect2(28, 12, 6, 29), alloy)
		for y in [18, 24, 30]:
			draw_line(Vector2(16, y), Vector2(46, y), alloy, 2.0)
		draw_circle(Vector2(31, 26), 5, Color("#722d40"), true, -1, true)
	else:
		for y in [13, 25]:
			draw_polyline(PackedVector2Array([Vector2(17, y), Vector2(31, y + 10), Vector2(45, y)]),
				alloy, 4.0, true)
