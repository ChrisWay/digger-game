class_name SoilDust
extends MultiMeshInstance3D
## Dust thrown up where dry soil lands or slides. Damp soil makes less, soaked
## soil none (see [constant Soil.DUST]). Only for looks: no soil goes missing.
##
## Puffs are placed once and the shader moves and fades them (dust.gdshader),
## so they cost next to nothing in script. The oldest are reused.

@export var terrain_path: NodePath
@export var max_puffs: int = 256
## Puffs per m^3 of dusty soil landing.
@export var puffs_per_m3: float = 90.0
## 0 turns dust off.
@export_range(0.0, 2.0) var strength: float = 1.0

var _terrain: DigTerrain
var _next := 0
var _now := 0.0
var _owed := 0.0
var _rng := RandomNumberGenerator.new()
var _material: ShaderMaterial


func _ready() -> void:
	_terrain = get_node(terrain_path) as DigTerrain
	_terrain.soil_slid.connect(_on_soil_slid)
	_material = ShaderMaterial.new()
	_material.shader = preload("res://shaders/dust.gdshader")
	_material.set_shader_parameter("grain_tex", SoilLook.grain())
	_material.set_shader_parameter("lumps_tex", SoilLook.lumps())
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * 2.0
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	multimesh.mesh = quad
	multimesh.instance_count = max_puffs
	for k in max_puffs:
		multimesh.set_instance_custom_data(k, Color(-1000.0, 1.0, 0.0, 0.0))
	material_override = _material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The shader moves them, so the engine can't tell where they are.
	var e := _terrain.get_half_extent() + 20.0
	custom_aabb = AABB(Vector3(-e, -10.0, -e), Vector3(e * 2.0, 40.0, e * 2.0))
	top_level = true
	global_transform = Transform3D.IDENTITY


func _process(delta: float) -> void:
	_now += delta
	_material.set_shader_parameter("now", _now)


## [param volume] m^3 of [param material] has landed at [param pos].
func soil_landed(pos: Vector3, volume: float, material: int) -> void:
	_owed += volume * puffs_per_m3 * _dustiness(material)
	if _owed < 1.0:
		return
	_owed = minf(_owed - 1.0, 4.0)
	puff(pos, material, 0.35)


func _on_soil_slid(pos: Vector3, drop: float, material: int) -> void:
	if _rng.randf() < _dustiness(material) * clampf(drop / 0.02, 0.0, 1.0) * 0.5:
		puff(pos, material, 0.3)


func _dustiness(material: int) -> float:
	return Soil.DUST[material] * strength * clampf(1.0 - _terrain.moisture * 2.5, 0.0, 1.0)


## Makes one puff, about [param size] m in radius to start with.
func puff(pos: Vector3, material: int, size: float) -> void:
	if _terrain.water and _terrain.water.depth_at(pos) > 0.0:
		return
	var c := Soil.COLOR_LOOSE[material].lerp(Color(0.85, 0.8, 0.72), 0.5).srgb_to_linear()
	c.a = _rng.randf_range(0.45, 0.8) * minf(strength, 1.0)
	var off := Vector3(_rng.randf_range(-0.15, 0.15), 0.0, _rng.randf_range(-0.15, 0.15))
	multimesh.set_instance_transform(_next, Transform3D(Basis.IDENTITY, pos + off))
	multimesh.set_instance_color(_next, c)
	multimesh.set_instance_custom_data(_next, Color(_now, _rng.randf_range(1.2, 3.0), _rng.randf(),
			size * _rng.randf_range(0.7, 1.4)))
	_next = (_next + 1) % max_puffs
