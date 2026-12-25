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
	_test_finer_cells()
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


## Two grids of the same place, the second with fine_cells.
func _test_finer_cells() -> void:
	print("ground saved with cells twice as wide")
	var wide = _plot(false)
	var fine = _plot(true)
	# Clay over sand over gravel, a heap on grass, and all sorts next to that.
	wide.deposit(Vector3(-3, 0, -3), 0.8, 1.5, Soil.pure(Soil.GRAVEL))
	wide.deposit(Vector3(-3, 0, -3), 0.8, 1.5, Soil.pure(Soil.SAND))
	wide.settle_fully()
	wide.deposit(Vector3(-3, 0, -3), 0.8, 0.6, Soil.pure(Soil.CLAY))
	_work(wide, 150)
	wide.settle_fully()
	for k in 20:
		wide.press(Vector3(-1.0 + k * 0.1, 0, 3), 0.5, wide.get_height_at(Vector3(-1.0 + k * 0.1, 0, 3)) - 0.05,
				Vector3.RIGHT, 0.4, 0.5)
	wide.settle_fully()
	var state: Dictionary = wide.save_state()
	_check(fine.fits(state) and wide.fits(state), "fits the finer cells too")
	_work(fine, 20)
	_check(not wide.fits(fine.save_state()), "but not the other way round")
	fine.load_state(state)

	var was := _look(wide)
	var now := _look(fine)
	var n: int = wide.verts_per_side
	var m: int = fine.verts_per_side
	var off := 0       # columns that were there before, and aren't the same
	var bent := 0.0    # how far the ones between are from the old surface
	var short := 0.0   # loose soil against what its soils come to
	var many := 0
	var strange := 0   # surfaces of another soil than any around it
	for z in m:
		for x in m:
			var i := z * m + x
			var a := (z / 2) * n + x / 2
			var b := ((z + 1) / 2) * n + (x + 1) / 2
			if a == b:
				for name: String in ["height", "loose", "layers", "compaction", "grass", "orig", "sand_mask"]:
					off += 1 if now[name][i] != was[name][a] else 0
				for k in fine.LAYERS + 1:
					if k <= now.layers[i] and fine.layer_mix(i, k) != wide.layer_mix(a, k):
						off += 1
			elif x % 2 == 0 or z % 2 == 0:
				bent = maxf(bent, absf(now.height[i] - (was.height[a] + was.height[b]) * 0.5))
				if now.loose[i] > 0.1 and was.loose[a] > 0.1 and was.loose[b] > 0.1:
					var top := _most(fine, i)
					strange += 1 if top != _most(wide, a) and top != _most(wide, b) else 0
					many += 1
			var thick := 0.0
			for s in Soil.COUNT:
				thick += now.loose_mat[i * 4 + s] * (1.0 + Soil.SWELL[s] * (1.0 - now.compaction[i]))
			short = maxf(short, absf(thick - now.loose[i]))
	_check(off == 0, "the columns it had are as they were (%d aren't)" % off)
	_check(bent < 1e-6, "and those between them are on the same surface (to %.7f m)" % bent)
	_check(short < 2e-5,  # it is 1e-5 in the wide cells
			 "with as much soil in each as it should have (to %.7f m)" % short)
	_check(strange <= many / 1000, "and one of the soils next to it on top (%d of %d haven't)" % [strange, many])
	var a_before: Array = wide.loose_volumes()
	var a_after: Array = fine.loose_volumes()
	for s in Soil.COUNT:
		_check(a_before[s] > 0.1 and absf(a_after[s] - a_before[s]) < 1e-4 * a_before[s],
				"%s: %.4f m3, and it was %.4f" % [Soil.NAMES[s], a_after[s], a_before[s]])
	var inside := 0  # changed, but outside what counts as worked
	var worked: Rect2i = fine.worked_area()
	for i in m * m:
		if now.height[i] != now.orig[i] and not worked.has_point(Vector2i(i % m, i / m)):
			inside += 1
	_check(inside == 0, "it knows where it has been worked")
	var wrong := 0
	for c in fine.chunks._shapes.size():
		wrong += 1 if fine.chunks._shapes[c].map_data != fine._ground.ChunkHeights(c) else 0
	_check(wrong == 0, "and all of it is drawn")
	fine.settle_fully()
	var after: PackedFloat32Array = fine.read_all("height")
	var slid := 0.0
	var moved := 0
	for i in after.size():
		slid = maxf(slid, absf(after[i] - now.height[i]))
		moved += 1 if absf(after[i] - now.height[i]) > 0.02 else 0
	# What lay at the foot of a steep face is now partly on it, and comes down.
	_check(slid < 0.15 and moved < m * m / 100, "and hardly moves (%.2f m at most, %d columns by over 2 cm)" % [slid, moved])
	fine.load_state(fine.save_state())
	_check(fine.read_all("height") == after, "saved again, it opens as it is")


func _plot(fine: bool) -> Node:
	var t = DigTerrainScript.new()
	t.cells = 128
	t.chunk_cells = 16
	t.fine_cells = fine
	t.settle_budget_ms = 1000.0
	t.moisture_budget_ms = 1000.0
	root.add_child(t)
	t.set_physics_process(false)
	return t


## The soil there is most of on top of column [param i].
func _most(t, i: int) -> int:
	var mix: Array = t.layer_mix(i, t.read("layers", [i])[0])
	return mix.find(mix.max())
