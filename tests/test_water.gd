extends SceneTree
## Headless checks for the water: none appears or disappears by itself, it
## finds its level, runs through a trench, is pushed up by soil, soaks into sand
## but not clay, collects in a pit when it rains, can be pumped out and saved,
## and machines don't drive in over their engines.
## Run:  godot --headless --path . -s res://tests/test_water.gd

var main: Node
var t
var w
var f := 0
var failures := 0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


## Digs a pit [param size] m square down to world height [param floor_y].
func pit(at: Vector3, size: float, floor_y: float) -> void:
	var n := int(size / 0.4)
	for z in n + 1:
		for x in n + 1:
			var p := at + Vector3(x - n * 0.5, 0.0, z - n * 0.5) * 0.4
			p.y = floor_y
			t.carve(p, 0.45, floor_y)
	t.settle_fully()


func balance() -> float:
	return w.added - w.soaked - w.pumped


## Highest and lowest the surface is within [param r] of [param at].
func levels(at: Vector3, r: float) -> Vector2:
	var out := Vector2(INF, -INF)
	for z in range(-int(r / 0.25), int(r / 0.25) + 1):
		for x in range(-int(r / 0.25), int(r / 0.25) + 1):
			var s: float = w.surface_at(at + Vector3(x, 0, z) * 0.25)
			if s > -INF:
				out = Vector2(minf(out.x, s), maxf(out.y, s))
	return out


func clean() -> void:
	t.restore_ground()
	w.clear()


