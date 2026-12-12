class_name Machine
extends Node3D
## Shared behaviour for every machine on site: sitting on the deformable
## ground, camera hooks, bucket reporting for the HUD, and helpers for
## building the visual rig from primitives.
##
## Machines are kinematic: they follow the terrain surface rather than being
## simulated rigid bodies, which keeps them stable on ground that is
## constantly being reshaped. Machine forward is -Z.

@export var terrain_path: NodePath
@export var particles_path: NodePath
@export var controls_enabled := true
@export var display_name := "Machine"
## Steepest slope (pitch or roll) the machine will drive onto.
@export var max_climb_deg := 32.0
## How much one pass over loose fill compacts it (0..1). Rubber tyres
## knead better than tracks; a vibrating roller is best (GUESSES).
@export var compaction_per_pass := 0.15

@export_group("Stability")
## Operating mass in kg, shared out between the machine's parts by
## [method _mass_points] (GUESSES).
@export var operating_mass := 2500.0
## A corner of the footprint whose ground is this far below the machine
## doesn't hold it up (e.g. a track hanging over a trench).
@export var unsupported_drop := 0.35

@export_group("Paint")
@export var paint := Color(0.96, 0.66, 0.08)
@export var trim := Color(0.13, 0.13, 0.14)

var _terrain: DigTerrain
## Microseconds all machines spent in their physics step since the F3
## overlay last read it.
static var stats_us := 0
var _frame_t0 := 0
var _particles: SoilParticles
var _yaw := 0.0
var _ground_y := 0.0
var _pitch := 0.0
var _roll := 0.0
var _initialised := false
## 0..1 engine demand, oil flow and end-stop pressure, for [MachineAudio].
var engine_load := 0.0
var hydraulic_flow := 0.0
var relief_valve := 0.0
var _cab_eye: Node3D
var _cylinders: Array = []
## Ground contact footprint used by [method _follow_ground].
var _foot_half_length := 0.8
var _foot_half_width := 0.5

## Tipping state. The machine pivots about one edge of its support polygon
## when its centre of mass (including the bucket load) moves outside it.
var tip_angle := 0.0
var tip_rate := 0.0
var tipped_over := false
## 0..1: how far the centre of mass is inside the support polygon, relative
## to the most it could be (for the HUD).
var stability := 1.0
var _tip_e := Vector3.ZERO      ## pivot edge point (machine local)
var _tip_a := Vector3.RIGHT     ## pivot axis (machine local, unit)
var _tip_n := Vector3.FORWARD   ## outward normal of the edge (machine local)
var _tip_sign := 1.0
var _ground_xform := Transform3D()
var _last_pos := Vector3.ZERO
var _vel := Vector3.ZERO
var _accel := Vector3.ZERO
var _have_vel := false

const GRAVITY := 9.81
const TIPPED_REST := deg_to_rad(80.0)


func _ready() -> void:
	_terrain = get_node(terrain_path) as DigTerrain
	_particles = get_node_or_null(particles_path) as SoilParticles
	_yaw = rotation.y


## The bucket whose load the HUD shows (null if none).
func primary_bucket() -> BucketSoil:
	return null


## Point the follow camera orbits around.
func get_focus_point() -> Vector3:
	return global_position + Vector3.UP


## Control help shown by the HUD while this machine is active.
func help_text() -> String:
	return ""


## Extra status for the HUD (e.g. which end of a backhoe is active).
func status_text() -> String:
	return ""


## Empties every bucket (used by the site reset).
func empty_buckets() -> void:
	var b := primary_bucket()
	if b:
		b.empty()


## How freely a joint can move given the bucket it carries: [param input]
## turns [param pivot] about world [param axis] (right-handed, positive input
## = positive rotation); the bucket's cutting edge then moves along
## axis x (edge - pivot), and [method BucketSoil.freedom] says how hard that
## is through whatever the bucket is buried in.
func _joint_freedom(soil: BucketSoil, bucket: Node3D, pivot: Vector3, axis: Vector3, input: float) -> float:
	if absf(input) < 0.01 or _terrain == null:
		return 1.0
	var edge := bucket.global_transform * soil.edge_local
	return soil.freedom(bucket, _terrain, axis.cross(edge - pivot) * signf(input))


