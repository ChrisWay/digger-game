class_name Rig
extends RefCounted
## Builds the parts machines are made of, as meshes made at runtime: bevelled
## blocks, plates cut to a side profile, tapering spars for booms and arms,
## turned parts such as wheels, and whole cabs and seats.
##
## Side profiles are in (z, y), so forward (-Z) is to the left, and are given
## their thickness along X, the way every pin on these machines runs.

## Neighbouring faces that meet at less than this are shaded as one curve.
const SMOOTH := deg_to_rad(38.0)


# --------------------------------------------------------------------------
# Materials
# --------------------------------------------------------------------------

static func mat(c: Color, metallic := 0.2, rough := 0.55) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = metallic
	m.roughness = rough
	return m


## The materials most machines share, by name.
static func materials(paint: Color, trim: Color) -> Dictionary:
	var glass := mat(Color(0.24, 0.36, 0.42, 0.32), 0.0, 0.05)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var lamp := mat(Color(0.95, 0.94, 0.88), 0.1, 0.2)
	lamp.emission_enabled = true
	lamp.emission = Color(0.5, 0.48, 0.4)
	return {
		"paint": mat(paint, 0.1, 0.42),
		"dark": mat(trim, 0.3, 0.7),
		"steel": mat(Color(0.5, 0.51, 0.53), 0.75, 0.42),
		"worn": mat(Color(0.3, 0.29, 0.28), 0.5, 0.6),
		"chrome": mat(Color(0.85, 0.86, 0.88), 0.95, 0.15),
		"rubber": mat(Color(0.075, 0.075, 0.075), 0.0, 0.92),
		"seat": mat(Color(0.09, 0.09, 0.1), 0.0, 0.8),
		"glass": glass,
		"lamp": lamp,
		"red": mat(Color(0.6, 0.04, 0.03), 0.0, 0.3),
		"amber": mat(Color(0.95, 0.42, 0.04), 0.0, 0.3),
	}


# --------------------------------------------------------------------------
# Parts
# --------------------------------------------------------------------------

