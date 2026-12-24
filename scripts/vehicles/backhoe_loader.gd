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
			_seat.rotation.y = _cab_eye.rotation.y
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

var _seat: Node3D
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

const FOOT_DROP := 0.33    ## bottom of a stabiliser foot below its leg's pivot, m
const FOOT_RADIUS := 0.21
const LIFT_MIN := -30.0
const LIFT_MAX := 45.0
const TILT_MIN := -55.0
const TILT_MAX := 45.0
## Where the tilt links pin to the loader bucket, from its own pin (forward, up).
const LOADER_EAR := Vector2(-0.010, 0.235)
const BOOM_MIN := -20.0
const BOOM_MAX := 75.0
const STICK_MIN := -165.0
const STICK_MAX := -40.0
const BUCKET_MIN := -170.0
const BUCKET_MAX := 30.0


func _ready() -> void:
	super()
	if display_name == "Machine":
		display_name = "Backhoe loader"
	voice = EngineVoice.backhoe_loader()
	_foot_half_length = wheelbase * 0.5
	_foot_half_width = axle_track * 0.5
	max_climb_deg = 28.0
	max_wade = 0.8
	wheeled = true
	compaction_per_pass = 0.22
	operating_mass = 8000.0
	rock_hz = 1.7
	_j_slew.ramp = slew_ramp
	_j_slew.push = 0.1
	for j: ArmJoint in [_j_lift, _j_tilt, _j_boom, _j_stick, _j_bucket]:
		j.ramp = arm_ramp
	_j_stick.push = stick_push
	_j_bucket.push = bucket_push
	_j_tilt.push = bucket_push
	loader_soil.noise = noise
	hoe_soil.noise = noise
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
	_fit_rams([[["lift", LIFT_MIN, LIFT_MAX], ["tilt", TILT_MIN, TILT_MAX]], [["boom", BOOM_MIN, BOOM_MAX]],
			[["stick", STICK_MIN, STICK_MAX]], [["bucket", BUCKET_MIN, BUCKET_MAX]]])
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


func buckets() -> Array[BucketSoil]:
	return [loader_soil, hoe_soil]


func get_focus_point() -> Vector3:
	return global_position + global_basis.y * 1.5


func status_text() -> String:
	return "Seat: rear (backhoe)" if rear_mode else "Seat: front (loader)  %.0f km/h" % absf(speed * 3.6)


func _pose_names() -> Array[StringName]:
	return [&"rear_mode", &"steer", &"lift", &"tilt", &"slew", &"boom", &"stick", &"bucket", &"_stab_extend"]


## True once the stabilisers are down and the backhoe can dig.
func braced() -> bool:
	return rear_mode and _stab_extend > 0.95


