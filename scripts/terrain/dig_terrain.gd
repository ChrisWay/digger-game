class_name DigTerrain
extends Node3D
## Deformable heightfield terrain with several soil materials.
##
## The ground is a regular grid of columns. Each column stores its total
## surface height and how much of that is *loose* material (spoil, piles),
## broken down by material, sitting on top of *undisturbed* native ground.
##
## - Native ground is layered: topsoil over clay, with pockets of sand and
##   gravel deeper down. What you dig out depends on how deep you go.
## - Loose material lies in layers, in the order it was tipped (see
##   [method layer_mix]): clay on a sand heap stays on top of the sand.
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
## This is what the rest of the game talks to. The columns themselves are kept in
## C#, and all the work on them is done there (Ground.cs), so the game needs a .NET
## build of Godot. [TerrainChunks] draws them.
##
## A column is known by its number, [code]z * verts_per_side + x[/code]. The names
## of what is kept about each one, for [method read]:
## [codeblock]
## height      total surface height, m
## loose       how much of that is loose material, m
## loose_mat   loose material by material, [i * 4 + m], as the thickness it had in
##             the ground
## layers      layers of it on top of the lowest one, 0 to LAYERS
## compaction  how well it has been rolled, 0..1. Compacted fill stands steeper,
##             doesn't rut, and takes up no more room than it did in the ground
## grass       1 = untouched topsoil (drawn green)
## orig        original surface height
## sand_mask   1 = this column has a sand pocket
## [/codeblock]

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
		if chunks and chunks.clod_material:
			chunks.clod_material.set_shader_parameter("wetness", moisture)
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
## Share of that depth of loose material that gives way under load.
const SINK_SHARE := 0.75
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
## Use cells half the size: four times the columns for finer piles and trench
## walls. The game does. Sites saved without this open with it, but not the other
## way round.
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
## Draws the ground.
var chunks: TerrainChunks

var verts_per_side: int

## Smoothed timings for the F3 overlay.
var stats_settle_ms := 0.0
var stats_passes := 0
var stats_moisture_ms := 0.0

## The columns, and everything that is done to them (Ground.cs).
var _ground: Object
var _applied_moisture := 0.0
var _saved_moisture := 0.0  ## as of save_ground()

## Layers a column can have on top of its lowest one: SoilGrid.Layers (C#).
const LAYERS := 3
## A layer this thick (m) hides the one below it.
const COVER_DEPTH := 0.05
## Material that hasn't moved for this many frames starts from rest again.
const SLIDE_REST_FRAMES := 10


func _ready() -> void:
	assert(cells % chunk_cells == 0, "chunk_cells must divide cells")
	assert(chunk_cells % 8 == 0, "chunk_cells must be a multiple of 8 (detail levels)")
	_ground = _make_ground()
	if _ground == null:
		return
	if fine_cells:
		cells *= 2
		cell_size *= 0.5
		clods_per_cell *= 0.25  # as many on each square metre
	verts_per_side = cells + 1
	_ground.Setup(cells, cell_size, chunk_cells)
	_ground.Origin = global_position
	set_notify_transform(true)
	set_notify_local_transform(true)  # that one comes at once
	_ground.connect("Changed", ground_changed.emit)
	_ground.connect("Slid", soil_slid.emit)
	_ground.ConfigureLook(PackedColorArray(Soil.COLOR_LOOSE), PackedColorArray(Soil.COLOR_SOLID),
			PackedFloat32Array(Soil.LUMPS), COVER_DEPTH)
	_configure()
	if terrain_material == null:
		var mat := ShaderMaterial.new()
		mat.shader = preload("res://shaders/terrain.gdshader")
		mat.set_shader_parameter("lumps_tex", SoilLook.lumps())
		mat.set_shader_parameter("grain_tex", SoilLook.grain())
		mat.set_shader_parameter("wetness", moisture)
		terrain_material = mat
	chunks = TerrainChunks.new()
	chunks.name = "Chunks"
	add_child(chunks)
	chunks.setup(self, _ground)
	reset_terrain()


func _notification(what: int) -> void:
	if _ground and is_inside_tree() \
			and (what == NOTIFICATION_TRANSFORM_CHANGED or what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED):
		_ground.Origin = global_position


## Loads the C# part. Without it there is no ground to play on, so the game says
## why and stops.
func _make_ground() -> Object:
	var why := "This game needs the .NET build of Godot."
	if ClassDB.class_exists("CSharpScript"):
		var script = load("res://scripts/terrain/Ground.cs")
		if script and script.can_instantiate():
			return script.new()
		why = "The C# part of the game isn't built. In the Godot editor choose Build Project (Alt+B), then run it again."
	push_error(why)
	OS.alert(why, "Digger Game can't start")
	get_tree().quit(1)
	return null


