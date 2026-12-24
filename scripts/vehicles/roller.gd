class_name Roller
extends Machine
## A single-drum vibratory roller: a smooth steel drum at the front, rubber
## tyres at the back, articulated steering in the middle. Rolling loose fill
## compacts it, so it carries machines without rutting and stands at a much
## steeper angle (see [member DigTerrain.compaction]). Vibration (V) makes
## each pass count for a lot more.
##
## W / S throttle, A / D steer, V vibration on / off.

@export_group("Dimensions (m)")
@export var drum_radius := 0.65
@export var drum_width := 1.7
@export var wheelbase := 2.6
@export var tyre_radius := 0.7

@export_group("Performance")
@export var max_speed := 2.5          ## m/s: rollers work at walking pace
@export var acceleration := 1.2
@export var max_steer_deg := 38.0
@export var steer_rate_deg := 45.0
## Compaction per pass with the drum vibrating / static (GUESSES).
@export var vibrating_compaction := 0.5
@export var static_compaction := 0.2
## Share of over-pressed fill the smooth drum shoves aside (the rest is
## squeezed in place).
@export var drum_displace := 0.1

var vibrating := false
var speed := 0.0
var steer := 0.0

var _drum: Node3D
var _drum_spin: Node3D
var _tyres: Array[Node3D] = []
var _front_frame: Node3D
var _drum_tread: GroundMarks.Tread
var _drum_phase := 0.0
var _tyre_phase := 0.0
var _shake := 0.0


func _ready() -> void:
	super()
	if display_name == "Machine":
		display_name = "Roller"
	voice = EngineVoice.roller()
	_foot_half_length = wheelbase * 0.5
	_foot_half_width = drum_width * 0.5
	max_climb_deg = 25.0
	wheeled = true
	operating_mass = 7000.0
	compaction_per_pass = static_compaction
	_build_rig()
	Machine.merge_static_meshes(self)
	_fit_rams([[["steer", -max_steer_deg, max_steer_deg]]])
	_follow_ground(1.0)
	_initialised = true


func _contacts() -> Array:
	# The drum bears on a strip across its width; split it into overlapping
	# discs. The tyres knead a little too.
	var out := []
	var n := 4
	var r := drum_width / (n * 2.0) * 1.25
	for k in n:
		var x := -drum_width * 0.5 + drum_width * (k + 0.5) / n
		out.append([Vector3(x, 0.0, -wheelbase * 0.5), r, 1, drum_displace])
	for side in [-1.0, 1.0]:
		out.append([Vector3(side * 0.6, 0.0, wheelbase * 0.5), 0.25, 3])
	return out


func get_focus_point() -> Vector3:
	return global_position + global_basis.y * 1.5


func status_text() -> String:
	return "Vibration %s  %.1f km/h" % ["ON" if vibrating else "off", absf(speed * 3.6)]


func _pose_names() -> Array[StringName]:
	return [&"steer", &"speed", &"vibrating"]


func control_layout() -> Array[Dictionary]:
	return [travel_layout("Drive"), {"title": "Drum", "up": ["swap_seat", "vibrate"]}]


func help_text() -> String:
	return """Drive       W / S throttle / brake-reverse   A / D steer
V           vibration on / off (compacts much faster)
Tip: roll loose fill in overlapping passes; compacted fill doesn't rut and
     holds a steeper bank. Darker soil = more compacted.
Gamepad: RT go, LT brake / reverse, left stick or D-pad steer"""


func _unhandled_input(event: InputEvent) -> void:
	if can_operate() and event.is_action_pressed("swap_seat"):
		vibrating = not vibrating


func _physics_process(delta: float) -> void:
	_begin_frame()
	var throttle := 0.0
	var steer_in := 0.0
	if can_operate():
		throttle = Controls.wheeled_throttle()
		steer_in = Controls.wheeled_steer()
	compaction_per_pass = vibrating_compaction if vibrating else static_compaction
	steer = move_toward(steer, steer_in * max_steer_deg, steer_rate_deg * delta)
	var target := throttle * max_speed
	var rate := acceleration * (1.5 if throttle == 0.0 else 1.0)
	speed = move_toward(speed, target, rate * delta)
	var blend := clampf(delta * 8.0, 0.0, 1.0)
	_to_ground(blend)
	if absf(speed) < 0.01:
		speed = 0.0
		_follow_ground(blend)
	else:
		var yaw := _yaw + speed * tan(deg_to_rad(steer)) / wheelbase * delta
		var fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))
		if not _try_move(global_position + fwd * speed * delta, yaw, blend):
			speed = 0.0
	_drum_phase += speed * delta
	if speed != 0.0:
		_roll_noise(speed, speed)
	_drum_spin.rotation.x = -_drum_phase / drum_radius
	for t in _tyres:
		t.rotation.x = -_drum_phase / tyre_radius
	_pose_arm()
	_update_rams()
	# The drum visibly buzzes when vibrating.
	_shake = move_toward(_shake, 1.0 if vibrating else 0.0, delta * 3.0)
	_drum.position.y = drum_radius + sin(Time.get_ticks_msec() * 0.25) * 0.006 * _shake
	drum_shake = _shake
	_set_hydraulics([0.35 * _shake], 0, absf(throttle), 1.0)
	engine_load = clampf(engine_load + 0.3 * _shake, 0.0, 1.0)
	_update_stability(delta)
	_end_frame(delta)


