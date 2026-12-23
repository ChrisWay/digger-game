class_name BucketLinkage
extends RefCounted
## The links that let a straight ram turn a bucket through more than half a
## turn: a rocker pinned to the arm, and a link from its tip to an ear on the
## back of the bucket. The ram pushes the rocker's tip. Only for show: the
## bucket's angle is set by the machine and the links follow it.

## The ear of a digging bucket (forward, up), for a bucket 1 m long.
const DIGGING_EAR := Vector2(-0.0934, 0.2222)

## Where the ram pins to the rocker, in [member rocker]'s space.
var tip := Vector3.ZERO
var rocker := Node3D.new()

var _link := Node3D.new()
var _bucket: Node3D
var _bucket_pin := Vector2.ZERO  ## in the arm's space (forward, up)
var _ear := Vector2.ZERO         ## in the bucket's space (forward, up)
var _pivot := Vector2.ZERO       ## of the rocker, relative to the bucket's pin
var _x := 0.0  ## sideways, for one of a pair
var _r := 0.0
var _h := 0.0


## Lengths are for a bucket pinned to the end of [param arm]: the rocker's
## [param pivot] relative to that pin and the bucket's [param ear], both as
## (forward, up), the length [param r] of the rocker and [param h] of the link.
## [param x] is how far to the side it sits.
func _init(arm: Node3D, bucket: Node3D, pivot: Vector2, ear: Vector2, r: float, h: float, x := 0.0) -> void:
	_bucket = bucket
	_bucket_pin = Vector2(-bucket.position.z, bucket.position.y)
	_pivot = pivot
	_ear = ear
	_r = r
	_x = x
	_h = h
	tip = Vector3(0.0, 0.0, -r)
	rocker.name = "Rocker"
	arm.add_child(rocker)
	var p := _bucket_pin + pivot
	rocker.position = Vector3(x, p.y, -p.x)
	_link.name = "Link"
	arm.add_child(_link)


## Two plates each for the rocker (outermost) and the link, [param inside]
## apart, and their pins.
func build(inside: float, thickness: float, half: float, mats: Dictionary) -> void:
	for s in [-1.0, 1.0]:
		var x_link: float = s * (inside * 0.5 + thickness * 0.6)
		var x_rocker: float = s * (inside * 0.5 + thickness * 1.75)
		Rig.spar(rocker, PackedVector2Array([Vector2(0, 0), Vector2(-_r, 0)]), PackedFloat32Array([half, half * 0.85]),
				thickness, x_rocker, mats.dark, thickness * 0.2)
		Rig.spar(_link, PackedVector2Array([Vector2(0, 0), Vector2(-_h, 0)]), PackedFloat32Array([half * 0.85, half]),
				thickness, x_link, mats.dark, thickness * 0.2)
	var across := inside + thickness * 5.2
	Rig.cyl(rocker, half * 0.5, across, Vector3.ZERO, mats.steel)
	Rig.cyl(rocker, half * 0.5, across, tip, mats.steel)
	Rig.cyl(_link, half * 0.5, inside + thickness * 2.6, Vector3(0.0, 0.0, -_h), mats.steel)


## Turns the rocker and the link to suit the bucket.
func follow() -> void:
	var ear := _ear.rotated(_bucket.rotation.x)
	var v := ear - _pivot
	var d := v.length()
	var x := (d * d + _r * _r - _h * _h) / (2.0 * d)
	var y := sqrt(maxf(_r * _r - x * x, 0.0))
	var n := v / d
	var t := _pivot + n * x + Vector2(-n.y, n.x) * y
	rocker.rotation.x = (t - _pivot).angle()
	var at := _bucket_pin + t
	_link.position = Vector3(_x, at.y, -at.x)
	_link.rotation.x = (ear - t).angle()


## How far the link misses the bucket's ear by (m): 0 unless it can't reach.
func gap() -> float:
	var ear := _bucket.position + _bucket.basis * Vector3(_x, _ear.y, -_ear.x)
	return (_link.transform * Vector3(0.0, 0.0, -_h)).distance_to(ear)


## A linkage for a digging bucket [param length] long. These proportions let
## the ram shorten steadily all the way from full curl to full dump.
static func fitted(arm: Node3D, bucket: Node3D, length: float) -> BucketLinkage:
	return BucketLinkage.new(arm, bucket, Vector2(-0.304, 0.058) * length, DIGGING_EAR * length, 0.332 * length, 0.415 * length)
