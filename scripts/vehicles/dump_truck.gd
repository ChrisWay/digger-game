class_name DumpTruck
extends Node3D
## A tipper truck waiting to be loaded. Soil clumps that fall into the body
## are caught and counted. Once full, the truck drives off site, tips its
## load elsewhere and comes back empty for the next one.

signal load_delivered(volume: float, count: int)

@export var terrain_path: NodePath
@export var capacity := 4.0       ## m^3, GUESS for a small 4-axle tipper heaped
@export var body_size := Vector3(2.3, 1.1, 4.2)  ## inside of the tipper body
@export var paint := Color(0.75, 0.12, 0.1)
## Heading in degrees (0 = facing -Z). Applied on ready.
@export var yaw_deg := 0.0

## Boxes nothing can go through (see [SolidBox]). The body is open on top.
var solids: Array[SolidBox] = []
var solid_reach := 5.5
## True while something is in the truck's way.
var blocked := false

enum State { WAITING, LEAVING, AWAY, RETURNING }

var state := State.WAITING
var load_mix: Array[float] = Soil.empty()
var fill := 0.0
var loads_delivered := 0

var _terrain: DigTerrain
var _home: Transform3D
var _timer := 0.0
var _speed := 0.0
var _body_origin := Vector3.ZERO  ## inside floor centre of the body, local
var _load_mesh: MeshInstance3D
var _wheels: Array[Node3D] = []
var _treads: Array[GroundMarks.Tread] = []


func _ready() -> void:
	add_to_group("soil_containers")
	add_to_group(SolidBox.MOVING)
	_terrain = get_node(terrain_path) as DigTerrain
	rotation.y = deg_to_rad(yaw_deg)
	_build()
	Machine.merge_static_meshes(self)
	_snap_to_ground()
	_home = global_transform


## Called by SoilParticles: returns true if the clump at [param pos] landed
## in the body and was taken. [param amounts] is the volume (m^3) of each
## material in it.
func try_catch(pos: Vector3, amounts: Array[float]) -> bool:
	if state != State.WAITING:
		return false
	var local := global_transform.affine_inverse() * pos
	var rel := local - _body_origin
	if absf(rel.x) > body_size.x * 0.5 or absf(rel.z) > body_size.z * 0.5:
		return false
	var surface := _load_height()
	if rel.y > surface + 0.05 or rel.y < -0.3:
		return false
	if fill >= capacity * 1.15:
		return false  # heaped full: it spills off
	for m in Soil.COUNT:
		load_mix[m] += amounts[m]
	fill = Soil.total(load_mix)
	_update_load_visual()
	if fill >= capacity:
		state = State.LEAVING
		_timer = 0.0
	return true


## 1 with the body empty, when it booms like a drum, down to 0 when it is full.
func hollowness() -> float:
	return clampf(1.0 - fill / (capacity * 0.6), 0.0, 1.0)


func reset() -> void:
	global_transform = _home
	_snap_to_ground()
	_home = global_transform
	for t in _treads:
		t.lift()
	state = State.WAITING
	blocked = false
	_speed = 0.0
	load_mix = Soil.empty()
	fill = 0.0
	loads_delivered = 0
	visible = true
	_update_load_visual()


func save_state() -> Dictionary:
	return {"state": state, "pos": global_position, "timer": _timer, "speed": _speed,
			"load": load_mix.duplicate(), "delivered": loads_delivered}


## Puts the truck back as it was at [method save_state], or parked and empty if
## [param saved] is empty.
func load_state(saved: Dictionary) -> void:
	reset()
	if saved.is_empty():
		return
	state = saved.state
	global_position = saved.pos
	_timer = saved.timer
	_speed = saved.speed
	load_mix.assign(saved.load)
	fill = Soil.total(load_mix)
	loads_delivered = saved.delivered
	visible = state != State.AWAY
	_update_load_visual()


func _load_height() -> float:
	return clampf(fill / (body_size.x * body_size.z), 0.0, body_size.y * 1.3)


