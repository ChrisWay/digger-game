class_name Excavator
extends Machine
## A tracked excavator: undercarriage with optional dozer blade, slewing house
## with cab, and a boom / stick / bucket arm. Built by code at runtime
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
var _blade_was := Vector3.ZERO  ## where the blade was in the last step
var _blade_known := false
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
var _blade_arms: Node3D
var _load_shown := -1.0
## Everything a track turns, as [node, radius], for the left and right track.
var _track_wheels: Array = [[], []]
var _track_pads: Array[MultiMesh] = []
## How far each track has run (m).
var _track_run: Array[float] = [0.0, 0.0]

const BLADE_MIN := -0.25
const BLADE_MAX := 0.4
const BLADE_TALL := 0.32  ## m
const BLADE_CUT := 0.22   ## it clears the ground this far around its edge, m
## Where the push arms and the ram pin to the blade, in its space.
const BLADE_LUG := Vector3(0.0, 0.14, 0.07)
## The foot of the boom's ram, from the boom's pivot (m, on a mini digger).
const BOOM_RAM_FOOT := Vector3(0.0, -0.22, -0.1)


func _ready() -> void:
	super()
	_apply_preset()
	_j_slew.ramp = slew_ramp
	_j_slew.push = 0.1
	for j: ArmJoint in [_j_boom, _j_stick, _j_bucket]:
		j.ramp = arm_ramp
	_j_stick.push = stick_push
	_j_bucket.push = bucket_push
	_foot_half_length = track_length * 0.5
	_foot_half_width = track_gauge * 0.5
	bucket_soil.noise = noise
	bucket_soil.capacity = bucket_capacity
	bucket_soil.width = bucket_width
	bucket_soil.edge_local = Vector3(0.0, 0.0, -bucket_length)
	bucket_soil.mouth_local = Vector3.DOWN
	bucket_soil.lip_local = Vector3(0.0, -0.08, -bucket_length * 0.85)
	bucket_soil.breakout_rate = breakout_rate
	bucket_soil.set_shell(_bucket_profile(), bucket_soil.edge_local)
	_build_rig()
	Machine.merge_static_meshes(self)
	_fit_rams([[["boom", boom_min, boom_max]], [["stick", stick_min, stick_max]],
			[["bucket", bucket_min, bucket_max]], [["blade_height", BLADE_MIN, BLADE_MAX]]])
	_apply_joints()
	_follow_ground(1.0)
	_initialised = true


func _apply_preset() -> void:
	match preset:
		Preset.LARGE:
			display_name = "20 t excavator"
			voice = EngineVoice.big_excavator()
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
			voice = EngineVoice.mini_digger()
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
		stops = _at_stops([[boom, i_boom, boom_min, boom_max], [stick, i_stick, stick_min, stick_max],
				[bucket, i_bucket, bucket_min, bucket_max]])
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
	var blade_was := blade_height
	blade_height = clampf(blade_height + i_blade * f_blade * blade_speed * delta, BLADE_MIN, BLADE_MAX)
	if _blade and blade_height != blade_was:
		# Not up into its own bucket.
		var before := _own_depth()
		_blade.position.y = blade_height
		if SolidBox.stops(before, _own_depth()):
			blade_height = blade_was
	_set_hydraulics([i_slew, i_boom, i_stick, i_bucket, i_blade], stops,
			absf(drive) * f_drive + absf(turn) * f_turn * 0.5, bucket_soil.resistance)
	_to_ground(clampf(delta * 10.0, 0.0, 1.0))
	_drive(_travel * f_drive, _spin * f_turn, delta)
	_after_drive()
	_apply_joints()
	_update_stability(delta)
	bucket_soil.update(_bucket, _terrain, _particles, delta)
	if _blade:
		_blade_soil(delta)
	_end_frame(delta)
	_update_rams()


func _stop_joints() -> void:
	for j: ArmJoint in [_j_slew, _j_boom, _j_stick, _j_bucket]:
		j.stop()


func _reset_motion() -> void:
	super()
	_stop_joints()
	_blade_known = false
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
	var moved := _try_move(ahead, yaw, blend)
	if not moved:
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
		travel = _travel
		spin = _spin
	# Turning on the spot runs the tracks opposite ways.
	var differ := deg_to_rad(turn_speed_deg) * spin * track_gauge * 0.5
	_run_track(0, (travel * drive_speed - differ) * delta)
	_run_track(1, (travel * drive_speed + differ) * delta)
	if travel != 0.0 or spin != 0.0:
		# The ends of the tracks slide sideways as it turns.
		_roll_noise(travel * drive_speed - differ, travel * drive_speed + differ,
				absf(deg_to_rad(turn_speed_deg) * spin) * track_length * 0.5)


