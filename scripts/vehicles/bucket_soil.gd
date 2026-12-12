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

var _prev_edge := Vector3.ZERO
var _has_prev := false


func update(node: Node3D, terrain: DigTerrain, particles: SoilParticles, delta: float) -> void:
	var xf := node.global_transform
	var edge := xf * edge_local
	if not _has_prev:
		_prev_edge = edge
		_has_prev = true
	var vel := (edge - _prev_edge) / maxf(delta, 1e-4)
	_prev_edge = edge
	var mouth := (xf.basis * mouth_local).normalized()
	var solid_cut := 0.0
	var speed := vel.length()
	if speed > 0.02:
		var side := xf.basis.x.normalized()
		var n := maxi(1, int(ceil(width / 0.5)))
		var r := width / (2.0 * n) * 1.3
		var scooping := vel.normalized().dot(mouth) > -0.2
		var cut_mix: Array[float] = Soil.empty()
		var cut_total := 0.0
		for k in n:
			var off := (float(k) + 0.5) / n - 0.5
			var p := edge + side * off * width
			if p.y < terrain.get_height_at(p):
				var c := terrain.carve(p, r, p.y, INF, cut_mix)
				cut_total += c.x
				solid_cut += c.y
		if cut_total > 0.0:
			var room := maxf(capacity - fill, 0.0) if scooping else 0.0
			var into := minf(cut_total, room)
			var share := into / cut_total
			for m in Soil.COUNT:
				load_mix[m] += cut_mix[m] * share
			fill = Soil.total(load_mix)
			if share < 1.0:
				var push_mix: Array[float] = Soil.empty()
				for m in Soil.COUNT:
					push_mix[m] = cut_mix[m] * (1.0 - share)
				var flat := Vector3(vel.x, 0.0, vel.z)
				var ahead := edge + (flat.normalized() if flat.length() > 1e-3 else Vector3.ZERO) * (r + 0.25)
				terrain.deposit(ahead, maxf(width * 0.5, 0.3), cut_total - into, push_mix)
	# Spill whatever the bucket can't hold at its current tilt.
	var up := mouth.dot(Vector3.UP)
	var holds := capacity * clampf((up + 0.6) / 0.9, 0.0, 1.0)
	if fill > holds:
		var amount := minf(fill - holds, maxf((fill - holds) * 6.0, capacity * 0.5) * delta)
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
	# Sample the ground just ahead of the edge, the middle of the bucket and
	# its heel, in the direction of travel: the edge has already carved the
	# spot it is sitting in, so what resists is the ground it moves into.
	var ahead := dir.normalized() * clampf(width * 0.25, 0.08, 0.3)
	var depth := 0.0
	var strength := 0.0
	for pt: Vector3 in [xf * edge_local + ahead, xf * (edge_local * 0.5) + ahead, xf.origin + ahead]:
		var d := terrain.get_height_at(pt) - pt.y
		if d > 0.0:
			depth = maxf(depth, d)
			strength = maxf(strength, terrain.dig_strength_at(pt))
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
