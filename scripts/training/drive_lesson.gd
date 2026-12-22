class_name DriveLesson
extends Lesson
## Driving on tracks, turning on the spot, reversing and the cameras.


func _init() -> void:
	title = "First drive"
	brief = "Get to know the mini digger's tracks. Drive to the flags, back up, and look around."
	start_pos = Vector3(-40, 0, -10)


func _build_markers() -> void:
	_peg(_at(1.0, 5.0), 1.2)
	_peg(_at(6.0, 8.5), 1.2)


func _make_steps() -> Array[LessonStep]:
	var a := _at(0.0, 5.0)
	var b := _at(5.0, 8.5)
	return [
		LessonStep.new("Drive forward", "Hold {drive_forward} to drive forward to the ring.",
				["drive_forward"], _reaches(a, 0.8)).with_begin(func() -> void: _show_spot(a, 0.8)),
		LessonStep.new("Turn on the spot", "Tracks can turn without moving along. Hold {turn_right} until you face the next ring.",
				["turn_right"], _faces(b, 10.0)).with_begin(func() -> void: _show_spot(b, 0.8))
				.with_hint("Gone past it? Turn back with {turn_left}. The blade is at the front."),
		LessonStep.new("Drive and steer", "Drive to the ring. Steer on the way with {turn_left} and {turn_right}.",
				["drive_forward", "turn_left", "turn_right"], _reaches(b, 0.8))
				.with_begin(func() -> void: _show_spot(b, 0.8)),
		LessonStep.new("Reverse", "Back up a few metres with {drive_back}.",
				["drive_back"], _reverses(2.5)),
		LessonStep.new("See from the cab", "Press {camera_cycle} to sit in the cab.",
				["camera_cycle"], func() -> float: return 1.0 if rig.mode == OrbitCamera.Mode.CAB else 0.0)
				.with_hint("Hold the middle mouse button and drag to look around."),
		LessonStep.new("Back outside", "Press {camera_cycle} again for the outside view. Use whichever you like from now on.",
				["camera_cycle"], func() -> float: return 1.0 if rig.mode == OrbitCamera.Mode.FOLLOW else 0.0)
				.with_hint("In the outside view, drag with the middle mouse button to look around and use the wheel to zoom."),
	]
