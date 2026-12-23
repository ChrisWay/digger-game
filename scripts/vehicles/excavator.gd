class_name Excavator
extends Machine
## A tracked excavator: undercarriage with optional dozer blade, slewing house
## with cab, and a boom / stick / bucket arm. Built from primitives at runtime
## so every dimension is an exported number. [member preset] picks a
## ~2.5 t mini digger or a ~20 t excavator.
##
## Soil interaction is volume-exact (see [BucketSoil]); a lowered dozer blade
## cuts and pushes soil while driving.

enum Preset { CUSTOM, MINI, LARGE }

## Applied in _ready() over the exported dimensions (CUSTOM keeps them).
@export var preset: Preset = Preset.MINI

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
@export var blade_width := 1.3     ## 0 = no blade
@export var cab_height := 1.05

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
## Native soil the edge can break per second before the arm slows down.
@export var breakout_rate := 0.08
## Seconds for the boom, stick and bucket to reach full speed (GUESS).
@export var arm_ramp := 0.15
## Seconds for the swing to reach full speed with the arm half out and empty.
## Longer with the arm stretched out and the bucket full (GUESS).
@export var slew_ramp := 0.35
## Seconds for the tracks to reach full speed (GUESS).
@export var track_ramp := 0.4

@export_group("Joint limits (deg)")
@export var boom_min := -38.0
@export var boom_max := 62.0
@export var stick_min := -160.0
@export var stick_max := -30.0
@export var bucket_min := -165.0
@export var bucket_max := 35.0

# Joint state
var slew := 0.0
var boom := 25.0
var stick := -95.0
var bucket := -60.0
var blade_height := 0.15  ## blade bottom relative to the tracks' ground line
var bucket_soil := BucketSoil.new()
var fill: float:
	get:
		return bucket_soil.fill

var _j_slew := ArmJoint.new()
var _j_boom := ArmJoint.new()
var _j_stick := ArmJoint.new()
var _j_bucket := ArmJoint.new()
var _travel := 0.0  ## track speed, -1..1 of full
var _spin := 0.0    ## turning speed, -1..1 of full (positive = left)

# Node rig
var _undercarriage: Node3D
var _house: Node3D
var _boom: Node3D
var _stick: Node3D
var _bucket: Node3D
var _blade: Node3D
var _load_mesh: MeshInstance3D
var _load_shown := -1.0
var _track_wheels: Array[Node3D] = []
var _track_phase := 0.0


func _ready() -> void:
	super()
	_apply_preset()
	_j_slew.ramp = slew_ramp
	for j: ArmJoint in [_j_boom, _j_stick, _j_bucket]:
		j.ramp = arm_ramp
	_foot_half_length = track_length * 0.5
	_foot_half_width = track_gauge * 0.5
	bucket_soil.capacity = bucket_capacity
	bucket_soil.width = bucket_width
	bucket_soil.edge_local = Vector3(0.0, 0.0, -bucket_length)
	bucket_soil.mouth_local = Vector3.DOWN
	bucket_soil.lip_local = Vector3(0.0, -0.08, -bucket_length * 0.85)
	bucket_soil.breakout_rate = breakout_rate
	bucket_soil.set_shell(_bucket_profile(), bucket_soil.edge_local)
	_build_rig()
	Machine.merge_static_meshes(self)
	_apply_joints()
	_follow_ground(1.0)
	_initialised = true


func _apply_preset() -> void:
	match preset:
		Preset.LARGE:
			display_name = "20 t excavator"
			operating_mass = 20000.0
			track_length = 4.4
			track_width = 0.6
			track_gauge = 2.4
			track_height = 0.95
			house_width = 2.8
			house_length = 3.0
			house_height = 1.2
			boom_length = 5.6
			stick_length = 2.9
			bucket_length = 1.25
			bucket_width = 1.25
			blade_width = 0.0
			cab_height = 1.65
			bucket_capacity = 1.0
			drive_speed = 1.4
			turn_speed_deg = 25.0
			slew_speed_deg = 40.0
			boom_speed_deg = 22.0
			stick_speed_deg = 28.0
			bucket_speed_deg = 45.0
			breakout_rate = 1.2
			max_climb_deg = 30.0
			max_wade = 1.2
			arm_ramp = 0.28
			slew_ramp = 0.6
			track_ramp = 0.9
			rock_hz = 1.5
			boom = 30.0
			stick = -100.0
		Preset.MINI:
			display_name = "Mini digger"
			max_wade = 0.5


