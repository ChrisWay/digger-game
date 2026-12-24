class_name BucketSoil
extends RefCounted
## Soil handling for any bucket (excavator, backhoe, front loader).
##
## Each physics frame the bucket's cutting edge carves away whatever terrain
## lies above it. While there is room and the bucket is moving mouth-first,
## the soil goes into the bucket; otherwise it heaps up ahead of the edge.
## How much the bucket can hold depends on how far its mouth is tipped, and
## anything above that pours out over the lip as falling soil clumps.
## Volume is conserved per material throughout.

var capacity := 0.06
## A bucket heaps up to this much over its rim before it stops cutting.
const HEAP := 1.15
## Pressure (Pa) undisturbed clay holds before a tool breaks through (GUESS).
const BEARING_PRESSURE := 300000.0
## Force it takes to cut undisturbed clay, per m^2 of the slice taken (Pa). A
## GUESS within the usual range for digging firm soil (50 to 200 kPa).
const CUT_PRESSURE := 90000.0
var width := 0.45
## Cutting edge centre, in the bucket node's local space.
var edge_local := Vector3.ZERO
## Direction the mouth opens, in the bucket node's local space.
var mouth_local := Vector3.DOWN
## Where spilled soil leaves the bucket, in local space.
var lip_local := Vector3.ZERO
## Native soil (m^3/s) the edge can break before the hydraulics slow.
var breakout_rate := 0.08
## Direction the teeth point (hinge to tip), in the bucket node's local
## space. Defaults to the direction of [member edge_local].
var tooth_local := Vector3.ZERO

var fill := 0.0
var load_mix: Array[float] = Soil.empty()
## 0..1: how freely the arm moved last frame given what the bucket is
## buried in (1 = in the air). Set by the machine, used for engine sound.
var resistance := 1.0
## World position of the cutting edge as of the last update (for the HUD's
## grade readout). Only valid once [member has_edge] is true.
var edge_world := Vector3.ZERO
var has_edge := false
## Told what the bucket is scraping through and when it hits the ground.
var noise: GroundNoise
var _in_ground := false
var _fall := 0.0  ## how fast it was coming down last step, m/s

## Points over the outside of the bucket's back, in local space
## (see [method set_shell]).
var _shell := PackedVector3Array()
## Which way the back runs at each of those (unit).
var _shell_slope := PackedVector3Array()
var _shell_forward := Vector3.FORWARD
## The same back as a (z, y) line, cutting edge included.
var _profile := PackedVector2Array()
## Where the back rests on ground that holds it (local), and how far it is
## into it (m, 0 = not resting). See [method find_rest].
var rest_local := Vector3.ZERO
var rest_depth := 0.0
## How far the ground there still gives way to it: 1 for fresh loose soil (or
## nothing there), 0 for firm ground.
var rest_give := 1.0
## The back settles this far into firm ground.
const REST_SINK := 0.02
## The back clears loose soil to this far below it, so that a little sliding back
## in and the clods on it don't show through the bucket's floor.
const CLEARANCE := 0.05
## Pushing down this far packs loose soil firm (GUESS).
const PACK_DEPTH := 0.15
## Soil the bucket pushes along is heaped up no steeper than this: a little
## gentler than loose soil slides at.
const HEAP_SLOPE := 0.5
## How far that heap can spread: patches ahead of the face, and past each end.
const HEAP_ROWS := 6
const HEAP_ENDS := 2

var _prev_xf := Transform3D.IDENTITY
var _has_prev := false


