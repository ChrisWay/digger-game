class_name BackhoeLoader
extends Machine
## A wheeled backhoe loader: a front loader bucket for scooping and carrying,
## and a backhoe arm at the rear for digging. Like the real thing, the
## operator swivels the seat (V) to switch between them: facing front you
## drive and work the loader; facing rear the stabilisers go down and you dig.
##
## Front:  W / S throttle, A / D steer, I / K lift arms, J / L curl / dump.
## Rear:   same ISO layout as the excavators (arrows + IJKL).

@export_group("Dimensions (m)")
@export var wheelbase := 2.2
@export var axle_track := 1.85
@export var front_wheel_radius := 0.5
@export var rear_wheel_radius := 0.72
@export var loader_arm_length := 2.55
@export var loader_bucket_width := 2.2
@export var loader_bucket_depth := 0.75
@export var hoe_boom_length := 2.5
@export var hoe_stick_length := 1.6
@export var hoe_bucket_length := 0.6
@export var hoe_bucket_width := 0.6

@export_group("Performance")
## GUESS: ~1 m^3 front bucket, ~0.2 m^3 backhoe bucket for an 8 t machine.
@export var loader_capacity := 1.0
@export var hoe_capacity := 0.2
@export var max_speed := 5.0          ## m/s forward (18 km/h; road gear is faster)
@export var max_reverse := 2.5
@export var acceleration := 2.0
@export var max_steer_deg := 35.0
@export var steer_rate_deg := 70.0
@export var lift_speed_deg := 22.0
@export var tilt_speed_deg := 45.0
@export var slew_speed_deg := 45.0
@export var boom_speed_deg := 30.0
@export var stick_speed_deg := 38.0
@export var bucket_speed_deg := 70.0
## Seconds for the arms to reach full speed, and for the backhoe's swing with
## the arm half out and empty (GUESSES).
@export var arm_ramp := 0.2
@export var slew_ramp := 0.45

var rear_mode := false:
	set(v):
		rear_mode = v
		if _cab_eye:
			_cab_eye.rotation.y = PI if v else 0.0
var speed := 0.0
var steer := 0.0

# Loader joints: lift is the arm angle, tilt is the bucket angle relative to
# the chassis (the linkage keeps it level as the arms rise). Curl = positive.
var lift := -27.0
var tilt := 6.0
# Backhoe joints (relative to the machine's rear).
var slew := 0.0
var boom := 50.0
var stick := -150.0
var bucket := -120.0

var loader_soil := BucketSoil.new()
var hoe_soil := BucketSoil.new()

var _j_lift := ArmJoint.new()
var _j_tilt := ArmJoint.new()
var _j_slew := ArmJoint.new()
var _j_boom := ArmJoint.new()
var _j_stick := ArmJoint.new()
var _j_bucket := ArmJoint.new()

var _loader_arm: Node3D
var _loader_bucket: Node3D
var _loader_load: MeshInstance3D
var _kingpost: Node3D
var _hoe_boom: Node3D
var _hoe_stick: Node3D
var _hoe_bucket: Node3D
var _hoe_load: MeshInstance3D
var _wheels: Array[Node3D] = []      ## [front-left, front-right, rear-left, rear-right]
var _front_steer: Array[Node3D] = []
var _stabilisers: Array[Node3D] = []
var _stab_extend := 0.0
var _wheel_phase := 0.0

const LIFT_MIN := -30.0
const LIFT_MAX := 45.0
const TILT_MIN := -55.0
const TILT_MAX := 45.0


