class_name SiteWater
extends Node3D
## Standing and running water on the site.
##
## Rain that falls on worked ground runs downhill and collects in pits,
## trenches and ruts. Water finds its own level, runs through any trench that
## is dug for it, is pushed aside by soil tipped into it, and slowly soaks
## away: quickly into sand and gravel, hardly at all into clay. Grass soaks up
## whatever reaches it. A [WaterPump] sends it off site.
##
## Water is a grid of columns like the ground ([DigTerrain]) but coarser
## (25 cm). Each column stores how deep the water is, and each side between two
## columns how fast it flows through: it speeds up down the slope of the
## water's surface and is slowed by the ground (the "local inertial" form of
## the shallow water equations; Bates and others, 2010). Only tiles where water
## is moving are worked on, so still ponds cost next to nothing, and the work
## has a time budget: with a lot of water on the move it flows slower instead
## of dropping the frame rate.

@export var terrain_path: NodePath
## Water that falls in the rain, metres of depth a second. Far more than real
## rain, so that a pit fills in minutes instead of days (GUESS).
@export var rain_rate: float = 0.005
## How fast one pump works, m^3/s (GUESS: a big one).
@export var pump_rate: float = 0.15
## Time per physics frame the water may use (ms).
@export var budget_ms: float = 2.5

## True while it rains. Set by [Weather].
var raining := false

const CELL := 0.25         ## size of a water column, m
const TILE := 16           ## columns along each side of a tile
const DT := 1.0 / 30.0     ## time one step covers, s
const GRAVITY := 6.0       ## m/s^2: a little lazy, which keeps deep water stable
const DRAG := 0.6          ## how fast waves die down, 1/s
const ROUGH := 0.02        ## how much the ground slows shallow water
const DEEP := 2.5          ## water deeper than this makes waves as if it were this deep
const FILM := 0.002        ## a layer thinner than this clings to the ground, m
const WET := 0.004         ## and one thinner than this isn't worth drawing
const CALM := 0.001        ## flow (m^2/s) that counts as still
const CALM_STEPS := 10     ## a tile goes to sleep after this many still steps
const WAKE_GAIN := 0.006   ## rain or soaking away wakes a tile after this much, m
const MAX_FLOW := CELL / (4.0 * DT)  ## fastest flow: no column can run dry in a step

## How fast water soaks away, m/s of depth, by the undisturbed material under
## it (see [Soil]). GUESSES: the real order of things, sped up like the rain.
const SOAK: Array[float] = [0.0003, 0.00005, 0.001, 0.002]
const SOAK_GRASS := 0.008
const SOAK_HEAP := 0.003   ## into a loose heap
const SOAK_FILM := 0.0005  ## the last film dries up
## Every tile gets its rain and soaking away once in this many steps.
const FEED_STEPS := 15
const RUNOFF_DROPS := 12   ## trickles of runoff traced from each tile each time
const RUNOFF_REACH := 160  ## furthest one is followed, columns

const PUMP_REACH := 8.0    ## a pump can be put down or picked up this far away, m
const PUMP_DEPTH := 0.08   ## shallowest water worth pumping, m
const MAX_PUMPS := 4

var cells := 0  ## columns along each side of the site
var bed := PackedFloat32Array()    ## height of the ground under each column
var depth := PackedFloat32Array()  ## depth of water on it
## Flow (m^2/s) from each column to the next one along x and along z.
var flow_x := PackedFloat32Array()
var flow_z := PackedFloat32Array()

var pumps: Array[WaterPump] = []
## Set when [member bed] has changed, for [WaterSurface] to notice.
var bed_changed := true
## Water that has come and gone since the site was last cleared, m^3.
var added := 0.0
var soaked := 0.0
var pumped := 0.0

## Smoothed timings for the F3 overlay.
var stats_ms := 0.0
var stats_draw_ms := 0.0
var stats_rate := 0.0  ## how fast water runs, 1 = real time

