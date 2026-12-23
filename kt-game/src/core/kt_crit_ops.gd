extends RefCounted
## Approved Ops 2026, Chinese v12.1 pp.116–118. Per-objective state lives
## alongside control so undo and speculative boards keep independent copies.
# 1–3 share rules. Internal IDs 4–9 remain stable for 2026 simulations.
const ORB := 10
const CLAIM := 11
const CELL := 12
const DOWNLOAD := 13
const DATA := 14
const REBOOT := 15

static func rules_id(year: int, number: int) -> int:
	return number + 6 if year == 2025 and number >= 4 else number


static func card(year: int, number: int) -> String:
	return "res://assets/crit_ops/%s%d.png" % ["2025/" if year == 2025 else "", number]


static func title(year: int, number: int) -> String:
	if year == 2025 and number < 4:
		return ["","占领","掠夺","情报传输"][number]
	return NAMES[rules_id(year,number)]


const NAMES := ["","占领（确保）","掠夺","传输","对齐机魂","圣地","密钥提取","信号脉冲","解锁远古科技","序列代码","宝球","申索主张","能量电池","下载","数据","重启"]
const ACTIONS := ["","占领","掠夺","发起传输","转化机魂","亵渎","提取密钥","引导信号","输入代码","指派代码","移动法球","申索主张","拾取电池","下载","编译数据","重启"]
const HELP := ["",
	"占领持续至对手重新占领。回合末占有至少一处得 1 分，数量领先再得 1 分。",
	"每点每轮仅可掠夺一次。每次立即得 1 分，每方每轮最多 2 分。",
	"传输持续到下轮。回合末控制传输点得 1 分，控制的传输点更多再得 1 分。",
	"就绪时控制的点自动对齐。行动可解除敌方对齐，或对齐中立点。轮末每个己方对齐点得 1 分，最多 2 分。",
	"轮末控制的中立点先祝圣，每个控制的己方圣地得 1 分。敌人未争夺时可亵渎敌方圣地，立即得 1 分。",
	"每轮控制数领先得 1 分。全场可从敌方点提取一次密钥得 1 分。终局争夺密钥得 1 分，控制则得 2 分。未提取时改看敌方点。",
	"每方每轮可激活一个未激活点。此时控制两点得 1 分，三点得 2 分。轮末控制任一激活点再得 1 分。",
	"每轮控制数领先得 1 分。控制己方点时可将解锁指示物移到中央或敌方点，立即得 1 或 2 分。终局控制该点再得 2 或 3 分。",
	"就绪时先手、后手依次为己方点赋值，先手再为中央赋值。每轮 1–6 不重复。轮末收集控制点代码，终局按最长连续数字串计分。",
	"宝球从中央开始。控制所在点可花 1 AP 把宝球从中央移到任一方目标点，或从侧点移回中央。轮末每控制一个没有宝球的点得 1 分。",
	"计划步骤先手先选，每方每点全局限选一次。轮末主张成立得 1 分，控制点数领先另得 1 分。",
	"控制点数领先每轮得 1 分。TP2、3、4 拾取目标点分别花 3、2、1 AP。携带时重新部署最远 6″。终局每携带一枚得 1 分。",
	"轮末比较未下载的控制点数，领先得 1 分。中央和敌方点全局限下载一次，TP3 下载得 1 分，TP4 得 2 分。",
	"每点每轮可编译一次。TP2、3 轮末编译次数领先得 1 分。TP4 可编译，也可传输控制点上的全部数据，每点数据得 1 分。",
	"每轮双方秘密选点。同选则该点钝化，异选则未选的点钝化。TP2 起花 2 AP 重启。TP2 起轮末每控制一个未钝化点得 1 分。"]

static func objective(e: KTEngine, side: String) -> String:
	# Rank along the deployment axis, including asymmetric boards and swapped zones.
	var map: Dictionary = e.state["map"]
	var axis: Vector2 = map["drop_zone_b"].get_center() - map["drop_zone_a"].get_center()
	var points: Array = map["objectives"].duplicate()
	points.sort_custom(func(a,b): return a["pos"].dot(axis) < b["pos"].dot(axis))
	return points[0 if side == "A" else (-1 if side == "B" else 1)]["id"]