func _ready() -> void:
	super()
	if display_name == "Machine":
		display_name = "Backhoe loader"
	_foot_half_length = wheelbase * 0.5
	_foot_half_width = axle_track * 0.5
	max_climb_deg = 28.0
	max_wade = 0.8
	wheeled = true
	compaction_per_pass = 0.22
	operating_mass = 8000.0
	rock_hz = 1.7
	_j_slew.ramp = slew_ramp
	for j: ArmJoint in [_j_lift, _j_tilt, _j_boom, _j_stick, _j_bucket]:
		j.ramp = arm_ramp
	loader_soil.capacity = loader_capacity
	loader_soil.width = loader_bucket_width
	loader_soil.edge_local = Vector3(0.0, -0.38, -loader_bucket_depth)
	loader_soil.mouth_local = Vector3(0.0, 0.35, -1.0)
	loader_soil.lip_local = Vector3(0.0, -0.25, -loader_bucket_depth - 0.05)
	loader_soil.breakout_rate = 0.6
	hoe_soil.capacity = hoe_capacity
	hoe_soil.width = hoe_bucket_width
	hoe_soil.edge_local = Vector3(0.0, 0.0, -hoe_bucket_length)
	hoe_soil.mouth_local = Vector3.DOWN
	hoe_soil.lip_local = Vector3(0.0, -0.1, -hoe_bucket_length * 0.85)
	hoe_soil.breakout_rate = 0.25
	loader_soil.set_shell(_loader_profile(), Vector3.FORWARD)
	hoe_soil.set_shell(_hoe_profile(), hoe_soil.edge_local)
	_build_rig()
	Machine.merge_static_meshes(self)
	_apply_joints()
	_follow_ground(1.0)
	_initialised = true


func primary_bucket() -> BucketSoil:
	return hoe_soil if rear_mode else loader_soil


func primary_bucket_node() -> Node3D:
	return _hoe_bucket if rear_mode else _loader_bucket


func _contacts() -> Array:
	var hb := wheelbase * 0.5
	return [
		[Vector3(-axle_track * 0.5, 0.0, -hb), front_wheel_radius * 0.45],
		[Vector3(axle_track * 0.5, 0.0, -hb), front_wheel_radius * 0.45],
		[Vector3(-axle_track * 0.5, 0.0, hb), rear_wheel_radius * 0.45],
		[Vector3(axle_track * 0.5, 0.0, hb), rear_wheel_radius * 0.45],
	]


## Chassis (engine forward, cab aft), loader arm and bucket, backhoe and
## bucket, with their loads (GUESSES).
func _mass_points() -> Array:
	var m := operating_mass
	var loader_c := _loader_bucket.global_transform * (loader_soil.edge_local * 0.5)
	var hoe_c := _hoe_bucket.global_transform * (hoe_soil.edge_local * 0.5)
	return [
		[Vector3(0.0, 0.95, 0.15), m * 0.76],
		[to_local(_loader_arm.global_transform * Vector3(0.0, 0.0, -loader_arm_length * 0.5)), m * 0.06],
		[to_local(loader_c), m * 0.06 + loader_soil.mass_t() * 1000.0],
		[to_local((_hoe_boom.global_position + _hoe_stick.global_position) * 0.5), m * 0.06],
		[to_local((_hoe_stick.global_position + _hoe_bucket.global_position) * 0.5), m * 0.04],
		[to_local(hoe_c), m * 0.02 + hoe_soil.mass_t() * 1000.0],
	]


## The four tyres, or the front tyres and the stabiliser feet once they're
## down (the rear tyres lift off).
func _support_polygon() -> PackedVector2Array:
	var hb := wheelbase * 0.5
	var w := axle_track * 0.5 + 0.2
	var rear := hb
	var rw := w
	if _stab_extend > 0.95:
		rear = hb + 0.8
		rw = 0.95 + 0.2
	return PackedVector2Array([Vector2(-w, -hb), Vector2(w, -hb), Vector2(rw, rear), Vector2(-rw, rear)])


func empty_buckets() -> void:
	loader_soil.empty()
	hoe_soil.empty()


func get_focus_point() -> Vector3:
	return global_position + global_basis.y * 1.5


func status_text() -> String:
	return "Seat: rear (backhoe)" if rear_mode else "Seat: front (loader)  %.0f km/h" % absf(speed * 3.6)


func _pose_names() -> Array[StringName]:
	return [&"rear_mode", &"steer", &"lift", &"tilt", &"slew", &"boom", &"stick", &"bucket", &"_stab_extend"]