func update(node: Node3D, terrain: DigTerrain, particles: SoilParticles, delta: float) -> void:
	var xf := node.global_transform
	var edge := xf * edge_local
	edge_world = edge
	has_edge = true
	var was := _prev_xf if _has_prev else xf
	_prev_xf = xf
	_has_prev = true
	var vel := (edge - was * edge_local) / maxf(delta, 1e-4)
	var mouth := (xf.basis * mouth_local).normalized()
	# How much the bucket can hold at its current tilt.
	var holds := capacity * clampf((mouth.dot(Vector3.UP) + 0.6) / 0.9, 0.0, 1.0)
	var solid_cut := 0.0
	var speed := vel.length()
	var cut_mix: Array[float] = Soil.empty()
	var cut_total := 0.0
	var in_ground := edge.y < terrain.get_height_at(edge)
	if speed > 0.1 and terrain.water and terrain.water.submerged(edge) > 0.0:
		terrain.water.stir(edge, vel, width * 0.6)
	if speed > 0.02:
		var side := xf.basis.x.normalized()
		var n := maxi(1, int(ceil(width / 0.5)))
		var r := width / (2.0 * n) * 1.3
		# A full bucket can't scoop. Pulled on along the ground it ploughs: soil
		# boils up ahead of it.
		var scooping := vel.normalized().dot(mouth) > -0.2 and fill < capacity * HEAP * 0.999
		var flat := Vector3(vel.x, 0.0, vel.z)
		# Heel-first or sideways, the bucket can only shove soil along the
		# ground ahead of it (back-dragging). Pressed mostly straight down
		# or up that way, there is nowhere for it to go, so it cuts nothing:
		# the ground just resists (see freedom()).
		var can_push := flat.length() > speed * 0.3
		if scooping or can_push:
			# Scooping cuts only what the bucket can take (heaped a little over
			# its rim). Before, a full bucket kept cutting and dropped the soil
			# just ahead of the edge, inside the next frame's cut, so the same
			# soil was cut and dropped again every frame and the ground
			# flickered.
			# Shoving moves only what the bucket's side or back sweeps through.
			# Without that limit a deep bucket threw the whole depth of ground
			# above it onto one spot, which shot up in a spike.
			# Turning about its hinge it sweeps half of what it does moving
			# along whole.
			var moved := (edge - was * edge_local + xf.origin - was.origin) * 0.5
			moved.y = 0.0
			var swept := width * edge_local.length() * minf(moved.length(), 0.25)
			var limit := maxf(capacity * HEAP - fill, 0.0) if scooping else swept
			for k in n:
				var off := (float(k) + 0.5) / n - 0.5
				var p := edge + side * off * width
				if p.y < terrain.get_height_at(p) and limit - cut_total > 1e-7:
					var c := terrain.carve(p, r, p.y, limit - cut_total, cut_mix)
					cut_total += c.x
					solid_cut += c.y
			if cut_total > 0.0:
				if scooping:
					for m in Soil.COUNT:
						load_mix[m] += cut_mix[m]
					fill = Soil.total(load_mix)
				else:
					# Heap it up clear of the next cut so it is pushed along,
					# not cut again on the spot. A lot at once goes over a
					# wider patch, as a heap would.
					var dep_r := maxf(maxf(width * 0.3, 0.2), 1.4 * pow(cut_total, 1.0 / 3.0))
					var dir := Vector2(flat.x, flat.z).normalized()
					var along := Vector3(-dir.y, 0.0, dir.x)
					var face := width * absf(along.dot(side)) + absf(along.dot(edge - xf.origin))
					_heap_against(terrain, Vector2(edge.x, edge.z) + dir * (r + dep_r + 0.1), dir, face, dep_r,
							cut_total, cut_mix)
	if noise:
		_make_noise(xf, vel, terrain, cut_mix, solid_cut / cut_total if cut_total > 0.0 else -1.0, in_ground)
	_push_soil(xf, was, terrain, delta)
	# Spill whatever the bucket can't hold at its current tilt, once it is
	# out of the ground: while the edge is buried the ground around it keeps
	# the load in (otherwise soil would pour out of an open bucket as fast
	# as it is cut, land in front of it and be cut again).
	var heaped := holds * HEAP
	var buried := edge.y < terrain.get_height_at(edge) - 0.02
	if fill > heaped + 1e-6 and not buried:
		var amount := minf(fill - heaped, maxf((fill - heaped) * 6.0, capacity * 0.5) * delta)
		var poured := take(amount)
		var lip := xf * lip_local
		if particles:
			particles.spawn(lip, vel * 0.5, poured, width * 0.35)
		else:
			terrain.deposit(lip, width * 0.5, amount, poured)


