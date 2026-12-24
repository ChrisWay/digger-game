extends SceneTree
## Headless check that ChunkCore.cs builds the same ground as DigTerrain does in
## GDScript. There is only something to compare on a .NET build of Godot; on the
## standard build it passes without checking anything.
## Run:  godot --headless --path . -s res://tests/test_chunk_mesh.gd

const DigTerrainScript := preload("res://scripts/terrain/dig_terrain.gd")

var _ran := false
var _failures := 0


func _check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		_failures += 1


## Largest difference between two packed arrays of the same type.
func _worst(a: Variant, b: Variant) -> float:
	if a.size() != b.size():
		return INF
	var fa: PackedFloat32Array = a.to_byte_array().to_float32_array()
	var fb: PackedFloat32Array = b.to_byte_array().to_float32_array()
	var worst := 0.0
	for k in fa.size():
		worst = maxf(worst, absf(fa[k] - fb[k]))
	return worst


func _process(_d: float) -> bool:
	if _ran:
		return true
	_ran = true
	print("chunk meshes: C# vs GDScript")
	var t = DigTerrainScript.new()
	t.cells = 64
	t.chunk_cells = 16
	root.add_child(t)
	if not t.uses_native_solver():
		print("  not a .NET build: nothing to compare")
	else:
		_compare(t)
	if _failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if _failures > 0 else 0)
	return true


func _compare(t) -> void:
	# A pit through the strata, heaps on top of each other (more layers than
	# there is room for, and thin ones), rolled fill, and grass on a steep face.
	var mix: Array[float] = []
	t.dig(Vector3(-2.0, 0, -2.0), 1.6, 3.0, INF, mix)
	for m: int in [Soil.SAND, Soil.CLAY, Soil.TOPSOIL, Soil.GRAVEL, Soil.CLAY]:
		t.deposit(Vector3(1.5, 0, 1.0), 1.2, 0.5, Soil.pure(m))
	t.deposit(Vector3(1.5, 0, 1.0), 2.0, 0.1, Soil.pure(Soil.SAND))
	t.deposit(Vector3(3.9, 0, -3.9), 0.8, 0.6, [1.0, 2.0, 0.0, 1.0] as Array[float])
	t.settle_fully()
	for z in range(36, 44):
		for x in range(40, 48):
			if t.loose[t._idx(x, z)] > 0.0:
				t._compact(t._idx(x, z), 0.7)
	for z in range(50, 60):
		t.height[t._idx(10, z)] += 1.0
	var layered: int = t.layers.size() - t.layers.count(0)
	_check(layered > 50 and t.layers.has(t.LAYERS), "the ground has layers in it (%d columns)" % layered)
	var cpc: int = t.cells / t.chunk_cells
	for step: int in t.LOD_STEPS:
		var worst := [0.0, 0.0, 0.0, 0.0]
		var pixels := 0
		var spoil := 0
		var agree := true
		for cz in cpc:
			for cx in cpc:
				var a: Array = t._chunk_surface(cx, cz, step, true)
				var b: Array = t._chunk_surface_native(cx, cz, step, true)
				for k in 4:
					worst[k] = maxf(worst[k], _worst(a[k], b[k]))
				agree = agree and a[4] == b[4] and a[5].size() == b[5].size() and a[6].size() == b[6].size()
				spoil += 1 if a[4] else 0
				for k in [5, 6]:
					for q in a[k].size():
						pixels = maxi(pixels, absi(a[k][q] - b[k][q]))
		_check(worst.max() < 1e-4, "every %d cells: same vertices, normals, colours and uvs (max difference %s)"
				% [step, String.num_scientific(worst.max())])
		_check(agree and spoil > 0 and pixels <= 1, "and the same pictures (max difference %d of 255)" % pixels)
