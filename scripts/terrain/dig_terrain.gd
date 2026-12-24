class_name DigTerrain
extends Node3D
## Deformable heightfield terrain with several soil materials.
##
## The ground is a regular grid of columns. Each column stores its total
## surface height and how much of that is *loose* material (spoil, piles),
## broken down by material, sitting on top of *undisturbed* native ground.
##
## - Native ground is layered: topsoil over clay, with pockets of sand and
##   gravel deeper down (see [method material_at]). What you dig out depends
##   on how deep you go.
## - Loose material lies in layers, in the order it was tipped (see
##   [member layers]): clay on a sand heap stays on top of the sand.
## - Loose material slumps until no slope exceeds its angle of repose, which
##   depends on what it's made of (see [Soil]). Sand spreads wide and flat,
##   clay spoil stands steeper.
## - Undisturbed ground can stand much steeper (again per material), so a
##   trench in clay holds a near-vertical wall while one in sand caves in.
##   Over-steep faces collapse into loose material, which then slumps.
## - Dug soil takes up more room than it did in the ground (see
##   [constant Soil.SWELL]). Compacting it squeezes that room back out.
## - Slides take time: soil picks up speed as it goes (see
##   [member slide_accel]), so a pit caves in over a second or two.
## - All operations conserve the amount of soil per material (measured as the
##   room it takes up undisturbed, see [method soil_volume]).
##
## Rendering is split into chunks so only the touched part of the mesh is
## rebuilt. Chunks far from the camera are drawn at lower detail (with skirts
## hiding the seams). Each chunk has its own HeightMapShape3D for collision.

signal terrain_changed
## The ground in [param rect] (in vertices) has moved: dug, tipped on, pressed
## or slid.
signal ground_changed(rect: Rect2i)
## Loose soil is sliding at [param pos] (world space): it moved by [param drop]
## metres this frame. Only a few random spots on each slide are reported.
signal soil_slid(pos: Vector3, drop: float, material: int)

## Number of cells along each side. Vertices = cells + 1.
@export var cells: int = 384
## Size of one cell in metres.
@export var cell_size: float = 0.125
## Cells per render chunk (must divide [member cells]).
@export var chunk_cells: int = 32
## Scales every material's loose angle of repose (1 = values in [Soil]).
@export_range(0.5, 1.5) var repose_scale: float = 1.0
## How wet the ground is, 0 (dry) to 1 (saturated). Changes every
## material's angles of repose; see [Soil]. Set by the weather.
@export_range(0.0, 1.0) var moisture: float = 0.0:
	set(v):
		moisture = clampf(v, 0.0, 1.0)
		if terrain_material is ShaderMaterial:
			(terrain_material as ShaderMaterial).set_shader_parameter("wetness", moisture)
		if _clod_material:
			_clod_material.set_shader_parameter("wetness", moisture)
		if absf(moisture - _applied_moisture) >= 0.04 or (moisture != _applied_moisture and (moisture == 0.0 or moisture == 1.0)):
			_apply_moisture()
## Topsoil thickness, metres.
@export var topsoil_depth: float = 0.35
## Depth below the original surface where gravel starts, metres.
@export var gravel_depth: float = 2.2
## Sand pockets: depth range below the surface, metres.
@export var sand_top: float = 0.35
@export var sand_bottom: float = 1.8
## Hard floor that cannot be dug through (metres, world Y).
@export var floor_height: float = -4.0
## Time (ms) per physics frame spent re-checking slopes after the ground's
## wetness changes (rain soaking in, or drying out).
@export var moisture_budget_ms: float = 1.5
## Settling passes run per physics frame while material is still moving.
@export var settle_iterations_per_frame: int = 4
## How fast sliding soil picks up speed (m/s^2), the speed it starts at and the
## fastest it gets (m/s), and how thick a layer slides at once (m). GUESSES,
## tuned so a 1.7 m sand pit takes about a second and a half to cave in.
@export var slide_accel: float = 1.5
@export var slide_start: float = 0.15
@export var slide_max: float = 2.5
@export var slide_layer: float = 0.1
## Below this height change (m) a cell counts as at rest.
@export var settle_epsilon: float = 0.0005
## Deepest a track or tyre sinks into loose material, metres.
@export var sink_depth: float = 0.25
## Fully compacted fill stands at this fraction of the native material's
## steepest face (GUESS).
@export_range(0.5, 1.0) var compacted_strength: float = 0.85
## Tracks, tyres and rollers pack loose material about this deep (m): a
## thicker layer takes more passes, so fill is best rolled in thin lifts.
## GUESS.
@export var compact_reach: float = 0.4
## Random seed for the starting landscape.
@export var noise_seed: int = 1337
## Gentle large-scale relief across the site (m); the small bumps are 1.2 m.
@export var relief_height: float = 2.0
## On a .NET build of Godot (where the C# settling solver runs), use cells
## half the size: four times the columns for finer piles and trench walls.
## Ignored on the standard build.
@export var fine_cells: bool = false
## Time per physics frame settling may use (ms). When the moving soil needs
## more, it is worked out in fewer, coarser passes.
@export var settle_budget_ms: float = 4.0
## Time per drawn frame for rebuilding chunk meshes and collision (ms). Dirty
## chunks nearest the camera go first; the rest wait for the next frame.
@export var mesh_budget_ms: float = 3.0
## Camera distances (m) beyond which chunks drop to 1/2, 1/4 and 1/8 detail.
@export var lod_distances := PackedFloat32Array([24.0, 48.0, 96.0])
@export var terrain_material: Material
## Clods and stones scattered over loose soil near the camera, per grid cell.
## 0 turns them off.
@export_range(0.0, 4.0) var clods_per_cell: float = 1.5

## The water on site, if there is any to be had. Set by [SiteWater].
var water: SiteWater
## What has been driven over it. Set by [GroundMarks].
var marks: GroundMarks

var verts_per_side: int
var height := PackedFloat32Array() ## total surface height per vertex
var loose := PackedFloat32Array()  ## loose material thickness per vertex
## Loose material per vertex by material, [i * 4 + m], as the thickness it had
## in the ground. It takes up more room than that while loose:
## [code]loose[i][/code] is always the sum of
## [code]loose_mat[i * 4 + m] * (1 + SWELL[m] * (1 - compaction[i]))[/code].
var loose_mat := PackedFloat32Array()
## Layers of loose material in each column on top of the lowest one, 0 to
## [constant LAYERS]. What was tipped last is on top.
var layers := PackedByteArray()
## What each of those layers is made of, [(i * LAYERS + k) * 4 + m] with k = 0
## the lowest of them, measured like [member loose_mat]. That has the whole
## column, so the lowest layer is what is left of it after all of these. Only
## the first [code]layers[i][/code] of a column mean anything.
var layer_mat := PackedFloat32Array()
var grass := PackedByteArray()     ## 1 = untouched topsoil (drawn green)
## How well the loose material in each column has been rolled, 0..1.
## Compacted fill stands steeper, doesn't rut, and takes up no more room than
## it did in the ground.
var compaction := PackedFloat32Array()
var orig := PackedFloat32Array()   ## original surface height (for strata)
var sand_mask := PackedByteArray() ## 1 = this column has a sand pocket

var _tan_cell := PackedFloat32Array() ## loose repose tan per vertex (from its mix)
var _tan_loose: Array[float] = []
var _tan_solid: Array[float] = []
var _tan_solid_min := 0.0
var _applied_moisture := 0.0
var _moist_sweep := Rect2i()  ## region still to re-check after a moisture change
var _moist_row := 0
var _moist_again := false
var _disturbed := Rect2i()  ## everything touched since the last reset
var _saved := {}           ## the ground as of save_ground()
var _changed := {}         ## chunks that have changed since then
var _active := Rect2i()        ## region being settled now (empty = at rest)
## Other regions still settling. Far-apart work (a pit here, a spoil heap
## over there, rain loosening slopes all over the site) stays in separate
## rects instead of one rect spanning everything between them.
var _regions: Array[Rect2i] = []
var _chunks: Array[MeshInstance3D] = []
var _chunk_lod := PackedInt32Array()     ## detail level each chunk is built at
var _lod_indices: Array[PackedInt32Array] = []
var _chunk_shapes: Array[HeightMapShape3D] = []
var _body: StaticBody3D
## The soil of each chunk near the camera, for the shaders: one layer a chunk.
var _soil_tex: Texture2DArray  ## colour, and grass cover in alpha
var _lump_tex: Texture2DArray  ## lumpiness and looseness (see [constant Soil.LUMPS])
var _height_tex: Texture2DArray
var _clods := {}  ## chunk index -> its MultiMeshInstance3D
var _clod_scatter: MultiMesh
var _clod_material: ShaderMaterial
var _lod_timer := 0.0
var _noise: FastNoiseLite
var _relief: FastNoiseLite
## How fast the loose material in each column is sliding (m/s), and the frame
## it last moved. The C# solver keeps its own.
var _slide_speed := PackedFloat32Array()
var _slide_stamp := PackedInt32Array()
var _slide_clock := 0
var _cell_us := 0.4  ## smoothed time one settling pass takes per cell
var _settle_rest := 0     ## frames to go without settling
var _settle_owed := 0.0   ## time since the last settling (s)
var _settle_turns := 1    ## regions that got a turn then
## C# settling solver (SettleSolver.cs) when running on a .NET build, else null.
var _solver: Object = null
## The same, for building the chunks' meshes.
var _mesher: Object = null
## Smoothed timings for the F3 overlay.
var stats_settle_ms := 0.0
var stats_mesh_ms := 0.0
var stats_passes := 0
var stats_chunks := 0
var stats_wait := 0  ## frames the oldest waiting chunk has been queued
var stats_cells_copied := 0  ## cells copied back from the C# solver last call
var stats_moisture_ms := 0.0
var _chunk_us := 0.0  ## smoothed time to rebuild one chunk
var _pending := {}  ## chunk index -> frame it was first marked dirty
var _frame := 0

## Layers a column can have on top of its lowest one. When it needs more, the two
## that differ least are mixed. Keep in step with SettleCore.Layers (C#).
const LAYERS := 3
## A layer thinner than this (m) mixes with what lands on it, and soil whose mix
## differs less than LAYER_SAME (0 same, 1 nothing in common) from the layer it
## lands on becomes part of it. GUESSES. Keep in step with SettleCore (C#).
const LAYER_THIN := 0.04
const LAYER_SAME := 0.15
## The slope loose soil stands at depends on what is this close to the surface
## (m, as it was in the ground). Keep in step with SettleCore.SlopeDepth (C#).
const SLOPE_DEPTH := 0.1
## A layer this thick (m) hides the one below it.
const COVER_DEPTH := 0.05
const ROLL_WAYS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
		Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
