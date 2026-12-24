class_name Machine
extends Node3D
## Shared behaviour for every machine on site: sitting on the deformable
## ground, camera hooks, bucket reporting for the HUD, and helpers for
## building the visual rig from primitives.
##
## Machines are kinematic: they follow the terrain surface rather than being
## simulated rigid bodies, which keeps them stable on ground that is
## constantly being reshaped. Machine forward is -Z.

@export var terrain_path: NodePath
@export var particles_path: NodePath
@export var controls_enabled := true
@export var display_name := "Machine"
## Steepest slope (pitch or roll) the machine will drive onto.
@export var max_climb_deg := 32.0
## How much one pass over loose fill compacts it (0..1). Rubber tyres
## knead better than tracks; a vibrating roller is best (GUESSES).
@export var compaction_per_pass := 0.15
## Deepest water it can be driven into, m above its tracks or tyres (GUESS).
@export var max_wade := 0.6

@export_group("Stability")
## Operating mass in kg, shared out between the machine's parts by
## [method _mass_points] (GUESSES).
@export var operating_mass := 2500.0
## A corner of the footprint whose ground is this far below the machine
## doesn't hold it up (e.g. a track hanging over a trench).
@export var unsupported_drop := 0.35

@export_group("Weight")
## Hardest the stick can pull and the bucket can curl, as a share of the
## machine's weight. Data sheets give the digging forces: a Cat 320 (22.7 t)
## pulls 106 kN and curls 150 kN, a Kubota U27-4 (2.6 t) 12.3 kN and 21 kN.
@export var stick_push := 0.48
@export var bucket_push := 0.75
## Speed of an arm joint while it is moving the machine instead of the soil,
## relative to moving freely (GUESS).
@export var heave_speed := 0.5
## How fast the body rocks on its tracks or tyres when something heavy starts
## or stops, cycles per second (GUESS: small machines are livelier).
@export var rock_hz := 2.0

@export_group("Paint")
@export var paint := Color(0.96, 0.66, 0.08)
@export var trim := Color(0.13, 0.13, 0.14)

var _terrain: DigTerrain
## Microseconds all machines spent in their physics step since the F3
## overlay last read it.
static var stats_us := 0
var _frame_t0 := 0
var _particles: SoilParticles
var _yaw := 0.0
var _ground_y := 0.0
var _pitch := 0.0
var _roll := 0.0
var _initialised := false
## What it sounds like, and what it is doing now, for [MachineAudio]: 0..1
## engine load, oil flow, oil blowing off through the relief valve and shaking
## of a roller's drum.
var voice := EngineVoice.new()
var engine_load := 0.0
var hydraulic_flow := 0.0
var relief_valve := 0.0
var drum_shake := 0.0
## True while the operator is asking it to do anything.
var levers_used := false
## 0..1 on a machine driven with a foot throttle, below 0 if its revs are set
## by hand.
var foot_throttle := -1.0
## What it is doing to the ground that can be heard.
var noise := GroundNoise.new()
var _cab_eye: Node3D
var _rams: Array[HydraulicRam] = []
var _linkages: Array[BucketLinkage] = []
## Shared materials, by name (see [method Rig.materials]).
var _mats := {}
var _start_pose := {}
var _start_xform := Transform3D()
## Driven with a throttle and steering rather than a pair of tracks.
var wheeled := false
## What marks the ground it drives over.
var _treads: Array[GroundMarks.Tread] = []
## Ground contact footprint used by [method _follow_ground].
var _foot_half_length := 0.8
var _foot_half_width := 0.5

## Tipping state. The machine pivots about one edge of its support polygon
## when its centre of mass (including the bucket load) moves outside it.
var tip_angle := 0.0
var tip_rate := 0.0
var _tip_was := 0.0
var tipped_over := false
## 0..1: how far the centre of mass is inside the support polygon, relative
## to the most it could be (for the HUD).
var stability := 1.0
var _tip_e := Vector3.ZERO      ## pivot edge point (machine local)
var _tip_a := Vector3.RIGHT     ## pivot axis (machine local, unit)
var _tip_n := Vector3.FORWARD   ## outward normal of the edge (machine local)
var _tip_sign := 1.0
var _ground_xform := Transform3D()
var _last_pos := Vector3.ZERO
var _vel := Vector3.ZERO
var _accel := Vector3.ZERO
var _have_vel := false

## True while the machine is holding itself up on its bucket.
var propped := false
## What this step's joint motion does where the bucket touches (world, m): the part
## that goes through the soil, and the part the soil refuses, which has to
## move the machine instead.
var _through := Vector3.ZERO
var _press := Vector3.ZERO
var _tool: BucketSoil          ## bucket the machine is working with
var _tool_node: Node3D
## Where the bucket bears on the ground, in its local space: its back where that
## is resting on something firm, otherwise its cutting edge.
var _touch := Vector3.ZERO
var _resting := false
var _touch_was := Vector3.ZERO  ## the touching point at the start of the step (world)
var _touch_local := Vector3.ZERO   ## and relative to the machine
var _touch_ground := Vector3.ZERO  ## the same with the machine flat, before it moves
var _touch_shift := Vector3.ZERO  ## how far moving the machine moved it
var _touch_slip := Vector3.ZERO   ## how far tilting slid it along the ground
## How much of what it takes to hold the machine up the ground under the bucket
## can bear (0..1).
var _prop_share := 0.0
## From the last stability step, all with the machine flat on the ground.
var _mass := 0.0
var _com := Vector3.ZERO
var _poly := PackedVector2Array()
## Pose without rocking (which is only for show), and the pose shown.
var _tilt_xform := Transform3D()
var _shown_xform := Transform3D()
var _rock := Vector2.ZERO      ## pitch, roll (rad)
var _rock_vel := Vector2.ZERO
var _rock_on := 1.0
var _mass_pos := PackedVector3Array()
var _momentum := Vector3.ZERO
var _have_momentum := false

## Boxes that can't go through other things on site (see [SolidBox]).
var solids: Array[SolidBox] = []
## Those that aren't on the arm.
var _body_solids: Array[SolidBox] = []
## The far parts of the arms (sticks, buckets), which can reach the body.
var _tool_solids: Array[SolidBox] = []
## Nothing of the machine is ever further from its origin than this (m).
var solid_reach := 6.0
## True if the last move was stopped by something solid.
var bumped := false
## Water over the tracks or tyres, m, and whether that stopped the last move.
var wading := 0.0
var too_deep := false
var _fixed_near: Array[SolidBox] = []
var _fixed_at := Vector3(INF, INF, INF)

const GRAVITY := 9.81
const MAX_PROP := deg_to_rad(25.0)
const MAX_ROCK := deg_to_rad(1.5)
## Speed of an arm joint forcing a buried bucket through soil its ram can easily
## break, relative to moving freely (GUESS).
const SOIL_GIVES := 0.35
## Speed of the arm dragging the machine along, relative to lifting it (GUESS).
const DRAG_SPEED := 0.5
## Grip left with the machine reared up on its bucket (GUESS).
const REARED_GRIP := 0.5
## Fastest a bucket too deep in firm ground works back up out of it, m/s (GUESS).
const RISE_SPEED := 0.6
const TIPPED_REST := deg_to_rad(80.0)


