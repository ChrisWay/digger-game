extends SceneTree
## Headless checks of the backhoe loader's stabilisers: their feet press loose soil
## down where they land and nowhere else, leave firm ground alone, and other machines
## can't drive through them.
## Run:  godot --headless --fixed-fps 60 --path . -s res://tests/test_stabilisers.gd

var main: Node
var t
var hoe
var mini
var f := 0
var sf := 0
var scene := 0
var failures := 0
var before := PackedFloat32Array()
var v0 := 0.0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func foot(k: int) -> Vector3:
	return hoe._stabilisers[k].global_transform * Vector3(0.0, -hoe.FOOT_DROP, 0.0)


func next() -> void:
	scene += 1
	sf = 0


func _physics_process(_dt: float) -> bool:
	f += 1
	if f < 4:
		return false
	if f == 4:
		print("stabilisers")
		t = main.get_node("Terrain")
		hoe = main.get_node("Machines/BackhoeLoader")
		mini = main.get_node("Machines/MiniDigger")
		main._activate(hoe)
	sf += 1
	match scene:
		0:  # on untouched ground
			if sf == 1:
				hoe.teleport(Vector3(-30, 0, 0), 0.0)
			if sf == 60:
				before = t.read_all("height")
				hoe.rear_mode = true
			if sf == 120:
				check(hoe.braced(), "down after a second")
				check(t.read_all("height") == before, "firm ground stays as it is")
				check(absf(foot(0).y - t.get_height_at(foot(0))) < 0.03, "with the feet on it")
				hoe.rear_mode = false
				next()
		1:  # on spoil
			if sf == 1:
				hoe.teleport(Vector3(-30, 0, 15), 0.0)
				for k in 2:
					t.deposit(foot(k), 0.8, 0.25, Soil.pure(Soil.TOPSOIL))
				t.settle_fully()
			if sf == 60:
				t.settle_fully()
				before = t.read_all("height")
				v0 = t.soil_volume()
				hoe.rear_mode = true
			if sf == 150:
				for k in 2:
					var i: int = t._idx(roundi(t._world_to_grid(foot(k)).x), roundi(t._world_to_grid(foot(k)).y))
					check(before[i] - t._ground.Value("height", i) > 0.03, "foot %d sinks %.0f mm into loose soil"
							% [k + 1, (before[i] - t._ground.Value("height", i)) * 1000.0])
					check(absf(foot(k).y - t.get_height_at(foot(k))) < 0.03, "and rests on it")
				check(absf(t.soil_volume() - v0) < 1e-3, "no soil lost or gained")
				before = t.read_all("height")
			if sf == 240:
				check(t.read_all("height") == before, "and then it stays put")
				next()
		2:  # a mini digger drives at a foot from the side
			if sf == 1:
				hoe.teleport(Vector3(-30, 0, 0), 0.0)
				hoe._stab_extend = 1.0
				hoe._apply_joints()
				main._activate(mini)
				mini.boom = 60.0
				mini.stick = -150.0
				mini.bucket = -100.0
				mini.slew = 180.0
				mini.blade_height = 0.1
				# Heading for the foot, low enough to miss everything above it.
				var at := foot(1)
				mini.teleport(Vector3(at.x + 4.0, 0, at.z), PI * 0.5)
				mini._apply_joints()
				mini._reset_motion()
				Input.action_press("drive_forward")
			if sf == 420:
				Input.action_release("drive_forward")
				var gap: float = mini._blade.global_position.x - foot(1).x
				check(mini.bumped or gap > 0.2, "a mini digger stops at a foot (blade %.2f m from its middle)" % gap)
				check(gap < 0.6, "having reached it")
				next()
	if scene < 3:
		return false
	if failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if failures > 0 else 0)
	return true
