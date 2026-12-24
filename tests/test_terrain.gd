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
	_test_dug_soil_bulks_up()
	_test_rolling_packs_it_back()
	_test_slides_take_time()
	_test_tipped_soil_stays_on_top()
	_test_layers_come_off_in_order()
	_test_layers_run_out()
	_test_mixed_loads_make_one_layer()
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
	t._configure()  # the C# part has its own copy of these
	for i in t.verts_per_side * t.verts_per_side:
		t._ground.SetValue("height", i, 0.0)
		t._ground.SetValue("orig", i, 0.0)
		t._ground.SetValue("sand_mask", i, 1 if native == Soil.SAND else 0)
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
			if only_loose and t._ground.Value("loose", a) < 1e-4 and t._ground.Value("loose", b) < 1e-4:
				continue
			var s := rad_to_deg(atan(absf(t._ground.Value("height", a) - t._ground.Value("height", b)) / t.cell_size))
			worst = maxf(worst, s)
	return worst


func _box_trench(t: Node3D, depth: float) -> void:
	var n: int = t.verts_per_side
	for z in range(28, 36):
		for x in range(28, 36):
			t._ground.SetValue("height", z * n + x, -depth)
	t._ground.Touch(Rect2i(28, 28, 8, 8))


func _test_volume_conserved() -> void:
	print("volume conservation")
	var t := _make_terrain()
	var v0: float = t.soil_volume()
	var mix: Array[float] = Soil.empty()
	var dug: float = t.dig(Vector3(1, 0, 1), 1.5, 1.0, INF, mix)
	t.deposit(Vector3(-2, 0, -2), 0.5, dug, mix)
	t.settle_fully()
	var v1: float = t.soil_volume()
	_check(dug > 0.1, "dug %.3f m3" % dug)
	_check(absf(v1 - v0) < 1e-3, "soil before %.4f after %.4f m3" % [v0, v1])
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
			t._ground.SetValue("height", z * n + x, 2.0)
			t._ground.SetValue("orig", z * n + x, 2.0)
	var v0: float = t.soil_volume()
	t._ground.Touch(Rect2i(0, 0, n, n))
	t.settle_fully()
	var s := _max_slope_deg(t, false)
	var v1: float = t.soil_volume()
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
	var v0: float = t.soil_volume()
	t.moisture = 1.0
	t.settle_fully()
	var wet := _max_slope_deg(t, false)
	_check(dry > 75.0, "dry clay trench wall %.1f deg" % dry)
	_check(wet <= Soil.SOLID_REPOSE_WET_DEG[Soil.CLAY] + 1.0, "after rain the walls slumped to %.1f deg" % wet)
	_check(absf(t.soil_volume() - v0) < 1e-3, "volume conserved")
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
			t._ground.SetValue("height", i, t._ground.Value("height", i) + 0.6)
			t._ground.SetValue("loose", i, t._ground.Value("loose", i) + 0.6)
			t._ground.SetValue("loose_mat", i * 4 + Soil.CLAY, t._ground.Value("loose_mat", i * 4 + Soil.CLAY) + 0.6 / (1.0 + Soil.SWELL[Soil.CLAY]))
			t._ground.Compact(i, compacted)
	t._ground.Touch(Rect2i(23, 23, 18, 18))
	return t


func _test_compacted_fill_stands_steeper() -> void:
	print("rolled fill stands steeper than tipped fill")
	var t := _fill_bank(0.0)
	t.settle_fully()
	var tipped := _max_slope_deg(t, true)
	t.free()
	t = _fill_bank(1.0)
	var v0: float = t.soil_volume()
	t.settle_fully()
	var rolled := _max_slope_deg(t, true)
	_check(tipped <= Soil.LOOSE_REPOSE_DEG[Soil.CLAY] + 1.0, "tipped clay bank slumped to %.1f deg" % tipped)
	_check(rolled > tipped + 15.0, "rolled clay bank holds %.1f deg" % rolled)
	_check(absf(t.soil_volume() - v0) < 1e-4, "volume conserved")
	var c: float = t.compaction_at(Vector3.ZERO)
	_check(c > 0.99, "compaction kept while settling (%.2f)" % c)
	t.deposit(Vector3.ZERO, 0.3, 0.2, Soil.pure(Soil.CLAY))
	_check(t.compaction_at(Vector3.ZERO) < c, "fresh spoil on top dilutes it (%.2f)" % t.compaction_at(Vector3.ZERO))
	t.free()


