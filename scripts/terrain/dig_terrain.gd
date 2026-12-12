class_name DigTerrain
extends Node3D
## Deformable heightfield terrain.
##
## The ground is a regular grid of columns. Each column stores its total
## surface height and how much of that is *loose* material (spoil, piles)
## sitting on top of *compacted* native ground.
##
## - Loose material slumps until no slope exceeds [member loose_repose_deg]
##   (the angle of repose, ~30-38 deg for dry soil / sand).
## - Compacted ground can stand much steeper ([member solid_repose_deg]), so a
##   freshly dug trench wall holds, but an over-steep wall collapses into
##   loose material which then slumps.
## - All operations conserve volume: what the bucket removes it can put back.
##
## Rendering is split into chunks so only the touched part of the mesh is
## rebuilt; collision is a single HeightMapShape3D fed from the same array.

signal terrain_changed

## Number of cells along each side. Vertices = cells + 1.
@export var cells: int = 384
## Size of one cell in metres.
@export var cell_size: float = 0.125
## Cells per render chunk (must divide [member cells]).
@export var chunk_cells: int = 32
## Angle of repose for loose material, degrees. GUESS: 34 is typical for dry
## loose earth; dry sand ~32-34, damp soil can go higher.
@export_range(5.0, 60.0) var loose_repose_deg: float = 34.0
## Steepest slope compacted ground holds before it collapses, degrees.
## GUESS: undisturbed clay-ish soil holds near-vertical for a while; 70 keeps
## trenches looking dug while still letting badly undercut walls fail.
@export_range(30.0, 89.0) var solid_repose_deg: float = 70.0
## Hard floor that cannot be dug through (metres, world Y).
@export var floor_height: float = -4.0
## Settling passes run per physics frame while material is still moving.
@export var settle_iterations_per_frame: int = 10
## Below this height change (m) a cell counts as at rest.
@export var settle_epsilon: float = 0.0005
## Random seed for the starting landscape.
@export var noise_seed: int = 1337
@export var terrain_material: Material

var verts_per_side: int
var height := PackedFloat32Array() ## total surface height per vertex
var loose := PackedFloat32Array()  ## loose material thickness per vertex
var grass := PackedByteArray()     ## 1 = untouched topsoil (drawn green)

var _tan_loose: float
var _tan_solid: float
var _active := Rect2i()        ## region still settling (empty = at rest)
var _dirty := Rect2i()         ## region whose mesh/collision needs rebuilding
var _chunks: Array[MeshInstance3D] = []
var _chunk_indices := PackedInt32Array()
var _collision_shape: HeightMapShape3D
var _body: StaticBody3D


func _ready() -> void:
	assert(cells % chunk_cells == 0, "chunk_cells must divide cells")
	verts_per_side = cells + 1
	_update_repose()
	_generate_initial()
	_build_nodes()
	_rebuild_all()


func _update_repose() -> void:
	_tan_loose = tan(deg_to_rad(loose_repose_deg))
	_tan_solid = tan(deg_to_rad(solid_repose_deg))


# --------------------------------------------------------------------------
# Public API
# --------------------------------------------------------------------------

## World-space XZ extent of the terrain (centered on this node).
func get_half_extent() -> float:
	return cells * cell_size * 0.5


## Total volume (m^3) of all material above the floor. Used by tests to check
## conservation.
func total_volume() -> float:
	var sum := 0.0
	for h in height:
		sum += h - floor_height
	return sum * cell_size * cell_size


## Surface height at a world position (bilinear).
func get_height_at(world_pos: Vector3) -> float:
	var g := _world_to_grid(world_pos)
	var x0 := clampi(int(floor(g.x)), 0, cells - 1)
	var z0 := clampi(int(floor(g.y)), 0, cells - 1)
	var fx := clampf(g.x - x0, 0.0, 1.0)
	var fz := clampf(g.y - z0, 0.0, 1.0)
	var h00 := height[_idx(x0, z0)]
	var h10 := height[_idx(x0 + 1, z0)]
	var h01 := height[_idx(x0, z0 + 1)]
	var h11 := height[_idx(x0 + 1, z0 + 1)]
	return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz) + global_position.y


