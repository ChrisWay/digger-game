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

var _prev_edge := Vector3.ZERO
var _has_prev := false


func update(node: Node3D, terrain: DigTerrain, particles: SoilParticles, delta: float) -> void:
	var xf := node.global_transform
	var edge := xf * edge_local
	edge_world = edge
	has_edge = true
	if not _has_prev:
		_prev_edge = edge
		_has_prev = true
	var vel := (edge - _prev_edge) / maxf(delta, 1e-4)
	_prev_edge = edge
	var mouth := (xf.basis * mouth_local).normalized()
	# How much the bucket can hold at its current tilt.
	var holds := capacity * clampf((mouth.dot(Vector3.UP) + 0.6) / 0.9, 0.0, 1.0)
	var solid_cut := 0.0
	var speed := vel.length()
	if speed > 0.02:
		var side := xf.basis.x.normalized()
		var n := maxi(1, int(ceil(width / 0.5)))
		var r := width / (2.0 * n) * 1.3
		var scooping := vel.normalized().dot(mouth) > -0.2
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
			var limit := maxf(capacity * HEAP - fill, 0.0) if scooping else INF
			var cut_mix: Array[float] = Soil.empty()
			var cut_total := 0.0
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
					var dep_r := maxf(width * 0.3, 0.2)
					var ahead := edge + flat.normalized() * (r + dep_r + 0.1)
					terrain.deposit(ahead, dep_r, cut_total, cut_mix)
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
	# Face that bears on the ground: a thin strip teeth first, just the rim
	# mouth first, the whole shell otherwise.
	var face := width * edge_local.length() * lerpf(1.0, 0.12, teeth * teeth) * lerpf(1.0, 0.35, mouth * mouth)
	return BEARING_PRESSURE * ground.y * (1.0 + 2.0 * ground.x / width) * face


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


## Mass of the load in tonnes.
func mass_t() -> float:
	var t := 0.0
	for m in Soil.COUNT:
		t += load_mix[m] * Soil.DENSITY[m]
	return t