const LOD_STEPS := [1, 2, 4, 8]
## Material that hasn't moved for this many frames starts from rest again.
const SLIDE_REST_FRAMES := 10
## Chunk rebuilds allowed per frame for detail changes (dirty chunks always
## rebuild at once).
const LOD_REBUILDS_PER_FRAME := 12


func _ready() -> void:
	assert(cells % chunk_cells == 0, "chunk_cells must divide cells")
	assert(chunk_cells % 8 == 0, "chunk_cells must be a multiple of 8 (detail levels)")
	_solver = _make_solver()
	print("Ground settling: %s" % ("C#" if _solver else "GDScript"))
	if _solver:
		_solver.ConfigureLook(PackedColorArray(Soil.COLOR_LOOSE), PackedColorArray(Soil.COLOR_SOLID),
				PackedFloat32Array(Soil.LUMPS), COVER_DEPTH)
		_mesher = _solver
	if _solver and fine_cells:
		cells *= 2
		cell_size *= 0.5
	verts_per_side = cells + 1
	_update_repose()
	_generate_initial()
	_build_nodes()
	_rebuild_all()


func _update_repose() -> void:
	_tan_loose.resize(Soil.COUNT)
	_tan_solid.resize(Soil.COUNT)
	_tan_solid_min = INF
	for m in Soil.COUNT:
		_tan_loose[m] = tan(deg_to_rad(Soil.loose_repose(m, moisture) * repose_scale))
		_tan_solid[m] = tan(deg_to_rad(Soil.solid_repose(m, moisture)))
		_tan_solid_min = minf(_tan_solid_min, _tan_solid[m])
	if _solver:
		_solver.Configure(PackedFloat32Array(_tan_loose), PackedFloat32Array(_tan_solid), compacted_strength,
				floor_height, settle_epsilon, cell_size, topsoil_depth, gravel_depth, sand_top, sand_bottom, cells,
				PackedFloat32Array(Soil.SWELL),
				PackedFloat32Array([slide_accel, slide_start, slide_max, slide_layer]), SLIDE_REST_FRAMES)


## Loads the C# settling solver if this is a .NET build of Godot.
func _make_solver() -> Object:
	if not ClassDB.class_exists("CSharpScript"):
		return null
	var script = load("res://scripts/terrain/SettleSolver.cs")
	if script == null or not script.can_instantiate():
		return null
	return script.new()


## The gentlest slope anything can stand at right now (loose, compacted or
## native): steeper pairs might move, gentler ones can't.
func _tan_floor() -> float:
	var t := minf(_tan_solid_min, _tan_solid_min * compacted_strength)
	for v in _tan_loose:
		t = minf(t, v)
	return t


## True when settling runs in C# (see SettleSolver.cs).
func uses_native_solver() -> bool:
	return _solver != null


## Native (undisturbed) material at height [param y] (terrain-local) in
## column [param i].
func material_at(i: int, y: float) -> int:
	var depth := orig[i] - y
	if depth < topsoil_depth:
		return Soil.TOPSOIL
	if depth > gravel_depth:
		return Soil.GRAVEL
	if sand_mask[i] == 1 and depth > sand_top and depth < sand_bottom:
		return Soil.SAND
	return Soil.CLAY


## Native material exposed at the surface of column at [param world_pos]
## (ignores loose material on top).
func surface_material_at(world_pos: Vector3) -> int:
	var g := _world_to_grid(world_pos)
	var i := _idx(clampi(roundi(g.x), 0, cells), clampi(roundi(g.y), 0, cells))
	if loose[i] > 0.03:
		return Soil.dominant(layer_mix(i, layers[i]))
	return material_at(i, height[i] - loose[i] - 0.01)


# --------------------------------------------------------------------------
# Public API
# --------------------------------------------------------------------------

## World-space XZ extent of the terrain (centered on this node).
func get_half_extent() -> float:
	return cells * cell_size * 0.5


## Total volume (m^3) under the surface, down to the floor. Digging makes this
## grow (soil bulks up) and compacting makes it shrink.
func total_volume() -> float:
	var sum := 0.0
	for h in height:
		sum += h - floor_height
	return sum * cell_size * cell_size


## Amount of soil above the floor, as the volume (m^3) it takes up undisturbed.
## Nothing on site changes this except taking soil away or bringing it in.
## Used by tests to check conservation; see also [method Soil.in_ground].
func soil_volume() -> float:
	var sum := 0.0
	for i in height.size():
		sum += height[i] - floor_height
		if loose[i] > 0.0:
			sum += loose_mat[i * 4] + loose_mat[i * 4 + 1] + loose_mat[i * 4 + 2] + loose_mat[i * 4 + 3] - loose[i]
	return sum * cell_size * cell_size


## What layer [param k] of the loose material in column [param i] is made of, as
## thicknesses in the ground: 0 is the lowest and [code]layers[i][/code] the one
## on top.
func layer_mix(i: int, k: int) -> Array[float]:
	var out := Soil.empty()
	if k > 0:
		var b := (i * LAYERS + k - 1) * 4
		for m in Soil.COUNT:
			out[m] = layer_mat[b + m]
		return out
	for m in Soil.COUNT:
		out[m] = loose_mat[i * 4 + m]
	for j in layers[i]:
		var b := (i * LAYERS + j) * 4
		for m in Soil.COUNT:
			out[m] -= layer_mat[b + m]
	for m in Soil.COUNT:
		out[m] = maxf(out[m], 0.0)  # rounding
	return out


## Surface height at a world position (bilinear). Outside the site it is the
## surrounding landscape (see [method outside_height]).
func get_height_at(world_pos: Vector3) -> float:
	var g := _world_to_grid(world_pos)
	if g.x < 0.0 or g.y < 0.0 or g.x > cells or g.y > cells:
		var lp := to_local(world_pos)
		return outside_height(lp.x, lp.z) + global_position.y
	var x0 := clampi(int(floor(g.x)), 0, cells - 1)
	var z0 := clampi(int(floor(g.y)), 0, cells - 1)
	var fx := clampf(g.x - x0, 0.0, 1.0)
	var fz := clampf(g.y - z0, 0.0, 1.0)
	var h00 := height[_idx(x0, z0)]
	var h10 := height[_idx(x0 + 1, z0)]
	var h01 := height[_idx(x0, z0 + 1)]
	var h11 := height[_idx(x0 + 1, z0 + 1)]
	return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz) + global_position.y


## Height a track or tyre settles to: loose material gives way under load,
## so it is pressed partly down into anything loose on top (up to
## [member sink_depth] metres). Native ground is firm.
func get_firm_height_at(world_pos: Vector3) -> float:
	var g := _world_to_grid(world_pos)
	var x0 := clampi(int(floor(g.x)), 0, cells - 1)
	var z0 := clampi(int(floor(g.y)), 0, cells - 1)
	var fx := clampf(g.x - x0, 0.0, 1.0)
	var fz := clampf(g.y - z0, 0.0, 1.0)
	var h00 := _firm(_idx(x0, z0))
	var h10 := _firm(_idx(x0 + 1, z0))
	var h01 := _firm(_idx(x0, z0 + 1))
	var h11 := _firm(_idx(x0 + 1, z0 + 1))
	return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz) + global_position.y


func _firm(i: int) -> float:
	return height[i] - minf(loose[i], sink_depth) * 0.75 * (1.0 - compaction[i])


## A track or tyre at [param world_pos] pressing loose material down to
## [param target_y]: what it displaces is shoved out to either side along
## [param side] (a horizontal unit vector), leaving a rut with raised edges.
## [param compact_amount] is added to the compaction of the fill it bears on
## (less where that is deeper than [member compact_reach]), which lowers it,
## and [param displace] is the share of the over-pressed material that gets
## shoved aside rather than squeezed in place (a smooth roller drum shoves
## very little). No spot loses more than [param most] metres. Native ground is
## not affected. Returns the volume displaced.
func press(world_pos: Vector3, radius: float, target_y: float, side: Vector3,
		compact_amount: float = 0.0, displace: float = 1.0, most: float = INF) -> float:
	var g := _world_to_grid(world_pos)
	var r_cells := maxf(radius / cell_size, 0.75)
	var rect := _circle_rect(g, r_cells)
	var local_target := target_y - global_position.y
	var mix: Array[float] = Soil.empty()
	var total := 0.0
	var any := false
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			if Vector2(x, z).distance_to(g) >= r_cells:
				continue
			var i := _idx(x, z)
			if loose[i] <= 1e-4:
				continue
			# Only cells the contact actually bears on get compacted.
			if compact_amount > 0.0 and compaction[i] < 1.0 and height[i] > local_target - 0.05:
				_compact(i, compaction[i] + compact_amount * minf(1.0, compact_reach / loose[i]))
				any = true
			# Rolled material carries the load instead of being shoved aside.
			var t := minf(minf(height[i] - local_target, loose[i]), most) * (1.0 - compaction[i]) * displace
			if t > 1e-4:
				total += _remove(i, t, mix).x
	if any or total > 0.0:
		_touch(rect)
	if total <= 0.0:
		return 0.0
	var off := side * (radius + cell_size * 2.0)
	deposit(world_pos + off, radius * 0.6, total * 0.5, mix)
	deposit(world_pos - off, radius * 0.6, total * 0.5, mix)
	return total


## Packs the loose material in column [param i] to compaction [param to] (0..1),
## squeezing out the room it gained when it was dug.
func _compact(i: int, to: float) -> void:
	to = clampf(to, 0.0, 1.0)
	var squeeze := (to - compaction[i]) * _spare_room(i)
	compaction[i] = to
	loose[i] -= squeeze
	height[i] -= squeeze
	_update_cell_tan(i)


## Extra thickness the loose material in column [param i] has when it is
## fully loose, over what it had in the ground.
func _spare_room(i: int) -> float:
	var w := 0.0
	for m in Soil.COUNT:
		w += loose_mat[i * 4 + m] * Soil.SWELL[m]
	return w