## True once the stabilisers are down and the backhoe can dig.
func braced() -> bool:
	return rear_mode and _stab_extend > 0.95


func control_layout() -> Array[Dictionary]:
	var seat := {"title": "Seat", "up": ["swap_seat", "swivel"]}
	if rear_mode:
		var out := arm_layout()
		out.append(seat)
		return out
	return [travel_layout("Drive"),
			{"title": "Loader", "up": ["boom_up", "lift"], "down": ["boom_down", "lower"],
				"left": ["bucket_curl", "curl"], "right": ["bucket_dump", "dump"]}, seat]


func help_text() -> String:
	if rear_mode:
		return """Backhoe     ← / → slew   ↑ / ↓ stick out / in
            I / K boom up / down   J / L bucket curl / dump
V           swivel seat to the front (raises stabilisers)
Gamepad: left stick slew + stick, right stick boom + bucket (ISO)"""
	return """Drive       W / S throttle / brake-reverse   A / D steer
Loader      I / K lift arms up / down   J / L curl / dump bucket
V           swivel seat to the rear (backhoe, stabilisers down)
Tip: lower the bucket flat on the ground and drive into a pile to fill it.
Gamepad: RT go, LT brake / reverse, left stick steer, right stick loader"""


func _unhandled_input(event: InputEvent) -> void:
	if can_operate() and event.is_action_pressed("swap_seat"):
		if not rear_mode and absf(speed) > 0.3:
			return  # stop before swivelling
		rear_mode = not rear_mode
		speed = 0.0


func _physics_process(delta: float) -> void:
	if rear_mode:
		_begin_frame(hoe_soil, _hoe_bucket)
	else:
		_begin_frame(loader_soil, _loader_bucket)
	var throttle := 0.0
	var steer_in := 0.0
	var free := 1.0
	if tipped_over:
		_stop_joints()
		_set_hydraulics([], 0, 0.0, 1.0)
	elif rear_mode:
		_j_lift.stop()
		_j_tilt.stop()
		var a := 0.0
		var b := 0.0
		var c := 0.0
		var d := 0.0
		if can_operate():
			a = Controls.axis("slew_right", "slew_left")
			b = Controls.axis("boom_down", "boom_up")
			c = Controls.axis("stick_in", "stick_out")
			d = Controls.axis("bucket_curl", "bucket_dump")
		# A buried bucket slows or stalls whichever motions have to force it
		# through the ground, or moves the machine (see _move_joint).
		var was: Array[float] = [slew, boom, stick, bucket]
		slew = _move_joint(_j_slew, slew, a, slew_speed_deg, -85.0, 85.0,
				_kingpost.global_position, _kingpost.global_basis.y, delta, _slew_inertia())
		boom = _move_joint(_j_boom, boom, b, boom_speed_deg, -20.0, 75.0,
				_hoe_boom.global_position, _hoe_boom.global_basis.x, delta)
		stick = _move_joint(_j_stick, stick, c, stick_speed_deg, -165.0, -40.0,
				_hoe_stick.global_position, _hoe_stick.global_basis.x, delta)
		bucket = _move_joint(_j_bucket, bucket, d, bucket_speed_deg, -170.0, 30.0,
				_hoe_bucket.global_position, _hoe_bucket.global_basis.x, delta)
		_settle_joints([&"slew", &"boom", &"stick", &"bucket"], was, [_j_slew, _j_boom, _j_stick, _j_bucket])
		_set_hydraulics([a, b, c, d], 0, 0.0, hoe_soil.resistance)
	else:
		_j_slew.stop()
		_j_boom.stop()
		_j_stick.stop()
		_j_bucket.stop()
		var b := 0.0
		var d := 0.0
		if can_operate():
			throttle = Controls.wheeled_throttle()
			steer_in = Controls.wheeled_steer()
			b = Controls.axis("boom_down", "boom_up")
			d = Controls.axis("bucket_dump", "bucket_curl")
		var was: Array[float] = [lift, tilt]
		lift = _move_joint(_j_lift, lift, b, lift_speed_deg, LIFT_MIN, LIFT_MAX,
				_loader_arm.global_position, _loader_arm.global_basis.x, delta)
		tilt = _move_joint(_j_tilt, tilt, d, tilt_speed_deg, TILT_MIN, TILT_MAX,
				_loader_bucket.global_position, _loader_bucket.global_basis.x, delta)
		_settle_joints([&"lift", &"tilt"], was, [_j_lift, _j_tilt])
		# Pushing a buried loader bucket through the ground bogs the machine
		# down.
		if absf(throttle) > 0.01:
			free = loader_soil.freedom(_loader_bucket, _terrain, -global_basis.z * signf(throttle))
			loader_soil.resistance = minf(loader_soil.resistance, free)
		_set_hydraulics([b, d], 0, absf(throttle), loader_soil.resistance)
	_to_ground(clampf(delta * 10.0, 0.0, 1.0))
	_drive(throttle, steer_in, free, delta)
	_after_drive()
	_stab_extend = move_toward(_stab_extend, 1.0 if rear_mode else 0.0, delta * 1.5)
	_apply_joints()
	_update_stability(delta)
	loader_soil.update(_loader_bucket, _terrain, _particles, delta)
	hoe_soil.update(_hoe_bucket, _terrain, _particles, delta)
	_end_frame(delta)
	_update_cylinders()