## Updates the audio-facing state from the operator's inputs. [param joints]
## are the arm inputs (-1..1); [param at_stop] is how many of them are pushing
## against an end stop; [param travel] is the drive demand.
func _set_hydraulics(joints: Array[float], at_stop: int, travel: float, resistance: float) -> void:
	var flow := 0.0
	for j in joints:
		flow += absf(j)
	hydraulic_flow = clampf(flow / 2.0, 0.0, 1.0)
	relief_valve = clampf(at_stop + (1.0 - resistance) * 1.5, 0.0, 1.0)
	engine_load = clampf(hydraulic_flow * 0.7 + absf(travel) * 0.6 + relief_valve * 0.5, 0.0, 1.0)


## Ground contacts as [local position, radius, contacts in a row, share of
## over-pressed fill shoved aside] (tracks, tyres, drums). A track is several
## contacts in a row along its length. The last two entries are optional.
func _contacts() -> Array:
	return []


## Presses loose material under every contact down to the machine's footing,
## pushing it out to the sides and compacting it. [param moved] is how far
## the machine travelled this step. Call after the machine has moved.
func _make_ruts(moved: float) -> void:
	var side := global_basis.x
	side.y = 0.0
	side = side.normalized()
	for c in _contacts():
		var p: Vector3 = global_transform * (c[0] as Vector3)
		var r: float = c[1]
		var in_row: int = c[2] if c.size() > 2 else 1
		var displace: float = 1.0
		if c.size() > 3:
			# A drum shoves its share aside once per pass, spread over the
			# frames it spends on each cell (tracks and tyres cut the rut
			# immediately).
			displace = minf(1.0, (c[3] as float) * moved / (2.0 * r))
		# Spread one pass's compaction over the time a cell spends under the
		# contact patch(es).
		var amount := compaction_per_pass * moved / (2.0 * r) / in_row
		_terrain.press(p, r, p.y, side, amount, displace)


## Moves the machine without crossing slopes it can't climb: tries the move,
## and undoes it if the new pose is too steep and getting steeper.
func _try_move(new_pos: Vector3, new_yaw: float, blend: float) -> bool:
	if tip_angle > 0.0 or tipped_over:
		_follow_ground(blend)  # a tracks-off-the-ground machine can't drive
		return false
	var old_pos := global_position
	var old_yaw := _yaw
	var e := _terrain.get_half_extent() - _foot_half_length - 0.5
	new_pos.x = clampf(new_pos.x, -e, e)
	new_pos.z = clampf(new_pos.z, -e, e)
	var before := maxf(absf(_pitch), absf(_roll))
	global_position = new_pos
	_yaw = new_yaw
	_follow_ground(blend)
	var after := maxf(absf(_pitch), absf(_roll))
	if after > deg_to_rad(max_climb_deg) and after > before:
		global_position = old_pos
		_yaw = old_yaw
		_follow_ground(1.0)
		return false
	_make_ruts(old_pos.distance_to(global_position) + absf(new_yaw - old_yaw) * _foot_half_length)
	return true


# --------------------------------------------------------------------------
# Stability and tipping
# --------------------------------------------------------------------------

## The machine's mass as [position (machine local), kg] pairs, including the
## arm and bucket loads. Subclasses override this.
func _mass_points() -> Array:
	return [[Vector3(0.0, 0.8, 0.0), operating_mass]]


## Corners of the footprint (machine local x, z) when every contact is on
## firm ground. Convex, in order.
func _support_polygon() -> PackedVector2Array:
	var l := _foot_half_length
	var w := _foot_half_width
	return PackedVector2Array([Vector2(-w, -l), Vector2(w, -l), Vector2(w, l), Vector2(-w, l)])


## True while the machine can be driven and worked.
func can_operate() -> bool:
	return controls_enabled and not tipped_over


## Uprights a machine that has tipped (a recovery crane, in game terms).
func recover() -> void:
	tip_angle = 0.0
	tip_rate = 0.0
	tipped_over = false
	global_transform = _ground_xform
	_have_vel = false
	_follow_ground(1.0)


func stability_text() -> String:
	if tipped_over:
		return "TIPPED OVER: Backspace to right it"
	if tip_angle > 0.002:
		return "TIPPING! %.0f°" % rad_to_deg(tip_angle)
	if stability < 0.25:
		return "Stability low (%d%%)" % roundi(stability * 100.0)
	return ""


