class_name Lesson
extends Job
## A training level: a [Job] made of steps that each teach one thing about a
## machine. Subclasses list their steps in [method _make_steps] and build
## what they need on the ground in [method _build_markers].
##
## Positions are given relative to where the machine starts
## ([method _at]: metres to its right and ahead of it).

signal step_started(step: LessonStep)
signal step_finished(step: LessonStep)

## Where the machine starts (world X/Z) and which way it faces.
var start_pos := Vector3(-40, 0, -12)
var start_yaw := 0.0
## Where the camera starts: degrees round to the right from straight behind.
var view_yaw := 35.0

## Set by [Career] before the lesson starts.
var machine: Machine
var truck: DumpTruck
var rig: OrbitCamera

var steps: Array[LessonStep] = []
var index := 0
var step_progress := 0.0
var step_time := 0.0
var _held := 0.0
var _marker: Node3D
var _marker_time := 0.0
var _glow_mat: StandardMaterial3D

## Every step stays up at least this long, so one that is already done
## doesn't flash past unread.
const MIN_STEP_TIME := 0.8


func start() -> void:
	super()
	_marker = null
	index = 0
	steps = _make_steps()
	_begin_step()


## The step the player is on, or null when there is none.
func step() -> LessonStep:
	return steps[index] if index < steps.size() and not done else null


## The steps around the one the player is on. All of them would cover too
## much of the view.
func detail() -> String:
	var lines: Array[String] = []
	var from := clampi(index - 1, 0, maxi(steps.size() - 5, 0))
	for k in range(from, mini(from + 5, steps.size())):
		var mark := "✔" if k < index or done else ("▶" if k == index else "   ")
		lines.append("%s  %s" % [mark, steps[k].title])
	return "\n".join(lines)


func _make_steps() -> Array[LessonStep]:
	return []


func _begin_step() -> void:
	step_time = 0.0
	step_progress = 0.0
	_held = 0.0
	_clear_marker()
	var s := steps[index]
	if s.begin.is_valid():
		s.begin.call()
	step_started.emit(s)


func _physics_process(delta: float) -> void:
	if _marker:
		_marker_time += delta
		var arrow := _marker.get_node("Arrow") as Node3D
		arrow.position.y = _marker.get_meta("arrow_y") + 0.12 * sin(_marker_time * 4.0)
		arrow.rotation.y = _marker_time * 1.5
	if terrain == null or not visible or done or steps.is_empty():
		return
	elapsed += delta
	step_time += delta
	var s := steps[index]
	step_progress = clampf(s.check.call(), 0.0, 1.0)
	_held = _held + delta if step_progress >= 0.999 else 0.0
	if _held >= s.hold and step_time >= MIN_STEP_TIME:
		index += 1
		step_finished.emit(s)
		if index >= steps.size():
			progress = 1.0
			done = true
			_clear_marker()
			completed.emit(self)
			return
		_begin_step()
	progress = (index + step_progress) / steps.size()


# --- places -------------------------------------------------------------

## The world position [param right] and [param ahead] metres from where the
## machine starts, on the ground.
func _at(right: float, ahead: float) -> Vector3:
	var p := start_pos + Basis(Vector3.UP, start_yaw) * Vector3(right, 0.0, -ahead)
	p.y = terrain.get_height_at(p)
	return p


## Where the bucket's edge would be with the arm's joints at [param pose]
## (property -> degrees), so markers are always within reach.
func _edge_at(pose: Dictionary) -> Vector3:
	var was := {}
	for n in pose:
		was[n] = machine.get(n)
		machine.set(n, pose[n])
	machine._pose_arm()
	var p := _edge_now()
	for n in was:
		machine.set(n, was[n])
	machine._pose_arm()
	return p


func _edge_now() -> Vector3:
	return machine.primary_bucket_node().global_transform * machine.primary_bucket().edge_local


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## Loose soil in [param cells] (m^3), of one [param material] or of any.
func _loose_in(cells: PackedInt32Array, material := -1) -> float:
	var sum := 0.0
	for i in cells:
		if material < 0:
			sum += terrain.loose[i]
		else:
			sum += terrain.loose_mat[i * 4 + material] * (1.0 + Soil.SWELL[material])
	return sum * terrain.cell_size * terrain.cell_size