# --------------------------------------------------------------------------
# Public helpers
# --------------------------------------------------------------------------

## Centre of the bucket's cutting edge, world space.
func get_edge_position() -> Vector3:
	return _bucket.global_transform * bucket_soil.edge_local


## Direction the bucket mouth faces, world space.
func get_mouth_direction() -> Vector3:
	return (_bucket.global_basis * Vector3.DOWN).normalized()


func get_focus_point() -> Vector3:
	return _house.global_position + Vector3.UP * house_height


func primary_bucket() -> BucketSoil:
	return bucket_soil


func primary_bucket_node() -> Node3D:
	return _bucket


func _contacts() -> Array:
	var out := []
	for side in [-1.0, 1.0]:
		for k in 4:
			var z := (k / 3.0 - 0.5) * (track_length - track_height)
			out.append([Vector3(side * track_gauge * 0.5, 0.0, z), track_width * 0.55, 4])
	return out


## Shares of the operating mass (GUESSES): undercarriage, house (with the
## counterweight pulling its centre of mass to the rear), boom, stick, bucket.
func _mass_points() -> Array:
	var m := operating_mass
	var u := track_length / 1.6
	var load := bucket_soil.mass_t() * 1000.0
	var bucket_c := _bucket.global_transform * (bucket_soil.edge_local * 0.5)
	var out := [
		[Vector3(0.0, track_height * 0.5, 0.0), m * (0.40 if _blade else 0.42)],
		[to_local(_house.global_transform * Vector3(0.0, house_height * 0.4, house_length * 0.2)), m * 0.44],
		[to_local((_boom.global_position + _stick.global_position) * 0.5), m * 0.065],
		[to_local((_stick.global_position + _bucket.global_position) * 0.5), m * 0.035],
		[to_local(bucket_c), m * 0.02 + load],
	]
	if _blade:
		out.append([to_local(_blade.global_position), m * 0.02])
	return out


func _support_polygon() -> PackedVector2Array:
	var l := track_length * 0.5
	var w := track_gauge * 0.5 + track_width * 0.5
	return PackedVector2Array([Vector2(-w, -l), Vector2(w, -l), Vector2(w, l), Vector2(-w, l)])


func _pose_names() -> Array[StringName]:
	return [&"slew", &"boom", &"stick", &"bucket", &"blade_height"]


func control_layout() -> Array[Dictionary]:
	var out: Array[Dictionary] = [travel_layout("Tracks")]
	out.append_array(arm_layout())
	if blade_width > 0.0:
		out.append({"title": "Blade", "up": ["blade_up", "raise"], "down": ["blade_down", "lower"]})
	return out


func help_text() -> String:
	var t := """Drive       W / S   forward / back      A / D  turn
Slew        ← / →                       Stick  ↑ out / ↓ in
Boom        I up / K down               Bucket J curl (dig) / L dump"""
	if blade_width > 0.0:
		t += "\nBlade       T up / G down"
	t += "\nGamepad: left stick slew + stick, right stick boom + bucket (ISO),\n         LT / RT left / right track forward, LB / RB track back"
	return t + (", D-pad blade" if blade_width > 0.0 else "")