## Call first in _physics_process: puts the machine back on its ground pose
## so movement and ground following ignore the tip.
func _begin_frame() -> void:
	_frame_t0 = Time.get_ticks_usec()
	if tip_angle > 0.0 or tipped_over:
		global_transform = _ground_xform


## Call last in _physics_process: works out where the centre of mass is
## against the support polygon, runs the tipping dynamics and tilts the
## machine about the pivot edge.
func _update_stability(delta: float) -> void:
	_stability_body(delta)
	stats_us += Time.get_ticks_usec() - _frame_t0


func _stability_body(delta: float) -> void:
	if delta <= 0.0:
		return
	_ground_xform = global_transform
	# Horizontal acceleration (braking, cornering) adds to gravity.
	var pos := global_position
	if _have_vel:
		var v := (pos - _last_pos) / delta
		v.y = 0.0
		var a := (v - _vel) / delta
		a = a.limit_length(6.0)
		_accel = _accel.lerp(a, clampf(delta * 8.0, 0.0, 1.0))
		_vel = v
	else:
		_vel = Vector3.ZERO
		_accel = Vector3.ZERO
		_have_vel = true
	_last_pos = pos
	var inv := _ground_xform.basis.inverse()
	var g_l := (inv * (Vector3.DOWN * GRAVITY - _accel)).normalized()
	var g_mag := (Vector3.DOWN * GRAVITY - _accel).length()

	var mass := 0.0
	var com := Vector3.ZERO
	for mp in _mass_points():
		com += (mp[0] as Vector3) * (mp[1] as float)
		mass += mp[1]
	if mass <= 0.0:
		return
	com /= mass

	if tipped_over:
		tip_angle = move_toward(tip_angle, TIPPED_REST, delta * 1.5)
		_apply_tilt()
		return

	var poly := _supported_polygon()
	# Centre of mass projected along gravity onto the footprint plane.
	var proj := com - g_l * (com.y / minf(g_l.y, -0.05))
	var p2 := Vector2(proj.x, proj.z)
	var worst := -INF
	var worst_k := 0
	var inradius := INF
	var centre := Vector2.ZERO
	for q in poly:
		centre += q
	centre /= poly.size()
	var n := poly.size()
	var ccw := _poly_area(poly) > 0.0
	for k in n:
		var a := poly[k]
		var b := poly[(k + 1) % n]
		var e := (b - a).normalized()
		var out := Vector2(e.y, -e.x) if ccw else Vector2(-e.y, e.x)
		var d := (p2 - a).dot(out)
		inradius = minf(inradius, (a - centre).dot(out))
		if d > worst:
			worst = d
			worst_k = k
	if n == 2:
		# Only one side is supported: the machine pivots about that line.
		var e := (poly[1] - poly[0]).normalized()
		var out := Vector2(e.y, -e.x)
		if (p2 - poly[0]).dot(out) < 0.0:
			out = -out
		worst = absf((p2 - poly[0]).dot(out)) + 0.01
		_set_edge(poly[0], poly[1], out)
		inradius = 1.0
	elif tip_angle <= 0.0:
		var a := poly[worst_k]
		var b := poly[(worst_k + 1) % n]
		var e := (b - a).normalized()
		_set_edge(a, b, Vector2(e.y, -e.x) if ccw else Vector2(-e.y, e.x))
	stability = clampf(-worst / maxf(inradius, 0.05), 0.0, 1.0)

	if tip_angle <= 0.0 and worst <= 0.0:
		tip_angle = 0.0
		tip_rate = 0.0
		return
	# Rigid body pivoting about the edge: gravity's lever arm about the edge,
	# over the moment of inertia (point mass plus a body-size term).
	var rot := Basis(_tip_a, _tip_sign * tip_angle)
	var d := com - _tip_e
	var d_rot := rot * d
	var out_g := (_tip_n - g_l * _tip_n.dot(g_l)).normalized()
	var lever := d_rot.dot(out_g)
	var r_perp := d - _tip_a * d.dot(_tip_a)
	var inertia := r_perp.length_squared() + 0.5
	var acc := g_mag * lever / inertia
	tip_rate += acc * delta
	tip_rate *= 1.0 - minf(delta * 0.8, 0.5)
	tip_angle += tip_rate * delta
	if tip_angle <= 0.0:
		tip_angle = 0.0
		# Comes down with a thump and a little bounce.
		tip_rate = -tip_rate * 0.15 if tip_rate < -0.4 else 0.0
	# Once the centre of mass is well past the edge there's no coming back.
	if tip_angle > deg_to_rad(55.0) and lever > 0.0:
		tipped_over = true
	_apply_tilt()