## How hard the ground is to cut at [param world_pos] (relative to dry
## undisturbed clay = 1). Above the bottom of the loose layer it is the loose
## spoil, which gets much stronger as it is compacted (a rolled pad digs
## almost like native ground); below it is the native material there.
func dig_strength_at(world_pos: Vector3) -> float:
	var g := _world_to_grid(world_pos)
	if g.x < 0.0 or g.y < 0.0 or g.x > cells or g.y > cells:
		return Soil.DIG_STRENGTH[Soil.CLAY]
	var i := _idx(clampi(roundi(g.x), 0, cells), clampi(roundi(g.y), 0, cells))
	var y := world_pos.y - global_position.y
	if y > height[i] - loose[i]:
		return lerpf(Soil.LOOSE_DIG_STRENGTH, 0.9, compaction[i])
	var m := material_at(i, y)
	return lerpf(Soil.DIG_STRENGTH[m], Soil.DIG_STRENGTH_WET[m], moisture)


## How well tracks (or [param tyres]) grip at [param world_pos]: the hardest they
## can push along the ground, as a share of the weight on them. Good on firm
## ground, poorer on loose spoil, worse when wet. From the usual coefficient of
## traction tables: tracks 0.9 on firm earth, 0.6 on loose earth and 0.7 on wet
## clay loam, tyres 0.55, 0.45 and 0.45.
func grip_at(world_pos: Vector3, tyres := false) -> float:
	var g := _world_to_grid(world_pos)
	var i := _idx(clampi(roundi(g.x), 0, cells), clampi(roundi(g.y), 0, cells))
	var spoil := clampf(loose[i] / 0.1, 0.0, 1.0) * (1.0 - compaction[i])
	if tyres:
		return lerpf(0.55, 0.45, spoil) * (1.0 - 0.18 * moisture)
	return lerpf(0.9, 0.6, spoil) * (1.0 - 0.22 * moisture)


## Mean compaction of loose material within [param radius] (for jobs/HUD).
func compaction_at(world_pos: Vector3) -> float:
	var g := _world_to_grid(world_pos)
	var i := _idx(clampi(roundi(g.x), 0, cells), clampi(roundi(g.y), 0, cells))
	return compaction[i] if loose[i] > 1e-4 else 0.0


## Removes up to [param depth] metres of material in a soft circle of
## [param radius] around [param world_pos], never more than [param max_volume]
## m^3. Loose material comes away first. Returns the volume removed, as loose
## soil (more than the hole it leaves in undisturbed ground); if
## [param out_mix] is a 4-element array, the loose volume of each material
## removed is added to it.
func dig(world_pos: Vector3, radius: float, depth: float, max_volume: float = INF,
		out_mix: Array[float] = []) -> float:
	var g := _world_to_grid(world_pos)
	var r_cells := radius / cell_size
	var rect := _circle_rect(g, r_cells)
	var cell_area := cell_size * cell_size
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
				want += _loose_yield(i, t) * cell_area
	if want <= 0.0:
		return 0.0
	var k_scale := minf(1.0, max_volume / want)
	var removed := 0.0
	for i in takes:
		removed += _remove(i, takes[i] * k_scale, out_mix).x
	_touch(rect)
	return removed


## Removes everything above a bowl whose lowest point is [param target_y]
## (world height) at [param world_pos], rising to the surface at
## [param radius]. This is how a bucket or blade edge cuts: material above the
## edge goes, material below stays. Never removes more than
## [param max_volume] m^3. Returns the loose volume removed (see [method dig])
## and how much of it came from undisturbed ground (useful for digging
## resistance) as Vector2(total, solid).
func carve(world_pos: Vector3, radius: float, target_y: float, max_volume: float = INF,
		out_mix: Array[float] = []) -> Vector2:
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
				want += _loose_yield(i, t) * cell_area
	if want <= 0.0:
		return Vector2.ZERO
	var k_scale := minf(1.0, max_volume / want)
	var result := Vector2.ZERO
	for i in takes:
		result += _remove(i, takes[i] * k_scale, out_mix)
	_touch(rect)
	return result


## Thickness of loose soil that taking [param t] metres off the top of column
## [param i] gives.
func _loose_yield(i: int, t: float) -> float:
	var from_loose := minf(t, loose[i])
	var out := 0.0
	if from_loose > 0.0 and compaction[i] <= 0.0:
		out = from_loose
	elif from_loose > 0.0:
		var left := from_loose
		for k in range(layers[i], -1, -1):
			var mix := layer_mix(i, k)
			var thick := 0.0
			var bulked := 0.0
			for m in Soil.COUNT:
				thick += mix[m] * (1.0 + Soil.SWELL[m] * (1.0 - compaction[i]))
				bulked += mix[m] * (1.0 + Soil.SWELL[m])
			if thick >= left:
				out += bulked * left / thick
				break
			out += bulked
			left -= thick
	var from_solid := t - from_loose
	if from_solid > 0.0:
		var m := material_at(i, height[i] - from_loose - from_solid * 0.5)
		out += from_solid * (1.0 + Soil.SWELL[m])
	return out


## Takes [param t] metres off the top of column [param i]: loose first, layer by
## layer, then native ground. Returns Vector2(volume,
## native part of it) and adds per-material volumes into [param out_mix], all
## as loose soil.
func _remove(i: int, t: float, out_mix: Array[float]) -> Vector2:
	var cell_area := cell_size * cell_size
	var track := out_mix.size() == Soil.COUNT
	var from_loose := minf(t, loose[i])
	var out := 0.0
	var out_solid := 0.0
	if from_loose > 0.0:
		var taken := Soil.empty()
		_take_top(i, from_loose, taken)
		for m in Soil.COUNT:
			var take := taken[m] * (1.0 + Soil.SWELL[m])
			out += take
			if track:
				out_mix[m] += take * cell_area
		loose[i] -= from_loose
		if loose[i] <= 1e-6:
			compaction[i] = 0.0
			layers[i] = 0
	var from_solid := t - from_loose
	if from_solid > 0.0:
		var top := height[i] - from_loose
		var m := material_at(i, top - from_solid * 0.5)
		out_solid = from_solid * (1.0 + Soil.SWELL[m])
		out += out_solid
		if track:
			out_mix[m] += out_solid * cell_area
	height[i] -= t
	grass[i] = 0
	_update_cell_tan(i)
	return Vector2(out * cell_area, out_solid * cell_area)


## Where a clump that lands at [param world_pos] comes to rest: it rolls down
## anything steeper than 45 degrees, for up to [param steps] cells. Slides take
## time, so without this soil poured on one spot stood up in a spike, and soil
## spilled down a hole landed on top of its side.
func roll(world_pos: Vector3, steps := 6) -> Vector3:
	var g := _world_to_grid(world_pos)
	var x := clampi(roundi(g.x), 0, cells)
	var z := clampi(roundi(g.y), 0, cells)
	var rolled := Vector2i.ZERO
	for k in steps:
		var best := Vector2i.ZERO
		var steepest := 1.0
		var h := height[_idx(x, z)]
		for d: Vector2i in ROLL_WAYS:
			var nx := x + d.x
			var nz := z + d.y
			if nx < 0 or nz < 0 or nx > cells or nz > cells:
				continue
			var steep := (h - height[_idx(nx, nz)]) / (cell_size * d.length())
			if steep > steepest:
				steepest = steep
				best = d
		if best == Vector2i.ZERO:
			break
		x += best.x
		z += best.y
		rolled += best
	if rolled == Vector2i.ZERO:
		return world_pos
	return Vector3(world_pos.x + rolled.x * cell_size, height[_idx(x, z)] + global_position.y,
			world_pos.z + rolled.y * cell_size)


## Drops [param volume] m^3 of loose material in a soft mound of
## [param radius] around [param world_pos]. [param mix] gives the share of
## each material (any scale; defaults to topsoil). Returns the volume placed.
func deposit(world_pos: Vector3, radius: float, volume: float, mix: Array[float] = []) -> float:
	if volume <= 0.0:
		return 0.0
	var fr: Array[float] = Soil.pure(Soil.TOPSOIL)
	if mix.size() == Soil.COUNT and Soil.total(mix) > 0.0:
		var tm := Soil.total(mix)
		for m in Soil.COUNT:
			fr[m] = mix[m] / tm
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
	# What each metre of loose soil was in the ground, and the room it gained.
	var solid := Soil.empty()
	var spare := 0.0
	for m in Soil.COUNT:
		solid[m] = fr[m] / (1.0 + Soil.SWELL[m])
		spare += solid[m] * Soil.SWELL[m]
	var landed := Soil.empty()
	for i in weights:
		var add: float = h_total * weights[i] / total_w
		if compaction[i] > 0.0:  # fresh spoil is uncompacted
			var room := _spare_room(i)
			compaction[i] *= room / (room + add * spare)
		for m in Soil.COUNT:
			landed[m] = add * solid[m]
		_put_on_top(i, landed)
		height[i] += add
		loose[i] += add
		grass[i] = 0
		_update_cell_tan(i)
	_touch(rect)
	return volume


# Layers of loose material. SettleCore.cs has the same functions; keep the two
# in step. Amounts are thicknesses in the ground, by material.

## Takes the top [param t] metres of the loose material in column [param i] out
## of [member loose_mat] and [member layer_mat], and adds what it was to
## [param out]. The caller lowers [member loose] and [member height].
func _take_top(i: int, t: float, out: Array[float]) -> void:
	var i4 := i * 4
	if t >= loose[i]:
		for m in Soil.COUNT:
			out[m] += loose_mat[i4 + m]
			loose_mat[i4 + m] = 0.0
		layers[i] = 0
		return
	if layers[i] == 0:
		var f := t / loose[i]
		for m in Soil.COUNT:
			var take := loose_mat[i4 + m] * f
			loose_mat[i4 + m] -= take
			out[m] += take
		return
	var puffed := 1.0 - compaction[i]
	var left := t
	while layers[i] > 0:
		var b := (i * LAYERS + layers[i] - 1) * 4
		var thick := 0.0
		for m in Soil.COUNT:
			thick += layer_mat[b + m] * (1.0 + Soil.SWELL[m] * puffed)
		var f := 1.0 if thick <= left else left / thick
		for m in Soil.COUNT:
			var take := minf(layer_mat[b + m] * f, loose_mat[i4 + m])
			layer_mat[b + m] -= take
			loose_mat[i4 + m] -= take
			out[m] += take
		if f < 1.0:
			return
		left -= thick
		layers[i] -= 1
	var rest := 0.0
	for m in Soil.COUNT:
		rest += loose_mat[i4 + m] * (1.0 + Soil.SWELL[m] * puffed)
	if left <= 0.0 or rest <= 0.0:
		return
	var g := minf(1.0, left / rest)
	for m in Soil.COUNT:
		var take := loose_mat[i4 + m] * g
		loose_mat[i4 + m] -= take
		out[m] += take