var _terrain: DigTerrain
var _ratio := 2      ## ground columns along each side of a water column
var _side := 0       ## tiles along each side of the site
var _stale := PackedByteArray()   ## 1 = the ground under this tile has changed
var _wet := PackedInt32Array()    ## columns with water in each tile
var _gain := PackedFloat32Array() ## rain and soaking since the tile last moved
var _fed := PackedInt32Array()    ## step in which each tile last had its rain
var _awake := {}   ## tile -> steps it has been still for
var _to_wake := {} ## tiles to wake when the next step starts
var _live := {}    ## tiles with water in
var _bare_tiles := {}  ## tiles that may have lost some of their grass
var _edits: Array = []  ## waiting for the step in hand to finish
var _phase := 0
var _todo: Array = []
var _at := 0
var _owed := 0.0
var _step := 0
var _feed: Array = []  ## tiles still to have their rain this time round
var _feed_quota := 0
var _rng := RandomNumberGenerator.new()
var _surface: WaterSurface


func _ready() -> void:
	_terrain = get_node(terrain_path) as DigTerrain
	_terrain.water = self
	_terrain.ground_changed.connect(_on_ground_changed)
	_ratio = maxi(roundi(CELL / _terrain.cell_size), 1)
	cells = _terrain.cells / _ratio
	_side = cells / TILE
	_rng.seed = 5
	bed.resize(cells * cells)
	depth.resize(cells * cells)
	flow_x.resize(cells * cells)
	flow_z.resize(cells * cells)
	_stale.resize(_side * _side)
	_wet.resize(_side * _side)
	_gain.resize(_side * _side)
	_fed.resize(_side * _side)
	_stale.fill(1)
	_on_ground_changed(_terrain.worked_area())  # what was dug or tipped before
	_surface = WaterSurface.new()
	_surface.name = "Surface"
	add_child(_surface)
	_surface.setup(self, _terrain)


# --------------------------------------------------------------------------
# Public API
# --------------------------------------------------------------------------

## Depth of the water at a world position, m (0 = dry).
func depth_at(world_pos: Vector3) -> float:
	var i := _column(world_pos)
	return depth[i] if i >= 0 and depth[i] > WET else 0.0


## World height of the water's surface at a position, or -INF if it is dry.
func surface_at(world_pos: Vector3) -> float:
	var i := _column(world_pos)
	if i < 0 or depth[i] <= WET:
		return -INF
	return bed[i] + depth[i] + _terrain.global_position.y


## How far below the water's surface [param world_pos] is, m (0 = above it).
func submerged(world_pos: Vector3) -> float:
	return maxf(surface_at(world_pos) - world_pos.y, 0.0)


## All the water on site, m^3.
func volume() -> float:
	var sum := 0.0
	for t: int in _live:
		var x0 := (t % _side) * TILE
		for z in range((t / _side) * TILE, (t / _side + 1) * TILE):
			for i in range(z * cells + x0, z * cells + x0 + TILE):
				sum += depth[i]
	return sum * CELL * CELL


func is_dry() -> bool:
	return _live.is_empty() and _edits.is_empty()


## True while any of it is on the move.
func is_moving() -> bool:
	return not (_awake.is_empty() and _to_wake.is_empty() and _edits.is_empty())


## Pours [param amount] m^3 of water at [param world_pos], over a disc of
## [param radius].
func pour(world_pos: Vector3, amount: float, radius: float = 0.3) -> void:
	_edits.append([&"pour", world_pos, amount, radius])


## Something at [param world_pos] is pushing through the water at
## [param velocity] (m/s): it drags the water around it along.
func stir(world_pos: Vector3, velocity: Vector3, radius: float) -> void:
	if depth_at(world_pos) > 0.0 and _edits.size() < 64:
		_edits.append([&"stir", world_pos, velocity, radius])


## Something of [param size] m^3 has dropped into the water at
## [param world_pos] and throws it outwards.
func splash(world_pos: Vector3, size: float) -> void:
	if depth_at(world_pos) > 0.0 and _edits.size() < 64:
		_edits.append([&"splash", world_pos, size, 0.45])


