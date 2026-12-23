extends RefCounted
## Integer damage distributions. Alternative actions mix, successive attacks convolve.

static func damage_pool(reply: Dictionary) -> Dictionary:
	if reply.has("pool"):
		return reply["pool"]
	var n := maxi(1,int(reply.get("dice",4)))
	var mean := maxf(0.0,reply["damage"])
	var per := maxf(mean/n,reply.get("per_hit",2.0))
	var p := clampf(mean/maxf(0.001,n*per),0,1)
	var result := {}
	var coefficient := 1.0
	for hits in range(n+1):
		var damage := roundi(hits*per)
		var prob := coefficient*pow(p,hits)*pow(1.0-p,n-hits)
		result[damage] = float(result.get(damage,0.0))+prob
		coefficient *= float(n-hits)/(hits+1)
	return result


static func harm(board: KTEngine, op: Dictionary, damage: float, certain := false) -> float:
	var hp := float(op["wounds_cur"])
	var tp := clampi(board.state["tp"],1,4)
	var light := lerpf(1.0,0.25,(tp-1)/3.0)
	var death := float(damage >= hp) if certain else kill(damage_pool({"damage":damage}),hp)
	var left := hp-damage
	var threshold := ceilf(float(op["wounds_max"])/2.0)
	var team: Dictionary = board.state["sides"][op["side"]]
	var immune: bool = team["active_ploys"].has("他们无所畏惧") or (op["team_id"] == "CHAOS-PM" and team.get("has_plague_bell",false)) or op.get("hoa_drug") == "agility"
	var injured := float(left < threshold and hp >= threshold and not immune)*(1.0-death)
	var critical := float(damage > 0 and left <= 0.25*float(op["wounds_max"]))*(1.0-death)
	return minf(hp,damage)*light + (1.0+tp)*injured + 2.0*critical + (4.0+hp*(1.0-light))*death


static func combine(a: Dictionary, b: Dictionary, exposure := 1.0) -> Dictionary:
	var result := {}
	for x: int in a:
		result[x] = float(result.get(x,0.0)) + float(a[x])*(1.0-exposure)
		for y: int in b:
			result[x+y] = float(result.get(x+y,0.0)) + float(a[x])*float(b[y])*exposure
	return result


static func kill(pool: Dictionary, hp: float) -> float:
	var chance := 0.0
	for hit: int in pool:
		if hit >= hp:
			chance += pool[hit]
	return clampf(chance,0.0,1.0)


static func evaluate(board: KTEngine, target: Dictionary, reply: Dictionary) -> void:
	var pool := damage_pool(reply)
	reply["pool"] = pool
	reply["kill_pressure"] = kill(pool,target["wounds_cur"])
	var pressure := 0.0
	for hit: int in pool:
		pressure += float(pool[hit])*harm(board,target,hit,true)
	reply["pressure"] = pressure


static func loss(hp: float, replies: Array, removed: Dictionary) -> float:
	return kill(incoming(hp,replies,removed),hp)


# The Vox acts first or shoots normally. Within the communications branch
# the second recipient only acts after the first had a chance to respond.
static func incoming(hp: float, replies: Array, removed: Dictionary) -> Dictionary:
	var boosts := []
	for reply: Dictionary in replies:
		var option: Dictionary = reply.get("vox",{})
		if not option.is_empty() and not removed.has(option["source"]) and not removed.has(reply["uid"]):
			boosts.append(option)
	boosts.sort_custom(func(a,b): return a["weight"] > b["weight"])
	var total := {}
	var selected := {}
	var prior := 1.0
	for i in range(boosts.size()+1):
		var current := float(boosts[i]["weight"])*float(boosts[i].get("availability",1.0)) if i < boosts.size() else 0.0
		if prior > current:
			var branch := _sequence(hp,replies,removed,selected)
			for hit: int in branch:
				total[hit] = float(total.get(hit,0.0))+float(branch[hit])*(prior-current)
		if current <= 0.0:
			break
		selected[boosts[i]["uid"]] = boosts[i]["pool"]
		selected[boosts[i]["source"]] = {0:1.0}
		prior = current
	return total


static func _sequence(hp: float, replies: Array, removed: Dictionary, selected: Dictionary) -> Dictionary:
	var total := {0:1.0}
	var seen := {}
	var later := false
	for reply: Dictionary in replies:
		var guard: bool = reply.get("window") == "guard"
		var uid: String = reply["uid"]
		var key := [uid,guard]
		if seen.has(key) or (not guard and removed.has(uid)):
			continue
		var boosted := not guard and selected.has(uid)
		if not boosted and reply.get("window") == "vox":
			continue
		seen[key] = true
		var exposure := float(reply.get("exposure",0.55)) if later and not guard and not boosted else 1.0
		var pool: Dictionary = selected[uid] if boosted else damage_pool(reply)
		var combined := combine(total,pool,exposure*float(reply.get("availability",1.0)))
		total = {}
		for amount: int in combined:
			var capped := mini(amount,ceili(hp))
			total[capped] = float(total.get(capped,0.0))+float(combined[amount])
		later = later or (not guard and not boosted)
	return total


static func mean(pool: Dictionary, cap := INF) -> float:
	var result := 0.0
	for hit: int in pool:
		result += minf(hit,cap)*float(pool[hit])
	return result


static func mixture(a: Dictionary, b: Dictionary, weight: float) -> Dictionary:
	var result := {}
	for hit: int in a:
		result[hit] = float(a[hit])*(1.0-weight)
	for hit: int in b:
		result[hit] = float(result.get(hit,0.0))+float(b[hit])*weight
	return result