## The two joysticks of an excavator, in the ISO layout.
static func arm_layout() -> Array[Dictionary]:
	return [
		{"title": "Left stick", "up": ["stick_out", "stick out"], "down": ["stick_in", "stick in"],
				"left": ["slew_left", "swing"], "right": ["slew_right", "swing"]},
		{"title": "Right stick", "up": ["boom_up", "boom up"], "down": ["boom_down", "boom down"],
				"left": ["bucket_curl", "curl"], "right": ["bucket_dump", "dump"]},
	]


static func travel_layout(title: String) -> Dictionary:
	return {"title": title, "up": ["drive_forward", "forward"], "down": ["drive_back", "back"],
			"left": ["turn_left", "left"], "right": ["turn_right", "right"]}


func _ready() -> void:
	add_to_group(SolidBox.MOVING)
	_terrain = get_node(terrain_path) as DigTerrain
	_particles = get_node_or_null(particles_path) as SoilParticles
	_yaw = rotation.y


## The bucket whose load the HUD shows (null if none).
func primary_bucket() -> BucketSoil:
	return null


## The node [method primary_bucket] is on.
func primary_bucket_node() -> Node3D:
	return null


## Point the follow camera orbits around.
func get_focus_point() -> Vector3:
	return global_position + Vector3.UP


## Control help shown by the HUD while this machine is active.
func help_text() -> String:
	return ""


## Extra status for the HUD (e.g. which end of a backhoe is active).
func status_text() -> String:
	return ""


## Every bucket the machine has.
func buckets() -> Array[BucketSoil]:
	var out: Array[BucketSoil] = []
	if primary_bucket():
		out.append(primary_bucket())
	return out


## Empties every bucket (used by the site reset).
func empty_buckets() -> void:
	for b in buckets():
		b.empty()


## How freely a joint can move given the bucket it carries: [param input]
## turns [param pivot] about world [param axis] (right-handed, positive input
## = positive rotation); the bucket's cutting edge then moves along
## axis x (edge - pivot), and [method BucketSoil.freedom] says how hard that
## is through whatever the bucket is buried in.
func _joint_freedom(soil: BucketSoil, bucket: Node3D, pivot: Vector3, axis: Vector3, input: float) -> float:
	if absf(input) < 0.01 or _terrain == null:
		return 1.0
	var edge := bucket.global_transform * soil.edge_local
	return soil.freedom(bucket, _terrain, axis.cross(edge - pivot) * signf(input))


## Moves a powered joint for one step and returns its new angle (deg). Its
## speed ramps towards [param input] (-1..1) times [param top_speed]; soil
## around the bucket limits it at once ([method BucketSoil.freedom]). When the
## soil would sooner hold than give way, the joint keeps going and the machine
## moves instead (see [method _give]).
func _move_joint(joint: ArmJoint, angle: float, input: float, top_speed: float, lo: float, hi: float,
		pivot: Vector3, axis: Vector3, delta: float, ramp_scale := 1.0) -> float:
	var target := input * top_speed
	var ramp := top_speed / maxf(joint.ramp * ramp_scale, 0.01)
	if absf(target) < absf(joint.rate) or target * joint.rate < 0.0:
		ramp *= 1.25  # the valves close a little quicker than they open
	joint.rate = move_toward(joint.rate, target, ramp * delta)
	if absf(joint.rate) < 0.01:
		return angle
	var dir := signf(joint.rate)
	var xf := _tool_node.global_transform
	var free := _tool.freedom(_tool_node, _terrain, axis.cross(xf * _tool.edge_local - pivot) * dir)
	var swept := axis.cross(xf * _touch - pivot) * dir
	var down := smoothstep(0.1, 0.3, -swept.y / maxf(swept.length(), 1e-6)) if _resting else 0.0
	if down > 0.0:
		# The back packs loose soil down until that holds, and can't be pushed
		# into firm ground at all.
		free = lerpf(free, minf(free, _tool.rest_give), down)
	elif free < SOIL_GIVES and input * dir > 0.0:
		# However buried or full the bucket is, soil weaker than the ram gives
		# way to its teeth. Stronger soil only lets it grind along.
		var hold := _tool.bearing(_tool_node, _terrain, swept)
		var beaten := 1.0 - smoothstep(0.6, 1.6, hold / maxf(_mass * GRAVITY * joint.push, 1.0))
		free = maxf(free, SOIL_GIVES * lerpf(0.3, 1.0, beaten) * _tool.cutting(_tool_node, swept))
	_tool.resistance = minf(_tool.resistance, free)
	# In the air a joint coasts on when the lever is let go. In the ground the
	# lever has to keep pushing.
	var through := top_speed * free * lerpf(absf(input), 1.0, free)
	var most := through
	if absf(joint.rate) > through and input * dir > 0.0 and absf(axis.y) < 0.8:
		most = lerpf(through, maxf(through, top_speed * absf(input) * heave_speed), _give(swept.normalized(), joint.push))
	joint.rate = clampf(joint.rate, -most, most)
	var next := clampf(angle + joint.rate * delta, lo, hi)
	var moved := absf(next - angle)
	if moved < absf(joint.rate) * delta * 0.99:
		joint.stop()  # end of the ram
	var cut := minf(moved, through * delta)
	_through += swept * deg_to_rad(cut)
	var refused := swept * deg_to_rad(moved - cut)
	if _resting and joint.push < 1.0:
		# Nothing is dug in, so the back slides along the ground. Under the
		# weight a boom puts on it, it stays put.
		_through += Vector3(refused.x, 0.0, refused.z)
		refused = Vector3(0.0, refused.y, 0.0)
	_press += refused
	return next