## Dries the site and takes the pumps away.
func clear() -> void:
	depth.fill(0.0)
	flow_x.fill(0.0)
	flow_z.fill(0.0)
	_stale.fill(1)
	_wet.fill(0)
	_gain.fill(0.0)
	_awake.clear()
	_live.clear()
	_bare_tiles.clear()
	_to_wake.clear()
	_edits.clear()
	_feed.clear()
	_todo = []
	_phase = 0
	_at = 0
	_owed = 0.0
	added = 0.0
	soaked = 0.0
	pumped = 0.0
	_on_ground_changed(_terrain.worked_area())
	while not pumps.is_empty():
		_remove_pump(pumps[0])
	_surface.refresh(true)


## The water and the pumps, to be saved with the site.
func save_state() -> Dictionary:
	var at := PackedInt32Array()
	var deep := PackedFloat32Array()
	for t: int in _live:
		var x0 := (t % _side) * TILE
		for z in range((t / _side) * TILE, (t / _side + 1) * TILE):
			for i in range(z * cells + x0, z * cells + x0 + TILE):
				if depth[i] > 0.0:
					at.append(i)
					deep.append(depth[i])
	var spots := PackedVector3Array()
	for p in pumps:
		spots.append(p.global_position)
	return {"version": 1, "cells": cells, "columns": at, "depths": deep, "pumps": spots}


## Puts back what [method save_state] gave. An empty dictionary is a dry site.
## Call it once the ground is back in place.
func load_state(state: Dictionary) -> void:
	clear()
	if state.is_empty() or state.get("cells", 0) != cells:
		return
	var at: PackedInt32Array = state.get("columns", PackedInt32Array())
	var deep: PackedFloat32Array = state.get("depths", PackedFloat32Array())
	for k in mini(at.size(), deep.size()):
		var i := at[k]
		if i >= 0 and i < depth.size():
			depth[i] = maxf(deep[k], 0.0)
			var t := _tile_of(i)
			_wet[t] += 1
			_live[t] = true
	for t: int in _live:
		_freshen(t)
		_fed[t] = _step
		_wake(t)
	for spot: Vector3 in state.get("pumps", PackedVector3Array()):
		_add_pump(spot)
	_surface.refresh(true)


# --------------------------------------------------------------------------
# Pumps
# --------------------------------------------------------------------------

## Picks up the pump nearest to [param from], or if there is none in reach puts
## one in the deepest water there. Returns what happened, for the player.
func toggle_pump(from: Vector3) -> String:
	var nearest: WaterPump = null
	for p in pumps:
		var away := _flat_distance(p.global_position, from)
		if away < PUMP_REACH and (nearest == null or away < _flat_distance(nearest.global_position, from)):
			nearest = p
	if nearest:
		_remove_pump(nearest)
		return "Pump picked up"
	if pumps.size() >= MAX_PUMPS:
		return "All %d pumps are in use" % MAX_PUMPS
	var spot := pump_spot(from)
	if spot == Vector3.INF:
		return "No water deep enough to pump within %d m" % int(PUMP_REACH)
	_add_pump(spot)
	return "Pump running"


## The deepest water within reach of [param from], or Vector3.INF if there is none
## worth pumping.
func pump_spot(from: Vector3) -> Vector3:
	var g := _to_grid(from)
	var r := int(PUMP_REACH / CELL)
	var best := PUMP_DEPTH
	var spot := Vector3.INF
	for tz in range(maxi(int(g.y - r) / TILE, 0), mini(int(g.y + r) / TILE, _side - 1) + 1):
		for tx in range(maxi(int(g.x - r) / TILE, 0), mini(int(g.x + r) / TILE, _side - 1) + 1):
			if _wet[tz * _side + tx] == 0:
				continue
			for z in range(tz * TILE, (tz + 1) * TILE):
				for x in range(tx * TILE, (tx + 1) * TILE):
					var d := depth[z * cells + x]
					if d > best and Vector2(x, z).distance_to(g) < r:
						best = d
						spot = _to_world(x, z)
	return spot


