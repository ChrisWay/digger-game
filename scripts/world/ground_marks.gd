class_name GroundMarks
extends Node3D
## Prints that tracks, tyres and drums leave on the ground: the bars of the
## tread, flattened grass and, after a few passes or a turn on the spot, bare
## soil. They are only for show. Sinking into loose soil is [method
## DigTerrain.press].
##
## The site is split into tiles, and a tile gets its picture when something
## first drives over it. Each texel holds how deep the tread pressed (red) and
## how worn the surface is (green), and the ground shader does the rest (see
## marks.gdshaderinc).
##
## Marks belong to the surface they were made on. Where the ground has since
## risen or fallen by a couple of centimetres (dug, buried, slid) they go.

enum Kind { RUBBER_TRACK, STEEL_TRACK, TYRE, DRUM }

## One track, tyre or drum, and where it last left a mark.
class Tread extends RefCounted:
	var kind := Kind.TYRE
	var at := Vector3.ZERO    ## middle of where it meets the ground (machine local)
	var half_length := 0.0    ## of a track's flat part, 0 for something round
	var half_width := 0.15
	var pitch := 0.1          ## from one bar to the next, m
	var weight := 1.0         ## how hard it presses, about 0.5 to 1
	var phase := 0.0          ## where along the ground the first bar is, m

	var known := false        ## false until it has been somewhere
	var run := 0.0            ## distance rolled, m
	var was := Vector2.ZERO
	var was_yaw := 0.0
	var ends: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]  ## last mark at the rear, front
	var ends_run: Array[float] = [0.0, 0.0]
	var ends_yaw: Array[float] = [0.0, 0.0]
	var slip := PackedFloat32Array()  ## sideways, along the length of a track
	var profile := PackedFloat32Array()


	func _init(kind_: Kind, at_: Vector3, width: float, pitch_: float, weight_: float, length := 0.0) -> void:
		kind = kind_
		at = at_
		half_width = width * 0.5
		half_length = length * 0.5
		pitch = pitch_
		weight = weight_
		phase = half_length
		slip.resize(maxi(roundi(length / 0.25), 2) if length > 0.0 else 0)
		profile = _make_profile()


	## Forget where it was: the machine has been moved by something else.
	func lift() -> void:
		known = false


	## Depth of the print (0..1) over one pitch, matching the treads that
	## [Rig] and the machines build.
	func _make_profile() -> PackedFloat32Array:
		var out := PackedFloat32Array()
		out.resize(PROFILE)
		if kind == Kind.DRUM:
			return out
		var bar: float = {Kind.RUBBER_TRACK: 0.55, Kind.STEEL_TRACK: 0.22, Kind.TYRE: 0.34}[kind]
		var floor_: float = {Kind.RUBBER_TRACK: 0.12, Kind.STEEL_TRACK: 0.3, Kind.TYRE: 0.15}[kind]
		var soft := TEXEL / pitch
		for k in PROFILE:
			var off := absf(fposmod((k + 0.5) / PROFILE + 0.5, 1.0) - 0.5)  # from the bar's middle
			out[k] = lerpf(floor_, 1.0, clampf((bar * 0.5 - off) / soft + 0.5, 0.0, 1.0))
		return out


## The marks on one tile of the site.
class Tile extends RefCounted:
	var layer := 0
	var data := PackedByteArray()
	var marked := PackedByteArray()     ## 1 = marks in this cell of the ground
	var used := 0
	var checked := -INF                 ## when it was last held against the ground, s
	var row := 0                        ## where a check that ran out of time got to


const TILE := 4.0          ## m
const INNER := 240         ## texels across a tile
const BORDER := 8          ## and around it, copied from the next tiles for smooth sampling
const SIZE := INNER + 2 * BORDER
const TEXEL := TILE / INNER
const PROFILE := 32
## Tiles that can have marks at once (0.17 MB of graphics memory each). After
## that the marks nobody has driven over for longest go.
const MAX_TILES := 256
## Marks are made every so many metres rolled, or slid sideways.
const STEP := 0.04
const SCUFF := 0.035
## Nothing is printed this far below a tread, m.
const CLEAR := 0.12
## Lean of a tyre's bars (see [method Rig.wheel]).
const LEAN := 0.483

