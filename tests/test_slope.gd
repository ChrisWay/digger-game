extends SceneTree
## Headless check that a machine driven at a bank too steep for it stops there
## smoothly, instead of jolting onto the slope in one step.
## Run:  godot --headless --fixed-fps 60 --path . -s res://tests/test_slope.gd

var main: Node
var t
var m
var f := 0
var failures := 0
var pitch := 0.0
var steepest := 0.0
var jolt := 0.0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func _physics_process(_dt: float) -> bool:
	f += 1
	if f < 5:
		return false
	if f == 5:
		print("driving at a steep bank")
		t = main.get_node("Terrain")
		m = main.get_node("Machines/Roller")
		# Flat ground, then a 45 degree bank from z = -2 on.
		for z in t.verts_per_side:
			var up := clampf(-2.0 - (z - t.cells * 0.5) * t.cell_size, 0.0, 5.0)
			for x in range(roundi(25.0 / t.cell_size), roundi(45.0 / t.cell_size)):
				t._ground.SetValue("height", t._idx(x, z), up)
		m.teleport(Vector3(-30, 0, 3), 0.0)
		main._activate(m)
		Input.action_press("drive_forward")
		pitch = m._pitch
		return false
	jolt = maxf(jolt, absf(m._pitch - pitch))
	pitch = m._pitch
	steepest = maxf(steepest, pitch)
	if f < 400:
		return false
	Input.action_release("drive_forward")
	check(rad_to_deg(steepest) > 15.0, "it starts up the bank (%.0f degrees)" % rad_to_deg(steepest))
	check(m.global_position.z > -6.0, "but can't climb it (stopped at %.1f m)" % m.global_position.z)
	check(rad_to_deg(jolt) < 2.0, "without a jolt (%.2f degrees in one step at most)" % rad_to_deg(jolt))
	if failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if failures > 0 else 0)
	return true
