class_name Job
extends Node3D
## A site job with a goal measured from the terrain itself. Subclasses build
## their own world markers (pegs, string lines, zones) and report progress.

signal completed(job: Job)

@export var title := "Job"
@export_multiline var brief := ""

var terrain: DigTerrain
var progress := 0.0      ## 0..1
var done := false
var elapsed := 0.0
var _check_timer := 0.0
var _marker_mat: StandardMaterial3D
var _rope_mat: StandardMaterial3D


func setup(t: DigTerrain) -> void:
	terrain = t
	_marker_mat = StandardMaterial3D.new()
	_marker_mat.albedo_color = Color(1.0, 0.45, 0.05)
	_marker_mat.emission_enabled = true
	_marker_mat.emission = Color(0.6, 0.2, 0.0)
	_rope_mat = StandardMaterial3D.new()
	_rope_mat.albedo_color = Color(1.0, 0.9, 0.2)
	_rope_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED


## Called when the job becomes active (and after a site reset).
func start() -> void:
	progress = 0.0
	done = false
	elapsed = 0.0
	for c in get_children():
		c.queue_free()
	_build_markers()


func _physics_process(delta: float) -> void:
	if terrain == null or not visible or done:
		return
	elapsed += delta
	_check_timer -= delta
	if _check_timer <= 0.0:
		_check_timer = 0.25
		progress = clampf(_measure(), 0.0, 1.0)
		if progress >= 0.999:
			done = true
			completed.emit(self)


## Whether the work so far is good enough for the level's quality star, and
## what that star asks for (see [Career]). Tipping a machine over always
## loses it.
func clean() -> bool:
	return true


func clean_goal() -> String:
	return "Don't tip the machine over"


## Short status line, e.g. "62% at depth · 3 cells over-dug".
func detail() -> String:
	return ""


func _measure() -> float:
	return 0.0


## The surface this job wants the ground cut or filled to, for the terrain's
## grade overlay and the HUD's bucket-to-grade readout. Returns {} when the
## job has none, otherwise:
##   rect:  Rect2 footprint in world X/Z
##   level: target height, world Y
##   tol:   +/- tolerance that counts as on grade (m)
##   low:   depth below grade that counts as over-dug (m)
func grade_target() -> Dictionary:
	return {}


func _build_markers() -> void:
	pass


# --- marker helpers -----------------------------------------------------

func _peg(pos: Vector3, height := 0.9) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.025
	cm.bottom_radius = 0.035
	cm.height = height
	mi.mesh = cm
	mi.material_override = _marker_mat
	add_child(mi)
	mi.global_position = Vector3(pos.x, terrain.get_height_at(pos) + height * 0.5 - 0.1, pos.z)


func _rope(a: Vector3, b: Vector3, h := 0.5) -> void:
	var pa := Vector3(a.x, terrain.get_height_at(a) + h, a.z)
	var pb := Vector3(b.x, terrain.get_height_at(b) + h, b.z)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.015, 0.015, pa.distance_to(pb))
	mi.mesh = bm
	mi.material_override = _rope_mat
	add_child(mi)
	mi.global_transform = Transform3D(Basis.looking_at(pb - pa, Vector3.UP), (pa + pb) * 0.5)


func _ring(center: Vector3, radius: float, pegs := 12) -> void:
	for k in pegs:
		var a := TAU * k / pegs
		var b := TAU * (k + 1) / pegs
		var pa := center + Vector3(cos(a), 0, sin(a)) * radius
		var pb := center + Vector3(cos(b), 0, sin(b)) * radius
		_peg(pa, 0.6)
		_rope(pa, pb, 0.35)


## Grid cells (indices) inside an axis-aligned world rectangle.
func _cells_in_rect(center: Vector3, size: Vector2) -> PackedInt32Array:
	var out := PackedInt32Array()
	var g0 := terrain._world_to_grid(center - Vector3(size.x, 0, size.y) * 0.5)
	var g1 := terrain._world_to_grid(center + Vector3(size.x, 0, size.y) * 0.5)
	for z in range(ceili(g0.y), floori(g1.y) + 1):
		for x in range(ceili(g0.x), floori(g1.x) + 1):
			if x >= 0 and z >= 0 and x <= terrain.cells and z <= terrain.cells:
				out.append(terrain._idx(x, z))
	return out


func _cells_in_circle(center: Vector3, radius: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	var g := terrain._world_to_grid(center)
	var r := radius / terrain.cell_size
	for z in range(floori(g.y - r), ceili(g.y + r) + 1):
		for x in range(floori(g.x - r), ceili(g.x + r) + 1):
			if x < 0 or z < 0 or x > terrain.cells or z > terrain.cells:
				continue
			if Vector2(x, z).distance_to(g) <= r:
				out.append(terrain._idx(x, z))
	return out