@export var terrain_path: NodePath
## How strongly things mark the ground. 0 turns it off.
@export_range(0.0, 1.5) var strength := 1.0
## How far the ground has to rise or fall for its marks to go, m.
@export var buried_at := 0.02
## Time per frame for checking marks against ground that has moved, ms.
@export var budget_ms := 0.7
## Ground that keeps moving is checked again this often, s.
@export var check_every := 0.15

## Smoothed time for the F3 overlay.
var stats_ms := 0.0
var _us := 0

var _terrain: DigTerrain
var _half := 64.0
var _side := 32     ## tiles along each side of the site
var _quads := 32    ## ground cells along each side of a tile
var _tiles := {}    ## tile number -> Tile
var _free: Array[int] = []
var _layers := 0
## Height of the ground when it was last marked, for each of its columns.
var _ref := PackedFloat32Array()
var _check := {}    ## tile number -> the cells of it (on the site) where the ground has moved
var _now := 0.0
var _changed := {}  ## tiles to send to the graphics card
var _send_all := false  ## all at once, as a site has just been loaded
var _clock := 0
var _textures: Texture2DArray
var _index: ImageTexture
var _index_changed := false


func _ready() -> void:
	_terrain = get_node(terrain_path) as DigTerrain
	_terrain.marks = self
	_terrain.ground_changed.connect(_on_ground_changed)
	_half = _terrain.get_half_extent()
	_side = ceili(_half * 2.0 / TILE)
	_quads = roundi(TILE / _terrain.cell_size)
	_ref = _terrain.read_all("height")
	_grow(16)
	_send_index()
	var origin := Vector2(_terrain.global_position.x, _terrain.global_position.z)
	for m: ShaderMaterial in _materials():
		m.set_shader_parameter("marks_first", origin - Vector2.ONE * _half)


# --------------------------------------------------------------------------
# Public API
# --------------------------------------------------------------------------

## [param tread] has moved with its machine to [param xf]: marks the ground it
## has just left. A track's print shows behind it, so it is made where the
## trailing end lifts off, plus wherever turning drags it sideways.
func roll(tread: Tread, xf: Transform3D) -> void:
	var t0 := Time.get_ticks_usec()
	var fwd := Vector2(-xf.basis.z.x, -xf.basis.z.z).normalized()
	var yaw := fwd.angle()
	var world := xf * tread.at
	var here := _on_site(world)
	var moved := here - tread.was
	if not tread.known or moved.length() > 0.6:
		tread.known = true
		tread.run = 0.0
		for e in 2:
			tread.ends[e] = here + fwd * tread.half_length * (e * 2.0 - 1.0)
			tread.ends_run[e] = 0.0
			tread.ends_yaw[e] = yaw
		# Staggered, so the whole track isn't scuffed in the same frame.
		for k in tread.slip.size():
			tread.slip[k] = SCUFF * (k * 0.618 - floorf(k * 0.618) - 0.5)
	elif strength > 0.0:
		tread.run += moved.dot(fwd)
		if tread.half_length > 0.0:
			_roll_track(tread, xf, here, fwd, yaw, moved, angle_difference(tread.was_yaw, yaw))
		else:
			_roll_round(tread, world, here, fwd)
	tread.was = here
	tread.was_yaw = yaw
	_us += Time.get_ticks_usec() - t0


## How deep the tread is printed (x) and how worn the ground is (y) at
## [param world_pos], both 0..1.
func mark_at(world_pos: Vector3) -> Vector2:
	var p := _on_site(world_pos)
	var tx := floori(p.x / TILE)
	var tz := floori(p.y / TILE)
	var tile: Tile = _tiles.get(tz * _side + tx)
	if tile == null or tx < 0 or tx >= _side:
		return Vector2.ZERO
	var k := ((int(p.y / TEXEL) - tz * INNER + BORDER) * SIZE + int(p.x / TEXEL) - tx * INNER + BORDER) * 2
	return Vector2(tile.data[k], tile.data[k + 1]) / 255.0