## Tells [member noise] what the bucket did this step. [param firm] is the share
## of what it cut that was undisturbed, or below 0 if it cut nothing.
func _make_noise(xf: Transform3D, vel: Vector3, terrain: DigTerrain, cut_mix: Array[float], firm: float,
		in_ground: bool) -> void:
	var edge := xf * edge_local
	var touching := in_ground
	if not touching and rest_give < 0.9:
		# Landing on its back or dragging it. This may be from a while ago if it
		# isn't in use.
		var back := xf * rest_local
		touching = back.y < terrain.get_height_at(back) + CLEARANCE + 0.03
	if touching:
		var hard := clampf(terrain.dig_strength_at(edge + Vector3.DOWN * 0.03) * 1.5, 0.0, 1.0) if firm < 0.0 else firm
		if not _in_ground and _has_prev:
			# It may already have been stopped by the ground this step.
			noise.hit(maxf(-vel.y, _fall), lerpf(0.35, 0.8, hard))
		noise.steel(cut_mix if firm >= 0.0 else Soil.pure(terrain.surface_material_at(edge)), vel.length(), hard)
	_in_ground = touching
	_fall = -vel.y


## Describes the outside of the bucket from its [param profile], a (z, y) line
## from the hinge to the cutting edge. [param forward] is the way its floor
## points when it lies flat.
func set_shell(profile: PackedVector2Array, forward: Vector3) -> void:
	_shell.clear()
	_shell_slope.clear()
	_profile = profile
	_shell_forward = forward.normalized()
	# Clear of the sides, where the ground slopes up to what is left standing
	# beside the bucket.
	var across: Array[float] = [-0.3, 0.0, 0.3]
	# Not the cutting edge itself: that cuts instead of resting.
	for k in profile.size() - 1:
		var run := (profile[k + 1] - profile[maxi(k - 1, 0)]).normalized()
		for x in across:
			_shell.append(Vector3(x * width, profile[k].y, profile[k].x))
			_shell_slope.append(Vector3(0.0, run.y, run.x))


## 1 with the bucket lying on its back, 0 with its teeth pointing down into the
## ground, where the back follows the teeth into the cut.
func _lying(xf: Transform3D) -> float:
	return 1.0 - smoothstep(0.55, 0.8, -(xf.basis * _shell_forward).normalized().y)


## Finds where the back of the bucket bears hardest on the ground, if anywhere,
## and stores it in [member rest_local], [member rest_depth] and
## [member rest_give].
func find_rest(node: Node3D, terrain: DigTerrain) -> void:
	rest_depth = 0.0
	rest_give = 1.0
	var xf := node.global_transform
	if _shell.is_empty() or xf.origin.y > terrain.get_height_at(xf.origin) + edge_local.length() * 1.5:
		return
	var lying := _lying(xf)
	if lying <= 0.01:
		return
	# Tipped up, more and more of it follows the teeth into the cut.
	var spare := (1.0 / lying - 1.0) * edge_local.length() * 0.3
	# Loose soil packs down before it holds, this far at most.
	var soft := terrain.sink_depth * DigTerrain.SINK_SHARE
	var least := soft
	for k in _shell.size():
		var p := _shell[k]
		# Only where it faces the ground: soil banked up against its ends holds
		# nothing up.
		if absf((xf.basis * _shell_slope[k]).y) > 0.6:
			continue
		var w := xf * p
		w.y += spare - REST_SINK
		var left := w.y - terrain.get_firm_height_at(w)
		if left > soft + 0.05:
			continue
		# It takes hold over the last few centimetres above the surface: all at
		# once, a bucket sliding over uneven ground was dropped and caught again.
		left += maxf(w.y + REST_SINK - CLEARANCE - terrain.get_height_at(w), 0.0) * 5.0
		if left < least:
			least = left
			rest_local = p
	rest_depth = maxf(-least, 0.0)
	rest_give = clampf(least / soft, 0.0, 1.0)


