extends SceneTree
## Checks how DigTerrain hands ground to the C# solver and takes it back: settling
## through the small windows it cuts out of its arrays has to give the same
## ground as settling the whole site at once. The solver itself is
## checked by tests/csharp.
## Run:  godot --headless --path . -s res://tests/test_native_bridge.gd

const DigTerrainScript := preload("res://scripts/terrain/dig_terrain.gd")


## Gives the solver its whole arrays instead of a window, and puts every number
## that changed back itself.
class WholeSite extends DigTerrain:
	func _settle(max_passes: int, dt: float = 0.0) -> int:
		var all := Rect2i(0, 0, verts_per_side, verts_per_side)
		var r: Array = _solver.Run(all, _active, max_passes, dt, _slide_clock, height, loose, loose_mat, compaction,
				_tan_cell, grass, orig, sand_mask, layers, layer_mat)
		_active = r[0]
		var into := ["height", "loose", "loose_mat", "compaction", "_tan_cell", "grass", "layers", "layer_mat"]
		for a in into.size():
			var now: Variant = get(into[a])
			for k in r[4 + a * 2].size():
				now[r[4 + a * 2][k]] = r[5 + a * 2][k]
			set(into[a], now)
		_mark_dirty(r[1])
		return r[2]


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


func _add(t) -> Node:
	t.cells = 64
	t.chunk_cells = 16
	# No time limit, so both do the same passes however busy the computer is.
	t.settle_budget_ms = 1000.0
	root.add_child(t)
	_scenario(t)
	return t


func _process(_d: float) -> bool:
	if _ran:
		return true
	_ran = true
	print("C# bridge: windows in, results back")
	var whole = _add(WholeSite.new())
	var t = _add(DigTerrainScript.new())
	var v0: float = t.soil_volume()
	var before: PackedFloat32Array = t.height.duplicate()
	# A few frames through the per-frame path, then the rest in one go.
	for k in 5:
		whole._physics_process(0.016)
		t._physics_process(0.016)
	_check(t.is_settling(), "still sliding after 5 frames")
	whole.settle_fully()
	t.settle_fully()
	var moved := 0
	for i in before.size():
		moved += 1 if absf(t.height[i] - before[i]) > 0.01 else 0
	_check(moved > 500, "the ground moved (%d columns)" % moved)
	for a: String in ["height", "loose", "loose_mat", "compaction", "_tan_cell"]:
		var worst := 0.0
		var x: PackedFloat32Array = t.get(a)
		var y: PackedFloat32Array = whole.get(a)
		for i in x.size():
			worst = maxf(worst, absf(x[i] - y[i]))
		_check(worst < 1e-6, "same %s as settling the whole site at once (max difference %.7f)" % [a, worst])
	_check(t.grass == whole.grass, "and the same grass")
	var layered := 0
	var differ := 0
	for i in t.height.size():
		layered += 1 if t.layers[i] > 0 else 0
		var a: int = i * t.LAYERS * 4
		var b: int = a + t.layers[i] * 4
		if t.layers[i] != whole.layers[i] or t.layer_mat.slice(a, b) != whole.layer_mat.slice(a, b):
			differ += 1
	_check(layered > 50 and differ == 0, "and the same layers (%d of %d columns differ)" % [differ, layered])
	_check(absf(t.soil_volume() - v0) < 1e-4, "no soil lost or gained")
	_check(not t.is_settling(), "at rest")
	if _failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if _failures > 0 else 0)
	return true
