extends Node3D
## Top-level game flow: which machine is active, camera modes, resets, setting
## the site up for a level ([Career]), and opening and saving the free dig sites
## ([Sites]).
##
## Everything a saved site has to remember is a node with two methods:
## save_state() returns a Dictionary of plain values (copies, as it is written in
## the background), and load_state() puts that back, or makes the thing as new when
## given an empty one. To save something new, add it to [constant ON_SITE]. If making
## that Dictionary takes long, save_state_later() can return a Callable that does it
## in the background.

## Things on the ground besides the machines, in the order they are put back.
## A level or a reset makes them as new.
const ON_SITE: Array[String] = ["Water", "Marks", "SoilParticles", "DumpTruck", "DigTool"]
## A site is saved this often (s) while it is being played. It is also saved
## when the menu opens, the window loses focus and the game is closed.
const SAVE_EVERY := 60.0
## The bar and help text around the edge of the view are left out of a site's
## picture: this is the part that is kept.
const PICTURE_PART := Rect2(0.26, 0.32, 0.48, 0.36)
const PICTURE_WIDTH := 420

@onready var terrain: DigTerrain = $Terrain
@onready var water: SiteWater = $Water
@onready var rig: OrbitCamera = $CameraRig
@onready var tool: DigTool = $DigTool
@onready var hud = $HUD
@onready var job_board = $JobBoard
@onready var career: Career = $Career
@onready var menu: LevelMenu = $LevelMenu
@onready var lesson_panel: LessonPanel = $LessonPanel
@onready var sites: Sites = $Sites

var machines: Array[Machine] = []
var active: Machine
var _help_in_free_dig := true
var _played := 0.0      ## time spent on the open site (s)
var _since_save := 0.0  ## of that, since it was last saved
var _reset_asked := -INF


func _ready() -> void:
	for c in $Machines.get_children():
		if c is Machine:
			machines.append(c)
			c.remember_pose()
	terrain.save_ground()
	$SoilParticles.audio = $MachineAudio
	terrain.soil_slid.connect($MachineAudio.soil_slid)
	$SoundSettings.changed.connect(func() -> void:
		if not menu.is_open():
			hud.notice($SoundSettings.text(), 1.5))
	$SoilParticles.dust = $SoilDust
	hud.job_board = job_board
	_activate(machines[0])
	_set_mode(OrbitCamera.Mode.FOLLOW)
	menu.play.connect(play_level)
	menu.free_dig.connect(free_dig)
	menu.open_site.connect(open_site)
	menu.clear_site.connect(clear_site)
	# Before the menu covers the view, for the picture.
	menu.opening.connect(save_site)
	sites.write_failed.connect(func(slot: int, why: String) -> void:
		hud.notice("Site %d couldn't be saved: %s" % [slot + 1, why], 10.0))
	menu.toggled.connect(func(open_: bool) -> void:
		hud.visible = not open_
		job_board.visible = not open_
		lesson_panel.set_covered_by_menu(open_))
	career.level_finished.connect(func(_l: Level, _e: int, _u: Array[Level]) -> void:
		active.controls_enabled = false)
	# Not when a test or a render script has loaded the site.
	if get_tree().current_scene == self:
		menu.open.call_deferred()


func _process(delta: float) -> void:
	hud.bottom_inset = lesson_panel.covered()
	if sites.open_slot >= 0:
		_played += delta
		_since_save += delta
		if _since_save >= SAVE_EVERY:
			save_site()


func _notification(what: int) -> void:
	# Losing focus covers the editor's Stop button, which ends the game without
	# telling it.
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if is_node_ready():
			save_site()


## Resets the site and starts [param level] on it.
func play_level(level: Level) -> void:
	save_site()
	sites.open_slot = -1
	hud.notice("")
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


## Carries on with the free dig site that was played last.
func free_dig() -> void:
	open_site(sites.latest())


## Opens the free dig site in [param slot], where nothing is locked, or starts a
## new one there. Without a slot (-1) the site isn't saved.
func open_site(slot: int) -> void:
	save_site()
	var saved := {}
	if slot >= 0 and sites.used(slot):
		saved = sites.load_site(slot)
		if not saved.is_empty() and not terrain.fits(saved.get("Terrain", {})):
			sites.set_problem(slot, "Its ground is a different size or detail from this game's.")
		if sites.problem(slot) != "":
			menu.open(slot)
			return
	if career.current:
		career.leave()
		hud.show_help = _help_in_free_dig
	sites.open_slot = slot
	_played = sites.info(slot).get("played", 0.0) if slot >= 0 else 0.0
	_since_save = 0.0
	for id in _saved_things():
		get_node(id).load_state(saved.get(id, {}))
	var view: Dictionary = saved.get("View", {})
	_activate(_machine_named(view.get("machine", "")))
	_set_mode(view.get("mode", OrbitCamera.Mode.FOLLOW))
	hud.notice("" if slot >= 0 else "This site won't be saved: there's no slot free", 8.0)


## Saves the open free dig site, if it has been played since the last time.
func save_site() -> void:
	if sites.open_slot < 0 or _since_save <= 0.0:
		return
	_since_save = 0.0
	var things := {"View": {"machine": String(active.name), "mode": rig.mode}}
	for id in _saved_things():
		var node := get_node(id)
		things[id] = node.save_state_later() if node.has_method("save_state_later") else node.save_state()
	var picture := _picture()
	if picture.is_empty():
		picture = sites.info(sites.open_slot).get("picture", picture)
	sites.save_site(sites.open_slot, {"saved": Time.get_unix_time_from_system(), "played": _played,
			"picture": picture}, things)


## Empties a slot. If that site is open it starts again as new.
func clear_site(slot: int) -> void:
	sites.erase(slot)
	if slot == sites.open_slot:
		_since_save = 0.0
		open_site(slot)


## Paths of all the nodes a saved site remembers, the ground first.
func _saved_things() -> Array[String]:
	var out: Array[String] = ["Terrain"]
	for id in ON_SITE:
		if has_node(id):
			out.append(id)
	for m in machines:
		out.append(String(get_path_to(m)))
	out.append_array(["Weather", "JobBoard", "CameraRig"])
	return out


func _machine_named(id: String) -> Machine:
	for m in machines:
		if m.name == id:
			return m
	return machines[0]


## The middle of the view as a small JPEG, or nothing without a screen.
func _picture() -> PackedByteArray:
	if DisplayServer.get_name() == "headless":
		return PackedByteArray()
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		return PackedByteArray()
	var size := Vector2(img.get_size())
	img = img.get_region(Rect2i(PICTURE_PART.position * size, PICTURE_PART.size * size))
	img.resize(PICTURE_WIDTH, int(PICTURE_WIDTH * img.get_height() / float(img.get_width())))
	img.convert(Image.FORMAT_RGB8)
	return img.save_jpg_to_buffer(0.85)


## Puts the ground, the machines and the truck back as they started. The
## weather stays.
func reset_site() -> void:
	terrain.restore_ground()
	for id in ON_SITE:
		if has_node(id):
			get_node(id).load_state({})
	for m in machines:
		m.reset()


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
		elif sites.open_slot >= 0 and Time.get_ticks_msec() - _reset_asked > 4000.0:
			# It would be saved over all the work done here.
			_reset_asked = Time.get_ticks_msec()
			hud.notice("Press F5 again to clear Site %d and start it afresh" % (sites.open_slot + 1))
		else:
			_reset_asked = -INF
			hud.notice("")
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
		hud.notice(water.toggle_pump(tool.cursor_pos if rig.mode == OrbitCamera.Mode.FREE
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
