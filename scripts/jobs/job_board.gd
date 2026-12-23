extends CanvasLayer
## Lists the site's jobs, shows the active one's brief and progress, and
## cycles between them (M). Only the active job's markers are shown. While a
## level is being played ([Career]) it shows that level's job or lesson
## instead, and M does nothing.

@export var jobs_path: NodePath
@export var terrain_path: NodePath

var jobs: Array[Job] = []
var active := 0
## The job on the board: one of [member jobs], or the level being played.
var current: Job
## What to call the level being played, "" in free dig.
var level_name := ""
var terrain: DigTerrain
var _started: Array[bool] = []
var _grade_shown := {}
var _panel: PanelContainer
var _title: Label
var _brief: Label
var _detail: Label
var _bar: ProgressBar
var _banner: Label
var _banner_time := 0.0


func _ready() -> void:
	terrain = get_node(terrain_path) as DigTerrain
	for c in get_node(jobs_path).get_children():
		if c is Job:
			jobs.append(c)
			c.setup(terrain)
			c.visible = false
			c.completed.connect(_on_completed)
			_started.append(false)
	_build_ui()
	if not jobs.is_empty():
		_select.call_deferred(0)


func reset_all() -> void:
	for k in _started.size():
		_started[k] = false
	_select(active)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("next_job") and level_name == "" and not jobs.is_empty():
		_select((active + 1) % jobs.size())


## Starts [param job] from scratch as a level. Call after resetting the site.
func play_level(job: Job, heading: String) -> void:
	level_name = heading
	for k in _started.size():
		_started[k] = false
	_show(job)
	job.start()
	_apply_grade(job.grade_target())


## The site jobs begun so far, and which one is on the board.
func save_state() -> Dictionary:
	var begun := {}
	for k in jobs.size():
		if _started[k]:
			begun[String(jobs[k].name)] = jobs[k].save_state()
	return {"active": String(jobs[active].name), "jobs": begun}


## Back to the list of site jobs as it was at [method save_state], or with all
## of them to be done if [param state] is empty. Load the ground first.
func load_state(state: Dictionary) -> void:
	level_name = ""
	var begun: Dictionary = state.get("jobs", {})
	var on_board := active
	for k in jobs.size():
		var id := String(jobs[k].name)
		_started[k] = begun.has(id)
		if _started[k]:
			jobs[k].resume(begun[id])
		if state.get("active") == id:
			on_board = k
	_select(on_board)


func _show(job: Job) -> void:
	if current:
		current.visible = false
	current = job
	job.visible = true
	_banner.visible = false
	_banner_time = 0.0


func _select(i: int) -> void:
	active = i
	var job := jobs[i]
	_show(job)
	if not _started[i]:
		_started[i] = true
		job.start()
	_apply_grade(job.grade_target())


## Target level of the active job (see Job.grade_target), or {}.
func active_grade() -> Dictionary:
	return current.grade_target() if current else {}


## Paints the job's target level onto the ground through the terrain shader.
func _apply_grade(g: Dictionary) -> void:
	_grade_shown = g
	var mat := terrain.terrain_material as ShaderMaterial
	if mat == null:
		return
	mat.set_shader_parameter("grade_enabled", not g.is_empty())
	if g.is_empty():
		return
	var r: Rect2 = g.rect
	mat.set_shader_parameter("grade_rect", Vector4(r.position.x, r.position.y, r.end.x, r.end.y))
	mat.set_shader_parameter("grade_level", g.level)
	mat.set_shader_parameter("grade_tol", g.tol)
	mat.set_shader_parameter("grade_low", g.low)


func _on_completed(job: Job) -> void:
	if level_name != "":
		return  # the level's own results are shown instead
	_banner.text = "✔  %s complete in %s" % [job.title, fmt_time(job.elapsed)]
	_banner.visible = true
	_banner_time = 6.0


func _process(delta: float) -> void:
	_panel.visible = current != null
	if current == null:
		return
	var job := current
	if level_name != "":
		_title.text = "%s: %s" % [level_name, job.title]
	else:
		_title.text = "Job %d/%d: %s%s" % [active + 1, jobs.size(), job.title, "  ✔" if job.done else ""]
	_brief.text = job.brief
	_brief.visible = not job is Lesson  # the lesson panel does the talking
	_detail.text = "%s\n%s   ·   %s" % [job.detail(), fmt_time(job.elapsed),
			"F5: start again  ·  %s: levels" % Controls.label("menu") if level_name != "" else "M next job"]
	# A lesson's target level comes and goes with its steps.
	var g := job.grade_target()
	if g != _grade_shown:
		_apply_grade(g)
	_bar.value = job.progress * 100.0
	if _banner_time > 0.0:
		_banner_time -= delta
		_banner.modulate.a = clampf(_banner_time, 0.0, 1.0)
		if _banner_time <= 0.0:
			_banner.visible = false


static func fmt_time(t: float) -> String:
	return "%d:%02d" % [int(t) / 60, int(t) % 60]


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.anchor_left = 1.0
	_panel.anchor_right = 1.0
	_panel.offset_left = -430
	_panel.offset_right = -12
	_panel.offset_top = 10
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.05, 0.06, 0.6)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 8
	sb.content_margin_bottom = 10
	_panel.add_theme_stylebox_override("panel", sb)
	add_child(_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	_panel.add_child(v)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 18)
	_title.add_theme_color_override("font_color", Color(1.0, 0.8, 0.3))
	v.add_child(_title)
	_brief = Label.new()
	_brief.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_brief.add_theme_font_size_override("font_size", 14)
	v.add_child(_brief)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(0, 16)
	_bar.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.95, 0.66, 0.1)
	_bar.add_theme_stylebox_override("fill", fill)
	v.add_child(_bar)
	_detail = Label.new()
	_detail.add_theme_font_size_override("font_size", 13)
	_detail.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	v.add_child(_detail)
	_banner = Label.new()
	_banner.anchor_left = 0.5
	_banner.anchor_right = 0.5
	_banner.anchor_top = 0.3
	_banner.offset_left = -400
	_banner.offset_right = 400
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.add_theme_font_size_override("font_size", 34)
	_banner.add_theme_color_override("font_color", Color(0.6, 1.0, 0.5))
	_banner.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	_banner.add_theme_constant_override("shadow_offset_x", 2)
	_banner.add_theme_constant_override("shadow_offset_y", 2)
	_banner.visible = false
	add_child(_banner)