## A heavy drum at the front, engine and cab at the back (GUESSES).
func _mass_points() -> Array:
	var hb := wheelbase * 0.5
	return [
		[Vector3(0.0, drum_radius, -hb), operating_mass * 0.45],
		[Vector3(0.0, 1.3, hb * 0.6), operating_mass * 0.55],
	]


func _support_polygon() -> PackedVector2Array:
	var hb := wheelbase * 0.5
	var w := drum_width * 0.5
	return PackedVector2Array([Vector2(-w, -hb), Vector2(w, -hb), Vector2(0.9, hb), Vector2(-0.9, hb)])


func _pose_arm() -> void:
	_front_frame.rotation.y = deg_to_rad(steer) * 0.5
	_drum_tread.at = _front_frame.transform * Vector3(_drum.position.x, 0.0, _drum.position.z)


func _build_rig() -> void:
	_mats = Rig.materials(paint, trim)
	var hb := wheelbase * 0.5
	var joint_z := -0.2

	# Front frame + drum (steers about the articulation joint).
	_front_frame = Node3D.new()
	_front_frame.position = Vector3(0.0, 0.0, joint_z)
	add_child(_front_frame)
	var axle_z := -hb - joint_z
	_drum = Node3D.new()
	_drum.position = Vector3(0.0, drum_radius, axle_z)
	_front_frame.add_child(_drum)
	_drum_spin = Node3D.new()
	_drum.add_child(_drum_spin)
	_drum_tread = GroundMarks.Tread.new(GroundMarks.Kind.DRUM, Vector3(0.0, 0.0, -hb), drum_width, 1.0, 0.9)
	_treads.append(_drum_tread)
	var h := drum_width * 0.5
	var r := drum_radius
	Rig.add(_drum_spin, Rig.lathe_mesh(PackedVector2Array([Vector2(-h + 0.16, 0.0), Vector2(-h + 0.16, r - 0.05), Vector2(-h, r - 0.04),
			Vector2(-h, r - 0.012), Vector2(-h + 0.012, r), Vector2(h - 0.012, r), Vector2(h, r - 0.012), Vector2(h, r - 0.04),
			Vector2(h - 0.16, r - 0.05), Vector2(h - 0.16, 0.0)]), 56), Vector3.ZERO, _mats.steel)
	for s in [-1.0, 1.0]:
		Rig.cyl(_drum_spin, 0.24, 0.12, Vector3(s * (h - 0.12), 0.0, 0.0), _mats.dark)
		for k in 6:   # webs and bolts, so you can see it turn
			var a := TAU * k / 6.0
			var web := Rig.block(_drum_spin, Vector3(0.08, 0.38, 0.05), Vector3(s * (h - 0.13), cos(a) * 0.41, sin(a) * 0.41), _mats.dark)
			web.rotation.x = a
	# Frame round the drum, open on top.
	for s in [-1.0, 1.0]:
		var x: float = s * (h + 0.1)
		Rig.plate(_front_frame, PackedVector2Array([Vector2(axle_z - 0.86, r - 0.02), Vector2(axle_z - 0.2, r - 0.17), Vector2(axle_z + 0.2, r - 0.17),
				Vector2(axle_z + 0.86, r - 0.08), Vector2(axle_z + 0.86, r + 0.22), Vector2(axle_z - 0.86, r + 0.22)]), 0.1, x, _mats.paint, 0.02)
		Rig.cyl(_front_frame, 0.15, 0.16, Vector3(s * (h + 0.03), r, axle_z), _mats.dark)
		Rig.cyl(_front_frame, 0.1, 0.06, Vector3(s * (h + 0.17), r, axle_z), _mats.dark)
		Rig.lamp(_front_frame, Vector3(s * 0.72, r + 0.3, axle_z - 0.8), 0.14, _mats)
	for z: float in [-0.8, 0.8]:
		Rig.block(_front_frame, Vector3(drum_width + 0.3, 0.28, 0.13), Vector3(0.0, r + 0.08, axle_z + z), _mats.paint, 0.02)
		Rig.block(_front_frame, Vector3(drum_width, 0.05, 0.12), Vector3(0.0, r - 0.02, axle_z + z * 0.88), _mats.dark)  # scraper
	Rig.slab(_front_frame, PackedVector2Array([Vector2(-0.5, axle_z + 0.84), Vector2(0.5, axle_z + 0.84), Vector2(0.14, 0.08), Vector2(-0.14, 0.08)]),
			r - 0.08, 0.3, _mats.dark, 0.02)
	Rig.cyl(self, 0.06, 0.62, Vector3(0.0, 0.72, joint_z), _mats.steel, false)

	solid_reach = wheelbase + 1.5
	_solid(_front_frame, Vector3(drum_width + 0.32, drum_radius * 2.0 + 0.1, drum_radius * 2.0 + 0.45),
			Vector3(0.0, drum_radius + 0.05, axle_z))
	_solid(self, Vector3(2.05, 2.0, tyre_radius * 2.0 + 0.2), Vector3(0.0, 1.0, hb))
	_solid(self, Vector3(1.7, 1.75, 1.5), Vector3(0.0, 2.05, hb - 0.95))

	# Rear frame, gripping the joint above and below.
	for y: float in [0.5, 0.96]:
		Rig.slab(self, PackedVector2Array([Vector2(-0.13, joint_z - 0.1), Vector2(0.13, joint_z - 0.1), Vector2(0.36, joint_z + 0.42), Vector2(-0.36, joint_z + 0.42)]),
				y - 0.045, 0.09, _mats.dark, 0.015)
	Rig.block(self, Vector3(0.84, 0.62, 1.95), Vector3(0.0, 0.78, 1.15), _mats.dark, 0.03)
	Rig.block(self, Vector3(0.88, 0.4, 2.1), Vector3(0.0, 1.24, 0.95), _mats.dark, 0.03)
	Rig.cyl(self, 0.12, 1.2, Vector3(0.0, tyre_radius, hb), _mats.dark)
	for side in [-1.0, 1.0]:
		var spin := Node3D.new()
		spin.position = Vector3(side * 0.75, tyre_radius, hb)
		add_child(spin)
		Rig.wheel(spin, tyre_radius, 0.52, side, _mats, _mats.paint, 18)
		_tyres.append(spin)
		_treads.append(GroundMarks.Tread.new(GroundMarks.Kind.TYRE, Vector3(side * 0.75, 0.0, hb), 0.52,
				TAU * tyre_radius / 18, 0.8))
		# Steering ram.
		var base := Vector3(side * 0.5, 0.74, 0.42)
		var lug := Vector3(side * 0.55, 0.74, -0.33)
		Rig.block(self, Vector3(0.14, 0.12, 0.12), base + Vector3(-side * 0.05, 0.0, 0.05), _mats.dark)
		Rig.block(_front_frame, Vector3(0.1, 0.12, 0.2), lug + Vector3(0.0, 0.0, -0.1), _mats.dark)
		_add_ram(self, base, _front_frame, lug, 0.035)
	# Engine cover, sloping away behind.
	var cover := PackedVector2Array([Vector2(1.04, 1.42), Vector2(1.04, 2.02)])
	cover.append_array(Rig.bend(Vector2(1.7, 1.95), Vector2(2.1, 1.9), Vector2(2.12, 1.6), 5))
	cover.append(Vector2(2.1, 1.42))
	Rig.plate(self, cover, 1.5, 0.0, _mats.paint, 0.05)
	for k in 5:
		Rig.block(self, Vector3(1.0, 0.025, 0.03), Vector3(0.0, 1.5 + k * 0.055, 2.115), _mats.dark, 0.0)
		for s in [-1.0, 1.0]:
			Rig.block(self, Vector3(0.02, 0.03, 0.55), Vector3(s * 0.745, 1.6 + k * 0.06, 1.5), _mats.dark, 0.0)
	Rig.block(self, Vector3(1.7, 0.42, 0.16), Vector3(0.0, 1.2, 2.13), _mats.dark, 0.03)
	for s in [-1.0, 1.0]:
		Rig.lamp(self, Vector3(s * 0.68, 1.28, 2.2), 0.13, _mats, true)
	Rig.cyl(self, 0.045, 0.5, Vector3(0.5, 2.15, 1.45), _mats.worn, false)

	# Cab on a platform ahead of the engine.
	var cab_z := hb - 0.95
	var floor_y := 1.47
	Rig.block(self, Vector3(1.66, 0.09, 1.44), Vector3(0.0, floor_y - 0.045, cab_z), _mats.dark)
	Rig.cab(self, PackedVector2Array([Vector2(cab_z - 0.7, floor_y), Vector2(cab_z - 0.6, 2.87), Vector2(cab_z + 0.62, 2.87), Vector2(cab_z + 0.66, floor_y)]),
			0.0, 1.58, 0.065, Vector3(floor_y + 0.05, floor_y + 0.32, 2.04), _mats)
	Rig.seat(self, Vector3(0.0, floor_y, cab_z + 0.2), 0.36, _mats)
	Rig.steering(self, Vector3(0.0, floor_y, cab_z - 0.5), Vector3(0.0, floor_y + 0.62, cab_z - 0.32), 0.18, _mats)
	for s in [-1.0, 1.0]:
		for k in 3:
			Rig.block(self, Vector3(0.24, 0.03, 0.26), Vector3(s * 0.6, 0.62 + k * 0.27, cab_z - 0.13), _mats.dark)
		for z: float in [-0.27, 0.01]:
			Rig.block(self, Vector3(0.24, 0.86, 0.025), Vector3(s * 0.6, 1.0, cab_z + z), _mats.dark)
	_cab_eye = Node3D.new()
	_cab_eye.name = "CabEye"
	_cab_eye.position = Vector3(0.0, 2.45, cab_z + 0.1)
	add_child(_cab_eye)
