extends SceneTree
## Headless checks that machines have weight: the swing ramps up and coasts to
## a stop (slower with a full bucket at full reach), pushing the bucket down
## on firm ground lifts the machine and letting up sets it down again, loose
## spoil gives way instead, digging moves the soil and not the machine, pulling
## on a planted bucket with the front reared up drags the machine along, the
## body rocks a little and settles, and no soil is lost.
## Run:  godot --headless --path . -s res://tests/test_weight.gd

var main: Node
var t
var p
var d
var big
var hoe
var f := 0
var failures := 0
var scene := 0
var sf := 0
var r := {}
var edge_y := 0.0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func hold(actions: Array) -> void:
	for a in ["slew_left", "boom_up", "boom_down", "stick_in", "bucket_curl", "drive_forward"]:
		if a in actions:
			Input.action_press(a)
		else:
			Input.action_release(a)


func use(m) -> void:
	hold([])
	main._activate(m)


func pose(m, boom: float, stick: float, bucket: float) -> void:
	m.slew = 0.0
	m.boom = boom
	m.stick = stick
	m.bucket = bucket
	m._apply_joints()
	m._reset_motion()


func edge(m) -> Vector3:
	return m._tool_node.global_transform * m._tool.edge_local


## Where it stands on the ground, whether or not it is reared up.
func standing(m) -> Vector2:
	return Vector2(m._ground_xform.origin.x, m._ground_xform.origin.z)


## All the soil there is, as the room it took up in the ground.
func total() -> float:
	var sum: float = t.soil_volume() + Soil.in_ground(p.in_flight())
	for b in [d.bucket_soil, big.bucket_soil, hoe.hoe_soil, hoe.loader_soil]:
		sum += Soil.in_ground(b.load_mix)
	return sum


func next() -> void:
	scene += 1
	sf = 0


## How far the back of the bucket is below the surface.
func buried(m) -> float:
	var worst := -INF
	for q in m._tool._shell:
		var w: Vector3 = m._tool_node.global_transform * q
		worst = maxf(worst, t.get_height_at(w) - w.y)
	return worst


## Swings for a second and lets go; stores the times and the coasting angle.
func swing(key: String) -> void:
	if sf == 5:
		hold(["slew_left"])
		r[key + "_up"] = 0
	if sf > 5 and r[key + "_up"] == 0 and big._j_slew.rate > big.slew_speed_deg * 0.98:
		r[key + "_up"] = sf - 5
	if sf == 125:
		hold([])
		r[key + "_from"] = big.slew
	if sf > 125 and sf < 140:
		r[key + "_rock"] = maxf(r.get(key + "_rock", 0.0), big._rock.length())
	if sf == 230:
		r[key + "_coast"] = big.slew - r[key + "_from"]
		r[key + "_still"] = big._rock.length()
		next()


