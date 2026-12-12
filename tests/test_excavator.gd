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
]
var k := 0
var kf := 0
var start := []


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func total() -> float:
	return t.total_volume() + d.fill + p.in_flight_volume()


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
	if k >= keys.size():
		print("excavator dig cycle")
		check(max_fill > d.bucket_capacity * 0.5, "bucket filled to %.0f litres" % (max_fill * 1000.0))
		check(d.fill < 1e-4, "bucket emptied (%.1f litres left)" % (d.fill * 1000.0))
		check(p._count == 0, "all clumps landed")
		check(max_drift < 1e-4, "volume drift stayed under 0.1 litre (max %.6f m3)" % max_drift)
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
	max_drift = maxf(max_drift, absf(total() - v0))
	if kf >= key[0]:
		start = [d.boom, d.stick, d.bucket, d.slew]
		k += 1
		kf = 0
	return false