static func ready(e: KTEngine) -> void:
	var st := e.state
	if e.mission() == ORB and not st.has("orb"):
		st["orb"] = objective(e,"")
	if e.mission() == REBOOT:
		st.erase("disabled_point")
		st.erase("secret_choice")
	if e.mission() == 9:
		st["codes"] = {}
	if e.mission() == 4 and st["tp"] > 1:
		e.recalculate_objectives_and_kills()
		for point in st["objectives_state"].values():
			point["aligned"] = point["controlled_by"]


static func carrying(op: Dictionary) -> bool:
	for item in op.get("carried",[]):
		if item["item"] == "key":
			return true
	return false


static func legal(e: KTEngine, op: Dictionary, id: String) -> bool:
	var st := e.state
	var side: String = op["side"]
	var foe := "B" if side == "A" else "A"
	var team: Dictionary = st["sides"][side]
	var p: Dictionary = st["objectives_state"][id]
	if p["controlled_by"] != side:
		return false
	match e.mission():
		ORB: return st.get("orb",objective(e,"")) == id
		CELL: return not p.has("carrier") and op.get("carried",[]).is_empty() and not op["actions_taken"].has("tac_pickup")
		DOWNLOAD: return st["tp"] >= 3 and id != objective(e,side) and not p.has("downloaded")
		DATA: return not data_options(e,op,id).is_empty()
		REBOOT: return st.get("disabled_point") == id
		1: return p["secured_by"] != side
		2: return p.get("looted") != st["tp"]
		3: return p.get("signal") != st["tp"]
		4: return p.get("aligned","") != side
		5: return p.get("holy") == foe and p["apl_"+foe.to_lower()] == 0
		6: return not team.get("extracted",false) and id == objective(e,foe) and e._can_carry(op,"key")
		7: return team.get("pulsed") != st["tp"] and p.get("signal") != st["tp"]
		8: return not team.has("unlock") and id == objective(e,side)
	return false


static func gain(e: KTEngine, side: String, amount: int) -> void:
	var n := mini(amount,6-e.op_vp(side,"key"))
	if n > 0:
		e._record_turning_point_vp(side,"key",n)
		e.add_log("【%s】%s +%d VP" % [e.state["sides"][side]["name"],NAMES[e.mission()],n])


static func perform(e: KTEngine, op: Dictionary, id: String, destination: String) -> void:
	var st := e.state
	var side: String = op["side"]
	var team: Dictionary = st["sides"][side]
	var p: Dictionary = st["objectives_state"][id]
	match e.mission():
		ORB: st["orb"] = destination
		CELL:
			p["carrier"] = op["uid"]
			op["carried"] = [{"item":"battery","team":side,"objective":id}]
			op["actions_taken"].append("tac_pickup")
		DOWNLOAD:
			p["downloaded"] = true
			gain(e,side,st["tp"]-2)
		DATA:
			if destination == "upload":
				gain(e,side,p["data"])
				p["data"] = 0
			else:
				p["compiled"] = st["tp"]
				p["compiler"] = side
				p["data"] = int(p.get("data",0))+1
		REBOOT: st.erase("disabled_point")
		1: p["secured_by"] = side
		2:
			p["looted"] = st["tp"]
			var row: Dictionary = team["vp_by_tp"].get(st["tp"],{})
			if row.get("key",0) < 2:
				gain(e,side,1)
		3: p["signal"] = st["tp"]
		4: p["aligned"] = side if p.get("aligned","") == "" else ""
		5:
			p.erase("holy")
			gain(e,side,1)
		6:
			team["extracted"] = true
			if not op.has("carried"):
				op["carried"] = []
			op["carried"].append({"item":"key","team":side})
			gain(e,side,1)
		7:
			p["signal"] = st["tp"]
			team["pulsed"] = st["tp"]
			gain(e,side,maxi(0,controlled(st,side)-1))
		8:
			team["unlock"] = destination
			gain(e,side,1 if destination == objective(e,"") else 2)
			e.add_log("解锁指示物 → " + destination)


