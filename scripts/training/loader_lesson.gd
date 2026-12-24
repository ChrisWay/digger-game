class_name LoaderLesson
extends Lesson
## Driving the backhoe loader and filling its front bucket.

const BAY_RADIUS := 2.0

var _pile := Vector3.ZERO
var _bay := Vector3.ZERO
var _cells := PackedInt32Array()


func _init() -> void:
	title = "Use the front bucket"
	brief = "The backhoe loader steers like a car. Drive it to the sand, fill the front bucket and tip it in the bay."
	start_pos = Vector3(-38, 0, -2)


func _build_markers() -> void:
	_pile = _at(-5.0, 22.0)
	terrain.deposit(_pile, 0.8, 4.0, Soil.pure(Soil.SAND))
	terrain.settle_fully()
	_bay = _at(3.0, 15.0)
	_ring(_bay, BAY_RADIUS, 12)
	_cells = _cells_in_circle(_bay, BAY_RADIUS + 0.5)


func _make_steps() -> Array[LessonStep]:
	var a := _at(0.0, 6.0)
	var b := _at(-4.0, 13.5)
	return [
		LessonStep.new("Raise the bucket", "Lift the bucket ({boom_up}) and curl it back ({bucket_curl}) to drive. Keep it low, about knee height.",
				["boom_up", "bucket_curl"],
				func() -> float: return minf(inverse_lerp(-29.0, -20.0, machine.get("lift")), inverse_lerp(0.0, 18.0, machine.get("tilt")))),
		LessonStep.new("Drive off", "Hold {drive_forward} to drive to the ring. It takes a moment to get going.",
				["drive_forward"], _reaches(a, 1.3)).with_begin(func() -> void: _show_spot(a, 1.3)),
		LessonStep.new("Steer", "Steer left with {turn_left} towards the next ring. Wheels only turn you while you're moving.",
				["drive_forward", "turn_left", "turn_right"], _reaches(b, 1.5))
				.with_begin(func() -> void: _show_spot(b, 1.5))
				.with_hint("Missed it? Reverse ({drive_back}) and line up again."),
		LessonStep.new("Stop", "Let go and brake with {drive_back} until you stop.",
				["drive_back"], func() -> float: return 1.0 - (absf(machine.get("speed")) - 0.1) / 2.0).holding(0.3),
		LessonStep.new("Bucket flat", "Lower the bucket to the ground ({boom_down}) and tip it level ({bucket_dump}).",
				["boom_down", "bucket_dump"],
				func() -> float:
					var e := _edge_now()
					var low := 1.0 - (e.y - terrain.get_height_at(e) - 0.2) / 0.8
					return minf(low, 1.0 - (absf(machine.get("tilt")) - 10.0) / 30.0)),
		LessonStep.new("Drive into the pile", "Drive straight into the sand ({drive_forward}). As you slow down, curl back ({bucket_curl}) to fill the bucket.",
				["drive_forward", "bucket_curl"], _filled(0.5))
				.with_begin(func() -> void: _show_spot(_pile, 1.6))
				.with_hint("Keep the bucket flat on the ground until it's in the pile. If it stops filling, back up and take another run."),
		LessonStep.new("Curl and lift", "Curl right back ({bucket_curl}) and lift ({boom_up}) so nothing spills.",
				["bucket_curl", "boom_up"],
				func() -> float: return minf(minf(inverse_lerp(0.0, 25.0, machine.get("tilt")), inverse_lerp(-30.0, -15.0, machine.get("lift"))),
						machine.primary_bucket().fill / (machine.primary_bucket().capacity * 0.35))),
		LessonStep.new("Carry it to the bay", "Reverse out ({drive_back}) and drive to the roped-off bay, until the bucket is over it.",
				["drive_back", "drive_forward", "turn_left", "turn_right"], _loaded_over(_bay, BAY_RADIUS * 0.8, 0.3))
				.with_begin(func() -> void: _show_spot(_bay, BAY_RADIUS * 0.8))
				.with_hint("Back up a good way first so you have room to turn. Go gently: a raised load makes the machine tippy."),
		LessonStep.new("Tip it out", "Lift the bucket a bit higher ({boom_up}) and tip it out ({bucket_dump}).",
				["boom_up", "bucket_dump"], func() -> float: return terrain.loose_volume(_cells, Soil.SAND) / 0.3)
				.with_begin(func() -> void: _show_spot(_bay, BAY_RADIUS * 0.8)),
	]