func _test_dug_soil_bulks_up() -> void:
	print("dug soil takes up more room")
	for m in [Soil.CLAY, Soil.SAND]:
		var t := _make_terrain(m)
		var before: float = t.total_volume()
		var mix: Array[float] = Soil.empty()
		var dug: float = t.dig(Vector3.ZERO, 1.0, 0.5, INF, mix)
		var hole: float = before - t.total_volume()
		_check(absf(dug / hole - 1.0 - Soil.SWELL[m]) < 0.001,
				"%.3f m3 of %s out of the ground makes %.3f m3 of spoil" % [hole, Soil.NAMES[m].to_lower(), dug])
		_check(absf(Soil.in_ground(mix) - hole) < 1e-4, "which is the same soil")
		t.deposit(Vector3(2.5, 0, 2.5), 0.4, dug, mix)
		t.settle_fully()
		_check(t.total_volume() - before > hole * Soil.SWELL[m] * 0.9, "so the heap is bigger than the hole")
		# Dug up again it is still the same loose soil.
		var again: float = t.dig(Vector3(2.5, 0, 2.5), 0.5, 0.1)
		var v0: float = t.total_volume()
		t.deposit(Vector3(2.5, 0, 2.5), 0.5, again, Soil.pure(m))
		_check(absf(t.total_volume() - v0 - again) < 1e-4, "and moving the heap doesn't bulk it up again")
		t.free()


func _test_rolling_packs_it_back() -> void:
	print("rolling packs fill back down")
	var t := _fill_bank(0.0)
	t.settle_fully()
	var v0: float = t.soil_volume()
	var bulk: float = t.total_volume()
	var h0: float = t.get_height_at(Vector3.ZERO)
	t.press(Vector3.ZERO, 0.4, h0, Vector3.RIGHT, 0.3, 0.0)
	var once: float = h0 - t.get_height_at(Vector3.ZERO)
	for k in 10:
		t.press(Vector3.ZERO, 0.4, t.get_height_at(Vector3.ZERO), Vector3.RIGHT, 0.3, 0.0)
	var packed: float = h0 - t.get_height_at(Vector3.ZERO)
	var expect := 0.6 - 0.6 / (1.0 + Soil.SWELL[Soil.CLAY])
	_check(once > 0.0 and once < packed * 0.4, "one pass lowers a 60 cm layer %.0f mm" % (once * 1000.0))
	_check(absf(packed - expect) < 0.005, "rolled right down it is %.0f mm lower" % (packed * 1000.0))
	_check(absf(t.soil_volume() - v0) < 1e-4 and t.total_volume() < bulk, "no soil lost or gained")
	var mix: Array[float] = Soil.empty()
	var at := t.total_volume() as float
	t.dig(Vector3.ZERO, 0.3, 0.1, INF, mix)
	_check(absf(Soil.total(mix) / (at - t.total_volume()) - 1.0 - Soil.SWELL[Soil.CLAY]) < 0.01,
			"dug up, it bulks up again")
	t.free()


## How long a pit in sand takes to cave in, through the game's own frames.
func _test_slides_take_time() -> void:
	print("slides take time")
	var t := _make_terrain(Soil.SAND)
	t.set_physics_process(false)
	t.settle_budget_ms = 1000.0
	var n: int = t.verts_per_side
	for z in range(26, 38):
		for x in range(26, 38):
			t._ground.SetValue("height", z * n + x, -1.7)
	t._ground.Touch(Rect2i(26, 26, 12, 12))
	var v0: float = t.soil_volume()
	var mid := 32 * n + 32
	var edge := 32 * n + 26
	var frames := 0
	var early := 0.0
	var half := 0
	while t.is_settling() and frames < 600:
		t._physics_process(1.0 / 60.0)
		frames += 1
		if frames == 12:
			early = t._ground.Value("height", edge) + 1.7
		if half == 0 and t._ground.Value("height", mid) > -1.6:
			half = frames
	var secs := frames / 60.0
	_check(secs > 1.0 and secs < 4.0, "a 1.7 m sand pit caves in over %.1f s" % secs)
	_check(half > 12, "it reaches the middle after %.2f s" % (half / 60.0))
	_check(early < 0.5 * (t._ground.Value("height", edge) + 1.7), "and starts slowly")
	_check(absf(t.soil_volume() - v0) < 1e-3, "no soil lost or gained")
	_check(_max_slope_deg(t, false) <= Soil.SOLID_REPOSE_DEG[Soil.SAND] + 1.0, "and it ends up as stable as ever")
	t.free()


