extends RefCounted

# Relative utility (1..5). Melee includes parry/resistance, defence covers
# wounds, saves and ranged protection. Fire is ordered by target armour.
const RATINGS := {
	"dw_sergeant":    {"melee":4.0, "fire":Vector3(3.5,3.5,3.5), "defence":3.0},
	"dw_protector":   {"melee":4.5, "fire":Vector3(2.5,2,1.5), "defence":5.0},
	"dw_blademaster": {"melee":5.0, "fire":Vector3(3,3,2.5), "defence":3.0},
	"dw_bombard":     {"melee":2.0, "fire":Vector3(4.5,4.5,4), "defence":4.0},
	"dw_breacher":    {"melee":2.0, "fire":Vector3(4,3.5,3.5), "defence":4.0},
	"dw_crusher":     {"melee":4.5, "fire":Vector3(2.5,2,1.5), "defence":3.0},
	"dw_disruptor":   {"melee":2.0, "fire":Vector3(3.5,3,2.5), "defence":2.5},
	"dw_gunner":      {"melee":2.0, "fire":Vector3(4.5,5,5), "defence":3.0},
	"dw_headhunter":  {"melee":3.5, "fire":Vector3(3,3,2.5), "defence":3.0},
	"dw_hordeslayer": {"melee":2.0, "fire":Vector3(5,4,3), "defence":4.0},
	"dw_marksman":    {"melee":2.0, "fire":Vector3(4,4,3.5), "defence":3.0}}
const DUTY := {
	"dw_sergeant":"侧翼连续进攻", "dw_protector":"正面争点", "dw_blademaster":"反冲锋与横扫",
	"dw_bombard":"穿甲与洪流", "dw_breacher":"近距攻坚", "dw_crusher":"主动冲锋",
	"dw_disruptor":"延迟敌方激活", "dw_gunner":"远程反精英", "dw_headhunter":"隐匿突击",
	"dw_hordeslayer":"近距火焰与爆矢射击", "dw_marksman":"戒备封路"}


static func _tier(save: int) -> int:
	return clampi(5 - save, 0, 2)


static func armour_mix(ops: Array) -> Vector3:
	var mix := Vector3.ZERO
	for op: Dictionary in ops:
		mix[_tier(op.get("save",4))] += 1
	return mix / ops.size() if not ops.is_empty() else Vector3.UP


static func fire(op: Dictionary, save: int) -> float:
	var profile: Dictionary = RATINGS.get(op["op_id"], {})
	return profile.get("fire", Vector3(3,3,3))[_tier(save)]


# x melee, y fire against this opponent, z defence.
static func rating(op: Dictionary, armour := Vector3.UP) -> Vector3:
	var profile: Dictionary = RATINGS.get(op["op_id"], {})
	if profile.is_empty():
		return Vector3(3,3,3)
	return Vector3(profile.melee, profile.fire.dot(armour), profile.defence)


static func rank_squads(team: Dictionary, size: int, volkus := false, armour := Vector3.UP) -> Array[Dictionary]:
	var pool: Array = team["operatives"].map(func(o): return o["id"])
	var rows: Array[Dictionary] = []
	for mask in (1 << pool.size()):
		var ids: Array[String] = []
		for i in pool.size():
			if mask & (1 << i):
				ids.append(pool[i])
		if ids.size() != team["roster_size"] or not KTEngine.validate_roster(team,ids)["ok"]:
			continue
		# A marksman can fill either slot, but never both at once.
		var elite := size <= 6
		var hunt := volkus and not elite
		var flexible := ["dw_disruptor","dw_marksman"]
		if elite:
			flexible.append("dw_crusher")
		if hunt:
			flexible.append("dw_headhunter")
		var pairing := 0.0
		for gun in ["dw_gunner","dw_bombard","dw_marksman","dw_breacher","dw_hordeslayer"]:
			if gun in ids:
				pairing = maxf(pairing,2.0)
				for free in flexible:
					if free in ids and free != gun:
						pairing = 4.0
		var stats := Vector3.ZERO
		var score := pairing + 2.0 * int("dw_blademaster" in ids or (hunt and "dw_headhunter" in ids))
		var duties := PackedStringArray()
		for id in ids:
			stats += rating({"op_id":id},armour)
			duties.append(DUTY[id])
			match id:
				"dw_sergeant": score += 1.5
				"dw_marksman": score += 0.7
				"dw_disruptor": score += 0.9 + 0.6 * int("dw_crusher" in ids or "dw_blademaster" in ids)
				"dw_headhunter": score += 2.4 if hunt else -0.6
				"dw_crusher": score += 2.6 if elite else -0.6
				# Dual defence makes a contested point cheaper to hold with one operative.
				"dw_protector": score += 2.4
		score += minf(stats.x,18) * 0.33 + minf(stats.y,19) * 0.5
		score += minf(stats.z,18)*0.42
		if hunt and "dw_headhunter" in ids:
			duties.append("沃库斯对非精英队，夺首者可替代剑术大师突袭")
		if elite and "dw_crusher" in ids:
			duties.append("粉碎者针对少人数精英队")
		rows.append({"ids":ids,"score":score,"duties":"、".join(duties),"mask":mask})
	rows.sort_custom(func(a,b): return a["mask"] < b["mask"] if is_equal_approx(a["score"],b["score"]) else a["score"] > b["score"])
	return rows