## The feet of the stabilisers bite like tracks.
func _on_tyres() -> bool:
	return not braced()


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
		foot_throttle = 0.0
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
		boom = _move_joint(_j_boom, boom, b, boom_speed_deg, BOOM_MIN, BOOM_MAX,
				_hoe_boom.global_position, _hoe_boom.global_basis.x, delta)
		stick = _move_joint(_j_stick, stick, c, stick_speed_deg, STICK_MIN, STICK_MAX,
				_hoe_stick.global_position, _hoe_stick.global_basis.x, delta)
		bucket = _move_joint(_j_bucket, bucket, d, bucket_speed_deg, BUCKET_MIN, BUCKET_MAX,
				_hoe_bucket.global_position, _hoe_bucket.global_basis.x, delta)
		_settle_joints([&"slew", &"boom", &"stick", &"bucket"], was, [_j_slew, _j_boom, _j_stick, _j_bucket])
		foot_throttle = -1.0
		_set_hydraulics([a, b, c, d], _at_stops([[slew, a, -85.0, 85.0], [boom, b, BOOM_MIN, BOOM_MAX],
				[stick, c, STICK_MIN, STICK_MAX], [bucket, d, BUCKET_MIN, BUCKET_MAX]]), 0.0, hoe_soil.resistance)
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
		# The operator gives it some throttle to work the loader too.
		foot_throttle = maxf(absf(throttle), 0.55 * clampf(absf(b) + absf(d), 0.0, 1.0))
		_set_hydraulics([b, d], _at_stops([[lift, b, LIFT_MIN, LIFT_MAX], [tilt, d, TILT_MIN, TILT_MAX]]),
				absf(throttle), loader_soil.resistance)
	_to_ground(clampf(delta * 10.0, 0.0, 1.0))
	_drive(throttle, steer_in, free, delta)
	_after_drive()
	var was_extended := _stab_extend
	_stab_extend = move_toward(_stab_extend, 1.0 if rear_mode else 0.0, delta * 1.5)
	_apply_joints()
	if _stab_extend == 1.0 and was_extended < 1.0:
		_plant_feet()
	_update_stability(delta)
	loader_soil.update(_loader_bucket, _terrain, _particles, delta)
	hoe_soil.update(_hoe_bucket, _terrain, _particles, delta)
	_end_frame(delta)
	_update_rams()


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
	if speed != 0.0:
		_roll_noise(speed, speed)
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
		# Extend until the foot pad (FOOT_DROP below the leg's pivot) rests on
		# the ground under it, never further than the rams reach.
		var fully := 0.75 - (rear_wheel_radius + 0.35)
		var down := fully
		if _terrain and is_inside_tree():
			var foot := s.global_position
			var ground := to_local(Vector3(foot.x, _terrain.get_firm_height_at(foot), foot.z)).y
			down = clampf(ground + FOOT_DROP, fully, 0.75)
		s.position.y = lerpf(0.75, down, _stab_extend)
	_show_load(_loader_load, loader_soil)
	_show_load(_hoe_load, hoe_soil)


## The stabilisers have come down: with much of the machine's weight on them,
## the feet sink into loose soil, shove some aside and pack the rest.
func _plant_feet() -> void:
	for s in _stabilisers:
		var foot := s.global_transform * Vector3(0.0, -FOOT_DROP, 0.0)
		if _terrain.get_height_at(foot) < foot.y - 0.02:
			continue  # it doesn't reach the ground
		_terrain.press(foot, FOOT_RADIUS, foot.y, global_basis.x)
		_terrain.press(foot, FOOT_RADIUS, foot.y, global_basis.x, 1.0)
	_apply_joints()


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
	_mats = Rig.materials(paint, trim)
	solid_reach = wheelbase + hoe_boom_length + hoe_stick_length + hoe_bucket_length + 1.0
	_build_wheels()
	_build_body()
	_build_loader()
	_build_backhoe()


## Small steering wheels at the front, big ones at the back.
func _build_wheels() -> void:
	var hb := wheelbase * 0.5
	for k in 4:
		var front := k < 2
		var side := -1.0 if k % 2 == 0 else 1.0
		var radius := front_wheel_radius if front else rear_wheel_radius
		var pivot := Node3D.new()
		pivot.position = Vector3(side * axle_track * 0.5, radius, -hb if front else hb)
		add_child(pivot)
		if front:
			_front_steer.append(pivot)
			Rig.cyl(pivot, 0.07, 0.3, Vector3(-side * 0.2, 0.0, 0.0), _mats.dark, false)
		var spin := Node3D.new()
		pivot.add_child(spin)
		Rig.wheel(spin, radius, radius * 0.7, side, _mats, _mats.paint, 16 if front else 20)
		_wheels.append(spin)
		_treads.append(GroundMarks.Tread.new(GroundMarks.Kind.TYRE, Vector3(pivot.position.x, 0.0, pivot.position.z),
				radius * 0.7, TAU * radius / (16 if front else 20), 0.9))
	Rig.block(self, Vector3(axle_track - 0.35, 0.16, 0.18), Vector3(0.0, front_wheel_radius, -hb), _mats.dark)
	Rig.cyl(self, 0.13, axle_track - 0.4, Vector3(0.0, rear_wheel_radius, hb), _mats.dark)
	Rig.cyl(self, 0.22, 0.4, Vector3(0.0, rear_wheel_radius, hb), _mats.dark)