func _add_pump(spot: Vector3) -> void:
	var p := WaterPump.new()
	p.name = "Pump"
	add_child(p, true)
	p.setup(self, _terrain, spot)
	pumps.append(p)


func _remove_pump(p: WaterPump) -> void:
	pumps.erase(p)
	p.queue_free()


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## Takes up to [param want] m^3 from around [param world_pos], leaving a puddle.
## Only between steps. Returns how much it got.
func draw_off(world_pos: Vector3, want: float) -> float:
	var g := _to_grid(world_pos)
	var cx := clampi(roundi(g.x), 2, cells - 3)
	var cz := clampi(roundi(g.y), 2, cells - 3)
	var there := 0.0
	for z in range(cz - 1, cz + 2):
		for x in range(cx - 1, cx + 2):
			there += maxf(depth[z * cells + x] - FILM, 0.0)
	if there <= 0.0:
		return 0.0
	var share := minf(want / (there * CELL * CELL), 0.5)
	for z in range(cz - 1, cz + 2):
		for x in range(cx - 1, cx + 2):
			var i := z * cells + x
			depth[i] -= maxf(depth[i] - FILM, 0.0) * share
			_wake(_tile_of(i))
	return there * share * CELL * CELL


# --------------------------------------------------------------------------
# Simulation
# --------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_owed = minf(_owed + delta, 3.0 * DT)
	var done := 0
	while _owed >= DT:
		if not _work(t0, budget_ms * 1000.0):
			break
		_owed -= DT
		done += 1
	var t1 := Time.get_ticks_usec()
	if done > 0:
		_surface.refresh()
	stats_ms = lerpf(stats_ms, (t1 - t0) / 1000.0, 0.1)
	stats_draw_ms = lerpf(stats_draw_ms, (Time.get_ticks_usec() - t1) / 1000.0, 0.1)
	stats_rate = lerpf(stats_rate, done * DT / delta, 0.05)


## Runs [param seconds] of water at once, however long it takes (for tests).
func run(seconds: float) -> void:
	for k in roundi(seconds / DT):
		_work(0, INF)
	_surface.refresh()


## Works on one step until it is done or [param budget] microseconds have gone
## since [param since]. Returns true when the step is finished: until then
## nothing else may change the water.
func _work(since: int, budget: float) -> bool:
	if _phase == 0:
		_begin_step()
		_phase = 1
		_todo = _awake.keys()
		_at = 0
	if _phase == 1:
		# Flows, from the levels.
		while _at < _todo.size():
			_flow_tile(_todo[_at])
			_at += 1
			if Time.get_ticks_usec() - since > budget:
				return false
		var around := {}
		for t: int in _todo:
			around[t] = true
			var x := t % _side
			if x > 0: around[t - 1] = true
			if x < _side - 1: around[t + 1] = true
			if t >= _side: around[t - _side] = true
			if t < _side * (_side - 1): around[t + _side] = true
		_phase = 2
		_todo = around.keys()
		_at = 0
	# Levels, from the flows.
	while _at < _todo.size():
		_level_tile(_todo[_at])
		_at += 1
		if _at < _todo.size() and Time.get_ticks_usec() - since > budget:
			return false
	_end_step()
	_phase = 0
	return true


func _begin_step() -> void:
	_step += 1
	for t: int in _to_wake:
		_wake(t)
	_to_wake.clear()
	if not _edits.is_empty():
		var edits := _edits
		_edits = []
		for e in edits:
			_apply_edit(e)
	_feed_some()
	for p in pumps:
		pumped += p.work(DT)
	for t: int in _awake:
		_freshen_around(t)


func _end_step() -> void:
	for t: int in _awake.keys():
		if _awake[t] >= CALM_STEPS:
			_sleep(t)


## Wakes a tile up, so its water moves.
func _wake(t: int) -> void:
	_awake[t] = 0
	_gain[t] = 0.0


