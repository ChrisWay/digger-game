extends SceneTree
## Headless check that the roller compacts loose fill: one static pass, then a
## vibrating pass over the same strip, without creating or losing soil.
## Run:  godot --headless --path . -s res://tests/test_roller.gd

var main: Node
var r
var t
var f := 0
var failures := 0
var phase := 0
var pf := 0
var start_pos := Vector3.ZERO
var start_yaw := 0.0
var probe := Vector3.ZERO
var v0 := 0.0
var h0 := 0.0
var loose0 := 0.0
var c_static := 0.0
var c_vib := 0.0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func _pass(vibrating: bool) -> bool:
	pf += 1
	if pf == 1:
		r.teleport(start_pos, start_yaw)
		r.speed = 0.0
		r.vibrating = vibrating
		r.controls_enabled = true
		Input.action_press("drive_forward")
	elif pf == 200:
		Input.action_release("drive_forward")
		r.controls_enabled = false
		pf = 0
		return true
	return false


func _physics_process(_dt: float) -> bool:
	f += 1
	if f == 2:
		r = main.get_node("Machines/Roller")
		t = main.get_node("Terrain")
		for m in main.machines:
			m.controls_enabled = false
		start_pos = r.global_position
		start_yaw = r._yaw
		var fwd: Vector3 = -r.global_basis.z
		fwd.y = 0.0
		fwd = fwd.normalized()
		for s in 14:
			t.deposit(r.global_position + fwd * (2.5 + s * 0.4), 1.2, 0.15, Soil.pure(Soil.TOPSOIL))
		t.settle_fully()
		probe = r.global_position + fwd * 5.0
		v0 = t.soil_volume()
		loose0 = t._ground.Value("loose", t._idx(roundi(t._world_to_grid(probe).x), roundi(t._world_to_grid(probe).y)))
		h0 = t.get_height_at(probe)
		print("roller compaction")
		check(t.compaction_at(probe) < 0.01, "fresh fill is uncompacted")
	if f < 3:
		return false
	if phase == 0 and _pass(false):
		c_static = t.compaction_at(probe)
		phase = 1
	elif phase == 1 and _pass(true):
		c_vib = t.compaction_at(probe)
		phase = 2
	elif phase == 2:
		t.settle_fully()
		check(c_static > 0.1, "a static pass compacted the fill to %.2f" % c_static)
		check(c_vib - c_static > c_static, "a vibrating pass added more (%.2f)" % c_vib)
		check(h0 - t.get_height_at(probe) < 0.12, "the drum didn't bulldoze the fill (%.0f mm lower)" % ((h0 - t.get_height_at(probe)) * 1000.0))
		check(h0 - t.get_height_at(probe) > loose0 * 0.1,
				"but packed it %.0f mm lower (%.0f%% of the layer)" % [(h0 - t.get_height_at(probe)) * 1000.0,
				100.0 * (h0 - t.get_height_at(probe)) / loose0])
		check(absf(t.soil_volume() - v0) < 1e-4, "no soil lost or gained (%.6f m3)" % (t.soil_volume() - v0))
		var lo: float = t.get_height_at(probe) - t.get_firm_height_at(probe)
		check(lo < 0.05, "rolled fill carries the machine (sinks %.0f mm)" % (lo * 1000.0))
		if failures == 0:
			print("ALL TESTS PASSED")
		quit(1 if failures > 0 else 0)
		return true
	return false
