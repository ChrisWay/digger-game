extends SceneTree
## Writes a plot of ground that is about to settle for the C# settling's tests
## (tests/csharp).
## Run:  godot --headless --path . -s res://tests/make_settle_fixture.gd -- <out file>

const DigTerrainScript := preload("res://scripts/terrain/dig_terrain.gd")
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
	t.moisture = 0.45
	# A deep trench through the strata (its walls collapse where they're sand
	# or too steep), piles of each material, one of them rolled.
	var n: int = t.verts_per_side
	for z in range(20, 44):
		for x in range(14, 20):
			t._ground.SetValue("height", z * n + x, t._ground.Value("height", z * n + x) - 2.6)
	t._ground.Touch(Rect2i(13, 19, 8, 26))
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
			if t._ground.Value("loose", i) > 0.0:
				t._ground.Compact(i, 0.8)
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_32(t.cells)
	for v in [t.cell_size, t.compacted_strength, t.floor_height, t.settle_epsilon, t.topsoil_depth,
			t.gravel_depth, t.sand_top, t.sand_bottom]:
		f.store_float(v)
	for m in 4:
		f.store_float(tan(deg_to_rad(Soil.loose_repose(m, t.moisture))))
	for m in 4:
		f.store_float(tan(deg_to_rad(Soil.solid_repose(m, t.moisture))))
	for m in 4:
		f.store_float(Soil.SWELL[m])
	for v in [t.slide_accel, t.slide_start, t.slide_max, t.slide_layer]:
		f.store_float(v)
	f.store_32(t.SLIDE_REST_FRAMES)
	var a: Rect2i = t.worked_area()
	for v in [a.position.x, a.position.y, a.size.x, a.size.y]:
		f.store_32(v)
	_store_state(f, t)
	f.store_buffer(t.read_all("orig").to_byte_array())
	f.store_buffer(t.read_all("sand_mask"))
	f.close()
	print("wrote ", out_path)
	t.free()
	quit(0)
	return true


func _store_state(f: FileAccess, t) -> void:
	f.store_buffer(t.read_all("height").to_byte_array())
	f.store_buffer(t.read_all("loose").to_byte_array())
	f.store_buffer(t.read_all("loose_mat").to_byte_array())
	f.store_buffer(t.read_all("compaction").to_byte_array())
	f.store_buffer(t.read_all("tan").to_byte_array())
	f.store_buffer(t.read_all("grass"))
	f.store_buffer(t.read_all("layers"))
	f.store_buffer(t.read_all("layer_mat").to_byte_array())
