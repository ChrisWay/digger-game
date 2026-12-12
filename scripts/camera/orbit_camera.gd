class_name OrbitCamera
extends Node3D
## Camera rig with three modes:
##   FOLLOW - orbits the machine and follows it around.
##   CAB    - operator's view from the seat (looks where the house faces).
##   FREE   - RTS-style free camera for the debug terrain brush.
## In every mode: middle-mouse drag orbits / looks, wheel zooms.
## In FREE: Shift + middle-mouse drag or WASD pans, Q / E rotate.

enum Mode { FOLLOW, CAB, FREE }

@export var distance: float = 7.0
@export var min_distance: float = 2.0
@export var max_distance: float = 60.0
@export var yaw_deg: float = 35.0
@export_range(-30.0, 89.0) var pitch_deg: float = 28.0
@export var pan_speed: float = 10.0
@export var orbit_sensitivity: float = 0.3
@export var terrain_path: NodePath
@export var follow_path: NodePath

var mode: Mode = Mode.FOLLOW
var camera: Camera3D
var _terrain: DigTerrain
var _follow: Machine
var _cab_yaw := 0.0
var _cab_pitch := -12.0
var _focus := Vector3.ZERO


func _ready() -> void:
	camera = Camera3D.new()
	camera.name = "Camera3D"
	camera.fov = 60.0
	camera.near = 0.05
	add_child(camera)
	camera.make_current()
	top_level = true
	if not terrain_path.is_empty():
		_terrain = get_node_or_null(terrain_path) as DigTerrain
	if not follow_path.is_empty():
		_follow = get_node_or_null(follow_path) as Machine
	if _follow:
		_focus = _follow.get_focus_point()
	_apply()


func set_follow(m: Machine) -> void:
	_follow = m
	_focus = m.get_focus_point()


func set_mode(m: Mode) -> void:
	mode = m
	if mode == Mode.FREE and _follow:
		position = _follow.global_position
		distance = maxf(distance, 12.0)
	elif mode == Mode.FOLLOW:
		distance = clampf(distance, min_distance, 14.0)
	_apply()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_MIDDLE):
		if mode == Mode.CAB:
			_cab_yaw -= event.relative.x * orbit_sensitivity
			_cab_pitch = clampf(_cab_pitch - event.relative.y * orbit_sensitivity, -70.0, 50.0)
		elif event.shift_pressed and mode == Mode.FREE:
			_pan(Vector2(-event.relative.x, -event.relative.y) * distance * 0.002)
		else:
			yaw_deg -= event.relative.x * orbit_sensitivity
			pitch_deg = clampf(pitch_deg + event.relative.y * orbit_sensitivity, -5.0, 89.0)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(min_distance, distance * 0.9)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(max_distance, distance * 1.1)


func _process(delta: float) -> void:
	if mode == Mode.FREE:
		var move := Vector2.ZERO
		if Input.is_key_pressed(KEY_W):
			move.y -= 1.0
		if Input.is_key_pressed(KEY_S):
			move.y += 1.0
		if Input.is_key_pressed(KEY_A):
			move.x -= 1.0
		if Input.is_key_pressed(KEY_D):
			move.x += 1.0
		var rot := 0.0
		if Input.is_key_pressed(KEY_Q):
			rot += 1.0
		if Input.is_key_pressed(KEY_E):
			rot -= 1.0
		yaw_deg += rot * 90.0 * delta
		if move != Vector2.ZERO:
			_pan(move.normalized() * pan_speed * delta * (distance / 18.0))
	elif _follow:
		# Smoothly track the machine so small bumps don't shake the view.
		_focus = _focus.lerp(_follow.get_focus_point(), clampf(delta * 6.0, 0.0, 1.0))
	_apply()


func _pan(screen_move: Vector2) -> void:
	var basis_yaw := Basis(Vector3.UP, deg_to_rad(yaw_deg))
	position += basis_yaw * Vector3.RIGHT * screen_move.x + basis_yaw * Vector3.BACK * screen_move.y
	if _terrain:
		var e := _terrain.get_half_extent()
		position.x = clampf(position.x, -e, e)
		position.z = clampf(position.z, -e, e)


func _apply() -> void:
	if mode == Mode.CAB and _follow:
		var eye := _follow.get_cab_eye()
		var t := eye.global_transform
		var b := Basis(Vector3.UP, deg_to_rad(_cab_yaw)) * Basis(Vector3.RIGHT, deg_to_rad(_cab_pitch))
		global_transform = Transform3D(t.basis.orthonormalized() * b, t.origin)
		camera.transform = Transform3D.IDENTITY
		return
	if mode == Mode.FOLLOW and _follow:
		position = _focus
	elif _terrain:
		position.y = _terrain.get_height_at(position)
	rotation = Vector3(0.0, deg_to_rad(yaw_deg), 0.0)
	var p := deg_to_rad(pitch_deg)
	var cam_local := Vector3(0.0, sin(p) * distance, cos(p) * distance)
	# Keep the camera above the ground.
	if _terrain:
		var world := global_transform * cam_local
		var floor_y := _terrain.get_height_at(world) + 0.4
		if world.y < floor_y:
			cam_local.y += floor_y - world.y
	camera.position = cam_local
	camera.look_at(global_position, Vector3.UP)