func tile_count() -> int:
	return _tiles.size()


func wipe_all() -> void:
	for t: int in _tiles:
		_free.append(_tiles[t].layer)
	_tiles.clear()
	_check.clear()
	_changed.clear()
	_index_changed = true
	_ref = _terrain.read_all("height")


func save_state() -> Dictionary:
	_check_ground(-1.0)
	var out := {}
	for t: int in _tiles:
		out[t] = [_tiles[t].data.duplicate(), _tiles[t].marked.duplicate()]
	return {"size": SIZE, "quads": _quads, "tiles": out}


## Puts back marks from [method save_state], or clears them if [param state] is
## empty. Load the ground first.
func load_state(state: Dictionary) -> void:
	wipe_all()
	var quads: int = state.get("quads", 0)
	if state.get("size") != SIZE or quads <= 0 or _quads % quads != 0:
		return
	for t: int in state.tiles:
		var tile := _add_tile(t)
		tile.data = state.tiles[t][0].duplicate()
		tile.marked = _finer(state.tiles[t][1], quads)
	_send_all = true


## Which cells of a tile have marks, from when it had [param quads] of them along
## each side, for the smaller ones there are now.
func _finer(marked: PackedByteArray, quads: int) -> PackedByteArray:
	if quads == _quads:
		return marked.duplicate()
	var each := _quads / quads
	var out := PackedByteArray()
	for z in quads:
		var row := PackedByteArray()
		for x in _quads:
			row.append(marked[z * quads + x / each])
		for k in each:
			out.append_array(row)
	return out


## [param world_pos] in metres from the corner of the site (x, z).
func _on_site(world_pos: Vector3) -> Vector2:
	var p := _terrain.to_local(world_pos)
	return Vector2(p.x + _half, p.z + _half)


# --------------------------------------------------------------------------
# Making marks
# --------------------------------------------------------------------------

func _roll_track(tread: Tread, xf: Transform3D, here: Vector2, fwd: Vector2, yaw: float, moved: Vector2,
		turned: float) -> void:
	var right := Vector2(-fwd.y, fwd.x)
	for e in 2:
		var side := e * 2.0 - 1.0
		var end := here + fwd * tread.half_length * side
		var left := end - tread.ends[e]
		var away := left.dot(fwd) * -side
		if away > 0.0 and away < STEP:
			continue
		if away >= STEP:
			_print_strip(tread, xf * (tread.at + Vector3(0.0, 0.0, -tread.half_length * side)), tread.ends[e], left,
					right, tread.ends_run[e] + tread.half_length * side, tread.run - tread.ends_run[e],
					absf(angle_difference(tread.ends_yaw[e], yaw)))
		tread.ends[e] = end
		tread.ends_run[e] = tread.run
		tread.ends_yaw[e] = yaw
	# Turning drags the ends sideways, which tears up the ground. (Seen from
	# above, a positive turn swings the front to the right.)
	var across := moved.dot(right)
	if absf(across) + absf(turned) < 1e-6:
		return
	var n := tread.slip.size()
	var part := tread.half_length * 2.0 / n
	for k in n:
		var f := (k + 0.5) * part - tread.half_length
		tread.slip[k] += across + turned * f
		if absf(tread.slip[k]) < SCUFF:
			continue
		tread.slip[k] = 0.0
		var ground := _ground_under(xf * (tread.at + Vector3(0.0, 0.0, -f)))
		if ground.x > 0.0:
			_stamp(tread, here + fwd * (f - part * 0.5), fwd * part, right, tread.run + f - part * 0.5, part,
					ground.x * tread.weight, 0.13 * ground.y * tread.weight, 0.85)


func _roll_round(tread: Tread, world: Vector3, here: Vector2, fwd: Vector2) -> void:
	var left := here - tread.ends[0]
	if left.length() < STEP:
		return
	# It points the way it rolls, whichever way it is steered.
	var ahead := left.normalized() * (1.0 if left.dot(fwd) >= 0.0 else -1.0)
	var yaw := ahead.angle()
	_print_strip(tread, world, tread.ends[0], left, Vector2(-ahead.y, ahead.x), tread.ends_run[0],
			left.dot(ahead), minf(absf(angle_difference(tread.ends_yaw[0], yaw)), 0.2))
	tread.ends[0] = here
	tread.ends_run[0] += left.dot(ahead)
	tread.ends_yaw[0] = yaw


