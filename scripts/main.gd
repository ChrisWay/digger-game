extends Node3D
## Top-level game flow: camera modes, which input owner is active, resets.

@onready var terrain: DigTerrain = $Terrain
@onready var digger: Excavator = $MiniDigger
@onready var rig: OrbitCamera = $CameraRig
@onready var tool: DigTool = $DigTool
@onready var hud = $HUD

var _start_xform: Transform3D


func _ready() -> void:
	_start_xform = digger.global_transform
	_set_mode(OrbitCamera.Mode.FOLLOW)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("camera_cycle"):
		_set_mode((rig.mode + 1) % 3)
	elif event.is_action_pressed("reset_terrain"):
		terrain.reset_terrain()
		tool.empty_bucket()
		digger.empty_bucket()
		digger.teleport(_start_xform.origin, _start_xform.basis.get_euler().y)
	elif event.is_action_pressed("toggle_help"):
		hud.show_help = not hud.show_help


func _set_mode(m: int) -> void:
	rig.set_mode(m)
	var free := m == OrbitCamera.Mode.FREE
	digger.controls_enabled = not free
	tool.enabled = free
	hud.mode = m