static func add(parent: Node3D, mesh: Mesh, pos: Vector3, material: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = material
	parent.add_child(mi)
	return mi


## A block with its edges taken off. [param bevel] below 0 picks one to suit.
static func block(parent: Node3D, size: Vector3, pos: Vector3, material: Material, bevel := -1.0) -> MeshInstance3D:
	var least := minf(size.x, minf(size.y, size.z))
	var b := minf(least * 0.2, 0.03) if bevel < 0.0 else minf(bevel, least * 0.3)
	return add(parent, block_mesh(size, b), pos, material)


## A cylinder lying along X, or standing up.
static func cyl(parent: Node3D, radius: float, length: float, pos: Vector3, material: Material,
		axis_x := true, segments := 20) -> MeshInstance3D:
	var c := minf(radius, length) * 0.12
	var h := length * 0.5
	var mi := add(parent, lathe_mesh(PackedVector2Array([Vector2(-h, 0.0), Vector2(-h, radius - c),
			Vector2(-h + c, radius), Vector2(h - c, radius), Vector2(h, radius - c), Vector2(h, 0.0)]), segments),
			pos, material)
	if not axis_x:
		mi.rotation.z = PI * 0.5
	return mi


## A round bar from [param a] to [param b]: handrails, pipes, stalks.
static func rod(parent: Node3D, a: Vector3, b: Vector3, radius: float, material: Material) -> MeshInstance3D:
	var mi := cyl(parent, radius, a.distance_to(b), (a + b) * 0.5, material, true, 10)
	var x := (b - a).normalized()
	var y := (Vector3.UP if absf(x.y) < 0.9 else Vector3.BACK).cross(x).normalized()
	mi.basis = Basis(x, y, x.cross(y))
	return mi


## A square bar from [param a] to [param b], [param width] across X.
static func bar(parent: Node3D, a: Vector3, b: Vector3, width: float, depth: float, material: Material) -> MeshInstance3D:
	var mi := block(parent, Vector3(width, depth, a.distance_to(b)), (a + b) * 0.5, material)
	var z := (b - a).normalized()
	var y := z.cross(Vector3.RIGHT).normalized()
	mi.basis = Basis(y.cross(z), y, z)
	return mi


## A plate of thickness [param width] cut to a side [param profile] in (z, y).
static func plate(parent: Node3D, profile: PackedVector2Array, width: float, x: float, material: Material,
		bevel := 0.0) -> MeshInstance3D:
	return add(parent, extrude_mesh(profile, width, bevel), Vector3(x, 0.0, 0.0), material)


## A slab [param height] thick on [param y], cut to a [param plan] in (x, z).
static func slab(parent: Node3D, plan: PackedVector2Array, y: float, height: float, material: Material,
		bevel := 0.0) -> MeshInstance3D:
	var profile := PackedVector2Array()
	for p in plan:
		profile.append(Vector2(p.y, -p.x))
	var mi := add(parent, extrude_mesh(profile, height, bevel), Vector3(0.0, y + height * 0.5, 0.0), material)
	mi.rotation.z = PI * 0.5
	return mi


## A beam following [param line] in (z, y) with rounded ends, half as deep as
## [param half] says at each point.
static func spar(parent: Node3D, line: PackedVector2Array, half: PackedFloat32Array, width: float, x: float,
		material: Material, bevel := -1.0) -> MeshInstance3D:
	var b := minf(width * 0.15, 0.03) if bevel < 0.0 else bevel
	return plate(parent, spar_profile(line, half), width, x, material, b)


## A wheel with its axle along X at [param parent]'s origin. [param side] is
## the side its rim shows on (+1 = +X). [param lugs] pairs of tread bars.
static func wheel(parent: Node3D, radius: float, width: float, side: float, mats: Dictionary, rim: Material,
		lugs: int, rim_share := 0.58) -> void:
	var h := width * 0.5
	var tread := radius * 0.05
	var r := radius - tread
	var ri := radius * rim_share
	add(parent, lathe_mesh(PackedVector2Array([Vector2(-h * 0.8, ri), Vector2(-h * 0.98, ri * 1.12),
			Vector2(-h, r * 0.82), Vector2(-h * 0.93, r * 0.94), Vector2(-h * 0.76, r), Vector2(h * 0.76, r),
			Vector2(h * 0.93, r * 0.94), Vector2(h, r * 0.82), Vector2(h * 0.98, ri * 1.12), Vector2(h * 0.8, ri)]), 32),
			Vector3.ZERO, mats.rubber)
	# Tread bars, leaning opposite ways on either half.
	for k in lugs * 2:
		var s := -1.0 if k % 2 == 0 else 1.0
		var a := TAU * k / (lugs * 2.0)
		var lug := add(parent, block_mesh(Vector3(h * 1.02, tread * 2.0, TAU * radius / lugs * 0.3), 0.0),
				Vector3.ZERO, mats.rubber)
		lug.basis = Basis(Vector3.RIGHT, a) * Basis(Vector3.UP, s * 0.45)
		lug.position = Basis(Vector3.RIGHT, a) * Vector3(s * h * 0.45, r, 0.0)
	# Dished rim: lip, well, disc, hub.
	var d := ri / 0.42
	add(parent, lathe_mesh(PackedVector2Array([Vector2(-h * 0.8 * side, 0.0), Vector2(-h * 0.8 * side, ri),
			Vector2(h * 0.84 * side, ri), Vector2(h * 0.84 * side, ri * 0.9), Vector2(h * 0.35 * side, ri * 0.8),
			Vector2(h * 0.35 * side, ri * 0.5), Vector2(h * 0.55 * side, ri * 0.42), Vector2(h * 0.55 * side, 0.0)]), 28),
			Vector3.ZERO, rim)
	cyl(parent, 0.085 * d, 0.05 * d, Vector3(h * 0.55 * side, 0.0, 0.0), mats.steel)
	for k in 8:
		var a := TAU * k / 8.0
		cyl(parent, 0.016 * d, 0.03 * d, Vector3(h * 0.57 * side, cos(a) * ri * 0.33, sin(a) * ri * 0.33), mats.steel, true, 6)


## An operator's seat on its pedestal, with armrests. [param floor_pos] is
## under the middle of the cushion.
static func seat(parent: Node3D, floor_pos: Vector3, height: float, mats: Dictionary, k := 1.0) -> void:
	block(parent, Vector3(0.3 * k, height, 0.32 * k), floor_pos + Vector3(0.0, height * 0.5, 0.0), mats.dark)
	var top := floor_pos + Vector3(0.0, height, 0.0)
	block(parent, Vector3(0.44, 0.11, 0.44) * k, top + Vector3(0.0, 0.05, 0.0) * k, mats.seat, 0.03 * k)
	var back := block(parent, Vector3(0.42, 0.52, 0.1) * k, top + Vector3(0.0, 0.33, 0.24) * k, mats.seat, 0.03 * k)
	back.rotation.x = deg_to_rad(8.0)
	for side in [-1.0, 1.0]:
		block(parent, Vector3(0.07, 0.05, 0.32) * k, top + Vector3(side * 0.25, 0.22, -0.02) * k, mats.seat)
		block(parent, Vector3(0.05, 0.2, 0.06) * k, top + Vector3(side * 0.25, 0.11, 0.08) * k, mats.dark)


## A joystick standing on [param pos].
static func stick(parent: Node3D, pos: Vector3, height: float, mats: Dictionary) -> void:
	var top := pos + Vector3(0.0, height, -height * 0.12)
	rod(parent, pos, top, height * 0.05, mats.steel)
	block(parent, Vector3(0.24, 0.5, 0.24) * height, top, mats.dark)


## A steering wheel on its column.
static func steering(parent: Node3D, foot: Vector3, hub: Vector3, radius: float, mats: Dictionary) -> void:
	rod(parent, foot, hub, radius * 0.14, mats.dark)
	var axis := (hub - foot).normalized()
	var u := axis.cross(Vector3.RIGHT).normalized()
	for k in 14:
		var a := TAU * k / 14.0
		var b := TAU * (k + 1.0) / 14.0
		rod(parent, hub + (Vector3.RIGHT * cos(a) + u * sin(a)) * radius,
				hub + (Vector3.RIGHT * cos(b) + u * sin(b)) * radius, radius * 0.08, mats.seat)
	for k in 3:
		var a := TAU * k / 3.0
		rod(parent, hub, hub + (Vector3.RIGHT * cos(a) + u * sin(a)) * radius, radius * 0.07, mats.dark)


static func lamp(parent: Node3D, pos: Vector3, size: float, mats: Dictionary, back := false) -> void:
	var out := 1.0 if back else -1.0
	block(parent, Vector3(1.0, 0.75, 0.6) * size, pos, mats.dark)
	block(parent, Vector3(0.82, 0.58, 0.1) * size, pos + Vector3(0.0, 0.0, 0.3 * size * out), mats.red if back else mats.lamp)


## A cab standing on [param side_line], its outline from the side in (z, y):
## front bottom, front top, back top, back bottom. Panels are painted up to
## the sills (heights in the same space) and glazed above.
## [param sills]: front, sides, back.
static func cab(parent: Node3D, side_line: PackedVector2Array, x: float, width: float, post: float,
		sills: Vector3, mats: Dictionary) -> void:
	var fb := side_line[0]
	var ft := side_line[1]
	var bt := side_line[2]
	var bb := side_line[3]
	var h := post * 0.5
	var glass_t := post * 0.25
	# The side panes end inside the posts and rails.
	var pane := Geometry2D.offset_polygon(side_line, -h * 0.5)[0]
	for s in [-1.0, 1.0]:
		var px: float = x + s * (width * 0.5 - h)
		for pair in [[fb + Vector2(h, 0.0), ft + Vector2(h, 0.0)], [bb - Vector2(h, 0.0), bt - Vector2(h, 0.0)]]:
			bar(parent, Vector3(px, pair[0].y, pair[0].x), Vector3(px, pair[1].y, pair[1].x), post, post, mats.dark)
		for pair in [[ft, bt], [fb, bb]]:
			bar(parent, Vector3(px, pair[0].y, pair[0].x), Vector3(px, pair[1].y, pair[1].x), post, post, mats.dark)
		# Door post, with the door's handle in front of it.
		var mid := lerpf(minf(fb.x, ft.x), bb.x, 0.64)
		bar(parent, Vector3(px, fb.y, mid), Vector3(px, ft.y, mid), post * 0.92, post * 0.8, mats.dark)
		block(parent, Vector3(post * 0.5, post * 0.5, post * 2.5),
				Vector3(px + s * h, sills.y + post, mid - post * 2.5), mats.dark)
		_pane(parent, pane, sills.y, px, post * 0.7, glass_t, mats)
	for end in 2:
		var lo := fb if end == 0 else bb
		var hi := ft if end == 0 else bt
		var sill: float = sills.x if end == 0 else sills.z
		var inset := Vector2(h if end == 0 else -h, 0.0)
		var at := lo.lerp(hi, clampf((sill - lo.y) / (hi.y - lo.y), 0.0, 1.0)) + inset
		lo += inset
		hi += inset
		var w := width - post * 1.5
		bar(parent, Vector3(x, at.y, at.x), Vector3(x, hi.y, hi.x), w, glass_t, mats.glass)
		if at.y > lo.y + 0.02:
			bar(parent, Vector3(x, lo.y, lo.x), Vector3(x, at.y, at.x), w, post * 0.7, mats.paint)
			bar(parent, Vector3(x, at.y - h, at.x), Vector3(x, at.y + h, at.x), w, post, mats.dark)
		bar(parent, Vector3(x, hi.y - h, hi.x), Vector3(x, hi.y + h, hi.x), w, post, mats.dark)
	# Roof, with a little overhang and a raised middle.
	var depth := bt.x - ft.x
	var roof := Vector3(x, ft.y + post * 0.9, (ft.x + bt.x) * 0.5)
	block(parent, Vector3(width + post, post * 1.2, depth + post * 2.5), roof, mats.paint, post * 0.4)
	block(parent, Vector3(width * 0.78, post * 0.8, depth * 0.78), roof + Vector3(0.0, post * 0.8, 0.0), mats.paint, post * 0.35)
	for s in [-1.0, 1.0]:
		lamp(parent, Vector3(x + s * width * 0.36, ft.y + post * 0.4, ft.x - post * 1.05), post * 1.7, mats)


static func _pane(parent: Node3D, outline: PackedVector2Array, sill: float, x: float, panel_t: float, glass_t: float,
		mats: Dictionary) -> void:
	var lo := PackedVector2Array([Vector2(-99, -99), Vector2(99, -99), Vector2(99, sill), Vector2(-99, sill)])
	var hi := PackedVector2Array([Vector2(-99, sill), Vector2(99, sill), Vector2(99, 99), Vector2(-99, 99)])
	for p: PackedVector2Array in Geometry2D.intersect_polygons(outline, hi):
		plate(parent, p, glass_t, x, mats.glass)
	for p: PackedVector2Array in Geometry2D.intersect_polygons(outline, lo):
		plate(parent, p, panel_t, x, mats.paint)


## A pin with a head on each end. The pin stops inside its heads: ends that
## lined up would flicker.
static func pin(parent: Node3D, pos: Vector3, radius: float, length: float, mats: Dictionary) -> void:
	cyl(parent, radius, length * 0.94, pos, mats.steel)
	for s in [-1.0, 1.0]:
		cyl(parent, radius * 1.45, length * 0.06, pos + Vector3(s * length * 0.47, 0.0, 0.0), mats.steel)


## A pair of lugs holding a pin at [param at], standing on something
## [param drop] below it (above, if negative). [param gap] is the room between.
static func lugs(parent: Node3D, at: Vector3, drop: float, gap: float, radius: float, material: Material,
		mats: Dictionary) -> void:
	var c := Vector2(at.z, at.y)
	var up := signf(drop)
	var foot := maxf(absf(drop) * 0.9, radius * 2.4)
	var outline := PackedVector2Array([c + Vector2(foot, -drop), c + Vector2(radius * 1.9, up * radius * 0.6),
			c + Vector2(radius, up * radius * 1.8), c + Vector2(-radius, up * radius * 1.8),
			c + Vector2(-radius * 1.9, up * radius * 0.6), c + Vector2(-foot, -drop)])
	var thick := gap * 0.22
	for s in [-1.0, 1.0]:
		plate(parent, outline, thick, at.x + s * (gap + thick) * 0.5, material, thick * 0.15)
	pin(parent, at, radius, gap + thick * 3.4, mats)


## A digging bucket on its pin at [param parent]'s origin: a curved shell just
## outside [param profile] (z, y; hinge to cutting edge, mouth facing -Y), side
## plates, cutting edge, teeth, and ears either side of an arm
## [param arm_w] wide.
static func digging_bucket(parent: Node3D, profile: PackedVector2Array, length: float, width: float, teeth: int,
		arm_w: float, mats: Dictionary) -> void:
	var L := length
	var wall := 0.035 * L
	var outer := PackedVector2Array()
	var n := profile.size()
	for k in n:
		var t := (profile[mini(k + 1, n - 1)] - profile[maxi(k - 1, 0)]).normalized()
		outer.append(profile[k] + Vector2(t.y, -t.x) * wall)
	add(parent, band_mesh(outer, profile, width), Vector3.ZERO, mats.dark)
	# Side plates, cut back a little at the mouth, with a stiffened rim.
	var side := profile.duplicate()
	side.append(Vector2(-0.8 * L, 0.05 * L))
	side.append(Vector2(-0.25 * L, 0.05 * L))
	for s in [-1.0, 1.0]:
		plate(parent, side, width * 0.03, s * width * 0.485, mats.dark)
		plate(parent, PackedVector2Array([Vector2(-1.0, 0.0) * L, Vector2(-0.97, 0.12) * L, Vector2(-0.8, 0.13) * L,
				Vector2(-0.8, 0.05) * L]), width * 0.05, s * width * 0.5, mats.worn)
	# Wear strips across the heel.
	for t in [4, 6]:
		var c := (outer[t] + outer[t - 1]) * 0.5
		var strip := block(parent, Vector3(width * 1.02, 0.03 * L, 0.1 * L), Vector3(0.0, c.y, c.x), mats.worn)
		strip.rotation.x = -(outer[t] - outer[t - 1]).angle() + PI
	# Cutting edge and teeth.
	plate(parent, PackedVector2Array([Vector2(-1.03, -0.01) * L, Vector2(-0.88, 0.08) * L, Vector2(-0.86, 0.13) * L, Vector2(-1.0, 0.035) * L]),
			width * 1.01, 0.0, mats.worn)
	var tooth_w := minf(width / teeth * 0.42, 0.13 * L)
	for k in teeth:
		var x := (k / (teeth - 1.0) - 0.5) * (width - tooth_w * 1.1)
		plate(parent, PackedVector2Array([Vector2(-1.17, -0.065) * L, Vector2(-0.97, -0.015) * L, Vector2(-0.93, 0.05) * L, Vector2(-1.02, 0.045) * L]),
				tooth_w, x, mats.steel)
	# Ears for the arm's pin and the link's.
	var ear := Vector2(-BucketLinkage.DIGGING_EAR.x, BucketLinkage.DIGGING_EAR.y) * L
	var thick := 0.045 * L
	var plate_line := arc(Vector2.ZERO, 0.085 * L, deg_to_rad(-120.0), deg_to_rad(10.0), 6)
	plate_line.append_array(arc(ear, 0.07 * L, deg_to_rad(0.0), deg_to_rad(130.0), 6))
	plate_line.append_array(PackedVector2Array([profile[3] + Vector2(0.0, wall * 1.2), profile[2], profile[1]]))
	for s in [-1.0, 1.0]:
		plate(parent, plate_line, thick, s * (arm_w * 0.5 + thick * 0.62), mats.dark, thick * 0.15)
	var across := arm_w + thick * 2.9
	cyl(parent, 0.045 * L, across, Vector3.ZERO, mats.steel)
	cyl(parent, 0.038 * L, across, Vector3(0.0, ear.y, ear.x), mats.steel)


# --------------------------------------------------------------------------
# Outlines
# --------------------------------------------------------------------------

## A curve from [param a] to [param b] pulled towards [param via], in
## [param n] steps.
static func bend(a: Vector2, via: Vector2, b: Vector2, n := 6) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in n + 1:
		var t := float(k) / n
		out.append(a.lerp(via, t).lerp(via.lerp(b, t), t))
	return out


## Part of a circle, angles in radians from +z towards +y.
static func arc(centre: Vector2, radius: float, from: float, to: float, n := 8) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in n + 1:
		out.append(centre + Vector2.from_angle(lerpf(from, to, float(k) / n)) * radius)
	return out


static func spar_profile(line: PackedVector2Array, half: PackedFloat32Array) -> PackedVector2Array:
	var n := line.size()
	var one := PackedVector2Array()
	var other := PackedVector2Array()
	for k in n:
		var t := (line[mini(k + 1, n - 1)] - line[maxi(k - 1, 0)]).normalized()
		var side := Vector2(-t.y, t.x) * half[k]
		one.append(line[k] + side)
		other.append(line[k] - side)
	var out := PackedVector2Array()
	out.append_array(one)
	var last := (line[n - 1] - line[n - 2]).angle()
	out.append_array(arc(line[n - 1], half[n - 1], last + PI * 0.5, last - PI * 0.5, 8).slice(1, 8))
	other.reverse()
	out.append_array(other)
	var first := (line[1] - line[0]).angle()
	out.append_array(arc(line[0], half[0], first - PI * 0.5, first - PI * 1.5, 8).slice(1, 8))
	return out


# --------------------------------------------------------------------------
# Meshes
# --------------------------------------------------------------------------

static func block_mesh(size: Vector3, bevel: float) -> ArrayMesh:
	var z := size.z * 0.5
	var y := size.y * 0.5
	var b := bevel
	if b < 0.002:
		return extrude_mesh(PackedVector2Array([Vector2(-z, -y), Vector2(z, -y), Vector2(z, y), Vector2(-z, y)]), size.x)
	return extrude_mesh(PackedVector2Array([Vector2(-z + b, -y), Vector2(z - b, -y), Vector2(z, -y + b), Vector2(z, y - b),
			Vector2(z - b, y), Vector2(-z + b, y), Vector2(-z, y - b), Vector2(-z, -y + b)]), size.x, b)


## [param outline] in (z, y) given a thickness of [param width] along X, with
## the edges round both faces taken off by [param bevel].
static func extrude_mesh(outline: PackedVector2Array, width: float, bevel := 0.0) -> ArrayMesh:
	var p := outline.duplicate()
	if Geometry2D.is_polygon_clockwise(p):
		p.reverse()
	var n := p.size()
	var out := PackedVector2Array()  # outward normal of edge k (k to k + 1)
	for k in n:
		var e := (p[(k + 1) % n] - p[k]).normalized()
		out.append(Vector2(e.y, -e.x))
	var inner := PackedVector2Array()
	for k in n:
		var a := out[(k + n - 1) % n]
		var b := out[k]
		inner.append(p[k] - (a + b) / maxf(1.0 + a.dot(b), 0.3) * bevel)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := width * 0.5
	var tris := Geometry2D.triangulate_polygon(inner if bevel > 0.0 else p)
	if tris.is_empty():
		push_error("Rig: an outline crosses itself: %s, bevel %.3f" % [outline, bevel])
	for s: float in [-1.0, 1.0]:
		var face := inner if bevel > 0.0 else p
		var nx := Vector3(s, 0.0, 0.0)
		for k in range(0, tris.size(), 3):
			_tri(st, _at(face[tris[k]], s * h), _at(face[tris[k + 1]], s * h), _at(face[tris[k + 2]], s * h), nx, nx, nx)
	for k in n:
		var j := (k + 1) % n
		var na := _shade(out[(k + n - 1) % n], out[k])
		var nb := _shade(out[j], out[k])
		var x := h - bevel
		_quad(st, _at(p[k], -x), _at(p[j], -x), _at(p[j], x), _at(p[k], x), _at(na, 0.0), _at(nb, 0.0), _at(nb, 0.0), _at(na, 0.0))
		if bevel > 0.0:
			for s: float in [-1.0, 1.0]:
				var ea := _at(na, s).normalized()
				var eb := _at(nb, s).normalized()
				_quad(st, _at(p[k], s * x), _at(p[j], s * x), _at(inner[j], s * h), _at(inner[k], s * h), ea, eb, eb, ea)
	return st.commit()


## [param profile] in (x, radius) turned about the X axis.
static func lathe_mesh(profile: PackedVector2Array, segments := 20) -> ArrayMesh:
	var p := profile.duplicate()
	if p[0].x > p[p.size() - 1].x:
		p.reverse()
	var n := p.size()
	var out := PackedVector2Array()
	for k in n - 1:
		var e := (p[k + 1] - p[k]).normalized()
		out.append(Vector2(-e.y, e.x))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in n - 1:
		var na := _shade(out[maxi(k - 1, 0)], out[k])
		var nb := _shade(out[mini(k + 1, n - 2)], out[k])
		for s in segments:
			var a := TAU * s / segments
			var b := TAU * (s + 1.0) / segments
			var pts := [_turn(p[k], a), _turn(p[k + 1], a), _turn(p[k + 1], b), _turn(p[k], b)]
			var ns := [_turn(na, a), _turn(nb, a), _turn(nb, b), _turn(na, b)]
			if p[k].y > 1e-5:
				_tri(st, pts[0], pts[2], pts[3], ns[0], ns[2], ns[3])
			if p[k + 1].y > 1e-5:
				_tri(st, pts[0], pts[1], pts[2], ns[0], ns[1], ns[2])
	return st.commit()


## A strip between two lines in (z, y) with the same number of points: a
## bucket's shell, a mudguard, or a track when [param closed].
static func band_mesh(outer: PackedVector2Array, inner: PackedVector2Array, width: float, closed := false) -> ArrayMesh:
	var n := outer.size()
	var last := n if closed else n - 1
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := width * 0.5
	for line in 2:
		var p := outer if line == 0 else inner
		var q := inner if line == 0 else outer
		var out := PackedVector2Array()
		for k in last:
			var e := (p[(k + 1) % n] - p[k]).normalized()
			var side := Vector2(e.y, -e.x)
			out.append(side if side.dot((p[k] + p[(k + 1) % n] - q[k] - q[(k + 1) % n])) > 0.0 else -side)
		for k in last:
			var j := (k + 1) % n
			var na := _shade(out[(k + last - 1) % last] if closed else out[maxi(k - 1, 0)], out[k])
			var nb := _shade(out[(k + 1) % last] if closed else out[mini(k + 1, last - 1)], out[k])
			_quad(st, _at(p[k], -h), _at(p[j], -h), _at(p[j], h), _at(p[k], h), _at(na, 0.0), _at(nb, 0.0), _at(nb, 0.0), _at(na, 0.0))
	for k in last:
		var j := (k + 1) % n
		for s: float in [-1.0, 1.0]:
			var nx := Vector3(s, 0.0, 0.0)
			_quad(st, _at(outer[k], s * h), _at(outer[j], s * h), _at(inner[j], s * h), _at(inner[k], s * h), nx, nx, nx, nx)
	if not closed:
		for k: int in [0, n - 1]:
			var away := outer[k] - outer[1 if k == 0 else n - 2]
			var ne := _at(away.normalized(), 0.0)
			_quad(st, _at(outer[k], -h), _at(outer[k], h), _at(inner[k], h), _at(inner[k], -h), ne, ne, ne, ne)
	return st.commit()


static func _at(p: Vector2, x: float) -> Vector3:
	return Vector3(x, p.y, p.x)


static func _turn(p: Vector2, a: float) -> Vector3:
	return Vector3(p.x, cos(a) * p.y, sin(a) * p.y)


## The normal at a corner of a face: shared with its neighbour on a curve.
static func _shade(neighbour: Vector2, face: Vector2) -> Vector2:
	return (neighbour + face).normalized() if neighbour.dot(face) > cos(SMOOTH) else face


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, na: Vector3, nb: Vector3, nc: Vector3,
		nd: Vector3) -> void:
	_tri(st, a, b, c, na, nb, nc)
	_tri(st, a, c, d, na, nc, nd)


## Adds a triangle facing the way its normals point.
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3) -> void:
	var flip := (b - a).cross(c - a).dot(na + nb + nc) > 0.0
	st.set_normal(na); st.add_vertex(a)
	st.set_normal(nc if flip else nb); st.add_vertex(c if flip else b)
	st.set_normal(nb if flip else nc); st.add_vertex(b if flip else c)
