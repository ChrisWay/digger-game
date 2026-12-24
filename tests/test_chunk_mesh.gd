extends SceneTree
## Headless check of the chunk meshes ChunkCore.cs builds: that they lie on the
## ground at every level of detail, face the right way, hang a skirt all round,
## and show the soil that is on top.
## Run:  godot --headless --path . -s res://tests/test_chunk_mesh.gd

const DigTerrainScript := preload("res://scripts/terrain/dig_terrain.gd")

var _ran := false
var _failures := 0


func _check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		_failures += 1


func _process(_d: float) -> bool:
	if _ran:
		return true
	_ran = true
	print("chunk meshes")
	var t = DigTerrainScript.new()
	t.cells = 64
	t.chunk_cells = 16
	root.add_child(t)
	_dig_and_tip(t)
	for step: int in t.chunks.LOD_STEPS:
		_check_shape(t, step)
	_check_soil(t)
	if _failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if _failures > 0 else 0)
	return true


## A pit through the strata, heaps on top of each other, and grass on a steep face.
func _dig_and_tip(t) -> void:
	var mix: Array[float] = []
	t.dig(Vector3(-2.0, 0, -2.0), 1.6, 3.0, INF, mix)
	for m: int in [Soil.SAND, Soil.CLAY, Soil.TOPSOIL, Soil.GRAVEL, Soil.CLAY]:
		t.deposit(Vector3(1.5, 0, 1.0), 1.2, 0.5, Soil.pure(m))
	t.deposit(Vector3(3.9, 0, -3.9), 0.8, 0.6, [1.0, 2.0, 0.0, 1.0] as Array[float])
	t.settle_fully()
	for z in range(50, 60):
		t._ground.SetValue("height", t._idx(10, z), t._ground.Value("height", t._idx(10, z)) + 1.0)


func _check_shape(t, step: int) -> void:
	var cpc: int = t.cells / t.chunk_cells
	var cv: int = t.chunk_cells / step + 1
	var off := 0.0      # how far a vertex is from the ground
	var turned := 0.0   # and a normal from the slope there
	var skirt := true
	var sizes := true
	for cz in cpc:
		for cx in cpc:
			var s: Array = t._ground.ChunkMesh(cz * cpc + cx, step, true)
			var verts: PackedVector3Array = s[0]
			for k in 4:
				sizes = sizes and s[k].size() == cv * cv + 4 * cv
			sizes = sizes and s[5].size() == cv * cv * 4 and s[6].size() == cv * cv * 2
			for lz in cv:
				for lx in cv:
					var x: int = cx * t.chunk_cells + lx * step
					var z: int = cz * t.chunk_cells + lz * step
					var at := Vector3((x - t.cells * 0.5) * t.cell_size, t._ground.Value("height", t._idx(x, z)),
							(z - t.cells * 0.5) * t.cell_size)
					off = maxf(off, verts[lz * cv + lx].distance_to(at))
					var along: float = t._ground.Value("height", t._idx(maxi(x - step, 0), z)) - t._ground.Value("height", t._idx(mini(x + step, t.cells), z))
					var down: float = t._ground.Value("height", t._idx(x, maxi(z - step, 0))) - t._ground.Value("height", t._idx(x, mini(z + step, t.cells)))
					turned = maxf(turned, s[1][lz * cv + lx].distance_to(
							Vector3(along, 2.0 * t.cell_size * step, down).normalized()))
			# The skirt hangs straight down from the edges, in the colours of the edge.
			for side in 4:
				for e in cv:
					var from: int = t.chunks._edge_vertex(side, e, cv)
					var k: int = cv * cv + side * cv + e
					var hang := verts[from] - verts[k]
					skirt = skirt and is_zero_approx(hang.x) and is_zero_approx(hang.z) and hang.y > 0.3 \
							and s[2][k] == s[2][from]
	_check(sizes, "every %d cells: the right number of everything" % step)
	_check(off < 1e-4 and turned < 1e-4, "on the ground and square to it (off by %.6f m, %.6f)" % [off, turned])
	_check(skirt, "with a skirt all round")


## What the ground looks like at column (x, z): its vertex colour, lumpiness and
## looseness, and the pixel of the same in the picture.
func _look(t, x: int, z: int) -> Dictionary:
	var c := Vector2i(x, z) / int(t.chunk_cells)
	var cv: int = t.chunk_cells + 1
	var s: Array = t._ground.ChunkMesh(c.y * int(t.cells / t.chunk_cells) + c.x, 1, true)
	var k: int = (z - c.y * t.chunk_cells) * cv + x - c.x * t.chunk_cells
	return {"colour": s[2][k], "lumps": s[3][k].x, "free": s[3][k].y, "spoil": s[4],
			"pixel": Color8(s[5][k * 4], s[5][k * 4 + 1], s[5][k * 4 + 2], s[5][k * 4 + 3])}


func _like(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.01 and absf(a.g - b.g) < 0.01 and absf(a.b - b.b) < 0.01


func _check_soil(t) -> void:
	var lawn := _look(t, 60, 60)
	_check(_like(lawn.colour, Soil.COLOR_SOLID[Soil.TOPSOIL]) and lawn.colour.a == 1.0, "untouched ground is grass")
	_check(_look(t, 9, 55).colour.a == 0.0, "but not on a steep face")
	# Set by hand, so what is on top is known exactly.
	var i: int = t._idx(50, 40)
	var put := func(pile: Array) -> void:
		t._ground.Remove(i, t._ground.Value("loose", i))
		for p: Array in pile:
			var add := Soil.empty()
			add[p[0]] = p[1]
			t._ground.Put(i, PackedFloat64Array(add))
	put.call([])
	var bare := _look(t, 50, 40)
	_check(_like(bare.colour, Soil.COLOR_SOLID[t._ground.NativeAt(i, t._ground.Value("orig", i) - 0.01)]) and bare.free == 0.0,
			"bare ground shows what it is made of")
	put.call([[Soil.SAND, 0.3], [Soil.CLAY, 0.2]])
	var clay := _look(t, 50, 40)
	_check(_like(clay.colour, Soil.COLOR_LOOSE[Soil.CLAY]) and is_equal_approx(clay.lumps, Soil.LUMPS[Soil.CLAY])
			and clay.free == 1.0 and clay.spoil, "clay tipped on sand hides it")
	_check(_like(clay.pixel, clay.colour), "and the picture has the same colour")
	put.call([[Soil.SAND, 0.3], [Soil.CLAY, 0.02]])
	var skim: Color = _look(t, 50, 40).colour
	var part: Color = Soil.COLOR_LOOSE[Soil.SAND].lerp(Soil.COLOR_LOOSE[Soil.CLAY], 0.02 / t.COVER_DEPTH)
	_check(_like(skim, part), "a skim of it only tints the sand")
	put.call([[Soil.SAND, 0.3]])
	t._ground.SetValue("compaction", i, 1.0)
	var rolled := _look(t, 50, 40)
	_check(rolled.free == 0.0 and rolled.colour.get_luminance() < Soil.COLOR_LOOSE[Soil.SAND].get_luminance() * 0.9,
			"rolled sand is darker and firm")