# --------------------------------------------------------------------------
# Update
# --------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_begin_frame(bucket_soil, _bucket)
	var drive := 0.0
	var turn := 0.0
	var i_slew := 0.0
	var i_boom := 0.0
	var i_stick := 0.0
	var i_bucket := 0.0
	var i_blade := 0.0
	if can_operate():
		drive = Controls.axis("drive_back", "drive_forward")
		turn = Controls.axis("turn_right", "turn_left")
		# Gamepad: one trigger per track (bumper reverses it).
		var lt := Input.get_action_strength("track_left_forward") - Input.get_action_strength("track_left_back")
		var rt := Input.get_action_strength("track_right_forward") - Input.get_action_strength("track_right_back")
		if lt != 0.0 or rt != 0.0:
			drive = (lt + rt) * 0.5
			# Faster right track turns left. _drive flips steering when
			# reversing (keyboard feel); tracks shouldn't, so undo that.
			turn = (rt - lt) * 0.5 * (1.0 if drive >= 0.0 else -1.0)
		i_slew = Controls.axis("slew_right", "slew_left")
		i_boom = Controls.axis("boom_down", "boom_up")
		i_stick = Controls.axis("stick_in", "stick_out")
		i_bucket = Controls.axis("bucket_curl", "bucket_dump")
		i_blade = Controls.axis("blade_down", "blade_up")
	var stops := 0
	var was: Array[float] = [slew, boom, stick, bucket]
	if tipped_over:
		_stop_joints()
	else:
		# A buried bucket slows or stalls whichever motions have to force it
		# through the ground, or moves the machine (see _move_joint).
		slew = _move_joint(_j_slew, slew, i_slew, slew_speed_deg, -INF, INF,
				_house.global_position, _house.global_basis.y, delta, _slew_inertia())
		boom = _move_joint(_j_boom, boom, i_boom, boom_speed_deg, boom_min, boom_max,
				_boom.global_position, _boom.global_basis.x, delta)
		stick = _move_joint(_j_stick, stick, i_stick, stick_speed_deg, stick_min, stick_max,
				_stick.global_position, _stick.global_basis.x, delta)
		bucket = _move_joint(_j_bucket, bucket, i_bucket, bucket_speed_deg, bucket_min, bucket_max,
				_bucket.global_position, _bucket.global_basis.x, delta)
		for pair in [[boom, i_boom, boom_min, boom_max], [stick, i_stick, stick_min, stick_max],
				[bucket, i_bucket, bucket_min, bucket_max]]:
			if (pair[1] > 0.1 and pair[0] >= pair[3]) or (pair[1] < -0.1 and pair[0] <= pair[2]):
				stops += 1
	_settle_joints([&"slew", &"boom", &"stick", &"bucket"], was, [_j_slew, _j_boom, _j_stick, _j_bucket])
	# The tracks take a moment to get twenty tonnes going, and to stop it.
	# Turning flips when reversing (keyboard feel).
	turn *= 1.0 if drive >= 0.0 else -1.0
	_travel = move_toward(_travel, drive, delta / track_ramp)
	_spin = move_toward(_spin, turn, delta / track_ramp)
	var fwd := -global_basis.z
	var f_drive := 1.0
	var f_turn := 1.0
	var f_blade := 1.0
	if absf(_travel) > 0.01:
		f_drive = bucket_soil.freedom(_bucket, _terrain, fwd * signf(_travel))
	if absf(_spin) > 0.01:
		f_turn = _joint_freedom(bucket_soil, _bucket, global_position, Vector3.UP, _spin)
	# The dozer blade resists the same way when it is below the ground.
	if _blade:
		if absf(_travel) > 0.01:
			f_drive = minf(f_drive, _blade_freedom(fwd * signf(_travel), 0.0))
		if absf(_spin) > 0.01:
			f_turn = minf(f_turn, _blade_freedom(Vector3.ZERO, signf(_spin)))
		if i_blade < -0.01:
			f_blade = _blade_freedom(Vector3.DOWN, 0.0)
	bucket_soil.resistance = minf(bucket_soil.resistance, minf(minf(f_drive, f_turn), f_blade))
	blade_height = clampf(blade_height + i_blade * f_blade * blade_speed * delta, -0.25, 0.4)
	_set_hydraulics([i_slew, i_boom, i_stick, i_bucket, i_blade], stops,
			absf(drive) * f_drive + absf(turn) * f_turn * 0.5, bucket_soil.resistance)
	_to_ground(clampf(delta * 10.0, 0.0, 1.0))
	_drive(_travel * f_drive, _spin * f_turn, delta)
	_after_drive()
	_apply_joints()
	_update_stability(delta)
	bucket_soil.update(_bucket, _terrain, _particles, delta)
	if _blade:
		_blade_soil(_travel)
	_end_frame(delta)
	_update_cylinders()


func _stop_joints() -> void:
	for j: ArmJoint in [_j_slew, _j_boom, _j_stick, _j_bucket]:
		j.stop()


func _reset_motion() -> void:
	super()
	_stop_joints()
	_travel = 0.0
	_spin = 0.0


func _working_ground() -> bool:
	return super() or (_blade != null and blade_height < 0.1)


## How long the swing takes to get going or stop, relative to
## [member slew_ramp]: a long arm and a full bucket have more momentum.
func _slew_inertia() -> float:
	var out := _bucket.global_position - _house.global_position
	var reach := Vector2(out.x, out.z).length() / (boom_length + stick_length)
	return 0.6 + reach * reach * (0.6 + 0.6 * bucket_soil.fill / bucket_capacity)


