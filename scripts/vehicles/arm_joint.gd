class_name ArmJoint
extends RefCounted
## One powered joint of a machine's arm (or its swing). Steel and soil have
## momentum, so a joint's speed ramps up to what the lever asks for and coasts
## to a stop instead of switching on and off. See [method Machine._move_joint].

## Current speed, deg/s.
var rate := 0.0
## Seconds to reach full speed from rest (GUESS, set per machine).
var ramp := 0.2
## Hardest it can push at the bucket, as a share of the machine's weight. A
## boom can lift the whole machine, a stick or bucket can't.
var push := 1.5


func _init(ramp_seconds := 0.2) -> void:
	ramp = ramp_seconds


func stop() -> void:
	rate = 0.0