func _set_edge(a: Vector2, b: Vector2, out: Vector2) -> void:
	_tip_e = Vector3(a.x, 0.0, a.y)
	_tip_a = Vector3(b.x - a.x, 0.0, b.y - a.y).normalized()
	_tip_n = Vector3(out.x, 0.0, out.y)
	# Positive tip angle lowers the outside of the edge.
	_tip_sign = 1.0 if (Basis(_tip_a, 0.1) * _tip_n).y < 0.0 else -1.0


func _apply_tilt() -> void:
	if tip_angle <= 0.0:
		global_transform = _ground_xform
		return
	var rot := Basis(_tip_a, _tip_sign * tip_angle)
	global_transform = _ground_xform * Transform3D(rot, _tip_e - rot * _tip_e)


## The support polygon minus corners that are hanging over a drop.
func _supported_polygon() -> PackedVector2Array:
	var poly := _support_polygon()
	var keep := PackedVector2Array()
	var centre := Vector2.ZERO
	for q in poly:
		centre += q
	centre /= poly.size()
	# Walk in from each corner to the first point that has ground under it
	# (e.g. the edge of a trench a track is hanging over).
	# Walk in across the machine from each corner (a track over a trench).
	# Like [method _follow_ground], a corner counts as held if the ground is
	# high enough anywhere along the end half of its side (tracks and wheel
	# pairs are long contacts). At worst the machine balances on its centre
	# line.
	for q in poly:
		var held := Vector2(centre.x, q.y)
		for f: float in [1.0, 0.75, 0.5, 0.25]:
			var lq := Vector2(lerpf(centre.x, q.x, f), q.y)
			var best := -INF
			var wy := 0.0
			for k in 3:
				var sp := Vector2(lq.x, lerpf(centre.y, lq.y, 1.0 - k * 0.33))
				var wp := _ground_xform * Vector3(sp.x, 0.0, sp.y)
				best = maxf(best, _terrain.get_firm_height_at(wp) - wp.y)
			if best > -unsupported_drop:
				held = lq
				break
		keep.append(held)
	return keep if keep.size() >= 2 else poly


