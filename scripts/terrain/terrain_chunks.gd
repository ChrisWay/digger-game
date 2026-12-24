class_name TerrainChunks
extends Node3D
## Draws the ground of a [DigTerrain], and has its collision.
##
## It is split into square chunks, so only the part that has moved is rebuilt.
## Chunks far from the camera are drawn at lower detail, with skirts hiding the
## seams. Each chunk has its own HeightMapShape3D for collision. Their meshes are
## worked out in C# (ChunkCore.cs), which also knows which ones have changed.

const LOD_STEPS := [1, 2, 4, 8]
## Chunk rebuilds allowed per frame for detail changes (chunks where the ground
## has moved have their own budget).
const LOD_REBUILDS_PER_FRAME := 12

## Scattered over loose soil near the camera.
var clod_material: ShaderMaterial
## For the F3 overlay.
var stats_ms := 0.0   ## smoothed time per frame
var stats_rebuilt := 0

var _terrain: DigTerrain
var _ground: Object  ## Ground.cs
var _per_side: int
var _chunks: Array[MeshInstance3D] = []
var _lod := PackedInt32Array()  ## detail level each chunk is built at
var _lod_indices: Array[PackedInt32Array] = []
var _shapes: Array[HeightMapShape3D] = []
## The soil of each chunk near the camera, for the shaders: one layer a chunk.
var _soil_tex: Texture2DArray  ## colour, and grass cover in alpha
var _lump_tex: Texture2DArray  ## lumpiness and looseness (see [constant Soil.LUMPS])
var _height_tex: Texture2DArray
var _clods := {}  ## chunk index -> its MultiMeshInstance3D
var _clod_scatter: MultiMesh
var _lod_timer := 0.0
var _chunk_us := 0.0  ## smoothed time to rebuild one chunk


## Makes the chunks. They are built by the next [method flush].
func setup(terrain: DigTerrain, ground: Object) -> void:
	_terrain = terrain
	_ground = ground
	_per_side = terrain.cells / terrain.chunk_cells
	var body := StaticBody3D.new()
	body.name = "Collision"
	add_child(body)
	for c in _per_side * _per_side:
		var mi := MeshInstance3D.new()
		mi.name = "Chunk_%d_%d" % [c % _per_side, c / _per_side]
		add_child(mi)
		_chunks.append(mi)
		_lod.append(_desired_lod(c, Vector3.ZERO))
		# One heightmap per chunk, so digging only updates a small shape.
		# HeightMapShape3D is centred and uses 1 unit per sample, so it is
		# scaled to the cell size (Godot supports non-uniform XZ scale here).
		var cs := CollisionShape3D.new()
		var shape := HeightMapShape3D.new()
		shape.map_width = terrain.chunk_cells + 1
		shape.map_depth = terrain.chunk_cells + 1
		cs.shape = shape
		cs.scale = Vector3(terrain.cell_size, 1.0, terrain.cell_size)
		cs.position = _centre(c)
		body.add_child(cs)
		_shapes.append(shape)
	_make_soil_textures()
	for step: int in LOD_STEPS:
		_lod_indices.append(_grid_indices(terrain.chunk_cells / step))


func _process(delta: float) -> void:
	# Once per drawn frame, not per physics step: when the game is catching up it
	# runs several steps a frame, and only the last would ever be seen.
	var t0 := Time.get_ticks_usec()
	stats_rebuilt = flush(_terrain.mesh_budget_ms)
	stats_ms = lerpf(stats_ms, (Time.get_ticks_usec() - t0) / 1000.0, 0.1)
	_lod_timer -= delta
	if _lod_timer <= 0.0:
		_lod_timer = 0.2
		_update_lods()


## Rebuilds the meshes and collision of chunks where the ground has changed since
## the last call. With a [param budget_ms], those waiting longest and then those
## nearest the camera go first, and any left over when the time is up are done on
## later frames. Returns how many were rebuilt.
func flush(budget_ms: float = -1.0) -> int:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var order: PackedInt32Array = _ground.ChunksToDraw(cam.global_position if cam else global_position)
	var t0 := Time.get_ticks_usec()
	var done := 0
	for c in order:
		var tc := Time.get_ticks_usec()
		# Don't start a chunk that would run past the budget (always do one).
		if budget_ms >= 0.0 and done > 0 and tc - t0 + _chunk_us > budget_ms * 1000.0:
			break
		var heights: PackedFloat32Array = _ground.ChunkHeights(c)
		_build(c, heights)
		_shapes[c].map_data = heights
		_ground.ChunkDrawn(c)
		done += 1
		_chunk_us = lerpf(_chunk_us, float(Time.get_ticks_usec() - tc), 0.3)
	return done


