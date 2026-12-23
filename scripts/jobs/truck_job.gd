class_name TruckJob
extends Job
## Load a number of tipper trucks. The truck leaves on its own when full.

@export var truck_path: NodePath
@export var loads := 3

var _truck: DumpTruck


func _survey() -> void:
	_truck = get_node(truck_path) as DumpTruck


func start() -> void:
	super()
	_truck.reset()


func detail() -> String:
	if _truck == null:
		return ""
	var state := ""
	match _truck.state:
		DumpTruck.State.WAITING:
			state = "truck %.1f / %.1f m³" % [_truck.fill, _truck.capacity]
		DumpTruck.State.LEAVING, DumpTruck.State.AWAY:
			state = "truck away, next one on its way"
		DumpTruck.State.RETURNING:
			state = "truck arriving"
	if _truck.blocked:
		state = "truck can't get past: clear its way"
	return "%d / %d loads  ·  %s" % [_truck.loads_delivered, loads, state]


func _measure() -> float:
	if _truck == null:
		return 0.0
	var part := 0.0
	if _truck.state == DumpTruck.State.WAITING:
		part = _truck.fill / _truck.capacity
	return (_truck.loads_delivered + part * 0.99) / float(loads)


func _build_markers() -> void:
	pass
