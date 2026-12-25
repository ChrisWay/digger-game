extends SceneTree
## Headless checks of the mini digger's dozer blade: what it cuts is pushed along in
## a ridge as wide as the blade instead of a mound at its middle, it can be heard
## whichever way it moves, and it leaves the ground alone when it stands still.
## Run:  godot --headless --fixed-fps 60 --path . -s res://tests/test_blade.gd

const FRAMES := 180

var main: Node
var t
var d
var f := 0
var sf := 0
var case := 0
var failures := 0
var v0 := 0.0
var loudest := 0.0
var before := PackedFloat32Array()


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func hold(action: String) -> void:
	for a in ["drive_forward", "drive_back", "turn_left"]:
		Input.action_release(a)
	if action != "":
		Input.action_press(action)


## Puts the digger on flat, untouched ground with its blade [param blade] m up.
func put(x: float, blade: float) -> void:
	hold("")
	var n: int = t.verts_per_side
	var g: Vector2 = t._world_to_grid(Vector3(x, 0, 0))
	var wide := roundi(5.0 / t.cell_size)
	var long := roundi(7.5 / t.cell_size)
	for z in range(int(g.y) - long, int(g.y) + long):
		for i in range(z * n + int(g.x) - wide, z * n + int(g.x) + wide):
			t._ground.SetValue("height", i, 0.0)
			t._ground.SetValue("orig", i, 0.0)
	d.teleport(Vector3(x, 0, 0), 0.0)
	d.blade_height = blade
	d._apply_joints()
	d._reset_motion()
	v0 = t.soil_volume()
	loudest = 0.0


## Highest the soil stands in a strip in front of the blade, [param off] m to the
## right of its middle.
func rise(off: float) -> float:
	var top := -INF
	for k in 16:
		var p: Vector3 = d._blade.global_transform * Vector3(off, 0.0, -0.1 * k)
		top = maxf(top, t.get_height_at(p))
	return top


func _physics_process(_dt: float) -> bool:
	f += 1
	if f < 4:
		return false
	if f == 4:
		print("the dozer blade")
		t = main.get_node("Terrain")
		d = main.get_node("Machines/MiniDigger")
		main._activate(d)
	sf += 1
	if sf > 10:
		loudest = maxf(loudest, Soil.total(d.noise.scrape))
	match case:
		0:  # push forward
			if sf == 1:
				put(-30.0, -0.05)
				hold("drive_forward")
			if sf == FRAMES:
				var mid := rise(0.0)
				var ends := (rise(-0.45) + rise(0.45)) * 0.5
				check(mid > 0.05 and mid < d.BLADE_TALL, "driving forward heaps soil up in front (%.2f m)" % mid)
				check(ends > mid * 0.6, "along the whole blade (%.2f m near its ends)" % ends)
				check(loudest > 0.1, "and it can be heard (%.2f)" % loudest)
				next()
		1:  # turn on the spot
			if sf == 1:
				put(-15.0, -0.05)
				hold("turn_left")
			if sf == FRAMES:
				check(loudest > 0.1, "turning on the spot can be heard too (%.2f)" % loudest)
				next()
		2:  # stand still under a heap
			if sf == 1:
				put(0.0, 0.0)
				t.deposit(d._blade.global_position, 0.6, 0.3, Soil.pure(Soil.SAND))
				t.settle_fully()
			if sf == 90:  # the tracks have settled into what fell round them
				t.settle_fully()
				before = t.read_all("height")
				loudest = 0.0
			if sf == 150:
				check(loudest == 0.0 and t.read_all("height") == before, "standing still under a heap moves nothing")
				next()
	if case < 3:
		return false
	if failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if failures > 0 else 0)
	return true


func next() -> void:
	check(absf(t.soil_volume() - v0 - (0.3 / (1.0 + Soil.SWELL[Soil.SAND]) if case == 2 else 0.0)) < 1e-3,
			"no soil lost or gained")
	case += 1
	sf = 0
