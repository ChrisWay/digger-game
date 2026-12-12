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

var fill := 0.0
var load_mix: Array[float] = Soil.empty()
## 0.3..1: how freely the hydraulics move given what the edge is cutting.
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
	var target := clampf(1.0 - solid_cut / maxf(delta, 1e-4) / breakout_rate * 0.6, 0.3, 1.0)
	resistance = lerpf(resistance, target, 0.3)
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