func _sleep(t: int) -> void:
	_awake.erase(t)
	var x0 := (t % _side) * TILE
	var z0 := (t / _side) * TILE
	for z in range(z0, z0 + TILE):
		for i in range(z * cells + x0, z * cells + x0 + TILE):
			flow_x[i] = 0.0
			flow_z[i] = 0.0
	# The flows into it belong to the tiles before it.
	if x0 > 0 and not _awake.has(t - 1):
		for z in range(z0, z0 + TILE):
			flow_x[z * cells + x0 - 1] = 0.0
	if z0 > 0 and not _awake.has(t - _side):
		for i in range((z0 - 1) * cells + x0, (z0 - 1) * cells + x0 + TILE):
			flow_z[i] = 0.0


## Works out the flows of an awake tile, including those into it from
## neighbours that are asleep. The outermost ring of columns stays dry.
func _flow_tile(t: int) -> void:
	var n := cells
	var x0 := (t % _side) * TILE
	var z0 := (t / _side) * TILE
	var xa := maxi(x0, 1)
	var za := maxi(z0, 1)
	var xb := mini(x0 + TILE, n - 1)
	var zb := mini(z0 + TILE, n - 1)
	var most := 0.0
	if x0 > 0 and not _awake.has(t - 1):
		for z in range(za, zb):
			most = maxf(most, _flow_along_x(z * n + x0 - 1, z * n + x0))
	if z0 > 0 and not _awake.has(t - _side):
		most = maxf(most, _flow_along_z((z0 - 1) * n + xa, (z0 - 1) * n + xb))
	for z in range(za, zb):
		most = maxf(most, _flow_along_x(z * n + xa, z * n + mini(xb, n - 2)))
		if z < n - 2:
			most = maxf(most, _flow_along_z(z * n + xa, z * n + xb))
	_awake[t] = _awake[t] + 1 if most < CALM else 0


## Updates the flow from each column in [param from]..[param to] (not
## included) to the next one along x. Returns the fastest.
func _flow_along_x(from: int, to: int) -> float:
	var push := GRAVITY * DT / CELL
	var most := 0.0
	var da := depth[from]
	var ba := bed[from]
	for i in range(from, to):
		var db := depth[i + 1]
		var bb := bed[i + 1]
		var q := 0.0
		if da > 0.0 or db > 0.0:
			var sa := ba + da
			var sb := bb + db
			var h := maxf(sa, sb) - maxf(ba, bb)
			if h > FILM:
				q = flow_x[i]
				q = (q + push * minf(h, DEEP) * (sa - sb)) / (1.0 + DT * (DRAG + ROUGH * absf(q) / (h * h)))
				q = clampf(q, -MAX_FLOW * db, MAX_FLOW * da)
				most = maxf(most, absf(q))
			flow_x[i] = q
		elif flow_x[i] != 0.0:
			flow_x[i] = 0.0
		da = db
		ba = bb
	return most


## The same along z.
func _flow_along_z(from: int, to: int) -> float:
	var push := GRAVITY * DT / CELL
	var n := cells
	var most := 0.0
	for i in range(from, to):
		var da := depth[i]
		var db := depth[i + n]
		if da > 0.0 or db > 0.0:
			var q := 0.0
			var ba := bed[i]
			var bb := bed[i + n]
			var sa := ba + da
			var sb := bb + db
			var h := maxf(sa, sb) - maxf(ba, bb)
			if h > FILM:
				q = flow_z[i]
				q = (q + push * minf(h, DEEP) * (sa - sb)) / (1.0 + DT * (DRAG + ROUGH * absf(q) / (h * h)))
				q = clampf(q, -MAX_FLOW * db, MAX_FLOW * da)
				most = maxf(most, absf(q))
			flow_z[i] = q
		elif flow_z[i] != 0.0:
			flow_z[i] = 0.0
	return most