## Share (0..1) of a blocked push in direction [param dir] (world, unit) that
## the machine takes up by moving itself, when the joint can push with
## [param push] times the machine's weight. Whichever is weakest gives: the
## soil, the ram or the machine's hold on the ground. Pushing down lifts the
## machine if the soil and the ram both bear more than that takes; pulling
## along the ground drags it if both beat the grip of its tracks. If the ram is
## the weakest, everything stalls.
func _give(dir: Vector3, push: float) -> float:
	if _mass <= 0.0 or tipped_over:
		return 0.0
	var hold := _tool.rest_bearing(_tool_node, _terrain) if _resting else _tool.bearing(_tool_node, _terrain, dir)
	if hold <= 0.0:
		return 0.0
	var weight := _mass * GRAVITY
	var force := minf(hold, weight * push)
	var lift := _lift_force(global_transform.affine_inverse() * (_tool_node.global_transform * _touch))
	var give := 0.0
	var down := maxf(-dir.y, 0.0)
	if down > 0.0:
		# A resting back slides along as the arm pushes it down.
		give += (1.0 if _resting else down * down) * smoothstep(0.9, 1.4,
				force * (1.0 if _resting else down) / maxf(lift.x, 1.0))
	var along := Vector2(dir.x, dir.z).length()
	if along > 0.0 and not _resting:
		var on_tracks := weight - (minf(lift.x, weight) if propped else 0.0)
		var fwd := global_basis.z * _foot_half_length * 0.6
		var tyres := _on_tyres()
		var grip := (_terrain.grip_at(global_position + fwd, tyres) + _terrain.grip_at(global_position - fwd, tyres)) * 0.5
		if propped:
			# Reared up it stands on the very ends of its tracks, which is how
			# an operator pulls a machine along on purpose.
			grip *= lerpf(1.0, REARED_GRIP, smoothstep(deg_to_rad(4.0), deg_to_rad(8.0), tip_angle))
		give += DRAG_SPEED * along * along * smoothstep(0.9, 1.2, force * along / maxf(grip * on_tracks, 1.0))
	if propped:
		# The rams run out of push as the machine rears up.
		give *= 1.0 - smoothstep(MAX_PROP - deg_to_rad(4.0), MAX_PROP - deg_to_rad(0.5), tip_angle)
	return clampf(give, 0.0, 1.0)


## True if it stands on tyres, which grip less than tracks.
func _on_tyres() -> bool:
	return wheeled


## Force (N) the ground has to push up with at [param edge] (machine local) to
## lift the machine off its tracks, and which side of its footprint it would
## pivot on (index into [member _poly]) as Vector2(force, side). Infinite if
## pushing there can't lift it.
func _lift_force(edge: Vector3) -> Vector2:
	var best := Vector2(INF, -1.0)
	var n := _poly.size()
	var ccw := _poly_area(_poly) > 0.0
	for k in n:
		var a := _poly[k]
		var e := (_poly[(k + 1) % n] - a).normalized()
		var inward := Vector2(-e.y, e.x) if ccw else Vector2(e.y, -e.x)
		var weight_arm := (Vector2(_com.x, _com.z) - a).dot(inward)
		var push_arm := (Vector2(edge.x, edge.z) - a).dot(inward)
		if weight_arm <= 0.0 or push_arm < weight_arm * 1.05:
			continue
		var force := _mass * GRAVITY * weight_arm / push_arm
		if force < best.x:
			best = Vector2(force, k)
	return best


## Updates the audio-facing state from the operator's inputs. [param joints]
## are the arm inputs (-1..1); [param at_stop] is how many of them are pushing
## against an end stop; [param travel] is the drive demand; [param resistance]
## is how freely the bucket moves (1 = in the air, 0 = stalled).
func _set_hydraulics(joints: Array[float], at_stop: int, travel: float, resistance: float) -> void:
	var flow := 0.0
	for j in joints:
		flow += absf(j)
	var digging := clampf(1.0 - resistance, 0.0, 1.0)
	hydraulic_flow = clampf(flow / 2.0, 0.0, 1.0)
	# It blows when a ram can't move: at its end, or stalled in hard ground.
	relief_valve = clampf(at_stop + smoothstep(0.75, 1.0, digging), 0.0, 1.0)
	levers_used = flow > 0.01 or absf(travel) > 0.01 or digging > 0.01
	engine_load = clampf(hydraulic_flow * 0.35 + absf(travel) * 0.45 + digging * 0.55 + minf(at_stop, 1) * 0.35, 0.0, 1.0)


## How many joints are being pushed against the end of their travel. Each is
## [angle, input, lowest, highest].
func _at_stops(joints: Array) -> int:
	var n := 0
	for j: Array in joints:
		if (j[1] > 0.1 and j[0] >= j[3]) or (j[1] < -0.1 and j[0] <= j[2]):
			n += 1
	return n


## Ground contacts as [local position, radius, contacts in a row, share of
## over-pressed fill shoved aside] (tracks, tyres, drums). A track is several
## contacts in a row along its length. The last two entries are optional.
func _contacts() -> Array:
	return []


## Presses loose material under every contact down to the machine's footing,
## pushing it out to the sides and compacting it. [param moved] is how far
## the machine travelled this step. Call after the machine has moved.
func _make_ruts(moved: float) -> void:
	var side := global_basis.x
	side.y = 0.0
	side = side.normalized()
	for c in _contacts():
		var p: Vector3 = global_transform * (c[0] as Vector3)
		var r: float = c[1]
		var in_row: int = c[2] if c.size() > 2 else 1
		var displace: float = 1.0
		if c.size() > 3:
			# A drum shoves its share aside once per pass, spread over the
			# frames it spends on each cell (tracks and tyres cut the rut
			# immediately).
			displace = minf(1.0, (c[3] as float) * moved / (2.0 * r))
		# Spread one pass's compaction over the time a cell spends under the
		# contact patch(es).
		var amount := compaction_per_pass * moved / (2.0 * r) / in_row
		_terrain.press(p, r, p.y, side, amount, displace)
	if _terrain.marks:
		for t in _treads:
			_terrain.marks.roll(t, global_transform)


## Moves the machine without crossing slopes it can't climb: tries the move,
## and undoes it if the new pose is too steep and getting steeper.
## [param dragged] is for being pulled along by the arm rather than driving,
## which works with the tracks partly off the ground.
func _try_move(new_pos: Vector3, new_yaw: float, blend: float, dragged := false) -> bool:
	bumped = false
	too_deep = false
	var most_tip := 0.0
	if propped:
		most_tip = MAX_PROP if dragged else deg_to_rad(6.0)
	if tipped_over or tip_angle > most_tip:
		_follow_ground(blend)  # a tracks-off-the-ground machine can't drive
		return false
	var old_pos := global_position
	var old_yaw := _yaw
	var old_pose := [global_transform, _ground_y, _pitch, _roll]
	wading = _water_over(global_position)
	if wading > 0.0 and not dragged:
		# Wading is slow going.
		var slow := 1.0 - 0.55 * clampf(wading / max_wade, 0.0, 1.0)
		new_pos = old_pos.lerp(new_pos, slow)
		new_yaw = lerp_angle(old_yaw, new_yaw, slow)
	var e := _terrain.get_half_extent() - _foot_half_length - 0.5
	new_pos.x = clampf(new_pos.x, -e, e)
	new_pos.z = clampf(new_pos.z, -e, e)
	var before := maxf(absf(_pitch), absf(_roll))
	global_position = new_pos
	_yaw = new_yaw
	_follow_ground(blend)
	var after := maxf(absf(_pitch), absf(_roll))
	if after > deg_to_rad(max_climb_deg) and after > before:
		# Easing onto the ground, as ever: all at once is a jolt.
		_restore_pose(old_pose, old_yaw)
		_follow_ground(blend)
		return false
	if not dragged and _terrain.water:
		# It won't go in over its engine, but can always get to shallower water.
		var over := _water_over(global_position)
		if over > max_wade and over > wading + 0.002:
			_restore_pose(old_pose, old_yaw)
			_follow_ground(blend)
			too_deep = true
			return false
		wading = over
	var hit := _bump_depth()
	if hit > SolidBox.TOUCH:
		var new_pose := [global_transform, _ground_y, _pitch, _roll]
		# Compare with settling onto the ground here instead of moving, so the
		# body levelling out isn't taken for driving further in.
		_restore_pose(old_pose, old_yaw)
		_follow_ground(blend)
		if SolidBox.stops(_bump_depth(), hit):
			bumped = true
			return false
		_restore_pose(new_pose, new_yaw)
	if wading > 0.0:
		_terrain.water.stir(global_position, (global_position - old_pos) * Engine.physics_ticks_per_second,
				_foot_half_length)
	_make_ruts(old_pos.distance_to(global_position) + absf(new_yaw - old_yaw) * _foot_half_length)
	return true