## Force (N) the ground holds up the back of the bucket with (see
## [method bearing]). Loose soil holds it better the further it has packed down.
func rest_bearing(node: Node3D, terrain: DigTerrain) -> float:
	var at := node.global_transform * rest_local + Vector3.DOWN * 0.05
	# Spoil packs under a flat push, so it holds better than it cuts.
	return BEARING_PRESSURE * maxf(terrain.dig_strength_at(at), 0.35) * width * edge_local.length() * 0.7 * (1.0 - rest_give)


## The underside of the bucket as it is at [param xf]: how low it reaches at each
## distance along the ground from its hinge. The bucket is the same all the way
## across, so that is all there is to it.
class Underside:
	var at := Vector2.ZERO      ## the hinge, from above
	var side := Vector2.RIGHT   ## across the bucket
	var along := Vector2.DOWN   ## along it, square to that
	var lean := 0.0             ## rise per metre to the side
	var from := 0.0             ## where [member low] starts, m along
	var to := 0.0
	var low := PackedFloat32Array()
	var bottom := INF
	var top := -INF             ## its rim

	const STEP := 0.05

	func _init(xf: Transform3D, profile: PackedVector2Array) -> void:
		at = Vector2(xf.origin.x, xf.origin.z)
		var across := xf.basis.x.normalized()
		side = Vector2(across.x, across.z).normalized()
		along = Vector2(-side.y, side.x)
		lean = across.y / maxf(Vector2(across.x, across.z).length(), 0.1)
		var line := PackedVector2Array()
		from = INF
		to = -INF
		for q in profile:
			var w := xf * Vector3(0.0, q.y, q.x)
			var p := Vector2((Vector2(w.x, w.z) - at).dot(along), w.y)
			line.append(p)
			from = minf(from, p.x)
			to = maxf(to, p.x)
			bottom = minf(bottom, p.y)
			top = maxf(top, p.y)
		low.resize(int(ceil((to - from) / STEP)) + 1)
		low.fill(INF)
		for k in line.size() - 1:
			var a := line[k] if line[k].x < line[k + 1].x else line[k + 1]
			var b := line[k + 1] if line[k].x < line[k + 1].x else line[k]
			var first := int(floor((a.x - from) / STEP))
			var last := mini(int(ceil((b.x - from) / STEP)), low.size() - 1)
			for i in range(first, last + 1):
				var t := clampf((from + i * STEP - a.x) / maxf(b.x - a.x, 1e-5), 0.0, 1.0)
				low[i] = minf(low[i], lerpf(a.y, b.y, t))
		# The ground is straight from one grid point to the next: where the
		# bucket slopes up steeply that would cut through it, so keep to the
		# lowest near each spot.
		var line_low := low.duplicate()
		for i in low.size():
			low[i] = minf(line_low[i], minf(line_low[maxi(i - 1, 0)], line_low[mini(i + 1, low.size() - 1)]))

	## Height of the underside over [param p], or INF if that is more than
	## [param margin] outside the bucket.
	func over(p: Vector2, half_width: float, margin: float) -> float:
		var d := p - at
		var x := d.dot(side)
		var s := d.dot(along)
		if absf(x) > half_width + margin or s < from - margin or s > to + margin:
			return INF
		var g := (clampf(s, from, to) - from) / STEP
		var i := mini(int(g), low.size() - 1)
		return lerpf(low[i], low[mini(i + 1, low.size() - 1)], g - i) + lean * clampf(x, -half_width, half_width)

	## How far it reaches from the hinge towards [param dir] (unit).
	func reach(dir: Vector2, half_width: float) -> float:
		var s := dir.dot(along)
		return absf(dir.dot(side)) * half_width + maxf(s * from, s * to)


