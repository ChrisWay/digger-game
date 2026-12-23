extends SceneTree
## Checks DigTerrain's side of the C# solver bridge (cutting windows out of
## the arrays and copying the results back) on the standard build, using a
## stand-in solver written in GDScript that obeys the same contract as
## SettleSolver.cs. The C# maths itself is checked by tests/csharp.
## Run:  godot --headless --path . -s res://tests/test_native_bridge.gd

const DigTerrainScript := preload("res://scripts/terrain/dig_terrain.gd")


## Same interface as SettleSolver.cs; settles the window with the GDScript
## algorithm on a scratch terrain.
class MockSolver:
	var scratch
	var source
	var calls := 0

	func _init(template) -> void:
		source = template
		scratch = DigTerrainScript.new()
		scratch.cells = template.cells
		scratch.cell_size = template.cell_size
		scratch.verts_per_side = template.verts_per_side
		var n: int = template.verts_per_side
		for a in ["height", "loose", "compaction", "orig", "_tan_cell"]:
			var arr := PackedFloat32Array()
			arr.resize(n * n)
			scratch.set(a, arr)
		scratch.loose_mat.resize(n * n * 4)
		scratch.layers.resize(n * n)
		scratch.layer_mat.resize(n * n * scratch.LAYERS * 4)
		scratch.grass.resize(n * n)
		scratch.sand_mask.resize(n * n)
		scratch._slide_speed.resize(n * n)
		scratch._slide_stamp.resize(n * n)
		scratch._slide_stamp.fill(-1000)
		scratch.moisture = template.moisture
		scratch._update_repose()

	func Configure(_a, _b, _c, _d, _e, _f, _g, _h, _i, _j, _k, _l, _m, _n) -> void:
		pass

	func Run(win: Rect2i, active: Rect2i, max_passes: int, dt: float, clock: int, h, l, m, c, t, g, o, s, ln,
			lm) -> Array:
		calls += 1
		var per: int = scratch.LAYERS * 4
		if lm.is_empty():
			lm.resize(ln.size() * per)
		# Same repose angles as the terrain (Configure's job in C#).
		scratch._tan_loose = source._tan_loose.duplicate()
		scratch._tan_solid = source._tan_solid.duplicate()
		scratch._tan_solid_min = source._tan_solid_min
		var n: int = scratch.verts_per_side
		var w := win.size.x
		for z in win.size.y:
			for x in w:
				var i := (win.position.y + z) * n + win.position.x + x
				var k := z * w + x
				scratch.height[i] = h[k]
				scratch.loose[i] = l[k]
				scratch.compaction[i] = c[k]
				scratch._tan_cell[i] = t[k]
				scratch.grass[i] = g[k]
				scratch.orig[i] = o[k]
				scratch.sand_mask[i] = s[k]
				for q in 4:
					scratch.loose_mat[i * 4 + q] = m[k * 4 + q]
				scratch.layers[i] = ln[k]
				for q in per:
					scratch.layer_mat[i * per + q] = lm[k * per + q]
		var edge: int = scratch.cells + 1
		var x0: int = 0 if win.position.x == 0 else win.position.x + 1
		var z0: int = 0 if win.position.y == 0 else win.position.y + 1
		var x1: int = edge if win.end.x == edge else win.end.x - 1
		var z1: int = edge if win.end.y == edge else win.end.y - 1
		scratch._active = active
		var passes := 0
		while passes < max_passes and scratch._active.has_area():
			var a: Rect2i = scratch._active
			if a.position.x < x0 or a.position.y < z0 or a.end.x > x1 or a.end.y > z1:
				break
			scratch._slide_clock = clock
			scratch._settle_step(dt, dt * max_passes)
			passes += 1
		var changed := PackedInt32Array()
		for z in win.size.y:
			for x in w:
				var i := (win.position.y + z) * n + win.position.x + x
				var k := z * w + x
				if h[k] != scratch.height[i] or l[k] != scratch.loose[i] or t[k] != scratch._tan_cell[i] \
						or c[k] != scratch.compaction[i] or g[k] != scratch.grass[i] \
						or m[k * 4] != scratch.loose_mat[i * 4] or m[k * 4 + 1] != scratch.loose_mat[i * 4 + 1] \
						or m[k * 4 + 2] != scratch.loose_mat[i * 4 + 2] or m[k * 4 + 3] != scratch.loose_mat[i * 4 + 3]:
					changed.append(k)
				elif ln[k] != scratch.layers[i] or lm.slice(k * per, k * per + ln[k] * 4) \
						!= scratch.layer_mat.slice(i * per, i * per + ln[k] * 4):
					changed.append(k)
				h[k] = scratch.height[i]
				l[k] = scratch.loose[i]
				c[k] = scratch.compaction[i]
				t[k] = scratch._tan_cell[i]
				g[k] = scratch.grass[i]
				for q in 4:
					m[k * 4 + q] = scratch.loose_mat[i * 4 + q]
				ln[k] = scratch.layers[i]
				for q in per:
					lm[k * per + q] = scratch.layer_mat[i * per + q]
		# Like SettleSolver.cs: the window indices of the cells that changed.
		return [h, l, m, c, t, g, scratch._active, win, passes, changed, ln, lm]


