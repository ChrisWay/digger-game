extends SceneTree
## Headless check of levelling a heap with the back of the bucket: the bucket
## moves smoothly over it, the heap doesn't come through the bucket's floor, what
## stood higher than the bucket went is gone behind it, and no soil is lost.
## Run:  godot --headless --fixed-fps 60 --path . -s res://tests/test_levelling.gd

const FRAMES := 200
const ARM := ["boom_up", "boom_down", "stick_in", "stick_out"]

var main: Node
var t
var f := 0
var sf := 0
var failures := 0
var cases := []
var target := 0.0
## Where the middle of the bucket's back has been.
var trail: Array[Vector3] = []
var lows: Array[float] = []
var inside := 0.0
var switched := 0
var steady := 0
var jump := 0.0
var resting := false
var v0 := 0.0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func hold(actions: Array) -> void:
	for a in ARM:
		if a in actions:
			Input.action_press(a)
		else:
			Input.action_release(a)


## Lowest point of the bucket's back.
func low(m) -> float:
	var y := INF
	for p in m._tool._shell:
		y = minf(y, (m._tool_node.global_transform * p).y)
	return y


## How far the ground stands above a line a little way inside the bucket's back.
func soil_inside(m) -> float:
	var size: float = m._tool.edge_local.length()
	var most := 0.0
	for q: Vector3 in m._tool._shell:
		if q.x == 0.0 and q.y > size * 0.1:
			for x: float in [-0.4, 0.0, 0.4]:
				var w: Vector3 = m._tool_node.global_transform * Vector3(x * m._tool.width, q.y - size * 0.15, q.z)
				most = maxf(most, t.get_height_at(w) - w.y)
	return most


## All the soil there is, as the room it took up in the ground.
func total(m) -> float:
	var sum: float = t.soil_volume() + Soil.in_ground(main.get_node("SoilParticles").in_flight())
	for b in ([m.loader_soil, m.hoe_soil] if "loader_soil" in m else m.buckets()):
		sum += Soil.in_ground(b.load_mix)
	return sum


## Puts the bucket on its back over the near or far side of a heap.
func start(m, way: String, attitude: float) -> void:
	main._activate(m)
	main.get_node("SoilParticles").clear()
	t.reset_terrain()
	m.empty_buckets()
	m.teleport(Vector3.ZERO, 0.0)
	m.slew = 0.0
	m.boom = 5.0
	m.stick = -105.0 if way == "stick_out" else -65.0
	m.bucket = attitude - m.boom - m.stick
	m._apply_joints()
	var size: float = m._tool.edge_local.length()
	var at: Vector3 = m._tool_node.global_position
	var away: Vector3 = at - m.global_position
	away.y = 0.0
	var middle := at + away.normalized() * size * (1.5 if way == "stick_out" else -1.5)
	target = t.get_height_at(middle) + size * 0.5
	t.deposit(middle, size * 3.0, size * size * size * 8.0, Soil.pure(Soil.TOPSOIL))
	t.settle_fully()
	while low(m) < t.get_height_at(m._tool_node.global_position) + 0.15 and m.boom < 60.0:
		m.boom += 1.0
		m.bucket -= 1.0
		m._apply_joints()
	m._reset_motion()
	lows.clear()
	trail.clear()
	inside = 0.0
	switched = 0
	steady = 0
	jump = 0.0
	resting = false
	v0 = total(m)


func _physics_process(_dt: float) -> bool:
	f += 1
	if f < 4:
		return false
	if f == 4:
		print("levelling a heap with the back of the bucket")
		t = main.get_node("Terrain")
		var big = main.get_node("Machines/BigExcavator")
		var mini = main.get_node("Machines/MiniDigger")
		var hoe = main.get_node("Machines/BackhoeLoader")
		hoe.rear_mode = true
		# [machine, which way, angle of the bucket, boom held down all the time or
		# worked to keep the bucket level]
		cases = [
			[big, "stick_in", -180.0, true],
			[big, "stick_in", -160.0, true],
			[big, "stick_out", -180.0, false],
			[big, "stick_out", -160.0, false],
			[mini, "stick_in", -180.0, true],
			[mini, "stick_in", -140.0, true],
			[mini, "stick_out", -160.0, false],
			[hoe, "stick_in", -160.0, true],
			[hoe, "stick_out", -160.0, false],
		]
	var c: Array = cases[0]
	var m = c[0]
	sf += 1
	if sf == 1:
		start(m, c[1], c[2])
	var y := low(m)
	lows.append(y)
	inside = maxf(inside, soil_inside(m))
	trail.append(m._tool_node.global_transform * m._tool._shell[5 * 3 + 1])
	if m._resting != resting:
		resting = m._resting
		switched += 1
	# Not when it comes off the end of the heap and the machine drops back onto
	# its tracks.
	steady = steady + 1 if resting else 0
	if steady > 2:
		jump = maxf(jump, absf(y - 2.0 * lows[-2] + lows[-3]))
	var levers := []
	if c[3] or y > target + 0.03:
		levers.append("boom_down")
	elif y < target - 0.03:
		levers.append("boom_up")
	if c[3] or sf > 40:
		levers.append(c[1])
	hold(levers)
	if sf < FRAMES:
		return false
	hold([])
	sf = 0
	var size: float = m._tool.edge_local.length()
	print("%s, %s, bucket at %.0f°, %s" % [m.display_name, c[1], c[2], "boom held down" if c[3] else "kept level"])
	check(jump < size * 0.03, "moves smoothly (at most %.0f mm of jump in a step)" % (jump * 1000.0))
	check(switched <= 10, "isn't dropped and caught again (%d times)" % switched)
	check(inside < size * 0.16, "no soil comes through its floor (%.2f m)" % inside)
	var left := 0.0
	for p in trail:
		var gone := trail[-1] - p
		if Vector2(gone.x, gone.z).length() > size:
			left = maxf(left, t.get_height_at(p) - p.y)
	# Working the boom makes it bob, and soil slides back into the dips.
	if c[3]:
		check(left < size * 0.1, "strikes off what stands higher than it goes (%.2f m left)" % left)
	if absf(total(m) - v0) > 1e-3:
		check(false, "soil lost or gained (%.6f m3)" % (total(m) - v0))
	cases.pop_front()
	if not cases.is_empty():
		return false
	if failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if failures > 0 else 0)
	return true
