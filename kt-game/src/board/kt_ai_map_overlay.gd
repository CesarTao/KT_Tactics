extends RefCounted
## Debug only. Samples the same public board analysis as the planner.
const Maps := preload("res://src/core/kt_ai_map_analysis.gd")
const COLORS := {"watch":Color.SKY_BLUE, "stage":Color.GREEN_YELLOW, "gate":Color.ORANGE,
	"pad":Color.VIOLET, "contest":Color.GOLD}
var mode := 0
var plan := {}
var _stamp := 0
var _cache := {}
var _samples := {}
var _cursor := 0


func _pixel(view, p: Vector2) -> Vector2:
	return view._cam.unproject_position(view.inches_to_world(p, 0.55))


func draw(view) -> void:
	var engine: KTEngine = view.engine
	var canvas: Control = view._hud_overlay
	var op := engine.get_op(view.selected_uid)
	if op.is_empty() or not engine._on_board(op):
		op = engine.get_op(engine.state.get("active_op_uid",""))
	var stamp := hash([engine.state["map"], engine.state["operatives"], engine.state["tp"],
		engine.state.get("eq_markers", []), engine.state["sides"], op.get("uid","")])
	if stamp != _stamp:
		_stamp = stamp
		_cache.clear()
		_samples.clear()
		_cursor = 0
	var g := Maps.graph(engine, _cache)
	if g == null:
		return
	if mode == 1:
		for zone: Array in g.regions:
			var center := Vector2(zone[1],zone[2])
			var ring := PackedVector2Array()
			for i in 33:
				ring.append(_pixel(view,center+Vector2.from_angle(TAU*i/32.0)*float(zone[3])))
			canvas.draw_polyline(ring,Color(1,0.8,0.2,0.55),1.5,true)
			view._draw_pill_2d(_pixel(view,center),zone[0],Color.GOLD,12)
		for node: Dictionary in g.nodes:
			if COLORS.has(node["kind"]):
				var pixel := _pixel(view,node["pos"])
				canvas.draw_circle(pixel,4,COLORS[node["kind"]])
				if node.has("watch"):
					canvas.draw_dashed_line(pixel,_pixel(view,node["watch"]),Color(0.4,0.85,1,0.55),1.5,5)
		view._draw_pill_2d(Vector2(canvas.size.x*0.5,108),"F8  区域  ·  绿 集结   蓝 观察线   橙 门侧   黄 争点   紫 传送",Color.GOLD)
		return
	if mode == 2:
		for edge: Array in g.links:
			var col := Color(0.5,0.9,1,0.16)
			if edge[2] == "teleport":
				col = Color.VIOLET
			elif edge[2] != "":
				col = Color.LIME_GREEN if engine.state["map"]["passage_features"][edge[2]]["open"] else Color.ORANGE_RED
			canvas.draw_line(_pixel(view,g.nodes[int(edge[0])]["pos"]),_pixel(view,g.nodes[int(edge[1])]["pos"]),col,1.5)
		if plan.get("uid","") == engine.state["active_op_uid"] and plan.has("steps"):
			for step: Dictionary in plan["steps"]:
				var points := PackedVector2Array()
				for p: Vector2 in step.get("waypoints",[]):
					points.append(_pixel(view,p))
				if points.size() >= 2:
					canvas.draw_polyline(points,Color.YELLOW,4,true)
		view._draw_pill_2d(Vector2(canvas.size.x*0.5,108),"F8  路网  ·  红 关闭   绿 开放   紫 传送   黄 AI 激活初始路线",Color.GOLD)
		return
	var label := "F8  选择特工查看落位威胁"
	if not op.is_empty():
		# Spread the optional preview across frames. Never move a live piece.
		for j in 3:
			if _cursor >= g.nodes.size():
				break
			var p: Vector2 = g.nodes[_cursor]["pos"]
			_cursor += 1
			if not KTGeometry.is_valid_stand_pos(p,op["base_radius"],op["uid"],engine.state)["ok"]:
				continue
			var probe := engine.copy_for_ai_estimate()
			var actor := probe.get_op(op["uid"])
			actor["pos"] = p
			_samples[p] = Maps.evaluate(probe,actor,g,{},_cache)
		label = "F8  %s · 红 直接威胁   橙 机动威胁   紫 后续威胁   蓝圈 支援" % op["name"]
		var closest := 1.6
		for p: Vector2 in _samples:
			var info: Dictionary = _samples[p]
			var col := Color.CRIMSON if info["direct"] else (Color.ORANGE if info["mobile"] else (Color.VIOLET if info["later"] else Color.SEA_GREEN))
			var pixel := _pixel(view,p)
			canvas.draw_circle(pixel,8,Color(col,0.78))
			if info["support"]:
				canvas.draw_circle(pixel,10,Color.SKY_BLUE,false,2)
			var d := p.distance_to(view.hovered_board_inches)
			if d < closest:
				closest = d
				label = "%s · 布局 %+.2f · 直接 %d  机动 %d  后续 %d  支援 %d  可射 %d  可冲估计 %d" % [
					info["area"],info["value"],info["direct"],info["mobile"],info["later"],info["support"],info["targets"],info["charge"]]
	view._draw_pill_2d(Vector2(canvas.size.x*0.5,108),label,Color.GOLD)