## Moves the water in a tile by the flows through the sides of its columns.
func _level_tile(t: int) -> void:
	var n := cells
	var x0 := (t % _side) * TILE
	var z0 := (t / _side) * TILE
	var asleep := not _awake.has(t)
	if asleep and not _flows_in(t, x0, z0):
		return
	var k := DT / CELL
	var wet := 0
	var most := 0.0
	var xa := maxi(x0, 1)
	var xb := mini(x0 + TILE, n - 1)
	for z in range(maxi(z0, 1), mini(z0 + TILE, n - 1)):
		var west := flow_x[z * n + xa - 1]
		for i in range(z * n + xa, z * n + xb):
			var east := flow_x[i]
			var gain := west - east + flow_z[i - n] - flow_z[i]
			west = east
			var d := depth[i]
			if gain != 0.0:
				d += gain * k
				if d < 1e-6:
					d = 0.0
				depth[i] = d
				most = maxf(most, absf(gain))
			if d > 0.0:
				wet += 1
	_set_wet(t, wet)
	if asleep and most > CALM:
		_to_wake[t] = true


## Whether anything flows between a sleeping tile and its neighbours.
func _flows_in(t: int, x0: int, z0: int) -> bool:
	var n := cells
	if x0 > 0 and _awake.has(t - 1):
		for i in range(z0 * n + x0 - 1, (z0 + TILE) * n, n):
			if flow_x[i] != 0.0: return true
	if x0 + TILE < n and _awake.has(t + 1):
		for i in range(z0 * n + x0 + TILE - 1, (z0 + TILE) * n, n):
			if flow_x[i] != 0.0: return true
	if z0 > 0 and _awake.has(t - _side):
		for i in range((z0 - 1) * n + x0, (z0 - 1) * n + x0 + TILE):
			if flow_z[i] != 0.0: return true
	if z0 + TILE < n and _awake.has(t + _side):
		for i in range((z0 + TILE - 1) * n + x0, (z0 + TILE - 1) * n + x0 + TILE):
			if flow_z[i] != 0.0: return true
	return false


func _set_wet(t: int, wet: int) -> void:
	_wet[t] = wet
	if wet > 0:
		_live[t] = true
	else:
		_live.erase(t)


# --------------------------------------------------------------------------
# Rain and soaking away
# --------------------------------------------------------------------------

## Gives some of the tiles their rain, and lets some of their water soak away.
## Every tile gets its turn once in [constant FEED_STEPS] steps.
func _feed_some() -> void:
	if _feed.is_empty():
		_feed = _live.keys()
		if raining:
			for t: int in _bare_tiles:
				if not _live.has(t):
					_feed.append(t)
		_feed_quota = ceili(_feed.size() / float(FEED_STEPS))
	for k in mini(_feed_quota, _feed.size()):
		var t: int = _feed.pop_back()
		_feed_tile(t, minf((_step - _fed[t]) * DT, 2.0 * FEED_STEPS * DT))
		_fed[t] = _step


func _feed_tile(t: int, dt: float) -> void:
	var bare := raining and _bare_tiles.has(t)
	if bare and _wet[t] == 0 and not _has_bare(t):
		_bare_tiles.erase(t)  # it is all grass after all
		return
	_freshen(t)
	var n := cells
	var x0 := (t % _side) * TILE
	var z0 := (t / _side) * TILE
	if _wet[t] > 0:
		var fall := rain_rate if raining else 0.0
		var wet := 0
		var got := 0.0
		var lost := 0.0
		for z in range(z0, z0 + TILE):
			for x in range(x0, x0 + TILE):
				var i := z * n + x
				var d := depth[i]
				if d <= 0.0:
					continue
				var after := d + (fall - _soak(x, z, d)) * dt
				if after <= 0.0:
					after = 0.0
				else:
					wet += 1
				got += fall * dt
				lost += d + fall * dt - after
				depth[i] = after
		added += got * CELL * CELL
		soaked += lost * CELL * CELL
		_set_wet(t, wet)
		# A whole pond going up or down stays level; only its edges move.
		_gain[t] += absf(got - lost) / maxf(wet, 1.0)
		if _gain[t] > WAKE_GAIN:
			_wake(t)
	if not bare:
		return
	# The rest falls on dry ground and runs off. A few trickles stand in for it.
	var each := TILE * TILE * CELL * CELL * rain_rate * dt / RUNOFF_DROPS
	for k in RUNOFF_DROPS:
		var x := x0 + _rng.randi() % TILE
		var z := z0 + _rng.randi() % TILE
		if depth[z * n + x] > 0.0 or _is_grass(x, z):
			continue
		var i := _run_down(x, z)
		if i >= 0:
			_add_water(i, each)


