extends SceneTree
## Works the level menu and the results screen with nothing but gamepad
## button presses.
## Run:  godot --headless --path . -s res://tests/test_menu.gd

const FRAMES_PER_STEP := 4  ## Time for the menu to lay itself out

var main: Node
var career
var menu
var first      ## the only level open to a new player
var f := 0
var failures := 0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func _process(_dt: float) -> bool:
	f += 1
	if f % FRAMES_PER_STEP != 0:
		return false
	match f / FRAMES_PER_STEP:
		1:
			career = main.get_node("Career")
			menu = main.get_node("LevelMenu")
			career.save_path = "user://test_menu_%d.cfg" % OS.get_process_id()
			career.load_progress()
			first = career.next_level()
			_press(JOY_BUTTON_START)
		2:
			check(menu.is_open() and paused, "Start opens the menu")
			_press(JOY_BUTTON_B)
		3:
			check(not menu.is_open() and not paused, "B goes back to the game")
			_press(JOY_BUTTON_START)
		4:
			_press(JOY_BUTTON_DPAD_RIGHT)
		5:
			_press(JOY_BUTTON_A)
		6:
			check(menu.is_open() and career.current == null, "A on a locked level does nothing")
			_press(JOY_BUTTON_DPAD_LEFT)
		7:
			_press(JOY_BUTTON_A)
		8:
			check(not menu.is_open() and career.current == first, "A starts the chosen level")
			first.job.completed.emit(first.job)
			menu._results_wait = 0.001
		9:
			check(menu._results.visible, "finishing it shows the results")
			_press(JOY_BUTTON_A)
		10:
			check(career.current == career.next_level(first) and not menu._results.visible, "A goes on to the next level")
			if FileAccess.file_exists(career.save_path):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(career.save_path))
			print("ALL TESTS PASSED" if failures == 0 else "%d FAILURES" % failures)
			quit(1 if failures else 0)
	return false


## Presses and lets go of a gamepad button.
func _press(button: JoyButton) -> void:
	for down: bool in [true, false]:
		var ev := InputEventJoypadButton.new()
		ev.button_index = button
		ev.pressed = down
		Input.parse_input_event(ev)
		Input.flush_buffered_events()