## Lays [param add] on top of the loose material in column [param i]: as part of
## the layer there if it is much the same soil, or if that is only a thin skim,
## and otherwise as a layer of its own. The caller raises [member loose] and
## [member height] afterwards.
func _put_on_top(i: int, add: Array[float]) -> void:
	var i4 := i * 4
	if loose[i] <= 1e-6:
		layers[i] = 0
		for m in Soil.COUNT:
			loose_mat[i4 + m] += add[m]
		return
	var n := layers[i]
	var top := layer_mix(i, n)
	var thin := top[0] + top[1] + top[2] + top[3] < LAYER_THIN
	var joins := thin or _differ(top, add) < LAYER_SAME
	if not joins and n == LAYERS:
		_mix_closest(i)
		n -= 1
	for m in Soil.COUNT:
		loose_mat[i4 + m] += add[m]
	if not joins:
		var b := (i * LAYERS + n) * 4
		for m in Soil.COUNT:
			layer_mat[b + m] = add[m]
		layers[i] = n + 1
	elif n > 0:
		var b := (i * LAYERS + n - 1) * 4
		for m in Soil.COUNT:
			layer_mat[b + m] += add[m]
			top[m] += add[m]
		# It may have become the same as the layer below.
		if thin and _differ(top, layer_mix(i, n - 1)) < LAYER_SAME:
			_mix_layers(i, n)


## Puts [param amount] of [param material] under the loose material in column
## [param i], where native ground has broken up.
func _put_below(i: int, material: int, amount: float) -> void:
	if loose[i] <= 1e-6:
		layers[i] = 0
	else:
		var low := layer_mix(i, 0)
		var total := low[0] + low[1] + low[2] + low[3]
		if total >= LAYER_THIN and 1.0 - low[material] / total >= LAYER_SAME:
			if layers[i] == LAYERS:
				_mix_closest(i)
				low = layer_mix(i, 0)
			var b := i * LAYERS * 4
			for q in range(layers[i] * 4 - 1, -1, -1):
				layer_mat[b + q + 4] = layer_mat[b + q]
			for m in Soil.COUNT:
				layer_mat[b + m] = low[m]
			layers[i] += 1
	loose_mat[i * 4 + material] += amount


## How different two mixes are: 0 the same, 1 nothing in common.
func _differ(a: Array[float], b: Array[float]) -> float:
	var ta := a[0] + a[1] + a[2] + a[3]
	var tb := b[0] + b[1] + b[2] + b[3]
	if ta <= 0.0 or tb <= 0.0:
		return 0.0
	return 0.5 * (absf(a[0] / ta - b[0] / tb) + absf(a[1] / ta - b[1] / tb)
			+ absf(a[2] / ta - b[2] / tb) + absf(a[3] / ta - b[3] / tb))


## Mixes layer [param k] (1 or more) of column [param i] into the one below it.
func _mix_layers(i: int, k: int) -> void:
	var b := i * LAYERS * 4
	if k > 1:
		for m in Soil.COUNT:
			layer_mat[b + (k - 2) * 4 + m] += layer_mat[b + (k - 1) * 4 + m]
	for q in range((k - 1) * 4, (layers[i] - 1) * 4):
		layer_mat[b + q] = layer_mat[b + q + 4]
	layers[i] -= 1


## Mixes the two neighbouring layers of column [param i] where that changes
## least: a thin one, or two that are much alike.
func _mix_closest(i: int) -> void:
	var best := 1
	var least := INF
	var under := layer_mix(i, 0)
	for k in range(1, layers[i] + 1):
		var over := layer_mix(i, k)
		var cost := _differ(under, over) * minf(under[0] + under[1] + under[2] + under[3],
				over[0] + over[1] + over[2] + over[3])
		if cost < least:
			least = cost
			best = k
		under = over
	_mix_layers(i, best)


## Total volume of each material dug or tipped on the map, as loose soil (for
## tests / stats).
func loose_volumes() -> Array[float]:
	var out: Array[float] = Soil.empty()
	var n := loose.size()
	for i in n:
		for m in Soil.COUNT:
			out[m] += loose_mat[i * 4 + m]
	for m in Soil.COUNT:
		out[m] *= cell_size * cell_size * (1.0 + Soil.SWELL[m])
	return out


func _update_cell_tan(i: int) -> void:
	if loose[i] <= 1e-6:
		_tan_cell[i] = _tan_loose[Soil.TOPSOIL]
		return
	var t := 0.0
	var acc := 0.0
	var acc_s := 0.0
	if layers[i] == 0:
		for m in Soil.COUNT:
			var v := loose_mat[i * 4 + m]
			t += v
			acc += _tan_loose[m] * v
			acc_s += _tan_solid[m] * v
	else:
		# What is near the surface, where it slides.
		for k in range(layers[i], -1, -1):
			var mix := layer_mix(i, k)
			var thick := mix[0] + mix[1] + mix[2] + mix[3]
			if thick <= 0.0:
				continue
			var f := minf(1.0, (SLOPE_DEPTH - t) / thick)
			for m in Soil.COUNT:
				var v := mix[m] * f
				acc += _tan_loose[m] * v
				acc_s += _tan_solid[m] * v
			t += thick * f
			if f < 1.0:
				break
	if t <= 0.0:
		_tan_cell[i] = _tan_loose[Soil.TOPSOIL]
		return
	# Well-rolled fill behaves almost like undisturbed ground.
	_tan_cell[i] = lerpf(acc, acc_s * compacted_strength, compaction[i]) / t


## Runs settling until the terrain is at rest (or [param max_iterations]).
## Handy for tests and for loading; gameplay uses the per-frame budget and
## lets slides take their time.
func settle_fully(max_iterations: int = 10000) -> int:
	_moisture_sweep(-1.0)
	var n := 0
	while _active.has_area() and n < max_iterations:
		if _solver:
			n += maxi(_settle_native(mini(64, max_iterations - n)), 1)
		else:
			_settle_step()
			n += 1
		_next_region()
	_flush_dirty()
	return n


## Everything touched since the last reset, in vertices.
func worked_area() -> Rect2i:
	return _disturbed


func is_settling() -> bool:
	return _active.has_area() or not _regions.is_empty()


## Total cells in all regions still settling (for the F3 overlay).
func settling_cells() -> int:
	var c := _active.get_area()
	for r in _regions:
		c += r.get_area()
	return c


## Adds [param rect] to the settling work: merged into a nearby region when
## that doesn't waste much, otherwise kept as a region of its own.
func _activate(rect: Rect2i) -> void:
	if not rect.has_area():
		return
	if not _active.has_area():
		_active = rect
		return
	if _worth_merging(_active, rect):
		_active = _active.merge(rect)
		return
	for k in _regions.size():
		if _worth_merging(_regions[k], rect):
			_regions[k] = _regions[k].merge(rect)
			return
	if _regions.size() >= 12:
		# Too many scattered regions: fold it into the oldest one.
		_regions[0] = _regions[0].merge(rect)
		return
	_regions.append(rect)


func _worth_merging(a: Rect2i, b: Rect2i) -> bool:
	var m := a.merge(b)
	return m.get_area() <= (a.get_area() + b.get_area()) * 1.3 + 1024


## Moves on to the next settling region (round robin), dropping the current
## one if it has come to rest.
func _next_region() -> void:
	if _regions.is_empty():
		return
	if _active.has_area():
		_regions.append(_active)
	_active = _regions.pop_front()


## Regenerates the starting landscape.
func reset_terrain() -> void:
	_generate_initial()
	_active = Rect2i()
	_regions.clear()
	_disturbed = Rect2i()
	_rebuild_all()


## Remembers the ground as it is now, for [method restore_ground]. Call it
## with everything at rest.
func save_ground() -> void:
	_saved = {"height": height.duplicate(), "loose": loose.duplicate(), "loose_mat": loose_mat.duplicate(),
			"layers": layers.duplicate(), "layer_mat": layer_mat.duplicate(), "grass": grass.duplicate(),
			"compaction": compaction.duplicate(), "tan": _tan_cell.duplicate(),
			"orig": orig.duplicate(), "sand_mask": sand_mask.duplicate(),
			"disturbed": _disturbed, "moisture": _applied_moisture}
	_changed.clear()


## Puts the ground back as it was at [method save_ground]. Much quicker than
## generating it again, and only rebuilds the chunks that have changed.
func restore_ground() -> void:
	_set_ground(_saved)
	if _applied_moisture != _saved.moisture:
		_apply_moisture()  # it's wetter or drier now: check the slopes again
	_flush_dirty()


## Swaps in the ground described by [param g] (see [method save_ground]), at
## rest, and queues the chunks that looked different at the last
## [method save_ground].
func _set_ground(g: Dictionary) -> void:
	height = g.height.duplicate()
	loose = g.loose.duplicate()
	loose_mat = g.loose_mat.duplicate()
	if g.has("layers"):
		layers = g.layers.duplicate()
		layer_mat = g.layer_mat.duplicate()
	else:  # saved before there were layers: it is all mixed
		layers.fill(0)
	grass = g.grass.duplicate()
	compaction = g.compaction.duplicate()
	_tan_cell = g.tan.duplicate()
	orig = g.orig.duplicate()
	sand_mask = g.sand_mask.duplicate()
	if not _solver:
		_slide_stamp.fill(-SLIDE_REST_FRAMES - 1)
	_active = Rect2i()
	_regions.clear()
	_disturbed = g.disturbed
	_moist_sweep = Rect2i()
	_moist_again = false
	for c: int in _changed:
		if not _pending.has(c):
			_pending[c] = _frame
	_changed.clear()


## The ground as it is now, slides and all, to keep in a file. Quick: the big
## arrays are only copied once the ground next changes. The biggest by far,
## [member layer_mat], would take too long even so: only the rows that have
## layers in them are kept.
func save_state() -> Dictionary:
	return {"cells": cells, "cell_size": cell_size, "height": height.duplicate(), "loose": loose.duplicate(),
			"loose_mat": loose_mat.duplicate(), "layers": layers.duplicate(), "layer_mat": _layered_rows(),
			"grass": grass.duplicate(), "compaction": compaction.duplicate(),
			"tan": _tan_cell.duplicate(), "orig": orig.duplicate(), "sand_mask": sand_mask.duplicate(),
			"disturbed": _disturbed, "moisture": moisture}


## The rows of [member layer_mat] with any layers in them, one after the other.
func _layered_rows() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var w := verts_per_side * LAYERS * 4
	for z in verts_per_side:
		if _has_layers(layers, z):
			out.append_array(layer_mat.slice(z * w, (z + 1) * w))
	return out