## Runs the left (0) or right (1) track [param dist] metres forward.
func _run_track(side: int, dist: float) -> void:
	if absf(dist) < 1e-6:
		return
	_track_run[side] += dist
	for w in _track_wheels[side]:
		(w[0] as Node3D).rotation.x = -_track_run[side] / (w[1] as float)
	_place_pads(side)


## Spaces the track's pads round it, moved on by how far it has run.
func _place_pads(side: int) -> void:
	var pads := _track_pads[side]
	var r := track_height * 0.5
	var straight := track_length - 2.0 * r
	var bow := PI * r
	var around := 2.0 * (straight + bow)
	var x := (side * 2.0 - 1.0) * track_gauge * 0.5
	for k in pads.instance_count:
		var s := fposmod(k * around / pads.instance_count + _track_run[side], around)
		# Back along the ground, up round the rear, forward on top, down again.
		var at := Vector2.ZERO  # z, y
		var a := 0.0            # turned this far from lying on the ground
		if s < straight:
			at = Vector2(s - straight * 0.5, 0.0)
		elif s < straight + bow:
			a = (s - straight) / r
			at = Vector2(straight * 0.5 + sin(a) * r, r - cos(a) * r)
		elif s < 2.0 * straight + bow:
			a = PI
			at = Vector2(straight * 0.5 - (s - straight - bow), 2.0 * r)
		else:
			a = PI + (s - 2.0 * straight - bow) / r
			at = Vector2(-straight * 0.5 + sin(a) * r, r - cos(a) * r)
		pads.set_instance_transform(k, Transform3D(Basis(Vector3.RIGHT, -a), Vector3(x, at.y, at.x)))


func _pose_arm() -> void:
	_house.rotation.y = deg_to_rad(slew)
	_boom.rotation.x = deg_to_rad(boom)
	_stick.rotation.x = deg_to_rad(stick)
	_bucket.rotation.x = deg_to_rad(bucket)
	if _blade:
		_blade.position.y = blade_height
		# The push arms swing on the undercarriage to follow the blade.
		var to := _blade.position + BLADE_LUG - _blade_arms.position
		_blade_arms.rotation.x = atan2(to.y, -to.z)


func _apply_joints() -> void:
	_pose_arm()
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


## Dozer blade: what it sweeps through above its cutting edge is pushed along
## ahead of it, whichever way it moves: forward, back, or sideways when the
## machine turns.
func _blade_soil(delta: float) -> void:
	var at := _blade.global_position
	var moved := at - _blade_was if _blade_known else Vector3.ZERO
	_blade_was = at
	_blade_known = true
	var flat := Vector3(moved.x, 0.0, moved.z)
	var side := _blade.global_basis.x.normalized()
	var face := -_blade.global_basis.z.normalized()
	# Soil higher than the blade runs over the top of it, and pressed down it only
	# cuts as deep as it goes.
	var swept := BLADE_TALL * (blade_width * absf(flat.dot(face)) + 2.0 * BLADE_CUT * absf(flat.dot(side))) \
			+ blade_width * 2.0 * BLADE_CUT * maxf(-moved.y, 0.0)
	var limit := minf(swept, blade_width * BLADE_TALL * 0.25)
	if limit < 1e-6:
		return
	var n := 4
	var cut_total := 0.0
	var solid := 0.0
	var cut_mix: Array[float] = Soil.empty()
	for k in n:
		var x := (float(k) / (n - 1) - 0.5) * (blade_width - 0.25)
		var p := _blade.global_transform * Vector3(x, 0.0, -0.05)
		if _terrain.get_height_at(p) > p.y + 0.01:
			var c := _terrain.carve(p, BLADE_CUT, p.y, limit / n, cut_mix)
			cut_total += c.x
			solid += c.y
	if cut_total <= 0.0:
		return
	noise.steel(cut_mix, flat.length() / maxf(delta, 1e-4), solid / cut_total)
	# All along the side that pushes, and clear of the next cut, or the same soil
	# would be cut and dropped again on the spot.
	var dir := flat.normalized() if flat.length() > absf(moved.y) * 0.3 else Vector3(face.x, 0.0, face.z).normalized()
	var along := dir.cross(Vector3.UP)
	var spill := maxf(BLADE_CUT, 1.4 * pow(cut_total, 1.0 / 3.0))
	var ahead := at + dir * (blade_width * 0.5 * absf(dir.dot(side)) + BLADE_CUT + spill + 0.05)
	var wide := maxf(blade_width * absf(along.dot(side)), spill)
	var spots := maxi(1, ceili(wide / spill))
	for k in spots:
		var off := (float(k) + 0.5) / spots - 0.5
		_terrain.deposit(ahead + along * off * wide, spill, cut_total / spots, cut_mix)


# --------------------------------------------------------------------------
# Visual rig
# --------------------------------------------------------------------------

