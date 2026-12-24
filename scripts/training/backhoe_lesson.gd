class_name BackhoeLesson
extends Lesson
## The other end of the backhoe loader: swivelling the seat, the stabilisers
## and digging with the rear arm.

const BAY_RADIUS := 1.3

var _bay := Vector3.ZERO
var _cells := PackedInt32Array()


func _init() -> void:
	title = "Dig with the backhoe"
	brief = "Turn the seat round and dig with the arm at the back. The levers are the same as the mini digger's."
	start_pos = Vector3(-40, 0, -18)


func _build_markers() -> void:
	# The seat may still face the front, so work out the reach of the rear arm
	# as if it didn't.
	var hoe := machine as BackhoeLoader
	hoe.rear_mode = true
	_bay = _edge_at({"slew": 70.0, "boom": 35.0, "stick": -85.0, "bucket": -10.0})
	hoe.rear_mode = false
	_ring(_bay, BAY_RADIUS, 12)
	_cells = _cells_in_circle(_bay, BAY_RADIUS + 0.4)


func _make_steps() -> Array[LessonStep]:
	var out: Array[LessonStep] = [
		LessonStep.new("Swivel the seat", "Press {swap_seat} to turn the seat to the back. The stabiliser legs go down and hold the machine steady.",
				["swap_seat"],
				func() -> float: return 1.0 if (machine as BackhoeLoader).braced() else (0.5 if machine.get("rear_mode") else 0.0))
				.with_hint("The machine has to be standing still to swivel."),
	]
	out.append_array(_dig_cycle(_bay, BAY_RADIUS * 0.8, 0.6, func() -> float: return terrain.loose_volume(_cells), 0.06, 0.35, "the bay"))
	out.append(LessonStep.new("Tuck the arm in", "Fold up before you drive: raise the boom ({boom_up}), pull the stick in ({stick_in}) and curl the bucket ({bucket_curl}).",
			["boom_up", "stick_in", "bucket_curl"],
			func() -> float: return minf(inverse_lerp(0.0, 42.0, machine.get("boom")), inverse_lerp(-85.0, -130.0, machine.get("stick")))))
	out.append(LessonStep.new("Face the front", "Press {swap_seat} to turn back to the front. The legs come up and you can drive off.",
			["swap_seat"], func() -> float: return 0.0 if machine.get("rear_mode") else 1.0))
	return out