## Prints the strip of ground from [param from] on along [param along], with
## the tread running from [param s] to s + [param ds] metres on it.
## [param bend] is how far it has turned since the strip before.
func _print_strip(tread: Tread, world: Vector3, from: Vector2, along: Vector2, right: Vector2, s: float, ds: float,
		bend: float) -> void:
	# The end of a track lifts a little on a bump, but its middle was down here.
	var ground := _ground_under(world, CLEAR + 0.15 * tread.half_length)
	if ground.x <= 0.0:
		return
	# A little longer in a bend, or the outside would have gaps.
	var more := 1.0 + bend * tread.half_width / along.length()
	var drum := tread.kind == Kind.DRUM
	_stamp(tread, from, along * more, right, s, ds * more, ground.x * tread.weight,
			(0.2 if drum else 0.32) * ground.y * tread.weight, 0.08 if drum else 0.35)


## How deep a tread prints (x) and how quickly it wears the surface (y) at
## [param world], from how soft and how wet the ground is. Zero if it is more
## than [param clear] metres off the ground.
func _ground_under(world: Vector3, clear := CLEAR) -> Vector2:
	var p := _on_site(world)
	if p.x <= 0.0 or p.y <= 0.0 or p.x >= _half * 2.0 or p.y >= _half * 2.0:
		return Vector2.ZERO
	if world.y - _terrain.get_height_at(world) > clear:
		return Vector2.ZERO
	var cover := _terrain.cover_at(world)
	var soft := clampf(cover.y / 0.1, 0.0, 1.0) * (1.0 - cover.z)
	var wet := _terrain.moisture
	if _terrain.water and _terrain.water.depth_at(world) > 0.0:
		wet = 1.0
	return Vector2(lerpf(0.6, 1.0, maxf(soft, wet)), lerpf(1.0, 1.7, wet)) * strength