## The biggest difference between a column's loose thickness and that of its
## layers, and whether any layer has less than nothing in it.
func _layer_error(t: Node3D) -> float:
	var worst := 0.0
	for i in t.verts_per_side * t.verts_per_side:
		if t._ground.Value("layers", i) == 0:
			continue
		var sum := Soil.empty()
		for k in range(int(t._ground.Value("layers", i)) + 1):
			var mix: Array[float] = t.layer_mix(i, k)
			for m in Soil.COUNT:
				sum[m] += mix[m]
				worst = maxf(worst, -mix[m])
		var thick := 0.0
		for m in Soil.COUNT:
			worst = maxf(worst, absf(sum[m] - t._ground.Value("loose_mat", i * 4 + m)))
			thick += sum[m] * (1.0 + Soil.SWELL[m] * (1.0 - t._ground.Value("compaction", i)))
		worst = maxf(worst, absf(thick - t._ground.Value("loose", i)))
	return worst


## Clay tipped on a sand heap, clump by clump and sliding at its own speed.
func _test_tipped_soil_stays_on_top() -> void:
	print("clay tipped on sand stays on top of it")
	var t := _make_terrain()
	t.set_physics_process(false)
	t.deposit(Vector3.ZERO, 0.5, 4.0, Soil.pure(Soil.SAND))
	t.settle_fully()
	var sand: PackedFloat32Array = t.read_all("height")
	var v0: float = t.soil_volume()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for k in 200:
		var p := Vector3(0.4 + rng.randf_range(-0.3, 0.3), 0.0, rng.randf_range(-0.3, 0.3))
		t.deposit(p, 0.17, 0.002, Soil.pure(Soil.CLAY))
		t._physics_process(1.0 / 60.0)
	t.settle_fully()
	var clay_cols := 0
	var on_top := 0
	var clean := 0
	var kept := 0
	for i in t.verts_per_side * t.verts_per_side:
		var clay: float = t._ground.Value("loose_mat", i * 4 + Soil.CLAY)
		if clay < 0.08 or sand[i] < 0.08:
			continue
		clay_cols += 1
		var top: Array[float] = t.layer_mix(i, t._ground.Value("layers", i))
		on_top += 1 if top[Soil.CLAY] > 0.85 * Soil.total(top) else 0
		var low: Array[float] = t.layer_mix(i, 0)
		clean += 1 if low[Soil.SAND] > 0.95 * Soil.total(low) else 0
		# The sand hasn't risen: what is above it is the clay.
		kept += 1 if absf(t._ground.Value("height", i) - clay * (1.0 + Soil.SWELL[Soil.CLAY]) - sand[i]) < 0.06 else 0
	_check(clay_cols > 20, "clay lies on the sand (%d columns)" % clay_cols)
	_check(on_top > clay_cols * 0.95, "its surface is clay (%d)" % on_top)
	_check(clean > clay_cols * 0.95, "with clean sand under it (%d)" % clean)
	_check(kept > clay_cols * 0.9, "which is as high as it was (%d)" % kept)
	_check(t.surface_material_at(Vector3(0.4, 0, 0)) == Soil.CLAY, "it counts as clay ground")
	_check(absf(t.soil_volume() - v0 - 0.4 / (1.0 + Soil.SWELL[Soil.CLAY])) < 1e-3, "no soil lost or gained")
	_check(_layer_error(t) < 1e-4, "the layers add up (%.6f m)" % _layer_error(t))
	t.free()


func _test_layers_come_off_in_order() -> void:
	print("digging takes the top layer first")
	for packed: float in [0.0, 0.7]:
		var t := _make_terrain()
		t.set_physics_process(false)
		var at := Vector3.ZERO
		for m: int in [Soil.SAND, Soil.CLAY, Soil.TOPSOIL]:
			t.deposit(at, 1.5, 1.2, Soil.pure(m))
		var i: int = t._idx(32, 32)
		t._ground.Compact(i, packed)
		_check(t._ground.Value("layers", i) == 2, "three soils, three layers")
		var seen: Array[int] = []
		var took := Soil.empty()
		var had: Array[float] = t.layer_mix(i, 2)
		var mixed := 0
		while t._ground.Value("loose", i) > 0.02:
			var yields: float = t._ground.LooseYield(i, 0.02)
			var mix: Array[float] = t._amounts(t._ground.Remove(i, 0.02))
			if absf(Soil.total(mix) - yields) > 1e-5:
				_check(false, "digging gives what it says it will")
			for m in Soil.COUNT:
				took[m] += mix[m]
			var most := Soil.dominant(mix)
			if mix[most] < 0.99 * Soil.total(mix):
				mixed += 1
			elif seen.is_empty() or seen[-1] != most:
				seen.append(most)
		_check(seen == [Soil.TOPSOIL, Soil.CLAY, Soil.SAND], "topsoil, clay, then sand (%s)" % str(seen))
		_check(mixed <= 2, "mixed only where one gives way to the next (%d bites)" % mixed)
		var there: float = took[Soil.TOPSOIL] / (1.0 + Soil.SWELL[Soil.TOPSOIL])
		_check(absf(there - had[Soil.TOPSOIL]) < 1e-4, "and all of it")
		t.free()


