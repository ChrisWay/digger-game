class_name Excavator
extends Node3D
## A tracked excavator: undercarriage with dozer blade, slewing house with cab,
## and a boom / stick / bucket arm. Built from primitives at runtime so every
## dimension is an exported number (the defaults are a ~2.5 t mini digger).
##
## The machine is kinematic: it follows the ground rather than being simulated
## as a rigid body, which keeps it stable on a constantly changing heightfield.
## Soil interaction is volume-exact:
##   - the bucket's cutting edge carves the terrain; what it cuts goes into the
##     bucket while it has room, otherwise it is pushed ahead of the edge;
##   - when the bucket mouth tips past level, its load pours out as soil clumps
##     that land and become loose material;
##   - a lowered dozer blade cuts and pushes soil while driving.
## Machine forward is -Z.

signal load_changed(fill: float, capacity: float)

@export var terrain_path: NodePath
@export var particles_path: NodePath
@export var controls_enabled := true

@export_group("Dimensions (m)")
@export var track_length := 1.6
@export var track_width := 0.28
@export var track_gauge := 1.05      ## centre-to-centre distance of the tracks
@export var track_height := 0.36
@export var house_width := 1.15
@export var house_length := 1.25
@export var house_height := 0.55
@export var boom_length := 1.85
@export var stick_length := 1.05
@export var bucket_length := 0.42  ## pivot to cutting edge
@export var bucket_width := 0.45
@export var blade_width := 1.3

@export_group("Performance")
## GUESS: 0.06 m^3 is typical for a 2.5 t mini digger bucket.
@export var bucket_capacity := 0.06
@export var drive_speed := 1.1          ## m/s (about 4 km/h)
@export var turn_speed_deg := 40.0
@export var slew_speed_deg := 55.0
@export var boom_speed_deg := 32.0
@export var stick_speed_deg := 42.0
@export var bucket_speed_deg := 75.0
@export var blade_speed := 0.35         ## m/s
@export var max_climb_deg := 32.0
## Compacted soil the edge can break per second before the arm slows down.
@export var breakout_rate := 0.08

@export_group("Joint limits (deg)")
@export var boom_min := -38.0
@export var boom_max := 62.0
@export var stick_min := -160.0
@export var stick_max := -30.0
@export var bucket_min := -165.0
@export var bucket_max := 35.0

@export_group("Paint")
@export var paint := Color(0.96, 0.66, 0.08)
@export var trim := Color(0.13, 0.13, 0.14)

# Joint state
var slew := 0.0
var boom := 25.0
var stick := -95.0
var bucket := -60.0
var blade_height := 0.15  ## blade bottom relative to the tracks' ground line
var fill := 0.0                          ## total load, m^3
var load_mix: Array[float] = Soil.empty() ## load per material, m^3

var _terrain: DigTerrain
var _particles: SoilParticles
var _rng := RandomNumberGenerator.new()

# Node rig
var _undercarriage: Node3D
var _house: Node3D
var _boom: Node3D
var _stick: Node3D
var _bucket: Node3D
var _blade: Node3D
var _load_mesh: MeshInstance3D
var _cab_eye: Node3D
var _cylinders: Array = []  ## [MeshInstance3D, Node3D a, Vector3 a_off, Node3D b, Vector3 b_off]
var _track_wheels: Array[Node3D] = []

var _yaw := 0.0
var _ground_y := 0.0
var _pitch := 0.0
var _roll := 0.0
var _prev_edge := Vector3.ZERO
var _resistance := 1.0
var _track_phase := 0.0
var _initialised := false


func _ready() -> void:
	_terrain = get_node(terrain_path) as DigTerrain
	_particles = get_node_or_null(particles_path) as SoilParticles
	_yaw = rotation.y
	_build_rig()
	_apply_joints()
	_follow_ground(1.0)
	_prev_edge = get_edge_position()
	_initialised = true
	load_changed.emit.call_deferred(fill, bucket_capacity)


# --------------------------------------------------------------------------
# Public helpers
# --------------------------------------------------------------------------

## Centre of the bucket's cutting edge, world space.
func get_edge_position() -> Vector3:
	return _bucket.global_transform * Vector3(0.0, 0.0, -bucket_length)