## Depth of the water over the machine's tracks or tyres if it stood at
## [param pos], m: the deepest of its middle and both ends.
func _water_over(pos: Vector3) -> float:
	if _terrain.water == null or _terrain.water.is_dry():
		return 0.0
	var fwd := global_basis.z * _foot_half_length
	return maxf(_terrain.water.submerged(pos),
			maxf(_terrain.water.submerged(pos + fwd), _terrain.water.submerged(pos - fwd)))


func _restore_pose(pose: Array, yaw: float) -> void:
	global_transform = pose[0]
	_ground_xform = global_transform
	_ground_y = pose[1]
	_pitch = pose[2]
	_roll = pose[3]
	_yaw = yaw


# --------------------------------------------------------------------------
# Solid things
# --------------------------------------------------------------------------

## Adds a box to the machine's solid shape, on its [param arm] or its body.
## A [param tool] is a part of the arm that can reach round to the body.
func _solid(parent: Node3D, size: Vector3, pos: Vector3, arm := false, basis := Basis.IDENTITY,
		tool := false) -> void:
	var box := SolidBox.new(parent, size, pos, basis)
	solids.append(box)
	if tool:
		_tool_solids.append(box)
	if not arm:
		_body_solids.append(box)


## How deep the machine is in something solid where it stands now (m).
func _bump_depth() -> float:
	if solids.is_empty():
		return 0.0
	var here := global_position
	if here.distance_squared_to(_fixed_at) > 4.0:
		_fixed_at = here
		_fixed_near.clear()
		for owner_node in get_tree().get_nodes_in_group(SolidBox.FIXED):
			for box: SolidBox in owner_node.solids:
				if box.world().origin.distance_to(here) < solid_reach + box.radius + 2.0:
					_fixed_near.append(box)
	var others := _fixed_near.duplicate()
	for thing in get_tree().get_nodes_in_group(SolidBox.MOVING):
		if thing != self and thing.visible \
				and here.distance_to(thing.global_position) < solid_reach + thing.solid_reach:
			others.append_array(thing.solids)
	# While it is pushed up on its bucket, driving is worked out with the
	# machine level, which would put the arm lower than it really is.
	var level := propped and global_transform.is_equal_approx(_ground_xform)
	return SolidBox.depth(_body_solids if level else solids, others)


## How deep the machine's stick or bucket is in its own body (m).
func _own_depth() -> float:
	return SolidBox.depth(_tool_solids, _body_solids)


## Turns the arm's nodes to the joint angles. Subclasses override this.
func _pose_arm() -> void:
	pass


## How deep the arm is in anything, the machine itself included (m).
func _arm_depth() -> float:
	return maxf(_bump_depth(), _own_depth())


## Poses the arm at its new joint angles, holding back any joint that would
## push it into something solid. [param names] are the joint properties,
## [param was] their angles before this step.
func _settle_joints(names: Array[StringName], was: Array[float], joints: Array[ArmJoint]) -> void:
	var now: Array[float] = []
	for n in names:
		now.append(get(n))
	if now == was:
		return
	_pose_arm()
	var hit := _arm_depth()
	if hit <= SolidBox.TOUCH:
		return
	for k in names.size():
		set(names[k], was[k])
	_pose_arm()
	var before := _arm_depth()
	if not SolidBox.stops(before, hit):
		for k in names.size():
			set(names[k], now[k])
		_pose_arm()
		return
	for k in names.size():
		if now[k] == was[k]:
			continue
		set(names[k], now[k])
		_pose_arm()
		if SolidBox.stops(before, _arm_depth()):
			set(names[k], was[k])
			_pose_arm()
			joints[k].stop()
			_through = Vector3.ZERO
			_press = Vector3.ZERO
			if _tool:
				_tool.resistance = 0.0


# --------------------------------------------------------------------------
# Stability and tipping
# --------------------------------------------------------------------------

## The machine's mass as [position (machine local), kg] pairs, including the
## arm and bucket loads. Subclasses override this.
func _mass_points() -> Array:
	return [[Vector3(0.0, 0.8, 0.0), operating_mass]]


## Corners of the footprint (machine local x, z) when every contact is on
## firm ground. Convex, in order.
func _support_polygon() -> PackedVector2Array:
	var l := _foot_half_length
	var w := _foot_half_width
	return PackedVector2Array([Vector2(-w, -l), Vector2(w, -l), Vector2(w, l), Vector2(-w, l)])


## What marks the ground it drives over.
func treads() -> Array[GroundMarks.Tread]:
	return _treads


## 0..1: how wet the ground is where it stands. Water counts as soaked.
func ground_wetness() -> float:
	return 1.0 if wading > 0.02 else _terrain.moisture


## Tracks or wheels rolling at [param left] and [param right] m/s, and being
## dragged sideways at [param scuff] by turning, for [member noise].
func _roll_noise(left: float, right: float, scuff := 0.0) -> void:
	noise.rolling[0] = left
	noise.rolling[1] = right
	noise.scuff = scuff
	noise.on = _terrain.surface_material_at(global_position)


## True while the machine can be driven and worked.
func can_operate() -> bool:
	return controls_enabled and not tipped_over


## Uprights a machine that has tipped (a recovery crane, in game terms).
func recover() -> void:
	tip_angle = 0.0
	tip_rate = 0.0
	tipped_over = false
	global_transform = _ground_xform
	_reset_motion()
	_follow_ground(1.0)


func stability_text() -> String:
	if tipped_over:
		return "TIPPED OVER: Backspace to right it"
	if tip_angle > 0.002 and not propped:
		return "TIPPING! %.0f°" % rad_to_deg(tip_angle)
	if too_deep:
		return "Too deep to drive into (%d cm is the most)" % roundi(max_wade * 100.0)
	if stability < 0.25:
		return "Stability low (%d%%)" % roundi(stability * 100.0)
	return ""