static func _poly_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for k in poly.size():
		var p := poly[k]
		var q := poly[(k + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return a * 0.5


func get_cab_eye() -> Node3D:
	return _cab_eye


func teleport(pos: Vector3, yaw_rad: float) -> void:
	tip_angle = 0.0
	tip_rate = 0.0
	tipped_over = false
	_have_vel = false
	global_basis = Basis(Vector3.UP, yaw_rad)
	global_position = pos
	_yaw = yaw_rad
	_follow_ground(1.0)


func _follow_ground(blend: float) -> void:
	var basis_yaw := Basis(Vector3.UP, _yaw)
	# Corner heights: [left-front, right-front, left-back, right-back]
	var h: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var corner := 0
	for end: float in [1.0, -1.0]:
		for side: float in [-1.0, 1.0]:
			var best := -INF
			for k in 3:
				var along: float = end * _foot_half_length * (1.0 - k * 0.33)
				var off := basis_yaw * Vector3(side * _foot_half_width, 0.0, -along)
				best = maxf(best, _terrain.get_firm_height_at(global_position + off))
			h[corner] = best
			corner += 1
	# A side hanging over a drop (a trench edge, a ledge) doesn't pull the
	# machine down with it: it rests on the supported side, and the tipping
	# model decides whether it falls in. A steady slope passes through the
	# centre line; a drop leaves the centre high.
	# Compared row by row (front corners with the front of the centre line).
	for row in 2:
		var end := 1.0 if row == 0 else -1.0
		var hc := -INF
		for k in 3:
			var along: float = end * _foot_half_length * (1.0 - k * 0.33)
			hc = maxf(hc, _terrain.get_firm_height_at(global_position + basis_yaw * Vector3(0.0, 0.0, -along)))
		var l := row * 2
		var r := l + 1
		var hang_l := h[l] < 2.0 * hc - h[r] - unsupported_drop
		var hang_r := h[r] < 2.0 * hc - h[l] - unsupported_drop
		if hang_l and hang_r:
			# Balanced on a ridge.
			h[l] = maxf(h[l], hc)
			h[r] = maxf(h[r], hc)
		elif hang_l:
			h[l] = 2.0 * hc - h[r]
		elif hang_r:
			h[r] = 2.0 * hc - h[l]
	var front: float = (h[0] + h[1]) * 0.5
	var back: float = (h[2] + h[3]) * 0.5
	var left: float = (h[0] + h[2]) * 0.5
	var right: float = (h[1] + h[3]) * 0.5
	var target_y := maxf((front + back) * 0.5, (left + right) * 0.5)
	var target_pitch := atan2(front - back, _foot_half_length * 2.0)
	var target_roll := atan2(right - left, _foot_half_width * 2.0)
	_ground_y = lerpf(_ground_y, target_y, blend) if _initialised else target_y
	_pitch = lerp_angle(_pitch, target_pitch, blend) if _initialised else target_pitch
	_roll = lerp_angle(_roll, target_roll, blend) if _initialised else target_roll
	global_position.y = _ground_y
	global_basis = Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, _pitch) * Basis(Vector3.BACK, _roll)
	_ground_xform = global_transform


func _mat(c: Color, metallic := 0.2, rough := 0.55) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = metallic
	m.roughness = rough
	return m


func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, name_hint := "") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	if name_hint != "":
		mi.name = name_hint
	parent.add_child(mi)
	return mi