## Tells the C# part how the soils behave, as wet as they are now.
func _configure() -> void:
	var how := {"tan_loose": PackedFloat64Array(), "tan_solid": PackedFloat64Array(),
			"swell": PackedFloat64Array(Soil.SWELL), "dig_strength": PackedFloat64Array(Soil.DIG_STRENGTH),
			"dig_strength_wet": PackedFloat64Array(Soil.DIG_STRENGTH_WET),
			"loose_dig_strength": Soil.LOOSE_DIG_STRENGTH, "sink_share": SINK_SHARE,
			"slide_rest_frames": SLIDE_REST_FRAMES}
	for m in Soil.COUNT:
		how.tan_loose.append(tan(deg_to_rad(Soil.loose_repose(m, moisture) * repose_scale)))
		how.tan_solid.append(tan(deg_to_rad(Soil.solid_repose(m, moisture))))
	for setting: String in ["compacted_strength", "compact_reach", "floor_height", "settle_epsilon", "topsoil_depth",
			"gravel_depth", "sand_top", "sand_bottom", "sink_depth", "slide_accel", "slide_start", "slide_max",
			"slide_layer"]:
		how[setting] = get(setting)
	_ground.Configure(how)


# --------------------------------------------------------------------------
# What the ground is like
# --------------------------------------------------------------------------

## World-space XZ extent of the terrain (centered on this node).
func get_half_extent() -> float:
	return cells * cell_size * 0.5


## Total volume (m^3) under the surface, down to the floor. Digging makes this
## grow (soil bulks up) and compacting makes it shrink.
func total_volume() -> float:
	return _ground.TotalVolume()


## Amount of soil above the floor, as the volume (m^3) it takes up undisturbed.
## Nothing on site changes this except taking soil away or bringing it in.
## Used by tests to check conservation; see also [method Soil.in_ground].
func soil_volume() -> float:
	return _ground.SoilVolume()


## Total volume of each material dug or tipped on the map, as loose soil (for
## tests / stats).
func loose_volumes() -> Array[float]:
	return _amounts(_ground.LooseVolumes())


## Loose soil in [param columns] (m^3, however much it has been packed), of one
## [param material] or of any.
func loose_volume(columns: PackedInt32Array, material := -1) -> float:
	return _ground.LooseVolume(columns, material)


## What layer [param k] of the loose material in column [param i] is made of, as
## thicknesses in the ground: 0 is the lowest and the number in
## [code]layers[/code] the one on top.
func layer_mix(i: int, k: int) -> Array[float]:
	return _amounts(_ground.LayerMix(i, k))


func _amounts(packed: PackedFloat64Array) -> Array[float]:
	var out: Array[float] = []
	out.assign(Array(packed))
	return out


## What is kept about the ground under the name [param what] (see the top of this
## file), for each of [param columns]. For [code]loose_mat[/code] these are places
## in it.
func read(what: String, columns: PackedInt32Array) -> PackedFloat32Array:
	return _ground.Read(what, columns)


## The same for the whole site, in a packed array. Changing that does nothing to
## the ground. It is a big copy, so not for every frame.
func read_all(what: String) -> Variant:
	return _ground.All(what)


## Surface heights of the columns in [param rect], row by row.
func heights(rect: Rect2i) -> PackedFloat32Array:
	return _ground.Heights(rect)


## The surface of the column nearest to [param world_pos]: whether it has its
## grass (1 or 0), how thick the loose soil on it is, how compacted that is, and
## the undisturbed material under it.
func cover_at(world_pos: Vector3) -> Vector4:
	return _ground.CoverAt(world_pos)


## The same for column [param i].
func cover(i: int) -> Vector4:
	return _ground.Cover(i)


## True if all the columns in [param rect] have their grass.
func all_grass(rect: Rect2i) -> bool:
	return _ground.AllGrass(rect)


## The material on the surface at [param world_pos].
func surface_material_at(world_pos: Vector3) -> int:
	return _ground.MaterialAt(world_pos)


## Surface height at a world position (bilinear). Outside the site it is the
## surrounding landscape (see [method outside_height]).
func get_height_at(world_pos: Vector3) -> float:
	return _ground.HeightAt(world_pos)


## Height a track or tyre settles to: loose material gives way under load,
## so it is pressed partly down into anything loose on top (up to
## [member sink_depth] metres). Native ground is firm.
func get_firm_height_at(world_pos: Vector3) -> float:
	return _ground.FirmHeightAt(world_pos)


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
	return _ground.Press(world_pos, radius, target_y, side, compact_amount, displace, most)


