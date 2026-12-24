class_name LevelJob
extends Job
## Grade a square pad flat to within a tolerance of a target level: the kind of
## job a dozer blade is for.

@export var size := Vector2(6.0, 6.0)
@export var tolerance := 0.06

var target_level := 0.0
var _cells := PackedInt32Array()
var _high := 0
var _low := 0


func _survey() -> void:
	_cells = _cells_in_rect(global_position, size)


func start() -> void:
	super()
	var sum := 0.0
	for h in terrain.read("height", _cells):
		sum += h
	target_level = sum / maxf(_cells.size(), 1)


## The level comes from the ground as it was before any work was done.
func save_state() -> Dictionary:
	return super().merged({"level": target_level})


func resume(state: Dictionary) -> void:
	super(state)
	target_level = state.level


func grade_target() -> Dictionary:
	return {"rect": Rect2(global_position.x - size.x * 0.5, global_position.z - size.y * 0.5, size.x, size.y),
			"level": terrain.global_position.y + target_level, "tol": tolerance, "low": tolerance}


func detail() -> String:
	return "%d%% within ±%d cm of the level  ·  %d%% high  ·  %d%% low" % [roundi(progress * 100.0),
			roundi(tolerance * 100.0), roundi(100.0 * _high / maxf(_cells.size(), 1)),
			roundi(100.0 * _low / maxf(_cells.size(), 1))]


func _measure() -> float:
	var ok := 0
	_high = 0
	_low = 0
	for h in terrain.read("height", _cells):
		var d := h - target_level
		if absf(d) <= tolerance:
			ok += 1
		elif d > 0.0:
			_high += 1
		else:
			_low += 1
	return float(ok) / maxf(_cells.size() * 0.95, 1.0)


func _build_markers() -> void:
	var hx := size.x * 0.5
	var hz := size.y * 0.5
	var c := global_position
	var corners := [c + Vector3(-hx, 0, -hz), c + Vector3(hx, 0, -hz), c + Vector3(hx, 0, hz), c + Vector3(-hx, 0, hz)]
	for k in 4:
		_peg(corners[k], 1.2)
	# The target level is drawn on the ground by the terrain shader
	# (see grade_target): high, on-level and low ground each get a colour.
