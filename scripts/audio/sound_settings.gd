class_name SoundSettings
extends Node
## How loud the game is, and whether it is muted. Sets the master bus, so it
## covers every sound, and is remembered between games in [member save_path].

signal changed

const STEP := 0.1
const SAVE_AFTER := 0.5  ## seconds after the last change, so a drag saves once

## 0..1, as the ear hears it.
var volume := 0.8:
	set(v):
		volume = clampf(v, 0.0, 1.0)
		_apply()
var muted := false:
	set(v):
		muted = v
		_apply()
var save_path := "user://sound.cfg"
var _save_in := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # the menu pauses the game
	load_settings()


func _process(delta: float) -> void:
	if _save_in > 0.0:
		_save_in -= delta
		if _save_in <= 0.0:
			save_settings()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("volume_up", true):
		turn(STEP)
	elif event.is_action_pressed("volume_down", true):
		turn(-STEP)
	elif event.is_action_pressed("mute"):
		toggle_mute()


func _exit_tree() -> void:
	if _save_in > 0.0:
		save_settings()


## Turns it up or down by [param by]. Asking for a volume means wanting sound.
func turn(by: float) -> void:
	set_volume(snappedf(volume + by, STEP))


func set_volume(v: float) -> void:
	muted = false
	volume = v
	_touched()


func toggle_mute() -> void:
	muted = not muted
	_touched()


## For the player: "Sound 80%" or "Sound off".
func text() -> String:
	return "Sound off" if muted or volume <= 0.0 else "Sound %d%%" % roundi(volume * 100.0)


func load_settings() -> void:
	var f := ConfigFile.new()
	if f.load(save_path) != OK:
		_apply()
		return
	volume = float(f.get_value("sound", "volume", volume))
	muted = bool(f.get_value("sound", "muted", muted))
	changed.emit()


func save_settings() -> void:
	_save_in = 0.0
	var f := ConfigFile.new()
	f.set_value("sound", "volume", volume)
	f.set_value("sound", "muted", muted)
	var err := f.save(save_path)
	if err != OK:
		push_warning("Couldn't save the sound settings to %s: %s" % [save_path, error_string(err)])


func _touched() -> void:
	_save_in = SAVE_AFTER
	changed.emit()


func _apply() -> void:
	# Loudness goes roughly with the square of the slider.
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(volume * volume, 0.0001)))
	AudioServer.set_bus_mute(0, muted or volume <= 0.0)