## [param travel] and [param spin] are -1..1 of full speed.
func _drive(travel: float, spin: float, delta: float) -> void:
	var blend := clampf(delta * 10.0, 0.0, 1.0)
	if travel == 0.0 and spin == 0.0:
		_follow_ground(blend)
		return
	var yaw := _yaw + deg_to_rad(turn_speed_deg) * spin * delta
	var fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var ahead := global_position + fwd * travel * drive_speed * delta
	if not _try_move(ahead, yaw, blend):
		# Up against something: it may still turn on the spot or go straight.
		if bumped and travel != 0.0 and spin != 0.0:
			if _try_move(global_position, yaw, blend):
				_travel = 0.0
			elif _try_move(ahead, _yaw, blend):
				_spin = 0.0
			else:
				_travel = 0.0
				_spin = 0.0
		else:
			_travel = 0.0
			_spin = 0.0
	_track_phase += travel * drive_speed * delta / (track_height * 0.33)
	for w in _track_wheels:
		w.rotation.x = -_track_phase


func _pose_arm() -> void:
	_house.rotation.y = deg_to_rad(slew)
	_boom.rotation.x = deg_to_rad(boom)
	_stick.rotation.x = deg_to_rad(stick)
	_bucket.rotation.x = deg_to_rad(bucket)


func _apply_joints() -> void:
	_pose_arm()
	if _blade:
		_blade.position.y = blade_height
	var f := clampf(bucket_soil.fill / bucket_capacity, 0.0, 1.2)
	_load_mesh.visible = f > 0.02
	if _load_mesh.visible and absf(f - _load_shown) > 0.01:
		_load_shown = f
		_load_mesh.mesh = _load_shape(f)
	if _load_mesh.visible:
		(_load_mesh.material_override as StandardMaterial3D).albedo_color = Soil.mix_color(bucket_soil.load_mix)


## How freely the dozer blade can move (0..1) when the machine drives along
## [param dir] (world), or turns on the spot ([param turn_sign] +1 left /
## -1 right, with [param dir] zero). Like [method BucketSoil.freedom]: the
## deeper the edge is below the ground just ahead of it and the stronger that
## ground (native clay, rolled fill, a heap of loose spoil...), the harder it
## pushes back. A blade face-on to its motion takes the full load; sliding
## along its length it takes less; pressed straight down it cuts edge first.
## Raising it is always free. GUESSES, tune by feel.
func _blade_freedom(dir: Vector3, turn_sign: float) -> float:
	var face := -_blade.global_basis.z.normalized()
	var worst := 0.0
	for k in 5:
		var x := (float(k) / 4.0 - 0.5) * blade_width
		var p := _blade.global_transform * Vector3(x, 0.0, -0.05)
		var v := dir
		if turn_sign != 0.0:
			var r := p - global_position
			v = Vector3.UP.cross(Vector3(r.x, 0.0, r.z)) * turn_sign
		if v.length_squared() < 1e-8:
			continue
		v = v.normalized()
		var ahead := p + Vector3(v.x, 0.0, v.z).normalized() * 0.12 if absf(v.y) < 0.9 else p
		var depth := _terrain.get_height_at(ahead) - p.y
		if depth < 0.01:
			continue
		var strength: float = _terrain.dig_strength_at(Vector3(ahead.x, p.y + 0.01, ahead.z))
		var facing := 0.5 if v.y < -0.9 else absf(v.dot(face)) + 0.4 * (1.0 - absf(v.dot(face)))
		worst = maxf(worst, strength * facing * depth / 0.06)
	return 1.0 / (1.0 + 1.5 * worst * worst)


## Dozer blade: anything above the blade's cutting edge is pushed ahead of it.
func _blade_soil(drive: float) -> void:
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