## Prints [param tread] on the parallelogram from [param from] along
## [param along], as wide as the tread along [param right]. [param depth] is how
## deep it goes, [param wear] how much of what is left of the surface it wears
## off, and [param keep] how much of an older print shows through.
func _stamp(tread: Tread, from: Vector2, along: Vector2, right: Vector2, s: float, ds: float, depth: float,
		wear: float, keep: float) -> void:
	var o := from / TEXEL
	var a := along / TEXEL
	var hw := tread.half_width / TEXEL
	var r := right * hw
	var det := a.x * r.y - a.y * r.x
	if absf(det) < 1e-4:
		return
	var box := Rect2(o - r, Vector2.ZERO).expand(o + r).expand(o + a - r).expand(o + a + r)
	var x_lo := maxi(floori(box.position.x), 0)
	var z_lo := maxi(floori(box.position.y), 0)
	var x_hi := mini(ceili(box.end.x), _side * INNER - 1)
	var z_hi := mini(ceili(box.end.y), _side * INNER - 1)
	if x_lo > x_hi or z_lo > z_hi:
		return
	_note_ground(x_lo, z_lo, x_hi, z_hi)
	_clock += 1
	var profile := tread.profile
	var tyre := tread.kind == Kind.TYRE
	var drum := tread.kind == Kind.DRUM
	var lean := LEAN * tread.half_width if tyre else 0.0
	var start := (s - tread.phase) / tread.pitch
	var per_t := ds / tread.pitch
	depth = minf(depth, 1.0) * 255.0
	wear = clampf(wear, 0.0, 1.0)
	# How t (0..1 along) and u (-1..1 across) change with x and z.
	var t_x := r.y / det
	var t_z := -r.x / det
	var u_x := -a.y / det
	var u_z := a.x / det
	for tz in range(maxi(z_lo - BORDER, 0) / INNER, mini((z_hi + BORDER) / INNER, _side - 1) + 1):
		for tx in range(maxi(x_lo - BORDER, 0) / INNER, mini((x_hi + BORDER) / INNER, _side - 1) + 1):
			var number := tz * _side + tx
			var left := tx * INNER - BORDER
			var top := tz * INNER - BORDER
			var tile: Tile = _tiles.get(number)
			if tile == null:
				tile = _add_tile(number)
			tile.used = _clock
			_changed[number] = true
			var data := tile.data
			tile.data = PackedByteArray()  # one owner, or changing it copies it all
			for z in range(maxi(z_lo, top), mini(z_hi, top + SIZE - 1) + 1):
				var dz := z + 0.5 - o.y
				# The part of this row inside: where t and u are both in range.
				var x0 := -INF
				var x1 := INF
				if absf(t_x) > 1e-6:
					var p := (0.0 - dz * t_z) / t_x
					var q := (1.0 - dz * t_z) / t_x
					x0 = maxf(x0, minf(p, q))
					x1 = minf(x1, maxf(p, q))
				elif dz * t_z < 0.0 or dz * t_z >= 1.0:
					continue
				if absf(u_x) > 1e-6:
					var p := (-1.0 - dz * u_z) / u_x
					var q := (1.0 - dz * u_z) / u_x
					x0 = maxf(x0, minf(p, q))
					x1 = minf(x1, maxf(p, q))
				elif absf(dz * u_z) > 1.0:
					continue
				if x1 <= x0:
					continue
				var from_x := maxi(ceili(x0 + o.x - 0.5), left)
				var to_x := mini(ceili(x1 + o.x - 0.5), left + SIZE)
				if from_x >= to_x:
					continue
				_flag(tile, from_x - left - BORDER, to_x - left - BORDER, z - top - BORDER)
				var k := ((z - top) * SIZE + from_x - left) * 2
				for x in range(from_x, to_x):
					var dx := x + 0.5 - o.x
					var u := dx * u_x + dz * u_z
					var c := start + (dx * t_x + dz * t_z) * per_t
					if tyre:
						c += absf(u) * lean / tread.pitch + (0.5 if u > 0.0 else 0.0)
					var print_ := profile[int((c - floorf(c)) * PROFILE) & (PROFILE - 1)] * depth
					var edge := 1.0 - absf(u)
					if drum:
						if edge * hw < 1.2:
							print_ = depth * 0.55  # the edge cuts in a little
					elif edge < 0.12:
						print_ *= 0.4 + edge * 5.0
					data[k] = int(maxf(print_, data[k] * keep))
					data[k + 1] = int(minf(data[k + 1] + (255.0 - data[k + 1]) * wear + 0.5, 255.0))
					k += 2
			tile.data = data


## Notes which cells of the ground have marks in, for one row of texels.
func _flag(tile: Tile, x0: int, x1: int, z: int) -> void:
	if z < 0 or z >= INNER:
		return
	var row := z * _quads / INNER * _quads
	for q in range(clampi(x0, 0, INNER - 1) * _quads / INNER, clampi(x1 - 1, 0, INNER - 1) * _quads / INNER + 1):
		tile.marked[row + q] = 1


## The marks being made (in texels) belong to the ground as it is now.
func _note_ground(x_lo: int, z_lo: int, x_hi: int, z_hi: int) -> void:
	var per := float(_quads) / INNER
	var from := Vector2i(int(x_lo * per), int(z_lo * per))
	var rect := _terrain._clip(Rect2i(from, Vector2i(int(x_hi * per), int(z_hi * per)) + Vector2i.ONE * 2 - from))
	var k := 0
	var now := _terrain.heights(rect)
	for z in range(rect.position.y, rect.end.y):
		var i := _terrain._idx(rect.position.x, z)
		for x in rect.size.x:
			_ref[i] = now[k]
			i += 1
			k += 1


func _add_tile(number: int) -> Tile:
	if _free.is_empty():
		if _layers < MAX_TILES:
			_grow(_layers * 2)
		else:
			var oldest := -1
			for t: int in _tiles:
				if oldest < 0 or _tiles[t].used < _tiles[oldest].used:
					oldest = t
			_free.append(_tiles[oldest].layer)
			_tiles.erase(oldest)
			_check.erase(oldest)
			_changed.erase(oldest)
	var tile := Tile.new()
	tile.layer = _free.pop_back()
	tile.used = _clock
	tile.data.resize(SIZE * SIZE * 2)
	tile.marked.resize(_quads * _quads)
	_tiles[number] = tile
	_changed[number] = true
	_index_changed = true
	return tile


