extends SceneTree
## Headless checks for the terrain simulation.
## Run:  godot --headless --path . -s res://tests/test_terrain.gd

const DigTerrainScript := preload("res://scripts/terrain/dig_terrain.gd")

var _failures := 0
var _ran := false


func _process(_delta: float) -> bool:
	# Run on the first frame so nodes added to root get _ready().
	if _ran:
		return true
	_ran = true
	_test_volume_conserved()
	_test_materials_tracked()
	_test_sand_vs_clay_piles()
	_test_clay_trench_wall_holds()
	_test_sand_trench_caves_in()
	_test_undercut_wall_collapses()
	_test_rain_slumps_clay()
	_test_compacted_fill_stands_steeper()
	_test_chunk_rebuilds_dont_starve()
	if _failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if _failures > 0 else 0)
	return false


## Flat 8 m test plot. [param native] fills the ground below the surface
## with one material (no topsoil) so tests control what is being dug.
func _make_terrain(native: int = Soil.CLAY) -> Node3D:
	var t: Node3D = DigTerrainScript.new()
	t.cells = 64
	t.chunk_cells = 16
	root.add_child(t)
	t.topsoil_depth = 0.0
	t.sand_top = 0.0
	t.sand_bottom = 100.0
	t.gravel_depth = 100.0
	for i in t.height.size():
		t.height[i] = 0.0
		t.orig[i] = 0.0
		t.loose[i] = 0.0
		t.sand_mask[i] = 1 if native == Soil.SAND else 0
		t._update_cell_tan(i)
	t.loose_mat.fill(0.0)
	return t


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		print("  FAIL ", msg)
		_failures += 1


func _max_slope_deg(t: Node3D, only_loose: bool) -> float:
	var n: int = t.verts_per_side
	var worst := 0.0
	for z in n:
		for x in n - 1:
			var a := z * n + x
			var b := a + 1
			if only_loose and t.loose[a] < 1e-4 and t.loose[b] < 1e-4:
				continue
			var s := rad_to_deg(atan(absf(t.height[a] - t.height[b]) / t.cell_size))
			worst = maxf(worst, s)
	return worst


func _box_trench(t: Node3D, depth: float) -> void:
	var n: int = t.verts_per_side
	for z in range(28, 36):
		for x in range(28, 36):
			t.height[z * n + x] = -depth
	t._touch(Rect2i(28, 28, 8, 8))


func _test_volume_conserved() -> void:
	print("volume conservation")
	var t := _make_terrain()
	var v0: float = t.total_volume()
	var dug: float = t.dig(Vector3(1, 0, 1), 1.5, 1.0)
	t.deposit(Vector3(-2, 0, -2), 0.5, dug)
	t.settle_fully()
	var v1: float = t.total_volume()
	_check(dug > 0.1, "dug %.3f m3" % dug)
	_check(absf(v1 - v0) < 1e-3, "volume before %.4f after %.4f" % [v0, v1])
	t.free()


func _test_materials_tracked() -> void:
	print("material bookkeeping")
	var t := _make_terrain(Soil.SAND)
	var mix: Array[float] = Soil.empty()
	var dug: float = t.dig(Vector3.ZERO, 1.0, 0.5, INF, mix)
	_check(absf(mix[Soil.SAND] - dug) < 1e-4, "digging native sand yields sand (%.3f of %.3f m3)" % [mix[Soil.SAND], dug])
	t.free()
	t = _make_terrain(Soil.CLAY)
	t.deposit(Vector3(1, 0, 1), 0.4, 0.3, Soil.pure(Soil.SAND))
	t.deposit(Vector3(-1, 0, -1), 0.4, 0.2, Soil.pure(Soil.GRAVEL))
	t.settle_fully()
	var lv: Array[float] = t.loose_volumes()
	_check(absf(lv[Soil.SAND] - 0.3) < 1e-4 and absf(lv[Soil.GRAVEL] - 0.2) < 1e-4,
			"loose sand %.4f and gravel %.4f m3 kept after settling" % [lv[Soil.SAND], lv[Soil.GRAVEL]])
	_check(lv[Soil.CLAY] + lv[Soil.TOPSOIL] < 1e-6, "piles didn't dig into the ground under them")
	t.free()