## Removes up to [param depth] metres of material in a soft circle of
## [param radius] around [param world_pos], never more than [param max_volume]
## m^3. Loose material comes away first. Returns the volume removed.
func dig(world_pos: Vector3, radius: float, depth: float, max_volume: float = INF) -> float:
	var g := _world_to_grid(world_pos)
	var r_cells := radius / cell_size
	var rect := _circle_rect(g, r_cells)
	var cell_area := cell_size * cell_size
	# First pass: how much would we take at full strength?
	var want := 0.0
	var takes := {}
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var w := _falloff(Vector2(x, z).distance_to(g), r_cells)
			if w <= 0.0:
				continue
			var i := _idx(x, z)
			var t := minf(depth * w, height[i] - floor_height)
			if t > 0.0:
				takes[i] = t
				want += t * cell_area
	if want <= 0.0:
		return 0.0
	var k_scale := minf(1.0, max_volume / want)
	var removed := 0.0
	for i in takes:
		var t: float = takes[i] * k_scale
		height[i] -= t
		loose[i] = maxf(0.0, loose[i] - t)
		grass[i] = 0
		removed += t * cell_area
	_touch(rect)
	return removed


## Removes everything above a bowl whose lowest point is [param target_y]
## (world height) at [param world_pos], rising to the surface at
## [param radius]. This is how a bucket or blade edge cuts: material above the
## edge goes, material below stays. Never removes more than
## [param max_volume] m^3. Returns the volume removed and how much of it was
## compacted ground (useful for digging resistance) as Vector2(total, solid).
func carve(world_pos: Vector3, radius: float, target_y: float, max_volume: float = INF) -> Vector2:
	var g := _world_to_grid(world_pos)
	var r_cells := maxf(radius / cell_size, 0.75)
	var rect := _circle_rect(g, r_cells)
	var cell_area := cell_size * cell_size
	var local_target := target_y - global_position.y
	var takes := {}
	var want := 0.0
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var d := Vector2(x, z).distance_to(g) / r_cells
			if d >= 1.0:
				continue
			var i := _idx(x, z)
			var limit := maxf(local_target + d * d * radius, floor_height)
			var t := height[i] - limit
			if t > 0.0:
				takes[i] = t
				want += t * cell_area
	if want <= 0.0:
		return Vector2.ZERO
	var k_scale := minf(1.0, max_volume / want)
	var removed := 0.0
	var solid := 0.0
	for i in takes:
		var t: float = takes[i] * k_scale
		var from_loose := minf(t, loose[i])
		height[i] -= t
		loose[i] -= from_loose
		grass[i] = 0
		removed += t * cell_area
		solid += (t - from_loose) * cell_area
	_touch(rect)
	return Vector2(removed, solid)


## Drops [param volume] m^3 of loose material in a soft mound of
## [param radius] around [param world_pos]. Returns the volume placed.
func deposit(world_pos: Vector3, radius: float, volume: float) -> float:
	if volume <= 0.0:
		return 0.0
	var g := _world_to_grid(world_pos)
	var r_cells := maxf(radius / cell_size, 0.75)
	var rect := _circle_rect(g, r_cells)
	var weights := {}
	var total_w := 0.0
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var w := _falloff(Vector2(x, z).distance_to(g), r_cells)
			if w > 0.0:
				weights[_idx(x, z)] = w
				total_w += w
	if total_w <= 0.0:
		# Fell outside the map; drop it on the nearest cell instead.
		var cx := clampi(roundi(g.x), 0, cells)
		var cz := clampi(roundi(g.y), 0, cells)
		weights[_idx(cx, cz)] = 1.0
		total_w = 1.0
		rect = Rect2i(cx, cz, 1, 1)
	var h_total := volume / (cell_size * cell_size)
	for i in weights:
		var add: float = h_total * weights[i] / total_w
		height[i] += add
		loose[i] += add
		grass[i] = 0
	_touch(rect)
	return volume


## Runs settling until the terrain is at rest (or [param max_iterations]).
## Handy for tests and for loading; gameplay uses the per-frame budget.
func settle_fully(max_iterations: int = 10000) -> int:
	var n := 0
	while _active.has_area() and n < max_iterations:
		_settle_step()
		n += 1
	_flush_dirty()
	return n


func is_settling() -> bool:
	return _active.has_area()


## Regenerates the starting landscape.
func reset_terrain() -> void:
	_generate_initial()
	_active = Rect2i()
	_rebuild_all()


# --------------------------------------------------------------------------
# Simulation
# --------------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	_update_repose()
	for _n in settle_iterations_per_frame:
		if not _active.has_area():
			break
		_settle_step()
	_flush_dirty()


