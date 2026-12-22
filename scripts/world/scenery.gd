class_name Scenery
extends Node3D
## The site's surroundings and fixtures. Beyond the diggable area: the surrounding landscape out to the
## horizon (rising into hills, so the site no longer ends at a cliff), a
## stone access road to the gate, a site fence along the boundary, and
## trees. None of it is deformable. Heights come from
## [method DigTerrain.outside_height], so the ground meets the site's edge.
## On site: a welfare cabin by the gate and aggregate stockpiles (real loose
## material you can load), re-tipped by [method prepare_site] after a reset.

@export var terrain_path: NodePath
## How far the landscape reaches from the centre (m).
@export var radius := 900.0
## Where the access road leaves the site: +X side, at this Z (m).
@export var gate_z := 2.0
@export var gate_width := 9.0
@export var tree_count := 900
## Volume of each aggregate stockpile by the gate (m^3).
@export var stockpile_volume := 14.0

var _terrain: DigTerrain
## Fixtures nothing can go through (see [SolidBox]): the cabin and the fence.
var solids: Array[SolidBox] = []


func _ready() -> void:
	_terrain = get_node(terrain_path) as DigTerrain
	add_to_group(SolidBox.FIXED)
	_build_landscape()
	_build_fence()
	_build_trees()
	_build_cabin()
	prepare_site()


## Tips the aggregate stockpiles (on start and after a site reset).
func prepare_site() -> void:
	var half := _terrain.get_half_extent()
	var piles := [[Soil.GRAVEL, Vector3(half - 9.0, 0, gate_z + 12.0)],
			[Soil.SAND, Vector3(half - 9.0, 0, gate_z + 20.0)]]
	for p in piles:
		var w := _terrain.to_global(p[1])
		_terrain.deposit(w, 1.2, stockpile_volume, Soil.pure(p[0]))
	_terrain.settle_fully()


## A portable site cabin with a door and windows, on blocks.
func _build_cabin() -> void:
	var half := _terrain.get_half_extent()
	var root := Node3D.new()
	root.name = "Cabin"
	var c := Vector3(half - 6.0, 0, gate_z - 12.0)
	c.y = _terrain.get_height_at(_terrain.to_global(c)) - _terrain.global_position.y + 0.35
	root.position = c
	add_child(root)
	var wall := StandardMaterial3D.new()
	wall.albedo_color = Color(0.2, 0.42, 0.3)
	var trim := StandardMaterial3D.new()
	trim.albedo_color = Color(0.85, 0.85, 0.82)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.2, 0.3, 0.38)
	glass.metallic = 0.5
	glass.roughness = 0.1
	var block := StandardMaterial3D.new()
	block.albedo_color = Color(0.5, 0.5, 0.48)
	_cabin_box(root, Vector3(3.0, 2.6, 7.3), Vector3(0, 1.3, 0), wall)
	_cabin_box(root, Vector3(3.1, 0.12, 7.4), Vector3(0, 2.66, 0), trim)
	solids.append(SolidBox.new(root, Vector3(3.1, 3.1, 7.4), Vector3(0, 1.15, 0)).freeze())
	for z in [-2.4, 0.2, 2.4]:
		_cabin_box(root, Vector3(0.04, 0.9, 1.2), Vector3(-1.52, 1.6, z), glass)
	_cabin_box(root, Vector3(0.04, 2.0, 0.9), Vector3(-1.52, 1.0, -1.1), trim)  # door
	for z in [-3.2, 0.0, 3.2]:
		for x in [-1.2, 1.2]:
			_cabin_box(root, Vector3(0.4, 0.7, 0.4), Vector3(x, -0.3, z), block)
	_cabin_box(root, Vector3(1.0, 0.18, 1.0), Vector3(-2.0, 0.0, -1.1), block)  # step


func _cabin_box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)


func _h(x: float, z: float) -> float:
	return _terrain.outside_height(x, z) + _terrain.global_position.y