## Call first in _physics_process. Takes off the rocking, which is only for
## show, so the arm works from where the machine really is.
## [param tool] and [param node] are the bucket it is working with, if any.
func _begin_frame(tool: BucketSoil = null, node: Node3D = null) -> void:
	_frame_t0 = Time.get_ticks_usec()
	noise.begin()
	if global_transform.is_equal_approx(_shown_xform):
		global_transform = _tilt_xform
	if node != _tool_node:
		propped = false
	_tool = tool
	_tool_node = node
	_through = Vector3.ZERO
	_press = Vector3.ZERO
	_resting = false
	too_deep = false
	if _tool:
		_tool.resistance = 1.0
		_tool.find_rest(node, _terrain)
		_resting = _tool.rest_give < 1.0
		_touch = _tool.rest_local if _resting else _tool.edge_local
		_touch_was = node.global_transform * _touch
		_touch_local = global_transform.affine_inverse() * _touch_was
		if propped:
			# Weak or dug-away ground under the bucket lets the machine back
			# down.
			var hold := 0.0
			if _resting:
				hold = _tool.rest_bearing(node, _terrain)
			elif _touch_was.y < _terrain.get_height_at(_touch_was) + 0.05:
				hold = _tool.bearing(node, _terrain, Vector3.DOWN)
			_prop_share = clampf(hold / maxf(_lift_force(_touch_local).x * 0.85, 1.0), 0.0, 1.0)


## Call after moving the joints and before driving: puts the machine back flat
## on the ground, so movement and ground following ignore any tilt, and slides
## it along if the arm is dragging it.
func _to_ground(blend: float) -> void:
	if tip_angle > 0.0 or tipped_over:
		global_transform = _ground_xform
	_touch_ground = global_transform * _touch_local
	# A planted bucket stays put as the machine tilts up on it, so the tracks
	# slide instead.
	var slide := -_press - (_touch_slip if propped else Vector3.ZERO)
	slide.y = 0.0
	_touch_slip = Vector3.ZERO
	if slide.length_squared() > 1e-10:
		_try_move(global_position + slide.limit_length(0.05), _yaw, blend, true)


## Call after driving: notes how far the bucket went
## up or down with the machine.
func _after_drive() -> void:
	_touch_shift = global_transform * _touch_local - _touch_ground


## Call once the joints are posed: works out where the centre of mass is
## against the support polygon, runs the tipping dynamics and tilts the
## machine about the pivot edge. The bucket then digs from that pose.
func _update_stability(delta: float) -> void:
	_stability_body(delta)
	_tilt_xform = global_transform
	if propped:
		_touch_slip = _tool_node.global_transform * _touch - (_touch_was + _touch_shift + _through + _press)


## Call last in _physics_process: rocks the body for show.
func _end_frame(delta: float) -> void:
	# Not with the bucket at the ground: it would jitter in the soil.
	var working := propped or tipped_over or _working_ground()
	_rock_on = move_toward(_rock_on, 0.0 if working else 1.0, delta * 4.0)
	var lean := _rock * _rock_on
	if lean.length_squared() > 1e-10:
		global_transform = _tilt_xform * Transform3D(Basis.from_euler(Vector3(lean.x, 0.0, lean.y)), Vector3.ZERO)
	_shown_xform = global_transform
	stats_us += Time.get_ticks_usec() - _frame_t0


## True while a tool is in or just above the ground.
func _working_ground() -> bool:
	if _tool_node == null:
		return false
	var edge := _tool_node.global_transform * _tool.edge_local
	return edge.y < _terrain.get_height_at(edge) + 0.15


## Forgets speeds and rocking, e.g. after being put somewhere else.
func _reset_motion() -> void:
	propped = false
	for t in _treads:
		t.lift()
	_have_vel = false
	_have_momentum = false
	_rock = Vector2.ZERO
	_rock_vel = Vector2.ZERO
	_shown_xform = global_transform
	_tilt_xform = global_transform


## Swinging, lifting and braking push back on the body: the change in the
## moving parts' angular momentum, plus the machine's own acceleration, drives
## a damped spring in pitch and roll.
func _update_rock(points: Array, accel: Vector3, delta: float) -> void:
	var momentum := Vector3.ZERO
	var known := _mass_pos.size() == points.size()
	if not known:
		_mass_pos.resize(points.size())
	for k in points.size():
		var p: Vector3 = points[k][0]
		if known:
			momentum += p.cross((p - _mass_pos[k]) / delta) * (points[k][1] as float)
		_mass_pos[k] = p
	var torque := Vector3.ZERO
	if known and _have_momentum:
		torque = -(momentum - _momentum) / delta
	_have_momentum = known
	_momentum = momentum
	torque -= _com.cross(accel) * _mass
	var inertia := _mass * 1.3 * _foot_half_length * _foot_half_length
	var kick := (Vector2(torque.x, torque.z) / inertia).limit_length(6.0)
	var w := TAU * rock_hz
	_rock_vel += (kick - _rock * w * w - _rock_vel * 2.0 * 0.3 * w) * delta
	_rock = (_rock + _rock_vel * delta).limit_length(MAX_ROCK)


