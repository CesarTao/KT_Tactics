extends RefCounted
## One bounded memo per match. Workers only share complete, detached values.
## Keys are content-addressed so branching, undo and late worker completion
## cannot publish a result into a different position.
const LIMITS := {"response":256,"pair":512,"ray":6144,"routes":640,"path":12288}
var enabled := OS.get_environment("WHKT_AI_NO_REUSE") != "1"
var _lock := Mutex.new()
var _tables := {}
var _counts := {}


static func digest(value: Variant) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(var_to_bytes(value))
	return ctx.finish()


func position(engine: Object, extra: Array) -> PackedByteArray:
	var state: Dictionary = engine.state.duplicate()
	state.erase("log")
	return digest([state,engine._ai_public_tac_ops,engine._ai_projection,extra])


func lookup(layer: String, key: PackedByteArray) -> Variant:
	_lock.lock()
	var table: Dictionary = _tables.get(layer,{})
	var result: Variant = table.get(key)
	var counter := layer + ("_miss" if result == null else "_hit")
	_counts[counter] = _counts.get(counter,0)+1
	_lock.unlock()
	return result.duplicate(true) if result != null else null


func put(layer: String, key: PackedByteArray, value: Variant, started_usec := 0) -> void:
	var frozen: Variant = value.duplicate(true)
	_lock.lock()
	if started_usec > 0:
		var timing := layer+"_usec"
		_counts[timing] = _counts.get(timing,0)+Time.get_ticks_usec()-started_usec
	var table: Dictionary = _tables.get_or_add(layer,{})
	if table.size() >= LIMITS[layer] and not table.has(key):
		# Batch eviction avoids materializing all keys on every insertion.
		var keys := table.keys()
		for i in range(table.size() >> 2):
			table.erase(keys[i])
	table[key] = frozen
	_lock.unlock()


func stats() -> Dictionary:
	_lock.lock()
	var snapshot := _counts.duplicate()
	for layer: String in _tables:
		snapshot[layer+"_size"] = _tables[layer].size()
	_lock.unlock()
	return snapshot
