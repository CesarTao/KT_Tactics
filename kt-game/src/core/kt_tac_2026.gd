extends RefCounted
## Approved Ops 2026, v12.1 pp.119–121. Positions are marker centres.
const G := preload("res://src/core/kt_geometry.gd")
const R := 0.4
const NOMINATE := ["26_seekers","26_scouts","26_eliminate"]
const PLACES := {"26_flares":2,"26_ritual":1,"26_blood":3}
const POINTS := ["tac_26_scan","tac_26_devices","tac_26_sabotage"]
const ACTIONS := {"26_spoils":"夺取战利品","26_scan":"扫描敌人","26_sabotage":"破坏","26_blood":"血之仪式",
	"26_flares":"发射信号弹","26_devices":"安放装置","26_intercept":"拦截敌方计划"}


static func other(s: String) -> String:
	return "B" if s == "A" else "A"


static func live(e, s: String) -> Array:
	return e.state.operatives.filter(func(o):return o.side == s and e._on_board(o))


static func eligible(e, s: String) -> Array:
	return live(e,s).filter(func(o):return not o.get("ignore_kill_op",false))


static func free_of_enemy(e, o: Dictionary) -> bool:
	return G.is_in_enemy_control_range(o,o.pos,e.state).is_empty()


static func marks(e, s: String, kind: String) -> Array:
	return e.state.get("eq_markers",[]).filter(func(m):return m.kind == kind and m.side == s)


static func gap(e, a: Vector2, ar: float, b: Vector2, br: float) -> float:
	var ts: Array = e.state.map.terrains
	return G.edge_distance_3d(a,ar,G.elevation_at(a,ts),b,br,G.elevation_at(b,ts))


static func mid(e, p: Vector2) -> float:
	var m: Dictionary = e.state.map
	var dz: Rect2 = m.drop_zone_a
	return absf(p.y-m.height/2.0) if dz.size.x >= dz.size.y else absf(p.x-m.width/2.0)


static func plan(e, s: String) -> Dictionary:
	if not e._is_strategy_turn(s,true) or e.state.tp < 2:
		return {}
	var pending: Dictionary = e.state.get("t26_reply",{})
	if not pending.is_empty():
		return {"id":pending.id,"pool":pending.pool,"count":2,"reply":true}
	var id: String = e.tac_op_of(s)
	var t: Dictionary = e.state.sides[s].get("tac_state",{})
	if t.get("planned",0) == e.state.tp:
		return {}
	if id in NOMINATE:
		var pool := eligible(e,other(s) if id == "26_eliminate" else s).map(func(o):return o.uid)
		if not pool.is_empty():
			return {"id":id,"pool":pool,"count":mini(3,pool.size()),"reply":false}
	if id == "26_flares" or (e.state.tp == 2 and (id in PLACES or id == "26_line")):
		return {"id":id,"count":PLACES.get(id,0)}
	return {}


static func choose(e, s: String, ids: Array = [], positions: Array = []) -> Dictionary:
	var q := plan(e,s)
	if q.is_empty() or ids.size() != (q.count if q.has("pool") else 0) or positions.size() != PLACES.get(q.id,0):
		return {"ok":false,"msg":"请选择规定数量的特工或标记"}
	var seen := {}
	for uid in ids:
		if uid not in q.pool or seen.has(uid):
			return {"ok":false,"msg":"须选择不同的候选特工"}
		seen[uid] = true
	var placed := []
	for p in positions:
		var check := preview(e,s,"tac_26_plan",p,placed)
		if not check.ok:
			return {"ok":false,"msg":check.reason}
		placed.append(p)
	e.push_undo()
	var reply: bool = q.get("reply",false)
	var owner := other(s) if reply else s
	var t: Dictionary = e._tac_side(owner)
	t.planned = e.state.tp
	e._tac_reveal(owner)
	e.state.consecutive_strategy_passes = 0
	if not reply:
		e.state.turn_side = other(s)
	if q.has("pool"):
		if ids.size() == 3:
			t.erase("chosen")
			e.state.t26_reply = {"pool":ids.duplicate(),"id":q.id}
		else:
			e.state.erase("t26_reply")
			t.chosen = ids.duplicate()
		e.add_log("%s · %s %s" % [e.tac_op_info(q.id).name,"提名" if ids.size()==3 else "指定","、".join(ids.map(func(uid):return e.get_op(uid).name+" "+uid))])
	for pos in placed:
		e._eq_marks().append({"kind":q.id,"side":s,"pos":pos,"tp":e.state.tp})
		e.add_log("%s · 放置于 %s" % [e.tac_op_info(q.id).name,pos])
	return {"ok":true}