func _physics_process(delta: float) -> void:
	_timer += delta
	match state:
		State.LEAVING:
			# Pull forward and away.
			var dir := -global_basis.z
			_roll(dir, 8.0, 2.0, delta)
			global_position += dir * _speed * delta
			_spin_wheels(_speed * delta)
			if blocked:
				_timer -= delta  # it isn't getting anywhere
			if _off_site(global_position, 6.0) or _timer > 30.0:
				state = State.AWAY
				_timer = 0.0
				visible = false
				loads_delivered += 1
				load_delivered.emit(fill, loads_delivered)
				load_mix = Soil.empty()
				fill = 0.0
				_update_load_visual()
		State.AWAY:
			if _timer > 4.0:
				state = State.RETURNING
				_timer = 0.0
				visible = true
				global_transform = _home
				# Arrives from off site (through the gate), reversing in.
				var d := 0.0
				while not _off_site(_home.origin - _home.basis.z * d, 6.0) and d < 200.0:
					d += 2.0
				global_position -= _home.basis.z * d
		State.RETURNING:
			var to_home := _home.origin - global_position
			var d := to_home.length()
			if d < 0.05:
				global_transform = _home
				state = State.WAITING
				blocked = false
				_speed = 0.0
			else:
				_roll(to_home / d, clampf(d * 0.8, 1.0, 8.0), 4.0, delta)
				global_position += to_home / d * minf(_speed * delta, d)
				_spin_wheels(-_speed * delta)
	if state != State.WAITING:
		_snap_y()
		if _terrain.marks and state != State.AWAY:
			for t in _treads:
				_terrain.marks.roll(t, global_transform)


## Works out [member _speed] towards [param top]: the driver brakes for any
## machine in the way along [param dir], and waits for it to move.
func _roll(dir: Vector3, top: float, accel: float, delta: float) -> void:
	const BRAKES := 10.0
	var look := (1.0 if blocked else 0.4) + _speed * _speed / (2.0 * BRAKES) + _speed * delta
	var others: Array[SolidBox] = []
	for thing in get_tree().get_nodes_in_group(SolidBox.MOVING):
		if thing != self and global_position.distance_to(thing.global_position) < solid_reach + thing.solid_reach + look:
			others.append_array(thing.solids)
	blocked = false
	if not others.is_empty():
		var steps := ceili(look / 0.4)
		var now := SolidBox.depth(solids, others)
		for k in steps:
			var hit := SolidBox.depth(solids, others, dir * look * (k + 1) / steps)
			if SolidBox.stops(now, hit):
				blocked = true
				break
	if blocked:
		_speed = move_toward(_speed, 0.0, BRAKES * delta)
	else:
		_speed = minf(move_toward(_speed, top, accel * delta), top)


func _off_site(p: Vector3, margin: float) -> bool:
	var l := _terrain.to_local(p)
	var e := _terrain.get_half_extent() + margin
	return absf(l.x) > e or absf(l.z) > e


func _snap_y() -> void:
	global_position.y = _terrain.get_height_at(global_position)


func _snap_to_ground() -> void:
	_snap_y()


func _spin_wheels(dist: float) -> void:
	for w in _wheels:
		w.rotation.x -= dist / 0.5


func _update_load_visual() -> void:
	var h := _load_height()
	_load_mesh.visible = h > 0.01
	_load_mesh.scale = Vector3(1.0, maxf(h, 0.01), 1.0)
	_load_mesh.position = _body_origin + Vector3(0, h * 0.5, 0)
	if _load_mesh.visible:
		(_load_mesh.material_override as StandardMaterial3D).albedo_color = Soil.mix_color(load_mix)


