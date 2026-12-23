class_name DigTool
extends Node
## Debug "bucket" for testing the terrain before there is a digger.
##
## Hold left mouse to dig into the bucket, hold right mouse to dump it.
## [ and ] change the brush size. Only active while [member enabled].
## Volume is conserved: you can only dump what you've dug.

signal bucket_changed(fill: float, capacity: float)

@export var terrain_path: NodePath
@export var camera_rig_path: NodePath
## Bucket capacity in m^3. GUESS: ~1 m^3 is a backhoe loader / mid excavator
## bucket; a mini digger is closer to 0.05-0.1.
@export var bucket_capacity: float = 1.0
## How fast the bucket fills / empties, m^3 per second.
@export var dig_rate: float = 0.6
@export var dump_rate: float = 1.2
@export var brush_radius: float = 0.8
@export var min_radius: float = 0.3
@export var max_radius: float = 4.0
## Debug option: infinite material so you can test piles quickly.
@export var infinite_bucket: bool = false
@export var enabled: bool = false:
	set(v):
		enabled = v
		if _cursor:
			_cursor.visible = false

var bucket_fill: float = 0.0
var bucket_mix: Array[float] = Soil.empty()
## Material dumped while the bucket is infinite (keys 1-4).
var infinite_material: int = Soil.SAND
var cursor_valid: bool = false
var cursor_pos := Vector3.ZERO

var _terrain: DigTerrain
var _rig: OrbitCamera
var _cursor: MeshInstance3D


func _ready() -> void:
	_terrain = get_node(terrain_path) as DigTerrain
	_rig = get_node(camera_rig_path) as OrbitCamera
	_cursor = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.92
	torus.outer_radius = 1.0
	_cursor.mesh = torus
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.85, 0.2)
	mat.no_depth_test = true
	_cursor.material_override = mat
	_terrain.add_child.call_deferred(_cursor)
	bucket_changed.emit.call_deferred(bucket_fill, bucket_capacity)


func empty_bucket() -> void:
	bucket_fill = 0.0
	bucket_mix = Soil.empty()
	bucket_changed.emit(bucket_fill, bucket_capacity)


func save_state() -> Dictionary:
	return {"load": bucket_mix.duplicate()}


func load_state(state: Dictionary) -> void:
	empty_bucket()
	if not state.is_empty():
		bucket_mix.assign(state.load)
		bucket_fill = Soil.total(bucket_mix)
		bucket_changed.emit(bucket_fill, bucket_capacity)


func _unhandled_input(event: InputEvent) -> void:
	if not enabled:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_BRACKETLEFT:
				brush_radius = maxf(min_radius, brush_radius / 1.2)
			KEY_BRACKETRIGHT:
				brush_radius = minf(max_radius, brush_radius * 1.2)
			KEY_I:
				infinite_bucket = not infinite_bucket
			KEY_1, KEY_2, KEY_3, KEY_4:
				infinite_material = event.keycode - KEY_1
				infinite_bucket = true


func _physics_process(delta: float) -> void:
	if not enabled:
		return
	_update_cursor()
	if not cursor_valid:
		return
	var changed := false
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		var space := bucket_capacity - bucket_fill
		if infinite_bucket:
			space = INF
		var want := minf(dig_rate * delta, space)
		if want > 0.0:
			# Depth per tick chosen so the brush roughly delivers `want`.
			var area := PI * brush_radius * brush_radius / 3.0
			var got_mix: Array[float] = Soil.empty()
			_terrain.dig(cursor_pos, brush_radius, want / area * 1.5, want, got_mix)
			if not infinite_bucket:
				for m in Soil.COUNT:
					bucket_mix[m] += got_mix[m]
				bucket_fill = Soil.total(bucket_mix)
			changed = true
	elif Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		var amount := dump_rate * delta
		if not infinite_bucket:
			amount = minf(amount, bucket_fill)
		if amount > 0.0:
			if infinite_bucket:
				_terrain.deposit(cursor_pos, brush_radius, amount, Soil.pure(infinite_material))
			else:
				var mix: Array[float] = Soil.empty()
				var f := amount / bucket_fill
				for m in Soil.COUNT:
					mix[m] = bucket_mix[m] * f
					bucket_mix[m] -= mix[m]
				_terrain.deposit(cursor_pos, brush_radius, amount, mix)
				bucket_fill = Soil.total(bucket_mix)
			changed = true
	if changed:
		bucket_changed.emit(bucket_fill, bucket_capacity)


func _update_cursor() -> void:
	var cam := _rig.camera
	var vp := cam.get_viewport()
	var mouse := vp.get_mouse_position()
	var from := cam.project_ray_origin(mouse)
	var to := from + cam.project_ray_normal(mouse) * 500.0
	var query := PhysicsRayQueryParameters3D.create(from, to)
	var hit := cam.get_world_3d().direct_space_state.intersect_ray(query)
	cursor_valid = not hit.is_empty()
	_cursor.visible = cursor_valid
	if cursor_valid:
		cursor_pos = hit.position
		_cursor.global_position = cursor_pos + Vector3.UP * 0.05
		_cursor.scale = Vector3.ONE * brush_radius