## How fast water [param d] deep soaks into the ground at a column, m/s.
func _soak(x: int, z: int, d: float) -> float:
	var v := z * _ratio * _terrain.verts_per_side + x * _ratio
	var film := SOAK_FILM if d < WET and not raining else 0.0
	if _terrain.grass[v] == 1:
		return SOAK_GRASS
	var spoil := _terrain.loose[v]
	if spoil > 0.5:
		return maxf(SOAK_HEAP * (1.0 - _terrain.compaction[v]), film)
	return maxf(SOAK[_terrain.material_at(v, _terrain.height[v] - spoil - 0.01)], film)


func _is_grass(x: int, z: int) -> bool:
	return _terrain.grass[z * _ratio * _terrain.verts_per_side + x * _ratio] == 1


## Follows water downhill from a column to where it joins standing water or
## fills a hollow. Returns that column, or -1 if grass soaks it up on the way.
func _run_down(x: int, z: int) -> int:
	var n := cells
	var t := -1
	for k in RUNOFF_REACH:
		if x < 1 or z < 1 or x > n - 2 or z > n - 2:
			return -1
		var u := (z / TILE) * _side + x / TILE
		if u != t:
			t = u
			_freshen_around(t)
		var i := z * n + x
		if depth[i] > WET:
			return i
		if _is_grass(x, z):
			return -1
		var low := bed[i] + depth[i]
		var to := i
		for j: int in [i - 1, i + 1, i - n, i + n, i - n - 1, i - n + 1, i + n - 1, i + n + 1]:
			var s := bed[j] + depth[j]
			if s < low:
				low = s
				to = j
		if to == i:
			return i
		x = to % n
		z = to / n
	return -1


## Adds [param amount] m^3 to a column, shared with any water beside it.
func _add_water(i: int, amount: float) -> void:
	var spots := [i]
	for j: int in [i - 1, i + 1, i - cells, i + cells, i - cells - 1, i - cells + 1, i + cells - 1, i + cells + 1]:
		if depth[j] > WET:
			spots.append(j)
	var rise := amount / (CELL * CELL * spots.size())
	for j: int in spots:
		var t := _tile_of(j)
		if depth[j] <= 0.0:
			_set_wet(t, _wet[t] + 1)
		depth[j] += rise
		_wake(t)
	added += amount


# --------------------------------------------------------------------------
# Changes from outside
# --------------------------------------------------------------------------

func _apply_edit(e: Array) -> void:
	var g := _to_grid(e[1])
	var r: float = e[3] / CELL
	var spots := PackedInt32Array()
	for z in range(maxi(floori(g.y - r), 1), mini(ceili(g.y + r), cells - 2) + 1):
		for x in range(maxi(floori(g.x - r), 1), mini(ceili(g.x + r), cells - 2) + 1):
			if Vector2(x, z).distance_to(g) <= maxf(r, 0.71):
				spots.append(z * cells + x)
	for i in spots:
		var t := _tile_of(i)
		_freshen(t)
		if e[0] == &"pour":
			var amount: float = e[2] / spots.size()
			if depth[i] <= 0.0:
				_set_wet(t, _wet[t] + 1)
			depth[i] += amount / (CELL * CELL)
			added += amount
			_wake(t)
			continue
		var d := depth[i]
		if d <= WET:
			continue
		if e[0] == &"stir":
			var v: Vector3 = e[2]
			var deep := minf(d, 0.5)
			flow_x[i] = lerpf(flow_x[i], v.x * deep, 0.3)
			flow_z[i] = lerpf(flow_z[i], v.z * deep, 0.3)
		else:
			var out := Vector2(i % cells, i / cells) - g
			var kick := clampf(e[2] * 8.0, 0.002, 0.08) * minf(d / 0.1, 1.0)
			out = out.normalized() * kick
			flow_x[i] += out.x
			flow_z[i] += out.y
		_wake(t)


