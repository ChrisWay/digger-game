extends Node3D
## Top-level game flow: which machine is active, camera modes, resets.

@onready var terrain: DigTerrain = $Terrain
@onready var rig: OrbitCamera = $CameraRig
@onready var tool: DigTool = $DigTool
@onready var hud = $HUD
@onready var job_board = $JobBoard

var machines: Array[Machine] = []
var active: Machine
var _starts: Array[Transform3D] = []


func _ready() -> void:
	for c in $Machines.get_children():
		if c is Machine:
			machines.append(c)
			_starts.append(c.global_transform)
	$SoilParticles.audio = $MachineAudio
	$SoilParticles.dust = $SoilDust
	hud.job_board = job_board
	_activate(machines[0])
	_set_mode(OrbitCamera.Mode.FOLLOW)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("camera_cycle"):
		_set_mode((rig.mode + 1) % 3)
	elif event.is_action_pressed("switch_machine"):
		var i := (machines.find(active) + 1) % machines.size()
		_activate(machines[i])
		if rig.mode == OrbitCamera.Mode.FREE:
			_set_mode(OrbitCamera.Mode.FOLLOW)
	elif event.is_action_pressed("reset_terrain"):
		terrain.reset_terrain()
		$Scenery.prepare_site()
		tool.empty_bucket()
		for k in machines.size():
			machines[k].empty_buckets()
			machines[k].teleport(_starts[k].origin, _starts[k].basis.get_euler().y)
		job_board.reset_all()
	elif event.is_action_pressed("recover_machine"):
		if active.tipped_over or active.tip_angle > 0.0:
			active.recover()
	elif event.is_action_pressed("toggle_fullscreen"):
		var full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full
				else DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif event.is_action_pressed("toggle_help"):
		hud.show_help = not hud.show_help


func _activate(m: Machine) -> void:
	active = m
	for x in machines:
		x.controls_enabled = false
	rig.set_follow(m)
	$MachineAudio.machine = m
	hud.machine = m
	_set_mode(rig.mode)


func _set_mode(m: int) -> void:
	rig.set_mode(m)
	var free := m == OrbitCamera.Mode.FREE
	active.controls_enabled = not free
	tool.enabled = free
	hud.mode = m