func _physics_process(_dt: float) -> bool:
	f += 1
	if f < 4:
		return false
	t = main.get_node("Terrain")
	w = main.get_node("Water")
	for m in main.machines:
		m.set_physics_process(false)
	w.set_physics_process(false)
	t.set_physics_process(false)
	# Clear of the sand pockets, so nothing much soaks away.
	var spot := find_ground()
	var y: float = t.get_height_at(spot)

	print("a pond")
	pit(spot, 4.0, y - 1.0)
	w.pour(spot + Vector3(1.0, 0, 1.0), 5.0, 0.6)
	w.run(0.5)
	check(absf(w.volume() - balance()) < 0.001, "the water poured in is all there (%.4f, %.4f m3)" % [w.volume(), balance()])
	var early := levels(spot, 1.5)
	w.run(25.0)
	var l := levels(spot, 1.5)
	check(absf(w.volume() - balance()) < 0.003, "and still is once it has settled (%.4f, %.4f m3)" % [w.volume(), balance()])
	check(l.y - l.x < 0.01, "it finds its level (%.1f cm apart, %.1f at first)" % [(l.y - l.x) * 100.0, (early.y - early.x) * 100.0])
	check(not w.is_moving(), "and goes still (%d tiles awake)" % w._awake.size())

	print("soil tipped into it")
	var before: float = w.surface_at(spot + Vector3(-1.2, 0, -1.2))
	t.deposit(spot + Vector3(0.8, 0, 0.8), 0.5, 0.8, Soil.pure(Soil.GRAVEL))
	t.settle_fully()
	w.run(15.0)
	var after: float = w.surface_at(spot + Vector3(-1.2, 0, -1.2))
	check(after > before + 0.02, "raises it (%.1f cm)" % ((after - before) * 100.0))
	check(absf(w.volume() - balance()) < 0.005, "without losing any (%.4f, %.4f m3)" % [w.volume(), balance()])

	print("saving")
	var saved: Dictionary = w.save_state()
	w.load_state({})
	check(w.is_dry() and w.volume() == 0.0, "an empty save is a dry site")
	w.load_state(saved)
	check(absf(w.volume() - total(saved.depths) * 0.0625) < 0.001 and w.volume() > 4.0, "a save puts the water back")

	print("a trench")
	clean()
	pit(spot, 4.0, y - 1.0)
	w.pour(spot, 5.0, 1.0)
	w.run(5.0)
	var low := spot + Vector3(7.0, 0, 0)
	pit(low, 3.0, y - 2.0)
	var held: float = w.depth_at(low)
	for k in 13:
		var p := spot + Vector3(1.5 + k * 0.4, 0, 0)
		t.carve(p, 0.6, y - 1.5)
	t.settle_fully()
	w.run(25.0)
	check(held == 0.0 and w.depth_at(low) > 0.3, "lets it out into a lower pit (%.0f cm there)" % (w.depth_at(low) * 100.0))
	check(w.depth_at(spot) < 0.15, "and drains the pond (%.0f cm left)" % (w.depth_at(spot) * 100.0))
	check(absf(w.volume() - balance()) < 0.005, "without losing any (%.4f, %.4f m3)" % [w.volume(), balance()])

	print("soaking away")
	clean()
	pit(spot, 3.0, y - 1.0)
	var sand := spot + Vector3(12.0, 0, 0)
	var r := roundi(3.0 / t.cell_size)
	for z in range(-r, r + 1):
		for x in range(-r, r + 1):
			var g: Vector2 = t._world_to_grid(sand)
			t._ground.SetValue("sand_mask", t._idx(roundi(g.x) + x, roundi(g.y) + z), 1)
	var ys: float = t.get_height_at(sand)
	pit(sand, 3.0, ys - 1.0)
	w.pour(spot, 2.0, 0.5)
	w.pour(sand, 2.0, 0.5)
	w.run(10.0)
	var c0: float = w.depth_at(spot)
	var s0: float = w.depth_at(sand)
	w.run(60.0)
	check(c0 - w.depth_at(spot) < 0.02, "hardly at all into clay (%.1f cm a minute)" % ((c0 - w.depth_at(spot)) * 100.0))
	check(s0 - w.depth_at(sand) > 0.04, "quicker into sand (%.1f cm a minute)" % ((s0 - w.depth_at(sand)) * 100.0))

	print("rain")
	clean()
	pit(spot, 4.0, y - 1.0)
	w.raining = true
	w.run(60.0)
	var deep: float = w.depth_at(spot)
	check(deep > 0.2 and deep < 0.6, "a minute puts %.0f cm in a pit" % (deep * 100.0))
	check(absf(w.volume() - balance()) < 0.02, "and it all adds up (%.3f, %.3f m3)" % [w.volume(), balance()])
	check(w.depth_at(spot + Vector3(-9, 0, -9)) == 0.0, "but it soaks into the grass")
	w.run(240.0)
	check(w.depth_at(spot) < 1.4, "a full pit runs over instead of piling up (%.0f cm)" % (w.depth_at(spot) * 100.0))
	w.raining = false
	w.run(15.0)
	check(w.depth_at(spot) > 0.7, "it stays once the rain stops (%.0f cm)" % (w.depth_at(spot) * 100.0))

	print("wading")
	var d = main.machines[0]
	d.teleport(spot + Vector3(0, 0, 5.0), 0.0)
	var went := 0.0
	var stopped := false
	for k in 400:
		var z0: float = d.global_position.z
		d._try_move(d.global_position + Vector3(0, 0, -0.02), 0.0, 1.0)
		went += absf(d.global_position.z - z0)
		stopped = stopped or d.too_deep
	check(stopped and d.wading <= d.max_wade + 0.1, "the mini digger stops at %.0f cm of water" % (d.wading * 100.0))
	var there: float = d.global_position.z
	for k in 60:
		d._try_move(d.global_position + Vector3(0, 0, 0.02), 0.0, 1.0)
	check(d.global_position.z > there + 0.3, "and can back out")

	print("pumping")
	check(w.toggle_pump(spot + Vector3(30, 0, 0)).begins_with("No water"), "a pump needs water near by")
	w.toggle_pump(spot + Vector3(0, 0, 3))
	check(w.pumps.size() == 1, "one goes in the pit")
	w.run(20.0)
	check(absf(w.pumped - 20.0 * w.pump_rate) < 0.3, "it moves %.0f L/s" % (w.pumped / 20.0 * 1000.0))
	saved = w.save_state()
	w.load_state(saved)
	check(w.pumps.size() == 1, "it is saved too")
	w.run(200.0)
	check(w.depth_at(spot) < 0.08, "the pit is drained (%.1f cm left)" % (w.depth_at(spot) * 100.0))
	check(not w.pumps[0].running, "and the pump stops")
	w.toggle_pump(spot)
	check(w.pumps.is_empty(), "it can be picked up again")

	print("resetting the site")
	w.pour(spot, 1.0)
	w.run(1.0)
	main.reset_site()
	check(w.is_dry() and w.volume() == 0.0, "dries it")

	print("ALL TESTS PASSED" if failures == 0 else "%d FAILED" % failures)
	quit(1 if failures else 0)
	return true


func total(a: PackedFloat32Array) -> float:
	var sum := 0.0
	for v in a:
		sum += v
	return sum


## Somewhere fairly flat with no sand under it.
func find_ground() -> Vector3:
	for z in range(-40, 0, 2):
		for x in range(-40, 30, 2):
			var p := Vector3(x, 0, z)
			var fits := true
			var lo := INF
			var hi := -INF
			for q in 49:
				var s := p + Vector3(q % 7 - 3, 0, q / 7 - 3)
				var g: Vector2 = t._world_to_grid(s)
				var i: int = t._idx(roundi(g.x), roundi(g.y))
				fits = fits and t._ground.Value("sand_mask", i) == 0 and t._ground.Value("grass", i) == 1
				lo = minf(lo, t._ground.Value("height", i))
				hi = maxf(hi, t._ground.Value("height", i))
			if fits and hi - lo < 0.4:
				return p
	push_error("no such ground")
	return Vector3.ZERO