## Direction the bucket mouth faces, world space.
func get_mouth_direction() -> Vector3:
	return (_bucket.global_basis * Vector3(0.0, -1.0, 0.0)).normalized()


func get_cab_eye() -> Node3D:
	return _cab_eye


func get_focus_point() -> Vector3:
	return _house.global_position + Vector3.UP * 0.6


## Places the machine on the ground at [param pos] facing [param yaw_rad].
func teleport(pos: Vector3, yaw_rad: float) -> void:
	global_position = pos
	_yaw = yaw_rad
	_follow_ground(1.0)


# --------------------------------------------------------------------------
# Update
# --------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	var drive := 0.0
	var turn := 0.0
	if controls_enabled:
		drive = Controls.axis("drive_back", "drive_forward")
		turn = Controls.axis("turn_right", "turn_left")
		var r := _resistance
		slew += Controls.axis("slew_right", "slew_left") * slew_speed_deg * delta
		boom = clampf(boom + Controls.axis("boom_down", "boom_up") * boom_speed_deg * delta * r,
				boom_min, boom_max)
		stick = clampf(stick + Controls.axis("stick_in", "stick_out") * stick_speed_deg * delta * r,
				stick_min, stick_max)
		bucket = clampf(bucket + Controls.axis("bucket_curl", "bucket_dump") * bucket_speed_deg * delta * r,
				bucket_min, bucket_max)
		blade_height = clampf(blade_height + Controls.axis("blade_down", "blade_up") * blade_speed * delta,
				-0.25, 0.4)
	_drive(drive, turn, delta)
	_apply_joints()
	_bucket_soil(delta)
	_blade_soil(drive, delta)
	_update_cylinders()


func _drive(drive: float, turn: float, delta: float) -> void:
	if drive == 0.0 and turn == 0.0:
		_follow_ground(clampf(delta * 10.0, 0.0, 1.0))
		return
	var old_pos := global_position
	var old_yaw := _yaw
	# Tracks turn on the spot or while moving; reversing flips the steering.
	_yaw += deg_to_rad(turn_speed_deg) * turn * delta * (1.0 if drive >= 0.0 else -1.0)
	var fwd := Vector3(-sin(_yaw), 0.0, -cos(_yaw))
	var step := fwd * drive * drive_speed * delta
	var p := global_position + step
	var e := _terrain.get_half_extent() - track_length
	p.x = clampf(p.x, -e, e)
	p.z = clampf(p.z, -e, e)
	global_position = p
	# Refuse to climb anything steeper than the machine can manage.
	var before := _pitch
	_follow_ground(clampf(delta * 10.0, 0.0, 1.0))
	var climbing := absf(_pitch) > deg_to_rad(max_climb_deg) and absf(_pitch) > absf(before)
	if climbing:
		global_position = old_pos
		_yaw = old_yaw
		_follow_ground(1.0)
	_track_phase += drive * drive_speed * delta / 0.12
	for w in _track_wheels:
		w.rotation.x = -_track_phase


## Sits the undercarriage on the terrain: height from the track contact
## points, pitch and roll from the difference between them.
func _follow_ground(blend: float) -> void:
	var basis_yaw := Basis(Vector3.UP, _yaw)
	# Corner heights: [left-front, right-front, left-back, right-back]
	var h: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var corner := 0
	for end: float in [1.0, -1.0]:
		for side: float in [-1.0, 1.0]:
			var best := -INF
			for k in 3:
				var along: float = end * track_length * 0.5 * (1.0 - k * 0.33)
				var off := basis_yaw * Vector3(side * track_gauge * 0.5, 0.0, -along)
				best = maxf(best, _terrain.get_height_at(global_position + off))
			h[corner] = best
			corner += 1
	var front: float = (h[0] + h[1]) * 0.5
	var back: float = (h[2] + h[3]) * 0.5
	var left: float = (h[0] + h[2]) * 0.5
	var right: float = (h[1] + h[3]) * 0.5
	var target_y := maxf((front + back) * 0.5, (left + right) * 0.5)
	var target_pitch := atan2(front - back, track_length)
	var target_roll := atan2(right - left, track_gauge)
	_ground_y = lerpf(_ground_y, target_y, blend) if _initialised else target_y
	_pitch = lerp_angle(_pitch, target_pitch, blend) if _initialised else target_pitch
	_roll = lerp_angle(_roll, target_roll, blend) if _initialised else target_roll
	global_position.y = _ground_y
	global_basis = Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, _pitch) * Basis(Vector3.BACK, _roll)


