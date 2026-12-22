class_name FoundationJob
extends Job
## Dig a rectangular pit to a set depth below the original ground. Counts the
## share of the footprint that is down to depth (within tolerance) and flags
## over-digging, which a real groundworker would have to backfill.

@export var size := Vector2(4.0, 3.0)
@export var depth := 1.0
@export var tolerance := 0.1
@export var overdig_limit := 0.25

var _cells := PackedInt32Array()
var _over := 0
## Formation level in terrain-local height: a flat bottom [member depth]
## below the footprint's average original ground, like a real pit.
var level := 0.0


func start() -> void:
	_cells = _cells_in_rect(global_position, size)
	var avg := 0.0
	for i in _cells:
		avg += terrain.orig[i]
	level = avg / maxf(_cells.size(), 1) - depth
	super()


func grade_target() -> Dictionary:
	return {"rect": Rect2(global_position.x - size.x * 0.5, global_position.z - size.y * 0.5, size.x, size.y),
			"level": terrain.global_position.y + level, "tol": tolerance, "low": overdig_limit}


func detail() -> String:
	var s := "%d%% of the footprint at %.1f m" % [roundi(progress * 100.0), depth]
	if _over > 0:
		s += "  ·  %.1f m² over-dug" % (_over * terrain.cell_size * terrain.cell_size)
	return s


## A little over-digging in the corners is forgiven.
func clean() -> bool:
	return _over * terrain.cell_size * terrain.cell_size <= 0.25


func clean_goal() -> String:
	return "Over-dig no more than 0.25 m², and don't tip over"


func _measure() -> float:
	var ok := 0
	_over = 0
	for i in _cells:
		var h := terrain.height[i]
		if h <= level + tolerance:
			ok += 1
		if h < level - overdig_limit:
			_over += 1
	# Treat 97% as done: the bucket's rounded corners never get every cell.
	return float(ok) / maxf(_cells.size() * 0.97, 1.0)


func _build_markers() -> void:
	var hx := size.x * 0.5
	var hz := size.y * 0.5
	var c := global_position
	var corners := [c + Vector3(-hx, 0, -hz), c + Vector3(hx, 0, -hz), c + Vector3(hx, 0, hz), c + Vector3(-hx, 0, hz)]
	for k in 4:
		_peg(corners[k])
		_rope(corners[k], corners[(k + 1) % 4])
	# The formation level itself is drawn on the ground by the terrain shader
	# (see grade_target), so it shows up as you dig rather than hiding below.