## Chassis, hood, cab and mudguards.
func _build_body() -> void:
	var hb := wheelbase * 0.5
	Rig.block(self, Vector3(0.62, 0.36, 3.7), Vector3(0.0, 0.78, 0.0), _mats.dark, 0.03)
	Rig.block(self, Vector3(0.7, 0.5, 0.22), Vector3(0.0, 0.8, -1.86), _mats.dark, 0.04)  # nose weight
	var hood := PackedVector2Array([Vector2(-0.24, 0.96), Vector2(-0.24, 1.66), Vector2(-0.9, 1.62)])
	hood.append_array(Rig.bend(Vector2(-1.7, 1.5), Vector2(-1.98, 1.45), Vector2(-1.99, 1.2), 5))
	hood.append(Vector2(-1.97, 0.96))
	Rig.plate(self, hood, 1.02, 0.0, _mats.paint, 0.06)
	Rig.block(self, Vector3(0.74, 0.3, 0.04), Vector3(0.0, 1.17, -1.985), _mats.dark)
	for k in 5:
		Rig.block(self, Vector3(0.7, 0.018, 0.02), Vector3(0.0, 1.06 + k * 0.055, -2.005), _mats.steel, 0.0)
	for s in [-1.0, 1.0]:
		Rig.lamp(self, Vector3(s * 0.3, 1.38, -1.96), 0.15, _mats)
		for k in 6:
			Rig.block(self, Vector3(0.02, 0.03, 0.5), Vector3(s * 0.506, 1.12 + k * 0.06, -1.25), _mats.dark, 0.0)
	Rig.cyl(self, 0.05, 0.6, Vector3(0.34, 1.85, -0.62), _mats.worn, false)
	Rig.cyl(self, 0.075, 0.3, Vector3(0.34, 1.76, -0.62), _mats.dark, false)

	# Cab: a narrow tub between the rear wheels, widening above them.
	var tub := 1.22
	var sill := 1.52
	Rig.block(self, Vector3(tub - 0.02, 0.28, 1.72), Vector3(0.0, 1.08, 0.75), _mats.dark, 0.02)
	for s in [-1.0, 1.0]:
		Rig.block(self, Vector3(0.05, 0.36, 1.7), Vector3(s * (tub * 0.5 - 0.025), 1.36, 0.75), _mats.paint)
		Rig.block(self, Vector3(0.05, 0.34, 0.05), Vector3(s * (tub * 0.5 + 0.06), 0.8, 0.05), _mats.dark)
		for y: float in [0.64, 0.95]:
			Rig.block(self, Vector3(0.24, 0.03, 0.3), Vector3(s * (tub * 0.5 + 0.06), y, 0.05), _mats.dark)
		# Mudguards.
		var wheel := Vector2(hb, rear_wheel_radius)
		Rig.add(self, Rig.band_mesh(Rig.arc(wheel, rear_wheel_radius + 0.11, deg_to_rad(20.0), deg_to_rad(172.0), 14),
				Rig.arc(wheel, rear_wheel_radius + 0.08, deg_to_rad(20.0), deg_to_rad(172.0), 14), 0.56),
				Vector3(s * 0.92, 0.0, 0.0), _mats.paint)
		Rig.lamp(self, Vector3(s * 0.74, 2.44, 1.66), 0.12, _mats, true)
	Rig.block(self, Vector3(tub, 0.36, 0.05), Vector3(0.0, 1.36, -0.09), _mats.paint)
	Rig.block(self, Vector3(tub, 0.36, 0.05), Vector3(0.0, 1.36, 1.59), _mats.paint)
	Rig.cab(self, PackedVector2Array([Vector2(-0.12, sill), Vector2(0.0, 2.55), Vector2(1.52, 2.55), Vector2(1.62, sill)]),
			0.0, 1.62, 0.07, Vector3(sill, sill, sill), _mats)
	_seat = Node3D.new()
	_seat.name = "Seat"
	_seat.position = Vector3(0.0, 1.22, hb - 0.35)
	add_child(_seat)
	Rig.seat(_seat, Vector3.ZERO, 0.32, _mats)
	Rig.steering(self, Vector3(0.0, 1.22, 0.08), Vector3(0.0, 1.8, 0.24), 0.19, _mats)
	Rig.block(self, Vector3(0.5, 0.5, 0.12), Vector3(0.0, 1.46, 0.02), _mats.dark)
	for s in [-1.0, 1.0]:
		Rig.stick(self, Vector3(s * 0.2, 1.5, 1.42), 0.22, _mats)
	Rig.block(self, Vector3(0.6, 0.3, 0.14), Vector3(0.0, 1.37, 1.44), _mats.dark)
	_cab_eye = Node3D.new()
	_cab_eye.name = "CabEye"
	_cab_eye.position = Vector3(0.0, 2.2, hb - 0.35)
	add_child(_cab_eye)
	_solid(self, Vector3(axle_track + 0.4, 1.0, wheelbase + front_wheel_radius + rear_wheel_radius),
			Vector3(0.0, 0.6, (rear_wheel_radius - front_wheel_radius) * 0.5))
	_solid(self, Vector3(1.05, 0.85, 1.75), Vector3(0.0, 1.2, -1.1))
	_solid(self, Vector3(1.75, 1.65, 1.7), Vector3(0.0, 1.78, hb - 0.35))
	for s in [-1.0, 1.0]:  # stabilisers
		_solid(self, Vector3(0.24, 1.35, 0.36), Vector3(s * 0.98, 1.1, hb + 0.85))


