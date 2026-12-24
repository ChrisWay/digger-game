extends CanvasLayer
## On-screen readouts and control help.

@export var dig_tool_path: NodePath
@export var terrain_path: NodePath

var mode := 0
var show_help := true

var _label: Label
var _help: Label
var _tool: DigTool
var _terrain: DigTerrain
var _last_physics_frames := 0
var _mach_ms := 0.0
var _clump_ms := 0.0
var machine: Machine
var _bar_bg: ColorRect
var _bar: ColorRect
var _stab_bg: ColorRect
var _stab: ColorRect
var _warn: Label
var _stats: Label
var _notice: Label
var _notice_time := 0.0
## Set by main: the job board, for the active job's target level.
var job_board: Node
## Height taken up at the bottom of the screen by the lesson panel.
var bottom_inset := 0.0
var _grade_panel: PanelContainer
var _grade_edge: Label
var _grade_ground: Label

const MODE_NAMES := ["Follow camera", "Cab view", "Free camera + terrain brush"]
const HELP_COMMON := """Camera      C cycle   MMB drag look   Wheel zoom
Tab         switch machine   M next job   R rain   F5 reset site   F11 fullscreen   F3 stats   H hide help   Esc menu
- / =       quieter / louder   N sound off / on
            Bars: bucket load, stability (Backspace rights a tipped machine)
P           pump out water near by (B on a gamepad), again to pick the pump up"""
const HELP_FREE := """LMB dig   RMB dump   [ ] brush size   I infinite bucket   1-4 infinite topsoil / clay / sand / gravel
MMB drag orbit   Shift+MMB pan   Wheel zoom   WASD pan   Q/E rotate
Gamepad: left stick pan, right stick orbit, RT / LT zoom in / out
C cycle camera   F5 reset   H hide help"""


func _ready() -> void:
	_tool = get_node(dig_tool_path) as DigTool
	_terrain = get_node(terrain_path) as DigTerrain
	_label = _make_label(Vector2(14, 10), 18)
	_help = _make_label(Vector2(14, 70), 14)
	_bar_bg = ColorRect.new()
	_bar_bg.color = Color(0, 0, 0, 0.45)
	_bar_bg.position = Vector2(14, 40)
	_bar_bg.size = Vector2(220, 14)
	add_child(_bar_bg)
	_bar = ColorRect.new()
	_bar.color = Color(0.62, 0.45, 0.28)
	_bar.position = Vector2(16, 42)
	_bar.size = Vector2(0, 10)
	add_child(_bar)
	# Stability: how far the centre of mass is inside the footprint.
	_stab_bg = ColorRect.new()
	_stab_bg.color = Color(0, 0, 0, 0.45)
	_stab_bg.position = Vector2(244, 40)
	_stab_bg.size = Vector2(220, 14)
	_stab_bg.tooltip_text = "Stability"
	add_child(_stab_bg)
	_stab = ColorRect.new()
	_stab.position = Vector2(2, 2)
	_stab.size = Vector2(0, 10)
	_stab_bg.add_child(_stab)
	_warn = _make_label(Vector2(480, 34), 20)
	_stats = _make_label(Vector2(14, 0), 14)
	_stats.visible = false
	_build_grade_panel()
	_notice = _make_label(Vector2.ZERO, 20)
	_notice.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_notice.offset_top = 290
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.add_theme_color_override("font_color", Color(1.0, 0.85, 0.4))


## Shows [param text] in the middle of the screen for a while. Empty text
## clears it.
func notice(text: String, seconds := 4.0) -> void:
	_notice.text = text
	_notice_time = seconds


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_stats"):
		_stats.visible = not _stats.visible