## One relaxation pass over the active region. Each pair of neighbouring
## columns (4-way plus diagonals) is checked once; any slope steeper than the
## allowed angle moves half the excess downhill, which conserves volume and
## converges without oscillating.
func _settle_step() -> void:
	var rect := _active
	var n := verts_per_side
	var d_axis := cell_size
	var d_diag := cell_size * sqrt(2.0)
	var lim_loose_axis := _tan_loose * d_axis
	var lim_loose_diag := _tan_loose * d_diag
	var lim_solid_axis := _tan_solid * d_axis
	var lim_solid_diag := _tan_solid * d_diag
	var minx := cells + 1
	var minz := cells + 1
	var maxx := -1
	var maxz := -1
	# Forward neighbour offsets: (+x), (+z), (+x+z), (-x+z)
	var offs := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(-1, 1)]
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var a := z * n + x
			for k in 4:
				var o: Vector2i = offs[k]
				var bx := x + o.x
				var bz := z + o.y
				if bx < 0 or bx > cells or bz > cells:
					continue
				var b := bz * n + bx
				var diag := k >= 2
				var hi := a
				var lo := b
				var diff := height[a] - height[b]
				if diff < 0.0:
					hi = b
					lo = a
					diff = -diff
				var lim_s := lim_solid_diag if diag else lim_solid_axis
				var lim_l := lim_loose_diag if diag else lim_loose_axis
				var moved := 0.0
				# Over-steep compacted ground breaks off and becomes loose. Only
				# the exposed compacted face counts: a loose pile sitting on flat
				# ground must not make the ground under it collapse.
				var face := height[hi] - loose[hi] - height[lo]
				if face > lim_s:
					var solid_hi := height[hi] - loose[hi] - floor_height
					var c := minf((face - lim_s) * 0.5, maxf(solid_hi, 0.0))
					if c > settle_epsilon:
						loose[hi] += c
						grass[hi] = 0
						moved = c
				# Loose material slides down to the angle of repose.
				if diff > lim_l and loose[hi] > 0.0:
					var m := minf((diff - lim_l) * 0.5, loose[hi])
					if m > 0.0:
						height[hi] -= m
						loose[hi] -= m
						height[lo] += m
						loose[lo] += m
						grass[lo] = 0
						moved = maxf(moved, m)
				if moved > settle_epsilon:
					minx = mini(minx, mini(x, bx))
					maxx = maxi(maxx, maxi(x, bx))
					minz = mini(minz, z)
					maxz = maxi(maxz, bz)
	if maxx < 0:
		_active = Rect2i()
		return
	var changed := Rect2i(minx, minz, maxx - minx + 1, maxz - minz + 1)
	_mark_dirty(changed)
	_active = _clip(changed.grow(1))


func _touch(rect: Rect2i) -> void:
	var r := _clip(rect.grow(1))
	_mark_dirty(r)
	_active = r if not _active.has_area() else _active.merge(r)
	terrain_changed.emit()


func _mark_dirty(rect: Rect2i) -> void:
	_dirty = rect if not _dirty.has_area() else _dirty.merge(rect)


# --------------------------------------------------------------------------
# Generation & rendering
# --------------------------------------------------------------------------

func _generate_initial() -> void:
	var n := verts_per_side
	height.resize(n * n)
	loose.resize(n * n)
	grass.resize(n * n)
	var noise := FastNoiseLite.new()
	noise.seed = noise_seed
	noise.frequency = 0.04
	noise.fractal_octaves = 4
	for z in n:
		for x in n:
			var i := z * n + x
			var wx := (x - cells * 0.5) * cell_size
			var wz := (z - cells * 0.5) * cell_size
			height[i] = noise.get_noise_2d(wx, wz) * 1.2
			loose[i] = 0.0
			grass[i] = 1


func _build_nodes() -> void:
	if terrain_material == null:
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.vertex_color_is_srgb = true
		mat.roughness = 0.95
		terrain_material = mat
	var cpc := cells / chunk_cells
	for cz in cpc:
		for cx in cpc:
			var mi := MeshInstance3D.new()
			mi.name = "Chunk_%d_%d" % [cx, cz]
			add_child(mi)
			_chunks.append(mi)
	# Shared index buffer: every chunk has the same topology.
	var cv := chunk_cells + 1
	_chunk_indices.resize(chunk_cells * chunk_cells * 6)
	var t := 0
	for z in chunk_cells:
		for x in chunk_cells:
			var i0 := z * cv + x
			var i1 := i0 + 1
			var i2 := i0 + cv
			var i3 := i2 + 1
			_chunk_indices[t] = i0; _chunk_indices[t + 1] = i1; _chunk_indices[t + 2] = i2
			_chunk_indices[t + 3] = i1; _chunk_indices[t + 4] = i3; _chunk_indices[t + 5] = i2
			t += 6
	_body = StaticBody3D.new()
	_body.name = "Collision"
	add_child(_body)
	var cs := CollisionShape3D.new()
	_collision_shape = HeightMapShape3D.new()
	_collision_shape.map_width = verts_per_side
	_collision_shape.map_depth = verts_per_side
	cs.shape = _collision_shape
	# HeightMapShape3D uses 1 unit per sample; scale XZ to the cell size.
	# (Godot explicitly supports non-uniform XZ scale for heightmap shapes.)
	cs.scale = Vector3(cell_size, 1.0, cell_size)
	_body.add_child(cs)


