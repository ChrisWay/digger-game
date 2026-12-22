class_name SolidBox
extends RefCounted
## A box that machines and trucks can't pass through, fixed to a node.
##
## Machines are moved by their own rules rather than by the physics engine, so
## they check for themselves before moving (see [method Machine._bump_depth]).
## Anything with a [code]solids[/code] list of these joins one of two groups:
## [constant MOVING] (machines, trucks) or [constant FIXED] (cabin, fence).

const MOVING := "solid_moving"
const FIXED := "solid_fixed"
## Boxes may overlap this much before it counts as a hit (m).
const TOUCH := 0.02
## Something this deep in (m) didn't drive there: it was put there, e.g. by a
## site reset. It may move freely until it is out.
const STUCK := 0.15

var node: Node3D
var local: Transform3D
var half: Vector3
var radius: float
var _still := false
var _world := Transform3D()


func _init(parent: Node3D, size: Vector3, pos: Vector3, basis := Basis.IDENTITY) -> void:
	node = parent
	local = Transform3D(basis, pos)
	half = size * 0.5
	radius = half.length()


## Marks the box as never moving again, so its place is only worked out once.
func freeze() -> SolidBox:
	_world = node.global_transform * local
	_still = true
	return self


func world() -> Transform3D:
	return _world if _still else node.global_transform * local


## How deep any of [param mine], moved by [param shift], is inside any of
## [param others] (m, 0 = clear).
static func depth(mine: Array[SolidBox], others: Array[SolidBox], shift := Vector3.ZERO) -> float:
	var worst := 0.0
	if others.is_empty():
		return worst
	var places: Array[Transform3D] = []
	for o in others:
		places.append(o.world())
	for m in mine:
		var a := m.world()
		a.origin += shift
		for k in others.size():
			var o := others[k]
			var reach := m.radius + o.radius
			if a.origin.distance_squared_to(places[k].origin) < reach * reach:
				worst = maxf(worst, overlap(a, m.half, places[k], o.half))
	return worst


## True if a move that ends [param after] deep in something has to be stopped,
## having started [param before] deep. Moving back out is always fine.
static func stops(before: float, after: float) -> bool:
	return after > TOUCH and before < STUCK and after > before + 1e-5


## How far two boxes would have to be pushed apart (m, 0 = not touching), by
## the separating axis test.
static func overlap(a: Transform3D, ha: Vector3, b: Transform3D, hb: Vector3) -> float:
	var ax: Array[Vector3] = [a.basis.x, a.basis.y, a.basis.z]
	var bx: Array[Vector3] = [b.basis.x, b.basis.y, b.basis.z]
	var axes: Array[Vector3] = ax + bx
	for u in ax:
		for v in bx:
			axes.append(u.cross(v))
	var between := b.origin - a.origin
	var least := INF
	for n in axes:
		var l := n.length()
		if l < 1e-3:
			continue  # parallel edges: covered by the faces
		var ra := absf(n.dot(ax[0])) * ha.x + absf(n.dot(ax[1])) * ha.y + absf(n.dot(ax[2])) * ha.z
		var rb := absf(n.dot(bx[0])) * hb.x + absf(n.dot(bx[1])) * hb.y + absf(n.dot(bx[2])) * hb.z
		var gap := (ra + rb - absf(between.dot(n))) / l
		if gap <= 0.0:
			return 0.0
		least = minf(least, gap)
	return least
