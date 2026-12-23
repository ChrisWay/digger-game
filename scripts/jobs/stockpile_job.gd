class_name StockpileJob
extends Job
## Move a heap of material into a marked bay. A heap is delivered when the job
## starts; progress is the loose volume of that material inside the bay.

@export var material := Soil.SAND
@export var volume := 8.0
@export var bay_radius := 2.5
## Where the delivered heap is tipped, relative to this job's position.
@export var heap_offset := Vector3(10, 0, 0)

var _cells := PackedInt32Array()
var _have := 0.0


func _survey() -> void:
	_cells = _cells_in_circle(global_position, bay_radius)


func start() -> void:
	super()
	terrain.deposit(global_position + heap_offset, 0.8, volume * 1.1, Soil.pure(material))
	terrain.settle_fully()


func detail() -> String:
	return "%.1f / %.1f m³ of %s in the bay" % [_have, volume, Soil.NAMES[material].to_lower()]


func _measure() -> float:
	var sum := 0.0
	for i in _cells:
		sum += terrain.loose_mat[i * 4 + material]
	# As loose material, however much driving over it has packed it.
	_have = sum * (1.0 + Soil.SWELL[material]) * terrain.cell_size * terrain.cell_size
	return _have / volume


func _build_markers() -> void:
	_ring(global_position, bay_radius, 14)
	var heap := global_position + heap_offset
	_peg(heap + Vector3(0, 0, 2.2), 1.4)