static func controlled(st: Dictionary, side: String) -> int:
	var count := 0
	for p in st["objectives_state"].values():
		count += int(p["controlled_by"] == side)
	return count


static func longest(numbers: Array) -> int:
	var best := 0
	var run := 0
	for i in range(1,7):
		run = run+1 if i in numbers else 0
		best = maxi(best,run)
	return best


static func collected(e: KTEngine, side: String) -> Array:
	var numbers: Array = e.state["sides"][side].get("sequence",[]).duplicate()
	for id in e.state.get("codes",{}):
		if e.state["objectives_state"][id]["controlled_by"] == side:
			var n: int = e.state["codes"][id]
			if n not in numbers:
				numbers.append(n)
	numbers.sort()
	return numbers


static func key_control(e: KTEngine, side: String, foe: String) -> int:
	if not e.state["sides"][side].get("extracted",false):
		var p: Dictionary = e.state["objectives_state"][objective(e,foe)]
		return 2 if p["controlled_by"] == side else int(p["apl_"+side.to_lower()] > 0)
	if e._carried_count(side,"key") > 0:
		return 2
	for marker in e.state.get("eq_markers",[]):
		if marker["kind"] == "key" and marker["side"] == side:
			var apl := e._marker_apl(marker["pos"])
			return 2 if apl[side] > apl[foe] else int(apl[side] > 0)
	return 0


static func gains(e: KTEngine) -> Dictionary:
	var st := e.state
	var result := {"A":0,"B":0}
	if st["tp"] < 2:
		return result
	var signals := {"A":0,"B":0}
	for p in st["objectives_state"].values():
		var owner: String = p["controlled_by"]
		if owner != "" and p.get("signal") == st["tp"]:
			signals[owner] += 1
	for side: String in result:
		var team: Dictionary = st["sides"][side]
		var foe := "B" if side == "A" else "A"
		var n := 0
		match e.mission():
			ORB,CLAIM,CELL,DOWNLOAD,DATA,REBOOT:
				n = old_points(e,side,foe)
			3: n = KTEngine.secure_points(signals[side],signals[foe])
			4:
				for p in st["objectives_state"].values():
					n += int(p.get("aligned") == side)
				n = mini(n,2)
			5:
				for p in st["objectives_state"].values():
					n += int(p["controlled_by"] == side and p.get("holy",side) == side)
			6,8:
				n = int(controlled(st,side) > controlled(st,foe))
				if st["tp"] == 4:
					if e.mission() == 6:
						n += key_control(e,side,foe)
					elif team.has("unlock") and st["objectives_state"][team["unlock"]]["controlled_by"] == side:
						n += 2 if team["unlock"] == objective(e,"") else 3
			7: n = int(signals[side] > 0)
			9:
				if st["tp"] == 4:
					n = longest(collected(e,side))
		result[side] = mini(n,6-e.op_vp(side,"key"))
	return result


static func settle(e: KTEngine) -> void:
	if e.state["tp"] < 2:
		return
	if e.mission() == 5:
		for p in e.state["objectives_state"].values():
			if not p.has("holy") and p["controlled_by"] != "":
				p["holy"] = p["controlled_by"]
	if e.mission() == 9:
		for side in ["A","B"]:
			e.state["sides"][side]["sequence"] = collected(e,side)
			e.add_log("【%s】已收集代码 %s" % [side,e.state["sides"][side]["sequence"]])
		e.state["codes"] = {}