func _apply_joints() -> void:
	_house.rotation.y = deg_to_rad(slew)
	_boom.rotation.x = deg_to_rad(boom)
	_stick.rotation.x = deg_to_rad(stick)
	_bucket.rotation.x = deg_to_rad(bucket)
	_blade.position.y = blade_height
	var f := clampf(fill / bucket_capacity, 0.0, 1.2)
	_load_mesh.visible = f > 0.02
	if _load_mesh.visible:
		(_load_mesh.material_override as StandardMaterial3D).albedo_color = Soil.mix_color(load_mix)
	_load_mesh.scale = Vector3(1.0, maxf(f, 0.05), 1.0)


## Cutting, filling, pushing and spilling for the bucket.
func _bucket_soil(delta: float) -> void:
	var edge := get_edge_position()
	var vel := (edge - _prev_edge) / maxf(delta, 1e-4)
	_prev_edge = edge
	var mouth := get_mouth_direction()
	var solid_cut := 0.0
	var ground := _terrain.get_height_at(edge)
	if edge.y < ground and vel.length() > 0.02:
		var scooping := vel.normalized().dot(mouth) > -0.2
		var room := maxf(bucket_capacity - fill, 0.0) if scooping else 0.0
		var cut_mix: Array[float] = Soil.empty()
		var cut := _terrain.carve(edge, bucket_width * 0.5, edge.y, INF, cut_mix)
		solid_cut = cut.y
		if cut.x > 0.0:
			var into_bucket := minf(cut.x, room)
			var share := into_bucket / cut.x
			for m in Soil.COUNT:
				load_mix[m] += cut_mix[m] * share
			fill = Soil.total(load_mix)
			if share < 1.0:
				# Bucket is full (or moving backwards): soil heaps up ahead of it.
				var ahead := edge + Vector3(vel.x, 0.0, vel.z).normalized() * bucket_width * 0.7
				_terrain.deposit(ahead, bucket_width * 0.6, cut.x - into_bucket, cut_mix)
	# Hard ground slows the hydraulics, like a real machine bogging down.
	var rate := solid_cut / maxf(delta, 1e-4)
	var target_r := clampf(1.0 - rate / breakout_rate * 0.6, 0.3, 1.0)
	_resistance = lerpf(_resistance, target_r, 0.3)
	# Spill: how much the bucket can hold depends on how far the mouth is
	# tipped. Full capacity with the mouth facing up, nothing once it faces
	# well past downward; anything above that pours out over the lip.
	var up := mouth.dot(Vector3.UP)
	var holds := bucket_capacity * clampf((up + 0.6) / 0.9, 0.0, 1.0)
	if fill > holds:
		var amount := minf(fill - holds, maxf((fill - holds) * 6.0, 0.03) * delta)
		var poured := _take_load(amount)
		var lip := _bucket.global_transform * Vector3(0.0, -0.08, -bucket_length * 0.85)
		if _particles:
			_particles.spawn(lip, vel * 0.5, poured, bucket_width * 0.35)
		else:
			_terrain.deposit(lip, bucket_width * 0.5, amount, poured)
	load_changed.emit(fill, bucket_capacity)


## Removes [param amount] m^3 from the bucket, in proportion to its mix, and
## returns the per-material volumes taken.
func _take_load(amount: float) -> Array[float]:
	var out: Array[float] = Soil.empty()
	if fill <= 0.0:
		return out
	var f := minf(amount / fill, 1.0)
	for m in Soil.COUNT:
		out[m] = load_mix[m] * f
		load_mix[m] -= out[m]
	fill = Soil.total(load_mix)
	if fill < 1e-7:
		fill = 0.0
		load_mix = Soil.empty()
	return out


func empty_bucket() -> void:
	fill = 0.0
	load_mix = Soil.empty()