func _build_rig() -> void:
	_mats = Rig.materials(paint, trim)
	# Scale for details, so the same parts work for any machine size.
	var u := track_length / 1.6
	solid_reach = boom_length + stick_length + bucket_length + house_length
	_build_undercarriage(u)
	if blade_width > 0.0:
		_build_blade()
	_house = Node3D.new()
	_house.name = "House"
	_house.position = Vector3(0.0, track_height + 0.09 * u, 0.0)
	add_child(_house)
	var boom_pivot: Vector3
	if preset == Preset.LARGE:
		boom_pivot = _build_large_house(u)
	else:
		boom_pivot = _build_mini_house(u)
	_build_arm(u, boom_pivot)


func _build_undercarriage(u: float) -> void:
	_undercarriage = Node3D.new()
	_undercarriage.name = "Undercarriage"
	add_child(_undercarriage)
	var steel_tracks := preset == Preset.LARGE
	var pad_t := 0.022 * u
	var belt := 0.03 * u
	var r := track_height * 0.5
	var half := track_length * 0.5 - r  # of the straight part
	var inside := r - pad_t - belt      # radius the wheels run at
	for side in 2:
		var out := side * 2.0 - 1.0
		var x := out * track_gauge * 0.5
		var lines: Array[PackedVector2Array] = []
		for radius: float in [r - pad_t, inside]:
			var line := Rig.arc(Vector2(half, r), radius, -PI * 0.5, PI * 0.5, 12)
			line.append_array(Rig.arc(Vector2(-half, r), radius, PI * 0.5, PI * 1.5, 12))
			lines.append(line)
		Rig.add(_undercarriage, Rig.band_mesh(lines[0], lines[1], track_width * 0.9, true), Vector3(x, 0.0, 0.0),
				_mats.dark if steel_tracks else _mats.rubber)
		# Pads: rubber bars, or steel shoes with a grouser.
		var around := 4.0 * half + TAU * r
		var count := roundi(around / ((0.07 if steel_tracks else 0.1) * u))
		var pitch := around / count
		_treads.append(GroundMarks.Tread.new(
				GroundMarks.Kind.STEEL_TRACK if steel_tracks else GroundMarks.Kind.RUBBER_TRACK,
				Vector3(x, 0.0, 0.0), track_width, pitch, 1.0 if steel_tracks else 0.8, half * 2.0))
		var pad := Node3D.new()
		var pad_mat: Material = _mats.worn if steel_tracks else _mats.rubber
		if steel_tracks:
			Rig.block(pad, Vector3(track_width, pad_t * 0.5, pitch * 0.92), Vector3(0.0, pad_t * 0.75, 0.0), pad_mat, 0.004)
			Rig.block(pad, Vector3(track_width, pad_t * 0.6, pitch * 0.16), Vector3(0.0, pad_t * 0.3, 0.0), pad_mat, 0.004)
		else:
			Rig.block(pad, Vector3(track_width, pad_t * 1.1, pitch * 0.55), Vector3(0.0, pad_t * 0.55, 0.0), pad_mat, 0.005)
		Machine.merge_static_meshes(pad)
		var pad_node := pad.get_child(0) as MeshInstance3D
		var pads := MultiMesh.new()
		pads.transform_format = MultiMesh.TRANSFORM_3D
		pads.mesh = pad_node.mesh
		pads.instance_count = count
		var shown := MultiMeshInstance3D.new()
		shown.name = "TrackPads"
		shown.multimesh = pads
		shown.material_override = pad_mat
		_undercarriage.add_child(shown)
		pad.free()
		_track_pads.append(pads)
		_place_pads(side)

		# Drive sprocket at the back, idler at the front, rollers between.
		for end: float in [1.0, -1.0]:
			var hub := _track_wheel(side, Vector3(x, r, end * half), inside)
			var rim := inside * (0.86 if end > 0.0 else 0.97)
			Rig.cyl(hub, rim, track_width * 0.42, Vector3.ZERO, _mats.worn, true, 24)
			Rig.cyl(hub, inside * 0.55, track_width * 0.8, Vector3.ZERO, _mats.dark)
			Rig.cyl(hub, inside * 0.3, track_width * 0.9, Vector3.ZERO, _mats.steel)
			for k in 8:
				var a := TAU * k / 8.0
				var spot := Vector3(0.0, cos(a), sin(a))
				Rig.cyl(hub, inside * 0.06, track_width * 0.84, spot * inside * 0.43, _mats.steel, true, 6)
			if end > 0.0:
				for k in 13:
					var a := TAU * k / 13.0
					var tooth := Rig.block(hub, Vector3(track_width * 0.3, inside * 0.24, inside * 0.2),
							Vector3(0.0, cos(a), sin(a)) * inside * 0.87, _mats.worn)
					tooth.rotation.x = a
		var rollers := 6 if steel_tracks else 4
		var rr := inside * 0.36
		for k in rollers:
			var z := lerpf(-1.0, 1.0, k / (rollers - 1.0)) * (half - inside * 1.25)
			var roller := _track_wheel(side, Vector3(x, r - inside + rr, z), rr)
			Rig.cyl(roller, rr, track_width * 0.7, Vector3.ZERO, _mats.worn)
			Rig.cyl(roller, rr * 0.45, track_width * 0.8, Vector3.ZERO, _mats.steel, true, 8)
		var top := _track_wheel(side, Vector3(x, r + inside - rr * 0.8, 0.0), rr * 0.8)
		Rig.cyl(top, rr * 0.8, track_width * 0.6, Vector3.ZERO, _mats.worn)

		# Side frame the wheels are carried on.
		var e := half - inside * 0.45
		var f := half - inside * 1.0
		Rig.plate(_undercarriage, PackedVector2Array([Vector2(-e, r - inside * 0.2), Vector2(-f, r - inside * 0.42),
				Vector2(f, r - inside * 0.42), Vector2(e, r - inside * 0.2), Vector2(e, r + inside * 0.2),
				Vector2(f, r + inside * 0.5), Vector2(-f, r + inside * 0.5), Vector2(-e, r + inside * 0.2)]),
				track_width * 0.62, x, _mats.dark, 0.012 * u)
	# Car body between the tracks, with the slewing ring on it.
	var gap := track_gauge - track_width * 0.55
	for z: float in [-1.0, 1.0]:
		Rig.block(_undercarriage, Vector3(gap, 0.13 * u, 0.2 * u), Vector3(0.0, track_height * 0.56, z * track_length * 0.17), _mats.dark)
	Rig.cyl(_undercarriage, 0.3 * u, 0.2 * u, Vector3(0.0, track_height * 0.64, 0.0), _mats.dark, false, 28)
	Rig.cyl(_undercarriage, 0.33 * u, 0.1 * u, Vector3(0.0, track_height + 0.04 * u, 0.0), _mats.steel, false, 32)
	_solid(_undercarriage, Vector3(track_gauge + track_width, track_height, track_length),
			Vector3(0.0, track_height * 0.5, 0.0))