func _cyl(parent: Node3D, radius: float, length: float, pos: Vector3, mat: Material, axis_x := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = length
	cm.radial_segments = 16
	mi.mesh = cm
	mi.position = pos
	if axis_x:
		mi.rotation.z = PI * 0.5
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _add_ram(a: Node3D, a_off: Vector3, b: Node3D, b_off: Vector3, barrel_mat: Material, rod_mat: Material,
		u: float = 1.0) -> void:
	var barrel := MeshInstance3D.new()
	var bm := CylinderMesh.new()
	bm.top_radius = 0.045 * u
	bm.bottom_radius = 0.045 * u
	bm.height = 1.0
	bm.radial_segments = 12
	barrel.mesh = bm
	barrel.material_override = barrel_mat
	barrel.top_level = true
	add_child(barrel)
	var rod := MeshInstance3D.new()
	var rm := CylinderMesh.new()
	rm.top_radius = 0.025 * u
	rm.bottom_radius = 0.025 * u
	rm.height = 1.0
	rm.radial_segments = 10
	rod.mesh = rm
	rod.material_override = rod_mat
	rod.top_level = true
	add_child(rod)
	_cylinders.append([barrel, rod, a, a_off, b, b_off])


func _update_cylinders() -> void:
	for c in _cylinders:
		var pa: Vector3 = (c[2] as Node3D).global_transform * (c[3] as Vector3)
		var pb: Vector3 = (c[4] as Node3D).global_transform * (c[5] as Vector3)
		var v := pb - pa
		var length := v.length()
		if length < 1e-3:
			continue
		var y := v / length
		var x := y.cross(Vector3.UP)
		if x.length() < 1e-3:
			x = y.cross(Vector3.RIGHT)
		x = x.normalized()
		var z := x.cross(y)
		var barrel_len := length * 0.6
		var rod_len := length * 0.55
		(c[0] as Node3D).global_transform = Transform3D(Basis(x, y * barrel_len, z), pa + y * barrel_len * 0.5)
		(c[1] as Node3D).global_transform = Transform3D(Basis(x, y * rod_len, z), pb - y * rod_len * 0.5)


## Merges the static primitive parts of a rig into one mesh per parent node
## and material, so a machine costs a handful of draw calls instead of
## hundreds (each part is drawn again for every shadow cascade). Only leaf
## MeshInstance3Ds are merged; top-level parts (rams), parts with children
## and parts tagged with [code]set_meta("keep", true)[/code] (soil loads that
## scale or recolour at runtime) stay as they are.
static func merge_static_meshes(root: Node) -> int:
	var removed := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		var groups := {}
		var order: Array = []
		for child in node.get_children():
			if child.get_child_count() > 0 or not child is MeshInstance3D:
				stack.append(child)
				continue
			var mi := child as MeshInstance3D
			if mi.top_level or not mi.visible or mi.has_meta("keep") or mi.mesh == null \
					or mi.mesh.get_surface_count() != 1:
				continue
			var key := "%d|%s" % [mi.material_override.get_instance_id() if mi.material_override else 0,
					"prim" if mi.mesh is PrimitiveMesh else "array"]
			if not groups.has(key):
				groups[key] = []
				order.append(key)
			groups[key].append(mi)
		var parts := 0
		for key in order:
			parts += (groups[key] as Array).size()
		if parts < 2:
			continue
		var am := ArrayMesh.new()
		for key in order:
			var list: Array = groups[key]
			var st := SurfaceTool.new()
			for mi in list:
				st.append_from(mi.mesh, 0, mi.transform)
			st.commit(am)
			am.surface_set_material(am.get_surface_count() - 1, (list[0] as MeshInstance3D).material_override)
		var merged := MeshInstance3D.new()
		merged.name = "Merged"
		merged.mesh = am
		node.add_child(merged)
		for key in order:
			for mi in groups[key]:
				node.remove_child(mi)
				mi.queue_free()
				removed += 1
	return removed


## The soil in a bucket as a mesh. [param interior] is the inside of the
## bucket's cross-section (z, y) in its local space, as a closed polygon;
## the soil fills it from the side opposite [param up] (the direction the
## soil surface faces, also in (z, y)) until it covers [param f] of its area,
## and is extruded across the bucket's width (x = ±[param half_width]).
## Shaping the load to the bucket keeps it from poking out through the shell.
static func bucket_load_mesh(interior: PackedVector2Array, up: Vector2, half_width: float, f: float) -> ArrayMesh:
	var lo := INF
	var hi := -INF
	for p in interior:
		lo = minf(lo, p.dot(up))
		hi = maxf(hi, p.dot(up))
	var target := absf(_poly_area(interior)) * clampf(f, 0.0, 1.0)
	var a := lo
	var b := hi
	for i in 24:
		var mid := (a + b) * 0.5
		if absf(_poly_area(_clip_below(interior, up, mid))) < target:
			a = mid
		else:
			b = mid
	var sec := _clip_below(interior, up, b)
	if sec.size() < 3:
		return null
	var tris := Geometry2D.triangulate_polygon(sec)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side in [-half_width, half_width]:
		for k in tris.size():
			var p := sec[tris[k]]
			st.add_vertex(Vector3(side, p.y, p.x))
	for k in sec.size():
		var p := sec[k]
		var q := sec[(k + 1) % sec.size()]
		var l := Vector3(-half_width, 0.0, 0.0)
		var r := Vector3(half_width, 0.0, 0.0)
		var pv := Vector3(0.0, p.y, p.x)
		var qv := Vector3(0.0, q.y, q.x)
		st.add_vertex(pv + l); st.add_vertex(pv + r); st.add_vertex(qv + l)
		st.add_vertex(pv + r); st.add_vertex(qv + r); st.add_vertex(qv + l)
	st.generate_normals()
	return st.commit()


## The part of [param poly] where p · [param up] <= [param level]
## (Sutherland-Hodgman against one half-plane).
static func _clip_below(poly: PackedVector2Array, up: Vector2, level: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := poly.size()
	for k in n:
		var p := poly[k]
		var q := poly[(k + 1) % n]
		var dp := p.dot(up) - level
		var dq := q.dot(up) - level
		if dp <= 0.0:
			out.append(p)
		if (dp < 0.0 and dq > 0.0) or (dp > 0.0 and dq < 0.0):
			out.append(p + (q - p) * (dp / (dp - dq)))
	return out


## [param poly] shrunk towards its centre by [param k] (so a load sits just
## inside the shell instead of z-fighting with it).
static func _shrink(poly: PackedVector2Array, k: float) -> PackedVector2Array:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= maxf(poly.size(), 1)
	var out := PackedVector2Array()
	for p in poly:
		out.append(c + (p - c) * k)
	return out