## The back of the bucket is solid: loose soil it moves into is pushed along
## ahead of it, or out to either side where it only goes down, and what it goes
## down on is packed. So dragged over a heap it strikes the top off, and the heap
## never stands inside it. Where the ground is higher than the bucket's rim, each
## spot loses only what the back moved through: a bucket curled deep in loose soil
## has metres of it on top, and throwing all of that aside shot up in a spike.
func _push_soil(xf: Transform3D, was: Transform3D, terrain: DigTerrain, delta: float) -> void:
	if _profile.is_empty():
		return
	var moved := (xf * (edge_local * 0.5)) - (was * (edge_local * 0.5))
	var flat := Vector2(moved.x, moved.z)
	# Digging, the back follows the teeth into the cut and pushes nothing.
	var mouth := xf.basis * mouth_local
	var heel_first := 0.0
	if flat.length() > 0.02 * delta:
		heel_first = clampf(-flat.normalized().dot(Vector2(mouth.x, mouth.z)) * 2.0, 0.0, 1.0)
	var part := maxf(_lying(xf), heel_first)
	if part <= 0.0 or moved.length() + (xf.basis.z - was.basis.z).length() < 0.02 * delta:
		return
	var now := Underside.new(xf, _profile)
	var half := width * 0.5
	var margin := terrain.cell_size * 0.5
	var area := Rect2(now.at + now.along * now.from, Vector2.ZERO)
	for end: float in [now.from, now.to]:
		for x: float in [-half, half]:
			area = area.expand(now.at + now.along * end + now.side * x)
	var a := terrain._world_to_grid(Vector3(area.position.x, 0.0, area.position.y)).ceil()
	var b := terrain._world_to_grid(Vector3(area.end.x, 0.0, area.end.y)).floor()
	var rect := terrain._clip(Rect2i(Vector2i(a), Vector2i(b - a) + Vector2i.ONE).grow(1))
	var corner := terrain.to_global(Vector3(-0.5, 0.0, -0.5) * terrain.cells * terrain.cell_size)
	var before := Underside.new(was, _profile)
	var sunk := maxf(-moved.y, 0.0)
	var heights := terrain.heights(rect)
	var k := -1
	var columns := PackedInt32Array()
	var down_to := PackedFloat32Array()
	var most := PackedFloat32Array()
	var pack := PackedFloat32Array()
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			k += 1
			var p := Vector2(corner.x + x * terrain.cell_size, corner.z + z * terrain.cell_size)
			var y := now.over(p, half, margin) - CLEARANCE
			if heights[k] + corner.y < y - 0.005:
				continue
			var y_was := before.over(p, half, margin) - CLEARANCE
			var drop := now.top - y if y_was == INF else maxf(y_was - y, 0.0)
			columns.append(terrain._idx(x, z))
			down_to.append(y)
			most.append(drop * part)
			# What it slides over packs less than what it is pressed down on.
			pack.append(minf(drop, sunk + 0.3 * drop) / PACK_DEPTH)
	# Soil pushed onto a parked machine's bucket from elsewhere stays there, mostly:
	# shifting on its wheels a little, the bucket threw it all back out.
	var limit := 1.5 * width * edge_local.length() * moved.length()
	var mix := Soil.empty()
	var cut := terrain.strike_off(rect, columns, down_to, most, pack, lerpf(now.bottom, now.top, part), limit, mix)
	if cut <= 0.0:
		return
	if flat.length() > absf(moved.y) * 0.5:
		_heap_up(terrain, now, flat.normalized(), cut, mix)
	else:
		_heap_up(terrain, now, now.along, cut * 0.5, mix)
		_heap_up(terrain, now, -now.along, cut * 0.5, mix)


## Heaps [param volume] of soil up just clear of the bucket on the side facing
## [param dir], along the face that pushes it.
func _heap_up(terrain: DigTerrain, under: Underside, dir: Vector2, volume: float, mix: Array[float]) -> void:
	var spill := maxf(maxf(width * 0.25, 0.2), 1.4 * pow(volume, 1.0 / 3.0))
	var across := dir.orthogonal()
	var left := under.reach(across, width * 0.5)
	var right := under.reach(-across, width * 0.5)
	var middle := under.at + dir * (under.reach(dir, width * 0.5) + spill + terrain.cell_size * 0.5) \
			+ across * (left - right) * 0.5
	_heap_against(terrain, middle, dir, left + right, spill, volume, mix)


