class_name Weather
extends Node
## Rain on and off (R). Rain darkens the sky, falls around the camera and
## soaks the ground over about a minute, and collects in pits (see
## [SiteWater]). Once it stops the ground dries over
## a few minutes. Wetness changes how every soil behaves (see [Soil]).

@export var terrain_path: NodePath
@export var sun_path: NodePath
@export var environment_path: NodePath
@export var camera_rig_path: NodePath
@export var wet_up_time := 60.0     ## seconds of rain to saturate
@export var dry_out_time := 240.0   ## seconds to dry fully

var raining := false
var _terrain: DigTerrain
var _sun: DirectionalLight3D
var _env: Environment
var _rig: Node3D
var _rain: GPUParticles3D
var _gloom := 0.0
var _sun_energy := 1.0
var _sky_top: Color
var _sky_horizon: Color


func _ready() -> void:
	_terrain = get_node(terrain_path) as DigTerrain
	_sun = get_node(sun_path) as DirectionalLight3D
	_env = (get_node(environment_path) as WorldEnvironment).environment
	_rig = get_node(camera_rig_path) as Node3D
	_sun_energy = _sun.light_energy
	var sky_mat := _env.sky.sky_material as ProceduralSkyMaterial
	_sky_top = sky_mat.sky_top_color
	_sky_horizon = sky_mat.sky_horizon_color
	_build_rain()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_rain"):
		raining = not raining


## How wet the ground is belongs to the ground: see [method DigTerrain.save_state].
func save_state() -> Dictionary:
	return {"raining": raining}


func load_state(state: Dictionary) -> void:
	raining = state.get("raining", false)
	_gloom = 1.0 if raining else 0.0


func _process(delta: float) -> void:
	if raining:
		_terrain.moisture = _terrain.moisture + delta / wet_up_time
	else:
		_terrain.moisture = _terrain.moisture - delta / dry_out_time
	if _terrain.water:
		_terrain.water.raining = raining
	_gloom = move_toward(_gloom, 1.0 if raining else 0.0, delta / 6.0)
	_sun.light_energy = lerpf(_sun_energy, _sun_energy * 0.25, _gloom)
	var sky_mat := _env.sky.sky_material as ProceduralSkyMaterial
	var grey := Color(0.42, 0.45, 0.5)
	sky_mat.sky_top_color = _sky_top.lerp(grey, _gloom)
	sky_mat.sky_horizon_color = _sky_horizon.lerp(grey.lightened(0.15), _gloom)
	_env.fog_density = lerpf(0.004, 0.02, _gloom)
	_rain.emitting = _gloom > 0.3
	var cam := _rig.get_node("Camera3D") as Node3D
	if cam:
		_rain.global_position = cam.global_position + Vector3(0, 12, 0)


func _build_rain() -> void:
	_rain = GPUParticles3D.new()
	_rain.amount = 6000
	_rain.lifetime = 1.0
	_rain.visibility_aabb = AABB(Vector3(-25, -30, -25), Vector3(50, 40, 50))
	_rain.emitting = false
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(22, 1, 22)
	pm.direction = Vector3(0.08, -1, 0.04)
	pm.spread = 2.0
	pm.initial_velocity_min = 16.0
	pm.initial_velocity_max = 20.0
	pm.gravity = Vector3(0, -9.8, 0)
	_rain.process_material = pm
	var drop := BoxMesh.new()
	drop.size = Vector3(0.008, 0.4, 0.008)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.75, 0.82, 0.95, 0.35)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	drop.material = m
	_rain.draw_pass_1 = drop
	_rain.top_level = true
	add_child(_rain)