var _ran := false
var _failures := 0


func _check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		_failures += 1


func _scenario(t) -> void:
	t.moisture = 0.3
	var n: int = t.verts_per_side
	for z in range(10, 40):
		for x in range(30, 35):
			t.height[z * n + x] -= 2.2
	t._touch(Rect2i(29, 9, 7, 32))
	t.deposit(Vector3(-2.0, 0, -2.0), 0.4, 1.0, Soil.pure(Soil.SAND))
	t.deposit(Vector3(-3.3, 0, 2.5), 0.4, 0.8, Soil.pure(Soil.CLAY))
	t.deposit(Vector3(-1.8, 0, -1.9), 0.4, 0.4, Soil.pure(Soil.CLAY))
	t.deposit(Vector3(-1.8, 0, -2.1), 0.4, 0.2, Soil.pure(Soil.GRAVEL))


func _make() -> Node:
	var t = DigTerrainScript.new()
	t.cells = 64
	t.chunk_cells = 16
	root.add_child(t)
	return t


func _process(_d: float) -> bool:
	if _ran:
		return true
	_ran = true
	print("C# bridge: windows in, results back")
	var ref_t = _make()
	# Settled by the GDScript version, on a .NET build too.
	ref_t._solver = null
	ref_t._slide_speed.resize(ref_t.height.size())
	ref_t._slide_stamp.resize(ref_t.height.size())
	ref_t._slide_stamp.fill(-1000)
	_scenario(ref_t)
	var t = _make()
	# No time limits, so both do the same passes however busy the computer is.
	ref_t.settle_budget_ms = 1000.0
	t.settle_budget_ms = 1000.0
	var mock := MockSolver.new(t)
	t._solver = mock
	_scenario(t)
	var v0: float = t.soil_volume()
	# A few frames through the per-frame path, then the rest in one go.
	for k in 5:
		ref_t._physics_process(0.016)
		t._physics_process(0.016)
	ref_t.settle_fully()
	t.settle_fully()
	_check(mock.calls >= 2, "settled through the bridge (%d solver calls)" % mock.calls)
	var worst := 0.0
	for i in t.height.size():
		worst = maxf(worst, absf(t.height[i] - ref_t.height[i]))
		worst = maxf(worst, absf(t.loose[i] - ref_t.loose[i]))
	_check(worst < 1e-6, "same ground as settling directly (max difference %.7f m)" % worst)
	var layered := 0
	var differ := 0
	for i in t.height.size():
		layered += 1 if t.layers[i] > 0 else 0
		var a: int = i * t.LAYERS * 4
		var b: int = a + t.layers[i] * 4
		if t.layers[i] != ref_t.layers[i] or t.layer_mat.slice(a, b) != ref_t.layer_mat.slice(a, b):
			differ += 1
	_check(layered > 50 and differ == 0, "and the same layers (%d of %d columns differ)" % [differ, layered])
	_check(absf(t.soil_volume() - v0) < 1e-4, "no soil lost or gained")
	_check(not t.is_settling(), "at rest")
	if _failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if _failures > 0 else 0)
	return true