func _build_rig() -> void:
	var yellow := _mat(paint)
	var dark := _mat(trim, 0.3, 0.7)
	var steel := _mat(Color(0.55, 0.56, 0.58), 0.8, 0.35)
	var chrome := _mat(Color(0.85, 0.86, 0.88), 0.95, 0.15)
	var rubber := _mat(Color(0.07, 0.07, 0.07), 0.0, 0.9)
	var glass := _mat(Color(0.25, 0.4, 0.5, 0.35), 0.0, 0.05)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# Scale for fixed-size details so the same rig works for any machine size.
	var u := track_length / 1.6

	# --- Undercarriage -----------------------------------------------------
	_undercarriage = Node3D.new()
	_undercarriage.name = "Undercarriage"
	add_child(_undercarriage)
	for side in [-1.0, 1.0]:
		var x: float = side * track_gauge * 0.5
		var r := track_height * 0.5
		# Rubber track: straight runs top and bottom with rounded ends.
		_box(_undercarriage, Vector3(track_width, 0.05 * u, track_length - 2.0 * r),
				Vector3(x, 0.025 * u, 0.0), rubber)
		_box(_undercarriage, Vector3(track_width, 0.05 * u, track_length - 2.0 * r),
				Vector3(x, track_height - 0.025 * u, 0.0), rubber)
		for end in [-1.0, 1.0]:
			_cyl(_undercarriage, r, track_width, Vector3(x, r, end * (track_length * 0.5 - r)), rubber)
			var hub := _cyl(_undercarriage, r * 0.6, track_width + 0.02,
					Vector3(x, r, end * (track_length * 0.5 - r)), steel)
			hub.set_meta("keep", true)
			_track_wheels.append(hub)
		_box(_undercarriage, Vector3(track_width * 0.6, track_height * 0.55, track_length - 2.0 * r),
				Vector3(x, r, 0.0), dark)
		for k in 3:
			var z := (k - 1) * (track_length - 2.0 * r) / 3.0
			var roller := _cyl(_undercarriage, 0.06 * u, track_width * 0.7, Vector3(x, 0.09 * u, z), steel)
			roller.set_meta("keep", true)
			_track_wheels.append(roller)
	_box(_undercarriage, Vector3(track_gauge - track_width, 0.22 * u, track_length * 0.55),
			Vector3(0.0, track_height * 0.55, 0.0), dark)
	_cyl(_undercarriage, 0.38 * u, 0.12 * u, Vector3(0.0, track_height + 0.03 * u, 0.0), dark, false)
	_solid(_undercarriage, Vector3(track_gauge + track_width, track_height, track_length),
			Vector3(0.0, track_height * 0.5, 0.0))
	solid_reach = boom_length + stick_length + bucket_length + house_length

	_house = Node3D.new()
	if blade_width > 0.0:
		_build_blade(yellow, steel)
	_build_house(u, yellow, dark, steel, chrome, glass)


func _build_blade(yellow: Material, steel: Material) -> void:
	# Dozer blade at the front.
	_blade = Node3D.new()
	_blade.name = "Blade"
	_blade.position = Vector3(0.0, blade_height, -track_length * 0.5 - 0.22)
	_solid(_blade, Vector3(blade_width, 0.32, 0.1), Vector3(0.0, 0.16, 0.0))
	_undercarriage.add_child(_blade)
	var blade_plate := _box(_blade, Vector3(blade_width, 0.32, 0.05), Vector3(0.0, 0.16, 0.0), yellow)
	blade_plate.rotation.x = deg_to_rad(-12.0)
	_box(_blade, Vector3(blade_width, 0.03, 0.06), Vector3(0.0, 0.015, -0.02), steel)
	for side in [-1.0, 1.0]:
		var arm := _box(_blade, Vector3(0.06, 0.06, 0.4), Vector3(side * blade_width * 0.32, 0.15, 0.22), yellow)
		arm.rotation.x = deg_to_rad(12.0)