## Takes the loose soil off the top of each of [param columns] (all inside
## [param rect]) that stands above the height in [param down_to] (world), no more
## than its [param most] metres, after packing it by its [param pack]. Columns
## that don't reach [param over] are cleared whatever their [param most].
## Undisturbed ground stays. Takes at most [param limit] m^3 altogether, a share of
## it from each. Returns the loose volume taken, and adds what it was to
## [param out_mix].
func strike_off(rect: Rect2i, columns: PackedInt32Array, down_to: PackedFloat32Array, most: PackedFloat32Array,
		pack: PackedFloat32Array, over: float, limit: float, out_mix: Array[float]) -> float:
	var took: PackedFloat64Array = _ground.StrikeOff(rect, columns, down_to, most, pack, over, limit)
	_add_mix(took, out_mix)
	return took[0]


## How hard the ground is to cut at [param world_pos] (relative to dry
## undisturbed clay = 1). Above the bottom of the loose layer it is the loose
## spoil, which gets much stronger as it is compacted (a rolled pad digs
## almost like native ground); below it is the native material there.
func dig_strength_at(world_pos: Vector3) -> float:
	return _ground.DigStrengthAt(world_pos, moisture)


## How well tracks (or [param tyres]) grip at [param world_pos]: the hardest they
## can push along the ground, as a share of the weight on them. Good on firm
## ground, poorer on loose spoil, worse when wet. From the usual coefficient of
## traction tables: tracks 0.9 on firm earth, 0.6 on loose earth and 0.7 on wet
## clay loam, tyres 0.55, 0.45 and 0.45.
func grip_at(world_pos: Vector3, tyres := false) -> float:
	var there := cover_at(world_pos)
	var spoil := clampf(there.y / 0.1, 0.0, 1.0) * (1.0 - there.z)
	if tyres:
		return lerpf(0.55, 0.45, spoil) * (1.0 - 0.18 * moisture)
	return lerpf(0.9, 0.6, spoil) * (1.0 - 0.22 * moisture)


## Compaction of the loose material at [param world_pos], 0..1.
func compaction_at(world_pos: Vector3) -> float:
	var there := cover_at(world_pos)
	return there.z if there.y > 1e-4 else 0.0


# --------------------------------------------------------------------------
# Digging and tipping
# --------------------------------------------------------------------------

## Removes up to [param depth] metres of material in a soft circle of
## [param radius] around [param world_pos], never more than [param max_volume]
## m^3. Loose material comes away first. Returns the volume removed, as loose
## soil (more than the hole it leaves in undisturbed ground); if
## [param out_mix] is a 4-element array, the loose volume of each material
## removed is added to it.
func dig(world_pos: Vector3, radius: float, depth: float, max_volume: float = INF,
		out_mix: Array[float] = []) -> float:
	var took: PackedFloat64Array = _ground.Dig(world_pos, radius, depth, max_volume)
	_add_mix(took, out_mix)
	return took[0]


## Removes everything above a bowl whose lowest point is [param target_y]
## (world height) at [param world_pos], rising to the surface at
## [param radius]. This is how a bucket or blade edge cuts: material above the
## edge goes, material below stays. Never removes more than
## [param max_volume] m^3. Returns the loose volume removed (see [method dig])
## and how much of it came from undisturbed ground (useful for digging
## resistance) as Vector2(total, solid).
func carve(world_pos: Vector3, radius: float, target_y: float, max_volume: float = INF,
		out_mix: Array[float] = []) -> Vector2:
	var took: PackedFloat64Array = _ground.Carve(world_pos, radius, target_y, max_volume)
	_add_mix(took, out_mix)
	return Vector2(took[0], took[1])


## Adds the soil that came out of the ground (what Ground.cs answers: the volume,
## how much of it was undisturbed, then the volume of each material) to
## [param out_mix], if that has room for it.
func _add_mix(took: PackedFloat64Array, out_mix: Array[float]) -> void:
	if out_mix.size() == Soil.COUNT:
		for m in Soil.COUNT:
			out_mix[m] += took[2 + m]


## Where a clump that lands at [param world_pos] comes to rest: it rolls down
## anything steeper than 45 degrees, for up to [param steps] cells. Slides take
## time, so without this soil poured on one spot stood up in a spike, and soil
## spilled down a hole landed on top of its side.
func roll(world_pos: Vector3, steps := 6) -> Vector3:
	return _ground.Roll(world_pos, steps)


## Drops [param volume] m^3 of loose material in a soft mound of
## [param radius] around [param world_pos]. [param mix] gives the share of
## each material (any scale; defaults to topsoil). Returns the volume placed.
func deposit(world_pos: Vector3, radius: float, volume: float, mix: Array[float] = []) -> float:
	if volume <= 0.0:
		return 0.0
	if mix.size() != Soil.COUNT:
		mix = Soil.pure(Soil.TOPSOIL)
	_ground.Deposit(world_pos, radius, volume, PackedFloat64Array(mix))
	return volume


# --------------------------------------------------------------------------
# Settling
# --------------------------------------------------------------------------

