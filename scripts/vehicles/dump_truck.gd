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
## in the body and was taken.
func try_catch(pos: Vector3, volume: float, material: int) -> bool:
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
	load_mix[material] += volume
	fill = Soil.total(load_mix)
	_update_load_visual()
	if fill >= capacity:
		state = State.LEAVING
		_timer = 0.0
	return true


func reset() -> void:
	global_transform = _home
	_snap_to_ground()
	_home = global_transform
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
	var red := _m(paint)
	var dark := _m(Color(0.12, 0.12, 0.13))
	var steel := _m(Color(0.55, 0.56, 0.58), 0.8)
	var rubber := _m(Color(0.06, 0.06, 0.06))
	var glass := _m(Color(0.2, 0.3, 0.4, 0.5))
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# Chassis, front is -Z.
	_b(Vector3(1.0, 0.35, 8.0), Vector3(0, 0.75, 0.2), dark)
	# Cab
	_b(Vector3(2.4, 1.7, 1.8), Vector3(0, 1.85, -3.1), red)
	_b(Vector3(2.3, 0.8, 0.05), Vector3(0, 2.25, -4.02), glass)
	_b(Vector3(2.4, 0.4, 0.3), Vector3(0, 1.0, -4.05), dark)  # bumper
	# Tipper body
	_body_origin = Vector3(0, 1.25, 1.2)
	var bx := body_size.x
	var by := body_size.y
	var bz := body_size.z
	_b(Vector3(bx + 0.16, 0.12, bz + 0.16), _body_origin + Vector3(0, -0.06, 0), red)       # floor
	for side in [-1.0, 1.0]:
		_b(Vector3(0.08, by, bz + 0.16), _body_origin + Vector3(side * (bx * 0.5 + 0.04), by * 0.5, 0), red)
	_b(Vector3(bx + 0.16, by + 0.3, 0.08), _body_origin + Vector3(0, (by + 0.3) * 0.5, -bz * 0.5 - 0.04), red)  # headboard
	_b(Vector3(bx + 0.16, by, 0.08), _body_origin + Vector3(0, by * 0.5, bz * 0.5 + 0.04), red)       # tailgate
	_solid(Vector3(bx + 0.16, 1.15, 8.0), Vector3(0, 0.6, 0.2))  # chassis and wheels
	_solid(Vector3(2.4, 1.9, 2.0), Vector3(0, 1.75, -3.15))       # cab
	for side in [-1.0, 1.0]:
		_solid(Vector3(0.08, by, bz + 0.16), _body_origin + Vector3(side * (bx * 0.5 + 0.04), by * 0.5, 0))
	_solid(Vector3(bx + 0.16, by + 0.3, 0.08), _body_origin + Vector3(0, (by + 0.3) * 0.5, -bz * 0.5 - 0.04))
	_solid(Vector3(bx + 0.16, by, 0.08), _body_origin + Vector3(0, by * 0.5, bz * 0.5 + 0.04))
	_load_mesh = MeshInstance3D.new()
	var lm := BoxMesh.new()
	lm.size = Vector3(bx - 0.02, 1.0, bz - 0.02)
	_load_mesh.mesh = lm
	_load_mesh.material_override = SoilLook.load_material()
	_load_mesh.set_meta("keep", true)
	add_child(_load_mesh)
	_update_load_visual()
	# Wheels: one steer axle, three at the back.
	for z in [-3.0, 0.2, 1.6, 3.0]:
		for side in [-1.0, 1.0]:
			var w := Node3D.new()
			w.position = Vector3(side * 1.05, 0.5, z)
			add_child(w)
			var t := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.5
			cm.bottom_radius = 0.5
			cm.height = 0.4
			t.mesh = cm
			t.rotation.z = PI * 0.5
			t.material_override = rubber
			w.add_child(t)
			var hub := MeshInstance3D.new()
			var hm := CylinderMesh.new()
			hm.top_radius = 0.25
			hm.bottom_radius = 0.25
			hm.height = 0.42
			hub.mesh = hm
			hub.rotation.z = PI * 0.5
			hub.material_override = steel
			w.add_child(hub)
			_wheels.append(w)


func _solid(size: Vector3, pos: Vector3) -> void:
	solids.append(SolidBox.new(self, size, pos))


func _m(c: Color, metal := 0.1) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = metal
	m.roughness = 0.6
	return m


func _b(size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	add_child(mi)
	return mi