func _track_wheel(side: int, pos: Vector3, radius: float) -> Node3D:
	var n := Node3D.new()
	n.position = pos
	_undercarriage.add_child(n)
	_track_wheels[side].append([n, radius])
	return n


## Dozer blade at the front, on two push arms with a ram between them.
func _build_blade() -> void:
	_blade = Node3D.new()
	_blade.name = "Blade"
	_blade.position = Vector3(0.0, blade_height, -track_length * 0.5 - 0.22)
	_undercarriage.add_child(_blade)
	_solid(_blade, Vector3(blade_width, 0.32, 0.1), Vector3(0.0, 0.16, 0.0))
	# Hollow-faced mouldboard with a bolted-on cutting edge between its end
	# plates.
	var face := Rig.bend(Vector2(-0.045, 0.03), Vector2(0.05, 0.14), Vector2(-0.035, 0.32), 8)
	var back := PackedVector2Array()
	for p in face:
		back.append(p + Vector2(0.022, 0.0))
	Rig.add(_blade, Rig.band_mesh(back, face, blade_width), Vector3.ZERO, _mats.paint)
	Rig.plate(_blade, PackedVector2Array([Vector2(-0.062, 0.0), Vector2(-0.045, 0.0), Vector2(-0.012, 0.07), Vector2(-0.03, 0.075)]),
			blade_width - 0.034, 0.0, _mats.steel)
	Rig.block(_blade, Vector3(blade_width * 0.96, 0.05, 0.05), Vector3(0.0, 0.29, 0.005), _mats.paint)
	Rig.block(_blade, Vector3(blade_width * 0.96, 0.05, 0.06), Vector3(0.0, 0.1, 0.03), _mats.paint)
	for s in [-1.0, 1.0]:
		Rig.plate(_blade, PackedVector2Array([Vector2(-0.05, 0.02), Vector2(0.0, 0.02), Vector2(0.03, 0.12), Vector2(0.025, 0.25),
				Vector2(-0.01, 0.32), Vector2(-0.04, 0.32), Vector2(0.0, 0.17)]), 0.02, s * (blade_width * 0.5 - 0.01), _mats.paint)
		Rig.plate(_blade, PackedVector2Array([Vector2(0.016, 0.08), Vector2(0.1, 0.1), Vector2(0.1, 0.18), Vector2(0.016, 0.24)]),
				0.09, s * 0.25, _mats.paint, 0.01)
	Rig.plate(_blade, PackedVector2Array([Vector2(0.016, 0.18), Vector2(0.1, 0.24), Vector2(0.1, 0.29), Vector2(0.0, 0.31)]),
			0.07, 0.0, _mats.paint, 0.01)
	_blade_arms = Node3D.new()
	_blade_arms.name = "BladeArms"
	_blade_arms.position = Vector3(0.0, 0.17, -track_length * 0.5 + 0.35)
	_undercarriage.add_child(_blade_arms)
	var reach := absf(_blade.position.z + BLADE_LUG.z - _blade_arms.position.z)
	for s in [-1.0, 1.0]:
		Rig.block(_blade_arms, Vector3(0.055, 0.08, reach), Vector3(s * 0.25, 0.0, -reach * 0.5), _mats.paint)
		Rig.cyl(_blade_arms, 0.035, 0.1, Vector3(s * 0.25, 0.0, 0.0), _mats.steel)
	Rig.block(_blade_arms, Vector3(0.5, 0.05, 0.05), Vector3(0.0, 0.0, -reach * 0.72), _mats.paint)
	# Carrier the arms and the ram are pinned to.
	Rig.block(_undercarriage, Vector3(0.62, 0.12, 0.22), Vector3(0.0, 0.18, -track_length * 0.5 + 0.44), _mats.dark)
	Rig.plate(_undercarriage, PackedVector2Array([Vector2(-0.52, 0.2), Vector2(-0.3, 0.2), Vector2(-0.3, 0.34), Vector2(-0.5, 0.34)]),
			0.07, 0.0, _mats.dark, 0.01)
	_add_ram(_undercarriage, Vector3(0.0, 0.31, -track_length * 0.5 + 0.33), _blade, Vector3(0.0, 0.265, 0.1), 0.032)


