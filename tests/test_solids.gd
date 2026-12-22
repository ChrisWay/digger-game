extends SceneTree
## Headless checks that things on site are solid: machines stop at the truck,
## the cabin and each other and can back away again, a machine stuck inside
## something can drive out, the arm stops at the side of the truck but reaches
## into its open body, the fence stops an arm, and the truck waits for a
## machine in its way.
## Run:  godot --headless --path . -s res://tests/test_solids.gd

var main: Node
var t
var d
var big
var truck
var cabin
var f := 0
var failures := 0
var scene := 0
var sf := 0
var r := {}


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func hold(actions: Array) -> void:
	for a in ["slew_left", "slew_right", "boom_up", "boom_down", "drive_forward", "drive_back", "turn_left"]:
		if a in actions:
			Input.action_press(a)
		else:
			Input.action_release(a)


func use(m) -> void:
	hold([])
	main._activate(m)


func pose(m, slew: float, boom: float, stick: float, bucket: float) -> void:
	m.slew = slew
	m.boom = boom
	m.stick = stick
	m.bucket = bucket
	m._apply_joints()
	m._reset_motion()


func next() -> void:
	scene += 1
	sf = 0


## Position relative to the truck's body: x across, y above its floor, z along.
func in_body(p: Vector3) -> Vector3:
	return truck.global_transform.affine_inverse() * p - truck._body_origin


func _physics_process(_dt: float) -> bool:
	f += 1
	if f == 2:
		t = main.get_node("Terrain")
		d = main.get_node("Machines/MiniDigger")
		big = main.get_node("Machines/BigExcavator")
		truck = main.get_node("DumpTruck")
		cabin = main.get_node("Scenery/Cabin")
	if f < 4:
		return false
	sf += 1
	match scene:
		0:
			var clear := true
			for m in main.machines:
				clear = clear and m._bump_depth() == 0.0
			check(clear, "every machine starts clear of everything")
			next()
		1, 2, 3:  # drive at it, then back off
			var target: Node3D = [truck, cabin, big][scene - 1]
			var what: String = ["truck", "cabin", "20 t excavator"][scene - 1]
			if sf == 1:
				use(d)
				var p := target.global_position + Vector3(0, 0, 8)
				d.teleport(Vector3(p.x, 0, p.z), 0.0)
				pose(d, 0.0, 60.0, -150.0, -100.0)
				r.worst = 0.0
				hold(["drive_forward"])
			r.worst = maxf(r.worst, d._bump_depth())
			if sf == 600:
				r.at = d.global_position
				check(d.global_position.z > target.global_position.z + 1.0 and d.global_position.z < target.global_position.z + 7.0,
						"driving at the %s stops %.1f m from its middle" % [what, d.global_position.z - target.global_position.z])
				check(r.worst < 0.04, "without going into it (%.0f mm)" % (r.worst * 1000.0))
				hold(["drive_back"])
			if sf == 720:
				check(d.global_position.z > r.at.z + 1.0, "and it can back away")
				next()
		4:  # stuck inside the truck
			if sf == 1:
				hold([])
				d.teleport(truck.global_position, 0.0)
				check(d._bump_depth() > 0.1, "a digger put inside the truck")
				hold(["drive_forward"])
			if sf == 480:
				check(d._bump_depth() <= SolidBox.TOUCH, "can drive out again")
				d.teleport(Vector3(-30, 0, -30), 0.0)
				next()
		5:  # swing low into the side of the truck
			if sf == 1:
				use(big)
				var side: Vector3 = truck.global_transform * (truck._body_origin + Vector3(8.0, 0, 0))
				big.teleport(Vector3(side.x, 0, side.z), 0.0)
				# Arm pointing away from the truck's side, bucket at body height.
				var to: Vector3 = truck.global_transform * truck._body_origin - big.global_position
				r.aim = rad_to_deg(atan2(-to.x, -to.z))
				pose(big, r.aim - 70.0, 20.0, -75.0, -110.0)
				hold(["slew_left"])
				r.worst = 0.0
			r.worst = maxf(r.worst, big._bump_depth())
			if sf == 240:
				check(big.slew > r.aim - 60.0 and big.slew < r.aim, "swinging low, the arm stops at the truck (%.0f° short)" % (r.aim - big.slew))
				check(r.worst < 0.04, "without going into it (%.0f mm)" % (r.worst * 1000.0))
				hold(["slew_right"])
			if sf == 300:
				check(big.slew < r.aim - 40.0, "and swings away again")
				hold([])
				next()
		6:  # lift over the side and lower into the body
			if sf == 1:
				pose(big, r.aim, 45.0, -80.0, -130.0)
				check(big._bump_depth() == 0.0, "a raised bucket clears the side")
				hold(["boom_down"])
			if sf == 200:
				var at := in_body(big._bucket.global_position)
				check(absf(at.x) < 1.2 and at.y < truck.body_size.y + 0.6, "and lowers into the body (%.1f m above the floor, %.1f m off centre)" % [at.y, at.x])
				check(big._bump_depth() <= SolidBox.TOUCH + 0.001, "without going through it")
				hold(["boom_up"])
			if sf == 320:
				hold([])
				next()
		7:  # park in the truck's way
			if sf == 1:
				big.teleport(Vector3(-20, 0, 20), 0.0)
				d.teleport(truck.global_position - truck.global_basis.z * 14.0, 0.0)
				truck.fill = truck.capacity
				truck.load_mix[Soil.CLAY] = truck.capacity
				truck.state = DumpTruck.State.LEAVING
				truck._timer = 0.0
				r.worst = 0.0
			r.worst = maxf(r.worst, d._bump_depth())
			if sf == 600:
				check(truck.blocked and truck.state == DumpTruck.State.LEAVING, "the truck waits for a digger in its way")
				check(r.worst <= SolidBox.TOUCH, "without touching it")
				d.teleport(Vector3(-30, 0, -30), 0.0)
			if sf == 1500:
				check(truck.loads_delivered == 1, "and leaves once it has moved")
				next()
		8:  # swing at the fence
			if sf == 1:
				use(big)
				big.teleport(Vector3(-57.5, 0, 0), 0.0)
				pose(big, 0.0, 20.0, -75.0, -110.0)
				hold(["slew_left"])
			if sf == 240:
				check(big.slew > 5.0 and big.slew < 90.0, "the fence stops the arm (at %.0f°)" % big.slew)
				hold([])
				if failures == 0:
					print("ALL TESTS PASSED")
				quit(1 if failures > 0 else 0)
				return true
	return false
