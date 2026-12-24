class_name CompactJob
extends Job
## Roll a layer of freshly tipped fill until it is compacted: the roller's
## job. The fill is spread over the pad when the job starts; progress is the
## share of the pad whose fill is at least [member target] compacted.

@export var size := Vector2(6.0, 4.0)
@export var layer_depth := 0.3
@export var target := 0.9

var _cells := PackedInt32Array()


func _survey() -> void:
	_cells = _cells_in_rect(global_position, size)


func start() -> void:
	super()
	# Tip the fill in a grid of small loads, then let it slump flat-ish.
	var step := 1.0
	var nx := ceili(size.x / step)
	var nz := ceili(size.y / step)
	var per_load := size.x * size.y * layer_depth / (nx * nz)
	for z in nz:
		for x in nx:
			var p := global_position + Vector3(-size.x * 0.5 + (x + 0.5) * step, 0.0,
					-size.y * 0.5 + (z + 0.5) * step)
			terrain.deposit(p, step * 0.8, per_load, Soil.pure(Soil.TOPSOIL))
	terrain.settle_fully()


func detail() -> String:
	return "%d%% of the pad rolled to %d%% compaction" % [roundi(progress * 100.0), roundi(target * 100.0)]


func _measure() -> float:
	var ok := 0
	var loose := terrain.read("loose", _cells)
	var compaction := terrain.read("compaction", _cells)
	for k in _cells.size():
		if loose[k] < 0.02 or compaction[k] >= target:
			ok += 1
	return float(ok) / maxf(_cells.size() * 0.95, 1.0)


func _build_markers() -> void:
	var hx := size.x * 0.5
	var hz := size.y * 0.5
	var c := global_position
	var corners := [c + Vector3(-hx, 0, -hz), c + Vector3(hx, 0, -hz), c + Vector3(hx, 0, hz), c + Vector3(-hx, 0, hz)]
	for k in 4:
		_peg(corners[k], 1.0)
		_rope(corners[k], corners[(k + 1) % 4], 0.4)
