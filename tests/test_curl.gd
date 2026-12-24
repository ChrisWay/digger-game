extends SceneTree
## Headless check that curling or opening a bucket deep in the ground, with
## nothing else moving, doesn't throw the soil up in a spike.
## Run:  godot --headless --fixed-fps 60 --path . -s res://tests/test_curl.gd

const FRAMES := 110

var main: Node
var t
var f := 0
var sf := 0
var failures := 0
var cases := []
var before: PackedFloat32Array
var area: Rect2i
var highest := 0.0
var v0 := 0.0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


## Highest any spot near the bucket has risen above what it was.
func rise() -> float:
	var top := 0.0
	for z in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var i: int = t._idx(x, z)
			top = maxf(top, t._ground.Value("height", i) - before[i])
	return top


## All the soil there is, as the room it took up in the ground.
func total(m) -> float:
	var sum: float = t.soil_volume() + Soil.in_ground(main.get_node("SoilParticles").in_flight())
	for b in ([m.loader_soil, m.hoe_soil] if "loader_soil" in m else m.buckets()):
		sum += Soil.in_ground(b.load_mix)
	return sum


func start(m, boom: float, stick: float, way: String, fill: float, loose: bool) -> void:
	main._activate(m)
	main.get_node("SoilParticles").clear()
	t.reset_terrain()
	m.empty_buckets()
	m.teleport(Vector3.ZERO, 0.0)
	m.slew = 0.0
	m.boom = boom
	m.stick = stick
	m.bucket = 30.0 if way == "bucket_curl" else -160.0
	m._apply_joints()
	m._reset_motion()
	var at: Vector3 = m._tool_node.global_position
	var size: float = m._tool.edge_local.length()
	if loose:
		# A hole that has fallen in on the bucket.
		var mix: Array[float] = Soil.empty()
		t.deposit(at, size * 4.0, t.dig(at, size * 4.0, size * 5.0, INF, mix) * 0.8, mix)
	t.settle_fully()
	if fill > 0.0:
		var mix := Soil.empty()
		mix[Soil.CLAY] = m._tool.capacity * fill
		m._tool.set_load(mix)
	var g: Vector2 = t._world_to_grid(at)
	var r := int(ceil(size * 3.0 / t.cell_size))
	area = Rect2i(int(g.x) - r, int(g.y) - r, r * 2, r * 2)
	before = t.read_all("height")
	highest = 0.0
	v0 = total(m)
	Input.action_press(way)


func _physics_process(_dt: float) -> bool:
	f += 1
	if f < 4:
		return false
	if f == 4:
		print("curling a buried bucket")
		t = main.get_node("Terrain")
		var big = main.get_node("Machines/BigExcavator")
		var mini = main.get_node("Machines/MiniDigger")
		var hoe = main.get_node("Machines/BackhoeLoader")
		hoe.rear_mode = true
		# [machine, boom, stick, lever, how full, in loose soil]
		cases = [
			[big, -30.0, -90.0, "bucket_dump", 1.15, true],
			[big, -8.0, -60.0, "bucket_curl", 0.0, true],
			[big, -20.0, -60.0, "bucket_curl", 0.0, true],
			[big, -8.0, -60.0, "bucket_curl", 1.15, false],
			[big, 6.0, -90.0, "bucket_curl", 0.0, false],
			[mini, -30.0, -60.0, "bucket_dump", 0.0, true],
			[mini, -20.0, -60.0, "bucket_curl", 1.15, true],
			[mini, -8.0, -60.0, "bucket_curl", 1.15, false],
			[hoe, -30.0, -60.0, "bucket_dump", 0.0, true],
			[hoe, 6.0, -90.0, "bucket_curl", 1.15, true],
			[hoe, -30.0, -90.0, "bucket_dump", 1.15, false],
		]
	var c: Array = cases[0]
	var m = c[0]
	sf += 1
	if sf == 1:
		start(m, c[1], c[2], c[3], c[4], c[5])
	if sf % 3 == 0:
		highest = maxf(highest, rise())
	if sf < FRAMES:
		return false
	Input.action_release(c[3])
	sf = 0
	var size: float = m._tool.edge_local.length()
	check(highest < size * 0.85, "%s, boom %.0f°, %s %s bucket in %s soil: rises %.2f m (bucket %.2f m)" % [
			m.display_name, c[1], c[3], "full" if c[4] > 0.0 else "empty", "loose" if c[5] else "firm", highest, size])
	if absf(total(m) - v0) > 1e-3:
		check(false, "soil lost or gained (%.6f m3)" % (total(m) - v0))
	cases.pop_front()
	if not cases.is_empty():
		return false
	if failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if failures > 0 else 0)
	return true
