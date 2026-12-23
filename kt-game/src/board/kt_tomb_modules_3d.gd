extends RefCounted

const Models = preload("res://src/board/kt_models_3d.gd")
const HATCH_COLOR := Color("46c2ce")
const BREACH_COLOR := Color("d78f53")


static func build_wall(parent: Node3D, terrain: Dictionary, world_center: Vector3) -> void:
	var rect: Rect2 = terrain["rect"]
	var across_x := rect.size.x >= rect.size.y
	var width := rect.size.x if across_x else rect.size.y
	var depth := rect.size.y if across_x else rect.size.x
	var height := float(terrain["elevation"])
	var root := _assembly(parent, str(terrain["id"]), world_center, across_x)
	var post_width := minf(0.29, width * 0.20)
	for at_left in [true, false]:
		var side := -1.0 if at_left else 1.0
		var post := _assembly(root, "LeftPost" if at_left else "RightPost", Vector3(side * (width - post_width) * 0.5, 0.0, 0.0), true)
		_box(post, Vector3(0.0, height * 0.5, 0.0), Vector3(post_width, height, depth * 0.95), Color("71858f"))
		for y in [0.17, height - 0.15]:
			_box(post, Vector3(0.0, y, 0.0), Vector3(post_width, 0.10, depth), Color("acbbc0"))
	var face := _assembly(root, "WallPanel", Vector3.ZERO, true)
	var span := width - 2.0 * post_width
	_box(face, Vector3(0.0, height * 0.5, 0.0), Vector3(span, height, depth * 0.84), Color("455763"))
	for rail in [0.23, height - 0.21]:
		_box(face, Vector3(0.0, rail, 0.0), Vector3(span, 0.15, depth), Color("879aa2"))
	var ribs := maxi(1, floori(span / 0.82))
	for index in range(ribs):
		var x := lerpf(-span * 0.5, span * 0.5, (index + 0.5) / ribs)
		_box(face, Vector3(x, height * 0.5, 0.0), Vector3(0.08, height - 0.48, depth * 0.94), Color("617580"))


static func build_passage(parent: Node3D, id: String, feature: Dictionary, world_center: Vector3) -> void:
	var blocker: Dictionary = feature["blocker"]
	var rect: Rect2 = blocker["rect"]
	var across_x := int(feature["axis"]) == Vector2.AXIS_Y
	var width := rect.size.x if across_x else rect.size.y
	var depth := rect.size.y if across_x else rect.size.x
	var height := float(blocker["elevation"])
	var opening := bool(feature["open"])
	var hatch: bool = feature["kind"] == "hatch"
	var accent := HATCH_COLOR if hatch else BREACH_COLOR
	var root := _assembly(parent, ("Open_" if opening else "") + id, world_center, across_x)
	var threshold := _assembly(root, "Threshold", Vector3.ZERO, true)
	_box(threshold, Vector3(0.0, 0.018, 0.0), Vector3(width, 0.026, depth), Color("354751"))
	for side in [-1.0, 1.0]:
		_box(threshold, Vector3(0.0, 0.032, side * (depth * 0.5 - 0.045)), Vector3(width, 0.012, 0.067), accent)
	if opening:
		return
	var insert := _assembly(root, "DoorLeaf" if hatch else "BreachCore", Vector3.ZERO, true)
	var body := Color("235c66") if hatch else Color("604b45")
	_box(insert, Vector3(0.0, height * 0.5, 0.0), Vector3(width, height, depth - 0.012), body)
	for side in [-1.0, 1.0]:
		var face: float = side * (depth * 0.5 - 0.016)
		_box(insert, Vector3(0.0, height * 0.62, face), Vector3(width * 0.64, 0.12, 0.032), accent)
		for x in [-0.32, 0.32]:
			_box(insert, Vector3(x * width, height * 0.38, face), Vector3(0.07, 0.66, 0.032), accent.darkened(0.25))
	if not hatch:
		for x in [-0.31, 0.0, 0.31]:
			_box(insert, Vector3(x * width, height - 0.08, 0.0), Vector3(0.10, 0.16, depth), accent)


static func _assembly(parent: Node3D, label: String, position: Vector3, along_x: bool) -> Node3D:
	var root := Node3D.new()
	root.name = label
	root.position = position
	root.rotation.y = 0.0 if along_x else -PI * 0.5
	parent.add_child(root)
	return root


static func _box(parent: Node3D, position: Vector3, dimensions: Vector3, color: Color) -> void:
	Models.add_box(parent, position, dimensions, Models.make_pbr(color, 0.22, 0.81))