## How many chunks are waiting to be rebuilt, and for how many frames the first of
## them has been.
func waiting() -> Vector2i:
	return _ground.ChunksWaiting()


# --------------------------------------------------------------------------
# Detail
# --------------------------------------------------------------------------

## The middle of chunk [param c].
func _centre(c: int) -> Vector3:
	var side := _terrain.chunk_cells * _terrain.cell_size
	return Vector3(c % _per_side + 0.5, 0.0, c / _per_side + 0.5) * side - Vector3(1.0, 0.0, 1.0) * _terrain.get_half_extent()


func _desired_lod(c: int, cam: Vector3) -> int:
	var centre := _centre(c)
	var d := Vector2(centre.x - cam.x, centre.z - cam.z).length() - _terrain.chunk_cells * _terrain.cell_size * 0.7
	var lod := 0
	for t in _terrain.lod_distances:
		if d > t:
			lod += 1
	return mini(lod, LOD_STEPS.size() - 1)


## Rebuilds chunks whose detail level should change for the camera, nearest
## first, a few per frame.
func _update_lods() -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null:
		return
	var p := to_local(cam.global_position)
	var todo := []
	for c in _chunks.size():
		var want := _desired_lod(c, p)
		if want != _lod[c]:
			todo.append([want, c])
	todo.sort_custom(func(a, b): return a[0] < b[0])
	for k in mini(todo.size(), LOD_REBUILDS_PER_FRAME):
		_lod[todo[k][1]] = todo[k][0]
		_build(todo[k][1])


# --------------------------------------------------------------------------
# Building
# --------------------------------------------------------------------------

## Makes the mesh of chunk [param c]. [param heights] are those of its columns, if
## they are at hand: they are only needed where there is spoil near the camera.
func _build(c: int, heights := PackedFloat32Array()) -> void:
	var near := _lod[c] == 0 and _soil_tex != null
	var made: Array = _ground.ChunkMesh(c, LOD_STEPS[_lod[c]], near)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = made[0]
	arrays[Mesh.ARRAY_NORMAL] = made[1]
	arrays[Mesh.ARRAY_COLOR] = made[2]
	arrays[Mesh.ARRAY_TEX_UV] = made[3]
	arrays[Mesh.ARRAY_INDEX] = _lod_indices[_lod[c]]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _terrain.terrain_material)
	var spoil: bool = made[4]
	_chunks[c].set_instance_shader_parameter("layer", c if near else -1)
	if _clods.has(c):
		_clods[c].visible = near and spoil
	if near:
		_update_soil_textures(c, made[5], made[6], spoil, heights)
	_chunks[c].mesh = mesh
	# Only full-detail chunks near the camera cast shadows: gentle distant
	# ground barely shows them, and each caster costs a draw per cascade.
	_chunks[c].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if _lod[c] == 0 \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## The triangles of a chunk of [param q] by [param q] squares: the grid plus a
## skirt that hangs down from its edges (both windings) to hide cracks where
## neighbours are drawn at a different detail.
func _grid_indices(q: int) -> PackedInt32Array:
	var cv := q + 1
	var idx := PackedInt32Array()
	for z in q:
		for x in q:
			var i0 := z * cv + x
			var i1 := i0 + 1
			var i2 := i0 + cv
			var i3 := i2 + 1
			idx.append_array([i0, i1, i2, i1, i3, i2])
	var base := cv * cv
	for side in 4:
		for k in q:
			var a := _edge_vertex(side, k, cv)
			var b := _edge_vertex(side, k + 1, cv)
			var sa := base + side * cv + k
			var sb := sa + 1
			idx.append_array([a, b, sa, b, sb, sa, a, sa, b, b, sa, sb])
	return idx


## Index of the k-th vertex along one edge of a chunk grid (cv per side).
func _edge_vertex(side: int, k: int, cv: int) -> int:
	match side:
		0: return k                       # z = 0
		1: return (cv - 1) * cv + k       # z = max
		2: return k * cv                  # x = 0
		_: return k * cv + cv - 1         # x = max