## True if any column in row [param z] of [param counts] (like [member layers])
## has more than one layer.
func _has_layers(counts: PackedByteArray, z: int) -> bool:
	return counts.slice(z * verts_per_side, (z + 1) * verts_per_side).count(0) < verts_per_side


## True if [param state] from [method save_state] fits this grid.
func fits(state: Dictionary) -> bool:
	if state.get("cells") != cells or not is_equal_approx(state.get("cell_size", 0.0), cell_size):
		return false
	for a: String in ["height", "loose", "loose_mat", "grass", "compaction", "tan", "orig", "sand_mask"]:
		var now: Variant = get("_tan_cell" if a == "tan" else a)
		if typeof(state.get(a)) != typeof(now) or state[a].size() != now.size():
			return false
	if state.has("layers") or state.has("layer_mat"):
		if not state.get("layers") is PackedByteArray or not state.get("layer_mat") is PackedFloat32Array \
				or state.layers.size() != layers.size():
			return false
		var rows := 0
		for z in verts_per_side:
			rows += 1 if _has_layers(state.layers, z) else 0
		if state.layer_mat.size() != rows * verts_per_side * LAYERS * 4:
			return false
	return state.get("disturbed") is Rect2i and state.get("moisture") is float


## Puts back ground from [method save_state]; it has to [method fits]. With an
## empty [param state] the ground goes back to [method save_ground], dry.
func load_state(state: Dictionary) -> void:
	if state.is_empty():
		moisture = 0.0
		restore_ground()
		return
	if state.has("layers"):
		# Put the rows back in their places.
		state = state.duplicate()
		var w := verts_per_side * LAYERS * 4
		var none := PackedFloat32Array()
		none.resize(w)
		var rows: PackedFloat32Array = state.layer_mat
		var from := 0
		var all := PackedFloat32Array()
		for z in verts_per_side:
			if _has_layers(state.layers, z):
				all.append_array(rows.slice(from, from + w))
				from += w
			else:
				all.append_array(none)
		state.layer_mat = all
	_set_ground(state)
	_mark_changed()
	_applied_moisture = state.moisture
	moisture = state.moisture
	# Checks every slope that has been worked, a few rows a frame: soil that
	# was still sliding carries on.
	_apply_moisture()
	_flush_dirty()


## Queues the chunks where the ground isn't as it was at [method save_ground].
func _mark_changed() -> void:
	var n := verts_per_side
	var now := [[height, _saved.height, 1], [loose, _saved.loose, 1], [loose_mat, _saved.loose_mat, 4],
			[layers, _saved.layers, 1], [layer_mat, _saved.layer_mat, LAYERS * 4],
			[compaction, _saved.compaction, 1], [grass, _saved.grass, 1], [orig, _saved.orig, 1],
			[sand_mask, _saved.sand_mask, 1]]
	for z in n:
		for a: Array in now:
			var w: int = a[2]
			if a[0].slice(z * n * w, (z + 1) * n * w) == a[1].slice(z * n * w, (z + 1) * n * w):
				continue
			for x in range(0, cells, chunk_cells):
				var from := (z * n + x) * w
				var to := from + (chunk_cells + 1) * w
				if a[0].slice(from, to) != a[1].slice(from, to):
					_mark_dirty(Rect2i(x, z, chunk_cells + 1, 1))


# --------------------------------------------------------------------------
# Simulation
# --------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	var tm := Time.get_ticks_usec()
	_moisture_sweep(moisture_budget_ms)
	var t0 := Time.get_ticks_usec()
	stats_moisture_ms = lerpf(stats_moisture_ms, (t0 - tm) / 1000.0, 0.1)
	_slide_clock += 1
	var passes := 0
	if not _active.has_area():
		_next_region()
	if _active.has_area():
		var spots := _pick_spots()
		passes = _settle_frame(delta, t0)
		_report_slides(spots)
	stats_settle_ms = lerpf(stats_settle_ms, (Time.get_ticks_usec() - t0) / 1000.0, 0.1)
	stats_passes = passes


## A few random columns in the region about to settle, and their heights, for
## [method _report_slides] to see if they moved. Empty if nobody is listening.
func _pick_spots() -> Dictionary:
	var spots := {}
	if soil_slid.get_connections().is_empty():
		return spots
	for k in clampi(_active.get_area() / 150, 2, 12):
		var i := _idx(_active.position.x + randi() % _active.size.x, _active.position.y + randi() % _active.size.y)
		spots[i] = height[i]
	return spots


func _report_slides(spots: Dictionary) -> void:
	for i: int in spots:
		var drop := absf(height[i] - spots[i])
		if drop > 0.004 and loose[i] > 0.0:
			var x := i % verts_per_side
			var z := i / verts_per_side
			var pos := to_global(Vector3((x - cells * 0.5) * cell_size, height[i], (z - cells * 0.5) * cell_size))
			soil_slid.emit(pos, drop, surface_material_at(pos))


## This frame's settling. As many passes as fit in the budget, up to
## [member settle_iterations_per_frame], each covering a longer stretch of time
## when there are fewer. If even one pass takes longer than the budget, the next
## frames go without and the pass after them covers their time too. So big slides
## don't drag the frame rate down, and they don't turn into slow motion either.
func _settle_frame(delta: float, t0: int) -> int:
	_settle_owed += delta
	if _settle_rest > 0:
		_settle_rest -= 1
		return 0
	var budget := settle_budget_ms * 1000.0
	# Handing a region to C# and back costs as much as two passes over it, so it
	# isn't worth doing for a single one.
	var fixed := 2.0 if _solver else 0.0
	var fit := budget / maxf(settling_cells() * _cell_us, 1.0) - fixed
	var want := clampi(int(fit), mini(2 if _solver else 1, settle_iterations_per_frame), settle_iterations_per_frame)
	var turns := _regions.size() + 1
	# When there wasn't time for every region, they take turns.
	var span := minf(_settle_owed * maxf(float(turns) / _settle_turns, 1.0), delta * 4.0)
	_settle_owed = 0.0
	_settle_turns = 0
	var passes := 0
	for k in turns:
		var area := _active.get_area()
		var tp := Time.get_ticks_usec()
		var did := 0
		if _solver:
			did = _settle_native(want, span / want)
		else:
			while did < want and _active.has_area():
				_settle_step(span / want, span)
				did += 1
		if did > 0:
			_cell_us = lerpf(_cell_us, (Time.get_ticks_usec() - tp) / (area * (did + fixed)), 0.1)
		passes += did
		_settle_turns += 1
		_next_region()
		if Time.get_ticks_usec() - t0 > budget:
			break
	_settle_rest = mini(int((Time.get_ticks_usec() - t0) / maxf(budget, 1.0)), 3)
	return passes


func _process(delta: float) -> void:
	# Once per drawn frame, not per physics step: when the game is catching up it
	# runs several steps a frame, and only the last would ever be seen.
	var t0 := Time.get_ticks_usec()
	stats_chunks = _flush_dirty(mesh_budget_ms)
	stats_mesh_ms = lerpf(stats_mesh_ms, (Time.get_ticks_usec() - t0) / 1000.0, 0.1)
	var oldest := _frame
	for c in _pending:
		oldest = mini(oldest, _pending[c])
	stats_wait = _frame - oldest
	_lod_timer -= delta
	if _lod_timer <= 0.0:
		_lod_timer = 0.2
		_update_lods()


## One relaxation pass over the active region. Each pair of neighbouring
## columns (4-way plus diagonals) is checked once; any slope steeper than the
## allowed angle moves half the excess downhill, which conserves volume and
## converges without oscillating. The allowed angle comes from whatever is
## on the high side: its loose mix, or the native material in its face.
##
## With a [param dt] (the time this pass covers, seconds) soil can't move
## further than its sliding speed allows, and it speeds up for
## [param accel_dt] seconds the first time it moves each frame. Without one it
## moves at once, which gets to rest in the fewest passes.
func _settle_step(dt: float = 0.0, accel_dt: float = 0.0) -> void:
	var rect := _active
	var n := verts_per_side
	var d_axis := cell_size
	var d_diag := cell_size * sqrt(2.0)
	var minx := cells + 1
	var minz := cells + 1
	var maxx := -1
	var maxz := -1
	# Forward neighbour offsets: (+x), (+z), (+x+z), (-x+z), as index steps.
	var dx := PackedInt32Array([1, 0, 1, -1])
	var dz := PackedInt32Array([0, 1, 1, 1])
	var step := PackedInt32Array([1, n, n + 1, n - 1])
	var dists := PackedFloat32Array([d_axis, d_axis, d_diag, d_diag])
	# Below this slope nothing can move (no repose angle is gentler), so
	# pairs at rest, by far the most common, are skipped after one compare.
	var t_min := _tan_floor()
	var quiet := PackedFloat32Array([t_min * d_axis, t_min * d_axis, t_min * d_diag, t_min * d_diag])
	# Thickness that can leave a column per pass, per m/s of sliding speed.
	var flux := slide_layer / cell_size * dt
	var clock := _slide_clock
	var limit := INF
	var sliding := Soil.empty()
	for z in range(rect.position.y, rect.end.y):
		var last_row := z >= cells
		for x in range(rect.position.x, rect.end.x):
			var a := z * n + x
			var ha := height[a]
			for k in 4:
				var bx := x + dx[k]
				if bx < 0 or bx > cells or (last_row and k > 0):
					continue
				var b := a + step[k]
				var diff := ha - height[b]
				if absf(diff) <= quiet[k]:
					continue
				var bz := z + dz[k]
				var dist := dists[k]
				var hi := a
				var lo := b
				if diff < 0.0:
					hi = b
					lo = a
					diff = -diff
				# Material on the move picks up speed; it starts from rest again
				# once it has stood still for a while.
				var speed := 0.0
				if dt > 0.0:
					var stamp := _slide_stamp[hi]
					speed = _slide_speed[hi] if clock - stamp <= SLIDE_REST_FRAMES else slide_start
					if stamp != clock:
						speed = minf(speed + slide_accel * accel_dt, slide_max)
					limit = speed * flux
				var moved := 0.0
				# Over-steep native ground breaks off and becomes loose. Only the
				# exposed native face counts: a loose pile sitting on top of
				# flat ground doesn't make the ground under it collapse.
				var solid_top := height[hi] - loose[hi]
				var face := solid_top - height[lo]
				if face > _tan_solid_min * dist:
					var mat := material_at(hi, solid_top - 0.01)
					var lim_s := _tan_solid[mat] * dist
					if face > lim_s:
						var c := minf((face - lim_s) * 0.5, maxf(solid_top - floor_height, 0.0))
						if c > settle_epsilon:
							moved = c
							# It bulks up as it breaks, so no faster than it can slide.
							var gain := Soil.SWELL[mat]
							c = minf(c, limit / (1.0 + gain))
							if compaction[hi] > 0.0:
								var room := _spare_room(hi)
								compaction[hi] *= room / (room + c * gain)
							_put_below(hi, mat, c)
							loose[hi] += c * (1.0 + gain)
							height[hi] += c * gain
							grass[hi] = 0
							_update_cell_tan(hi)
							diff = height[hi] - height[lo]
				# Loose material slides down to its angle of repose.
				var lim_l := _tan_cell[hi] * dist
				if diff > lim_l and loose[hi] > 0.0:
					var m := minf((diff - lim_l) * 0.5, loose[hi])
					if m > 0.0:
						moved = maxf(moved, m)
						m = minf(m, limit)
						var layered := layers[hi] > 0
						sliding.fill(0.0)
						_take_top(hi, m, sliding)
						# Whatever packing it had is lost on the way down.
						var gain := 0.0
						var room := 0.0
						var spare := 0.0
						for q in Soil.COUNT:
							var mv := sliding[q]
							var sw := Soil.SWELL[q]
							room += loose_mat[lo * 4 + q] * sw
							spare += mv * sw
							gain += mv * (1.0 + sw)
						_put_on_top(lo, sliding)
						if compaction[lo] > 0.0:
							compaction[lo] *= room / (room + spare)
						height[hi] -= m
						loose[hi] -= m
						if layered:  # something else may be on top now
							_update_cell_tan(hi)
						height[lo] += gain
						loose[lo] += gain
						grass[lo] = 0
						_update_cell_tan(lo)
						if dt > 0.0:
							# What it lands on is carried along.
							if clock - _slide_stamp[lo] > SLIDE_REST_FRAMES or _slide_speed[lo] < speed:
								_slide_speed[lo] = speed
								_slide_stamp[lo] = clock
				if moved > 0.0 and dt > 0.0:
					_slide_speed[hi] = speed
					_slide_stamp[hi] = clock
				if moved > settle_epsilon:
					minx = mini(minx, mini(x, bx))
					maxx = maxi(maxx, maxi(x, bx))
					minz = mini(minz, z)
					maxz = maxi(maxz, bz)
				ha = height[a]
	if maxx < 0:
		_active = Rect2i()
		return
	var changed := Rect2i(minx, minz, maxx - minx + 1, maxz - minz + 1)
	_mark_dirty(changed)
	_active = _clip(changed.grow(1))