## Dozer blade: anything above the blade's cutting edge is pushed ahead of it.
func _blade_soil(drive: float, _delta: float) -> void:
	var n := 4
	var cut_total := 0.0
	var cut_mix: Array[float] = Soil.empty()
	for k in n:
		var x := (float(k) / (n - 1) - 0.5) * (blade_width - 0.25)
		var p := _blade.global_transform * Vector3(x, 0.0, -0.05)
		if _terrain.get_height_at(p) > p.y + 0.01:
			cut_total += _terrain.carve(p, 0.22, p.y, INF, cut_mix).x
	if cut_total <= 0.0:
		return
	# Spoil rolls off the front of a forward-moving blade, or the back when
	# reversing over a heap.
	var dir := -1.0 if drive >= 0.0 else 1.0
	var ahead := _blade.global_transform * Vector3(0.0, 0.0, 0.35 * dir)
	_terrain.deposit(ahead, blade_width * 0.45, cut_total, cut_mix)


# --------------------------------------------------------------------------
# Visual rig
# --------------------------------------------------------------------------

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


func _build_rig() -> void:
	var yellow := _mat(paint)
	var dark := _mat(trim, 0.3, 0.7)
	var steel := _mat(Color(0.55, 0.56, 0.58), 0.8, 0.35)
	var chrome := _mat(Color(0.85, 0.86, 0.88), 0.95, 0.15)
	var rubber := _mat(Color(0.07, 0.07, 0.07), 0.0, 0.9)
	var glass := _mat(Color(0.25, 0.4, 0.5, 0.35), 0.0, 0.05)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

	# --- Undercarriage -----------------------------------------------------
	_undercarriage = Node3D.new()
	_undercarriage.name = "Undercarriage"
	add_child(_undercarriage)
	for side in [-1.0, 1.0]:
		var x: float = side * track_gauge * 0.5
		var r := track_height * 0.5
		# Rubber track: straight runs top and bottom with rounded ends.
		_box(_undercarriage, Vector3(track_width, 0.05, track_length - 2.0 * r),
				Vector3(x, 0.025, 0.0), rubber)
		_box(_undercarriage, Vector3(track_width, 0.05, track_length - 2.0 * r),
				Vector3(x, track_height - 0.025, 0.0), rubber)
		for end in [-1.0, 1.0]:
			_cyl(_undercarriage, r, track_width, Vector3(x, r, end * (track_length * 0.5 - r)), rubber)
			var hub := _cyl(_undercarriage, r * 0.6, track_width + 0.02,
					Vector3(x, r, end * (track_length * 0.5 - r)), steel)
			_track_wheels.append(hub)
		_box(_undercarriage, Vector3(track_width * 0.6, track_height * 0.55, track_length - 2.0 * r),
				Vector3(x, r, 0.0), dark)
		for k in 3:
			var z := (k - 1) * (track_length - 2.0 * r) / 3.0
			var roller := _cyl(_undercarriage, 0.06, track_width * 0.7, Vector3(x, 0.09, z), steel)
			_track_wheels.append(roller)
	_box(_undercarriage, Vector3(track_gauge - track_width, 0.22, track_length * 0.55),
			Vector3(0.0, track_height * 0.55, 0.0), dark)
	_cyl(_undercarriage, 0.38, 0.12, Vector3(0.0, track_height + 0.03, 0.0), dark, false)

	# Dozer blade at the front.
	_blade = Node3D.new()
	_blade.name = "Blade"
	_blade.position = Vector3(0.0, blade_height, -track_length * 0.5 - 0.22)
	_undercarriage.add_child(_blade)
	var blade_plate := _box(_blade, Vector3(blade_width, 0.32, 0.05), Vector3(0.0, 0.16, 0.0), yellow)
	blade_plate.rotation.x = deg_to_rad(-12.0)
	_box(_blade, Vector3(blade_width, 0.03, 0.06), Vector3(0.0, 0.015, -0.02), steel)
	for side in [-1.0, 1.0]:
		var arm := _box(_blade, Vector3(0.06, 0.06, 0.4), Vector3(side * blade_width * 0.32, 0.15, 0.22), yellow)
		arm.rotation.x = deg_to_rad(12.0)

	# --- House (slews) -----------------------------------------------------
	_house = Node3D.new()
	_house.name = "House"
	_house.position = Vector3(0.0, track_height + 0.09, 0.0)
	add_child(_house)
	var base_h := house_height * 0.55
	_box(_house, Vector3(house_width, base_h, house_length), Vector3(0.0, base_h * 0.5, 0.05), yellow)
	# Counterweight
	var cw := _cyl(_house, house_width * 0.5, base_h * 1.05,
			Vector3(0.0, base_h * 0.5, house_length * 0.5 - 0.05), dark, false)
	cw.scale = Vector3(1.0, 1.0, 0.55)
	# Engine hood
	_box(_house, Vector3(house_width * 0.48, 0.25, house_length * 0.55),
			Vector3(house_width * 0.22, base_h + 0.125, 0.25), yellow)
	# Cab / canopy on the left like most mini diggers.
	var cab_w := house_width * 0.48
	var cab_x := -house_width * 0.24
	var cab_z := -0.02
	var cab_h := 1.05
	_box(_house, Vector3(cab_w, 0.05, 0.8), Vector3(cab_x, base_h + cab_h, cab_z), yellow)
	for px in [-1.0, 1.0]:
		for pz in [-1.0, 1.0]:
			_box(_house, Vector3(0.04, cab_h, 0.04),
					Vector3(cab_x + px * (cab_w * 0.5 - 0.02), base_h + cab_h * 0.5, cab_z + pz * 0.38), dark)
	_box(_house, Vector3(cab_w - 0.04, cab_h - 0.05, 0.02), Vector3(cab_x, base_h + cab_h * 0.5, cab_z - 0.38), glass)
	_box(_house, Vector3(0.02, cab_h - 0.05, 0.72), Vector3(cab_x - cab_w * 0.5 + 0.02, base_h + cab_h * 0.5, cab_z), glass)
	_box(_house, Vector3(0.3, 0.12, 0.3), Vector3(cab_x, base_h + 0.25, cab_z + 0.12), dark)  # seat
	_cab_eye = Node3D.new()
	_cab_eye.name = "CabEye"
	_cab_eye.position = Vector3(cab_x, base_h + 0.85, cab_z + 0.05)
	_house.add_child(_cab_eye)

	# --- Boom / stick / bucket ---------------------------------------------
	var boom_pivot_pos := Vector3(house_width * 0.08, base_h + 0.12, -house_length * 0.5 - 0.12)
	_box(_house, Vector3(0.22, 0.32, 0.3), boom_pivot_pos + Vector3(0.0, -0.08, 0.1), dark)  # swing post
	_boom = Node3D.new()
	_boom.name = "Boom"
	_boom.position = boom_pivot_pos
	_house.add_child(_boom)
	# Two-piece boom with a bend, like a real backhoe boom.
	var bend := 0.55
	var seg1 := Node3D.new()
	seg1.rotation.x = deg_to_rad(18.0)
	_boom.add_child(seg1)
	var seg1_len := boom_length * bend / cos(deg_to_rad(18.0))
	_box(seg1, Vector3(0.14, 0.16, seg1_len), Vector3(0.0, 0.0, -seg1_len * 0.5), yellow)
	_cyl(_boom, 0.07, 0.2, Vector3.ZERO, steel)
	_stick = Node3D.new()
	_stick.name = "Stick"
	_stick.position = Vector3(0.0, 0.0, -boom_length)
	_boom.add_child(_stick)
	# Fill the second boom segment so it ends exactly at the stick pivot.
	var tip := Vector3(0.0, 0.0, -boom_length)
	var s2_start := seg1.transform * Vector3(0.0, 0.0, -seg1_len)
	var s2_vec := tip - s2_start
	var s2 := _box(_boom, Vector3(0.13, 0.15, s2_vec.length()), s2_start + s2_vec * 0.5, yellow)
	s2.basis = Basis.looking_at(s2_vec, Vector3.UP)
	_cyl(_stick, 0.065, 0.2, Vector3.ZERO, steel)
	_box(_stick, Vector3(0.11, 0.13, stick_length + 0.2), Vector3(0.0, 0.0, -stick_length * 0.5 + 0.1), yellow)
	_bucket = Node3D.new()
	_bucket.name = "Bucket"
	_bucket.position = Vector3(0.0, 0.0, -stick_length)
	_stick.add_child(_bucket)
	_cyl(_bucket, 0.05, 0.16, Vector3.ZERO, steel)
	_build_bucket_mesh(_bucket, dark, steel)

	# Hydraulic rams: barrel + chrome rod drawn between two anchor points.
	_add_ram(_house, Vector3(house_width * 0.08, base_h - 0.05, -house_length * 0.5 + 0.02),
			_boom, Vector3(0.0, -0.12, -boom_length * 0.42), yellow, chrome)
	_add_ram(_boom, Vector3(0.0, 0.18, -boom_length * 0.45),
			_stick, Vector3(0.0, 0.0, 0.22), yellow, chrome)
	_add_ram(_stick, Vector3(0.0, 0.12, -0.05),
			_bucket, Vector3(0.0, 0.12, 0.05), yellow, chrome)