static func label(e: KTEngine, id: String) -> String:
	var p: Dictionary = e.state["objectives_state"][id]
	match e.mission():
		ORB: return "宝球" if id == e.state.get("orb",objective(e,"")) else ""
		CLAIM:
			var claims := PackedStringArray()
			for side in ["A","B"]:
				var claim: Dictionary = e.state["sides"][side].get("claims",{}).get(id,{})
				if claim.get("tp") == e.state["tp"]:
					claims.append(side+(" 控制" if claim["control"] else " 排敌"))
			return " / ".join(claims)
		CELL: return "携带 "+p["controlled_by"] if p.has("carrier") else "电池"
		DOWNLOAD: return "已下载" if p.has("downloaded") else ""
		DATA: return "数据 %d"%p.get("data",0) + (" · "+p["compiler"] if p.get("compiled") == e.state["tp"] else "")
		REBOOT: return "钝化" if e.state.get("disabled_point") == id else ""
		2: return "已掠夺" if p.get("looted") == e.state["tp"] else ""
		3,7: return ("传输" if e.mission() == 3 else "已激活") if p.get("signal") == e.state["tp"] else ""
		4: return "对齐 "+p["aligned"] if p.get("aligned","") != "" else ""
		5: return "圣地 "+p["holy"] if p.has("holy") else ""
		6,8,9:
			var labels := PackedStringArray()
			for side: String in ["A","B"]:
				var home := objective(e,side)
				if home == id:
					labels.append(side+"方")
				if e.mission() == 8 and e.state["sides"][side].get("unlock",home) == id:
					labels.append("解锁 "+side)
			if e.state.get("codes",{}).has(id):
				labels.append("代码 %d"%e.state["codes"][id])
			return " · ".join(labels)
	return ""

static func old_points(e: KTEngine, side: String, foe: String) -> int:
	var st := e.state
	var counts := {side:0,foe:0}
	var n := 0
	var mission := e.mission()
	for id: String in st["objectives_state"]:
		var p: Dictionary = st["objectives_state"][id]
		var owner: String = p["controlled_by"]
		if mission == DATA:
			if st["tp"] < 4 and p.get("compiled") == st["tp"]:
				counts[p["compiler"]] += 1
			continue
		if mission == CLAIM:
			var claim: Dictionary = st["sides"][side].get("claims",{}).get(id,{})
			if claim.get("tp") == st["tp"]:
				n += int(owner == side if claim["control"] else p["apl_"+foe.to_lower()] == 0)
		if owner == "" or (mission == DOWNLOAD and p.has("downloaded")):
			continue
		counts[owner] += 1
		if owner != side:
			continue
		match mission:
			ORB: n += int(st.get("orb",objective(e,"")) != id)
			CELL: n += int(st["tp"] == 4 and p.has("carrier"))
			REBOOT: n += int(st.get("disabled_point") != id)
	if mission not in [ORB,REBOOT]:
		n += int(counts[side] > counts[foe])
	return n


static func orb_destinations(e: KTEngine, id: String) -> Array:
	var mid := objective(e,"")
	return [objective(e,"A"),objective(e,"B")] if id == mid else [mid]


static func orb_choice(e: KTEngine, side: String, id: String) -> String:
	var options := orb_destinations(e,id)
	for goal in options:
		if e.state["objectives_state"][goal]["controlled_by"] != side:
			return goal
	return options[0]


static func action_name(e: KTEngine) -> String:
	if e.mission() == DATA and e.state["tp"] == 4:
		return "数据行动"
	if e.mission() == CELL and not battery(e.get_op(e.state["active_op_uid"])).is_empty():
		return "放置电池"
	return ACTIONS[e.mission()]


static func battery(op: Dictionary) -> String:
	for item in op.get("carried",[]):
		if item["item"] == "battery":
			return item["objective"]
	return ""


static func sync_batteries(e: KTEngine) -> void:
	for obj in e.state["map"]["objectives"]:
		var p: Dictionary = e.state["objectives_state"][obj["id"]]
		if not p.has("carrier"):
			continue
		var op := e.get_op(p["carrier"])
		obj["pos"] = op["pos"]
		if not e._on_board(op):
			p.erase("carrier")

static func data_options(e: KTEngine, op: Dictionary, id: String) -> Array:
	var p: Dictionary = e.state["objectives_state"][id]
	var options := []
	if e.state["tp"] == 4 and p.get("data",0) > 0 and not op["actions_taken"].has("upload"):
		options.append("upload")
	if p.get("compiled") != e.state["tp"] and not op["actions_taken"].has("secure"):
		options.append("compile")
	return options
