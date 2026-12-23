extends "res://src/ui/kt_tac_op_picker.gd"

const RULES := {
	"key": "通过执行任务行动和控制目标标识获得 VP。",
	"kill": "通过使敌方特工残废获得 VP。",
	"tac": "从战前选定的次要任务获得 VP。",
}


func _ready() -> void:
	_build_picker("PrimaryOpPicker", "PrimaryOpScroll", "ConfirmPrimaryOp", "主要行动", "PrimaryOp_", Vector2(776, 486))


static func entry_for(id: String) -> Dictionary:
	if not KTEngine.PRIMARY_OP_NAMES.has(id):
		return {}
	return {
		"id": id,
		"name": KTEngine.PRIMARY_OP_NAMES[id],
		"card": "res://assets/primary_ops/%s.jpg" % id,
		"implemented": true,
		"rule": RULES[id],
	}


static func options() -> Array:
	var cards: Array = []
	for id: String in KTEngine.PRIMARY_OP_NAMES:
		cards.append(entry_for(id))
	return cards
