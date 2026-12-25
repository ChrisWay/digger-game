extends SceneTree
## Headless checks of the marks that tracks, tyres and drums leave: they are
## where the machine drove and nowhere else, in the pattern of its tread, build
## up with use, go when the ground is dug or buried, come back with a saved site
## and never move any soil.
## Run:  godot --headless --fixed-fps 60 --path . -s res://tests/test_marks.gd

var main: Node
var t
var marks
var failures := 0


func _initialize() -> void:
	_run()


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func _frames(n: int) -> void:
	for k in n:
		await physics_frame


func _machine(id: String):
	return main.get_node("Machines/" + id)


func _drive(m, actions: Array, frames: int) -> void:
	for o in main.machines:
		o.controls_enabled = o == m
	for a: String in actions:
		Input.action_press(a)
	await _frames(frames)
	for a: String in actions:
		Input.action_release(a)
	await _frames(40)


## Most wear within [param r] of a spot, and the deepest and shallowest print.
func _around(p: Vector3, r: float) -> Dictionary:
	var out := {"wear": 0.0, "deep": 0.0, "shallow": 1.0}
	for a in range(-12, 13):
		for b in range(-12, 13):
			var m: Vector2 = marks.mark_at(p + Vector3(a, 0.0, b) * r / 12.0)
			out.wear = maxf(out.wear, m.y)
			out.deep = maxf(out.deep, m.x)
			out.shallow = minf(out.shallow, m.x)
	return out


## Bars crossed along a line on the ground.
func _bars(from: Vector3, to: Vector3) -> int:
	var n := 0
	var up := false
	var steps := int(from.distance_to(to) / 0.005)
	for k in steps:
		var d: float = marks.mark_at(from.lerp(to, float(k) / steps)).x
		if not up and d > 0.35:
			up = true
			n += 1
		elif up and d < 0.22:
			up = false
	return n