# --------------------------------------------------------------------------
# Losing them again
# --------------------------------------------------------------------------

func _on_ground_changed(rect: Rect2i) -> void:
	if _tiles.is_empty() or not rect.has_area():
		return
	for tz in range(maxi(rect.position.y - 1, 0) / _quads, mini(rect.end.y / _quads, _side - 1) + 1):
		for tx in range(maxi(rect.position.x - 1, 0) / _quads, mini(rect.end.x / _quads, _side - 1) + 1):
			var number := tz * _side + tx
			if _tiles.has(number):
				# A column is a corner of the cells before it as well.
				var part := Rect2i(rect.position - Vector2i.ONE, rect.size + Vector2i.ONE).intersection(
						Rect2i(tx * _quads, tz * _quads, _quads, _quads))
				if part.has_area():
					_check[number] = part.merge(_check[number]) if _check.has(number) else part


## Wipes marks off ground that has moved, for up to [param limit_ms]. Without a
## limit (-1) it checks everything there is to check.
func _check_ground(limit_ms: float) -> void:
	var t0 := Time.get_ticks_usec()
	for number: int in _check.keys():
		var tile: Tile = _tiles.get(number)
		if tile and limit_ms >= 0.0 and _now - tile.checked < check_every:
			continue
		var part: Rect2i = _check[number]
		_check.erase(number)
		if tile == null:
			continue
		var until := t0 + limit_ms * 1000.0 if limit_ms >= 0.0 else INF
		var from := tile.row if limit_ms >= 0.0 and tile.row > part.position.y and tile.row < part.end.y else part.position.y
		tile.row = _check_tile(number, tile, part, from, until)
		if tile.row < part.end.y:  # out of time: carry on from there
			_check[number] = part
			return
		tile.row = 0
		tile.checked = _now
		if from > part.position.y:
			# The ground may have moved again in the rows before that.
			_check[number] = Rect2i(part.position, Vector2i(part.size.x, from - part.position.y))
		if Time.get_ticks_usec() > until:
			return


## Checks the cells of a tile that are in [param part] (counted across the site),
## row by row starting at [param from], until the clock says [param until]
## (microseconds). Returns the row it got to.
func _check_tile(number: int, tile: Tile, part: Rect2i, from: int, until: float) -> int:
	var n := _terrain.verts_per_side
	# Each cell has a column at its four corners.
	var now := _terrain.heights(Rect2i(part.position.x, from, part.size.x + 1, part.end.y - from + 1))
	var w := part.size.x + 1
	var left := number % _side * _quads
	var top := number / _side * _quads
	var least := buried_at * 0.6
	for z in range(from, part.end.y):
		var m := (z - top) * _quads - left
		for x in range(part.position.x, part.end.x):
			if tile.marked[m + x] == 0:
				continue
			var i := z * n + x
			var k := (z - from) * w + x - part.position.x
			var d00 := absf(now[k] - _ref[i])
			var d10 := absf(now[k + 1] - _ref[i + 1])
			var d01 := absf(now[k + w] - _ref[i + n])
			var d11 := absf(now[k + w + 1] - _ref[i + n + 1])
			if maxf(maxf(d00, d10), maxf(d01, d11)) > least:
				_wipe(number, tile, x - left, z - top, d00, d10, d01, d11)
		if Time.get_ticks_usec() > until:
			return z + 1
	return part.end.y