func _stop_joints() -> void:
	for j: ArmJoint in [_j_lift, _j_tilt, _j_slew, _j_boom, _j_stick, _j_bucket]:
		j.stop()


func _reset_motion() -> void:
	super()
	_stop_joints()
	speed = 0.0


## See [method Excavator._slew_inertia].
func _slew_inertia() -> float:
	var out := _hoe_bucket.global_position - _kingpost.global_position
	var reach := Vector2(out.x, out.z).length() / (hoe_boom_length + hoe_stick_length)
	return 0.6 + reach * reach * (0.6 + 0.6 * hoe_soil.fill / hoe_capacity)


## [param free] is how freely the loader bucket lets the machine drive.
func _drive(throttle: float, steer_in: float, free: float, delta: float) -> void:
	steer = move_toward(steer, steer_in * max_steer_deg, steer_rate_deg * delta)
	var target := throttle * (max_speed if throttle >= 0.0 else max_reverse) * free
	var rate := acceleration * (2.0 if signf(target) != signf(speed) and speed != 0.0 else 1.0)
	if throttle == 0.0:
		rate = acceleration * 1.5  # engine braking
	speed = move_toward(speed, target, rate * delta)
	var blend := clampf(delta * 10.0, 0.0, 1.0)
	if absf(speed) < 0.01:
		speed = 0.0
		_follow_ground(blend)
	else:
		var yaw := _yaw + speed * tan(deg_to_rad(steer)) / wheelbase * delta
		var fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))
		if not _try_move(global_position + fwd * speed * delta, yaw, blend):
			speed = 0.0
	_wheel_phase += speed * delta
	for k in 4:
		var radius := front_wheel_radius if k < 2 else rear_wheel_radius
		_wheels[k].rotation.x = -_wheel_phase / radius
	for s in _front_steer:
		s.rotation.y = deg_to_rad(steer)


func _pose_arm() -> void:
	_loader_arm.rotation.x = deg_to_rad(lift)
	_loader_bucket.rotation.x = deg_to_rad(tilt - lift)
	_kingpost.rotation.y = deg_to_rad(slew)
	_hoe_boom.rotation.x = deg_to_rad(boom)
	_hoe_stick.rotation.x = deg_to_rad(stick)
	_hoe_bucket.rotation.x = deg_to_rad(bucket)


func _apply_joints() -> void:
	_pose_arm()
	for s in _stabilisers:
		# Extend until the foot pad (0.33 m below the leg's pivot) rests on
		# the ground under it, never further than the rams reach.
		var fully := 0.75 - (rear_wheel_radius + 0.35)
		var down := fully
		if _terrain and is_inside_tree():
			var foot := s.global_position
			var ground := to_local(Vector3(foot.x, _terrain.get_firm_height_at(foot), foot.z)).y
			down = clampf(ground + 0.33, fully, 0.75)
		s.position.y = lerpf(0.75, down, _stab_extend)
	_show_load(_loader_load, loader_soil)
	_show_load(_hoe_load, hoe_soil)