## Front loader: a pair of cranked arms that clear the front wheels, each with
## a lift ram below it and a tilt ram and bucket links above.
func _build_loader() -> void:
	var L := loader_arm_length
	var at := Vector3(0.0, 1.55, wheelbase * 0.5 - 1.3)
	_loader_arm = Node3D.new()
	_loader_arm.name = "LoaderArm"
	_loader_arm.position = at
	add_child(_loader_arm)
	_loader_bucket = Node3D.new()
	_loader_bucket.name = "LoaderBucket"
	_loader_bucket.position = Vector3(0.0, 0.0, -L)
	_loader_arm.add_child(_loader_bucket)
	_build_loader_bucket()
	Rig.block(self, Vector3(1.41, 0.2, 0.34), Vector3(0.0, 0.8, at.z), _mats.dark)
	var line := PackedVector2Array([Vector2.ZERO, Vector2(-0.6, 0.23)])
	line.append_array(Rig.bend(Vector2(-1.05, 0.37), Vector2(-1.65, 0.46), Vector2(-L + 0.4, 0.13), 8))
	line.append(Vector2(-L, 0.0))
	var half := PackedFloat32Array()
	for p in line:
		half.append(lerpf(0.085, 0.13, sin(PI * minf(absf(p.x) / L * 1.1, 1.0))))
	half[half.size() - 1] = 0.06
	var arm_x := 0.78
	var foot := Vector3(0.63, 0.85, at.z - 0.06)
	var lug := Vector3(0.63, 0.15, -1.15)
	for s in [-1.0, 1.0]:
		Rig.spar(_loader_arm, line, half, 0.12, s * arm_x, _mats.paint)
		# Tower the arm hangs on, just inside it.
		var tower := PackedVector2Array([Vector2(at.z + 0.16, 0.72), Vector2(at.z + 0.12, 1.35)])
		tower.append_array(Rig.arc(Vector2(at.z, at.y), 0.11, 0.0, PI, 6))
		tower.append_array(PackedVector2Array([Vector2(at.z - 0.14, 1.2), Vector2(at.z - 0.18, 0.72)]))
		Rig.plate(self, tower, 0.03, s * 0.698, _mats.paint, 0.005)
		Rig.pin(self, Vector3(s * 0.77, at.y, at.z), 0.045, 0.2, _mats)
		Rig.cyl(self, 0.035, 0.2, Vector3(s * foot.x, foot.y, foot.z), _mats.steel)
		Rig.cyl(_loader_arm, 0.035, 0.24, Vector3(s * 0.68, lug.y, lug.z), _mats.steel)
		Rig.plate(_loader_arm, PackedVector2Array([Vector2(-1.0, 0.33), Vector2(-1.09, 0.13), Vector2(-1.15, 0.09), Vector2(-1.21, 0.13), Vector2(-1.32, 0.35)]),
				0.05, s * 0.74, _mats.paint)
		_add_ram(self, Vector3(s * foot.x, foot.y, foot.z), _loader_arm, Vector3(s * lug.x, lug.y, lug.z), 0.05)
		var base := Vector3(s * arm_x, 0.56, -L + 1.35)
		Rig.lugs(_loader_arm, base, 0.12, 0.1, 0.025, _mats.paint, _mats)
		var links := BucketLinkage.new(_loader_arm, _loader_bucket, Vector2(-0.312, 0.011), LOADER_EAR, 0.279, 0.343, s * arm_x)
		links.build(0.17, 0.025, 0.04, _mats)
		_linkages.append(links)
		_add_ram(_loader_arm, base, links.rocker, links.tip, 0.045)
		for part in [[Vector2(-1.3, 0.38), Vector2.ZERO], [Vector2(-L, 0.0), Vector2(-1.3, 0.38)]]:
			var a := Vector3(s * arm_x, part[0].y, part[0].x)
			var b := Vector3(s * arm_x, part[1].y, part[1].x)
			_solid(_loader_arm, Vector3(0.14, 0.24, a.distance_to(b)), (a + b) * 0.5, true, Basis.looking_at(a - b, Vector3.UP))
	Rig.cyl(_loader_arm, 0.065, arm_x * 2.0, Vector3(0.0, 0.17, -2.06), _mats.paint)
	_solid(_loader_bucket, Vector3(loader_bucket_width, 0.63, loader_bucket_depth),
			Vector3(0.0, -0.065, -loader_bucket_depth * 0.5), true, Basis.IDENTITY, true)
	# Soil lies on the floor and fills upward, inside the profile closed
	# off by the mouth.
	_loader_load = _make_load(_loader_bucket, _loader_profile(), Vector2(0.0, 1.0), loader_bucket_width * 0.5)