func _rebuild_all() -> void:
	_dirty = Rect2i(0, 0, verts_per_side, verts_per_side)
	_flush_dirty()


func _flush_dirty() -> void:
	if not _dirty.has_area():
		return
	var cpc := cells / chunk_cells
	# Normals depend on neighbours, so widen by one when picking chunks.
	var r := _dirty.grow(1)
	var c0x := clampi(r.position.x / chunk_cells, 0, cpc - 1)
	var c0z := clampi(r.position.y / chunk_cells, 0, cpc - 1)
	var c1x := clampi((r.end.x - 1) / chunk_cells, 0, cpc - 1)
	var c1z := clampi((r.end.y - 1) / chunk_cells, 0, cpc - 1)
	for cz in range(c0z, c1z + 1):
		for cx in range(c0x, c1x + 1):
			_build_chunk(cx, cz)
	_collision_shape.map_data = height
	_dirty = Rect2i()


func _build_chunk(cx: int, cz: int) -> void:
	var cv := chunk_cells + 1
	var count := cv * cv
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	verts.resize(count)
	normals.resize(count)
	colors.resize(count)
	var n := verts_per_side
	var half := cells * 0.5
	var grass_col := Color(0.2, 0.33, 0.12)
	var soil_col := Color(0.36, 0.25, 0.16)
	var loose_col := Color(0.55, 0.41, 0.27)
	var deep_col := Color(0.42, 0.33, 0.24)
	var k := 0
	for lz in cv:
		var z := cz * chunk_cells + lz
		for lx in cv:
			var x := cx * chunk_cells + lx
			var i := z * n + x
			var h := height[i]
			verts[k] = Vector3((x - half) * cell_size, h, (z - half) * cell_size)
			var hl := height[z * n + maxi(x - 1, 0)]
			var hr := height[z * n + mini(x + 1, cells)]
			var hd := height[maxi(z - 1, 0) * n + x]
			var hu := height[mini(z + 1, cells) * n + x]
			var nrm := Vector3(hl - hr, 2.0 * cell_size, hd - hu).normalized()
			normals[k] = nrm
			var col: Color
			if grass[i] == 1 and nrm.y > 0.8:
				col = grass_col
			else:
				# Darker, redder soil the deeper below the original surface.
				col = soil_col.lerp(deep_col, clampf(-h * 0.25, 0.0, 1.0))
				col = col.lerp(loose_col, clampf(loose[i] / 0.15, 0.0, 1.0))
			# Per-vertex jitter so flat ground doesn't look like plastic.
			var jitter := float(((x * 73856093) ^ (z * 19349663)) & 1023) / 1023.0
			colors[k] = col.darkened(jitter * 0.07)
			k += 1
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = _chunk_indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, terrain_material)
	_chunks[cz * (cells / chunk_cells) + cx].mesh = mesh


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

func _idx(x: int, z: int) -> int:
	return z * verts_per_side + x


func _world_to_grid(world_pos: Vector3) -> Vector2:
	var local := to_local(world_pos)
	return Vector2(local.x / cell_size + cells * 0.5, local.z / cell_size + cells * 0.5)


func _circle_rect(center: Vector2, r_cells: float) -> Rect2i:
	var r := int(ceil(r_cells))
	var rect := Rect2i(int(floor(center.x)) - r, int(floor(center.y)) - r, 2 * r + 2, 2 * r + 2)
	return _clip(rect)


func _clip(rect: Rect2i) -> Rect2i:
	return rect.intersection(Rect2i(0, 0, verts_per_side, verts_per_side))


## Smooth bump: 1 at the centre, 0 at the radius.
func _falloff(dist: float, radius: float) -> float:
	if dist >= radius:
		return 0.0
	var t := dist / radius
	return (1.0 - t * t) * (1.0 - t * t)