## Grid coordinates along one axis: 1 m apart near the site edge, spreading
## out towards the horizon.
func _axis(half: float) -> PackedFloat32Array:
	var pos := PackedFloat32Array()
	var x := half - 12.0
	var step := 1.0
	while x < radius:
		pos.append(x)
		if x >= half + 12.0:
			step = minf(step * 1.12, 60.0)
		x += step
	pos.append(radius)
	var out := PackedFloat32Array()
	for k in range(pos.size() - 1, -1, -1):
		out.append(-pos[k])
	# Coarse samples across the middle (hidden under the site anyway).
	var inner := half - 12.0
	var n_in := 8
	for k in range(1, n_in):
		out.append(-inner + 2.0 * inner * k / n_in)
	out.append_array(pos)
	return out


func _build_landscape() -> void:
	var half := _terrain.get_half_extent()
	var xs := _axis(half)
	var n := xs.size()
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	verts.resize(n * n)
	colors.resize(n * n)
	var tint := FastNoiseLite.new()
	tint.seed = 99
	tint.frequency = 0.01
	var grass := Color(0.2, 0.33, 0.12)
	var road := Color(0.42, 0.4, 0.36)
	for zi in n:
		var z := xs[zi]
		for xi in n:
			var x := xs[xi]
			var k := zi * n + xi
			var inside := absf(x) < half - 0.01 and absf(z) < half - 0.01
			# Under the site the landscape drops out of sight.
			var y := _h(x, z) - (3.0 if inside else 0.03)
			var col := grass.lerp(Color(0.28, 0.36, 0.14), tint.get_noise_2d(x, z) * 0.5 + 0.5)
			if x > half - 0.5 and absf(z - gate_z) < 3.2:
				col = road
			verts[k] = Vector3(x, y, z)
			colors[k] = col
	var idx := PackedInt32Array()
	for zi in n - 1:
		for xi in n - 1:
			var i0 := zi * n + xi
			# Skip quads entirely inside the site.
			if absf(xs[xi]) < half - 1.0 and absf(xs[xi + 1]) < half - 1.0 \
					and absf(xs[zi]) < half - 1.0 and absf(xs[zi + 1]) < half - 1.0:
				continue
			idx.append_array([i0, i0 + 1, i0 + n, i0 + 1, i0 + n + 1, i0 + n])
	var st := SurfaceTool.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = idx
	st.create_from_arrays(arrays)
	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, _terrain.terrain_material)
	var mi := MeshInstance3D.new()
	mi.name = "Landscape"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


