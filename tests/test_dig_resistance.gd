extends SceneTree
## Headless check that the ground resists a buried bucket: swinging it
## sideways through undisturbed ground stalls, the same swing in the air is
## free, curling (teeth / mouth first) still digs, loose spoil gives way more
## easily than native ground, and a full bucket resists scooping more.
## Run:  godot --headless --path . -s res://tests/test_dig_resistance.gd

var main: Node
var d
var t
var f := 0
var failures := 0
var phase := 0
var pf := 0
var before := 0.0
var results := {}
var pile_at := Vector3.ZERO

const BURY := [-4.0, -75.0, -20.0]  # boom, stick, bucket: edge well below ground
const FRAMES := 60


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func _pose(boom: float, stick: float, bucket: float, slew: float) -> void:
	d.boom = boom
	d.stick = stick
	d.bucket = bucket
	d.slew = slew
	d._apply_joints()
	d.bucket_soil._has_prev = false


func _depth() -> float:
	var e: Vector3 = d.get_edge_position()
	return t.get_height_at(e) - e.y


## Holds [param action] for FRAMES frames and stores how far [param prop] moved.
func _hold(action: String, prop: String, key: String) -> bool:
	pf += 1
	if pf == 1:
		before = d.get(prop)
		d.controls_enabled = true
		Input.action_press(action)
		return false
	if pf <= FRAMES:
		return false
	Input.action_release(action)
	d.controls_enabled = false
	results[key] = absf(d.get(prop) - before)
	results[key + "_depth"] = _depth()
	pf = 0
	phase += 1
	return true


## Drives with [param action] held for FRAMES frames; stores the distance.
func _hold_drive(action: String, key: String) -> void:
	pf += 1
	if pf == 1:
		results[key + "_from"] = d.global_position
		d.controls_enabled = true
		Input.action_press(action)
		return
	if pf <= FRAMES:
		return
	Input.action_release(action)
	d.controls_enabled = false
	results[key] = d.global_position.distance_to(results[key + "_from"])
	pf = 0
	phase += 1


func _physics_process(_dt: float) -> bool:
	f += 1
	if f == 2:
		d = main.get_node("Machines/MiniDigger")
		t = main.get_node("Terrain")
		d.controls_enabled = false
	if f < 4:
		return false
	match phase:
		0:
			_pose(BURY[0], BURY[1], BURY[2], 0.0)
			results["start_depth"] = _depth()
			phase += 1
		1:
			if pf == 0:
				results["lift_free"] = d._joint_freedom(d.bucket_soil, d._bucket, d._boom.global_position,
						d._boom.global_basis.x, 1.0)
			_hold("slew_left", "slew", "slew_native")
		2:
			_pose(40.0, -75.0, -20.0, 0.0)
			phase += 1
		3:
			_hold("slew_left", "slew", "slew_air")
		4:
			_pose(BURY[0], BURY[1], BURY[2], 0.0)
			d.bucket_soil.empty()
			phase += 1
		5:
			_hold("bucket_curl", "bucket", "curl_native")
		6:
			# Same pose and motion (curling, mouth first), empty vs full.
			_pose(BURY[0], BURY[1], BURY[2], -60.0)
			var bs = d.bucket_soil
			var b = d._bucket
			bs.empty()
			results["free_empty"] = d._joint_freedom(bs, b, b.global_position, b.global_basis.x, -1.0)
			bs.load_mix = Soil.empty()
			bs.load_mix[Soil.CLAY] = d.bucket_capacity
			bs.fill = d.bucket_capacity
			results["free_full"] = d._joint_freedom(bs, b, b.global_position, b.global_basis.x, -1.0)
			phase += 2
		8:
			d.bucket_soil.empty()
			# Bury the bucket in a heap of loose spoil instead.
			_pose(30.0, -75.0, -20.0, 0.0)
			pile_at = d.get_edge_position()
			for k in 8:
				t.deposit(pile_at, 1.4, 0.4)
			t.settle_fully()
			var top: float = t.get_height_at(pile_at)
			_pose(30.0, -75.0, -20.0, 0.0)
			results["loose_depth"] = top - d.get_edge_position().y
			results["loose_free"] = d._joint_freedom(d.bucket_soil, d._bucket, d._house.global_position,
					d._house.global_basis.y, 1.0)
			phase += 1
		9:
			_hold("slew_left", "slew", "slew_loose")
		10:
			# Dozer blade: arm up out of the way, reverse over untouched
			# ground with the blade raised, then fully down.
			_pose(40.0, -75.0, -20.0, 0.0)
			d.blade_height = 0.3
			phase += 1
		11:
			_hold_drive("drive_back", "blade_up_dist")
		12:
			d.blade_height = -0.25
			phase += 1
		13:
			_hold_drive("drive_back", "blade_down_dist")
		14:
			print("dig resistance")
			print("  (bucket edge buried %.2f m)" % results.start_depth)
			check(results.start_depth > 0.15, "bucket starts buried in native ground")
			check(results.slew_air > 40.0, "slew in the air moves freely (%.1f deg/s)" % results.slew_air)
			check(results.slew_native < results.slew_air * 0.1,
					"slewing a buried bucket through native ground stalls (%.1f deg/s)" % results.slew_native)
			check(results.curl_native > results.slew_native * 4.0,
					"curling teeth-first still digs (%.1f deg/s)" % results.curl_native)
			check(results.free_full < results.free_empty * 0.8,
					"a full bucket resists scooping (speed x%.2f vs x%.2f empty)" % [results.free_full, results.free_empty])
			check(results.lift_free > 0.1,
					"a buried bucket can still be lifted out (speed x%.2f)" % results.lift_free)
			check(results.loose_free > 0.2 and results.loose_free < 0.8,
					"slewing through loose spoil is slowed, not stalled (speed x%.2f)" % results.loose_free)
			check(results.loose_depth > 0.15, "bucket buried %.2f m in loose spoil" % results.loose_depth)
			check(results.slew_loose > results.slew_native * 3.0,
					"loose spoil gives way more easily (%.1f vs %.1f deg/s)" % [results.slew_loose, results.slew_native])
			check(results.blade_up_dist > 0.3, "drives freely with the blade up (%.2f m)" % results.blade_up_dist)
			# Against full speed: the free drive includes getting up to speed.
			var full: float = d.drive_speed * FRAMES / 60.0
			check(results.blade_down_dist < full * 0.2,
					"blade fully down in native ground holds the machine back (%.2f m vs %.2f m at full speed)"
					% [results.blade_down_dist, full])
			if failures == 0:
				print("ALL TESTS PASSED")
			quit(1 if failures > 0 else 0)
	return false
