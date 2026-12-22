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
var _drum_phase := 0.0
var _tyre_phase := 0.0
var _shake := 0.0


func _ready() -> void:
	super()
	if display_name == "Machine":
		display_name = "Roller"
	_foot_half_length = wheelbase * 0.5
	_foot_half_width = drum_width * 0.5
	max_climb_deg = 25.0
	wheeled = true
	operating_mass = 7000.0
	compaction_per_pass = static_compaction
	_build_rig()
	Machine.merge_static_meshes(self)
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
	_drum_spin.rotation.x = -_drum_phase / drum_radius
	for t in _tyres:
		t.rotation.x = -_drum_phase / tyre_radius
	_front_frame.rotation.y = deg_to_rad(steer) * 0.5
	# The drum visibly buzzes when vibrating.
	_shake = move_toward(_shake, 1.0 if vibrating else 0.0, delta * 3.0)
	_drum.position.y = drum_radius + sin(Time.get_ticks_msec() * 0.25) * 0.006 * _shake
	var vib := 0.35 * _shake
	_set_hydraulics([vib], 0, absf(throttle), 1.0)
	engine_load = clampf(engine_load + vib, 0.0, 1.0)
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


func _build_rig() -> void:
	var yellow := _mat(paint)
	var dark := _mat(trim, 0.3, 0.7)
	var steel := _mat(Color(0.5, 0.51, 0.53), 0.85, 0.3)
	var rubber := _mat(Color(0.07, 0.07, 0.07), 0.0, 0.9)
	var glass := _mat(Color(0.25, 0.4, 0.5, 0.35), 0.0, 0.05)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var hb := wheelbase * 0.5

	# Front frame + drum (steers about the articulation joint).
	_front_frame = Node3D.new()
	_front_frame.position = Vector3(0.0, 0.0, -0.2)
	add_child(_front_frame)
	_drum = Node3D.new()
	_drum.position = Vector3(0.0, drum_radius, -hb + 0.2)
	_front_frame.add_child(_drum)
	_drum_spin = Node3D.new()
	_drum.add_child(_drum_spin)
	_cyl(_drum_spin, drum_radius, drum_width, Vector3.ZERO, steel)
	for k in 8:   # weld seams so the drum's rotation reads
		var a := TAU * k / 8.0
		var seam := _box(_drum_spin, Vector3(drum_width + 0.01, 0.02, 0.05),
				Vector3(0.0, cos(a) * drum_radius, sin(a) * drum_radius), dark)
		seam.rotation.x = -a
	# Drum yoke
	for side in [-1.0, 1.0]:
		_box(_front_frame, Vector3(0.12, 0.9, 1.1), Vector3(side * (drum_width * 0.5 + 0.1), drum_radius + 0.25, -hb + 0.2), yellow)
	_box(_front_frame, Vector3(drum_width + 0.32, 0.2, 1.2), Vector3(0.0, drum_radius * 2.0 + 0.2, -hb + 0.2), yellow)
	_box(_front_frame, Vector3(0.7, 0.4, 1.0), Vector3(0.0, drum_radius * 2.0 + 0.05, -0.45), dark)  # hitch

	solid_reach = wheelbase + 1.5
	_solid(_front_frame, Vector3(drum_width + 0.32, drum_radius * 2.0 + 0.3, drum_radius * 2.0),
			Vector3(0.0, drum_radius + 0.15, -hb + 0.2))
	_solid(self, Vector3(2.05, 2.0, tyre_radius * 2.0 + 0.2), Vector3(0.0, 1.0, hb))
	_solid(self, Vector3(1.7, 1.75, 1.5), Vector3(0.0, 2.05, hb - 0.95))

	# Rear frame: engine, tyres, cab.
	for side in [-1.0, 1.0]:
		var spin := Node3D.new()
		spin.position = Vector3(side * 0.75, tyre_radius, hb)
		add_child(spin)
		_cyl(spin, tyre_radius, 0.55, Vector3.ZERO, rubber)
		_cyl(spin, tyre_radius * 0.55, 0.57, Vector3.ZERO, yellow)
		for t in 10:
			var a := TAU * t / 10.0
			var blk := _box(spin, Vector3(0.57, 0.05, 0.14), Vector3(0.0, cos(a) * tyre_radius, sin(a) * tyre_radius), rubber)
			blk.rotation.x = -a
		_tyres.append(spin)
	_box(self, Vector3(1.0, 0.5, 2.2), Vector3(0.0, 0.95, hb - 0.2), dark)               # chassis
	_box(self, Vector3(1.9, 0.9, 1.5), Vector3(0.0, 1.55, hb + 0.2), yellow)             # engine
	_box(self, Vector3(1.6, 0.06, 0.3), Vector3(0.0, 2.02, hb + 0.95), dark)             # grille
	_cyl(self, 0.05, 0.5, Vector3(0.6, 2.2, hb + 0.6), dark, false)                      # exhaust
	var cab_z := hb - 0.95
	var cab_y := 1.3
	var cab_h := 1.6
	_box(self, Vector3(1.6, 0.25, 1.4), Vector3(0.0, cab_y, cab_z), yellow)              # platform
	_box(self, Vector3(1.7, 0.08, 1.5), Vector3(0.0, cab_y + cab_h, cab_z), yellow)      # roof
	for px in [-1.0, 1.0]:
		for pz in [-1.0, 1.0]:
			_box(self, Vector3(0.06, cab_h, 0.06), Vector3(px * 0.78, cab_y + cab_h * 0.5, cab_z + pz * 0.68), dark)
	for pz in [-1.0, 1.0]:
		_box(self, Vector3(1.5, cab_h - 0.5, 0.02), Vector3(0.0, cab_y + cab_h * 0.6, cab_z + pz * 0.68), glass)
	_box(self, Vector3(0.45, 0.15, 0.45), Vector3(0.0, cab_y + 0.45, cab_z + 0.2), dark) # seat
	_cab_eye = Node3D.new()
	_cab_eye.name = "CabEye"
	_cab_eye.position = Vector3(0.0, cab_y + 1.15, cab_z + 0.1)
	add_child(_cab_eye)