## Compact machine: everything on a short round-tailed deck, and the arm on a
## swing post in front of it. Returns the boom's pivot.
func _build_mini_house(u: float) -> Vector3:
	var base_h := house_height * 0.55
	var hw := house_width * 0.5
	var front := -house_length * 0.5 + 0.05 * u
	var round_z := 0.45 * u
	var tail := 0.42 * u  # depth of the round part
	var plan := func(inset: float, z0: float, z1: float) -> PackedVector2Array:
		# Straight sides from z0, and the round tail from z1 on.
		var w := hw - inset
		var c := 0.05 * u
		var out := PackedVector2Array([Vector2(-w, z0 + c), Vector2(-w + c, z0), Vector2(w - c, z0), Vector2(w, z0 + c)])
		for k in 15:
			var a := PI * k / 14.0
			out.append(Vector2(cos(a) * w, z1 + sin(a) * (tail - inset)))
		return out
	Rig.slab(_house, plan.call(0.03 * u, front + 0.02 * u, round_z), 0.0, 0.08 * u, _mats.dark)
	Rig.slab(_house, plan.call(0.0, front, round_z), 0.07 * u, base_h - 0.07 * u, _mats.paint, 0.015 * u)
	# Counterweight wrapped round the tail, engine cover on top of it.
	Rig.slab(_house, plan.call(-0.012 * u, 0.36 * u, 0.45 * u), 0.05 * u, 0.33 * u, _mats.dark, 0.02 * u)
	Rig.slab(_house, plan.call(0.03 * u, 0.36 * u, 0.45 * u), 0.37 * u, 0.29 * u, _mats.paint, 0.035 * u)
	for k in 4:
		Rig.block(_house, Vector3(0.3, 0.012, 0.012) * u, Vector3(0.0, (0.45 + k * 0.035) * u, 0.45 * u + tail - 0.028 * u), _mats.dark)
	# Tank and controls cover beside the cab.
	Rig.block(_house, Vector3(0.47, 0.24, 0.72) * u, Vector3(0.325 * u, base_h + 0.1 * u, 0.02 * u), _mats.paint, 0.04 * u)
	Rig.cyl(_house, 0.035 * u, 0.04 * u, Vector3(0.44 * u, base_h + 0.235 * u, -0.2 * u), _mats.dark, false)
	Rig.block(_house, Vector3(0.006, 0.1, 0.4) * u, Vector3(hw - 0.013 * u, base_h + 0.1 * u, 0.05 * u), _mats.dark)
	Rig.cyl(_house, 0.025 * u, 0.22 * u, Vector3(0.4 * u, 0.74 * u, 0.62 * u), _mats.worn, false)

	# Cab on the left.
	var cab_w := house_width * 0.48
	var cab_x := -house_width * 0.245
	var cab_z := -0.04 * u
	var floor_y := base_h
	var top := base_h + cab_height
	Rig.cab(_house, PackedVector2Array([Vector2(-0.5 * u, floor_y), Vector2(-0.4 * u, top), Vector2(0.33 * u, top), Vector2(0.36 * u, floor_y)]),
			cab_x, cab_w, 0.04 * u, Vector3(floor_y + 0.05 * u, floor_y + 0.3 * u, 0.68 * u), _mats)
	_operator_station(Vector3(cab_x, floor_y, cab_z + 0.12 * u), 0.2 * u, 0.72 * u)
	_cab_eye = Node3D.new()
	_cab_eye.name = "CabEye"
	_cab_eye.position = Vector3(cab_x, base_h + cab_height * 0.8, cab_z + 0.05 * u)
	_house.add_child(_cab_eye)
	_solid(_house, Vector3(house_width, base_h + 0.25 * u, round_z + tail - front),
			Vector3(0.0, (base_h + 0.25 * u) * 0.5, (round_z + tail + front) * 0.5))
	_solid(_house, Vector3(cab_w, cab_height, 0.86 * u), Vector3(cab_x, base_h + cab_height * 0.5, -0.07 * u))

	# Swing post: hinge lugs on the deck, and a forked casting for the boom.
	var pivot := Vector3(house_width * 0.08, base_h + 0.12 * u, -house_length * 0.5 - 0.12 * u)
	var px := pivot.x
	var hinge_z := front - 0.09 * u
	for y: float in [0.1, 0.27]:
		Rig.slab(_house, PackedVector2Array([Vector2(px - 0.1 * u, front + 0.02 * u), Vector2(px - 0.06 * u, hinge_z - 0.05 * u),
				Vector2(px + 0.06 * u, hinge_z - 0.05 * u), Vector2(px + 0.1 * u, front + 0.02 * u)]), y * u, 0.05 * u, _mats.dark, 0.008 * u)
	Rig.cyl(_house, 0.03 * u, 0.36 * u, Vector3(px, 0.21 * u, hinge_z), _mats.steel, false)
	Rig.block(_house, Vector3(0.12, 0.11, 0.1) * u, Vector3(px, 0.21 * u, hinge_z - 0.01 * u), _mats.dark)
	var o := Vector2(pivot.z, pivot.y)
	for s in [-1.0, 1.0]:
		Rig.plate(_house, PackedVector2Array([o + Vector2(0.09, -0.27) * u, o + Vector2(0.09, -0.16) * u, o + Vector2(0.055, 0.03) * u,
				o + Vector2(0.03, 0.065) * u, o + Vector2(-0.03, 0.065) * u, o + Vector2(-0.065, 0.02) * u,
				o + Vector2(-0.15, -0.2) * u, o + Vector2(-0.13, -0.27) * u]), 0.028 * u, px + s * 0.077 * u, _mats.dark, 0.006 * u)
	Rig.pin(_house, pivot, 0.03 * u, 0.2 * u, _mats)
	Rig.pin(_house, pivot + BOOM_RAM_FOOT * u, 0.02 * u, 0.2 * u, _mats)
	return pivot