## Runs settling until the terrain is at rest (or [param max_iterations]).
## Handy for tests and for loading; gameplay uses the per-frame budget and
## lets slides take their time.
func settle_fully(max_iterations: int = 10000) -> int:
	var n: int = _ground.SettleFully(max_iterations)
	chunks.flush()
	return n


## Everything touched since the last reset, in vertices.
func worked_area() -> Rect2i:
	return _ground.Worked()


func is_settling() -> bool:
	return _ground.Settling()


## For the F3 overlay: the width and depth of the region settling now, how many
## regions there are and the cells in all of them.
func settling_now() -> Vector4i:
	return _ground.SettlingNow()


func _physics_process(delta: float) -> void:
	if _ground == null:
		return
	var t0 := Time.get_ticks_usec()
	_ground.Sweep(moisture_budget_ms)
	var t1 := Time.get_ticks_usec()
	stats_moisture_ms = lerpf(stats_moisture_ms, (t1 - t0) / 1000.0, 0.1)
	stats_passes = _ground.Settle(delta, settle_budget_ms, settle_iterations_per_frame, soil_slid.has_connections())
	stats_settle_ms = lerpf(stats_settle_ms, (Time.get_ticks_usec() - t1) / 1000.0, 0.1)


## Re-evaluates slopes everywhere the ground has been worked, after the
## repose angles change with moisture. Untouched natural ground is gentle
## enough to be stable at any moisture.
##
## Doing the whole worked area at once took far too long for one frame (rain
## changes the moisture every couple of seconds), so this only starts a sweep
## that works through a few rows a frame. Only the cells that are actually too
## steep for the new angles are handed to the settling, not the whole worked
## area, and no meshes are rebuilt (the terrain shader shows wetness).
func _apply_moisture() -> void:
	_applied_moisture = moisture
	if _ground:
		_configure()
		_ground.Recheck()


# --------------------------------------------------------------------------
# Starting again, saving and loading
# --------------------------------------------------------------------------

## Regenerates the starting landscape.
func reset_terrain() -> void:
	var bumps := _noise(0, 0.04, 4)
	var relief := _noise(3, 0.008, 2)
	_ground.Generate(bumps, relief, _noise(7, 0.06, 5), relief_height)
	chunks.flush()


func _noise(kind: int, frequency: float, octaves: int) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = noise_seed + kind
	noise.frequency = frequency
	noise.fractal_octaves = octaves
	return noise


## The landscape beyond the site boundary at terrain-local (x, z): the same
## ground as the site at the fence, rising into hills further out. Used by the
## scenery around the site, so the two meet seamlessly.
func outside_height(x: float, z: float) -> float:
	return _ground.OutsideHeight(x, z)


## Remembers the ground as it is now, for [method restore_ground]. Call it
## with everything at rest.
func save_ground() -> void:
	_ground.Remember()
	_saved_moisture = _applied_moisture


## Puts the ground back as it was at [method save_ground]. Much quicker than
## generating it again, and only rebuilds the chunks that have changed.
func restore_ground() -> void:
	_ground.Restore()
	if _applied_moisture != _saved_moisture:
		_apply_moisture()  # it's wetter or drier now: check the slopes again
	chunks.flush()


## The ground as it is now, slides and all, to keep in a file.
func save_state() -> Dictionary:
	return save_state_later().call()


## The same, but most of the work (17 ms of copying) is only done by calling what
## this returns, which can be on another thread. It returns the ground as it was
## at the last call of this.
func save_state_later() -> Callable:
	_ground.KeepForSaving()
	return _save.bind(moisture)


func _save(wet: float) -> Dictionary:
	var state := {"moisture": wet}
	_ground.Save(state)
	return state


## True if [param state] from [method save_state] fits this grid.
func fits(state: Dictionary) -> bool:
	return _ground.Fits(state)


## Puts back ground from [method save_state]; it has to [method fits]. With an
## empty [param state] the ground goes back to [method save_ground], dry.
func load_state(state: Dictionary) -> void:
	if state.is_empty():
		moisture = 0.0
		restore_ground()
		return
	_ground.Load(state)
	_applied_moisture = state.moisture
	moisture = state.moisture
	# Checks every slope that has been worked, a few rows a frame: soil that
	# was still sliding carries on.
	_apply_moisture()
	chunks.flush()


# --------------------------------------------------------------------------
# Columns
# --------------------------------------------------------------------------

func _idx(x: int, z: int) -> int:
	return z * verts_per_side + x


func _world_to_grid(world_pos: Vector3) -> Vector2:
	var local := to_local(world_pos)
	return Vector2(local.x / cell_size + cells * 0.5, local.z / cell_size + cells * 0.5)


func _clip(rect: Rect2i) -> Rect2i:
	return rect.intersection(Rect2i(0, 0, verts_per_side, verts_per_side))