## Adds [param volume] of soil to the heap that a face [param face] metres wide
## pushes along towards [param dir] (unit), in patches of [param radius].
## [param middle] is the nearest spot to the face it can go. A heap can't stand
## steeper than it slides, so once it is high against the face, more runs down its
## front and out past the ends. Always dropping it in the same place piled it up
## faster than it could slide off, into a spike twice as high as the bucket.
func _heap_against(terrain: DigTerrain, middle: Vector2, dir: Vector2, face: float, radius: float, volume: float,
		mix: Array[float]) -> void:
	var across := dir.orthogonal()
	var spots := maxi(1, ceili(face / radius))
	var gap := face / spots
	var at: Array[Vector2] = []
	# How high the ground would be at the face, if it sloped down from there.
	var level := PackedFloat32Array()
	for row in HEAP_ROWS:
		for k in range(-HEAP_ENDS, spots + HEAP_ENDS):
			var off := (k + 0.5) * gap - face * 0.5
			var out := row * radius
			var p := middle + dir * out + across * off
			at.append(p)
			level.append(terrain.get_height_at(Vector3(p.x, 0.0, p.y))
					+ HEAP_SLOPE * Vector2(out, maxf(absf(off) - (face - gap) * 0.5, 0.0)).length())
	# Each patch where it is lowest, counting those before it.
	var rise := volume / spots / (radius * radius)
	for n in spots:
		var best := 0
		for k in level.size():
			if level[k] < level[best]:
				best = k
		level[best] += rise
		var p := terrain.roll(Vector3(at[best].x, 0.0, at[best].y))
		# Not back under the bucket.
		if (Vector2(p.x, p.z) - middle).dot(dir) < 0.0:
			p = Vector3(at[best].x, 0.0, at[best].y)
		terrain.deposit(p, radius, volume / spots, mix)


## How freely the bucket can move in world direction [param dir] (0..1),
## given how deep it is buried, what it is buried in and which way it is
## going. Teeth-first or mouth-first it cuts and moves well; dragged
## sideways or heel-first it has to shove solid ground aside and stalls.
## A bucket that is already full resists further scooping. GUESSES, tune by
## feel.
func freedom(node: Node3D, terrain: DigTerrain, dir: Vector3) -> float:
	if dir.length_squared() < 1e-10 or terrain == null:
		return 1.0
	var xf := node.global_transform
	var ground := _ground_ahead(xf, terrain, dir)
	var depth := ground.x
	var strength := ground.y
	if depth < 0.01:
		return 1.0
	var local_dir := (xf.basis.orthonormalized().inverse() * dir).normalized()
	var tooth := tooth_local if tooth_local != Vector3.ZERO else edge_local
	tooth = tooth.normalized() if tooth.length_squared() > 1e-8 else Vector3.FORWARD
	var mouth := mouth_local.normalized()
	var into_mouth := local_dir.dot(mouth)
	var align := clampf(maxf(local_dir.dot(tooth), into_mouth), 0.0, 1.0)
	# Cutting cleanly vs shoving with the side plates or the heel.
	var shove := lerpf(6.0, 0.6, align)
	# A full bucket can't take more, so scooping turns into pushing.
	var full := clampf(fill / maxf(capacity, 1e-6), 0.0, 1.5)
	var fill_f := 1.0 + 1.5 * full * full * clampf(into_mouth, 0.0, 1.0)
	# Buried depth relative to the bucket's size.
	var depth_f := depth / maxf(width * 0.5, 0.05)
	var load := strength * shove * fill_f * depth_f
	# Lifting out only has to break the soil above, which gives way upward,
	# so a buried bucket can always be raised out (slowly), whichever way it
	# faces and however deep it is.
	var lift := clampf(dir.normalized().y, 0.0, 1.0)
	return maxf(1.0 / (1.0 + 1.5 * load * load), 0.3 * lift)