func _build_house(u: float, yellow: Material, dark: Material, steel: Material, chrome: Material,
		glass: Material) -> void:
	# --- House (slews) -----------------------------------------------------
	_house.name = "House"
	_house.position = Vector3(0.0, track_height + 0.09 * u, 0.0)
	add_child(_house)
	var base_h := house_height * 0.55
	_box(_house, Vector3(house_width, base_h, house_length), Vector3(0.0, base_h * 0.5, 0.05 * u), yellow)
	# Counterweight
	var cw := _cyl(_house, house_width * 0.5, base_h * 1.05,
			Vector3(0.0, base_h * 0.5, house_length * 0.5 - 0.05 * u), dark, false)
	cw.scale = Vector3(1.0, 1.0, 0.55)
	# Engine hood
	_box(_house, Vector3(house_width * 0.48, 0.25 * u, house_length * 0.55),
			Vector3(house_width * 0.22, base_h + 0.125 * u, 0.25 * u), yellow)
	# Cab / canopy on the left like most mini diggers.
	var cab_w := house_width * 0.48
	var cab_x := -house_width * 0.24
	var cab_z := -0.02 * u
	var cab_h := cab_height
	var cab_d := 0.8 * u
	_solid(_house, Vector3(house_width, base_h + 0.25 * u, house_length),
			Vector3(0.0, (base_h + 0.25 * u) * 0.5, 0.05 * u))
	_solid(_house, Vector3(cab_w, cab_h, cab_d), Vector3(cab_x, base_h + cab_h * 0.5, cab_z))
	_box(_house, Vector3(cab_w, 0.05 * u, cab_d), Vector3(cab_x, base_h + cab_h, cab_z), yellow)
	for px in [-1.0, 1.0]:
		for pz in [-1.0, 1.0]:
			_box(_house, Vector3(0.04 * u, cab_h, 0.04 * u),
					Vector3(cab_x + px * (cab_w * 0.5 - 0.02 * u), base_h + cab_h * 0.5, cab_z + pz * (cab_d * 0.5 - 0.02 * u)), dark)
	_box(_house, Vector3(cab_w - 0.04 * u, cab_h - 0.05 * u, 0.02), Vector3(cab_x, base_h + cab_h * 0.5, cab_z - cab_d * 0.5 + 0.02 * u), glass)
	_box(_house, Vector3(0.02, cab_h - 0.05 * u, cab_d - 0.08 * u), Vector3(cab_x - cab_w * 0.5 + 0.02 * u, base_h + cab_h * 0.5, cab_z), glass)
	_box(_house, Vector3(0.3, 0.12, 0.3) * u, Vector3(cab_x, base_h + 0.25 * u, cab_z + 0.12 * u), dark)  # seat
	_cab_eye = Node3D.new()
	_cab_eye.name = "CabEye"
	_cab_eye.position = Vector3(cab_x, base_h + cab_h * 0.8, cab_z + 0.05 * u)
	_house.add_child(_cab_eye)

	# --- Boom / stick / bucket ---------------------------------------------
	var boom_pivot_pos := Vector3(house_width * 0.08, base_h + 0.12 * u, -house_length * 0.5 - 0.12 * u)
	_box(_house, Vector3(0.22, 0.32, 0.3) * u, boom_pivot_pos + Vector3(0.0, -0.08, 0.1) * u, dark)  # swing post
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
	_box(seg1, Vector3(0.14 * u, 0.16 * u, seg1_len), Vector3(0.0, 0.0, -seg1_len * 0.5), yellow)
	_solid(seg1, Vector3(0.14 * u, 0.16 * u, seg1_len), Vector3(0.0, 0.0, -seg1_len * 0.5), true)
	_cyl(_boom, 0.07 * u, 0.2 * u, Vector3.ZERO, steel)
	_stick = Node3D.new()
	_stick.name = "Stick"
	_stick.position = Vector3(0.0, 0.0, -boom_length)
	_boom.add_child(_stick)
	# Fill the second boom segment so it ends exactly at the stick pivot.
	var tip := Vector3(0.0, 0.0, -boom_length)
	var s2_start := seg1.transform * Vector3(0.0, 0.0, -seg1_len)
	var s2_vec := tip - s2_start
	var s2 := _box(_boom, Vector3(0.13 * u, 0.15 * u, s2_vec.length()), s2_start + s2_vec * 0.5, yellow)
	s2.basis = Basis.looking_at(s2_vec, Vector3.UP)
	_solid(_boom, Vector3(0.13 * u, 0.15 * u, s2_vec.length()), s2.position, true, s2.basis)
	_solid(_stick, Vector3(0.11 * u, 0.13 * u, stick_length + 0.2 * u),
			Vector3(0.0, 0.0, -stick_length * 0.5 + 0.1 * u), true)
	_cyl(_stick, 0.065 * u, 0.2 * u, Vector3.ZERO, steel)
	_box(_stick, Vector3(0.11 * u, 0.13 * u, stick_length + 0.2 * u), Vector3(0.0, 0.0, -stick_length * 0.5 + 0.1 * u), yellow)
	_bucket = Node3D.new()
	_bucket.name = "Bucket"
	_bucket.position = Vector3(0.0, 0.0, -stick_length)
	_stick.add_child(_bucket)
	_cyl(_bucket, 0.05 * u, 0.16 * u, Vector3.ZERO, steel)
	_build_bucket_mesh(_bucket, dark, steel, u)
	_solid(_bucket, Vector3(bucket_width, bucket_length * 0.55, bucket_length),
			Vector3(0.0, bucket_length * 0.275, -bucket_length * 0.5), true)

	# Hydraulic rams: barrel + chrome rod drawn between two anchor points.
	# The boom ram's rod end pins to a lug under the first (raised) boom
	# segment, so it is anchored in that segment's frame.
	var boom_lug := Vector3(0.0, -0.13 * u, -seg1_len * 0.72)
	_box(seg1, Vector3(0.1, 0.1, 0.12) * u, boom_lug + Vector3(0.0, 0.04 * u, 0.0), yellow)
	_add_ram(_house, Vector3(house_width * 0.08, base_h - 0.05 * u, -house_length * 0.5 + 0.02 * u),
			seg1, boom_lug, yellow, chrome, u)
	_add_ram(_boom, Vector3(0.0, 0.18 * u, -boom_length * 0.45),
			_stick, Vector3(0.0, 0.0, 0.22 * u), yellow, chrome, u)
	_add_ram(_stick, Vector3(0.0, 0.12 * u, -0.05 * u),
			_bucket, Vector3(0.0, 0.12 * u, 0.05 * u), yellow, chrome, u)