## Full-size machine: cab forward on the left, tanks on the right, the boom
## between them, engine and counterweight behind. Returns the boom's pivot.
func _build_large_house(u: float) -> Vector3:
	var base_h := house_height * 0.55
	var hw := house_width * 0.5
	var front := -1.75
	var tail := 2.2
	Rig.block(_house, Vector3(house_width - 0.1, 0.24, 3.5), Vector3(0.0, 0.14, -0.05), _mats.dark, 0.02)
	# Walkways either side of the boom's mounting, and the boxes on them.
	for s in [-1.0, 1.0]:
		Rig.block(_house, Vector3(0.95, 0.42, 3.3), Vector3(s * (hw - 0.475), 0.45, -0.05), _mats.paint, 0.03)
	Rig.block(_house, Vector3(0.84, 0.72, 1.5), Vector3(0.96, base_h + 0.35, -0.55), _mats.paint, 0.06)
	Rig.block(_house, Vector3(0.84, 0.34, 0.5), Vector3(0.96, base_h + 0.16, -1.42), _mats.paint, 0.05)
	Rig.cyl(_house, 0.08, 0.08, Vector3(1.1, base_h + 0.74, -0.8), _mats.dark, false)
	Rig.block(_house, Vector3(0.86, 0.03, 0.4), Vector3(0.96, base_h + 0.34, -1.42), _mats.dark)
	# Engine bay with louvred doors.
	Rig.block(_house, Vector3(house_width - 0.08, 0.92, 1.5), Vector3(0.0, base_h + 0.4, 0.95), _mats.paint, 0.07)
	Rig.block(_house, Vector3(1.5, 0.12, 1.0), Vector3(0.1, base_h + 0.9, 0.9), _mats.paint, 0.04)
	for s in [-1.0, 1.0]:
		for k in 7:
			Rig.block(_house, Vector3(0.02, 0.035, 0.6), Vector3(s * (hw - 0.034), base_h + 0.2 + k * 0.07, 0.75), _mats.dark, 0.0)
	Rig.cyl(_house, 0.07, 0.5, Vector3(0.75, base_h + 1.1, 0.75), _mats.worn, false)
	# Counterweight.
	var cw := PackedVector2Array([Vector2(-hw - 0.012, 1.5), Vector2(hw + 0.012, 1.5), Vector2(hw + 0.012, 1.8)])
	for k in 9:
		var a := PI * (k + 0.5) / 9.0
		cw.append(Vector2(cos(a) * hw * 0.99, 1.85 + pow(sin(a), 0.6) * (tail - 1.85)))
	cw.append(Vector2(-hw - 0.012, 1.8))
	Rig.slab(_house, cw, 0.1, 1.36, _mats.dark, 0.05)
	for s in [-1.0, 1.0]:
		Rig.lamp(_house, Vector3(s * 1.0, 1.05, tail - 0.1), 0.14, _mats, true)

	# Cab.
	var cab_w := 1.2
	var cab_x := -0.76
	var floor_y := base_h + 0.02
	var top := base_h + cab_height
	Rig.cab(_house, PackedVector2Array([Vector2(-1.76, floor_y + 0.1), Vector2(-1.55, top), Vector2(0.02, top), Vector2(0.06, floor_y)]),
			cab_x, cab_w, 0.075, Vector3(floor_y + 0.25, floor_y + 0.55, floor_y + 0.75), _mats)
	_operator_station(Vector3(cab_x, floor_y, -0.55), 0.38, 1.25)
	_cab_eye = Node3D.new()
	_cab_eye.name = "CabEye"
	_cab_eye.position = Vector3(cab_x, base_h + cab_height * 0.8, -0.6)
	_house.add_child(_cab_eye)
	# Mirror, handrails and steps.
	Rig.rod(_house, Vector3(cab_x - 0.6, top - 0.5, -1.6), Vector3(cab_x - 0.72, top - 0.55, -1.78), 0.015, _mats.dark)
	Rig.block(_house, Vector3(0.18, 0.3, 0.04), Vector3(cab_x - 0.76, top - 0.6, -1.8), _mats.dark)
	for z: float in [-1.6, -1.2]:
		Rig.rod(_house, Vector3(1.34, base_h + 0.3, z), Vector3(1.34, base_h + 1.15, z), 0.018, _mats.dark)
	Rig.rod(_house, Vector3(1.34, base_h + 1.15, -1.6), Vector3(1.34, base_h + 1.15, 0.1), 0.018, _mats.dark)
	Rig.rod(_house, Vector3(1.34, base_h + 0.65, 0.1), Vector3(1.34, base_h + 1.15, 0.1), 0.018, _mats.dark)
	_solid(_house, Vector3(house_width, base_h + 0.9, 3.95), Vector3(0.0, (base_h + 0.9) * 0.5, 0.22))
	_solid(_house, Vector3(cab_w, cab_height, 1.8), Vector3(cab_x, base_h + cab_height * 0.5, -0.86))

	# Boom foot: two plates standing on the deck, with the boom between them.
	var pivot := Vector3(house_width * 0.08, base_h + 0.12 * u, -house_length * 0.5 - 0.12 * u)
	var o := Vector2(pivot.z, pivot.y)
	for s in [-1.0, 1.0]:
		var plate := PackedVector2Array([Vector2(-0.6, 0.1), Vector2(-0.6, 0.55), Vector2(-1.35, 1.05)])
		plate.append_array(Rig.arc(o, 0.2, deg_to_rad(60.0), deg_to_rad(200.0), 6))
		plate.append_array(PackedVector2Array([Vector2(front - 0.12, 0.6), Vector2(front - 0.1, 0.1)]))
		Rig.plate(_house, plate, 0.05, pivot.x + s * 0.235, _mats.paint, 0.01)
	var foot := pivot + BOOM_RAM_FOOT * u
	Rig.plate(_house, PackedVector2Array([Vector2(-1.5, 0.08), Vector2(-1.5, 0.5), Vector2(-1.85, 0.48), Vector2(foot.z - 0.1, foot.y + 0.08),
			Vector2(foot.z - 0.1, foot.y - 0.1), Vector2(-1.9, 0.08)]), 0.49, pivot.x, _mats.dark, 0.02)
	Rig.pin(_house, pivot, 0.085, 0.62, _mats)
	Rig.pin(_house, foot, 0.06, 1.0, _mats)
	return pivot