## Backhoe on the frame at the rear, with a stabiliser leg either side.
func _build_backhoe() -> void:
	var rear := wheelbase * 0.5 + 0.95
	for y: float in [0.72, 1.18]:
		Rig.block(self, Vector3(2.0, 0.13, 0.12), Vector3(0.0, y, rear - 0.12), _mats.dark)
	Rig.block(self, Vector3(0.62, 0.5, 0.1), Vector3(0.0, 0.95, rear - 0.14), _mats.dark)
	for s in [-1.0, 1.0]:
		Rig.block(self, Vector3(0.2, 1.16, 0.18), Vector3(s * 0.98, 1.2, rear - 0.1), _mats.paint)
		var leg := Node3D.new()
		leg.position = Vector3(s * 0.98, 0.75, rear - 0.1)
		add_child(leg)
		Rig.block(leg, Vector3(0.14, 1.28, 0.12), Vector3(0.0, 0.36, 0.0), _mats.worn)
		Rig.block(leg, Vector3(0.42, 0.05, 0.36), Vector3(0.0, -0.305, 0.0), _mats.worn)   # foot pad
		Rig.block(leg, Vector3(0.2, 0.08, 0.17), Vector3(0.0, -0.25, 0.0), _mats.worn)
		_solid(leg, Vector3(0.42, 0.13, 0.36), Vector3(0.0, -0.265, 0.0))
		_solid(leg, Vector3(0.14, 1.28, 0.12), Vector3(0.0, 0.36, 0.0))
		_stabilisers.append(leg)
	# Kingpost the backhoe swings on.
	for y: float in [0.78, 1.27]:
		Rig.block(self, Vector3(0.32, 0.07, 0.36), Vector3(0.0, y, rear + 0.03), _mats.dark)
	Rig.cyl(self, 0.045, 0.66, Vector3(0.0, 1.025, rear + 0.1), _mats.steel, false)
	_kingpost = Node3D.new()
	_kingpost.name = "Kingpost"
	_kingpost.position = Vector3(0.0, 1.05, rear + 0.1)
	add_child(_kingpost)
	var swing := Node3D.new()  # faces the rear
	swing.rotation.y = PI
	_kingpost.add_child(swing)
	Rig.cyl(swing, 0.1, 0.38, Vector3(0.0, -0.025, 0.0), _mats.paint, false)
	Rig.block(swing, Vector3(0.24, 0.3, 0.1), Vector3(0.0, -0.03, -0.1), _mats.paint)
	var pivot := Vector3(0.0, 0.15, -0.2)
	var foot := Vector3(0.0, -0.21, -0.32)
	for s in [-1.0, 1.0]:
		var cheek := PackedVector2Array([Vector2(-0.06, -0.2), Vector2(-0.06, 0.13)])
		cheek.append_array(Rig.arc(Vector2(pivot.z, pivot.y), 0.095, deg_to_rad(40.0), deg_to_rad(200.0), 6))
		cheek.append_array(Rig.arc(Vector2(foot.z, foot.y), 0.07, deg_to_rad(180.0), deg_to_rad(290.0), 4))
		Rig.plate(swing, cheek, 0.035, s * 0.11, _mats.paint, 0.006)
	Rig.pin(swing, pivot, 0.04, 0.3, _mats)
	Rig.pin(swing, foot, 0.028, 0.29, _mats)

	_hoe_boom = Node3D.new()
	_hoe_boom.position = pivot
	swing.add_child(_hoe_boom)
	# Cranked boom: rises, then comes down to the stick's pin.
	var L := hoe_boom_length
	var knee := Vector2(-L * 0.5, 0.5)
	var line := PackedVector2Array([Vector2.ZERO, knee * 0.35])
	line.append_array(Rig.bend(knee * 0.7, knee, knee.lerp(Vector2(-L, 0.0), 0.35), 7))
	line.append(Vector2(-L, 0.0))
	var half := PackedFloat32Array()
	for p in line:
		half.append(0.068 + 0.05 * sin(PI * absf(p.x) / L))
	var boom_w := 0.15
	Rig.spar(_hoe_boom, line, half, boom_w, 0.0, _mats.paint)
	var a := Vector3(0.0, knee.y, knee.x)
	var tip := Vector3(0.0, 0.0, -L)
	_solid(_hoe_boom, Vector3(0.18, 0.22, a.length()), a * 0.5, true, Basis.looking_at(a, Vector3.UP))
	_solid(_hoe_boom, Vector3(0.16, 0.2, (tip - a).length()), (a + tip) * 0.5, true, Basis.looking_at(tip - a, Vector3.UP))
	_hoe_stick = Node3D.new()
	_hoe_stick.position = tip
	_hoe_boom.add_child(_hoe_stick)
	_hoe_bucket = Node3D.new()
	_hoe_bucket.position = Vector3(0.0, 0.0, -hoe_stick_length)
	_hoe_stick.add_child(_hoe_bucket)
	var stick_w := 0.13
	var horn := _dress_stick(_hoe_stick, _hoe_bucket, hoe_stick_length, hoe_bucket_length, stick_w, boom_w, 1.25)
	Rig.digging_bucket(_hoe_bucket, _hoe_profile(), hoe_bucket_length, hoe_bucket_width, 4, stick_w, _mats)
	_solid(_hoe_stick, Vector3(0.14, 0.18, hoe_stick_length + 0.3),
			Vector3(0.0, 0.0, -hoe_stick_length * 0.5 + 0.15), true, Basis.IDENTITY, true)
	_solid(_hoe_bucket, Vector3(hoe_bucket_width, hoe_bucket_length * 0.55, hoe_bucket_length),
			Vector3(0.0, hoe_bucket_length * 0.275, -hoe_bucket_length * 0.5), true, Basis.IDENTITY, true)
	# Soil packs against the curved back (+Y) and fills toward the mouth.
	_hoe_load = _make_load(_hoe_bucket, _hoe_profile(), Vector2(0.0, -1.0), hoe_bucket_width * 0.5)
	var lug := Vector3(0.0, 0.17, -0.85)
	Rig.lugs(_hoe_boom, lug, -0.08, 0.1, 0.024, _mats.paint, _mats)
	_add_ram(swing, foot, _hoe_boom, lug, 0.045)
	var base := Vector3(0.0, 0.66, -1.12)
	Rig.lugs(_hoe_boom, base, 0.14, 0.1, 0.024, _mats.paint, _mats)
	_add_ram(_hoe_boom, base, _hoe_stick, horn, 0.043)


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
		Vector2(-0.09, 0.25), Vector2(-0.075, 0.05), Vector2(-0.1, -0.15), Vector2(-0.17, -0.3),
		Vector2(-0.27, -0.37), Vector2(-0.39, -0.38), Vector2(-d, -0.38)])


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
## Pinned to the arms behind its back plate; the mouth faces forward (-Z).
func _build_loader_bucket() -> void:
	var parent := _loader_bucket
	var w := loader_bucket_width
	var d := loader_bucket_depth
	var inner := _loader_profile()
	var outer := PackedVector2Array()
	for k in inner.size():
		var t := (inner[mini(k + 1, inner.size() - 1)] - inner[maxi(k - 1, 0)]).normalized()
		outer.append(inner[k] + Vector2(-t.y, t.x) * 0.022)
	Rig.add(parent, Rig.band_mesh(outer, inner, w), Vector3.ZERO, _mats.dark)
	var side := inner.duplicate()
	side.append(Vector2(-d + 0.03, -0.3))
	side.append(Vector2(-0.3, 0.2))
	side.append(Vector2(-0.2, 0.25))
	for s in [-1.0, 1.0]:
		Rig.plate(parent, side, 0.03, s * (w * 0.5 - 0.015), _mats.dark)
		Rig.plate(parent, PackedVector2Array([Vector2(-d - 0.02, -0.39), Vector2(-d + 0.025, -0.295), Vector2(-0.305, 0.205), Vector2(-0.26, 0.17),
				Vector2(-d + 0.12, -0.36)]), 0.045, s * (w * 0.5), _mats.worn)
		for e: float in [-1.0, 1.0]:
			# Ears either side of each arm.
			var ear := Rig.arc(Vector2.ZERO, 0.075, deg_to_rad(-90.0), deg_to_rad(0.0), 4)
			ear.append_array(Rig.arc(Vector2(-LOADER_EAR.x, LOADER_EAR.y), 0.055, deg_to_rad(0.0), deg_to_rad(120.0), 5))
			ear.append_array(PackedVector2Array([Vector2(-0.085, 0.24), Vector2(-0.07, 0.05), Vector2(-0.09, -0.13)]))
			Rig.plate(parent, ear, 0.025, s * 0.78 + e * 0.076, _mats.dark)
		Rig.cyl(parent, 0.03, 0.2, Vector3(s * 0.78, 0.0, 0.0), _mats.steel)
		Rig.cyl(parent, 0.026, 0.2, Vector3(s * 0.78, LOADER_EAR.y, -LOADER_EAR.x), _mats.steel)
	# Stiffener along the top of the back, and the bolted-on cutting edge.
	Rig.block(parent, Vector3(w, 0.07, 0.05), Vector3(0.0, 0.235, -0.09), _mats.dark)
	Rig.plate(parent, PackedVector2Array([Vector2(-d - 0.05, -0.395), Vector2(-d + 0.13, -0.41), Vector2(-d + 0.13, -0.375), Vector2(-d + 0.02, -0.375)]),
			w + 0.01, 0.0, _mats.steel)
