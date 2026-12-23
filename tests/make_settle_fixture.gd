extends SceneTree
## Writes a settling scenario for the C# solver's parity test
## (tests/csharp): the terrain state before settling, after 25 GDScript
## passes, at rest, and after 20 frames of the same slide at its real speed. The C# test replays it and checks it gets the same.
## Run:  godot --headless --path . -s res://tests/make_settle_fixture.gd -- <out file>

const DigTerrainScript := preload("res://scripts/terrain/dig_terrain.gd")
const STATE := ["height", "loose", "loose_mat", "compaction", "_tan_cell", "grass", "layers", "layer_mat"]
var _ran := false


func _process(_d: float) -> bool:
	if _ran:
		return true
	_ran = true
	var args := OS.get_cmdline_user_args()
	var out_path: String = args[0] if args.size() > 0 else "/tmp/settle_fixture.bin"
	var t = DigTerrainScript.new()
	t.cells = 64
	t.chunk_cells = 16
	root.add_child(t)
	if t.uses_native_solver():
		push_error("run this on the standard (GDScript) build of Godot")
		quit(1)
		return true
	t.moisture = 0.45
	# A deep trench through the strata (its walls collapse where they're sand
	# or too steep), piles of each material, one of them rolled.
	var n: int = t.verts_per_side
	for z in range(20, 44):
		for x in range(14, 20):
			t.height[z * n + x] -= 2.6
	t._touch(Rect2i(13, 19, 8, 26))
	t.deposit(Vector3(1.0, 0, -1.5), 0.5, 1.2, Soil.pure(Soil.SAND))
	t.deposit(Vector3(1.6, 0, 1.0), 0.4, 0.9, Soil.pure(Soil.CLAY))
	var mix: Array[float] = [0.3, 0.2, 0.1, 0.4]
	t.deposit(Vector3(-0.2, 0, 2.2), 0.6, 1.0, mix)
	t.deposit(Vector3(2.5, 0, -2.5), 0.5, 0.8, Soil.pure(Soil.GRAVEL))
	# Different soils on top of each other, more than there is room for.
	for m: int in [Soil.CLAY, Soil.TOPSOIL, Soil.GRAVEL, Soil.CLAY, Soil.SAND]:
		t.deposit(Vector3(1.2, 0, -1.4), 0.5, 0.15, Soil.pure(m))
	t.deposit(Vector3(2.4, 0, -2.4), 0.6, 0.3, Soil.pure(Soil.CLAY))
	for z in range(4, 18):
		for x in range(44, 58):
			var i: int = z * n + x
			if t.loose[i] > 0.0:
				t._compact(i, 0.8)
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_32(t.cells)
	for v in [t.cell_size, t.compacted_strength, t.floor_height, t.settle_epsilon, t.topsoil_depth,
			t.gravel_depth, t.sand_top, t.sand_bottom]:
		f.store_float(v)
	for m in 4:
		f.store_float(t._tan_loose[m])
	for m in 4:
		f.store_float(t._tan_solid[m])
	for m in 4:
		f.store_float(Soil.SWELL[m])
	for v in [t.slide_accel, t.slide_start, t.slide_max, t.slide_layer]:
		f.store_float(v)
	f.store_32(t.SLIDE_REST_FRAMES)
	var a: Rect2i = t._active
	for v in [a.position.x, a.position.y, a.size.x, a.size.y]:
		f.store_32(v)
	_store_state(f, t)
	f.store_buffer(t.orig.to_byte_array())
	f.store_buffer(t.sand_mask)
	var start := {}
	for key in STATE:
		start[key] = t.get(key).duplicate()
	for k in 25:
		t._settle_step()
	f.store_32(25)
	_store_state(f, t)
	var passes := 25
	var t0 := Time.get_ticks_usec()
	while t._active.has_area() and passes < 20000:
		t._settle_step()
		passes += 1
	f.store_32(passes)
	_store_state(f, t)
	print("%d passes to rest; GDScript took %.1f ms for the last %d" % [passes,
			(Time.get_ticks_usec() - t0) / 1000.0, passes - 25])
	# The same again, sliding at speed: 20 frames of 4 passes.
	for key in STATE:
		t.set(key, start[key])
	t._active = a
	for frame in 20:
		t._slide_clock = frame + 1
		for k in 4:
			t._settle_step(1.0 / 240.0, 1.0 / 60.0)
	f.store_32(20)
	_store_state(f, t)
	f.close()
	print("wrote ", out_path)
	t.free()
	quit(0)
	return true


func _store_state(f: FileAccess, t) -> void:
	f.store_buffer(t.height.to_byte_array())
	f.store_buffer(t.loose.to_byte_array())
	f.store_buffer(t.loose_mat.to_byte_array())
	f.store_buffer(t.compaction.to_byte_array())
	f.store_buffer(t._tan_cell.to_byte_array())
	f.store_buffer(t.grass)
	f.store_buffer(t.layers)
	f.store_buffer(t.layer_mat.to_byte_array())
