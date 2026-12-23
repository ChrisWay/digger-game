extends SceneTree
## Headless check that shoving a buried bucket sideways or away from the
## machine heaps the soil up beside it, instead of throwing it up in a spike.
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
	var top := 0.0
	for z in range(int(g.y) - 30, int(g.y) + 30):
		for x in range(int(g.x) - 30, int(g.x) + 30):
			var i: int = t._idx(x, z)
			top = maxf(top, t.height[i] - t.orig[i])
	return top


## All the soil there is, as the room it took up in the ground. A machine left
## from an earlier case may still be pouring out its bucket.
func total() -> float:
	var sum: float = t.soil_volume()
	for m in main.get_node("Machines").get_children():
		for b in ([m.loader_soil, m.hoe_soil] if "loader_soil" in m else m.buckets()):
			sum += Soil.in_ground(b.load_mix)
	return sum + Soil.in_ground(main.get_node("SoilParticles").in_flight())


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
	var m = cases[0][0]
	var way: String = cases[0][2]
	sf += 1
	if sf == 1:
		var k := cases.size()
		main._activate(m)
		m.empty_buckets()
		m.teleport(Vector3(-40 + (k % 4) * 14, 0, -40 + (k / 4) * 18), 0.0)
		m.slew = 0.0
		m.boom = cases[0][1]
		m.stick = -75.0
		m.bucket = -40.0
		m._apply_joints()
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
	check(highest < size, "%s, boom %.0f°, %s: soil rises %.2f m (bucket %.2f m)" % [m.display_name, cases[0][1],
			way, highest, size])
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