## Temporary steel mesh fence panels on concrete feet, just inside the
## boundary, with a gap for the gate.
func _build_fence() -> void:
	var half := _terrain.get_half_extent() - 0.4
	var panel_w := 3.5
	var panels := []  # [centre, yaw]
	for side in 4:
		var count := int(ceil(half * 2.0 / panel_w))
		for k in count:
			var t := -half + (k + 0.5) * (half * 2.0 / count)
			var p: Vector3
			var yaw := 0.0
			match side:
				0: p = Vector3(t, 0, -half)
				1: p = Vector3(t, 0, half)
				2: p = Vector3(-half, 0, t); yaw = PI * 0.5
				_: p = Vector3(half, 0, t); yaw = PI * 0.5
			if side == 3 and absf(t - gate_z) < gate_width * 0.5:
				continue
			panels.append([p, yaw])
	var mesh_mat := StandardMaterial3D.new()
	mesh_mat.albedo_color = Color(0.62, 0.64, 0.66, 0.3)
	mesh_mat.metallic = 0.6
	mesh_mat.roughness = 0.4
	mesh_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var frame_mat := StandardMaterial3D.new()
	frame_mat.albedo_color = Color(0.7, 0.72, 0.74)
	frame_mat.metallic = 0.7
	var foot_mat := StandardMaterial3D.new()
	foot_mat.albedo_color = Color(0.55, 0.55, 0.53)
	var panel := BoxMesh.new()
	panel.size = Vector3(panel_w - 0.08, 1.9, 0.02)
	panel.material = mesh_mat
	var post := BoxMesh.new()
	post.size = Vector3(0.05, 2.0, 0.05)
	post.material = frame_mat
	var foot := BoxMesh.new()
	foot.size = Vector3(0.7, 0.14, 0.22)
	foot.material = foot_mat
	var mm_panel := _multimesh(panel, panels.size())
	var mm_post := _multimesh(post, panels.size())
	var mm_foot := _multimesh(foot, panels.size())
	for k in panels.size():
		var p: Vector3 = panels[k][0]
		var b := Basis(Vector3.UP, panels[k][1])
		var y := _terrain.get_height_at(_terrain.to_global(p)) - _terrain.global_position.y
		var c := Vector3(p.x, y, p.z)
		mm_panel.multimesh.set_instance_transform(k, Transform3D(b, c + Vector3(0, 1.05, 0)))
		solids.append(SolidBox.new(self, Vector3(panel_w, 2.0, 0.06), c + Vector3(0, 1.0, 0), b).freeze())
		var end := c + b * Vector3(panel_w * 0.5, 0, 0)
		end.y = _terrain.get_height_at(_terrain.to_global(end)) - _terrain.global_position.y
		mm_post.multimesh.set_instance_transform(k, Transform3D(b, end + Vector3(0, 1.0, 0)))
		mm_foot.multimesh.set_instance_transform(k, Transform3D(b, end + Vector3(0, 0.05, 0)))


func _multimesh(mesh: Mesh, count: int) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	add_child(mi)
	return mi


## Simple conifers and broadleaf trees scattered beyond the fence, thicker
## further out, kept off the road.
func _build_trees() -> void:
	var half := _terrain.get_half_extent()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var crown := CylinderMesh.new()
	crown.top_radius = 0.0
	crown.bottom_radius = 1.0
	crown.height = 1.0
	crown.radial_segments = 7
	crown.rings = 1
	var crown_mat := StandardMaterial3D.new()
	crown_mat.albedo_color = Color(0.13, 0.24, 0.1)
	crown_mat.roughness = 0.9
	crown.material = crown_mat
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.12
	trunk.bottom_radius = 0.18
	trunk.height = 1.0
	trunk.radial_segments = 5
	trunk.rings = 1
	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.3, 0.22, 0.15)
	trunk.material = trunk_mat
	var placed := []
	var tries := 0
	while placed.size() < tree_count and tries < tree_count * 20:
		tries += 1
		var x := rng.randf_range(-radius * 0.7, radius * 0.7)
		var z := rng.randf_range(-radius * 0.7, radius * 0.7)
		var out := maxf(absf(x) - half, absf(z) - half)
		if out < 8.0:
			continue
		if x > half and absf(z - gate_z) < 8.0:
			continue  # the road
		# Denser woodland away from the site.
		if rng.randf() > clampf(out / 150.0, 0.15, 1.0):
			continue
		placed.append(Vector3(x, _h(x, z), z))
	var mm_crown := _multimesh(crown, placed.size())
	var mm_trunk := _multimesh(trunk, placed.size())
	for k in placed.size():
		var p: Vector3 = placed[k]
		var tall := rng.randf_range(7.0, 15.0)
		var wide := tall * rng.randf_range(0.22, 0.32)
		mm_trunk.multimesh.set_instance_transform(k,
				Transform3D(Basis().scaled(Vector3(1.0, tall * 0.35, 1.0)), p + Vector3(0, tall * 0.17, 0)))
		mm_crown.multimesh.set_instance_transform(k,
				Transform3D(Basis().scaled(Vector3(wide, tall * 0.8, wide)), p + Vector3(0, tall * 0.6, 0)))
