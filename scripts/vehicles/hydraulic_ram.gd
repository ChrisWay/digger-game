class_name HydraulicRam
extends RefCounted
## A ram drawn between a pin on one part of a machine and a pin on another.
## The barrel and the rod keep their lengths, as steel does: the rod slides in
## and out of the barrel. [method measure] it over all the poses the machine
## can take, then [method build] cuts both to length.

var a: Node3D
var a_pin: Vector3
var b: Node3D
var b_pin: Vector3
var barrel_radius: float
var rod_radius: float
var shortest := INF
var longest := 0.0
var barrel_length := 0.0
var rod_length := 0.0

var _barrel := Node3D.new()
var _rod := Node3D.new()


func _init(from: Node3D, from_pin: Vector3, to: Node3D, to_pin: Vector3, radius: float) -> void:
	a = from
	a_pin = from_pin
	b = to
	b_pin = to_pin
	barrel_radius = radius
	rod_radius = radius * 0.55
	_barrel.name = "Barrel"
	_rod.name = "Rod"
	a.add_child(_barrel)
	b.add_child(_rod)


func length() -> float:
	return (a.global_transform * a_pin).distance_to(b.global_transform * b_pin)


func measure() -> void:
	var now := length()
	shortest = minf(shortest, now)
	longest = maxf(longest, now)


## True if the rod still reaches into the barrel fully out, and doesn't come
## out of the back of it fully in.
func fits() -> bool:
	return barrel_length + rod_length > longest and rod_length < shortest and barrel_length < shortest


func build(mats: Dictionary) -> void:
	var r := barrel_radius
	barrel_length = shortest - rod_radius * 2.6
	rod_length = minf(longest - barrel_length + r * 2.0, shortest - r * 0.5)
	# Both are built along +Z from their own pin.
	Rig.cyl(_barrel, r * 1.05, r * 1.7, Vector3.ZERO, mats.dark)
	_along(_barrel, r, r * 0.6, barrel_length - r * 0.5, mats.paint)
	_along(_barrel, r * 1.18, barrel_length - r * 1.1, barrel_length, mats.dark)
	Rig.cyl(_rod, r * 0.95, r * 1.5, Vector3.ZERO, mats.dark)
	_along(_rod, rod_radius, 0.0, rod_length, mats.chrome)
	Machine.merge_static_meshes(_barrel)
	Machine.merge_static_meshes(_rod)


static func _along(parent: Node3D, radius: float, from: float, to: float, material: Material) -> void:
	Rig.rod(parent, Vector3(0.0, 0.0, from), Vector3(0.0, 0.0, to), radius, material)


func follow() -> void:
	var pa := a.global_transform * a_pin
	var pb := b.global_transform * b_pin
	if pa.distance_squared_to(pb) < 1e-6:
		return
	var z := (pb - pa).normalized()
	var y := z.cross(a.global_basis.x).normalized()
	var x := y.cross(z)
	_barrel.global_transform = Transform3D(Basis(x, y, z), pa)
	_rod.global_transform = Transform3D(Basis(x, -y, -z), pb)
