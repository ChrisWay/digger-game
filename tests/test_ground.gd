extends SceneTree
## Checks how DigTerrain and its C# part (Ground.cs) work together: what is asked
## about the ground, and keeping it, putting it back and saving it. Only what has
## changed is copied for those, so this looks for changes that were missed.
## Run:  godot --headless --path . -s res://tests/test_ground.gd

const DigTerrainScript := preload("res://scripts/terrain/dig_terrain.gd")
const ALL := ["height", "loose", "loose_mat", "layers", "layer_mat", "compaction", "tan", "grass", "orig", "sand_mask"]

var _ran := false
var _failures := 0
var _rng := RandomNumberGenerator.new()


func _check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		_failures += 1


func _process(_d: float) -> bool:
	if _ran:
		return true
	_ran = true
	_rng.seed = 11
	var t = DigTerrainScript.new()
	t.cells = 128
	t.chunk_cells = 16
	t.settle_budget_ms = 1000.0
	t.moisture_budget_ms = 1000.0
	root.add_child(t)
	t.set_physics_process(false)
	_test_keeping(t)
	_test_asking(t)
	if _failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if _failures > 0 else 0)
	return true


## Digs, tips, rolls and lets things slide.
func _work(t, times: int) -> void:
	for k in times:
		var at: Vector3 = Vector3(_rng.randf_range(-5.0, 5.0), 0.0, _rng.randf_range(-5.0, 5.0)) + t.global_position
		match _rng.randi() % 4:
			0: t.dig(at, 0.7, 0.8, 0.5)
			1: t.deposit(at, 0.4, 0.3, Soil.pure(_rng.randi() % Soil.COUNT))
			2: t.carve(at, 0.6, t.get_height_at(at) - 0.3, 0.4)
			3: t.press(at, 0.5, t.get_height_at(at) - 0.05, Vector3.RIGHT, 0.4, 0.5)
		t._physics_process(1.0 / 60.0)


## The ground as it really is, laid out like a saved site.
func _look(t) -> Dictionary:
	var out := {}
	for a: String in ALL:
		out[a] = t.read_all(a)
	return out


## Whether two of those are the same. Layers that a column doesn't have don't count.
func _same(a: Dictionary, b: Dictionary, what: String) -> void:
	for name: String in ALL:
		if name != "layer_mat":
			if a[name] != b[name]:
				_check(false, "%s: %s is the same" % [what, name])
			continue
		for i: int in a.layers.size():
			var from := i * DigTerrain.LAYERS * 4
			var to: int = from + a.layers[i] * 4
			if a.layer_mat.slice(from, to) != b.layer_mat.slice(from, to):
				_check(false, "%s: the layers of column %d are the same" % [what, i])
				return


func _test_keeping(t) -> void:
	print("keeping the ground, putting it back and saving it")
	t.deposit(Vector3(2, 0, 2), 0.6, 2.0, Soil.pure(Soil.SAND))
	t.deposit(Vector3(2, 0, 2), 0.6, 0.4, Soil.pure(Soil.CLAY))
	t.settle_fully()
	t.save_ground()
	var start := _look(t)
	for k in 4:
		_work(t, 60)
		if k == 1:
			t.moisture = 0.8
			_work(t, 10)
			t.moisture = 0.0
		if k < 3:
			t.settle_fully()
		var now := _look(t)
		var state: Dictionary = t.save_state()
		_check(t.fits(state), "round %d: what is saved fits" % k)
		for a: String in ["height", "loose", "loose_mat", "layers", "compaction", "grass", "orig", "sand_mask"]:
			if state[a] != now[a]:
				_check(false, "round %d: %s is saved as it is" % [k, a])
		var volume: float = t.soil_volume()
		t.restore_ground()
		t._physics_process(1.0 / 60.0)
		_same(_look(t), start, "round %d, put back" % k)
		_check(not t.is_settling(), "round %d: put back, and at rest" % k)
		_work(t, 5)
		t.load_state(state)
		var back := _look(t)
		_same(back, now, "round %d, loaded" % k)
		_check(absf(t.soil_volume() - volume) < 1e-6, "round %d: loaded, with all of its soil" % k)
		var wrong := 0
		for c in t.chunks._shapes.size():
			wrong += 1 if t.chunks._shapes[c].map_data != t._ground.ChunkHeights(c) else 0
		_check(wrong == 0, "round %d: and all of it is drawn (%d chunks aren't)" % [k, wrong])
	t._physics_process(1.0 / 60.0)
	_check(t.is_settling(), "soil that was sliding carries on")
	# The state is made when it is wanted, but it is the ground as it was.
	var before: PackedFloat32Array = t.read_all("height")
	var later: Callable = t.save_state_later()
	_work(t, 5)
	_check(later.call().height == before, "saving in the background keeps the ground as it was")
	t.load_state({})
	_same(_look(t), start, "an empty state")


func _test_asking(t) -> void:
	print("asking about the ground")
	t.position = Vector3(20.0, 3.0, -10.0)
	t.settle_fully()
	var i: int = t._idx(70, 50)
	var at: Vector3 = Vector3(20.0 + 6 * t.cell_size, 0.0, -10.0 - 14 * t.cell_size)
	t._ground.Put(i, PackedFloat64Array([0.0, 0.1, 0.0, 0.0]))
	t._ground.Compact(i, 0.5)
	var h: float = t._ground.Value("height", i)
	_check(is_equal_approx(t.get_height_at(at), h + 3.0), "heights follow the site when it is moved")
	_check(t.heights(Rect2i(70, 50, 2, 1))[0] == t.read("height", [i])[0] and is_equal_approx(t.read("height", [i])[0], h),
			"every way of asking gives the same height")
	var there: Vector4 = t.cover_at(at)
	_check(there == t.cover(i) and there.x == 0.0 and is_equal_approx(there.y, 0.1 * (1.0 + Soil.SWELL[Soil.CLAY] * 0.5))
			and there.z == 0.5 and there.w == Soil.TOPSOIL, "a little half-rolled clay on topsoil")
	_check(t.surface_material_at(at) == Soil.CLAY, "its surface is clay")
	_check(not t.all_grass(Rect2i(69, 49, 3, 3)) and t.all_grass(Rect2i(71, 49, 3, 3)), "the grass under it is gone")
	_check(absf(t.loose_volume([i], Soil.CLAY) - 0.1 * (1.0 + Soil.SWELL[Soil.CLAY]) * t.cell_size * t.cell_size) < 1e-6
			and t.loose_volume([i], Soil.SAND) == 0.0, "as loose soil it is more than it takes up rolled")
	var edge: Vector3 = Vector3(20.0 + t.get_half_extent(), 0.0, -10.0)
	_check(absf(t.get_height_at(edge + Vector3(0.001, 0, 0)) - t.get_height_at(edge - Vector3(0.001, 0, 0))) < 0.01,
			"the landscape outside meets the edge of the site")
	var mix := Soil.empty()
	var took: float = t.dig(edge + Vector3(50.0, 0.0, 0.0), 0.5, 0.5, INF, mix)
	_check(took == 0.0 and Soil.total(mix) == 0.0, "nothing comes out of the ground outside the site")
	var got: Vector2 = t.carve(at, 0.5, t.get_height_at(at) - 0.3, INF, mix)
	_check(got.x > got.y and got.y > 0.0 and absf(Soil.total(mix) - got.x) < 1e-6, "a cut says what came out")