func _on_ground_changed(rect: Rect2i) -> void:
	if not rect.has_area():
		return
	# One column wider: a bank that goes lets out the water beside it.
	var r := Rect2i(rect.position / _ratio, rect.size / _ratio + Vector2i.ONE * 2).grow(1)
	for tz in range(clampi(r.position.y / TILE, 0, _side - 1), clampi(r.end.y / TILE, 0, _side - 1) + 1):
		for tx in range(clampi(r.position.x / TILE, 0, _side - 1), clampi(r.end.x / TILE, 0, _side - 1) + 1):
			var t := tz * _side + tx
			_stale[t] = 1
			_bare_tiles[t] = true
			if _wet[t] > 0:
				_to_wake[t] = true


## Brings the ground under a tile up to date.
func _freshen(t: int) -> void:
	if _stale[t] == 0:
		return
	_stale[t] = 0
	bed_changed = true
	var ground := _terrain.height
	var v := _terrain.verts_per_side
	var x0 := (t % _side) * TILE
	var z0 := (t / _side) * TILE
	for z in range(z0, z0 + TILE):
		var i := z * cells + x0
		if _ratio == 2:
			var a := z * 2 * v + x0 * 2
			var b := a + v
			for k in TILE:
				bed[i] = (ground[a] + ground[a + 1] + ground[b] + ground[b + 1]) * 0.25
				i += 1
				a += 2
				b += 2
			continue
		for k in TILE:
			var sum := 0.0
			for q in _ratio:
				var a := (z * _ratio + q) * v + (x0 + k) * _ratio
				for p in _ratio:
					sum += ground[a + p]
			bed[i] = sum / (_ratio * _ratio)
			i += 1


func _freshen_around(t: int) -> void:
	var x := t % _side
	var z := t / _side
	for tz in range(maxi(z - 1, 0), mini(z + 2, _side)):
		for u in range(tz * _side + maxi(x - 1, 0), tz * _side + mini(x + 2, _side)):
			if _stale[u] == 1:
				_freshen(u)


## Whether any of the grass in a tile is gone.
func _has_bare(t: int) -> bool:
	var v := _terrain.verts_per_side
	var span := TILE * _ratio
	var x0 := (t % _side) * span
	var z0 := (t / _side) * span
	for z in range(z0, z0 + span):
		if _terrain.grass.slice(z * v + x0, z * v + x0 + span).has(0):
			return true
	return false


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

func _tile_of(i: int) -> int:
	return (i / cells / TILE) * _side + (i % cells) / TILE


## Tiles with water in, for drawing.
func wet_tiles() -> Array:
	return _live.keys()


## Where a column's centre is among the ground's, in columns.
func _centre() -> float:
	return (_ratio - 1) * 0.5 / _ratio


## World position as columns, with whole numbers at their centres.
func _to_grid(world_pos: Vector3) -> Vector2:
	var p := _terrain.to_local(world_pos)
	return Vector2(p.x, p.z) / CELL + Vector2.ONE * (cells * 0.5 - _centre())


func _to_world(x: int, z: int) -> Vector3:
	var o := cells * 0.5 - _centre()
	return _terrain.to_global(Vector3((x - o) * CELL, bed[z * cells + x], (z - o) * CELL))


## The column a world position is in, or -1 off site.
func _column(world_pos: Vector3) -> int:
	var g := _to_grid(world_pos)
	var x := roundi(g.x)
	var z := roundi(g.y)
	if x < 0 or z < 0 or x >= cells or z >= cells:
		return -1
	return z * cells + x