# --- markers ------------------------------------------------------------

func _clear_marker() -> void:
	if _marker:
		_marker.queue_free()
	_marker = null


## A glowing ring on the ground with an arrow over it: drive here, dump here.
func _show_spot(pos: Vector3, radius: float) -> void:
	pos.y = terrain.get_height_at(pos) + 0.12
	_show_ring(pos, radius)


func _show_ring(pos: Vector3, radius: float) -> void:
	var torus := TorusMesh.new()
	torus.inner_radius = radius - 0.08
	torus.outer_radius = radius + 0.08
	torus.rings = 48
	torus.ring_segments = 8
	_show_marker(torus, pos, 2.6)


## A floating ball to touch with the bucket's teeth.
func _show_ball(pos: Vector3, radius: float) -> void:
	var ball := SphereMesh.new()
	ball.radius = radius
	ball.height = radius * 2.0
	_show_marker(ball, pos, radius + 0.45)


func _show_marker(mesh: Mesh, pos: Vector3, arrow_y: float) -> void:
	_clear_marker()
	if _glow_mat == null:
		_glow_mat = StandardMaterial3D.new()
		_glow_mat.albedo_color = Color(0.2, 0.95, 1.0, 0.6)
		_glow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_marker = Node3D.new()
	add_child(_marker)
	_marker.global_position = pos
	_marker.set_meta("arrow_y", arrow_y)
	var shape := MeshInstance3D.new()
	shape.mesh = mesh
	shape.material_override = _glow_mat
	shape.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_marker.add_child(shape)
	var arrow := MeshInstance3D.new()
	arrow.name = "Arrow"
	var cone := CylinderMesh.new()
	cone.top_radius = 0.2
	cone.bottom_radius = 0.0
	cone.height = 0.45
	cone.radial_segments = 4
	arrow.mesh = cone
	arrow.material_override = _glow_mat
	arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	arrow.position.y = arrow_y
	_marker.add_child(arrow)


# --- checks -------------------------------------------------------------
# Each returns a Callable for LessonStep.check.

## Joint [param joint] has moved [param degrees] in direction [param dir]
## since the step came up. Going back and forth adds up.
func _moves(joint: StringName, dir: float, degrees: float) -> Callable:
	var s := {"last": NAN, "sum": 0.0}
	return func() -> float:
		var v: float = machine.get(joint)
		if not is_nan(s.last):
			s.sum += maxf((v - s.last) * dir, 0.0)
		s.last = v
		return s.sum / degrees


## The machine's middle is within [param radius] of [param pos].
func _reaches(pos: Vector3, radius: float) -> Callable:
	var s := {"from": 0.0}
	return func() -> float:
		var d := _flat_distance(machine.global_position, pos)
		s.from = maxf(s.from, d)
		return 1.0 if d <= radius else minf(1.0 - (d - radius) / maxf(s.from - radius, 0.1), 0.99)


## The machine is facing [param pos], within [param degrees].
func _faces(pos: Vector3, degrees: float) -> Callable:
	var s := {"from": 0.0}
	return func() -> float:
		var to := pos - machine.global_position
		var fwd := -machine.global_basis.z
		var off := absf(rad_to_deg(Vector2(fwd.x, fwd.z).angle_to(Vector2(to.x, to.z))))
		s.from = maxf(s.from, off)
		return 1.0 if off <= degrees else minf(1.0 - (off - degrees) / maxf(s.from - degrees, 1.0), 0.99)


## The machine has backed up [param metres] since the step came up.
func _reverses(metres: float) -> Callable:
	var s := {"last": Vector3.INF, "sum": 0.0}
	return func() -> float:
		var p := machine.global_position
		if s.last != Vector3.INF:
			s.sum += maxf((p - s.last).dot(machine.global_basis.z), 0.0)
		s.last = p
		return s.sum / metres


## The bucket's teeth touch a ball of [param radius] at [param pos].
func _touches(pos: Vector3, radius: float) -> Callable:
	return func() -> float:
		var d := _edge_now().distance_to(pos)
		return 1.0 if d <= radius else clampf(1.0 - d / 4.0, 0.0, 0.95)


