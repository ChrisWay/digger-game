class_name DigLesson
extends Lesson
## The dig cycle: reach, bite, fill, lift, swing, dump.

const BAY_RADIUS := 1.1
const TOTAL := 0.15

var _bay := Vector3.ZERO
var _cells := PackedInt32Array()


func _init() -> void:
	title = "Dig and dump"
	brief = "Dig a hole and pile the spoil in the roped-off bay beside you."
	start_pos = Vector3(-40, 0, -14)
	view_yaw = 5.0  # the bay is off to the right


func _build_markers() -> void:
	_bay = _edge_at({"slew": -85.0, "boom": 30.0, "stick": -80.0, "bucket": 0.0})
	_ring(_bay, BAY_RADIUS, 10)
	_cells = _cells_in_circle(_bay, BAY_RADIUS + 0.4)


func _make_steps() -> Array[LessonStep]:
	return _dig_cycle(_bay, BAY_RADIUS * 0.8, 0.5, func() -> float: return terrain.loose_volume(_cells), 0.02, TOTAL, "the bay")