func _run() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	t = main.get_node("Terrain")
	marks = main.get_node("Marks")
	marks.budget_ms = 1000.0  # however busy the computer is
	await _frames(5)
	check(marks.tile_count() == 0, "a new site has no marks")

	print("mini digger, on grass")
	var m = _machine("MiniDigger")
	m.teleport(Vector3(-30.0, 0.0, -30.0), 0.4)
	await _frames(5)
	var before: PackedFloat32Array = t.read_all("height")
	var from: Vector3 = m.global_position
	var x0: Transform3D = m.global_transform
	await _drive(m, ["drive_forward"], 240)
	var fwd: Vector3 = -x0.basis.z
	var side: Vector3 = x0.basis.x * m.track_gauge * 0.5
	var gone: float = from.distance_to(m.global_position)
	check(gone > 2.0, "drove %.1f m" % gone)
	for s: float in [-1.0, 1.0]:
		var at: Vector3 = from + side * s + fwd * gone * 0.4
		check(_around(at, 0.1).wear > 0.15, "the %s track left a mark" % ("left" if s < 0.0 else "right"))
	check(_around(from + fwd * gone * 0.4, 0.2).wear == 0.0, "none between the tracks")
	check(_around(from + side * 2.2 + fwd * gone * 0.4, 0.2).wear == 0.0, "none beside them")
	check(_around(m.global_position + fwd * 2.0, 0.5).wear == 0.0, "none ahead of it")
	var pitch: float = m._treads[0].pitch
	var a: Vector3 = from + side + fwd * 0.1
	var bars := _bars(a, a + fwd * pitch * 10.0)
	check(absi(bars - 10) <= 1, "one bar for each pad: %d in ten pads' length" % bars)
	check(t.read_all("height") == before, "the ground itself hasn't moved")
	var spot: Vector3 = from + side + fwd * gone * 0.4
	var once: float = _around(spot, 0.1).wear
	await _drive(m, ["drive_back"], 240)
	var twice: float = _around(spot, 0.1).wear
	check(twice > once + 0.1, "driving over it again wears it more (%.2f, then %.2f)" % [once, twice])

	print("turning on the spot")
	m.teleport(Vector3(-20.0, 0.0, -30.0), 0.0)
	await _frames(5)
	await _drive(m, ["turn_left"], 150)
	var scuffed: float = _around(m.global_position + m.global_basis.x * m.track_gauge * 0.5
			- m.global_basis.z * m.track_length * 0.35, 0.15).wear
	check(scuffed > 0.3, "scuffs the ground under the ends of the tracks (%.2f)" % scuffed)

	print("ground that moves loses its marks")
	var tiles: int = marks.tile_count()
	var other: Vector3 = spot - side * 2.0
	t.dig(spot, 0.35, 0.3)
	await _frames(4)
	check(_around(spot, 0.1).wear == 0.0, "dug away")
	check(_around(other, 0.08).wear > 0.1, "still there on the other track")
	t.deposit(other, 0.35, 0.03)
	t.settle_fully()
	await _frames(12)  # moving ground is checked every 0.15 s
	check(_around(other, 0.08).wear == 0.0, "buried")
	t.dig(other, 0.5, 0.1)
	await _frames(4)
	check(_around(other, 0.08).wear == 0.0, "and gone for good when that is dug off again")
	check(marks.tile_count() == tiles, "without making new tiles")

	print("wheels and drum")
	var b = _machine("BackhoeLoader")
	b.teleport(Vector3(-30.0, 0.0, 30.0), PI * 0.5)
	await _frames(5)
	from = b.global_position
	fwd = -b.global_basis.z
	side = b.global_basis.x * b.axle_track * 0.5
	await _drive(b, ["drive_forward"], 200)
	gone = from.distance_to(b.global_position)
	var tyre := _around(from + side + fwd * gone * 0.5, 0.2)
	check(gone > 3.0 and tyre.deep > 0.35 and tyre.shallow < 0.2, "tyres print their bars")
	check(_around(from + fwd * gone * 0.5, 0.3).wear == 0.0, "none between the wheels")
	var r = _machine("Roller")
	r.teleport(from + fwd * gone * 0.2 + side, PI * 0.5)
	await _frames(5)
	from = r.global_position
	await _drive(r, ["drive_forward"], 75)
	# Where the drum has been but not the roller's own tyres.
	var rolled := _around(from + fwd * 1.55, 0.12)
	check(from.distance_to(r.global_position) > 0.5, "the roller rolled %.1f m" % from.distance_to(r.global_position))
	check(rolled.wear > 0.05 and rolled.deep < 0.25, "the drum irons them out (%.2f deep)" % rolled.deep)

	print("loose soil")
	m.teleport(Vector3(-40.0, 0.0, 0.0), 0.0)
	await _frames(3)
	from = m.global_position
	for k in 16:
		t.deposit(from + Vector3(0.0, 0.0, -2.0 - k * 0.3), 1.2, 0.12, Soil.pure(Soil.CLAY))
	t.settle_fully()
	var v0: float = t.soil_volume()
	await _drive(m, ["drive_forward"], 420)
	var rut: Vector3 = m.global_position + m.global_basis.z * 1.6 + m.global_basis.x * m.track_gauge * 0.5
	check(from.distance_to(m.global_position) > 4.0 and _around(rut, 0.1).deep > 0.4, "prints in the bottom of a rut")
	check(absf(t.soil_volume() - v0) < 1e-4, "no soil lost or gained")

	print("a wet site")
	t.moisture = 1.0
	m.teleport(Vector3(-40.0, 0.0, 30.0), 0.0)
	await _frames(3)
	from = m.global_position
	await _drive(m, ["drive_forward"], 180)
	var wet: float = _around(from + m.global_basis.x * m.track_gauge * 0.5 - m.global_basis.z * 0.8, 0.1).wear
	check(wet > once * 1.3, "marks more than a dry one (%.2f)" % wet)

	print("saving")
	var saved: Dictionary = marks.save_state()
	var was := _around(rut, 0.1)
	var raw := var_to_bytes(saved)
	print("       %d tiles, %.1f MB, %.2f MB packed" % [marks.tile_count(), raw.size() / 1e6,
			raw.compress(FileAccess.COMPRESSION_ZSTD).size() / 1e6])
	marks.load_state({})
	check(marks.tile_count() == 0 and marks.mark_at(rut) == Vector2.ZERO, "cleared")
	marks.load_state(bytes_to_var(raw))
	var count: int = marks.tile_count()
	check(count > 6 and marks._changed.size() == count, "all %d tiles are to be drawn again" % count)
	await process_frame
	await process_frame  # it comes before the nodes' _process
	check(marks._changed.is_empty(), "and are in one frame")
	await _frames(3)
	check(_around(rut, 0.1) == was, "and put back")
	var wide := saved.duplicate(true)
	wide.quads = marks._quads / 2
	for number: int in wide.tiles:
		wide.tiles[number][1] = _wider(wide.tiles[number][1], wide.quads)
	marks.load_state(wide)
	check(marks.tile_count() == count and _around(rut, 0.1) == was, "also from a site with cells twice as wide")
	var kept := 0
	for number: int in marks._tiles:
		for k in marks._quads * marks._quads:
			kept += 1 if saved.tiles[number][1][k] == 1 and marks._tiles[number].marked[k] == 0 else 0
	check(kept == 0, "and it knows where they all are")
	t.deposit(rut, 0.5, 0.3, Soil.pure(Soil.CLAY))
	marks._check_ground(-1.0)
	check(marks.mark_at(rut) == Vector2.ZERO, "so they can be buried")
	await _frames(3)
	main.reset_site()
	check(marks.tile_count() == 0, "resetting the site clears them")

	print("a very well used site")
	var tread = GroundMarks.Tread.new(GroundMarks.Kind.TYRE, Vector3.ZERO, 0.3, 0.2, 1.0)
	var t0 := Time.get_ticks_usec()
	var rolls := 0
	for lane in 12:
		tread.lift()
		for k in 1100:
			var p := Vector3(-55.0 + k * 0.1, 0.0, -60.0 + lane * 4.0)
			p.y = t.get_height_at(p)
			marks.roll(tread, Transform3D(Basis(Vector3.UP, -PI * 0.5), p))
			rolls += 1
	print("       %.0f us for each 10 cm" % (float(Time.get_ticks_usec() - t0) / rolls))
	check(marks.tile_count() == GroundMarks.MAX_TILES, "keeps to %d tiles" % marks.tile_count())
	var waiting: int = marks._changed.size()
	await process_frame
	await process_frame
	check(waiting > 6 and marks._changed.size() == waiting - 6, "and draws 6 of the %d waiting in a frame" % waiting)
	check(marks.mark_at(Vector3(40.0, 0.0, -60.0)) == Vector2.ZERO \
			and _around(Vector3(40.0, 0.0, -16.0), 0.1).wear > 0.1, "by dropping the oldest")
	if failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if failures > 0 else 0)


## Which cells of a tile have marks if there are only [param quads] of them along
## each side, half as many as now.
func _wider(marked: PackedByteArray, quads: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(quads * quads)
	for k in marked.size():
		out[k / (quads * 2) / 2 * quads + k % (quads * 2) / 2] |= marked[k]
	return out
