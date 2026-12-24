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
	"next_job": [[KEY_M], [], []],
	"menu": [[KEY_ESCAPE], [JOY_BUTTON_START], []],
	"toggle_rain": [[KEY_R], [], []],
	"pump": [[KEY_P], [JOY_BUTTON_B], []],
	"reset_terrain": [[KEY_F5], [], []],
	"recover_machine": [[KEY_BACKSPACE], [], []],
	"toggle_help": [[KEY_H], [], []],
	"toggle_fullscreen": [[KEY_F11], [], []],
	"volume_down": [[KEY_MINUS, KEY_KP_SUBTRACT], [], []],
	"volume_up": [[KEY_EQUAL, KEY_KP_ADD], [], []],
	"mute": [[KEY_N], [], []],
	"toggle_stats": [[KEY_F3], [], []],
}

## What the tutorial calls each control on a gamepad. Actions that differ on
## wheeled machines are in [constant PAD_LABELS_WHEELED].
const PAD_LABELS := {
	"drive_forward": "LT + RT", "drive_back": "LB + RB", "turn_left": "RT", "turn_right": "LT",
	"slew_left": "left stick ←", "slew_right": "left stick →",
	"stick_out": "left stick ↑", "stick_in": "left stick ↓",
	"boom_up": "right stick ↓", "boom_down": "right stick ↑",
	"bucket_curl": "right stick ←", "bucket_dump": "right stick →",
	"blade_up": "D-pad ↑", "blade_down": "D-pad ↓",
	"swap_seat": "X", "camera_cycle": "Back", "switch_machine": "Y", "menu": "Start", "pump": "B",
}
const PAD_LABELS_WHEELED := {
	"drive_forward": "RT", "drive_back": "LT", "turn_left": "left stick ←", "turn_right": "left stick →",
}
const KEY_LABELS := {KEY_LEFT: "←", KEY_RIGHT: "→", KEY_UP: "↑", KEY_DOWN: "↓", KEY_ESCAPE: "Esc"}

## Added to Godot's own menu actions, which have no gamepad button to choose or
## go back with (only the sticks and D-pad, to move around).
const MENU_BUTTONS := {"ui_accept": JOY_BUTTON_A, "ui_cancel": JOY_BUTTON_B}
const ANY_DEVICE := -1

## True while the last thing the player touched was a gamepad.
var using_pad := false


func _input(event: InputEvent) -> void:
	if event is InputEventKey:
		using_pad = false
	elif event is InputEventJoypadButton or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.5):
		using_pad = true


## The key or gamepad control for [param action], as the player knows it.
func label(action: String, wheeled := false) -> String:
	if using_pad:
		if wheeled and PAD_LABELS_WHEELED.has(action):
			return PAD_LABELS_WHEELED[action]
		if PAD_LABELS.has(action):
			return PAD_LABELS[action]
	var keys: Array = BINDINGS[action][0]
	if keys.is_empty():
		return ""
	return KEY_LABELS.get(keys[0], OS.get_keycode_string(keys[0]))


## How far the player is pushing [param action] now (0..1), whichever device
## they use. Unlike [method Input.get_action_strength] this knows that two
## triggers together drive a tracked machine and one alone turns it.
func amount(action: String, wheeled := false) -> float:
	var direct := Input.get_action_strength(action)
	if wheeled:
		match action:
			"drive_forward": return maxf(wheeled_throttle(), 0.0)
			"drive_back": return maxf(-wheeled_throttle(), 0.0)
			"turn_left": return maxf(wheeled_steer(), 0.0)
			"turn_right": return maxf(-wheeled_steer(), 0.0)
		return direct
	var lt := axis("track_left_back", "track_left_forward")
	var rt := axis("track_right_back", "track_right_forward")
	match action:
		"drive_forward": return maxf(direct, (lt + rt) * 0.5)
		"drive_back": return maxf(direct, -(lt + rt) * 0.5)
		"turn_left": return maxf(direct, (rt - lt) * 0.5)
		"turn_right": return maxf(direct, (lt - rt) * 0.5)
	return direct


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # the menu shows prompts while paused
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
	for action in MENU_BUTTONS:
		var ev := InputEventJoypadButton.new()
		ev.device = ANY_DEVICE
		ev.button_index = MENU_BUTTONS[action]
		if not InputMap.action_has_event(action, ev):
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
