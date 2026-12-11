class_name OrbitCamera
extends Node3D
## Simple RTS-style orbit camera.
##
## Middle-mouse drag: orbit. Shift + middle-mouse drag: pan.
## Mouse wheel: zoom. WASD / arrow keys: pan. Q / E: rotate.
## This is a placeholder until there is a digger to follow.

@export var distance: float = 18.0
@export var min_distance: float = 3.0
@export var max_distance: float = 60.0
@export var yaw_deg: float = 35.0
@export_range(5.0, 89.0) var pitch_deg: float = 40.0
@export var pan_speed: float = 10.0
@export var orbit_sensitivity: float = 0.3
@export var terrain_path: NodePath

var camera: Camera3D
var _terrain: DigTerrain


func _ready() -> void:
	camera = Camera3D.new()
	camera.name = "Camera3D"
	camera.fov = 60.0
	add_child(camera)
	camera.make_current()
	if not terrain_path.is_empty():
		_terrain = get_node_or_null(terrain_path) as DigTerrain
	_apply()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_MIDDLE):
		if event.shift_pressed:
			var scale_factor := distance * 0.002
			_pan(Vector2(-event.relative.x, -event.relative.y) * scale_factor)
		else:
			yaw_deg -= event.relative.x * orbit_sensitivity
			pitch_deg = clampf(pitch_deg + event.relative.y * orbit_sensitivity, 5.0, 89.0)
		_apply()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(min_distance, distance * 0.9)
			_apply()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(max_distance, distance * 1.1)
			_apply()


func _process(delta: float) -> void:
	var move := Vector2.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		move.y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		move.y += 1.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		move.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		move.x += 1.0
	var rot := 0.0
	if Input.is_key_pressed(KEY_Q):
		rot += 1.0
	if Input.is_key_pressed(KEY_E):
		rot -= 1.0
	if move != Vector2.ZERO or rot != 0.0:
		yaw_deg += rot * 90.0 * delta
		_pan(move.normalized() * pan_speed * delta * (distance / 18.0))
		_apply()


func _pan(screen_move: Vector2) -> void:
	var basis_yaw := Basis(Vector3.UP, deg_to_rad(yaw_deg))
	var right := basis_yaw * Vector3.RIGHT
	var forward := basis_yaw * Vector3.FORWARD
	position += right * screen_move.x - forward * screen_move.y
	if _terrain:
		var e := _terrain.get_half_extent()
		position.x = clampf(position.x, -e, e)
		position.z = clampf(position.z, -e, e)


func _apply() -> void:
	if _terrain:
		position.y = _terrain.get_height_at(position)
	rotation = Vector3(0.0, deg_to_rad(yaw_deg), 0.0)
	var p := deg_to_rad(pitch_deg)
	camera.position = Vector3(0.0, sin(p) * distance, cos(p) * distance)
	camera.look_at(global_position, Vector3.UP)
