class_name TrenchLesson
extends Lesson
## Digging to a set depth with the grade colours and the depth readout.

const DEPTH := 0.4
const TOLERANCE := 0.1
const TOO_DEEP := 0.15
## One bucket wide, like a real trench.
const SIZE := Vector2(0.5, 1.1)
## The walls don't stand straight up, so this much along each side isn't counted.
const FOOT := 0.05

var _centre := Vector3.ZERO
var _cells := PackedInt32Array()
var _level := 0.0
var _over := 0


func _init() -> void:
	title = "Dig to a depth"
	brief = "Dig the pegged-out trench 40 cm deep with a flat bottom. The colours on the ground and the readout above the controls show how far there is to go."
	start_pos = Vector3(-40, 0, -14)


func _build_markers() -> void:
	_centre = _at(0.09, 2.55)
	_cells = _cells_in_rect(_centre, SIZE - Vector2(FOOT * 2.0, 0.0))
	var sum := 0.0
	for y in terrain.read("height", _cells):
		sum += y
	_level = sum / maxf(_cells.size(), 1) - DEPTH
	_over = 0
	var h := SIZE * 0.5
	var corners := [Vector3(-h.x, 0, -h.y), Vector3(h.x, 0, -h.y), Vector3(h.x, 0, h.y), Vector3(-h.x, 0, h.y)]
	for k in 4:
		_peg(_centre + corners[k], 0.5)


func grade_target() -> Dictionary:
	return {"rect": Rect2(_centre.x - SIZE.x * 0.5, _centre.z - SIZE.y * 0.5, SIZE.x, SIZE.y),
			"level": terrain.global_position.y + _level, "tol": TOLERANCE, "low": TOO_DEEP}


func clean() -> bool:
	_share_at(0.0)
	return _over * terrain.cell_size * terrain.cell_size <= 0.15


func clean_goal() -> String:
	return "Don't dig more than 15 cm too deep, and don't tip over"


## Share of the trench within [param above] metres of its full depth.
func _share_at(above: float) -> float:
	var ok := 0
	_over = 0
	for h in terrain.read("height", _cells):
		if h <= _level + TOLERANCE + above:
			ok += 1
		if h < _level - TOO_DEEP:
			_over += 1
	return float(ok) / maxf(_cells.size(), 1)


func _make_steps() -> Array[LessonStep]:
	return [
		LessonStep.new("Find the readout", "Put the bucket over the pegged-out trench. A readout appears showing how far its edge is above the level you need.",
				["stick_out", "stick_in", "boom_up", "boom_down"],
				func() -> float:
					var e := _edge_now()
					return 1.0 if (grade_target().rect as Rect2).has_point(Vector2(e.x, e.z)) \
							else clampf(1.0 - _flat_distance(e, _centre) / 4.0, 0.0, 0.9)),
		LessonStep.new("Halfway down", "Dig out the trench and dump the spoil to one side. Each white line on the ground is 25 cm above the level.",
				["stick_in", "bucket_curl", "boom_up", "slew_left", "slew_right", "bucket_dump"],
				func() -> float: return _share_at(DEPTH * 0.45) / 0.6)
				.with_hint("Take thin slices. Dump well clear, or the spoil slides back in."),
		LessonStep.new("Down to level", "Finish the bottom off. Amber still has to come out, green is right, red is too deep.",
				["stick_in", "bucket_curl", "boom_up", "boom_down"],
				func() -> float: return _share_at(0.0) / 0.8)
				.with_hint("For a flat bottom, raise the boom a little ({boom_up}) as you pull the stick in ({stick_in}). Drive back or forward if you can't reach an end."),
	]