func _stability_body(delta: float) -> void:
	if delta <= 0.0:
		return
	_ground_xform = global_transform
	# Horizontal acceleration (braking, cornering) adds to gravity.
	var pos := global_position
	if _have_vel:
		var v := (pos - _last_pos) / delta
		v.y = 0.0
		var a := (v - _vel) / delta
		a = a.limit_length(6.0)
		_accel = _accel.lerp(a, clampf(delta * 8.0, 0.0, 1.0))
		_vel = v
	else:
		_vel = Vector3.ZERO
		_accel = Vector3.ZERO
		_have_vel = true
	_last_pos = pos
	var inv := _ground_xform.basis.inverse()
	var g_l := (inv * (Vector3.DOWN * GRAVITY - _accel)).normalized()
	var g_mag := (Vector3.DOWN * GRAVITY - _accel).length()

	var mass := 0.0
	var com := Vector3.ZERO
	var points := _mass_points()
	for mp in points:
		com += (mp[0] as Vector3) * (mp[1] as float)
		mass += mp[1]
	if mass <= 0.0:
		return
	com /= mass
	_mass = mass
	_com = com
	_update_rock(points, inv * _accel, delta)

	if tipped_over:
		propped = false
		tip_angle = move_toward(tip_angle, TIPPED_REST, delta * 1.5)
		_apply_tilt()
		return

	var poly := _supported_polygon()
	_poly = poly
	# Centre of mass projected along gravity onto the footprint plane.
	var proj := com - g_l * (com.y / minf(g_l.y, -0.05))
	var p2 := Vector2(proj.x, proj.z)
	var worst := -INF
	var worst_k := 0
	var inradius := INF
	var centre := Vector2.ZERO
	for q in poly:
		centre += q
	centre /= poly.size()
	var n := poly.size()
	var ccw := _poly_area(poly) > 0.0
	for k in n:
		var a := poly[k]
		var b := poly[(k + 1) % n]
		var e := (b - a).normalized()
		var out := Vector2(e.y, -e.x) if ccw else Vector2(-e.y, e.x)
		var d := (p2 - a).dot(out)
		inradius = minf(inradius, (a - centre).dot(out))
		if d > worst:
			worst = d
			worst_k = k
	if n == 2:
		# Only one side is supported: the machine pivots about that line.
		var e := (poly[1] - poly[0]).normalized()
		var out := Vector2(e.y, -e.x)
		if (p2 - poly[0]).dot(out) < 0.0:
			out = -out
		worst = absf((p2 - poly[0]).dot(out)) + 0.01
		_set_edge(poly[0], poly[1], out)
		inradius = 1.0
	elif tip_angle <= 0.0:
		var a := poly[worst_k]
		var b := poly[(worst_k + 1) % n]
		var e := (b - a).normalized()
		_set_edge(a, b, Vector2(e.y, -e.x) if ccw else Vector2(-e.y, e.x))
	stability = clampf(-worst / maxf(inradius, 0.05), 0.0, 1.0)

	var prop := _prop_angle(delta)
	if tip_angle <= 0.0 and worst <= 0.0 and prop <= 0.0:
		propped = false
		tip_angle = 0.0
		tip_rate = 0.0
		return
	# Rigid body pivoting about the edge: gravity's lever arm about the edge,
	# over the moment of inertia (point mass plus a body-size term).
	var rot := Basis(_tip_a, _tip_sign * tip_angle)
	var d := com - _tip_e
	var d_rot := rot * d
	var out_g := (_tip_n - g_l * _tip_n.dot(g_l)).normalized()
	var lever := d_rot.dot(out_g)
	var r_perp := d - _tip_a * d.dot(_tip_a)
	var inertia := r_perp.length_squared() + 0.5
	var acc := g_mag * lever / inertia
	_tip_was = tip_angle
	# Soil packing down under the bucket lets it down gently.
	var held := _prop_share if propped else 0.0
	tip_rate += acc * (1.0 - held) * delta
	tip_rate *= 1.0 - minf(delta * (0.8 + 15.0 * held), 0.5)
	tip_angle += tip_rate * delta
	if prop > 0.0 and tip_angle <= prop:
		# Resting on the bucket, or following it down.
		tip_rate = clampf((prop - _tip_was) / delta, -1.0, 0.0)
		tip_angle = prop
	if tip_angle <= 0.0:
		tip_angle = 0.0
		propped = false
		# Comes down with a thump and a little bounce.
		noise.hit(-tip_rate * _foot_half_length, 1.0)
		tip_rate = -tip_rate * 0.15 if tip_rate < -0.4 else 0.0
	# Once the centre of mass is well past the edge there's no coming back.
	if tip_angle > deg_to_rad(55.0) and lever > 0.0:
		tipped_over = true
	_apply_tilt()


## How far the machine has to be tilted for its bucket to rest where the
## ground holds it, or 0 if it isn't pushing itself up.
func _prop_angle(delta: float) -> float:
	if _tool_node == null or not (propped or _press.y < -1e-5):
		return 0.0
	if propped and _prop_share < 1.0:
		return 0.0
	var touch := _ground_xform.affine_inverse() * (_tool_node.global_transform * _touch)
	if not propped:
		var side := int(_lift_force(touch).y)
		if side < 0:
			return 0.0
		var a := _poly[side]
		var b := _poly[(side + 1) % _poly.size()]
		var e := (b - a).normalized()
		_set_edge(a, b, Vector2(e.y, -e.x) if _poly_area(_poly) > 0.0 else Vector2(-e.y, e.x))
	# The bucket stays where it was, less what went into the soil, and follows
	# the machine if that moved.
	var rest := _touch_was.y + _touch_shift.y + minf(_through.y, 0.0)
	if _resting:
		# Rolling the bucket on its back brings lower points round: work back
		# up out of the ground.
		rest += minf(maxf(_tool.rest_depth - BucketSoil.REST_SINK, 0.0) * 0.3, RISE_SPEED * delta)
	# Height of the tilted bucket = level + across cos(t) + up sin(t).
	var up := _ground_xform.basis.inverse() * Vector3.UP
	var d := touch - _tip_e
	var along := _tip_a * d.dot(_tip_a)
	var level := (_ground_xform * (_tip_e + along)).y
	var across := up.dot(d - along)
	var rise := up.dot(_tip_a.cross(d)) * _tip_sign
	var size := Vector2(across, rise).length()
	if rise <= 0.05 or level + across >= rest:
		return 0.0
	var angle := atan2(rise, across) - acos(clampf((rest - level) / size, -1.0, 1.0))
	angle = clampf(angle, 0.0, MAX_PROP)
	propped = propped or angle > 0.0
	return angle


func _set_edge(a: Vector2, b: Vector2, out: Vector2) -> void:
	_tip_e = Vector3(a.x, 0.0, a.y)
	_tip_a = Vector3(b.x - a.x, 0.0, b.y - a.y).normalized()
	_tip_n = Vector3(out.x, 0.0, out.y)
	# Positive tip angle lowers the outside of the edge.
	_tip_sign = 1.0 if (Basis(_tip_a, 0.1) * _tip_n).y < 0.0 else -1.0


func _apply_tilt() -> void:
	if tip_angle <= 0.0:
		global_transform = _ground_xform
		return
	var rot := Basis(_tip_a, _tip_sign * tip_angle)
	global_transform = _ground_xform * Transform3D(rot, _tip_e - rot * _tip_e)


## The support polygon minus corners that are hanging over a drop.
func _supported_polygon() -> PackedVector2Array:
	var poly := _support_polygon()
	var keep := PackedVector2Array()
	var centre := Vector2.ZERO
	for q in poly:
		centre += q
	centre /= poly.size()
	# Walk in from each corner to the first point that has ground under it
	# (e.g. the edge of a trench a track is hanging over).
	# Walk in across the machine from each corner (a track over a trench).
	# Like [method _follow_ground], a corner counts as held if the ground is
	# high enough anywhere along the end half of its side (tracks and wheel
	# pairs are long contacts). At worst the machine balances on its centre
	# line.
	for q in poly:
		var held := Vector2(centre.x, q.y)
		for f: float in [1.0, 0.75, 0.5, 0.25]:
			var lq := Vector2(lerpf(centre.x, q.x, f), q.y)
			var best := -INF
			var wy := 0.0
			for k in 3:
				var sp := Vector2(lq.x, lerpf(centre.y, lq.y, 1.0 - k * 0.33))
				var wp := _ground_xform * Vector3(sp.x, 0.0, sp.y)
				best = maxf(best, _terrain.get_firm_height_at(wp) - wp.y)
			if best > -unsupported_drop:
				held = lq
				break
		keep.append(held)
	return keep if keep.size() >= 2 else poly


