extends SceneTree
## Headless check of a full dig cycle on the mini digger: scoop, lift, slew,
## dump. Verifies the bucket fills, empties, and that no soil is created or
## lost along the way (terrain + bucket + clumps in flight stays constant).
## Run:  godot --headless --path . -s res://tests/test_excavator.gd

var main: Node
var d
var t
var p
var v0 := 0.0
var f := 0
var failures := 0
var max_fill := 0.0
var max_drift := 0.0
# keyframes: [physics frames, boom, stick, bucket, slew]
var keys := [
	[40, 25.0, -70.0, -10.0, 0.0],
	[60, -12.0, -70.0, -10.0, 0.0],
	[100, -12.0, -125.0, -110.0, 0.0],
	[60, 40.0, -125.0, -110.0, 0.0],
	[80, 40.0, -125.0, -110.0, 100.0],
	[80, 30.0, -70.0, 35.0, 100.0],
	[150, 30.0, -70.0, 35.0, 100.0],
]  # then: drive through loose sand
var k := 0
var kf := 0
var start := []
var drive_f := 0
var v_drive := 0.0
var rut_drop := 0.0
var sand_h0 := 0.0
var probe := Vector3.ZERO


## Spread a sand layer ahead of the machine and drive through it.
func _drive_phase() -> void:
	drive_f += 1
	if drive_f == 1:
		d.slew = 0.0
		d.boom = 40.0
		var fwd: Vector3 = -d.global_basis.z
		fwd.y = 0.0
		fwd = fwd.normalized()
		for s in 12:
			t.deposit(d.global_position + fwd * (2.0 + s * 0.4), 0.9, 0.2, Soil.pure(Soil.SAND))
		t.settle_fully()
		# A point that the left track will roll over.
		probe = d.global_position + fwd * 3.5 + d.global_basis.x * (-d.track_gauge * 0.5)
		sand_h0 = t.get_height_at(probe)
		v_drive = total()
		d.controls_enabled = true
		Input.action_press("drive_forward")
	elif drive_f == 240:
		Input.action_release("drive_forward")
		d.controls_enabled = false
		t.settle_fully()
		rut_drop = sand_h0 - t.get_height_at(probe)
		k += 1


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


## All the soil there is, as the room it took up in the ground.
func total() -> float:
	return t.soil_volume() + Soil.in_ground(d.bucket_soil.load_mix) + Soil.in_ground(p.in_flight())


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func _physics_process(_dt: float) -> bool:
	f += 1
	if f == 2:
		d = main.get_node("Machines/MiniDigger")
		t = main.get_node("Terrain")
		p = main.get_node("SoilParticles")
		d.controls_enabled = false
		v0 = total()
		start = [d.boom, d.stick, d.bucket, d.slew]
	if f < 3:
		return false
	if k == keys.size():
		_drive_phase()
		return false
	if k > keys.size():
		print("excavator dig cycle")
		check(max_fill > d.bucket_capacity * 0.5, "bucket filled to %.0f litres" % (max_fill * 1000.0))
		check(d.fill < 1e-4, "bucket emptied (%.1f litres left)" % (d.fill * 1000.0))
		check(p._count == 0, "all clumps landed")
		check(max_drift < 1e-4, "volume drift stayed under 0.1 litre (max %.6f m3)" % max_drift)
		print("tracks over loose sand")
		check(rut_drop > 0.02, "tracks pressed a rut %.0f mm deep into the sand" % (rut_drop * 1000.0))
		check(absf(total() - v_drive) < 1e-4, "volume conserved while driving (%.6f m3)" % (total() - v_drive))
		if failures == 0:
			print("ALL TESTS PASSED")
		quit(1 if failures > 0 else 0)
		return false
	var key = keys[k]
	kf += 1
	var a: float = float(kf) / float(key[0])
	d.boom = lerpf(start[0], key[1], a)
	d.stick = lerpf(start[1], key[2], a)
	d.bucket = lerpf(start[2], key[3], a)
	d.slew = lerpf(start[3], key[4], a)
	max_fill = maxf(max_fill, d.fill)
	if kf % 3 == 0:  # adding up a million columns is slow
		max_drift = maxf(max_drift, absf(total() - v0))
	if kf >= key[0]:
		start = [d.boom, d.stick, d.bucket, d.slew]
		k += 1
		kf = 0
	return false