static func ai_plan(e, s: String) -> Dictionary:
	var q := plan(e,s)
	if q.is_empty():
		return {"ok":false}
	if q.has("pool"):
		var ranked := []
		for uid in q.pool:
			var o: Dictionary = e.get_op(uid)
			var rank := float(o.wounds_cur)
			if q.id == "26_seekers":
				rank = -INF
				for obj in e.state.map.objectives:
					rank = maxf(rank,-o.pos.distance_to(obj.pos))
			elif q.id == "26_scouts":
				rank = -G.point_to_rect_distance(o.pos,e.territory_rect(other(o.side)))
			else:
				rank = -rank
			ranked.append({"uid":uid,"rank":-rank if q.reply else rank})
		ranked.sort_custom(func(a,b):return a.rank>b.rank)
		return choose(e,s,ranked.slice(0,q.count).map(func(a):return a.uid))
	if q.count==0:
		return choose(e,s)
	var points := []
	var candidates := []
	var m: Dictionary = e.state.map
	for x in int(m.width):
		for y in int(m.height):
			var p := Vector2(x+0.5,y+0.5)
			candidates.append({"p":p,"d":p.distance_to(Vector2(m.width,m.height)*0.5)})
	candidates.sort_custom(func(a,b):return a.d<b.d)
	for a in candidates:
		if points.size()==q.count:
			break
		if preview(e,s,"tac_26_plan",a.p,points).ok:
			points.append(a.p)
	return choose(e,s,[],points)


static func bad(reason: String) -> Dictionary:
	return {"ok":false,"reason":reason}


static func preview(e, uid: String, action: String, p: Vector2, draft := []) -> Dictionary:
	var strategic := action=="tac_26_plan"
	var o: Dictionary = {} if strategic else e.get_op(uid)
	if not strategic and o.is_empty():
		return bad("请选择特工")
	var s: String = uid if strategic else o.side
	var id: String = e.tac_op_of(s)
	var m: Dictionary = e.state.map
	if not p.is_finite() or not Rect2(0,0,m.width,m.height).grow(-R).has_point(p):
		return bad("标记不能超出战场")
	if strategic and (id not in PLACES or plan(e,s).get("id","") != id):
		return bad("当前不能放置标记")
	if not strategic and (action not in POINTS or action!="tac_"+id or not e._op_reaches_marker(o,p)):
		return bad("标记须在特工控制范围内")
	if id in ["26_sabotage","26_flares","26_ritual"] and not e._pos_in_enemy_territory(s,p,R):
		return bad("标记须完全位于对方区域")
	var edge := minf(minf(p.x,p.y),minf(m.width-p.x,m.height-p.y))-R
	if id=="26_ritual" and edge<=5:
		return bad("距战场边缘须超过 5″")
	if id=="26_flares" and (edge<=2 or mid(e,p)-R<=2):
		return bad("距中线及战场边缘须超过 2″")
	for prev in draft:
		if gap(e,p,R,prev,R) <= (4.0 if id=="26_blood" else 3.0):
			return bad("仪式标记须相隔超过 4″" if id=="26_blood" else "信号弹须相隔超过 3″")
	var pieces := []
	for terrain in m.terrains:
		if terrain.kind not in ["heavy_wall","heavy_low"]:
			continue
		var d := G.point_to_rect_distance(p,terrain.rect)-R
		if d < -0.001:
			return bad("标记与重型地形重叠")
		if id=="26_sabotage" and d<=1:
			pieces.append(terrain.get("tts_visual",terrain.get("id",str(terrain.rect))))
	if id=="26_sabotage" and pieces.is_empty():
		return bad("距重型地形须在 1″ 内")
	for mark in marks(e,s,id):
		if id=="26_scan" and gap(e,p,R,mark.pos,R)<=6:
			return bad("须距其他扫描标记超过 6″")
		if id=="26_sabotage":
			if pieces.any(func(piece):return piece in mark.pieces):
				return bad("不能重复破坏同一地形")
			if m.get("close_quarters",false) and same_room(m,p,mark.pos):
				return bad("不能重复破坏同一房间")
	return {"ok":true,"pieces":pieces}


