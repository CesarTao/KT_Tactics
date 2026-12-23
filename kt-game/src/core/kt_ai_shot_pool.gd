extends RefCounted
## Exact face probabilities for a chosen profile and free reroll policy.
## Group rolls by retained dice. No match RNG or live equipment is consumed.

static func _add(pool: Dictionary, key: Variant, weight: float) -> void:
	pool[key] = float(pool.get(key,0.0))+weight


# x = critical, y = normal, z = forced rerolls, w = failure face histogram.
# Omen rerolls are set aside first so they cannot be rerolled twice.
static func _roll(count: int, hit: int, lethal: int, omen: String, all_misses: bool,
		same_face: bool, singles: int, cache: Dictionary) -> Dictionary:
	var key := ["dice",count,hit,lethal,omen,all_misses,same_face,singles]
	if cache.has(key):
		return cache[key]
	var faces := {}
	for face in range(1,7):
		var delta := Vector4i.ZERO
		if face == 6 and omen == "enemy":
			delta.z = 1
		elif face >= maxi(2,hit) or face == 6:
			if face >= lethal or face == 6:
				delta.x = 1
			else:
				delta.y = 1
		elif same_face and not all_misses:
			delta.w = 1 << (5*(face-1))
		_add(faces,delta,1.0/6.0)
	var states := {Vector4i.ZERO:1.0}
	for i in count:
		var updated := {}
		for prior: Vector4i in states:
			for delta: Vector4i in faces:
				_add(updated,prior+delta,float(states[prior])*float(faces[delta]))
		states = updated
	var result := {}
	for outcome: Vector4i in states:
		var failed := count-outcome.x-outcome.y-outcome.z
		var reroll := singles
		if same_face:
			var largest := 0
			for i in 5:
				largest = maxi(largest,(outcome.w >> (5*i)) & 31)
			reroll += largest
		var repeat := outcome.z + (failed if all_misses else mini(failed,reroll))
		var successes := Vector2i(outcome.x,outcome.y)
		if repeat == 0:
			_add(result,successes,states[outcome])
		else:
			var again := _roll(repeat,hit,lethal,"",false,false,0,cache)
			for extra: Vector2i in again:
				_add(result,successes+extra,float(states[outcome])*float(again[extra]))
	cache[key] = result
	return result


static func _saves(profile: Dictionary, crit: bool, cache: Dictionary) -> Dictionary:
	var rules: Dictionary = profile["rules"]
	var piercing := int(rules.get("piercing",0))
	if crit:
		piercing = maxi(piercing,int(rules.get("piercing_crits",0)))
	var auto := KTCombat.shooting_defence_pool(profile["cover_mode"],piercing,"1crit" if crit or piercing >= 2 else "2norm")
	var rerolls := int(profile["kas_def_reroll"])+int(profile["kas_demo_reroll"])+int(profile["long_vigil"])
	rerolls += int(profile["ci_wrath"])+int(profile["hoa_dwellers"])+int(profile["hoa_omen_def"] == "ally")
	var rolls := _roll(auto.z,profile["def_save"],profile["def_crit_save"],profile["hoa_omen_def"],false,false,rerolls,cache)
	var result := {}
	for dice: Vector2i in rolls:
		var bonus := int(profile["indomitus"] and auto.z-dice.x-dice.y >= 2)
		_add(result,dice+Vector2i(auto.y,auto.x+bonus),rolls[dice])
	return result


static func _packet(pool: Dictionary, damage: int, target: Dictionary) -> Dictionary:
	var reduced := KTCombat._hoa_flayer_damage(target,damage)
	var chance := 0.0
	if reduced >= 3:
		if target["team_id"] == "CHAOS-PM":
			chance = 1.0 if target.get("auto_resilient_active",false) else 0.5
		elif target.get("hoa_drug") == "painbringer":
			chance = 1.0/6.0
	var result := {}
	for prior: int in pool:
		if chance < 1.0:
			_add(result,prior+reduced,float(pool[prior])*(1.0-chance))
		if chance > 0.0:
			_add(result,prior+reduced-1,float(pool[prior])*chance)
	return result


static func distribution(board: KTEngine, actor: Dictionary, target: Dictionary, profile: Dictionary) -> Dictionary:
	if profile["ci_psychic_ranged"] and target["team_id"] == "IMP-CI":
		return {0:1.0}
	var cache := board._ai_dice_cache
	var side: Dictionary = board.state["sides"][actor["side"]]
	var defence: Dictionary = board.state["sides"][target["side"]]
	var purity: bool = KTCombat.has_equipment(side,"purityseals") and not side.get("purity_used_tp",false)
	var normal := KTCombat._deathwatch_damage(target,profile["normal_dmg"],true,defence,board.state,{"kind":"shoot"})
	var calm := KTCombat.has_kas_skill(defence,target,"calm") and normal >= 3
	var halo: bool = KTCombat.has_iron_halo(target)
	var key := ["shot",profile,purity,normal,calm,halo,target["op_id"],target["team_id"],target.get("hoa_drug",""),target.get("auto_resilient_active",false)]
	if cache.has(key):
		return cache[key]
	if cache.size() > 1024:
		cache.clear()
	var rules: Dictionary = profile["rules"]
	var count := int(profile["attack_dice_count"])
	var singles := int(rules.get("balanced",false))+int(profile["ammo_reroll"])+int(profile["hoa_omen_att"] == "ally")
	var rolls := _roll(count,profile["effective_hit"],profile["lethal_thresh"],profile["hoa_omen_att"],
		rules.get("relentless",false),rules.get("ceaseless",false),singles,cache)
	var saves := [_saves(profile,false,cache),_saves(profile,true,cache)]
	var packets := {}
	for dice: Vector2i in rolls:
		# Reuse retention (including Severe, Rending, Obscured and Purity)
		# and the engine's optimal save allocation on private records.
		var shot := profile.duplicate()
		shot.merge({"attacker_side":actor["side"],"resolution_log":[],"atk_dice":[]})
		for i in count:
			shot["atk_dice"].append({"val":6 if i < dice.x else (profile["effective_hit"] if i < dice.x+dice.y else 1)})
		var scratch := {"sides":{actor["side"]:side.duplicate()}}
		KTCombat.lock_in_shooting_attacks(shot,scratch,null,true)
		var retained: Dictionary = shot["retained_atk"]
		var defence_rolls: Dictionary = saves[int(retained["crits"] > 0)]
		for block: Vector2i in defence_rolls:
			var left := KTCombat._unblocked_shots(shot,block.x,block.y)
			_add(packets,Vector3i(left.x,maxi(0,left.y-int(halo)),retained["devastating_mw"]),float(rolls[dice])*float(defence_rolls[block]))
	var result := {}
	for hits: Vector3i in packets:
		var pool := {hits.z:1.0}
		for i in hits.x:
			pool = _packet(pool,profile["crit_dmg"],target)
		for i in hits.y:
			pool = _packet(pool,normal-int(calm and i == 0),target)
		for damage: int in pool:
			_add(result,damage,float(pool[damage])*float(packets[hits]))
	cache[key] = result
	return result