static func _poly_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for k in poly.size():
		var p := poly[k]
		var q := poly[(k + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return a * 0.5


func get_cab_eye() -> Node3D:
	return _cab_eye


func teleport(pos: Vector3, yaw_rad: float) -> void:
	tip_angle = 0.0
	tip_rate = 0.0
	tipped_over = false
	global_basis = Basis(Vector3.UP, yaw_rad)
	global_position = pos
	_yaw = yaw_rad
	_follow_ground(1.0)
	_reset_motion()
	for b in buckets():
		b.forget_motion()


## Names of the properties that make up the machine's pose and settings, for
## [method remember_pose]. Subclasses override this.
func _pose_names() -> Array[StringName]:
	return []


## Notes where the machine is and its joint angles now, for [method reset] to
## go back to.
func remember_pose() -> void:
	_start_xform = global_transform
	for n in _pose_names():
		_start_pose[n] = get(n)


## Puts the machine back where it started, empty.
func reset() -> void:
	empty_buckets()
	for n in _start_pose:
		set(n, _start_pose[n])
	teleport(_start_xform.origin, _start_xform.basis.get_euler().y)


## Where the machine is, how it is posed and what it carries, to keep in a file.
func save_state() -> Dictionary:
	var pose := {}
	for n in _pose_names():
		pose[String(n)] = get(n)
	var loads := []
	for b in buckets():
		loads.append(b.load_mix.duplicate())
	var out := {"pos": _ground_xform.origin, "yaw": _yaw, "pose": pose, "loads": loads}
	if tip_angle > 0.0:
		out.tip = {"angle": tip_angle, "over": tipped_over, "propped": propped,
				"at": _tip_e, "axis": _tip_a, "out": _tip_n, "sign": _tip_sign}
	return out


## Puts the machine back as it was at [method save_state], or where it started
## if [param state] is empty. Load the ground first.
func load_state(state: Dictionary) -> void:
	reset()
	if state.is_empty():
		return
	for n in _pose_names():
		if state.pose.has(String(n)):
			set(n, state.pose[String(n)])
	var all := buckets()
	for k in mini(all.size(), state.loads.size()):
		all[k].set_load(state.loads[k])
	teleport(state.pos, state.yaw)
	_pose_arm()
	if state.has("tip"):
		var tip: Dictionary = state.tip
		tip_angle = tip.angle
		tipped_over = tip.over
		_tip_e = tip.at
		_tip_a = tip.axis
		_tip_n = tip.out
		_tip_sign = tip.sign
		# Still holding itself up on its bucket.
		propped = tip.propped
		_tool = primary_bucket()
		_tool_node = primary_bucket_node()
		_apply_tilt()
		_tilt_xform = global_transform
		_shown_xform = global_transform


## The machine's controls as joysticks and levers, for the control diagram:
## [code]{"title", "up", "down", "left", "right"}[/code], where each direction is
## [action, caption] or missing.
func control_layout() -> Array[Dictionary]:
	return []


func _follow_ground(blend: float) -> void:
	var basis_yaw := Basis(Vector3.UP, _yaw)
	# Corner heights: [left-front, right-front, left-back, right-back]
	var h: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var corner := 0
	for end: float in [1.0, -1.0]:
		for side: float in [-1.0, 1.0]:
			var best := -INF
			for k in 3:
				var along: float = end * _foot_half_length * (1.0 - k * 0.33)
				var off := basis_yaw * Vector3(side * _foot_half_width, 0.0, -along)
				best = maxf(best, _terrain.get_firm_height_at(global_position + off))
			h[corner] = best
			corner += 1
	# A side hanging over a drop (a trench edge, a ledge) doesn't pull the
	# machine down with it: it rests on the supported side, and the tipping
	# model decides whether it falls in. A steady slope passes through the
	# centre line; a drop leaves the centre high.
	# Compared row by row (front corners with the front of the centre line).
	for row in 2:
		var end := 1.0 if row == 0 else -1.0
		var hc := -INF
		for k in 3:
			var along: float = end * _foot_half_length * (1.0 - k * 0.33)
			hc = maxf(hc, _terrain.get_firm_height_at(global_position + basis_yaw * Vector3(0.0, 0.0, -along)))
		var l := row * 2
		var r := l + 1
		var hang_l := h[l] < 2.0 * hc - h[r] - unsupported_drop
		var hang_r := h[r] < 2.0 * hc - h[l] - unsupported_drop
		if hang_l and hang_r:
			# Balanced on a ridge.
			h[l] = maxf(h[l], hc)
			h[r] = maxf(h[r], hc)
		elif hang_l:
			h[l] = 2.0 * hc - h[r]
		elif hang_r:
			h[r] = 2.0 * hc - h[l]
	var front: float = (h[0] + h[1]) * 0.5
	var back: float = (h[2] + h[3]) * 0.5
	var left: float = (h[0] + h[2]) * 0.5
	var right: float = (h[1] + h[3]) * 0.5
	var target_y := maxf((front + back) * 0.5, (left + right) * 0.5)
	var target_pitch := atan2(front - back, _foot_half_length * 2.0)
	var target_roll := atan2(right - left, _foot_half_width * 2.0)
	_ground_y = lerpf(_ground_y, target_y, blend) if _initialised else target_y
	_pitch = lerp_angle(_pitch, target_pitch, blend) if _initialised else target_pitch
	_roll = lerp_angle(_roll, target_roll, blend) if _initialised else target_roll
	global_position.y = _ground_y
	global_basis = Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, _pitch) * Basis(Vector3.BACK, _roll)
	_ground_xform = global_transform


## Adds a ram from [param a_pin] on [param a] to [param b_pin] on
## [param b]. It appears once [method _fit_rams] has cut it to length.
func _add_ram(a: Node3D, a_pin: Vector3, b: Node3D, b_pin: Vector3, radius: float) -> void:
	_rams.append(HydraulicRam.new(a, a_pin, b, b_pin, radius))


## Moves the joints through their range to find how short and how long each ram
## gets, and makes the rams to suit. [param groups] lists joints that move the
## same rams together, each joint as [property, lowest, highest].
func _fit_rams(groups: Array) -> void:
	const STEPS := 16
	for group: Array in groups:
		var was: Array[float] = []
		for j in group:
			was.append(get(j[0]))
		var count := int(pow(STEPS + 1, group.size()))
		for n in count:
			var rest := n
			for j in group:
				set(j[0], lerpf(j[1], j[2], float(rest % (STEPS + 1)) / STEPS))
				rest /= STEPS + 1
			_pose_arm()
			for l in _linkages:
				l.follow()
			for r in _rams:
				r.measure()
		for k in group.size():
			set(group[k][0], was[k])
	_pose_arm()
	for r in _rams:
		r.build(_mats)
	_update_rams()


## Brings the bucket links and the rams into line with the joints.
func _update_rams() -> void:
	for l in _linkages:
		l.follow()
	for r in _rams:
		r.follow()


## Builds the stick (dipper) of a digging arm on the node [param stick], from
## its fork round the end of the boom to the links that turn [param bucket],
## with the bucket's ram on top. [param k] scales the details. Returns where the
## stick's own ram pins to the horn behind the fork.
func _dress_stick(stick: Node3D, bucket: Node3D, length: float, bucket_size: float, width: float, boom_w: float,
		k: float) -> Vector3:
	var paint_m: Material = _mats.paint
	Rig.spar(stick, PackedVector2Array([Vector2(-0.16 * k, 0.012 * k), Vector2(-0.4 * length, 0.012 * k), Vector2(-length, 0.0)]),
			PackedFloat32Array([0.082 * k, 0.076 * k, 0.045 * k]), width, 0.0, paint_m)
	var horn := Vector2(0.235, 0.042) * k
	for s in [-1.0, 1.0]:
		var fork := Rig.arc(horn, 0.042 * k, deg_to_rad(-60.0), deg_to_rad(110.0), 6)
		fork.append_array(PackedVector2Array([Vector2(0.0, 0.1 * k), Vector2(-0.3 * k, 0.085 * k), Vector2(-0.3 * k, -0.055 * k),
				Vector2(-0.1 * k, -0.075 * k)]))
		fork.append_array(Rig.arc(Vector2.ZERO, 0.075 * k, deg_to_rad(-100.0), deg_to_rad(-45.0), 4))
		Rig.plate(stick, fork, 0.024 * k, s * (boom_w * 0.5 + 0.018 * k), paint_m, 0.005 * k)
	# Packing where the fork is wider than the stick.
	Rig.block(stick, Vector3(boom_w + 0.03 * k, 0.12 * k, 0.12 * k), Vector3(0.0, 0.012 * k, -0.23 * k), paint_m)
	Rig.pin(stick, Vector3.ZERO, 0.032 * k, boom_w + 0.1 * k, _mats)
	Rig.pin(stick, Vector3(0.0, horn.y, horn.x), 0.02 * k, boom_w + 0.08 * k, _mats)
	# The bucket's ram, from the top of the stick to the rocker.
	var at := Vector3(0.0, 0.3 * bucket_size, -length + 2.15 * bucket_size)
	Rig.lugs(stick, at, at.y - 0.07 * k, 0.075 * k, 0.017 * k, paint_m, _mats)
	var links := BucketLinkage.fitted(stick, bucket, bucket_size)
	links.build(width + 0.05 * k, 0.017 * k, 0.028 * k, _mats)
	_linkages.append(links)
	_add_ram(stick, at, links.rocker, links.tip, 0.032 * k)
	return Vector3(0.0, horn.y, horn.x)


## Merges the static primitive parts of a rig into one mesh per parent node
## and material, so a machine costs a handful of draw calls instead of
## hundreds (each part is drawn again for every shadow cascade). Only leaf
## MeshInstance3Ds are merged; top-level parts, parts with children
## and parts tagged with [code]set_meta("keep", true)[/code] (soil loads that
## scale or recolour at runtime) stay as they are.
static func merge_static_meshes(root: Node) -> int:
	var removed := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		var groups := {}
		var order: Array = []
		for child in node.get_children():
			if child.get_child_count() > 0 or not child is MeshInstance3D:
				stack.append(child)
				continue
			var mi := child as MeshInstance3D
			if mi.top_level or not mi.visible or mi.has_meta("keep") or mi.mesh == null \
					or mi.mesh.get_surface_count() != 1:
				continue
			var key := "%d|%s" % [mi.material_override.get_instance_id() if mi.material_override else 0,
					"prim" if mi.mesh is PrimitiveMesh else "array"]
			if not groups.has(key):
				groups[key] = []
				order.append(key)
			groups[key].append(mi)
		var parts := 0
		for key in order:
			parts += (groups[key] as Array).size()
		if parts < 2:
			continue
		var am := ArrayMesh.new()
		for key in order:
			var list: Array = groups[key]
			var st := SurfaceTool.new()
			for mi in list:
				st.append_from(mi.mesh, 0, mi.transform)
			st.commit(am)
			am.surface_set_material(am.get_surface_count() - 1, (list[0] as MeshInstance3D).material_override)
		var merged := MeshInstance3D.new()
		merged.name = "Merged"
		merged.mesh = am
		node.add_child(merged)
		for key in order:
			for mi in groups[key]:
				node.remove_child(mi)
				mi.queue_free()
				removed += 1
	return removed


## The soil in a bucket as a mesh. [param interior] is the inside of the
## bucket's cross-section (z, y) in its local space, as a closed polygon;
## the soil fills it from the side opposite [param up] (the direction the
## soil surface faces, also in (z, y)) until it covers [param f] of its area,
## and is extruded across the bucket's width (x = ±[param half_width]).
## Shaping the load to the bucket keeps it from poking out through the shell.
static func bucket_load_mesh(interior: PackedVector2Array, up: Vector2, half_width: float, f: float) -> ArrayMesh:
	var lo := INF
	var hi := -INF
	for p in interior:
		lo = minf(lo, p.dot(up))
		hi = maxf(hi, p.dot(up))
	var target := absf(_poly_area(interior)) * clampf(f, 0.0, 1.0)
	var a := lo
	var b := hi
	for i in 24:
		var mid := (a + b) * 0.5
		if absf(_poly_area(_clip_below(interior, up, mid))) < target:
			a = mid
		else:
			b = mid
	var sec := _clip_below(interior, up, b)
	if sec.size() < 3:
		return null
	var tris := Geometry2D.triangulate_polygon(sec)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side in [-half_width, half_width]:
		for k in tris.size():
			var p := sec[tris[k]]
			st.add_vertex(Vector3(side, p.y, p.x))
	for k in sec.size():
		var p := sec[k]
		var q := sec[(k + 1) % sec.size()]
		var l := Vector3(-half_width, 0.0, 0.0)
		var r := Vector3(half_width, 0.0, 0.0)
		var pv := Vector3(0.0, p.y, p.x)
		var qv := Vector3(0.0, q.y, q.x)
		st.add_vertex(pv + l); st.add_vertex(pv + r); st.add_vertex(qv + l)
		st.add_vertex(pv + r); st.add_vertex(qv + r); st.add_vertex(qv + l)
	st.generate_normals()
	return st.commit()


## The part of [param poly] where p · [param up] <= [param level]
## (Sutherland-Hodgman against one half-plane).
static func _clip_below(poly: PackedVector2Array, up: Vector2, level: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := poly.size()
	for k in n:
		var p := poly[k]
		var q := poly[(k + 1) % n]
		var dp := p.dot(up) - level
		var dq := q.dot(up) - level
		if dp <= 0.0:
			out.append(p)
		if (dp < 0.0 and dq > 0.0) or (dp > 0.0 and dq < 0.0):
			out.append(p + (q - p) * (dp / (dp - dq)))
	return out


## [param poly] shrunk towards its centre by [param k] (so a load sits just
## inside the shell instead of z-fighting with it).
static func _shrink(poly: PackedVector2Array, k: float) -> PackedVector2Array:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= maxf(poly.size(), 1)
	var out := PackedVector2Array()
	for p in poly:
		out.append(c + (p - c) * k)
	return out
