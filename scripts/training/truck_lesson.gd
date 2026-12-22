class_name TruckLesson
extends Lesson
## The 20 t excavator: swinging something heavy, and loading a truck.

var _swing_to := 0.0


func _init() -> void:
	title = "Load a truck"
	brief = "Everything on the 20 t excavator works like on the mini digger, but it's heavy. Learn to stop its swing, then load the tipper."
	start_pos = Vector3(8.5, 0, 6.0)
	view_yaw = -15.0


func _build_markers() -> void:
	truck.reset()


func _make_steps() -> Array[LessonStep]:
	_swing_to = 80.0
	var mark := _edge_at({"slew": _swing_to})
	# The middle of the tipper's body.
	var body := truck.global_transform * truck._body_origin
	var out: Array[LessonStep] = [
		LessonStep.new("Stop on the mark", "Swing left ({slew_left}) and stop with the bucket over the ring. Let go early: twenty tonnes takes a while to stop.",
				["slew_left", "slew_right"],
				func() -> float:
					var off := absf(wrapf(machine.get("slew") - _swing_to, -180.0, 180.0))
					return 1.0 if off < 7.0 else clampf(1.0 - off / 90.0, 0.0, 0.95))
				.holding(1.0).with_begin(func() -> void: _show_spot(mark, 1.0))
				.with_hint("Tap the control to creep the last bit."),
	]
	out.append_array(_dig_cycle(body, 1.0, 3.0, func() -> float: return truck.fill, 0.3, 2.4, "the truck"))
	out[1].text = "Swing back to the front. " + out[1].text
	out[5].text = "Swing right ({slew_right}) until the bucket is over the truck's body. Keep it higher than the sides."
	out[5].actions = ["slew_right"]
	for k in [5, 6, 7]:
		out[k].begin = func() -> void: _show_ring(body + Vector3.UP * (truck.body_size.y + 0.4), 0.9)
	out[6].text = "Open the bucket ({bucket_dump}). Tip it in gently, over the middle."
	return out