## Gives the shader the soil of a chunk near the camera as textures (see
## terrain.gdshader): [param soil] and [param lumps] are the bytes of the pictures.
## Chunks further away, at lower detail, only have it per vertex. If there is any
## [param spoil] in it, clods are scattered over that, at [param heights] (see
## [method _build]).
func _update_soil_textures(c: int, soil: PackedByteArray, lumps: PackedByteArray, spoil: bool,
		heights: PackedFloat32Array) -> void:
	var cv := _terrain.chunk_cells + 1
	_soil_tex.update_layer(Image.create_from_data(cv, cv, false, Image.FORMAT_RGBA8, soil), c)
	_lump_tex.update_layer(Image.create_from_data(cv, cv, false, Image.FORMAT_RG8, lumps), c)
	if not spoil or _terrain.clods_per_cell <= 0.0:
		return
	if heights.is_empty():
		heights = _ground.ChunkHeights(c)
	_height_tex.update_layer(Image.create_from_data(cv, cv, false, Image.FORMAT_RF, heights.to_byte_array()), c)
	if not _clods.has(c):
		_clods[c] = _add_clods(c)


## Lays the shared scatter of clods over chunk [param c].
func _add_clods(c: int) -> MultiMeshInstance3D:
	if _clod_scatter == null:
		var rng := RandomNumberGenerator.new()
		rng.seed = _terrain.noise_seed
		_clod_scatter = MultiMesh.new()
		_clod_scatter.transform_format = MultiMesh.TRANSFORM_3D
		_clod_scatter.use_custom_data = true
		_clod_scatter.mesh = SoilLook.clod_mesh()
		_clod_scatter.instance_count = int(_terrain.chunk_cells * _terrain.chunk_cells * _terrain.clods_per_cell)
		for k in _clod_scatter.instance_count:
			_clod_scatter.set_instance_transform(k, Transform3D.IDENTITY)
			_clod_scatter.set_instance_custom_data(k, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))
	var mi := MultiMeshInstance3D.new()
	mi.name = "Clods_%d" % c
	mi.multimesh = _clod_scatter
	mi.material_override = clod_material
	# Clods are too small for their own shadows to be worth drawing.
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var side := _terrain.chunk_cells * _terrain.cell_size
	mi.position = _centre(c) - Vector3(0.5, 0.0, 0.5) * side
	# The shader moves them, so the engine can't tell where they are.
	mi.custom_aabb = AABB(Vector3(0.0, _terrain.floor_height, 0.0),
			Vector3(side, 20.0 - _terrain.floor_height, side))
	add_child(mi)
	mi.set_instance_shader_parameter("layer", c)
	return mi


func _make_soil_textures() -> void:
	var mat := _terrain.terrain_material as ShaderMaterial
	if mat == null:
		return
	_soil_tex = _make_layers(Image.FORMAT_RGBA8)
	_lump_tex = _make_layers(Image.FORMAT_RG8)
	_height_tex = _make_layers(Image.FORMAT_RF)
	clod_material = ShaderMaterial.new()
	clod_material.shader = preload("res://shaders/clods.gdshader")
	clod_material.set_shader_parameter("height_tex", _height_tex)
	clod_material.set_shader_parameter("wetness", _terrain.moisture)
	for m: ShaderMaterial in [mat, clod_material]:
		m.set_shader_parameter("soil_tex", _soil_tex)
		m.set_shader_parameter("lump_tex", _lump_tex)
		m.set_shader_parameter("chunk_cells", float(_terrain.chunk_cells))
		m.set_shader_parameter("cell_size", _terrain.cell_size)
	for c in _chunks.size():
		_chunks[c].set_instance_shader_parameter("chunk_corner",
				Vector2(c % _per_side, c / _per_side) * _terrain.chunk_cells - Vector2.ONE * _terrain.cells * 0.5)


## A picture for each chunk, with a texel for each of its columns.
func _make_layers(format: Image.Format) -> Texture2DArray:
	var blank := Image.create(_terrain.chunk_cells + 1, _terrain.chunk_cells + 1, false, format)
	var pictures: Array[Image] = []
	pictures.resize(_chunks.size())
	pictures.fill(blank)
	var tex := Texture2DArray.new()
	tex.create_from_images(pictures)
	return tex
