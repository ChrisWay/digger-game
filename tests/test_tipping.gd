extends SceneTree
## Headless checks of machine stability: a loaded arm over the downhill side
## of a slope tips the mini digger over, the same arm over the uphill side
## doesn't, pulling the load in mid-tip lets the machine rock back, a track
## hanging over a pit is fine until the arm swings out over it, and the
## 20 t excavator holds a full bucket at full reach on flat ground.
## Run:  godot --headless --path . -s res://tests/test_tipping.gd

var main: Node
var t
var d
var big
var f := 0
var failures := 0
var scene := 0
var sf := 0
var max_tip := 0.0
var pulled_in := false


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


## Native ground sloping down towards -X at [param deg] around [param c].
func sculpt(c: Vector3, half: float, deg: float) -> void:
	var g0: Vector2 = t._world_to_grid(c - Vector3(half, 0, half))
	var g1: Vector2 = t._world_to_grid(c + Vector3(half, 0, half))
	var k := tan(deg_to_rad(deg))
	for z in range(int(g0.y), int(g1.y) + 1):
		for x in range(int(g0.x), int(g1.x) + 1):
			var i: int = t._idx(x, z)
			var wx: float = (x - (g0.x + g1.x) * 0.5) * t.cell_size
			t._ground.SetValue("height", i, wx * k)
			t._ground.SetValue("orig", i, t._ground.Value("height", i))
			t._ground.SetValue("loose", i, 0.0)
			t._ground.SetValue("compaction", i, 0.0)
			for m in Soil.COUNT:
				t._ground.SetValue("loose_mat", i * 4 + m, 0.0)
	t._ground.Touch(Rect2i(int(g0.x) - 1, int(g0.y) - 1, int(g1.x - g0.x) + 3, int(g1.y - g0.y) + 3))
	t.settle_fully()


func load_bucket(m) -> void:
	m.bucket_soil.load_mix = Soil.empty()
	m.bucket_soil.load_mix[Soil.CLAY] = m.bucket_capacity
	m.bucket_soil.fill = m.bucket_capacity


## Arm stretched out level, bucket curled so the load stays in.
func reach_out(m, slew_deg: float) -> void:
	m.slew = slew_deg
	m.boom = 8.0
	m.stick = -40.0
	m.bucket = -150.0


func _physics_process(_dt: float) -> bool:
	f += 1
	if f == 2:
		t = main.get_node("Terrain")
		d = main.get_node("Machines/MiniDigger")
		big = main.get_node("Machines/BigExcavator")
		for m in main.machines:
			m.controls_enabled = false
	if f < 3:
		return false
	sf += 1
	match scene:
		0:  # flat ground, full bucket at full reach
			if sf == 1:
				print("20 t excavator on flat ground")
				sculpt(big.global_position, 7.0, 0.0)
				big.teleport(big.global_position, big._yaw)
				load_bucket(big)
				reach_out(big, 0.0)
			max_tip = maxf(max_tip, big.tip_angle)
			if sf == 120:
				check(max_tip == 0.0 and not big.tipped_over, "holds a full bucket at full reach")
				check(big.stability > 0.0, "centre of mass inside the tracks (stability %d%%)" % roundi(big.stability * 100))
				var steady := true
				for m in main.machines:
					steady = steady and m.tip_angle == 0.0 and not m.tipped_over
				check(steady, "every machine parked on the natural site is steady")
				big.empty_buckets()
				_next()
		1:  # 26 deg side slope, load over the downhill side
			if sf == 1:
				print("mini digger on a 40° side slope (steeper than it can climb)")
				sculpt(d.global_position, 5.0, 40.0)
				d.teleport(Vector3(0, 0, 0), 0.0)
				load_bucket(d)
				reach_out(d, 90.0)   # arm points to -X, downhill
			if d.tipped_over or sf == 900:
				check(d.tipped_over, "loaded arm over the downhill side tips it over (after %.1f s)" % (sf / 60.0))
				check(d.stability_text().begins_with("TIPPED"), "HUD says so")
				_next()
		2:  # recover, swing the load uphill
			if sf == 1:
				d.recover()
				check(not d.tipped_over and d.tip_angle == 0.0, "Backspace rights it")
				load_bucket(d)
				reach_out(d, -90.0)
				max_tip = 0.0
			max_tip = maxf(max_tip, d.tip_angle)
			if sf == 240:
				check(max_tip == 0.0 and not d.tipped_over, "load over the uphill side is stable (stability %d%%)" % roundi(d.stability * 100))
				_next()
		3:  # start tipping, then pull the load in
			if sf == 1:
				load_bucket(d)
				reach_out(d, 90.0)
				pulled_in = false
				max_tip = 0.0
			if not pulled_in and d.tip_angle > deg_to_rad(4.0):
				pulled_in = true
				max_tip = d.tip_angle
				d.slew = -90.0
			if sf == 400:
				check(pulled_in, "started to tip (%.1f°)" % rad_to_deg(max_tip))
				check(not d.tipped_over and d.tip_angle == 0.0, "swinging the load uphill lets it rock back down")
				_next()
		4, 5:  # a deep pit beside the machine, then under one track
			if sf == 1:
				var under: bool = scene == 5
				print("mini digger with a track over a pit" if under else "mini digger beside a pit")
				sculpt(d.global_position, 5.0, 0.0)
				d.empty_buckets()
				reach_out(d, 0.0)
				d.boom = 40.0
				d.teleport(Vector3(0, 0, 0), 0.0)
				# A 1.5 m deep pit whose edge is 0.4 m inside / 0.5 m outside
				# the left track.
				var g: Vector2 = t._world_to_grid(Vector3.ZERO)
				var edge := roundi((-0.375 if under else -1.125) / t.cell_size)
				var long := roundi(1.25 / t.cell_size)
				for z in range(-long, long + 1):
					for x in range(-long * 2, edge):
						var i: int = t._idx(int(g.x) + x, int(g.y) + z)
						t._ground.SetValue("height", i, -1.5)
						t._ground.SetValue("orig", i, -1.5)
				t._ground.Touch(Rect2i(0, 0, t.verts_per_side, t.verts_per_side))
			if scene == 5 and sf == 120:
				check(not d.tipped_over, "balances on one track with the arm forward (stability %d%%)" % roundi(d.stability * 100))
				reach_out(d, 90.0)  # swing the arm out over the pit
			if d.tipped_over or sf == 600:
				if scene == 4:
					check(not d.tipped_over and d.tip_angle == 0.0, "stays put with the tracks on firm ground")
					_next()
				else:
					check(d.tipped_over, "topples in when the arm swings out over the pit (after %.1f s)" % ((sf - 120) / 60.0))
					_finish()
					return true
	return false


func _next() -> void:
	scene += 1
	sf = 0


func _finish() -> void:
	if failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if failures > 0 else 0)