func _physics_process(_dt: float) -> bool:
	f += 1
	if f == 2:
		t = main.get_node("Terrain")
		p = main.get_node("SoilParticles")
		d = main.get_node("Machines/MiniDigger")
		big = main.get_node("Machines/BigExcavator")
		hoe = main.get_node("Machines/BackhoeLoader")
	if f < 4:
		return false
	sf += 1
	match scene:
		0:
			if sf == 1:
				use(big)
				pose(big, 30.0, -150.0, -150.0)
			swing("tucked")
		1:
			if sf == 1:
				pose(big, 5.0, -40.0, -150.0)
				big.bucket_soil.load_mix[Soil.CLAY] = 1.0
				big.bucket_soil.fill = 1.0
			swing("loaded")
			if sf == 0:
				print("20 t excavator swing")
				check(r.tucked_up > 15, "takes %.2f s to reach full speed" % (r.tucked_up / 60.0))
				check(r.tucked_coast > 3.0, "coasts %.0f° after letting go" % r.tucked_coast)
				check(r.loaded_up > r.tucked_up * 1.5 and r.loaded_coast > r.tucked_coast * 1.5,
						"loaded at full reach is slower to start (%.2f s) and stop (%.0f°)" % [r.loaded_up / 60.0, r.loaded_coast])
				check(r.tucked_rock > deg_to_rad(0.02) and r.tucked_rock < deg_to_rad(1.6),
						"stopping rocks the body (%.2f°)" % rad_to_deg(r.tucked_rock))
				check(r.tucked_still < deg_to_rad(0.05), "which settles again")
				big.empty_buckets()
				r.v0 = total()
		2, 3, 4:  # push down on native ground, then let up
			var m = [d, big, hoe][scene - 2]
			if sf == 1:
				use(m)
				hoe.rear_mode = m == hoe
				if m == big:
					big.teleport(big.global_position, deg_to_rad(-135.0))  # not at the truck
				pose(m, 45.0 if m == hoe else 25.0, -80.0, 0.0)
				hold(["boom_down"])
			if sf == 230:
				r.lift = m.tip_angle
				edge_y = edge(m).y
				hold([])
			if sf == 290:
				print(m.display_name)
				check(r.lift > deg_to_rad(2.0), "pushing the bucket down lifts it %.1f°" % rad_to_deg(r.lift))
				check(absf(m.tip_angle - r.lift) < deg_to_rad(0.5) and absf(edge(m).y - edge_y) < 0.03,
						"it rests steadily on the bucket")
				check(m.stability_text() == "", "without a tipping warning")
				hold(["boom_up"])
			if sf == 520:
				check(m.tip_angle == 0.0 and not m.propped and not m.tipped_over, "raising the boom sets it down again")
				if m == hoe:
					check(absf(total() - r.v0) < 1e-3, "no soil lost or gained (%.6f m3)" % (total() - r.v0))
				next()
		5:  # teeth first into loose spoil
			if sf == 1:
				use(d)
				d.teleport(Vector3(-20, 0, -20), 0.0)
				d.empty_buckets()
				pose(d, 25.0, -75.0, -20.0)
				var at: Vector3 = d.get_edge_position()
				for k in 8:
					t.deposit(at, 1.4, 0.4)
				t.settle_fully()
				r.sink = 0.0
				hold(["boom_down"])
			if d.tip_angle == 0.0:
				r.sink = maxf(r.sink, t.get_height_at(edge(d)) - edge(d).y)
			if sf == 60:
				print("mini digger")
				check(r.sink > 0.15,
						"teeth sink %.2f m into loose spoil before anything lifts" % r.sink)
				next()
		6:  # plant the bucket in firm ground and pull
			if sf == 1:
				d.teleport(Vector3(-20, 0, 20), 0.0)
				d.empty_buckets()
				pose(d, 10.0, -75.0, 0.0)
				hold(["boom_down"])
			if sf == 200:
				check(d.tip_angle > deg_to_rad(5.0), "holding the boom down rears it up %.0f°" % rad_to_deg(d.tip_angle))
				r.at = d.global_position
				hold(["boom_down", "stick_in"])
			if sf == 380:
				r.pulled = -(d.global_position - r.at).z
				check(r.pulled > 0.2, "pulling on the planted bucket drags it forward %.2f m" % r.pulled)
				hold([])
				d.empty_buckets()
				d.teleport(Vector3(-25, 0, 20), 0.0)
				pose(d, 40.0, -75.0, 0.0)
				r.at = d.global_position
			if sf == 390:
				hold(["stick_in"])
			if sf == 450:
				check(d.global_position.distance_to(r.at) < 0.02, "the same pull in the air doesn't")
				next()
		7, 8, 9, 10:  # push down with the bucket lying on its back
			var m = big if scene % 2 == 1 else d
			var heap := scene >= 9
			if sf == 1:
				use(m)
				m.empty_buckets()
				m.teleport(Vector3(-40.0 + scene * 5.0, 0, -40), 0.0)
				pose(m, 45.0, -75.0, -110.0)
				if heap:
					t.deposit(m._bucket.global_position, 1.5 if m == big else 0.6, 5.0 if m == big else 0.4)
					t.settle_fully()
				hold(["boom_down"])
			if sf == 200:
				check(buried(m) < 0.06 and m.tip_angle > deg_to_rad(2.0),
						"%s: the back of the bucket rests on %s (%.0f mm in) and lifts it %.1f°" % [m.display_name,
						"a loose heap" if heap else "firm ground", buried(m) * 1000.0, rad_to_deg(m.tip_angle)])
				hold([])
				next()
		11, 12, 13, 14, 15, 16:  # an ordinary pull: teeth in, then stick in
			var m = [d, big, hoe][(scene - 11) % 3]
			var curl := scene >= 14
			if sf == 1:
				use(m)
				hoe.rear_mode = m == hoe
				m.empty_buckets()
				m.teleport(Vector3(-40.0 + (scene - 11) * 14.0, 0, 40), 0.0)
				pose(m, 32.0, -65.0, -50.0)
				hold(["boom_down"])
				r.bite = 0.0
			if r.bite == 0.0:
				var e := edge(m)
				if e.y < t.get_firm_height_at(m.global_position) - m._tool.edge_local.length() * 0.9 or sf > 300:
					r.bite = 1.0
					r.start = sf
					r.at = standing(m)
					r.edge = e
					hold(["stick_in", "bucket_curl"] if curl else ["stick_in"])
			elif sf == r.start + 150:
				var slid: float = (standing(m) - r.at).length()
				var size: float = m._tool.edge_local.length()
				var how := "curling and pulling" if curl else "pulling the stick in"
				check(slid < size * 0.25, "%s: %s digs without dragging it along (%.2f m)" % [m.display_name, how, slid])
				check((edge(m) - r.edge).length() > size * 0.8, "and the bucket comes through the soil (%.2f m)" %
						(edge(m) - r.edge).length())
				hold([])
				next()
		17:
				if failures == 0:
					print("ALL TESTS PASSED")
				quit(1 if failures > 0 else 0)
				return true
	return false
