extends Node
## Autoload "Controls": registers the game's input actions at startup so the
## key and gamepad layout lives in one readable place.
##
## Excavator layout follows the ISO pattern used on most real machines:
##   left stick  X = slew (swing)     left stick  Y = stick (dipper) out / in
##   right stick X = bucket curl/dump right stick Y = boom down / up
## On the keyboard the left stick is the arrow keys and the right stick is IJKL.
##
## On a gamepad the tracked machines drive with one trigger per track (like
## the two travel levers in a real cab): LT / RT drive the left / right track
## forward, LB / RB drive it backward, so both sticks stay on the arm. The
## D-pad moves the dozer blade. Wheeled machines use RT to go, LT to brake /
## reverse, and the left stick (or D-pad) to steer.

const AXIS_DEADZONE := 0.2

## action -> [keys], [joypad buttons], [[axis, direction]]
const BINDINGS := {
	"drive_forward": [[KEY_W], [], []],
	"drive_back": [[KEY_S], [], []],
	"turn_left": [[KEY_A], [], []],
	"turn_right": [[KEY_D], [], []],
	"track_left_forward": [[], [], [[JOY_AXIS_TRIGGER_LEFT, 1.0]]],
	"track_right_forward": [[], [], [[JOY_AXIS_TRIGGER_RIGHT, 1.0]]],
	"track_left_back": [[], [JOY_BUTTON_LEFT_SHOULDER], []],
	"track_right_back": [[], [JOY_BUTTON_RIGHT_SHOULDER], []],
	"pad_up": [[], [JOY_BUTTON_DPAD_UP], []],
	"pad_down": [[], [JOY_BUTTON_DPAD_DOWN], []],
	"pad_left": [[], [JOY_BUTTON_DPAD_LEFT], []],
	"pad_right": [[], [JOY_BUTTON_DPAD_RIGHT], []],
	"slew_left": [[KEY_LEFT], [], [[JOY_AXIS_LEFT_X, -1.0]]],
	"slew_right": [[KEY_RIGHT], [], [[JOY_AXIS_LEFT_X, 1.0]]],
	"stick_out": [[KEY_UP], [], [[JOY_AXIS_LEFT_Y, -1.0]]],
	"stick_in": [[KEY_DOWN], [], [[JOY_AXIS_LEFT_Y, 1.0]]],
	"boom_up": [[KEY_I], [], [[JOY_AXIS_RIGHT_Y, 1.0]]],
	"boom_down": [[KEY_K], [], [[JOY_AXIS_RIGHT_Y, -1.0]]],
	"bucket_curl": [[KEY_J], [], [[JOY_AXIS_RIGHT_X, -1.0]]],
	"bucket_dump": [[KEY_L], [], [[JOY_AXIS_RIGHT_X, 1.0]]],
	"blade_up": [[KEY_T], [JOY_BUTTON_DPAD_UP], []],
	"blade_down": [[KEY_G], [JOY_BUTTON_DPAD_DOWN], []],
	"camera_cycle": [[KEY_C], [JOY_BUTTON_BACK], []],
	"switch_machine": [[KEY_TAB], [JOY_BUTTON_Y], []],
	"swap_seat": [[KEY_V], [JOY_BUTTON_X], []],
	"next_job": [[KEY_M], [JOY_BUTTON_START], []],
	"toggle_rain": [[KEY_R], [], []],
	"reset_terrain": [[KEY_F5], [], []],
	"recover_machine": [[KEY_BACKSPACE], [], []],
	"toggle_help": [[KEY_H], [], []],
	"toggle_fullscreen": [[KEY_F11], [], []],
	"toggle_stats": [[KEY_F3], [], []],
}


func _ready() -> void:
	for action in BINDINGS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action, AXIS_DEADZONE)
		var b: Array = BINDINGS[action]
		for key in b[0]:
			var ev := InputEventKey.new()
			ev.physical_keycode = key
			InputMap.action_add_event(action, ev)
		for btn in b[1]:
			var ev := InputEventJoypadButton.new()
			ev.button_index = btn
			InputMap.action_add_event(action, ev)
		for ax in b[2]:
			var ev := InputEventJoypadMotion.new()
			ev.axis = ax[0]
			ev.axis_value = ax[1]
			InputMap.action_add_event(action, ev)


## Throttle for wheeled machines: W / S, D-pad, or RT (go) and LT (brake,
## then reverse).
func wheeled_throttle() -> float:
	return clampf(axis("drive_back", "drive_forward") + axis("pad_down", "pad_up")
			+ Input.get_action_strength("track_right_forward") - Input.get_action_strength("track_left_forward"),
			-1.0, 1.0)


## Steering for wheeled machines (positive = left): A / D, D-pad or left stick.
func wheeled_steer() -> float:
	return clampf(axis("turn_right", "turn_left") + axis("pad_right", "pad_left")
			+ axis("slew_right", "slew_left"), -1.0, 1.0)


## -1..1 from a pair of actions (analogue on a gamepad, digital on keys).
func axis(negative: String, positive: String) -> float:
	return Input.get_action_strength(positive) - Input.get_action_strength(negative)