func _test_sand_vs_clay_piles() -> void:
	print("loose piles settle to their own angle of repose")
	var t := _make_terrain()
	t.deposit(Vector3.ZERO, 0.3, 1.5, Soil.pure(Soil.SAND))
	t.settle_fully()
	var sand := _max_slope_deg(t, true)
	t.free()
	t = _make_terrain()
	t.deposit(Vector3.ZERO, 0.3, 1.5, Soil.pure(Soil.CLAY))
	var iters: int = t.settle_fully()
	var clay := _max_slope_deg(t, true)
	_check(not t.is_settling(), "came to rest after %d passes" % iters)
	_check(sand <= Soil.LOOSE_REPOSE_DEG[Soil.SAND] + 1.0, "sand pile %.1f deg (repose %.0f)" % [sand, Soil.LOOSE_REPOSE_DEG[Soil.SAND]])
	_check(clay <= Soil.LOOSE_REPOSE_DEG[Soil.CLAY] + 1.0, "clay pile %.1f deg (repose %.0f)" % [clay, Soil.LOOSE_REPOSE_DEG[Soil.CLAY]])
	_check(clay > sand + 5.0, "clay stands steeper than sand")
	t.free()


func _test_clay_trench_wall_holds() -> void:
	print("clay trench walls stay steep")
	var t := _make_terrain(Soil.CLAY)
	_box_trench(t, 1.0)
	t.settle_fully()
	var wall := _max_slope_deg(t, false)
	_check(wall > 70.0, "wall still %.1f deg" % wall)
	_check(wall <= Soil.SOLID_REPOSE_DEG[Soil.CLAY] + 1.0, "but no steeper than clay's limit")
	t.free()


func _test_sand_trench_caves_in() -> void:
	print("sand trench walls cave in")
	var t := _make_terrain(Soil.SAND)
	_box_trench(t, 1.0)
	t.settle_fully()
	var wall := _max_slope_deg(t, false)
	var lv: Array[float] = t.loose_volumes()
	_check(wall <= Soil.SOLID_REPOSE_DEG[Soil.SAND] + 1.0, "wall relaxed to %.1f deg" % wall)
	_check(lv[Soil.SAND] > 0.01, "%.3f m3 of sand slid into the trench" % lv[Soil.SAND])
	t.free()


func _test_undercut_wall_collapses() -> void:
	print("over-steep native wall collapses")
	var t := _make_terrain()
	var n: int = t.verts_per_side
	# A 2 m tall vertical step of native clay.
	for z in n:
		for x in range(0, 32):
			t.height[z * n + x] = 2.0
			t.orig[z * n + x] = 2.0
	var v0: float = t.total_volume()
	t._touch(Rect2i(0, 0, n, n))
	t.settle_fully()
	var s := _max_slope_deg(t, false)
	var v1: float = t.total_volume()
	_check(s <= Soil.SOLID_REPOSE_DEG[Soil.CLAY] + 1.0, "step relaxed to %.1f deg" % s)
	_check(absf(v1 - v0) < 1e-3, "volume conserved during collapse")
	t.free()