## The bucket holds at least [param share] of its capacity.
func _filled(share: float) -> Callable:
	return func() -> float:
		var b := machine.primary_bucket()
		return b.fill / (b.capacity * share)


## The bucket is over [param pos], at least [param clear] above the ground
## there, with soil in it.
func _loaded_over(pos: Vector3, radius: float, clear: float, share := 0.25) -> Callable:
	return func() -> float:
		var b := machine.primary_bucket()
		var e := _edge_now()
		var near := clampf(1.0 - (_flat_distance(e, pos) - radius) / 4.0, 0.0, 1.0)
		var held := clampf(b.fill / (b.capacity * share), 0.0, 1.0)
		var up := clampf((e.y - terrain.get_height_at(e)) / clear, 0.0, 1.0)
		return minf(near, minf(held, up))


## A dig cycle for any bucket on an excavator-style arm: reach out, teeth in,
## fill, lift, swing to [param spot], dump there, and keep going until
## [param dumped] says so. The last two steps finish when it returns
## [param first] and [param total] (m^3). [param clear] is how high to lift the
## bucket off the ground.
func _dig_cycle(spot: Vector3, radius: float, clear: float, dumped: Callable, first: float,
		total: float, place: String) -> Array[LessonStep]:
	var mark := func() -> void: _show_spot(spot, radius)
	return [
		LessonStep.new("Reach out", "Push the stick out ({stick_out}) and open the bucket ({bucket_dump}) so its teeth point at the ground.",
				["stick_out", "bucket_dump"],
				func() -> float: return minf(inverse_lerp(-125.0, -92.0, machine.get("stick")),
						inverse_lerp(-90.0, -35.0, machine.get("bucket"))))
				.with_hint("The bucket should look like an open hand reaching away from you."),
		LessonStep.new("Teeth in", "Lower the boom ({boom_down}) until the teeth bite into the ground.",
				["boom_down"],
				func() -> float:
					var e := _edge_now()
					return 1.0 if e.y < terrain.get_height_at(e) - 0.03 or machine.primary_bucket().fill > 0.005 \
							else 0.5)
				.with_hint("If the machine starts to lift, the bucket is lying flat: open it more ({bucket_dump})."),
		LessonStep.new("Fill the bucket", "Pull the stick in ({stick_in}) and curl the bucket ({bucket_curl}) together. The bar at the top left shows how full it is.",
				["stick_in", "bucket_curl"], _filled(0.6))
				.with_hint("If it stalls, you're too deep: lift the boom a touch ({boom_up}). If it skims, lower it ({boom_down}). Reach out and go again if you need to."),
		LessonStep.new("Lift it clear", "Curl the bucket right in ({bucket_curl}) and raise the boom ({boom_up}) until it's well off the ground.",
				["boom_up", "bucket_curl"],
				func() -> float:
					var e := _edge_now()
					return minf((e.y - terrain.get_height_at(e)) / clear, machine.primary_bucket().fill
							/ (machine.primary_bucket().capacity * 0.35)))
				.with_hint("Lost the load? Keep the bucket curled while you lift, and scoop again."),
		LessonStep.new("Swing over " + place, "Swing ({slew_left} / {slew_right}) until the bucket is over %s." % place,
				["slew_left", "slew_right"], _loaded_over(spot, radius, clear * 0.6))
				.with_begin(mark)
				.with_hint("Too close or too far? Move the stick out or in ({stick_out} / {stick_in})."),
		LessonStep.new("Dump it", "Open the bucket ({bucket_dump}) to tip the soil out.",
				["bucket_dump"], func() -> float: return dumped.call() / first).with_begin(mark),
		LessonStep.new("Keep going", "That's the whole cycle: reach, dig, lift, swing, dump. Do it again until there's %s in %s."
				% [_volume_text(total), place],
				["stick_in", "bucket_curl", "boom_up", "slew_left", "slew_right"],
				func() -> float: return dumped.call() / total).with_begin(mark)
				.with_hint("Real operators move two or three levers at once. Try lifting while you swing."),
	]


func _volume_text(v: float) -> String:
	return "%d litres" % roundi(v * 1000.0) if v < 0.995 else "%.1f m³" % v