## Wipes the marks in one cell of the ground where it has moved too far, given
## how far it has at the cell's corners. They end in a ragged edge.
func _wipe(number: int, tile: Tile, qx: int, qz: int, d00: float, d10: float, d01: float, d11: float) -> void:
	var all := minf(minf(d00, d10), minf(d01, d11)) > buried_at * 1.4
	var per := float(INNER) / _quads
	# Taken out while it is changed: with two owners every write would copy it.
	var data := tile.data
	tile.data = PackedByteArray()
	var gone := true      # nothing left in this cell
	var touched := false
	for z in range(ceili(qz * per - 0.5), ceili((qz + 1) * per - 0.5)):
		var fz := (z + 0.5) / per - qz
		var l := lerpf(d00, d01, fz)
		var r := lerpf(d10, d11, fz)
		for x in range(ceili(qx * per - 0.5), ceili((qx + 1) * per - 0.5)):
			var k := ((z + BORDER) * SIZE + x + BORDER) * 2
			if data[k] == 0 and data[k + 1] == 0:
				continue
			if not all:
				var rough := (((x * 73856093) ^ (z * 19349663)) >> 5 & 255) / 255.0
				if lerpf(l, r, (x + 0.5) / per - qx) < buried_at * (0.6 + 0.8 * rough):
					gone = false
					continue
			touched = true
			data[k] = 0
			data[k + 1] = 0
			if x < BORDER or z < BORDER or x >= INNER - BORDER or z >= INNER - BORDER:
				_wipe_copies(number, x, z)
	tile.data = data
	if gone:
		tile.marked[qz * _quads + qx] = 0
	if touched:
		_changed[number] = true


## Wipes a texel near the edge of a tile from the borders of the tiles next to it.
func _wipe_copies(number: int, x: int, z: int) -> void:
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var tx := number % _side + dx
			var x2 := x - dx * INNER + BORDER
			var z2 := z - dz * INNER + BORDER
			if dx == 0 and dz == 0 or tx < 0 or tx >= _side or x2 < 0 or z2 < 0 or x2 >= SIZE or z2 >= SIZE:
				continue
			var other: Tile = _tiles.get(number + dz * _side + dx)
			if other:
				other.data[(z2 * SIZE + x2) * 2] = 0
				other.data[(z2 * SIZE + x2) * 2 + 1] = 0
				_changed[number + dz * _side + dx] = true


# --------------------------------------------------------------------------
# Drawing
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_now += delta
	_check_ground(budget_ms)
	var sent := 0
	for number: int in _changed.keys():
		_send(_tiles[number])
		_changed.erase(number)
		sent += 1
		if sent >= 6 and not _send_all:
			break
	_send_all = false
	if _index_changed:
		_send_index()
	stats_ms = lerpf(stats_ms, (_us + Time.get_ticks_usec() - t0) / 1000.0, 0.1)
	_us = 0


func _send(tile: Tile) -> void:
	_textures.update_layer(_picture(tile.data), tile.layer)


func _picture(data: PackedByteArray) -> Image:
	var img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RG8, data)
	img.generate_mipmaps()
	return img


## Which layer of the pictures each tile is in, plus one (0 = no marks).
func _send_index() -> void:
	_index_changed = false
	var layers := PackedFloat32Array()
	layers.resize(_side * _side)
	for t: int in _tiles:
		layers[t] = _tiles[t].layer + 1.0
	var img := Image.create_from_data(_side, _side, false, Image.FORMAT_RF, layers.to_byte_array())
	if _index:
		_index.update(img)
		return
	_index = ImageTexture.create_from_image(img)
	for m: ShaderMaterial in _materials():
		m.set_shader_parameter("marks_index", _index)


## Makes room for [param count] tiles.
func _grow(count: int) -> void:
	var blank := PackedByteArray()
	blank.resize(SIZE * SIZE * 2)
	var empty := _picture(blank)
	var pictures: Array[Image] = []
	pictures.resize(count)
	pictures.fill(empty)
	for t: int in _tiles:
		pictures[_tiles[t].layer] = _picture(_tiles[t].data)
	for layer in range(count - 1, _layers - 1, -1):
		_free.append(layer)
	_layers = count
	_textures = Texture2DArray.new()
	_textures.create_from_images(pictures)
	for m: ShaderMaterial in _materials():
		m.set_shader_parameter("marks_tex", _textures)


func _materials() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	for m: Material in [_terrain.terrain_material, _terrain.chunks.clod_material]:
		if m is ShaderMaterial:
			out.append(m)
	return out