## F3 overlay: where the frame time goes.
func _update_stats() -> void:
	_stats.position.y = get_viewport().get_visible_rect().size.y - 210
	# Physics steps run this frame: more than one means the game is catching
	# up, and every step costs the full physics time again.
	var pf := Engine.get_physics_frames()
	var steps := pf - _last_physics_frames
	_last_physics_frames = pf
	var p := get_tree().get_first_node_in_group("soil_particles")
	_mach_ms = lerpf(_mach_ms, Machine.stats_us / 1000.0, 0.1)
	Machine.stats_us = 0
	if p:
		_clump_ms = lerpf(_clump_ms, p.stats_us / 1000.0, 0.1)
		p.stats_us = 0
	var a: Rect2i = _terrain._active
	var water := _terrain.water
	_stats.text = """Frame %.1f ms (%d FPS)   process %.1f ms   draw calls %d
Physics %.1f ms per step, %d steps this frame
Machines %.2f ms   soil clumps %.2f ms (%d in flight)   per frame
Settling (%s, %.2f cm cells): %.2f ms, %d passes, now %d x %d, %d regions, %d cells
Rain/drying re-check %.2f ms   C# cells copied back %d
Terrain meshes: %.2f ms per frame, %d chunks rebuilt, %d waiting (oldest %d frames)
Water: %.2f ms, drawing %.2f ms, %d tiles moving of %d, at %d%% speed
Track marks: %.2f ms, %d tiles""" % [
		1000.0 / maxf(Engine.get_frames_per_second(), 1.0), Engine.get_frames_per_second(),
		Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, steps,
		_mach_ms, _clump_ms, p._count if p else 0,
		"C#" if _terrain.uses_native_solver() else "GDScript", _terrain.cell_size * 100.0,
		_terrain.stats_settle_ms, _terrain.stats_passes, a.size.x, a.size.y,
		_terrain._regions.size() + (1 if a.has_area() else 0), _terrain.settling_cells(),
		_terrain.stats_moisture_ms, _terrain.stats_cells_copied,
		_terrain.stats_mesh_ms, _terrain.stats_chunks, _terrain._pending.size(), _terrain.stats_wait,
		water.stats_ms if water else 0.0, water.stats_draw_ms if water else 0.0,
		water._awake.size() if water else 0, water.wet_tiles().size() if water else 0,
		roundi(water.stats_rate * 100.0) if water else 0,
		_terrain.marks.stats_ms if _terrain.marks else 0.0, _terrain.marks.tile_count() if _terrain.marks else 0]


func _make_label(pos: Vector2, font_size: int) -> Label:
	var l := Label.new()
	l.position = pos
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	add_child(l)
	return l


func _process(delta: float) -> void:
	_notice_time -= delta
	_notice.modulate.a = clampf(_notice_time * 2.0, 0.0, 1.0)
	var free := mode == 2
	var fill := 0.0
	var cap := 1.0
	var what := ""
	if free:
		fill = _tool.bucket_fill
		cap = _tool.bucket_capacity
		what = "Brush %.1f m  bucket %s" % [_tool.brush_radius,
				("infinite " + Soil.NAMES[_tool.infinite_material]) if _tool.infinite_bucket
				else "%.2f / %.2f m³ %s" % [fill, cap, _mix_text(_tool.bucket_mix)]]
	elif machine:
		var b := machine.primary_bucket()
		if b:
			fill = b.fill
			cap = b.capacity
			what = "Bucket %s / %s  %.2f t %s" % [_litres(fill), _litres(cap), b.mass_t(), _mix_text(b.load_mix)]
		what = "%s  ·  %s  %s" % [machine.display_name, what, machine.status_text()]
	_warn.visible = not free and machine != null and machine.stability_text() != ""
	if _warn.visible:
		_warn.text = "⚠  " + machine.stability_text()
		var hot := machine.tipped_over or machine.tip_angle > 0.0
		_warn.add_theme_color_override("font_color", Color(1.0, 0.3, 0.2) if hot else Color(1.0, 0.8, 0.2))
	_stab_bg.visible = not free and machine != null
	if machine:
		_stab.size.x = 216.0 * machine.stability
		_stab.color = Color(0.9, 0.2, 0.15).lerp(Color(0.3, 0.85, 0.35), clampf(machine.stability * 2.0, 0.0, 1.0))
	var wet := ""
	if _terrain.moisture > 0.02:
		wet = "· ground %d%% wet" % roundi(_terrain.moisture * 100.0)
	wet += _water_text(free)
	_label.text = "%s   ·   %s   %s %s   FPS %d" % [MODE_NAMES[mode], what,
			"· settling" if _terrain.is_settling() else "", wet, Engine.get_frames_per_second()]
	_bar.size.x = 216.0 * clampf(fill / cap, 0.0, 1.0)
	if free and not _tool.infinite_bucket:
		_bar.color = Soil.mix_color(_tool.bucket_mix)
	elif not free and machine and machine.primary_bucket():
		_bar.color = Soil.mix_color(machine.primary_bucket().load_mix)
	if _stats.visible:
		_update_stats()
	_update_grade(free)
	_help.visible = show_help
	if free:
		_help.text = HELP_FREE
	elif machine:
		_help.text = machine.help_text() + "\n" + HELP_COMMON