func _test_layers_run_out() -> void:
	print("more layers than a column has room for")
	var t := _make_terrain()
	t.set_physics_process(false)
	var v0: float = t.soil_volume()
	var put := 0.0
	var i: int = t._idx(32, 32)
	for k in 12:
		var m: int = [Soil.SAND, Soil.CLAY, Soil.GRAVEL, Soil.TOPSOIL][k * 3 % 4]
		t.deposit(Vector3.ZERO, 1.0, 0.3, Soil.pure(m))
		put += 0.3 / (1.0 + Soil.SWELL[m])
		var top: Array[float] = t.layer_mix(i, t._ground.Value("layers", i))
		if top[m] < 0.99 * Soil.total(top):
			_check(false, "%s is on top" % Soil.NAMES[m])
	_check(t._ground.Value("layers", i) == t.LAYERS, "the last one is always on top")
	_check(_layer_error(t) < 1e-4, "the layers add up (%.6f m)" % _layer_error(t))
	t.settle_fully()
	_check(_layer_error(t) < 1e-4, "also once it has slid (%.6f m)" % _layer_error(t))
	_check(absf(t.soil_volume() - v0 - put) < 1e-3, "no soil lost or gained")
	t.free()


## A bucket of two soils, poured out as clumps.
func _test_mixed_loads_make_one_layer() -> void:
	print("a mixed load stays mixed")
	var t := _make_terrain()
	t.set_physics_process(false)
	t.deposit(Vector3.ZERO, 1.0, 1.0, Soil.pure(Soil.SAND))
	t.settle_fully()
	var clumps := SoilParticles.new()
	clumps.terrain_path = t.get_path()
	root.add_child(clumps)
	clumps.set_physics_process(false)
	var poured := Soil.empty()
	for k in 60:
		var some: Array[float] = [0.006, 0.004, 0.0, 0.0]
		clumps.spawn(Vector3(0.0, 1.5, 0.0), Vector3.ZERO, some, 0.3)
		for m in Soil.COUNT:
			poured[m] += some[m]
	_check(clumps._count == 420, "it is in %d clumps" % clumps._count)
	var air: Array[float] = clumps.in_flight()
	_check(absf(air[0] - poured[0]) < 1e-5 and absf(air[1] - poured[1]) < 1e-5, "that hold all of it")
	while clumps._count > 0:
		clumps._step(1.0 / 60.0)
		t._physics_process(1.0 / 60.0)
	t.settle_fully()
	var n := 0
	var same := 0
	for i in t.verts_per_side * t.verts_per_side:
		var top: Array[float] = t.layer_mix(i, t._ground.Value("layers", i))
		if t._ground.Value("layers", i) > 0 and Soil.total(top) > 0.05:
			n += 1
			same += 1 if absf(top[Soil.CLAY] / Soil.total(top) - 0.4 * 1.25 / (0.4 * 1.25 + 0.6 * 1.3)) < 0.06 else 0
	_check(n > 20 and same > n * 0.9, "it lies on the sand as one layer of that mix (%d of %d)" % [same, n])
	var lv: Array[float] = t.loose_volumes()
	_check(absf(lv[0] - poured[0]) < 1e-4 and absf(lv[1] - poured[1]) < 1e-4, "and all of it is there")
	clumps.free()
	t.free()


## Two spots edited every frame (blade in front, bucket behind) with only
## room for one chunk rebuild a frame: both must still be rebuilt promptly
## instead of the one nearer the camera hogging the budget.
func _test_chunk_rebuilds_dont_starve() -> void:
	print("chunk rebuilds don't starve")
	var t := _make_terrain()
	t.chunks.flush()
	var max_wait := 0
	var rebuilt_far := 0
	for frame in 20:
		t.deposit(Vector3(-3.0, 0.0, -3.0), 0.3, 0.001)
		t.deposit(Vector3(3.0, 0.0, 3.0), 0.3, 0.001)
		var far := 15  # chunk index of the (+3, +3) corner in a 4x4 grid
		var was: Mesh = t.chunks._chunks[far].mesh
		t.chunks.flush(0.0)  # a zero budget still rebuilds exactly one chunk
		if t.chunks._chunks[far].mesh != was:
			rebuilt_far += 1
		max_wait = maxi(max_wait, t.chunks.waiting().y)
	_check(max_wait <= 2, "oldest dirty chunk waited at most %d frames" % max_wait)
	_check(rebuilt_far >= 5, "far spot rebuilt %d times in 20 frames" % rebuilt_far)
	t.queue_free()