## Runs up to [param max_passes] settling passes in C#: cuts a window of the
## arrays around the active region, lets the solver work on it, and copies
## back the part that changed. Returns the passes done. [param dt] is the time
## each pass covers (see [method _settle_step]).
func _settle_native(max_passes: int, dt: float = 0.0) -> int:
	# The moving region can grow by two cells a pass. A window any bigger than
	# that is only more to copy.
	var win := _clip(_active.grow(mini(max_passes * 2 + 1, 24)))
	var n := verts_per_side
	var w := win.size.x
	var h_w := PackedFloat32Array()
	var l_w := PackedFloat32Array()
	var m_w := PackedFloat32Array()
	var n_w := PackedByteArray()
	var y_w := PackedFloat32Array()
	var c_w := PackedFloat32Array()
	var t_w := PackedFloat32Array()
	var g_w := PackedByteArray()
	var o_w := PackedFloat32Array()
	var s_w := PackedByteArray()
	for z in range(win.position.y, win.end.y):
		var a := z * n + win.position.x
		var b := a + w
		h_w.append_array(height.slice(a, b))
		l_w.append_array(loose.slice(a, b))
		m_w.append_array(loose_mat.slice(a * 4, b * 4))
		n_w.append_array(layers.slice(a, b))
		c_w.append_array(compaction.slice(a, b))
		t_w.append_array(_tan_cell.slice(a, b))
		g_w.append_array(grass.slice(a, b))
		o_w.append_array(orig.slice(a, b))
		s_w.append_array(sand_mask.slice(a, b))
	if n_w.count(0) < n_w.size():  # else it is all zeros, and big
		for z in range(win.position.y, win.end.y):
			var a := (z * n + win.position.x) * LAYERS * 4
			y_w.append_array(layer_mat.slice(a, a + w * LAYERS * 4))
	var r: Array = _solver.Run(win, _active, max_passes, dt, _slide_clock, h_w, l_w, m_w, c_w, t_w, g_w, o_w, s_w,
			n_w, y_w)
	_active = r[0]
	var dirty: Rect2i = r[1]
	stats_cells_copied = r[3]
	if dirty.has_area():
		_put_floats(height, r[4], r[5])
		_put_floats(loose, r[6], r[7])
		_put_floats(loose_mat, r[8], r[9])
		_put_floats(compaction, r[10], r[11])
		_put_floats(_tan_cell, r[12], r[13])
		_put_bytes(grass, r[14], r[15])
		_put_bytes(layers, r[16], r[17])
		_put_floats(layer_mat, r[18], r[19])
		_mark_dirty(dirty)
	return r[2]


## Writes [param what] into [param into] at the places in [param where].
func _put_floats(into: PackedFloat32Array, where: PackedInt32Array, what: PackedFloat32Array) -> void:
	var k := 0
	for i in where:
		into[i] = what[k]
		k += 1


func _put_bytes(into: PackedByteArray, where: PackedInt32Array, what: PackedByteArray) -> void:
	var k := 0
	for i in where:
		into[i] = what[k]
		k += 1


## Re-evaluates slopes everywhere the ground has been worked, after the
## repose angles change with moisture. Untouched natural ground is gentle
## enough to be stable at any moisture.
##
## Doing the whole worked area at once took far too long for one frame (rain
## changes the moisture every couple of seconds), so this only starts a sweep
## that [method _moisture_sweep] works through a few rows at a time. Only the
## cells that are actually too steep for the new angles are handed to the
## settling, not the whole worked area, and no meshes are rebuilt (the
## terrain shader shows wetness).
func _apply_moisture() -> void:
	_applied_moisture = moisture
	if _tan_loose.is_empty():
		return
	_update_repose()
	if not _disturbed.has_area():
		return
	if _moist_sweep.has_area():
		_moist_again = true  # finish this sweep, then go round once more
	else:
		_moist_sweep = _disturbed
		_moist_row = _moist_sweep.position.y


## Works through the moisture sweep for up to [param budget_ms]: refreshes
## each loose cell's slope limit, then checks the row above (now that both
## of its rows are up to date) for slopes the new limits no longer allow.
func _moisture_sweep(budget_ms: float) -> void:
	if not _moist_sweep.has_area():
		return
	var t0 := Time.get_ticks_usec()
	var r := _moist_sweep
	var n := verts_per_side
	while _moist_row <= r.end.y:
		var z := _moist_row
		if z < r.end.y:
			var i := z * n + r.position.x
			for x in r.size.x:
				if loose[i] > 0.0:
					_update_cell_tan(i)
				i += 1
		if z > r.position.y:
			for seg: Rect2i in _unstable_in_row(z - 1, r.position.x, r.end.x):
				_activate(_clip(seg.grow(1)))
		_moist_row += 1
		if budget_ms >= 0.0 and Time.get_ticks_usec() - t0 > budget_ms * 1000.0:
			break
	if _moist_row > r.end.y:
		_moist_sweep = Rect2i()
		if _moist_again:
			_moist_again = false
			_moist_sweep = _disturbed
			_moist_row = _moist_sweep.position.y


## Columns in row [param z] (between [param x0] and [param x1]) that are
## steeper than their slope limits allow against any forward neighbour, as
## one-row rects (runs closer than 16 cells are joined). Same tests as
## [method _settle_step].
func _unstable_in_row(z: int, x0: int, x1: int) -> Array[Rect2i]:
	var out: Array[Rect2i] = []
	var n := verts_per_side
	var d_axis := cell_size
	var d_diag := cell_size * sqrt(2.0)
	var dx := PackedInt32Array([1, 0, 1, -1])
	var step := PackedInt32Array([1, n, n + 1, n - 1])
	var dists := PackedFloat32Array([d_axis, d_axis, d_diag, d_diag])
	var t_min := _tan_floor()
	var lo_x := cells + 1
	var hi_x := -1
	var last_row := z >= cells
	for x in range(x0, x1):
		var a := z * n + x
		var ha := height[a]
		for k in 4:
			var bx := x + dx[k]
			if bx < 0 or bx > cells or (last_row and k > 0):
				continue
			var b := a + step[k]
			var diff := ha - height[b]
			var dist := dists[k]
			if absf(diff) <= t_min * dist + settle_epsilon:
				continue
			var hi := a if diff > 0.0 else b
			var lo := b if diff > 0.0 else a
			var drop := absf(diff)
			var unstable := loose[hi] > 0.0 and drop > _tan_cell[hi] * dist + settle_epsilon
			if not unstable:
				var top := height[hi] - loose[hi]
				var face := top - height[lo]
				if face > _tan_solid_min * dist + settle_epsilon:
					unstable = face > _tan_solid[material_at(hi, top - 0.01)] * dist + settle_epsilon
			if unstable:
				if hi_x >= 0 and mini(x, bx) > hi_x + 16:
					out.append(Rect2i(lo_x, z, hi_x - lo_x + 1, 2))
					lo_x = cells + 1
					hi_x = -1
				lo_x = mini(lo_x, mini(x, bx))
				hi_x = maxi(hi_x, maxi(x, bx))
	if hi_x >= 0:
		out.append(Rect2i(lo_x, z, hi_x - lo_x + 1, 2))
	return out


func _touch(rect: Rect2i) -> void:
	var r := _clip(rect.grow(1))
	_disturbed = r if not _disturbed.has_area() else _disturbed.merge(r)
	_mark_dirty(r)
	_activate(r)
	terrain_changed.emit()


## Queues the chunks covering [param rect] (in vertices) for a rebuild. Each
## edit marks only its own chunks, so a blade in front of the machine and a
## bucket behind it don't drag in every chunk between them. A chunk keeps the
## frame it was first queued, so the oldest is always rebuilt first.
func _mark_dirty(rect: Rect2i) -> void:
	if not rect.has_area():
		return
	ground_changed.emit(rect)
	var cpc := cells / chunk_cells
	# Normals depend on neighbours, so widen by one when picking chunks.
	var r := rect.grow(1)
	var c0x := clampi(r.position.x / chunk_cells, 0, cpc - 1)
	var c0z := clampi(r.position.y / chunk_cells, 0, cpc - 1)
	var c1x := clampi((r.end.x - 1) / chunk_cells, 0, cpc - 1)
	var c1z := clampi((r.end.y - 1) / chunk_cells, 0, cpc - 1)
	for cz in range(c0z, c1z + 1):
		for cx in range(c0x, c1x + 1):
			var c := cz * cpc + cx
			_changed[c] = true
			if not _pending.has(c):
				_pending[c] = _frame