## The soil in the bucket for a fill fraction [param f]: it lies against
## the curved back (the same profile as the shell, just inside it) and its
## surface rises towards the mouth as the bucket fills, heaping past the
## mouth when over full. It used to be a squashed sphere that poked out
## through the back of the shell.
func _load_shape(f: float) -> ArrayMesh:
	var segs := 10
	var hw := bucket_width * 0.5 * 0.94
	var fill := clampf(f, 0.0, 1.0)
	var heap := clampf(f - 1.0, 0.0, 0.3)
	var back: Array[Vector3] = []
	var top: Array[Vector3] = []
	for k in segs + 1:
		var t := float(k) / segs
		var z := -bucket_length * t
		var ys := (sin(t * PI) * bucket_length * 0.55 + t * 0.02 * track_length / 1.6) * 0.92
		var yf := ys * (1.0 - sqrt(fill)) - sin(t * PI) * bucket_length * heap
		back.append(Vector3(0.0, ys, z))
		top.append(Vector3(0.0, minf(yf, ys), z))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var l := Vector3(-hw, 0.0, 0.0)
	var r := Vector3(hw, 0.0, 0.0)
	for k in segs:
		# Soil surface facing the mouth.
		st.add_vertex(top[k] + l); st.add_vertex(top[k] + r); st.add_vertex(top[k + 1] + l)
		st.add_vertex(top[k] + r); st.add_vertex(top[k + 1] + r); st.add_vertex(top[k + 1] + l)
		# Side faces between the surface and the back.
		for side in [l, r]:
			st.add_vertex(top[k] + side); st.add_vertex(back[k] + side); st.add_vertex(top[k + 1] + side)
			st.add_vertex(back[k] + side); st.add_vertex(back[k + 1] + side); st.add_vertex(top[k + 1] + side)
	st.generate_normals()
	return st.commit()


## The bucket's cross-section (z, y): a curved back running from the pivot to
## the cutting edge, bulging to +Y. The mouth faces -Y.
func _bucket_profile() -> PackedVector2Array:
	var profile := PackedVector2Array()
	for k in 11:
		var t := k / 10.0
		profile.append(Vector2(-bucket_length * t,
				sin(t * PI) * bucket_length * 0.55 + t * 0.02 * track_length / 1.6))
	return profile


func _build_bucket_mesh(parent: Node3D, mat: Material, edge_mat: Material, u: float) -> void:
	var segs := 10
	var profile := _bucket_profile()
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
	_box(parent, Vector3(bucket_width, 0.025 * u, 0.05 * u), Vector3(0.0, 0.0, -bucket_length), edge_mat)
	var teeth := 4 if bucket_width < 0.8 else 6
	for k in teeth:
		var x := (k - (teeth - 1) * 0.5) * bucket_width / teeth
		_box(parent, Vector3(0.035, 0.03, 0.08) * u, Vector3(x, -0.005 * u, -bucket_length - 0.04 * u), edge_mat)
	# Load of soil inside the bucket, shaped to the inside of the shell
	# (see _load_shape), rebuilt as the fill changes.
	_load_mesh = MeshInstance3D.new()
	_load_mesh.material_override = SoilLook.load_material()
	_load_mesh.set_meta("keep", true)
	_load_mesh.visible = false
	parent.add_child(_load_mesh)

