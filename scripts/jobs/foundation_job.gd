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


func start() -> void:
	_cells = _cells_in_rect(global_position, size)
	super()


func detail() -> String:
	var s := "%d%% of the footprint at %.1f m" % [roundi(progress * 100.0), depth]
	if _over > 0:
		s += "  ·  %.1f m² over-dug" % (_over * terrain.cell_size * terrain.cell_size)
	return s


func _measure() -> float:
	var ok := 0
	_over = 0
	for i in _cells:
		var target := terrain.orig[i] - depth
		var h := terrain.height[i]
		if h <= target + tolerance:
			ok += 1
		if h < target - overdig_limit:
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
	# The formation level: a plane at the target depth that shows through
	# as you dig down to it.
	var avg := 0.0
	for i in _cells:
		avg += terrain.orig[i]
	avg /= maxf(_cells.size(), 1)
	var plane := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = size
	plane.mesh = pm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.3, 0.7, 1.0, 0.35)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	plane.material_override = m
	add_child(plane)
	plane.global_position = Vector3(c.x, terrain.global_position.y + avg - depth + 0.02, c.z)
