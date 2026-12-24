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
var _shell_forward := Vector3.FORWARD
var _shell_across := 1
## Where the back rests on ground that holds it (local), and how far it is
## into it (m, 0 = not resting). See [method find_rest].
var rest_local := Vector3.ZERO
var rest_depth := 0.0
## The back settles this far into firm ground.
const REST_SINK := 0.02
## Pushing down this far packs loose soil firm (GUESS).
const PACK_DEPTH := 0.15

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
					# not cut again on the spot.
					# A lot at once goes over a wider patch, as a heap would.
					var dep_r := maxf(maxf(width * 0.3, 0.2), 1.4 * pow(cut_total, 1.0 / 3.0))
					var ahead := edge + flat.normalized() * (r + dep_r + 0.1)
					# All along the face that pushes it, not on one spot in
					# the middle, where it would stand up in a spike.
					var along := flat.normalized().cross(Vector3.UP)
					var face := width * absf(along.dot(side)) + absf(along.dot(edge - xf.origin))
					var spots := maxi(1, int(ceil(face / dep_r)))
					for k in spots:
						var off := (float(k) + 0.5) / spots - 0.5
						terrain.deposit(ahead + along * off * face, dep_r, cut_total / spots, cut_mix)
	if noise:
		_make_noise(xf, vel, terrain, cut_mix, solid_cut / cut_total if cut_total > 0.0 else -1.0, in_ground)
	_squash(xf, was, terrain, delta)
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
	if not touching and rest_depth > 0.0:
		# Dragging its back. This may be from a while ago if it isn't in use.
		var back := xf * rest_local
		touching = back.y < terrain.get_firm_height_at(back) + 0.01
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
	_shell_forward = forward.normalized()
	var across: Array[float] = [-0.45, 0.0, 0.45]
	_shell_across = across.size()
	# Not the cutting edge itself: that cuts instead of resting.
	for k in profile.size() - 1:
		for x in across:
			_shell.append(Vector3(x * width, profile[k].y, profile[k].x))


## 1 with the bucket lying on its back, 0 with its teeth pointing down into the
## ground, where the back follows the teeth into the cut.
func _lying(xf: Transform3D) -> float:
	return 1.0 - smoothstep(0.55, 0.8, -(xf.basis * _shell_forward).normalized().y)


## Finds where the back of the bucket is resting on firm ground, if anywhere,
## and stores it in [member rest_local] and [member rest_depth].
func find_rest(node: Node3D, terrain: DigTerrain) -> void:
	rest_depth = 0.0
	var xf := node.global_transform
	if _shell.is_empty() or xf.origin.y > terrain.get_height_at(xf.origin) + edge_local.length() * 1.5:
		return
	var lying := _lying(xf)
	if lying <= 0.0:
		return
	var spare := (1.0 - lying) * edge_local.length() * 0.6
	for p in _shell:
		var w := xf * p
		var d := terrain.get_firm_height_at(w) - w.y - spare
		if d > rest_depth:
			rest_depth = d
			rest_local = p


## Force (N) the ground holds up the back of the bucket with (see
## [method bearing]).
func rest_bearing(node: Node3D, terrain: DigTerrain) -> float:
	var at := node.global_transform * rest_local + Vector3.DOWN * 0.05
	# Spoil packs under a flat push, so it holds better than it cuts.
	return BEARING_PRESSURE * maxf(terrain.dig_strength_at(at), 0.35) * width * edge_local.length() * 0.7


## Squashes loose soil out from under the back of the bucket where that has gone
## down since it was at [param was], and packs what stays, so the bucket settles
## into a heap and then rests on it. Each spot shifts only the soil it moved
## through: a bucket curled deep in loose soil has metres of it on top, and
## throwing all of that aside shot up in a spike.
func _squash(xf: Transform3D, was: Transform3D, terrain: DigTerrain, delta: float) -> void:
	if _shell.is_empty() or _lying(xf) <= 0.0:
		return
	var aside := xf.basis * _shell_forward
	aside.y = 0.0
	if aside.length_squared() < 1e-6:
		return
	aside = aside.normalized()
	for x in _shell_across:
		var deepest := 0.02
		var drop := 0.0
		var at := Vector3.ZERO
		for k in range(x, _shell.size(), _shell_across):
			var w := xf * _shell[k]
			var d := terrain.get_height_at(w) - w.y
			var down := (was * _shell[k]).y - w.y
			if d > deepest and down > 0.02 * delta:
				deepest = d
				drop = down
				at = w
		if drop > 0.0:
			terrain.press(at, maxf(width * 0.25, edge_local.length() * 0.35), at.y, aside,
					drop / PACK_DEPTH, 1.0, drop)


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
