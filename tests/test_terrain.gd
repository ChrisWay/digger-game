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
	_test_pile_settles_to_repose()
	_test_trench_wall_holds()
	_test_undercut_wall_collapses()
	if _failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if _failures > 0 else 0)
	return false


func _make_terrain() -> Node3D:
	var t: Node3D = DigTerrainScript.new()
	t.cells = 64
	t.chunk_cells = 16
	root.add_child(t)
	# Flatten so slopes come only from what the test does.
	for i in t.height.size():
		t.height[i] = 0.0
		t.loose[i] = 0.0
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


func _test_pile_settles_to_repose() -> void:
	print("pile settles to angle of repose")
	var t := _make_terrain()
	t.deposit(Vector3.ZERO, 0.3, 3.0)  # tall spike of loose material
	var iters: int = t.settle_fully()
	var s := _max_slope_deg(t, true)
	_check(not t.is_settling(), "came to rest after %d passes" % iters)
	_check(s <= t.loose_repose_deg + 1.0, "max loose slope %.1f deg <= %.1f" % [s, t.loose_repose_deg])
	_check(s >= t.loose_repose_deg - 6.0, "pile is still a cone (%.1f deg), not flattened" % s)
	t.free()


func _test_trench_wall_holds() -> void:
	print("compacted trench walls stay steep")
	var t := _make_terrain()
	# Dig a 1 m deep box straight down without using the brush falloff.
	var n: int = t.verts_per_side
	for z in range(28, 36):
		for x in range(28, 36):
			t.height[z * n + x] = -1.0
	t._touch(Rect2i(28, 28, 8, 8))
	t.settle_fully()
	var wall := _max_slope_deg(t, false)
	_check(wall > t.loose_repose_deg + 5.0, "wall still %.1f deg (steeper than loose repose)" % wall)
	_check(wall <= t.solid_repose_deg + 1.0, "but no steeper than solid limit %.1f" % t.solid_repose_deg)
	t.free()


func _test_undercut_wall_collapses() -> void:
	print("over-steep compacted wall collapses")
	var t := _make_terrain()
	var n: int = t.verts_per_side
	# A 2 m tall vertical step of compacted ground.
	for z in n:
		for x in range(0, 32):
			t.height[z * n + x] = 2.0
	var v0: float = t.total_volume()
	t._touch(Rect2i(0, 0, n, n))
	t.settle_fully()
	var s := _max_slope_deg(t, false)
	var v1: float = t.total_volume()
	_check(s <= t.solid_repose_deg + 1.0, "step relaxed to %.1f deg" % s)
	_check(absf(v1 - v0) < 1e-3, "volume conserved during collapse")
	t.free()