func _show_load(mesh: MeshInstance3D, soil: BucketSoil) -> void:
	var f := clampf(soil.fill / soil.capacity, 0.0, 1.0)
	mesh.visible = f > 0.02
	if mesh.visible and absf(f - float(mesh.get_meta("shown", -1.0))) > 0.01:
		mesh.set_meta("shown", f)
		mesh.mesh = Machine.bucket_load_mesh(mesh.get_meta("interior"), mesh.get_meta("up"),
				mesh.get_meta("half_width"), f)
	if mesh.visible:
		(mesh.material_override as StandardMaterial3D).albedo_color = Soil.mix_color(soil.load_mix)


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
	var hb := wheelbase * 0.5

	# Wheels: small steering wheels at the front, big ones at the back.
	for k in 4:
		var front := k < 2
		var side := -1.0 if k % 2 == 0 else 1.0
		var radius := front_wheel_radius if front else rear_wheel_radius
		var pivot := Node3D.new()
		pivot.position = Vector3(side * axle_track * 0.5, radius, -hb if front else hb)
		add_child(pivot)
		if front:
			_front_steer.append(pivot)
		var spin := Node3D.new()
		pivot.add_child(spin)
		_cyl(spin, radius, radius * 0.75, Vector3.ZERO, rubber)
		_cyl(spin, radius * 0.6, radius * 0.77, Vector3.ZERO, yellow)
		# Tread blocks so you can see the wheels turn.
		for t in 10:
			var a := TAU * t / 10.0
			var blk := _box(spin, Vector3(radius * 0.78, 0.06, 0.12),
					Vector3(0.0, cos(a) * radius, sin(a) * radius), rubber)
			blk.rotation.x = -a
		_wheels.append(spin)

	# Chassis and bodywork
	_box(self, Vector3(0.9, 0.45, wheelbase + 1.6), Vector3(0.0, 0.75, 0.1), dark)
	_box(self, Vector3(1.2, 0.85, 1.6), Vector3(0.0, 1.15, -hb - 0.1), yellow)        # engine hood
	_box(self, Vector3(0.25, 0.25, 0.1), Vector3(0.0, 1.45, -hb - 0.92), dark)          # grille
	_cyl(self, 0.06, 0.6, Vector3(0.35, 1.8, -hb + 0.2), dark, false)                   # exhaust
	for side in [-1.0, 1.0]:
		_box(self, Vector3(0.5, 0.06, 1.5), Vector3(side * (axle_track * 0.5), rear_wheel_radius * 2.0 + 0.03, hb), yellow)  # rear fenders
	# Cab
	var cab_z := hb - 0.35
	var cab_y := 1.0
	var cab_h := 1.55
	_box(self, Vector3(1.75, 0.08, 1.7), Vector3(0.0, cab_y + cab_h, cab_z), yellow)    # roof
	_box(self, Vector3(1.75, 0.35, 1.7), Vector3(0.0, cab_y + 0.17, cab_z), yellow)     # floor
	for px in [-1.0, 1.0]:
		for pz in [-1.0, 1.0]:
			_box(self, Vector3(0.06, cab_h, 0.06),
					Vector3(px * 0.84, cab_y + cab_h * 0.5, cab_z + pz * 0.82), dark)
	for pz in [-1.0, 1.0]:
		_box(self, Vector3(1.62, cab_h - 0.4, 0.02), Vector3(0.0, cab_y + cab_h * 0.55, cab_z + pz * 0.82), glass)
	for px in [-1.0, 1.0]:
		_box(self, Vector3(0.02, cab_h - 0.4, 1.58), Vector3(px * 0.84, cab_y + cab_h * 0.55, cab_z), glass)
	_box(self, Vector3(0.45, 0.15, 0.45), Vector3(0.0, cab_y + 0.5, cab_z), dark)       # seat
	_cab_eye = Node3D.new()
	_cab_eye.name = "CabEye"
	_cab_eye.position = Vector3(0.0, cab_y + 1.2, cab_z)
	add_child(_cab_eye)

	# Solid shape: running gear, hood, cab.
	solid_reach = wheelbase + hoe_boom_length + hoe_stick_length + hoe_bucket_length + 1.0
	_solid(self, Vector3(axle_track + 0.4, 1.0, wheelbase + front_wheel_radius + rear_wheel_radius),
			Vector3(0.0, 0.6, (rear_wheel_radius - front_wheel_radius) * 0.5))
	_solid(self, Vector3(1.2, 0.85, 1.6), Vector3(0.0, 1.15, -hb - 0.1))
	_solid(self, Vector3(1.75, cab_h + 0.1, 1.7), Vector3(0.0, cab_y + cab_h * 0.5, cab_z))
	_solid(self, Vector3(2.1, 0.7, 0.5), Vector3(0.0, 0.95, hb + 0.8))  # stabilisers

	# --- Front loader ------------------------------------------------------
	_loader_arm = Node3D.new()
	_loader_arm.name = "LoaderArm"
	_loader_arm.position = Vector3(0.0, 1.55, cab_z - 0.95)
	add_child(_loader_arm)
	for side in [-1.0, 1.0]:
		var arm := _box(_loader_arm, Vector3(0.14, 0.24, loader_arm_length),
				Vector3(side * 0.78, 0.0, -loader_arm_length * 0.5), yellow)
		arm.rotation.x = deg_to_rad(-4.0)
		_solid(_loader_arm, Vector3(0.14, 0.24, loader_arm_length), arm.position, true, arm.basis)
	_box(_loader_arm, Vector3(1.7, 0.16, 0.16), Vector3(0.0, -0.05, -loader_arm_length * 0.72), yellow)  # cross tube
	_loader_bucket = Node3D.new()
	_loader_bucket.name = "LoaderBucket"
	_loader_bucket.position = Vector3(0.0, 0.0, -loader_arm_length)
	_loader_arm.add_child(_loader_bucket)
	_build_loader_bucket(_loader_bucket, dark, steel)
	_solid(_loader_bucket, Vector3(loader_bucket_width, 0.63, loader_bucket_depth),
			Vector3(0.0, -0.065, -loader_bucket_depth * 0.5), true)
	# Soil lies on the floor and fills upward, inside the profile closed
	# off by the mouth.
	_loader_load = _make_load(_loader_bucket, _loader_profile(), Vector2(0.0, 1.0), loader_bucket_width * 0.5)
	for side in [-1.0, 1.0]:
		_add_ram(self, Vector3(side * 0.62, 0.95, cab_z - 1.0), _loader_arm,
				Vector3(side * 0.62, -0.1, -loader_arm_length * 0.45), yellow, chrome, 1.6)
		_add_ram(_loader_arm, Vector3(side * 0.45, 0.25, -loader_arm_length * 0.55), _loader_bucket,
				Vector3(side * 0.45, 0.25, -0.05), yellow, chrome, 1.4)

	# --- Backhoe -----------------------------------------------------------
	var rear := hb + 0.95
	_box(self, Vector3(1.9, 0.5, 0.35), Vector3(0.0, 0.95, rear - 0.2), dark)   # rear frame
	for side in [-1.0, 1.0]:
		var leg := Node3D.new()
		leg.position = Vector3(side * 0.95, 0.75, rear - 0.15)
		add_child(leg)
		_box(leg, Vector3(0.16, 1.1, 0.2), Vector3(0.0, 0.25, 0.0), yellow)
		_box(leg, Vector3(0.45, 0.06, 0.4), Vector3(0.0, -0.3, 0.0), steel)   # foot pad
		_stabilisers.append(leg)
	_kingpost = Node3D.new()
	_kingpost.name = "Kingpost"
	_kingpost.position = Vector3(0.0, 1.05, rear + 0.1)
	_kingpost.rotation.y = 0.0
	add_child(_kingpost)
	var swing := Node3D.new()  # faces the rear
	swing.rotation.y = PI
	_kingpost.add_child(swing)
	_box(swing, Vector3(0.4, 0.6, 0.3), Vector3(0.0, 0.0, 0.0), yellow)
	_hoe_boom = Node3D.new()
	_hoe_boom.position = Vector3(0.0, 0.15, -0.2)
	swing.add_child(_hoe_boom)
	# Curved boom: first segment rises, second comes down to the stick pivot.
	var bend := Vector3(0.0, 0.5, -hoe_boom_length * 0.5)
	var tip := Vector3(0.0, 0.0, -hoe_boom_length)
	var s1 := _box(_hoe_boom, Vector3(0.18, 0.22, bend.length()), bend * 0.5, yellow)
	s1.basis = Basis.looking_at(bend, Vector3.UP)
	var s2 := _box(_hoe_boom, Vector3(0.16, 0.2, (tip - bend).length()), (bend + tip) * 0.5, yellow)
	s2.basis = Basis.looking_at(tip - bend, Vector3.UP)
	_solid(_hoe_boom, Vector3(0.18, 0.22, bend.length()), s1.position, true, s1.basis)
	_solid(_hoe_boom, Vector3(0.16, 0.2, (tip - bend).length()), s2.position, true, s2.basis)
	_hoe_stick = Node3D.new()
	_hoe_stick.position = tip
	_hoe_boom.add_child(_hoe_stick)
	_box(_hoe_stick, Vector3(0.14, 0.18, hoe_stick_length + 0.3), Vector3(0.0, 0.0, -hoe_stick_length * 0.5 + 0.15), yellow)
	_solid(_hoe_stick, Vector3(0.14, 0.18, hoe_stick_length + 0.3),
			Vector3(0.0, 0.0, -hoe_stick_length * 0.5 + 0.15), true)
	_cyl(_hoe_stick, 0.08, 0.25, Vector3.ZERO, steel)
	_hoe_bucket = Node3D.new()
	_hoe_bucket.position = Vector3(0.0, 0.0, -hoe_stick_length)
	_hoe_stick.add_child(_hoe_bucket)
	_build_hoe_bucket(_hoe_bucket, dark, steel)
	_solid(_hoe_bucket, Vector3(hoe_bucket_width, hoe_bucket_length * 0.55, hoe_bucket_length),
			Vector3(0.0, hoe_bucket_length * 0.275, -hoe_bucket_length * 0.5), true)
	# Soil packs against the curved back (+Y) and fills toward the mouth.
	_hoe_load = _make_load(_hoe_bucket, _hoe_profile(), Vector2(0.0, -1.0), hoe_bucket_width * 0.5)
	_add_ram(swing, Vector3(0.0, -0.25, -0.1), _hoe_boom, Vector3(0.0, 0.0, -hoe_boom_length * 0.35), yellow, chrome, 1.4)
	_add_ram(_hoe_boom, bend + Vector3(0.0, 0.12, 0.0), _hoe_stick, Vector3(0.0, 0.0, 0.3), yellow, chrome, 1.3)
	_add_ram(_hoe_stick, Vector3(0.0, 0.15, -0.1), _hoe_bucket, Vector3(0.0, 0.15, 0.08), yellow, chrome, 1.2)


