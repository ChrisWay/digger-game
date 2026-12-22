class_name ArmLesson
extends Lesson
## What each lever of an excavator does, one at a time, then all together.


func _init() -> void:
	title = "Know your levers"
	brief = "Two joysticks move the arm. Try each movement on its own, then use them together to touch the markers."
	start_pos = Vector3(-40, 0, -16)


func _make_steps() -> Array[LessonStep]:
	var out: Array[LessonStep] = [
		LessonStep.new("Boom up", "The boom is the big arm next to the cab. Raise it with {boom_up}.",
				["boom_up"], _moves(&"boom", 1.0, 18.0)),
		LessonStep.new("Boom down", "Lower it again with {boom_down}.",
				["boom_down"], _moves(&"boom", -1.0, 15.0)),
		LessonStep.new("Stick out", "The stick is the outer arm. Push it away from you with {stick_out}.",
				["stick_out"], _moves(&"stick", 1.0, 25.0)),
		LessonStep.new("Stick in", "Pull it back in with {stick_in}. This is the movement that does most of the digging.",
				["stick_in"], _moves(&"stick", -1.0, 25.0)),
		LessonStep.new("Open the bucket", "Open the bucket with {bucket_dump}. This is how you dump a load.",
				["bucket_dump"], _moves(&"bucket", 1.0, 40.0)),
		LessonStep.new("Curl the bucket", "Curl it back in with {bucket_curl}. Curling scoops the soil up and keeps it in.",
				["bucket_curl"], _moves(&"bucket", -1.0, 40.0)),
		LessonStep.new("Swing left", "The whole house turns on its tracks. Swing left with {slew_left}.",
				["slew_left"], _moves(&"slew", 1.0, 45.0)),
		LessonStep.new("Swing right", "And back to the right with {slew_right}. Let go early: it takes a moment to stop.",
				["slew_right"], _moves(&"slew", -1.0, 45.0)),
	]
	var poses := [
		{"slew": 0.0, "boom": 45.0, "stick": -60.0, "bucket": -20.0},
		{"slew": 60.0, "boom": 28.0, "stick": -100.0, "bucket": -50.0},
		{"slew": -50.0, "boom": 18.0, "stick": -70.0, "bucket": -20.0},
	]
	var texts := [
		"Now put it together: touch the ball with the bucket's teeth. It's high and far away, so raise the boom and push the stick out.",
		"Swing left to the next one. It's closer in.",
		"Last one: over to the right and low down.",
	]
	for k in poses.size():
		var at := _edge_at(poses[k])
		out.append(LessonStep.new("Touch marker %d" % (k + 1), texts[k],
				["boom_up", "boom_down", "stick_out", "stick_in", "slew_left", "slew_right"], _touches(at, 0.35))
				.with_begin(func() -> void: _show_ball(at, 0.3))
				.with_hint("Swing until the arm points at the ball first, then sort out the height with the boom and the distance with the stick."))
	return out