## Samples the ground just ahead of the edge, the middle of the bucket and its
## heel, in the direction of travel: the edge has already carved the spot it is
## sitting in, so what resists is the ground it moves into. Returns
## Vector2(depth buried, dig strength), zero in the air.
func _ground_ahead(xf: Transform3D, terrain: DigTerrain, dir: Vector3) -> Vector2:
	var ahead := dir.normalized() * clampf(width * 0.25, 0.08, 0.3)
	var depth := 0.0
	var strength := 0.0
	for pt: Vector3 in [xf * edge_local + ahead, xf * (edge_local * 0.5) + ahead, xf.origin + ahead]:
		var d := terrain.get_height_at(pt) - pt.y
		if d > 0.0:
			depth = maxf(depth, d)
			strength = maxf(strength, terrain.dig_strength_at(pt))
	return Vector2(depth, strength)


## The force (N) the ground can push back with before the bucket breaks
## through it, moving in world direction [param dir]. This decides whether a
## hard push moves the bucket or the machine behind it: teeth go in where the
## flat of the bucket would hold the whole machine up. GUESSES, tune by feel.
func bearing(node: Node3D, terrain: DigTerrain, dir: Vector3) -> float:
	if dir.length_squared() < 1e-10 or terrain == null:
		return 0.0
	var xf := node.global_transform
	var ground := _ground_ahead(xf, terrain, dir)
	if ground.x <= 0.0:
		return 0.0
	var d := (xf.basis.orthonormalized().inverse() * dir).normalized()
	var tooth := tooth_local if tooth_local != Vector3.ZERO else edge_local
	var teeth := maxf(d.dot(tooth.normalized()), 0.0)
	var mouth := maxf(d.dot(mouth_local.normalized()), 0.0)
	# What bears on the ground is a thin strip teeth first, the whole shell
	# heel first or sideways, and just the rim when it is pressed down mouth
	# first.
	var length := edge_local.length()
	var shell := BEARING_PRESSURE * (1.0 + 2.0 * ground.x / width) * width * length
	var strip := 0.12 * BEARING_PRESSURE * (1.0 + 2.0 * minf(ground.x / width, 0.5)) * width * length
	# Pulled along mouth first it cuts a slice as deep as it is buried. A full
	# bucket has to push the slice out of the way too.
	var full := clampf(fill / maxf(capacity, 1e-6), 0.0, 1.0)
	var cut := CUT_PRESSURE * width * minf(ground.x, length) * (1.0 + 0.5 * full * full)
	var down := maxf(-dir.normalized().y, 0.0)
	var t := teeth * teeth
	var m := mouth * mouth
	return ground.y * (strip * t + shell * maxf(1.0 - t - m, 0.0) + lerpf(cut, shell * 0.35, down * down) * m)


## How much of a move in world direction [param dir] is teeth first or mouth
## first (1), rather than sideways or heel first (0).
func cutting(node: Node3D, dir: Vector3) -> float:
	var d := (node.global_basis.orthonormalized().inverse() * dir).normalized()
	var tooth := tooth_local if tooth_local != Vector3.ZERO else edge_local
	var teeth := maxf(d.dot(tooth.normalized()), 0.0)
	var mouth := maxf(d.dot(mouth_local.normalized()), 0.0)
	return clampf(teeth * teeth + mouth * mouth, 0.0, 1.0)


## Removes [param amount] m^3 in proportion to the load's mix and returns the
## per-material volumes taken.
func take(amount: float) -> Array[float]:
	var out: Array[float] = Soil.empty()
	if fill <= 0.0:
		return out
	var f := minf(amount / fill, 1.0)
	for m in Soil.COUNT:
		out[m] = load_mix[m] * f
		load_mix[m] -= out[m]
	fill = Soil.total(load_mix)
	if fill < 1e-7:
		empty()
	return out


func empty() -> void:
	fill = 0.0
	load_mix = Soil.empty()


## Puts [param mix] (loose volumes, see [member load_mix]) in the bucket.
func set_load(mix: Array) -> void:
	load_mix.assign(mix)
	fill = Soil.total(load_mix)


## Call after putting the bucket somewhere else, so that isn't taken for one
## very fast scoop.
func forget_motion() -> void:
	_has_prev = false


## Mass of the load in tonnes.
func mass_t() -> float:
	var t := 0.0
	for m in Soil.COUNT:
		t += load_mix[m] * Soil.DENSITY[m]
	return t
