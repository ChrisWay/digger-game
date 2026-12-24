class_name SoilParticles
extends MultiMeshInstance3D
## Clumps of soil in flight (spilling from a bucket, falling off a blade).
##
## Each clump carries a real volume of soil, mixed like the load it came from.
## It falls under gravity and, when it lands, its volume is deposited into the
## terrain as loose material, so nothing is lost between the bucket and the
## ground.

@export var terrain_path: NodePath
@export var max_particles: int = 1500
@export var gravity: float = 9.81
## Typical clump volume (m^3). Larger spills are split into several clumps.
@export var clump_volume: float = 0.0015

var _terrain: DigTerrain
var _pos := PackedVector3Array()
var _vel := PackedVector3Array()
var _vol := PackedFloat32Array()
var _color := PackedColorArray()
var _mat := PackedByteArray()  ## what each clump looks like
## Volume of each material in each clump, [k * 4 + m]. It adds up to _vol[k].
var _mix := PackedFloat32Array()
var _turn := PackedByteArray()  ## which of _turns each clump is turned by
var _turns: Array[Basis] = []
var _count := 0
## Microseconds spent since the F3 overlay last read it.
var stats_us := 0
var _rng := RandomNumberGenerator.new()
## Optional: told what soil landed each frame, and where.
var audio: MachineAudio
## Optional: told where soil landed, to throw up dust there.
var dust: SoilDust


func _ready() -> void:
	add_to_group("soil_particles")
	_terrain = get_node(terrain_path) as DigTerrain
	for k in 16:
		_turns.append(Basis(Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), 0.3).normalized(),
				_rng.randf() * TAU))
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	material_override = mat
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = SoilLook.clod_mesh()
	multimesh.instance_count = max_particles
	multimesh.visible_instance_count = 0
	_pos.resize(max_particles)
	_vel.resize(max_particles)
	_vol.resize(max_particles)
	_color.resize(max_particles)
	_mat.resize(max_particles)
	_mix.resize(max_particles * Soil.COUNT)
	_turn.resize(max_particles)
	# Our particles are in world space.
	top_level = true
	global_transform = Transform3D.IDENTITY


## Releases soil at [param origin] moving at [param velocity], spread over
## a disc of [param spread] metres. [param amounts] is the volume (m^3) of
## each material. If the clump pool is full the rest lands immediately.
func spawn(origin: Vector3, velocity: Vector3, amounts: Array[float], spread: float) -> void:
	var volume := Soil.total(amounts)
	if volume <= 1e-9:
		return
	var n := maxi(1, int(ceil(volume / clump_volume)))
	for k in n:
		if _count >= max_particles:
			_terrain.deposit(origin, spread, volume * (n - k) / n, amounts)
			break
		var off := Vector3(_rng.randf_range(-1, 1), 0.0, _rng.randf_range(-1, 1)) * spread
		# It looks like one of the soils in it, more often the more there is.
		var pick := _rng.randf() * volume
		var material := Soil.dominant(amounts)
		for m in Soil.COUNT:
			pick -= amounts[m]
			if pick < 0.0:
				material = m
				break
		_add(origin + off, velocity + Vector3(_rng.randf_range(-0.3, 0.3), _rng.randf_range(-0.2, 0.2),
				_rng.randf_range(-0.3, 0.3)), volume / n, material, amounts)


func in_flight_volume() -> float:
	return Soil.total(in_flight())


## Loose volume of each material in flight.
func in_flight() -> Array[float]:
	var out: Array[float] = Soil.empty()
	for k in _count:
		for m in Soil.COUNT:
			out[m] += _mix[k * Soil.COUNT + m]
	return out


## Forgets everything in flight.
func clear() -> void:
	_count = 0
	_update_visuals()


func save_state() -> Dictionary:
	return {"pos": _pos.slice(0, _count), "vel": _vel.slice(0, _count), "vol": _vol.slice(0, _count),
			"mat": _mat.slice(0, _count), "mix": _mix.slice(0, _count * Soil.COUNT)}