# Treat passages as boundaries even when opened. Flood the wall grid without
# crossing a doorway; free-standing scatter terrain does not split a room.
static func same_room(m: Dictionary, a: Vector2, b: Vector2) -> bool:
	var grid := AStarGrid2D.new()
	grid.region = Rect2i(0,0,int(m.width*4),int(m.height*4))
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	grid.update()
	var barriers: Array = m.terrains.duplicate()
	for gate in m.get("passage_features",{}).values():
		if gate.open:
			barriers.append(gate.blocker)
	for terrain in barriers:
		if terrain.kind=="heavy_wall" or terrain.get("kind","") in ["hatch","breach"]:
			var r: Rect2 = terrain.rect
			grid.fill_solid_region(Rect2i(Vector2i((r.position*4).floor()),Vector2i((r.end*4).ceil()-(r.position*4).floor())).intersection(grid.region))
	return not grid.get_id_path(Vector2i(a*4),Vector2i(b*4)).is_empty()


static func targets(e, o: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for victim in live(e,other(o.side)):
		if victim.get("intercepted",0)!=e.state.tp and gap(e,o.pos,o.base_radius,victim.pos,victim.base_radius)<=3:
			if G.evaluate_shot(o,victim,e._TAC_PROBE_WEAPON,e.state).valid:
				result.append(victim)
	return result


static func local_marks(e, o: Dictionary, id: String) -> Array:
	var destroy := id=="26_destroy"
	var result := []
	for m in marks(e,other(o.side) if destroy else o.side,"26_devices" if destroy else id):
		if not e._op_reaches_marker(o,m.pos):
			continue
		if id=="26_blood" and (not m.get("bloody",false) or m.get("anointed",false)):
			continue
		if id=="26_flares" and m.get("fired",false):
			continue
		if destroy:
			var apl: Dictionary = e._marker_apl(m.pos)
			if apl[o.side]<=apl[m.side]:
				continue
		result.append(m)
	return result


static func actions(e, o: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var id: String = e.tac_op_of(o.side)
	var tp: int = e.state.tp
	var t: Dictionary = e.state.sides[o.side].get("tac_state",{})
	var assisted: bool = e._servo_armed(o)
	var free := free_of_enemy(e,o)
	var cost := 0 if assisted else 1
	if id in ACTIONS:
		var key := "tac_"+id
		var why := ""
		if tp<2:
			why = "从 TP2 起执行"
		elif not free and not assisted:
			why = "处于敌方控制范围内"
		elif key in o.actions_taken or o.ap_left<cost:
			why = "本次激活已执行或 AP 不足"
		elif id in ["26_scan","26_intercept","26_sabotage"] and t.get("uses_tp",0)==tp and t.uses>=2:
			why = "本转折点已执行两次"
		elif id=="26_devices" and (marks(e,o.side,id).size()>=2 or e._carried_count(o.side,id)>0):
			why = "已有两枚装置或装置正在被携带"
		elif id=="26_intercept" and (not o.get("carried",[]).is_empty() or targets(e,o).is_empty()):
			why = "须未携带标记且 3″ 内有尚未被拦截的有效目标"
		elif id in ["26_spoils","26_blood","26_flares"] and local_marks(e,o,id).is_empty():
			why = "控制范围内无可用标记"
		out.append({"id":key,"name":ACTIONS[id]+" (%dAP)"%cost,"cost":cost,"enabled":why.is_empty(),
			"desc":e.tac_op_info(id).rule if why.is_empty() else why,"needs_point":key in POINTS,"needs_target":id=="26_intercept"})
	if not local_marks(e,o,"26_destroy").is_empty():
		out.append({"id":"tac_26_destroy","name":"摧毁装置 (1AP)","cost":1,"enabled":free and o.ap_left>0 and "tac_pickup" not in o.actions_taken and e._can_carry(o,"26_devices"),
			"desc":"拾取并摧毁己方控制的敌方装置。"})
	return out


static func auto_point(e,o: Dictionary,action: String) -> Vector2:
	var best := Vector2.INF
	var value := -INF
	for i in 33:
		var p: Vector2 = o.pos + Vector2.RIGHT.rotated(i*TAU/16.0)*(0.0 if i==32 else (1.8 if i<16 else 1.0))
		if not preview(e,o.uid,action,p).ok:
			continue
		var v := -p.distance_to(o.pos)*0.1
		for foe in live(e,other(o.side)):
			var d := gap(e,p,R,foe.pos,foe.base_radius)
			if d<=4:
				v += foe.apl_base
			if d<=1:
				v -= 1
		if v>value:
			best = p
			value = v
	return best


static func perform(e, o: Dictionary, action: String, target := "", pos := Vector2.INF, index := 0) -> Dictionary:
	var failure := {"ok":false,"msg":"当前无法执行该战术行动"}
	if o.is_empty() or e.state.phase!="FIREFIGHT" or e.state.active_op_uid!=o.uid or e.has_guard_interrupt() or not e._on_board(o):
		return failure
	var options: Array = e._tac_actions(o).filter(func(a):return a.id==action and a.enabled)
	if options.is_empty():
		return failure
	var id := action.trim_prefix("tac_")
	var s: String = o.side
	var mark := {}
	if action in POINTS:
		if pos==Vector2.INF:
			pos = auto_point(e,o,action)
		var check := preview(e,o.uid,action,pos)
		if not check.ok:
			return {"ok":false,"msg":check.reason}
		mark = {"kind":id,"pos":pos,"side":s,"pieces":check.pieces}
	elif id=="26_intercept":
		if not targets(e,o).any(func(enemy):return enemy.uid==target):
			return failure
	else:
		var near := local_marks(e,o,id)
		if index<0 or index>=near.size():
			return failure
		mark = near[index]
	e.push_undo()
	o.ap_left -= options[0].cost
	o.actions_taken.append("tac_pickup" if id=="26_destroy" else action)
	if id!="26_destroy":
		e._consume_servo(o)
		e._tac_reveal(s)
		var t: Dictionary = e._tac_side(s)
		t.uses = int(t.get("uses",0))+1 if t.get("uses_tp",0)==e.state.tp else 1
		t.uses_tp = e.state.tp
	var reason: String = ACTIONS.get(id,"摧毁装置")
	if action in POINTS:
		if id=="26_scan":
			mark.points = 0
			for foe in live(e,other(s)):
				if gap(e,pos,R,foe.pos,foe.base_radius)<=4:
					mark.points += foe.apl_base
			reason += " · %d 点"%mark.points
		e._eq_marks().append(mark)
		reason += " %s"%pos
	match id:
		"26_destroy","26_spoils":
			e._eq_marks().erase(mark)
			if id=="26_spoils":
				e._tac_gain(s,1,2,reason)
		"26_flares":
			mark.fired = true
			e._tac_gain(s,1,2,reason)
		"26_blood":
			mark.anointed = true
		"26_intercept":
			e.get_op(target).intercepted = e.state.tp
			o.carried = o.get("carried",[])
			o.carried.append({"item":id,"team":s})
			reason += " · "+e.get_op(target).name
	e.add_log(o.name+" · "+reason)
	e.recalculate_objectives_and_kills()
	e.complete_operative_action(o)
	return {"ok":true}


static func casualty(e, victim: Dictionary, killer: Dictionary) -> void:
	if victim.get("ignore_kill_op",false):
		return
	var s := other(victim.side)
	var id: String = e.tac_op_of(s)
	var t: Dictionary = e._tac_side(s)
	match id:
		"26_eliminate":
			if killer.get("side","")==s and t.get("planned",0)==e.state.tp and victim.uid in t.get("chosen",[]):
				e._tac_gain(s,1,2,"击倒指定目标 "+victim.name)
		"26_spoils":
			if t.get("placed",0)<6:
				t.placed = int(t.get("placed",0))+1
				e._tac_reveal(s)
				if interactive(e,s):
					enqueue(e,{"id":id,"side":s,"uid":victim.uid,"pos":victim.pos})
					return
				e._eq_marks().append({"kind":id,"side":s,"pos":victim.pos})
				e.add_log("战利品 · "+victim.name+" 倒下处放置一枚")
		"26_blood":
			var choices := marks(e,s,id).filter(func(m):return not m.get("bloody",false) and gap(e,m.pos,R,victim.pos,victim.base_radius)<=3)
			if not choices.is_empty():
				if interactive(e,s) and (choices.size()>1 or e.state.has("t26_events")):
					enqueue(e,{"id":id,"side":s,"options":choices})
					return
				choices.sort_custom(func(a,b):return a.pos.distance_to(victim.pos)<b.pos.distance_to(victim.pos))
				choices[0].bloody = true
				e.add_log("血之仪式 · %s 染血"%choices[0].pos)


static func distinct(pairs: Array) -> int:
	var n := 0
	for i in pairs.size():
		for uid in pairs[i]:
			n = 1
			for j in i:
				for second in pairs[j]:
					if second!=uid:
						return 2
	return n


static func score(e,s: String,id: String,tp: int) -> void:
	if tp<2:
		return
	var t: Dictionary = e._tac_side(s)
	var enemy := other(s)
	var own := live(e,s)
	var foes := live(e,enemy)
	var ms := marks(e,s,id)
	var points := 0
	var chosen := own.filter(func(o):return t.get("planned",0)==tp and o.uid in t.get("chosen",[]))
	match id:
		"26_seekers":
			var pairs := []
			for o in chosen:
				if free_of_enemy(e,o):
					pairs.append(e.state.map.objectives.filter(func(obj):return e._op_contests_objective(o,obj)).map(func(obj):return obj.id))
			points = distinct(pairs)
		"26_scouts":
			if chosen.size()==2 and gap(e,chosen[0].pos,chosen[0].base_radius,chosen[1].pos,chosen[1].base_radius)>6:
				points = int(chosen.all(func(o):return e._wholly_in_enemy_territory(o) and free_of_enemy(e,o)))
				for o in chosen:
					if free_of_enemy(e,o) and G.point_to_rect_distance(o.pos,e.state.map["drop_zone_"+enemy.to_lower()])-o.base_radius<=4:
						points += 1
		"26_line":
			if t.get("planned",0)==2:
				points = int(not foes.any(func(o):return G.wholly_in_territory(o,s,e.state)))
				var balance := 0
				for o in own+foes:
					if mid(e,o.pos)-o.base_radius<=1:
						balance += e._op_apl(o)*(1 if o.side==s else -1)
				points += int(balance>0)
		"26_blood":
			if tp==4:
				for m in ms:
					points += int(m.get("bloody",false))+int(m.get("anointed",false))
		"26_ritual":
			for m in ms:
				var apl: Dictionary = e._marker_apl(m.pos,"",s)
				if apl[s]>apl[enemy]:
					points = 1+int(not foes.any(func(o):return e._op_reaches_marker(o,m.pos)))
		"26_devices":
			var pairs := []
			for m in ms:
				var ids := []
				for o in foes:
					if gap(e,m.pos,R,o.pos,o.base_radius)<=4 and e.state.map.objectives.any(func(obj):return e._op_contests_objective(o,obj)):
						ids.append(o.uid)
				pairs.append(ids)
			points = distinct(pairs)
		"26_sabotage":
			for m in ms:
				var apl: Dictionary = e._marker_apl(m.pos)
				if apl[s]!=apl[enemy]:
					m.disabled = apl[s]<apl[enemy]
				points += int(not m.get("disabled",false))
		"26_scan":
			var controlled := scan_options(e,s)
			if t.has("redeem"):
				var redeemed := 0
				for m in controlled:
					if m in t.redeem:
						redeemed += m.points
						e._eq_marks().erase(m)
				e.add_log("【%s】扫描敌阵 · 移除 %d 枚，合计 %d 点，保留 %d 枚受控标记" % [e.state.sides[s].name,t.redeem.size(),redeemed,controlled.size()-t.redeem.size()])
				t.erase("redeem")
				e._tac_gain(s,2 if redeemed>=8 else int(redeemed>=6),2,"扫描 %d 点"%redeemed)
				return
			controlled.sort_custom(func(a,b):return a.points>b.points)
			var total := 0
			var used := []
			for m in controlled:
				if total>=8 or m.points==0:
					break
				total += m.points
				used.append(m)
			points = 2 if total>=8 else int(total>=6)
			if points>0:
				for m in used:
					if total-m.points>=6 and points==1:
						total -= m.points
					else:
						e._eq_marks().erase(m)
		"26_intercept":
			for o in e.state.operatives:
				for item in o.get("carried",[]).duplicate():
					if item.item==id and item.team==s:
						points += int(o.side==s and e._on_board(o))
						o.carried.erase(item)
			for m in ms:
				var apl: Dictionary = e._marker_apl(m.pos)
				points += int(apl[s]>apl[enemy])
				e._eq_marks().erase(m)
	if points>0:
		e._tac_gain(s,points,0 if id in ["26_blood","26_sabotage"] else 2,e.tac_op_info(id).name)


static func status(e,s: String,id: String) -> String:
	var t: Dictionary = e.state.sides[s].get("tac_state",{})
	if id in NOMINATE and t.get("planned",0)==e.state.tp:
		return "、".join(t.get("chosen",[]).map(func(uid):return e.get_op(uid).name+" "+uid))
	var ms := marks(e,s,id)
	if id=="26_intercept":
		return "携带 %d 枚"%e._carried_count(s,id)
	if id=="26_line" or ms.is_empty():
		return ""
	return " · ".join(ms.map(func(m):return label(m)))


static func label(m: Dictionary) -> String:
	match m.kind:
		"26_scan":return "扫描 %d"%m.points
		"26_blood":return "受膏" if m.get("anointed",false) else ("染血" if m.get("bloody",false) else "血仪")
		"26_sabotage":return "禁用" if m.get("disabled",false) else "破坏"
		"26_flares":return "已发射" if m.get("fired",false) else "信号弹"
	return {"26_ritual":"仪式","26_devices":"装置","26_spoils":"战利品","26_intercept":"计划"}.get(m.kind,"")

# Human decisions are queued only by a live match. Forecast boards settle
# immediately. Pause TP settlement before key and tac scores are recorded.
static func interactive(e,s: String) -> bool:
	return e.tac_interactive and not e._ai_projection and not e.is_ai_side(s)


static func enqueue(e, event: Dictionary) -> void:
	if not e.state.has("t26_events"):
		e.state.t26_events = []
	e.state.t26_events.append(event)


static func scan_options(e,s: String) -> Array:
	# The card allows any controlled scan marker, even one placed by the opponent.
	return e.state.get("eq_markers",[]).filter(func(m):
		if m.kind != "26_scan":
			return false
		var apl: Dictionary = e._marker_apl(m.pos)
		return apl[s]>apl[other(s)])


static func before_score(e) -> bool:
	if not e.tac_interactive or e._ai_projection:
		return false
	if e.state.tp >= 2 and not e.state.has("t26_finishing"):
		for s in ["A","B"]:
			if e.tac_op_of(s)=="26_scan" and interactive(e,s):
				var available := scan_options(e,s)
				var blocked := []
				for m in e.state.get("eq_markers",[]):
					if m.kind != "26_scan" or m in available:
						continue
					var apl: Dictionary = e._marker_apl(m.pos)
					blocked.append("%s · %d 点 (%.1f, %.1f) · APL %d∶%d" % [m.side,m.points,m.pos.x,m.pos.y,apl[s],apl[other(s)]])
				if not blocked.is_empty():
					e.add_log("【%s】扫描敌阵 · 未控制，无法移除（己方∶敌方）%s" % [e.state.sides[s].name,"、".join(blocked)])
				if not available.is_empty():
					enqueue(e,{"id":"26_scan","side":s,"options":available,"blocked":blocked})
	if not e.state.get("t26_events",[]).is_empty():
		e.state.t26_finishing = true
		return true
	e.state.erase("t26_finishing")
	return false


static func decide(e, p: Vector2, indices: Array) -> bool:
	var events: Array = e.state.get("t26_events",[])
	if events.is_empty():
		return false
	var q: Dictionary = events[0]
	var s: String = q.side
	match q.id:
		"26_spoils":
			var victim: Dictionary = e.get_op(q.uid).duplicate()
			victim.pos = q.pos
			if not p.is_finite() or not Rect2(Vector2.ZERO,KTData.board_size(e.state.map)).grow(-R).has_point(p) or not e._op_reaches_marker(victim,p):
				return false
			e._eq_marks().append({"kind":q.id,"side":s,"pos":p})
			e.add_log("战利品 · %s 放置于 %s"%[victim.name,p])
		"26_blood":
			if indices.size()!=1 or indices[0]<0 or indices[0]>=q.options.size():
				return false
			var selected: Dictionary = q.options[indices[0]]
			for mark in marks(e,s,q.id):
				if mark.pos==selected.pos:
					mark.bloody = true
			e.add_log("血之仪式 · %s 染血"%selected.pos)
			for pending in events.slice(1):
				if pending.id=="26_blood" and pending.side==s:
					pending.options = pending.options.filter(func(m):return m.pos!=selected.pos)
		"26_scan":
			var chosen := []
			var available := scan_options(e,s)
			for i in indices:
				if i<0 or i>=q.options.size() or q.options[i] in chosen or q.options[i] not in available:
					return false
				chosen.append(q.options[i])
			e._tac_side(s).redeem = chosen
	events.pop_front()
	if events.is_empty():
		e.state.erase("t26_events")
		if e.state.has("t26_finishing"):
			e._finish_turning_point()
	return true