func _build() -> void:
	var mats := Rig.materials(paint, Color(0.12, 0.12, 0.13))
	var bx := body_size.x
	var by := body_size.y
	var bz := body_size.z
	_body_origin = Vector3(0, 1.25, 1.2)

	# Chassis, front is -Z: two rails with cross members.
	for s in [-1.0, 1.0]:
		Rig.block(self, Vector3(0.1, 0.26, 7.2), Vector3(s * 0.42, 0.88, -0.22), mats.dark)
	for z: float in [-3.6, -2.2, -0.9, 0.4, 2.1, 3.3]:
		Rig.block(self, Vector3(0.8, 0.18, 0.12), Vector3(0.0, 0.88, z), mats.dark)
	Rig.block(self, Vector3(2.2, 0.12, 0.1), Vector3(0.0, 0.72, 3.4), mats.dark)  # rear bar
	Rig.block(self, Vector3(0.8, 0.7, 1.3), Vector3(0.0, 0.95, -3.1), mats.dark)  # engine

	# Cab.
	var cab_floor := 1.06
	Rig.cab(self, PackedVector2Array([Vector2(-4.05, cab_floor), Vector2(-3.92, 2.68), Vector2(-2.28, 2.68), Vector2(-2.25, cab_floor)]),
			0.0, 2.36, 0.09, Vector3(1.8, 1.8, 1.95), mats)
	Rig.block(self, Vector3(2.2, 0.08, 1.65), Vector3(0.0, 1.25, -3.12), mats.dark)
	for s in [-1.0, 1.0]:
		Rig.seat(self, Vector3(s * 0.62, 1.29, -2.85), 0.35, mats)
	Rig.block(self, Vector3(2.1, 0.3, 0.3), Vector3(0.0, 1.66, -3.8), mats.dark)
	Rig.steering(self, Vector3(-0.62, 1.4, -3.75), Vector3(-0.62, 1.95, -3.5), 0.2, mats)
	# Grille, bumper, lamps, mirrors, steps.
	Rig.block(self, Vector3(1.5, 0.42, 0.05), Vector3(0.0, 1.5, -4.06), mats.dark)
	for k in 4:
		Rig.block(self, Vector3(1.4, 0.025, 0.03), Vector3(0.0, 1.36 + k * 0.095, -4.09), mats.steel, 0.0)
	Rig.block(self, Vector3(2.38, 0.36, 0.26), Vector3(0.0, 0.88, -4.02), mats.dark, 0.05)
	for s in [-1.0, 1.0]:
		Rig.lamp(self, Vector3(s * 0.95, 0.93, -4.1), 0.24, mats)
		Rig.lamp(self, Vector3(s * 0.95, 0.86, 3.42), 0.18, mats, true)
		Rig.rod(self, Vector3(s * 1.15, 2.5, -3.95), Vector3(s * 1.34, 2.42, -4.08), 0.018, mats.dark)
		Rig.block(self, Vector3(0.2, 0.42, 0.07), Vector3(s * 1.36, 2.2, -4.08), mats.dark, 0.02)
		# Fuel tank and air tanks behind the second axle.
		Rig.rod(self, Vector3(s * 0.84, 0.76, -0.75), Vector3(s * 0.84, 0.76, 0.55), 0.24, mats.steel)

	# Tipper body, with ribs down its sides and a ram between it and the cab.
	Rig.block(self, Vector3(bx + 0.16, 0.12, bz + 0.16), _body_origin + Vector3(0, -0.06, 0), mats.paint, 0.0)       # floor
	for s in [-1.0, 1.0]:
		var side := Vector3(s * (bx * 0.5 + 0.04), 0.0, 0.0)
		Rig.block(self, Vector3(0.08, by, bz + 0.16), _body_origin + side + Vector3(0, by * 0.5, 0), mats.paint, 0.01)
		Rig.block(self, Vector3(0.12, 0.09, bz + 0.18), _body_origin + side + Vector3(s * 0.02, by - 0.02, 0), mats.paint, 0.015)
		Rig.block(self, Vector3(0.12, 0.1, bz + 0.18), _body_origin + side + Vector3(s * 0.02, -0.02, 0), mats.paint, 0.015)
		for k in 6:
			Rig.block(self, Vector3(0.07, by, 0.1), _body_origin + side + Vector3(s * 0.05, by * 0.5, (k / 5.0 - 0.5) * (bz - 0.1)), mats.paint, 0.012)
		Rig.block(self, Vector3(0.1, 0.12, bz), Vector3(s * 0.42, 1.1, _body_origin.z), mats.dark)
		Rig.block(self, Vector3(0.05, 0.16, 0.14), _body_origin + Vector3(s * bx * 0.42, by + 0.02, bz * 0.5 + 0.08), mats.dark)  # tailgate hinges
	Rig.block(self, Vector3(bx + 0.16, by + 0.3, 0.08), _body_origin + Vector3(0, (by + 0.3) * 0.5, -bz * 0.5 - 0.04), mats.paint, 0.01)  # headboard
	Rig.block(self, Vector3(bx + 0.2, 0.09, 0.12), _body_origin + Vector3(0, by + 0.28, -bz * 0.5 - 0.05), mats.paint, 0.015)
	Rig.block(self, Vector3(bx + 0.16, by, 0.08), _body_origin + Vector3(0, by * 0.5, bz * 0.5 + 0.04), mats.paint, 0.01)       # tailgate
	for k in 3:
		Rig.block(self, Vector3(bx + 0.1, 0.07, 0.06), _body_origin + Vector3(0, 0.12 + k * 0.42, bz * 0.5 + 0.1), mats.paint, 0.012)
	Rig.cyl(self, 0.15, 1.1, Vector3(0.0, 1.4, -1.28), mats.dark, false)
	Rig.cyl(self, 0.11, 0.5, Vector3(0.0, 2.1, -1.28), mats.chrome, false)
	Rig.block(self, Vector3(0.36, 0.14, 0.32), Vector3(0.0, 2.34, -1.15), mats.dark)
	Rig.block(self, Vector3(0.5, 0.16, 0.36), Vector3(0.0, 0.92, -1.28), mats.dark)
	Rig.cyl(self, 0.09, 1.0, Vector3(0.95, 1.75, -2.05), mats.dark, false)
	Rig.cyl(self, 0.06, 0.75, Vector3(0.95, 2.6, -2.05), mats.chrome, false)
	Rig.block(self, Vector3(0.5, 0.5, 0.3), Vector3(0.72, 1.0, -2.05), mats.dark)

	_solid(Vector3(bx + 0.16, 1.15, 8.0), Vector3(0, 0.6, 0.2))  # chassis and wheels
	_solid(Vector3(2.4, 1.9, 2.0), Vector3(0, 1.75, -3.15))       # cab
	for side in [-1.0, 1.0]:
		_solid(Vector3(0.08, by, bz + 0.16), _body_origin + Vector3(side * (bx * 0.5 + 0.04), by * 0.5, 0))
	_solid(Vector3(bx + 0.16, by + 0.3, 0.08), _body_origin + Vector3(0, (by + 0.3) * 0.5, -bz * 0.5 - 0.04))
	_solid(Vector3(bx + 0.16, by, 0.08), _body_origin + Vector3(0, by * 0.5, bz * 0.5 + 0.04))
	_load_mesh = MeshInstance3D.new()
	_load_mesh.mesh = _heap_mesh(bx - 0.02, bz - 0.02)
	_load_mesh.material_override = SoilLook.load_material()
	_load_mesh.set_meta("keep", true)
	add_child(_load_mesh)
	_update_load_visual()

	# Wheels: two steering axles, then two driven ones with twin tyres.
	for z: float in [-3.05, -1.62, 1.35, 2.62]:
		var twin := z > 0.0
		Rig.cyl(self, 0.09, 1.9, Vector3(0.0, 0.5, z), mats.dark)
		for side in [-1.0, 1.0]:
			for x: float in ([1.07, 0.78] if twin else [1.03]):
				var w := Node3D.new()
				w.position = Vector3(side * x, 0.5, z)
				add_child(w)
				Rig.wheel(w, 0.5, 0.26 if twin else 0.32, side, mats, mats.steel, 22)
				_wheels.append(w)
				# The axles between only drive over what these leave.
				if absf(z) > 2.0:
					_treads.append(GroundMarks.Tread.new(GroundMarks.Kind.TYRE, Vector3(side * x, 0.0, z),
							0.26 if twin else 0.32, TAU * 0.5 / 22, 0.9))
			var guard := Vector2(z, 0.5)
			Rig.add(self, Rig.band_mesh(Rig.arc(guard, 0.58, deg_to_rad(15.0), deg_to_rad(165.0), 12),
					Rig.arc(guard, 0.555, deg_to_rad(15.0), deg_to_rad(165.0), 12), 0.56 if twin else 0.36),
					Vector3(side * (0.92 if twin else 1.02), 0.0, 0.0), mats.dark)


## A heap filling a box [param w] by [param l], 1 m deep on average: highest
## in the middle and a little lumpy. Its height is scaled to the load.
static func _heap_mesh(w: float, l: float) -> ArrayMesh:
	const NX := 14
	const NZ := 24
	var top := func(i: int, j: int) -> Vector3:
		var a := i / float(NX) * 2.0 - 1.0
		var b := j / float(NZ) * 2.0 - 1.0
		var y := 0.62 + 0.86 * (1.0 - a * a) * (1.0 - b * b)
		y += 0.05 * sin(i * 2.3 + j * 1.1) + 0.04 * sin(j * 2.9 - i * 1.7)
		return Vector3(a * w * 0.5, y - 0.5, b * l * 0.5)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	for i in NX:
		for j in NZ:
			var p: Array[Vector3] = [top.call(i, j), top.call(i + 1, j), top.call(i + 1, j + 1), top.call(i, j + 1)]
			for k: int in [0, 1, 2, 0, 2, 3]:
				st.add_vertex(p[k])
	st.index()
	st.generate_normals()
	return st.commit()


func _solid(size: Vector3, pos: Vector3) -> void:
	solids.append(SolidBox.new(self, size, pos))