func _build_bucket_mesh(parent: Node3D, mat: Material, edge_mat: Material) -> void:
	# Profile in the bucket's YZ plane: a curved back running from the pivot
	# to the cutting edge, bulging to +Y. The mouth faces -Y.
	var segs := 10
	var profile := PackedVector2Array()  # (z, y)
	for k in segs + 1:
		var t := float(k) / segs
		var z := -bucket_length * t
		var y := sin(t * PI) * bucket_length * 0.55 + t * 0.02
		profile.append(Vector2(z, y))
	var hw := bucket_width * 0.5
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Curved back shell
	for k in segs:
		var a := profile[k]
		var b := profile[k + 1]
		var v0 := Vector3(-hw, a.y, a.x)
		var v1 := Vector3(hw, a.y, a.x)
		var v2 := Vector3(-hw, b.y, b.x)
		var v3 := Vector3(hw, b.y, b.x)
		st.add_vertex(v0); st.add_vertex(v1); st.add_vertex(v2)
		st.add_vertex(v1); st.add_vertex(v3); st.add_vertex(v2)
	# Side plates (fan from the chord midpoint)
	for side in [-hw, hw]:
		var c := Vector3(side, profile[segs / 2].y * 0.15, -bucket_length * 0.5)
		for k in segs:
			var a := profile[k]
			var b := profile[k + 1]
			st.add_vertex(c)
			st.add_vertex(Vector3(side, a.y, a.x))
			st.add_vertex(Vector3(side, b.y, b.x))
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	parent.add_child(mi)
	# Cutting edge and teeth
	_box(parent, Vector3(bucket_width, 0.025, 0.05), Vector3(0.0, 0.0, -bucket_length), edge_mat)
	for k in 4:
		var x := (k - 1.5) * bucket_width / 4.0
		_box(parent, Vector3(0.035, 0.03, 0.08), Vector3(x, -0.005, -bucket_length - 0.04), edge_mat)
	# Load of soil inside the bucket, scaled by fill.
	_load_mesh = MeshInstance3D.new()
	var lm := SphereMesh.new()
	lm.radius = bucket_length * 0.42
	lm.height = bucket_length * 0.5
	_load_mesh.mesh = lm
	var soil := _mat(Color(0.5, 0.37, 0.24), 0.0, 1.0)
	_load_mesh.material_override = soil
	var holder := Node3D.new()
	holder.position = Vector3(0.0, bucket_length * 0.28, -bucket_length * 0.5)
	parent.add_child(holder)
	holder.add_child(_load_mesh)
	_load_mesh.position = Vector3(0.0, -bucket_length * 0.12, 0.0)
	_load_mesh.scale = Vector3(1.0, 0.05, 1.0)
	lm.radius = bucket_width * 0.45


func _add_ram(a: Node3D, a_off: Vector3, b: Node3D, b_off: Vector3, barrel_mat: Material, rod_mat: Material) -> void:
	var barrel := MeshInstance3D.new()
	var bm := CylinderMesh.new()
	bm.top_radius = 0.045
	bm.bottom_radius = 0.045
	bm.height = 1.0
	bm.radial_segments = 12
	barrel.mesh = bm
	barrel.material_override = barrel_mat
	barrel.top_level = true
	add_child(barrel)
	var rod := MeshInstance3D.new()
	var rm := CylinderMesh.new()
	rm.top_radius = 0.025
	rm.bottom_radius = 0.025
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