## Seat, consoles with joysticks, travel levers. [param pos] is on the floor
## under the seat; [param width] is the room between the cab's sides.
func _operator_station(pos: Vector3, seat_h: float, scale_k: float) -> void:
	var k := minf(scale_k, 1.05)
	Rig.seat(_house, pos, seat_h, _mats, k * 0.92)
	for s in [-1.0, 1.0]:
		Rig.block(_house, Vector3(0.08 * k, seat_h + 0.12 * k, 0.36 * k), pos + Vector3(s * 0.29 * k, (seat_h + 0.12 * k) * 0.5, -0.12 * k), _mats.dark)
		Rig.stick(_house, pos + Vector3(s * 0.29 * k, seat_h + 0.12 * k, -0.24 * k), 0.15 * k, _mats)
		Rig.stick(_house, pos + Vector3(s * 0.07 * k, 0.0, -0.44 * k), 0.42 * k, _mats)


## Boom, stick, bucket, and the rams that move them.
func _build_arm(u: float, pivot: Vector3) -> void:
	var paint_m: Material = _mats.paint
	var L := boom_length
	_boom = Node3D.new()
	_boom.name = "Boom"
	_boom.position = pivot
	_house.add_child(_boom)
	# A box section cranked upward in the middle, deepest there.
	var rise := tan(deg_to_rad(18.0))
	var line := PackedVector2Array([Vector2.ZERO, Vector2(-0.2 * L, 0.2 * L * rise)])
	line.append_array(Rig.bend(Vector2(-0.38 * L, 0.38 * L * rise), Vector2(-0.55 * L, 0.55 * L * rise), Vector2(-0.76 * L, 0.24 / 0.45 * 0.55 * L * rise), 7))
	line.append(Vector2(-L, 0.0))
	var half := PackedFloat32Array()
	for p in line:
		var t := absf(p.x) / L
		half.append((0.058 + 0.052 * sin(PI * pow(t, 0.9))) * u)
	var boom_w := (0.15 if preset == Preset.LARGE else 0.11) * u
	Rig.spar(_boom, line, half, boom_w, 0.0, paint_m)
	Rig.pin(_boom, Vector3.ZERO, 0.028 * u, boom_w * 1.05, _mats)
	var seg1_len := L * 0.55 / cos(deg_to_rad(18.0))
	var seg1 := Basis(Vector3.RIGHT, deg_to_rad(18.0))
	_solid(_boom, Vector3(0.14 * u, 0.16 * u, seg1_len), seg1 * Vector3(0.0, 0.0, -seg1_len * 0.5), true, seg1)
	var knee := seg1 * Vector3(0.0, 0.0, -seg1_len)
	var tip := Vector3(0.0, 0.0, -L)
	_solid(_boom, Vector3(0.13 * u, 0.15 * u, knee.distance_to(tip)), (knee + tip) * 0.5, true, Basis.looking_at(tip - knee, Vector3.UP))
	Rig.lamp(_boom, Vector3(boom_w * 0.5 + 0.03 * u, 0.4 * L * rise, -0.42 * L), 0.06 * u, _mats)

	_stick = Node3D.new()
	_stick.name = "Stick"
	_stick.position = tip
	_boom.add_child(_stick)
	_bucket = Node3D.new()
	_bucket.name = "Bucket"
	_bucket.position = Vector3(0.0, 0.0, -stick_length)
	_stick.add_child(_bucket)
	var stick_w := 0.1 * u
	var horn := _dress_stick(_stick, _bucket, stick_length, bucket_length, stick_w, boom_w, u)
	_build_bucket(stick_w)
	_solid(_stick, Vector3(0.11 * u, 0.13 * u, stick_length + 0.2 * u),
			Vector3(0.0, 0.0, -stick_length * 0.5 + 0.1 * u), true, Basis.IDENTITY, true)
	_solid(_bucket, Vector3(bucket_width, bucket_length * 0.55, bucket_length),
			Vector3(0.0, bucket_length * 0.275, -bucket_length * 0.5), true, Basis.IDENTITY, true)

	# Boom rams: one under a mini's boom, one either side of a big one's.
	var foot := pivot + BOOM_RAM_FOOT * u
	if preset == Preset.LARGE:
		var lug := Vector3(0.0, 0.4 * L * rise, -0.42 * L)
		Rig.pin(_boom, lug, 0.06, 1.0, _mats)
		for s in [-1.0, 1.0]:
			var x := Vector3(s * 0.385, 0.0, 0.0)
			_add_ram(_house, foot + x, _boom, lug + x, 0.105)
	else:
		var lug := Vector3(0.0, 0.1 * u, -0.78 * u)
		Rig.lugs(_boom, lug, -0.07 * u, 0.075 * u, 0.018 * u, paint_m, _mats)
		_add_ram(_house, foot, _boom, lug, 0.034 * u)
	# Stick ram along the top of the boom.
	var base := Vector3(0.0, 0.42 * u + (L - 1.85 * u) * 0.17, -0.47 * L)
	Rig.lugs(_boom, base, 0.1 * u, 0.08 * u, 0.018 * u, paint_m, _mats)
	_add_ram(_boom, base, _stick, horn, 0.036 * u)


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


func _build_bucket(stick_w: float) -> void:
	Rig.digging_bucket(_bucket, _bucket_profile(), bucket_length, bucket_width, 4 if bucket_width < 0.8 else 5, stick_w, _mats)
	# Load of soil inside the bucket, shaped to the inside of the shell
	# (see _load_shape), rebuilt as the fill changes.
	_load_mesh = MeshInstance3D.new()
	_load_mesh.material_override = SoilLook.load_material()
	_load_mesh.set_meta("keep", true)
	_load_mesh.visible = false
	_bucket.add_child(_load_mesh)