# --------------------------------------------------------------------------
# Generation & rendering
# --------------------------------------------------------------------------

func _generate_initial() -> void:
	var n := verts_per_side
	height.resize(n * n)
	loose.resize(n * n)
	loose_mat.resize(n * n * 4)
	loose_mat.fill(0.0)
	layers.resize(n * n)
	layers.fill(0)
	layer_mat.resize(n * n * LAYERS * 4)
	layer_mat.fill(0.0)
	grass.resize(n * n)
	compaction.resize(n * n)
	compaction.fill(0.0)
	orig.resize(n * n)
	sand_mask.resize(n * n)
	_tan_cell.resize(n * n)
	if not _solver:
		_slide_speed.resize(n * n)
		_slide_stamp.resize(n * n)
		_slide_stamp.fill(-SLIDE_REST_FRAMES - 1)
	if _tan_loose.is_empty():
		_update_repose()
	loose.fill(0.0)
	grass.fill(1)
	_tan_cell.fill(_tan_loose[Soil.TOPSOIL])
	if _solver:
		var r: Array = _solver.Generate(cells, cell_size, noise_seed, relief_height)
		height = r[0]
		sand_mask = r[1]
		orig = height.duplicate()
		return
	_make_noise()
	var sand_noise := FastNoiseLite.new()
	sand_noise.seed = noise_seed + 7
	sand_noise.frequency = 0.06
	for z in n:
		for x in n:
			var i := z * n + x
			var wx := (x - cells * 0.5) * cell_size
			var wz := (z - cells * 0.5) * cell_size
			height[i] = natural_height(wx, wz)
			sand_mask[i] = 1 if sand_noise.get_noise_2d(wx, wz) > 0.15 else 0
	orig = height.duplicate()


## Keep in step with SettleSolver.Generate() (C#), which builds the same
## landscape faster on .NET builds.
func _make_noise() -> void:
	if _noise:
		return
	_noise = FastNoiseLite.new()
	_noise.seed = noise_seed
	_noise.frequency = 0.04
	_noise.fractal_octaves = 4
	_relief = FastNoiseLite.new()
	_relief.seed = noise_seed + 3
	_relief.frequency = 0.008
	_relief.fractal_octaves = 2


## The undisturbed landscape at terrain-local (x, z). Also used by the
## scenery around the site so the two meet seamlessly.
func natural_height(x: float, z: float) -> float:
	_make_noise()
	return _noise.get_noise_2d(x, z) * 1.2 + _relief.get_noise_2d(x, z) * relief_height


## The landscape beyond the site boundary at terrain-local (x, z): the same
## ground as the site at the fence, rising into hills further out.
func outside_height(x: float, z: float) -> float:
	_make_noise()
	var half := get_half_extent()
	var out := maxf(absf(x) - half, absf(z) - half)
	var hills := smoothstep(20.0, 260.0, out) * (_relief.get_noise_2d(x * 0.35 + 500.0, z * 0.35) + 0.6) * 30.0
	return natural_height(x, z) + maxf(hills, 0.0)


func _build_nodes() -> void:
	if terrain_material == null:
		var mat := ShaderMaterial.new()
		mat.shader = preload("res://shaders/terrain.gdshader")
		mat.set_shader_parameter("lumps_tex", SoilLook.lumps())
		mat.set_shader_parameter("grain_tex", SoilLook.grain())
		terrain_material = mat
	var cpc := cells / chunk_cells
	_body = StaticBody3D.new()
	_body.name = "Collision"
	add_child(_body)
	_chunk_lod.resize(cpc * cpc)
	for cz in cpc:
		for cx in cpc:
			var mi := MeshInstance3D.new()
			mi.name = "Chunk_%d_%d" % [cx, cz]
			add_child(mi)
			_chunks.append(mi)
			_chunk_lod[cz * cpc + cx] = _desired_lod(cx, cz, Vector3.ZERO)
			# One heightmap per chunk, so digging only updates a small shape.
			# HeightMapShape3D is centred and uses 1 unit per sample, so it is
			# scaled to the cell size (Godot supports non-uniform XZ scale here).
			var cs := CollisionShape3D.new()
			var shape := HeightMapShape3D.new()
			shape.map_width = chunk_cells + 1
			shape.map_depth = chunk_cells + 1
			cs.shape = shape
			cs.scale = Vector3(cell_size, 1.0, cell_size)
			cs.position = Vector3(((cx + 0.5) * chunk_cells - cells * 0.5) * cell_size, 0.0,
					((cz + 0.5) * chunk_cells - cells * 0.5) * cell_size)
			_body.add_child(cs)
			_chunk_shapes.append(shape)
	_make_soil_textures()
	# Shared index buffers, one per detail level: the grid plus a skirt that
	# hangs down from the chunk's edges (both windings) to hide cracks where
	# neighbours are drawn at a different detail.
	for step: int in LOD_STEPS:
		var q := chunk_cells / step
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
		_lod_indices.append(idx)


## Index of the k-th vertex along one edge of a chunk grid (cv per side).
func _edge_vertex(side: int, k: int, cv: int) -> int:
	match side:
		0: return k                       # z = 0
		1: return (cv - 1) * cv + k       # z = max
		2: return k * cv                  # x = 0
		_: return k * cv + cv - 1         # x = max


func _desired_lod(cx: int, cz: int, cam: Vector3) -> int:
	var half := cells * 0.5
	var centre := Vector3(((cx + 0.5) * chunk_cells - half) * cell_size, 0.0,
			((cz + 0.5) * chunk_cells - half) * cell_size)
	var d := Vector2(centre.x - cam.x, centre.z - cam.z).length() - chunk_cells * cell_size * 0.7
	var lod := 0
	for t in lod_distances:
		if d > t:
			lod += 1
	return mini(lod, LOD_STEPS.size() - 1)


## Rebuilds chunks whose detail level should change for the camera, nearest
## first, a few per frame.
func _update_lods() -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null or _chunks.is_empty():
		return
	var p := to_local(cam.global_position)
	var cpc := cells / chunk_cells
	var todo := []
	for cz in cpc:
		for cx in cpc:
			var c := cz * cpc + cx
			var want := _desired_lod(cx, cz, p)
			if want != _chunk_lod[c]:
				todo.append([want, c])
	if todo.is_empty():
		return
	todo.sort_custom(func(a, b): return a[0] < b[0])
	for k in mini(todo.size(), LOD_REBUILDS_PER_FRAME):
		var c: int = todo[k][1]
		_chunk_lod[c] = todo[k][0]
		_build_chunk(c % cpc, c / cpc)


func _rebuild_all() -> void:
	_mark_dirty(Rect2i(0, 0, verts_per_side, verts_per_side))
	_flush_dirty()


## Rebuilds the meshes and collision of chunks touched since the last call.
## With a [param budget_ms], chunks nearest the camera go first and any left
## over when the time is up are done on later frames. Returns how many were
## rebuilt.
func _flush_dirty(budget_ms: float = -1.0) -> int:
	_frame += 1
	if _pending.is_empty():
		return 0
	var order: Array = _pending.keys()
	if budget_ms >= 0.0 and order.size() > 1:
		# Oldest first, so nothing waits more than a frame or two; among
		# chunks queued on the same frame, the one nearest the camera wins.
		var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
		var p := to_local(cam.global_position) if cam else Vector3.ZERO
		var cpc := cells / chunk_cells
		var half := cells * 0.5
		var key := {}
		for c: int in order:
			var x := ((c % cpc + 0.5) * chunk_cells - half) * cell_size - p.x
			var z := ((c / cpc + 0.5) * chunk_cells - half) * cell_size - p.z
			key[c] = Vector2(_pending[c], x * x + z * z)
		order.sort_custom(func(a: int, b: int) -> bool:
			var ka: Vector2 = key[a]
			var kb: Vector2 = key[b]
			return ka.x < kb.x or (ka.x == kb.x and ka.y < kb.y))
	var t0 := Time.get_ticks_usec()
	var done := 0
	var cpc2 := cells / chunk_cells
	for c: int in order:
		var tc := Time.get_ticks_usec()
		# Don't start a chunk that would run past the budget (always do one).
		if budget_ms >= 0.0 and done > 0 and tc - t0 + _chunk_us > budget_ms * 1000.0:
			break
		_build_chunk(c % cpc2, c / cpc2)
		_update_chunk_collision(c % cpc2, c / cpc2)
		_pending.erase(c)
		done += 1
		_chunk_us = lerpf(_chunk_us, float(Time.get_ticks_usec() - tc), 0.3)
	return done


func _update_chunk_collision(cx: int, cz: int) -> void:
	_chunk_shapes[cz * (cells / chunk_cells) + cx].map_data = _chunk_heights(cx, cz)


func _chunk_heights(cx: int, cz: int) -> PackedFloat32Array:
	var cv := chunk_cells + 1
	var n := verts_per_side
	var data := PackedFloat32Array()
	for lz in cv:
		var start := (cz * chunk_cells + lz) * n + cx * chunk_cells
		data.append_array(height.slice(start, start + cv))
	return data


func _build_chunk(cx: int, cz: int) -> void:
	var c := cz * (cells / chunk_cells) + cx
	var step: int = LOD_STEPS[_chunk_lod[c]]
	var near := _chunk_lod[c] == 0 and _soil_tex != null
	var made := _chunk_surface_native(cx, cz, step, near) if _mesher else _chunk_surface(cx, cz, step, near)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = made[0]
	arrays[Mesh.ARRAY_NORMAL] = made[1]
	arrays[Mesh.ARRAY_COLOR] = made[2]
	arrays[Mesh.ARRAY_TEX_UV] = made[3]
	arrays[Mesh.ARRAY_INDEX] = _lod_indices[_chunk_lod[c]]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, terrain_material)
	var spoil: bool = made[4]
	_chunks[c].set_instance_shader_parameter("layer", c if near else -1)
	if _clods.has(c):
		_clods[c].visible = near and spoil
	if near:
		_update_soil_textures(cx, cz, made[5], made[6], spoil)
	_chunks[c].mesh = mesh
	# Only full-detail chunks near the camera cast shadows: gentle distant
	# ground barely shows them, and each caster costs a draw per cascade.
	_chunks[c].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if _chunk_lod[c] == 0 \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## The vertices of a chunk with one every [param step] cells. Returns