## Puts back the clumps from [method save_state] (none if it is empty).
func load_state(state: Dictionary) -> void:
	_count = 0
	if not state.is_empty():
		for k in mini(state.pos.size(), max_particles):
			var mix := Soil.pure(state.mat[k])  # as they were in older files
			if state.has("mix"):
				for m in Soil.COUNT:
					mix[m] = state.mix[k * Soil.COUNT + m]
			_add(state.pos[k], state.vel[k], state.vol[k], state.mat[k], mix)
	_update_visuals()


## Adds a clump of [param volume] that looks like [param material] and is mixed
## like [param mix] (at any scale).
func _add(pos: Vector3, vel: Vector3, volume: float, material: int, mix: Array[float]) -> void:
	var part := volume / Soil.total(mix)
	for m in Soil.COUNT:
		_mix[_count * Soil.COUNT + m] = mix[m] * part
	_pos[_count] = pos
	_vel[_count] = vel
	_vol[_count] = volume
	_mat[_count] = material
	_turn[_count] = _rng.randi() % _turns.size()
	_color[_count] = Soil.COLOR_LOOSE[material].darkened(_rng.randf_range(0.0, 0.25))
	_count += 1


func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_step(delta)
	stats_us += Time.get_ticks_usec() - t0


func _step(delta: float) -> void:
	var k := 0
	var g := Vector3(0.0, -gravity, 0.0)
	var containers := get_tree().get_nodes_in_group("soil_containers")
	var on_ground: Array[float] = Soil.empty()
	var in_truck: Array[float] = Soil.empty()
	var truck: DumpTruck
	var touched_down := [Vector3.ZERO, 0.0, 0]  # last place, total volume, material
	while k < _count:
		_vel[k] += g * delta
		_pos[k] += _vel[k] * delta
		var caught := false
		var mix := Soil.empty()
		if _vel[k].y < 0.0 and not containers.is_empty():
			_read_mix(k, mix)
			for c in containers:
				if c.try_catch(_pos[k], mix):
					caught = true
					truck = c as DumpTruck
					break
		var ground := _terrain.get_height_at(_pos[k])
		if caught:
			for m in Soil.COUNT:
				in_truck[m] += mix[m]
			_remove(k)
			continue
		if _pos[k].y <= ground:
			var r := pow(_vol[k], 1.0 / 3.0) * 1.5
			_pos[k] = _terrain.roll(_pos[k])
			if _terrain.water:
				_terrain.water.splash(_pos[k], _vol[k])
			_read_mix(k, mix)
			_terrain.deposit(_pos[k], maxf(r, _terrain.cell_size), _vol[k], mix)
			for m in Soil.COUNT:
				on_ground[m] += mix[m]
			touched_down = [_pos[k], touched_down[1] + _vol[k], _mat[k]]
			_remove(k)
			continue
		k += 1
	if dust and touched_down[1] > 0.0:
		dust.soil_landed(touched_down[0], touched_down[1], touched_down[2])
	if audio and touched_down[1] > 0.0:
		audio.soil_landed(touched_down[0], on_ground)
	if audio and truck:
		audio.soil_landed(truck.global_position, in_truck, truck.hollowness())
	_update_visuals()


func _read_mix(k: int, out: Array[float]) -> void:
	for m in Soil.COUNT:
		out[m] = _mix[k * Soil.COUNT + m]


func _remove(k: int) -> void:
	_count -= 1
	_pos[k] = _pos[_count]
	_vel[k] = _vel[_count]
	_vol[k] = _vol[_count]
	_color[k] = _color[_count]
	_mat[k] = _mat[_count]
	for m in Soil.COUNT:
		_mix[k * Soil.COUNT + m] = _mix[_count * Soil.COUNT + m]
	_turn[k] = _turn[_count]


func _update_visuals() -> void:
	multimesh.visible_instance_count = _count
	for k in _count:
		var s := pow(_vol[k], 1.0 / 3.0) * 1.2
		multimesh.set_instance_transform(k, Transform3D(_turns[_turn[k]].scaled(Vector3(s, s, s)), _pos[k]))
		multimesh.set_instance_color(k, _color[k])
