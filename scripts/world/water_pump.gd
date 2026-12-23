class_name WaterPump
extends Node3D
## A submersible pump standing in the water, with a hose laid over the ground to
## the nearest side of the site. It switches itself off when it has pumped the
## water down to a puddle and on again when there is enough to pump.

const HOSE_RADIUS := 0.055
const HOSE_STEP := 0.5     ## m between the points of the hose
const HOSE_SIDES := 6
const START_DEPTH := 0.06  ## water it takes to switch it on, m
const LOOK_EVERY := 0.5    ## how often the hose follows the ground, s

## True while it is moving water.
var running := false
## What it is getting now, m^3/s (smoothed).
var rate := 0.0

var _water: SiteWater
var _terrain: DigTerrain
var _float: Node3D
var _body: Node3D
var _hose: MeshInstance3D
var _end := Vector3.ZERO  ## where the hose goes over the site's edge
var _heights := PackedFloat32Array()
var _look_in := 0.0
var _shake := 0.0


## Puts the pump down at [param spot].
func setup(water: SiteWater, terrain: DigTerrain, spot: Vector3) -> void:
	_water = water
	_terrain = terrain
	top_level = true
	global_transform = Transform3D(Basis.IDENTITY, spot)
	var p := terrain.to_local(spot)
	var out := terrain.get_half_extent() + 1.5
	if absf(p.x) > absf(p.z):
		p.x = signf(p.x) * out
	else:
		p.z = (signf(p.z) if p.z != 0.0 else 1.0) * out
	_end = terrain.to_global(p)
	_build()
	_settle()
	_lay_hose()


## Pumps for [param dt] seconds. Returns how much water went, m^3. Called by
## [SiteWater] between its steps.
func work(dt: float) -> float:
	if not running and _water.depth_at(global_position) < START_DEPTH:
		rate = lerpf(rate, 0.0, 0.1)
		return 0.0
	var got := _water.draw_off(global_position, _water.pump_rate * dt)
	running = got > _water.pump_rate * dt * 0.02
	rate = lerpf(rate, got / dt, 0.1)
	return got


func _process(delta: float) -> void:
	_look_in -= delta
	if _look_in <= 0.0:
		_look_in = LOOK_EVERY
		_settle()
		_lay_hose()
	var level := _water.surface_at(global_position)
	var ground := global_position.y
	_float.global_position = Vector3(global_position.x + 0.32, maxf(level, ground + 0.06), global_position.z + 0.12)
	_shake += delta * 90.0
	_body.position.x = sin(_shake) * 0.003 if running else 0.0


func _settle() -> void:
	global_position.y = _terrain.get_height_at(global_position)


## Lays the hose along the ground, if that has changed.
func _lay_hose() -> void:
	var top := global_position + Vector3.UP * 0.62
	var along := Vector3(_end.x - top.x, 0.0, _end.z - top.z)
	var n := maxi(int(along.length() / HOSE_STEP), 2)
	var heights := PackedFloat32Array()
	heights.resize(n + 1)
	var moved := _heights.size() != n + 1
	for k in n + 1:
		var p := top + along * (float(k) / n)
		heights[k] = top.y if k == 0 else _terrain.get_height_at(p) + HOSE_RADIUS
		moved = moved or absf(heights[k] - _heights[k]) > 0.01
	if not moved:
		return
	_heights = heights
	var side := along.normalized().cross(Vector3.UP)
	var points := PackedVector3Array()
	for k in n + 1:
		# It hangs over dips and never lies quite straight.
		var y := heights[k]
		if k > 0 and k < n:
			y = maxf(y, (heights[k - 1] + heights[k + 1]) * 0.5 - 0.15)
		var f := float(k) / n
		var p := top + along * f
		p.y = y
		var s := k * HOSE_STEP
		points.append(p + side * (sin(s * 0.55) * 0.3 + sin(s * 0.21 + 1.0) * 0.4 - sin(1.0) * 0.4) * minf(s / 3.0, 1.0))
	_hose.mesh = _tube(points)


func _tube(points: PackedVector3Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in points.size():
		var dir := (points[mini(k + 1, points.size() - 1)] - points[maxi(k - 1, 0)]).normalized()
		var right := dir.cross(Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT).normalized()
		var up := right.cross(dir)
		for q in HOSE_SIDES:
			var a := TAU * q / HOSE_SIDES
			var out := right * cos(a) + up * sin(a)
			st.set_normal(out)
			st.add_vertex(points[k] + out * HOSE_RADIUS)
	for k in points.size() - 1:
		for q in HOSE_SIDES:
			var a := k * HOSE_SIDES + q
			var b := k * HOSE_SIDES + (q + 1) % HOSE_SIDES
			for i: int in [a, a + HOSE_SIDES, b, b, a + HOSE_SIDES, b + HOSE_SIDES]:
				st.add_index(i)
	return st.commit()


func _build() -> void:
	var yellow := _paint(Color(0.95, 0.68, 0.05), 0.45)
	var dark := _paint(Color(0.12, 0.12, 0.13), 0.6)
	var orange := _paint(Color(0.95, 0.3, 0.06), 0.5)
	_body = Node3D.new()
	add_child(_body)
	_part(_body, 0.17, 0.12, 0.06, dark)     # strainer
	_part(_body, 0.15, 0.32, 0.28, yellow)   # motor
	_part(_body, 0.16, 0.03, 0.36, dark)
	_part(_body, 0.1, 0.1, 0.49, dark)       # outlet
	_part(_body, 0.065, 0.14, 0.58, dark)
	_float = Node3D.new()
	_float.top_level = true
	add_child(_float)
	_part(_float, 0.07, 0.13, 0.03, orange)
	_hose = MeshInstance3D.new()
	_hose.material_override = _paint(Color(0.1, 0.25, 0.55), 0.55)
	_hose.top_level = true
	add_child(_hose)
	_hose.global_transform = Transform3D.IDENTITY


func _part(parent: Node3D, radius: float, height: float, y: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var shape := CylinderMesh.new()
	shape.top_radius = radius
	shape.bottom_radius = radius
	shape.height = height
	shape.radial_segments = 16
	mi.mesh = shape
	mi.position.y = y
	mi.material_override = mat
	parent.add_child(mi)


func _paint(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m