## [positions, normals, colours, uvs, whether there is spoil in it], and with
## [param textured] also the colours and uvs of the grid (without the skirt) as
## the bytes of an RGBA8 and an RG8 picture. On a .NET build ChunkCore.cs does
## this instead: keep the two in step.
func _chunk_surface(cx: int, cz: int, step: int, textured: bool) -> Array:
	var cv := chunk_cells / step + 1
	var count := cv * cv + 4 * cv
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	# Soil colour (with how much grass covers it in alpha), and how lumpy and
	# how loose that soil is: see terrain.gdshader.
	var colors := PackedColorArray()
	var texture := PackedVector2Array()
	verts.resize(count)
	normals.resize(count)
	colors.resize(count)
	texture.resize(count)
	var n := verts_per_side
	var half := cells * 0.5
	var lawn := Soil.COLOR_SOLID[Soil.TOPSOIL]
	lawn.a = 1.0
	var spoil := false
	var k := 0
	for lz in cv:
		var z := cz * chunk_cells + lz * step
		for lx in cv:
			var x := cx * chunk_cells + lx * step
			var i := z * n + x
			var h := height[i]
			verts[k] = Vector3((x - half) * cell_size, h, (z - half) * cell_size)
			var hl := height[z * n + maxi(x - step, 0)]
			var hr := height[z * n + mini(x + step, cells)]
			var hd := height[maxi(z - step, 0) * n + x]
			var hu := height[mini(z + step, cells) * n + x]
			var nrm := Vector3(hl - hr, 2.0 * cell_size * step, hd - hu).normalized()
			normals[k] = nrm
			var col: Color
			if grass[i] == 1 and nrm.y > 0.8:
				col = lawn
			else:
				# Exposed native layer, covered by whatever loose mix is on top.
				var native := material_at(i, h - loose[i] - 0.01)
				col = Soil.COLOR_SOLID[native]
				var lump := Soil.LUMPS[native]
				var free := 0.0
				var l := loose[i]
				if l > 1e-4:
					# From the lowest layer that shows up to the one on top.
					var first := layers[i]
					var hidden := first > 0
					while hidden and first > 0:
						var b := (i * LAYERS + first - 1) * 4
						hidden = layer_mat[b] + layer_mat[b + 1] + layer_mat[b + 2] + layer_mat[b + 3] < COVER_DEPTH
						if hidden:
							first -= 1
					for j in range(first, layers[i] + 1):
						var lc := Color(0, 0, 0)
						var lt := 0.0
						var lump_sum := 0.0
						var at := i * 4
						var mats := loose_mat
						if j > 0:
							at = (i * LAYERS + j - 1) * 4
							mats = layer_mat
						elif layers[i] > 0:
							at = 0
							mats = PackedFloat32Array(layer_mix(i, 0))
						for m in Soil.COUNT:
							var q := mats[at + m]
							if q > 0.0:  # mostly there is only one or two
								lc += Soil.COLOR_LOOSE[m] * q
								lt += q
								lump_sum += Soil.LUMPS[m] * q
						lc /= maxf(lt, 1e-9)
						lc = lc.darkened(compaction[i] * 0.18)
						var over := clampf(lt / COVER_DEPTH, 0.0, 1.0)
						col = col.lerp(lc, over)
						lump = lerpf(lump, lump_sum / maxf(lt, 1e-9), over)
					free = clampf(l / 0.06, 0.0, 1.0) * (1.0 - compaction[i])
					spoil = true
				col.a = 0.0
				texture[k] = Vector2(lump, free)
			colors[k] = col
			k += 1
	# Skirt vertices: copies of the edge vertices, dropped down.
	var drop := Vector3(0.0, 0.3 + step * cell_size * 2.0, 0.0)
	for side in 4:
		for e in cv:
			var src := _edge_vertex(side, e, cv)
			verts[k] = verts[src] - drop
			normals[k] = normals[src]
			colors[k] = colors[src]
			texture[k] = texture[src]
			k += 1
	var made := [verts, normals, colors, texture, spoil]
	if textured:
		var soil := Image.create_from_data(cv, cv, false, Image.FORMAT_RGBAF, colors.slice(0, cv * cv).to_byte_array())
		soil.convert(Image.FORMAT_RGBA8)
		var lumps := Image.create_from_data(cv, cv, false, Image.FORMAT_RGF, texture.slice(0, cv * cv).to_byte_array())
		lumps.convert(Image.FORMAT_RG8)
		made.append(soil.get_data())
		made.append(lumps.get_data())
	return made


## [method _chunk_surface] in C#: cuts out the rows of ground the chunk needs,
## which are its own and one on either side for the normals.
func _chunk_surface_native(cx: int, cz: int, step: int, textured: bool) -> Array:
	var cv := chunk_cells / step + 1
	var n := verts_per_side
	var x0 := maxi(cx * chunk_cells - step, 0)
	var w := mini((cx + 1) * chunk_cells + step, cells) + 1 - x0
	var h_w := PackedFloat32Array()
	var l_w := PackedFloat32Array()
	var m_w := PackedFloat32Array()
	var c_w := PackedFloat32Array()
	var g_w := PackedByteArray()
	var o_w := PackedFloat32Array()
	var s_w := PackedByteArray()
	var n_w := PackedByteArray()
	var y_w := PackedFloat32Array()
	for lz in range(-1, cv + 1):
		var a := clampi(cz * chunk_cells + lz * step, 0, cells) * n + x0
		var b := a + w
		h_w.append_array(height.slice(a, b))
		l_w.append_array(loose.slice(a, b))
		m_w.append_array(loose_mat.slice(a * 4, b * 4))
		c_w.append_array(compaction.slice(a, b))
		g_w.append_array(grass.slice(a, b))
		o_w.append_array(orig.slice(a, b))
		s_w.append_array(sand_mask.slice(a, b))
		n_w.append_array(layers.slice(a, b))
	if n_w.count(0) < n_w.size():  # else nobody looks at it, and it is big
		for lz in range(-1, cv + 1):
			var a := (clampi(cz * chunk_cells + lz * step, 0, cells) * n + x0) * LAYERS * 4
			y_w.append_array(layer_mat.slice(a, a + w * LAYERS * 4))
	return _mesher.Chunk(Vector2i(cx, cz) * chunk_cells, cv, step, x0, w, textured, h_w, l_w, m_w, c_w, g_w, o_w,
			s_w, n_w, y_w)


## Gives the shader the soil of a chunk near the camera as textures (see
## terrain.gdshader): [param soil] and [param lumps] are the pictures from
## [method _chunk_surface]. Chunks further away, at lower detail, only have it
## per vertex. If there is any [param spoil] in it, clods are scattered over that.
func _update_soil_textures(cx: int, cz: int, soil: PackedByteArray, lumps: PackedByteArray, spoil: bool) -> void:
	var c := cz * (cells / chunk_cells) + cx
	var cv := chunk_cells + 1
	_soil_tex.update_layer(Image.create_from_data(cv, cv, false, Image.FORMAT_RGBA8, soil), c)
	_lump_tex.update_layer(Image.create_from_data(cv, cv, false, Image.FORMAT_RG8, lumps), c)
	if not spoil or clods_per_cell <= 0.0:
		return
	_height_tex.update_layer(Image.create_from_data(cv, cv, false, Image.FORMAT_RF,
			_chunk_heights(cx, cz).to_byte_array()), c)
	if not _clods.has(c):
		_clods[c] = _add_clods(c)


## Lays the shared scatter of clods over chunk [param c].
func _add_clods(c: int) -> MultiMeshInstance3D:
	if _clod_scatter == null:
		var rng := RandomNumberGenerator.new()
		rng.seed = noise_seed
		_clod_scatter = MultiMesh.new()
		_clod_scatter.transform_format = MultiMesh.TRANSFORM_3D
		_clod_scatter.use_custom_data = true
		_clod_scatter.mesh = SoilLook.clod_mesh()
		_clod_scatter.instance_count = int(chunk_cells * chunk_cells * clods_per_cell)
		for k in _clod_scatter.instance_count:
			_clod_scatter.set_instance_transform(k, Transform3D.IDENTITY)
			_clod_scatter.set_instance_custom_data(k, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))
	var mi := MultiMeshInstance3D.new()
	mi.name = "Clods_%d" % c
	mi.multimesh = _clod_scatter
	mi.material_override = _clod_material
	# Clods are too small for their own shadows to be worth drawing.
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var cpc := cells / chunk_cells
	var side := chunk_cells * cell_size
	mi.position = Vector3(c % cpc, 0.0, c / cpc) * side - Vector3(1.0, 0.0, 1.0) * get_half_extent()
	# The shader moves them, so the engine can't tell where they are.
	mi.custom_aabb = AABB(Vector3(0.0, floor_height, 0.0), Vector3(side, 20.0 - floor_height, side))
	add_child(mi)
	mi.set_instance_shader_parameter("layer", c)
	return mi


func _make_soil_textures() -> void:
	var mat := terrain_material as ShaderMaterial
	if mat == null:
		return
	var cpc := cells / chunk_cells
	_soil_tex = _make_layers(Image.FORMAT_RGBA8, cpc * cpc)
	_lump_tex = _make_layers(Image.FORMAT_RG8, cpc * cpc)
	_height_tex = _make_layers(Image.FORMAT_RF, cpc * cpc)
	_clod_material = ShaderMaterial.new()
	_clod_material.shader = preload("res://shaders/clods.gdshader")
	_clod_material.set_shader_parameter("height_tex", _height_tex)
	_clod_material.set_shader_parameter("wetness", moisture)
	for m: ShaderMaterial in [mat, _clod_material]:
		m.set_shader_parameter("soil_tex", _soil_tex)
		m.set_shader_parameter("lump_tex", _lump_tex)
		m.set_shader_parameter("chunk_cells", float(chunk_cells))
		m.set_shader_parameter("cell_size", cell_size)
	for c in _chunks.size():
		_chunks[c].set_instance_shader_parameter("chunk_corner",
				Vector2(c % cpc, c / cpc) * chunk_cells - Vector2.ONE * cells * 0.5)


func _make_layers(format: Image.Format, count: int) -> Texture2DArray:
	var blank := Image.create(chunk_cells + 1, chunk_cells + 1, false, format)
	var layers: Array[Image] = []
	for k in count:
		layers.append(blank)
	var tex := Texture2DArray.new()
	tex.create_from_images(layers)
	return tex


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