## The load shown in a bucket: a mesh rebuilt to the bucket's inside as the
## fill changes (see Machine.bucket_load_mesh). It used to be a scaled
## sphere, which poked out through the bottom of the buckets.
func _make_load(parent: Node3D, profile: PackedVector2Array, up: Vector2, half_width: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.material_override = SoilLook.load_material()
	mi.set_meta("keep", true)
	mi.set_meta("interior", Machine._shrink(profile, 0.94))
	mi.set_meta("up", up)
	mi.set_meta("half_width", half_width * 0.95)
	mi.visible = false
	parent.add_child(mi)
	return mi


## Front bucket cross-section (z, y): back plate round to the cutting edge.
## As a closed polygon, its last edge is the open mouth.
func _loader_profile() -> PackedVector2Array:
	var d := loader_bucket_depth
	return PackedVector2Array([
		Vector2(0.0, 0.25), Vector2(0.03, 0.05), Vector2(-0.01, -0.15), Vector2(-0.09, -0.3),
		Vector2(-0.2, -0.37), Vector2(-0.33, -0.38), Vector2(-d, -0.38)])


## Backhoe bucket cross-section (z, y): the curved back from the pivot to
## the cutting edge; closed, its last edge is the open mouth.
func _hoe_profile() -> PackedVector2Array:
	var L := hoe_bucket_length
	var out := PackedVector2Array()
	for k in 11:
		var t := float(k) / 10.0
		out.append(Vector2(-L * t, sin(t * PI) * L * 0.55 + t * 0.03))
	return out


## Front bucket: flat floor ending in the cutting edge, curved back, sides.
## Pivot at the top-back; the mouth faces forward (-Z).
func _build_loader_bucket(parent: Node3D, mat: Material, edge_mat: Material) -> void:
	var w := loader_bucket_width
	var d := loader_bucket_depth
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Profile (z, y) from the top of the back plate round to the cutting edge.
	var profile := _loader_profile()
	for k in profile.size() - 1:
		var a := profile[k]
		var b := profile[k + 1]
		st.add_vertex(Vector3(-w * 0.5, a.y, a.x)); st.add_vertex(Vector3(w * 0.5, a.y, a.x)); st.add_vertex(Vector3(-w * 0.5, b.y, b.x))
		st.add_vertex(Vector3(w * 0.5, a.y, a.x)); st.add_vertex(Vector3(w * 0.5, b.y, b.x)); st.add_vertex(Vector3(-w * 0.5, b.y, b.x))
	for side in [-w * 0.5, w * 0.5]:
		var c := Vector3(side, -0.1, -0.35)
		for k in profile.size() - 1:
			var a := profile[k]
			var b := profile[k + 1]
			st.add_vertex(c); st.add_vertex(Vector3(side, a.y, a.x)); st.add_vertex(Vector3(side, b.y, b.x))
		st.add_vertex(c); st.add_vertex(Vector3(side, profile[profile.size() - 1].y, profile[profile.size() - 1].x))
		st.add_vertex(Vector3(side, profile[0].y, profile[0].x))
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	parent.add_child(mi)
	_box(parent, Vector3(w, 0.03, 0.12), Vector3(0.0, -0.38, -d + 0.04), edge_mat)


## Backhoe bucket, same construction as the excavator's.
func _build_hoe_bucket(parent: Node3D, mat: Material, edge_mat: Material) -> void:
	var L := hoe_bucket_length
	var hw := hoe_bucket_width * 0.5
	var segs := 10
	var profile := _hoe_profile()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in segs:
		var a := profile[k]
		var b := profile[k + 1]
		st.add_vertex(Vector3(-hw, a.y, a.x)); st.add_vertex(Vector3(hw, a.y, a.x)); st.add_vertex(Vector3(-hw, b.y, b.x))
		st.add_vertex(Vector3(hw, a.y, a.x)); st.add_vertex(Vector3(hw, b.y, b.x)); st.add_vertex(Vector3(-hw, b.y, b.x))
	for side in [-hw, hw]:
		var c := Vector3(side, profile[segs / 2].y * 0.15, -L * 0.5)
		for k in segs:
			var a := profile[k]
			var b := profile[k + 1]
			st.add_vertex(c); st.add_vertex(Vector3(side, a.y, a.x)); st.add_vertex(Vector3(side, b.y, b.x))
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	parent.add_child(mi)
	_box(parent, Vector3(hoe_bucket_width, 0.03, 0.06), Vector3(0.0, 0.0, -L), edge_mat)
	for k in 5:
		var x := (k - 2.0) * hoe_bucket_width / 5.0
		_box(parent, Vector3(0.045, 0.04, 0.1), Vector3(x, -0.005, -L - 0.05), edge_mat)
