class_name BladeLesson
extends Lesson
## The mini digger's dozer blade.

const HEAP := 0.35
const RADIUS := 0.9

var _heap := Vector3.ZERO
var _cells := PackedInt32Array()
var _heaped := 1.0


func _init() -> void:
	title = "Push with the blade"
	brief = "The blade at the front moves loose soil by driving. Push the heap out of the ring."
	start_pos = Vector3(-40, 0, -12)


func _build_markers() -> void:
	_heap = _at(0.0, 4.0)
	_ring(_heap, RADIUS + 0.35, 10)
	terrain.deposit(_heap, 0.5, HEAP, Soil.pure(Soil.TOPSOIL))
	terrain.settle_fully()
	_cells = _cells_in_circle(_heap, RADIUS)
	_heaped = maxf(terrain.loose_volume(_cells), 0.01)


## The bottom of the blade above the ground under it (m).
func _blade_gap() -> float:
	var p: Vector3 = (machine as Excavator)._blade.global_position
	return p.y - terrain.get_height_at(p)


func _make_steps() -> Array[LessonStep]:
	return [
		LessonStep.new("Lower the blade", "Lower the blade with {blade_down} until it just touches the ground.",
				["blade_down"], func() -> float: return 1.0 if _blade_gap() < 0.05 else clampf(1.0 - _blade_gap() / 0.3, 0.0, 0.9)),
		LessonStep.new("Push the heap", "Drive forward ({drive_forward}) and push the heap out of the ring. Back up and take another run if some is left.",
				["drive_forward", "drive_back", "turn_left", "turn_right"],
				func() -> float: return (1.0 - terrain.loose_volume(_cells) / _heaped) / 0.65)
				.with_begin(func() -> void: _show_spot(_heap, RADIUS))
				.with_hint("If the tracks bog down, the blade is too deep: raise it a touch ({blade_up})."),
		LessonStep.new("Raise the blade", "Raise the blade all the way ({blade_up}) so it doesn't drag.",
				["blade_up"], func() -> float: return inverse_lerp(-0.1, 0.3, machine.get("blade_height"))),
		LessonStep.new("Back away", "Reverse clear of the heap ({drive_back}).",
				["drive_back"], _reverses(2.0)),
	]
