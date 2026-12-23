extends Node3D
## Top-level game flow: which machine is active, camera modes, resets, and
## setting the site up for a level ([Career]).

@onready var terrain: DigTerrain = $Terrain
@onready var water: SiteWater = $Water
@onready var rig: OrbitCamera = $CameraRig
@onready var tool: DigTool = $DigTool
@onready var hud = $HUD
@onready var job_board = $JobBoard
@onready var career: Career = $Career
@onready var menu: LevelMenu = $LevelMenu
@onready var lesson_panel: LessonPanel = $LessonPanel

var machines: Array[Machine] = []
var active: Machine
var _starts: Array[Transform3D] = []
var _help_in_free_dig := true


func _ready() -> void:
	for c in $Machines.get_children():
		if c is Machine:
			machines.append(c)
			_starts.append(c.global_transform)
			c.remember_pose()
	terrain.save_ground()
	$SoilParticles.audio = $MachineAudio
	$SoilParticles.dust = $SoilDust
	hud.job_board = job_board
	_activate(machines[0])
	_set_mode(OrbitCamera.Mode.FOLLOW)
	menu.play.connect(play_level)
	menu.free_dig.connect(free_dig)
	menu.toggled.connect(func(open_: bool) -> void:
		hud.visible = not open_
		job_board.visible = not open_
		lesson_panel.set_covered_by_menu(open_))
	career.level_finished.connect(func(_l: Level, _e: int, _u: Array[Level]) -> void:
		active.controls_enabled = false)
	# Not when a test or a render script has loaded the site.
	if get_tree().current_scene == self:
		menu.open.call_deferred()


func _process(_delta: float) -> void:
	hud.bottom_inset = lesson_panel.covered()


## Resets the site and starts [param level] on it.
func play_level(level: Level) -> void:
	if career.current == null:
		_help_in_free_dig = hud.show_help
	reset_site()
	var lesson := level.job as Lesson
	if lesson:
		level.machine.teleport(lesson.start_pos, lesson.start_yaw)
	# The lesson panel shows the controls instead.
	hud.show_help = lesson == null and _help_in_free_dig
	rig.yaw_deg = rad_to_deg(level.machine.rotation.y) + (lesson.view_yaw if lesson else 35.0)
	rig.distance = clampf(level.machine.solid_reach * 1.1, 7.0, 14.0)
	career.begin(level)
	job_board.play_level(level.job, career.heading(level))
	_activate(level.machine)
	_set_mode(OrbitCamera.Mode.FOLLOW)


## Leaves the level for the open site, where nothing is locked.
func free_dig() -> void:
	career.leave()
	hud.show_help = _help_in_free_dig
	reset_site()
	job_board.end_level()
	_activate(active)


## Puts the ground, the machines and the truck back as they started.
func reset_site() -> void:
	terrain.restore_ground()
	water.clear()
	tool.empty_bucket()
	for k in machines.size():
		machines[k].empty_buckets()
		machines[k].reset_pose()
		machines[k].teleport(_starts[k].origin, _starts[k].basis.get_euler().y)
	$DumpTruck.reset()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("camera_cycle"):
		# The free camera comes with the terrain brush, so not in a level.
		_set_mode((rig.mode + 1) % (2 if career.current else 3))
	elif event.is_action_pressed("switch_machine"):
		if career.current and career.current.training:
			return
		var i := (machines.find(active) + 1) % machines.size()
		_activate(machines[i])
		if rig.mode == OrbitCamera.Mode.FREE:
			_set_mode(OrbitCamera.Mode.FOLLOW)
	elif event.is_action_pressed("reset_terrain"):
		if career.current:
			play_level(career.current)
		else:
			reset_site()
			job_board.reset_all()
	elif event.is_action_pressed("recover_machine"):
		if active.tipped_over or active.tip_angle > 0.0:
			active.recover()
	elif event.is_action_pressed("toggle_fullscreen"):
		var full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full
				else DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif event.is_action_pressed("pump"):
		hud.show_notice(water.toggle_pump(tool.cursor_pos if rig.mode == OrbitCamera.Mode.FREE
				else active.global_position))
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
	# Once a level is finished the results take over.
	active.controls_enabled = not free and not (career.current and career.current.job.done)
	tool.enabled = free
	hud.mode = m
