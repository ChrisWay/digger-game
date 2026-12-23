class_name WaterSurface
extends Node3D
## Draws the water in [SiteWater].
##
## The depths and flows go to the graphics card as textures, and flat tiles are
## bent to them there (water.gdshader), so script only has to say which tiles
## have water in. The surface carries on level into the bank, so where it meets
## the ground follows the ground's own shape.

const TILE_SIZE := SiteWater.TILE * SiteWater.CELL

var _water: SiteWater
var _material: ShaderMaterial
var _ground_material: ShaderMaterial
var _mesh: ArrayMesh
var _tiles := {}   ## tile -> its MeshInstance3D
var _spare: Array[MeshInstance3D] = []
var _textures := {}
var _frame := 0
var _rain := 0.0


func setup(water: SiteWater, terrain: DigTerrain) -> void:
	_water = water
	_ground_material = terrain.terrain_material as ShaderMaterial
	_material = ShaderMaterial.new()
	_material.shader = preload("res://shaders/water.gdshader")
	_material.set_shader_parameter("grain_tex", SoilLook.grain())
	_material.set_shader_parameter("cell", SiteWater.CELL)
	# Where column 0 is, relative to the terrain (m).
	var first := (water._centre() - water.cells * 0.5) * SiteWater.CELL
	_material.set_shader_parameter("first", first)
	if _ground_material:
		_ground_material.set_shader_parameter("water_first", first)
		_ground_material.set_shader_parameter("water_size", water.cells * SiteWater.CELL)
	_mesh = _grid(SiteWater.TILE)
	global_transform = terrain.global_transform
	refresh(true)


## Shows the water as it is now. [param all] also refreshes what rarely changes.
func refresh(all := false) -> void:
	if _water.is_dry() and _tiles.is_empty() and not all:
		return
	_frame += 1
	_send(&"depth_tex", _water.depth)
	if all or _water.bed_changed:
		_water.bed_changed = false
		_send(&"bed_tex", _water.bed)
	# The flow is only used for ripples, so it can lag a little.
	if all or _frame % 4 == 0:
		_send(&"flow_x_tex", _water.flow_x)
	elif _frame % 4 == 2:
		_send(&"flow_z_tex", _water.flow_z)
	_place_tiles()


func _process(delta: float) -> void:
	_rain = move_toward(_rain, 1.0 if _water.raining else 0.0, delta / 3.0)
	_material.set_shader_parameter("rain", _rain)


func _send(texture: StringName, data: PackedFloat32Array) -> void:
	var img := Image.create_from_data(_water.cells, _water.cells, false, Image.FORMAT_RF, data.to_byte_array())
	if _textures.has(texture):
		(_textures[texture] as ImageTexture).update(img)
		return
	_textures[texture] = ImageTexture.create_from_image(img)
	_material.set_shader_parameter(texture, _textures[texture])
	if texture == &"depth_tex" and _ground_material:
		_ground_material.set_shader_parameter("water_tex", _textures[texture])


## Puts a mesh on every tile with water in. A mesh reaches the first columns of
## the tiles after it, so those before a wet tile need one as well.
func _place_tiles() -> void:
	var side := _water.cells / SiteWater.TILE
	var want := {}
	for t: int in _water.wet_tiles():
		want[t] = true
		if t % side > 0:
			want[t - 1] = true
			if t >= side:
				want[t - side - 1] = true
		if t >= side:
			want[t - side] = true
	for t: int in _tiles.keys():
		if not want.has(t):
			_tiles[t].visible = false
			_spare.append(_tiles[t])
			_tiles.erase(t)
	for t: int in want:
		if _tiles.has(t):
			continue
		var mi: MeshInstance3D = _spare.pop_back() if not _spare.is_empty() else null
		if mi == null:
			mi = MeshInstance3D.new()
			mi.mesh = _mesh
			mi.material_override = _material
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			# The shader lifts it to the water, so the engine can't tell where it is.
			mi.custom_aabb = AABB(Vector3(0.0, -20.0, 0.0), Vector3(TILE_SIZE, 40.0, TILE_SIZE))
			add_child(mi)
		var corner := Vector2(t % side, t / side) * SiteWater.TILE
		var first: float = _material.get_shader_parameter("first")
		mi.position = Vector3(first + corner.x * SiteWater.CELL, 0.0, first + corner.y * SiteWater.CELL)
		mi.set_instance_shader_parameter("corner", corner)
		mi.visible = true
		_tiles[t] = mi


## A flat grid with one square per water column, in metres.
func _grid(n: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var idx := PackedInt32Array()
	for z in n + 1:
		for x in n + 1:
			verts.append(Vector3(x, 0.0, z) * SiteWater.CELL)
			normals.append(Vector3.UP)
			if x < n and z < n:
				var i := z * (n + 1) + x
				idx.append_array([i, i + 1, i + n + 1, i + 1, i + n + 2, i + n + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
