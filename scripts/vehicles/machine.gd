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

@export_group("Paint")
@export var paint := Color(0.96, 0.66, 0.08)
@export var trim := Color(0.13, 0.13, 0.14)

var _terrain: DigTerrain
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


func get_cab_eye() -> Node3D:
	return _cab_eye


func teleport(pos: Vector3, yaw_rad: float) -> void:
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