## The water the machine is in, and what the pumps are doing.
func _water_text(free: bool) -> String:
	var water := _terrain.water
	if water == null or water.is_dry() and water.pumps.is_empty():
		return ""
	var out := ""
	if not free and machine:
		var deep := water.submerged(machine.global_position)
		if deep > 0.05:
			out += " · in %s of water" % _cm(deep)
	if not water.pumps.is_empty():
		var rate := 0.0
		for p in water.pumps:
			rate += p.rate
		out += " · pumping %d L/s" % roundi(rate * 1000.0) if rate > 0.001 else " · pump waiting for water"
	return out


## "70% clay, 30% topsoil" style summary of a load.
func _mix_text(mix: Array[float]) -> String:
	var t := Soil.total(mix)
	if t <= 1e-6:
		return ""
	var parts: Array[String] = []
	for m in Soil.COUNT:
		var pct := roundi(mix[m] / t * 100.0)
		if pct >= 5:
			parts.append("%d%% %s" % [pct, Soil.NAMES[m].to_lower()])
	return "(" + ", ".join(parts) + ")"


func _litres(v: float) -> String:
	return "%.0f L" % (v * 1000.0) if v < 0.995 else "%.2f m³" % v


# --- Grade readout ---------------------------------------------------------
# Like a machine-control display: while the active bucket is over a job with
# a target level, shows how far its cutting edge, and the ground under it,
# are from that level.

func _build_grade_panel() -> void:
	_grade_panel = PanelContainer.new()
	_grade_panel.anchor_left = 0.5
	_grade_panel.anchor_right = 0.5
	_grade_panel.anchor_top = 1.0
	_grade_panel.anchor_bottom = 1.0
	_grade_panel.offset_left = -190
	_grade_panel.offset_right = 190
	_grade_panel.offset_top = -86
	_grade_panel.offset_bottom = -16
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.05, 0.06, 0.62)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 6
	sb.content_margin_bottom = 8
	_grade_panel.add_theme_stylebox_override("panel", sb)
	add_child(_grade_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	_grade_panel.add_child(v)
	_grade_edge = Label.new()
	_grade_edge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_grade_edge.add_theme_font_size_override("font_size", 22)
	v.add_child(_grade_edge)
	_grade_ground = Label.new()
	_grade_ground.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_grade_ground.add_theme_font_size_override("font_size", 15)
	_grade_ground.add_theme_color_override("font_color", Color(0.88, 0.88, 0.88))
	v.add_child(_grade_ground)
	_grade_panel.visible = false


func _update_grade(free: bool) -> void:
	var g: Dictionary = job_board.active_grade() if job_board else {}
	var b: BucketSoil = machine.primary_bucket() if machine and not free else null
	var vis := not g.is_empty() and b != null and b.has_edge
	if vis:
		var r: Rect2 = g.rect
		vis = r.grow(1.5).has_point(Vector2(b.edge_world.x, b.edge_world.z))
	_grade_panel.visible = vis
	if not vis:
		return
	_grade_panel.offset_top = -86.0 - bottom_inset
	_grade_panel.offset_bottom = -16.0 - bottom_inset
	var level: float = g.level
	var tol: float = g.tol
	var e := b.edge_world.y - level
	var text := ""
	var col := Color.WHITE
	if e > tol:
		text = "▼  Bucket edge %s above level" % _cm(e)
		col = Color(1.0, 0.82, 0.25)
	elif e >= -tol:
		text = "●  Bucket edge on level"
		col = Color(0.4, 1.0, 0.45)
	else:
		text = "▲  Bucket edge %s below level" % _cm(-e)
		col = Color(1.0, 0.5, 0.15) if -e <= g.low else Color(1.0, 0.3, 0.25)
	_grade_edge.text = text
	_grade_edge.add_theme_color_override("font_color", col)
	var r2: Rect2 = g.rect
	if r2.has_point(Vector2(b.edge_world.x, b.edge_world.z)):
		var gd := _terrain.get_height_at(b.edge_world) - level
		if gd > tol:
			_grade_ground.text = "Ground here: %s still to dig" % _cm(gd)
		elif gd >= -tol:
			_grade_ground.text = "Ground here: on level"
		else:
			_grade_ground.text = "Ground here: %s too low" % _cm(-gd)
	else:
		_grade_ground.text = "Outside the job area"


func _cm(m: float) -> String:
	return ("%d cm" % roundi(m * 100.0)) if m < 1.0 else ("%.2f m" % m)