func _test_rain_slumps_clay() -> void:
	print("rain: clay slumps, damp sand holds")
	var t := _make_terrain(Soil.CLAY)
	t.deposit(Vector3(-2, 0, 0), 0.3, 1.0, Soil.pure(Soil.CLAY))
	_box_trench(t, 1.0)
	t.settle_fully()
	var dry := _max_slope_deg(t, false)
	var v0: float = t.total_volume()
	t.moisture = 1.0
	t.settle_fully()
	var wet := _max_slope_deg(t, false)
	_check(dry > 75.0, "dry clay trench wall %.1f deg" % dry)
	_check(wet <= Soil.SOLID_REPOSE_WET_DEG[Soil.CLAY] + 1.0, "after rain the walls slumped to %.1f deg" % wet)
	_check(absf(t.total_volume() - v0) < 1e-3, "volume conserved")
	t.free()
	t = _make_terrain(Soil.CLAY)
	t.deposit(Vector3.ZERO, 0.3, 1.0, Soil.pure(Soil.SAND))
	t.settle_fully()
	var before := _max_slope_deg(t, true)
	t.moisture = 1.0
	var n: int = t.settle_fully()
	_check(n <= 1 and absf(_max_slope_deg(t, true) - before) < 0.5, "a dry sand pile doesn't move when wetted")
	t.free()


## A 0.6 m bank of loose clay fill, either as tipped or rolled.
func _fill_bank(compacted: float) -> Node3D:
	var t := _make_terrain()
	var n: int = t.verts_per_side
	for z in range(24, 40):
		for x in range(24, 40):
			var i := z * n + x
			t.height[i] += 0.6
			t.loose[i] += 0.6
			t.loose_mat[i * 4 + Soil.CLAY] += 0.6
			t.compaction[i] = compacted
			t._update_cell_tan(i)
	t._touch(Rect2i(23, 23, 18, 18))
	return t


func _test_compacted_fill_stands_steeper() -> void:
	print("rolled fill stands steeper than tipped fill")
	var t := _fill_bank(0.0)
	t.settle_fully()
	var tipped := _max_slope_deg(t, true)
	t.free()
	t = _fill_bank(1.0)
	var v0: float = t.total_volume()
	t.settle_fully()
	var rolled := _max_slope_deg(t, true)
	_check(tipped <= Soil.LOOSE_REPOSE_DEG[Soil.CLAY] + 1.0, "tipped clay bank slumped to %.1f deg" % tipped)
	_check(rolled > tipped + 15.0, "rolled clay bank holds %.1f deg" % rolled)
	_check(absf(t.total_volume() - v0) < 1e-4, "volume conserved")
	var c: float = t.compaction_at(Vector3.ZERO)
	_check(c > 0.99, "compaction kept while settling (%.2f)" % c)
	t.deposit(Vector3.ZERO, 0.3, 0.2, Soil.pure(Soil.CLAY))
	_check(t.compaction_at(Vector3.ZERO) < c, "fresh spoil on top dilutes it (%.2f)" % t.compaction_at(Vector3.ZERO))
	t.free()


## Two spots edited every frame (blade in front, bucket behind) with only
## room for one chunk rebuild a frame: both must still be rebuilt promptly
## instead of the one nearer the camera hogging the budget.
func _test_chunk_rebuilds_dont_starve() -> void:
	print("chunk rebuilds don't starve")
	var t := _make_terrain()
	t._flush_dirty()
	var max_wait := 0
	var rebuilt_far := 0
	for frame in 20:
		t.deposit(Vector3(-3.0, 0.0, -3.0), 0.3, 0.001)
		t.deposit(Vector3(3.0, 0.0, 3.0), 0.3, 0.001)
		var far := 15  # chunk index of the (+3, +3) corner in a 4x4 grid
		var was_pending: bool = t._pending.has(far)
		t._flush_dirty(0.0)  # a zero budget still rebuilds exactly one chunk
		if was_pending and not t._pending.has(far):
			rebuilt_far += 1
		var oldest: int = t._frame
		for c in t._pending:
			oldest = mini(oldest, t._pending[c])
		max_wait = maxi(max_wait, t._frame - oldest)
	_check(max_wait <= 2, "oldest dirty chunk waited at most %d frames" % max_wait)
	_check(rebuilt_far >= 5, "far spot rebuilt %d times in 20 frames" % rebuilt_far)
	t.queue_free()
