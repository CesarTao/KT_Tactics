extends RefCounted
## Only a live battle binds a tray. AI projections have independent RNG instances.
## Rule resolution and presentation use the same pool, including D3 conversions.

const SINK := &"rule_dice_sink"


static func pool(rng: RandomNumberGenerator, count: int, sides: int, title: String, actor: Dictionary,
		prompt: String, outcome := "", roller := "", opposed := false) -> Array[int]:
	var values: Array[int] = []
	var faces: Array[int] = []
	for i in count:
		var face := rng.randi_range(1, 6)
		if sides == 3:
			# Permute the six equiprobable faces so seeded D3 results follow randi_range(1,3).
			face = 1 + 2 * ((face - 1) % 3) + int(face > 3)
		faces.append(face)
		values.append((face + 1) >> 1 if sides == 3 else face)
	if count > 0 and rng.has_meta(SINK):
		var sink: Callable = rng.get_meta(SINK)
		if sink.is_valid():
			var event := {"title": title, "subject": actor.get("name",""), "uid":actor.get("uid",""),
				"side":roller if not roller.is_empty() else actor.get("side",""), "prompt":prompt,
				"opposed":opposed, "values":values.duplicate(), "faces":faces, "sides":sides, "outcome":outcome}
			rng.set_meta(&"last_rule_roll", event)
			sink.call(event)
	return values


static func one(rng: RandomNumberGenerator, sides: int, title: String, actor: Dictionary,
		prompt: String, roller := "") -> int:
	return pool(rng, 1, sides, title, actor, prompt, "", roller)[0]


static func heal(rng: RandomNumberGenerator, target: Dictionary, title: String, count: int, bonus := 0) -> void:
	var formula := ("2D3" if count == 2 else "D3") + ("+%d" % bonus if bonus else "")
	var rolls := pool(rng,count,3,title,target,"恢复 %s 点已失去的耐伤。" % formula)
	var before := int(target.wounds_cur)
	var total := bonus
	for roll in rolls:
		total += roll
	target.wounds_cur = mini(int(target.wounds_max),before+total)
	result(rng,"恢复 %d 点耐伤 · 当前 %d/%d" % [target.wounds_cur-before,target.wounds_cur,target.wounds_max])


static func contest(rng: RandomNumberGenerator, title: String, actor: Dictionary, prompt: String) -> Array[int]:
	var pair := pool(rng, 2, 6, title, actor, prompt, "", "", true)
	while pair[0] == pair[1]:
		pair = pool(rng, 2, 6, title + " · 平局重投", actor, prompt, "", "", true)
	return pair


static func result(rng: RandomNumberGenerator, text: String) -> void:
	if rng.has_meta(&"last_rule_roll"):
		var event: Dictionary = rng.get_meta(&"last_rule_roll")
		event.outcome = text
