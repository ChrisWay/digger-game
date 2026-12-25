extends SceneTree
## Headless check that shoving a buried bucket sideways or away from the
## machine, or swinging it through deep loose sand, heaps the soil up beside it
## instead of throwing it up in a spike.
## Run:  godot --headless --path . -s res://tests/test_shove.gd

const FRAMES := 150
const ARM := ["slew_left", "slew_right", "stick_out", "stick_in", "boom_up", "boom_down", "bucket_in", "bucket_out"]

var main: Node
var t
var f := 0
var sf := 0
var failures := 0
var cases := []
var highest := 0.0
var best := {}
var v0 := 0.0
var base := PackedFloat32Array()  ## the ground before it was shoved


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func hold(action: String) -> void:
	for a in ARM:
		if InputMap.has_action(a):
			Input.action_release(a)
	if action != "":
		Input.action_press(action)


## Highest point near the bucket above the ground as it was.
func rise(m) -> float:
	var g: Vector2 = t._world_to_grid(m._tool_node.global_transform * m._tool.edge_local)
	var r := roundi(3.75 / t.cell_size)
	var near := Rect2i(int(g.x) - r, int(g.y) - r, r * 2, r * 2)
	var now: PackedFloat32Array = t.heights(near)
	var top := 0.0
	for k in now.size():
		top = maxf(top, now[k] - base[t._idx(near.position.x + k % near.size.x, near.position.y + k / near.size.x)])
	return top


## All the soil there is, as the room it took up in the ground. A machine left
## from an earlier case may still be pouring out its bucket.
func total() -> float:
	var sum: float = t.soil_volume()
	for m in main.get_node("Machines").get_children():
		for b in ([m.loader_soil, m.hoe_soil] if "loader_soil" in m else m.buckets()):
			sum += Soil.in_ground(b.load_mix)
	return sum + Soil.in_ground(main.get_node("SoilParticles").in_flight())


## Lays a deep bed of loose sand along the way the bucket will swing, and puts
## the bucket [param sunk] of its size deep in it, floor at [param attitude].
func start_in_sand(m, sunk: float, attitude: float) -> void:
	t.reset_terrain()
	m.boom = -15.0
	m.bucket = attitude - m.boom - m.stick
	m._apply_joints()
	var size: float = m._tool.edge_local.length()
	var arm: Vector3 = m._tool_node.global_position - m.global_position
	arm.y = 0.0
	for k in range(-2, 9):
		t.deposit(m.global_position + arm.rotated(Vector3.UP, k * 0.3), size * 2.2, size * size * size * 6.0,
				Soil.pure(Soil.SAND))
	t.settle_fully()
	while m.boom < 60.0:
		var deep := -INF
		for p: Vector3 in m._tool._shell:
			var w: Vector3 = m._tool_node.global_transform * p
			deep = maxf(deep, t.get_height_at(w) - w.y)
		if deep <= sunk * size:
			break
		m.boom += 0.5
		m.bucket -= 0.5
		m._apply_joints()


func _physics_process(_dt: float) -> bool:
	f += 1
	if f < 4:
		return false
	if f == 4:
		print("shoving a buried bucket")
		t = main.get_node("Terrain")
		var big = main.get_node("Machines/BigExcavator")
		var mini = main.get_node("Machines/MiniDigger")
		var hoe = main.get_node("Machines/BackhoeLoader")
		hoe.rear_mode = true
		# [machine, boom angle, which way]: from just in the ground to far too deep.
		for boom: float in [12.0, 0.0, -8.0, -14.0]:
			for way: String in ["slew_left", "stick_out"]:
				cases.append([big, boom, way])
				cases.append([mini, boom, way])
		for way: String in ["slew_left", "stick_out"]:
			cases.append([hoe, 0.0, way])
			cases.append([hoe, -14.0, way])
		# [machine, how deep, which way, angle of the bucket], in loose sand.
		for deep: float in [0.3, 0.7]:
			for attitude: float in [-100.0, -150.0]:
				cases.append([big, deep, "slew_left", attitude])
				cases.append([mini, deep, "slew_left", attitude])
	var m = cases[0][0]
	var way: String = cases[0][2]
	sf += 1
	if sf == 1:
		var k := cases.size() % 20
		main._activate(m)
		m.empty_buckets()
		m.teleport(Vector3(-40 + (k % 4) * 14, 0, -40 + (k / 4) * 18), 0.0)
		m.slew = 0.0
		m.boom = cases[0][1]
		m.stick = -75.0
		m.bucket = -40.0
		m._apply_joints()
		if cases[0].size() > 3:
			m.teleport(Vector3(35, 0, 30 if m.name == "MiniDigger" else -30), 0.0)
			start_in_sand(m, cases[0][1], cases[0][3])
		base = t.read_all("height")
		m._reset_motion()
		highest = 0.0
		v0 = total()
		hold(way)
	if sf % 2 == 0:
		highest = maxf(highest, rise(m))
	if sf < FRAMES:
		return false
	hold("")
	sf = 0
	var size: float = m._tool.edge_local.length()
	var how := "boom %.0f°" % cases[0][1]
	if cases[0].size() > 3:
		how = "%.1f deep in sand at %.0f°" % [cases[0][1], cases[0][3]]
	check(highest < size, "%s, %s, %s: soil rises %.2f m (bucket %.2f m)" % [m.display_name, how, way, highest, size])
	if absf(total() - v0) > 1e-3:
		check(false, "soil lost or gained (%.6f m3)" % (total() - v0))
	best[way] = maxf(best.get(way, 0.0), highest)
	cases.pop_front()
	if not cases.is_empty():
		return false
	for w: String in best:
		check(best[w] > 0.05, "but %s still shoves a heap up (%.2f m)" % [w, best[w]])
	if failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if failures > 0 else 0)
	return true
