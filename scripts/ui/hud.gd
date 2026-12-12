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
var machine: Machine
var _bar_bg: ColorRect
var _bar: ColorRect
var _stab_bg: ColorRect
var _stab: ColorRect
var _warn: Label

const MODE_NAMES := ["Follow camera", "Cab view", "Free camera + terrain brush"]
const HELP_COMMON := """Camera      C cycle   MMB drag look   Wheel zoom
Tab         switch machine   M next job   R rain   F5 reset site   F11 fullscreen   H hide help
            Bars: bucket load, stability (Backspace rights a tipped machine)"""
const HELP_FREE := """LMB dig   RMB dump   [ ] brush size   I infinite bucket   1-4 infinite topsoil / clay / sand / gravel
MMB drag orbit   Shift+MMB pan   Wheel zoom   WASD pan   Q/E rotate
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


func _make_label(pos: Vector2, font_size: int) -> Label:
	var l := Label.new()
	l.position = pos
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	add_child(l)
	return l


func _process(_delta: float) -> void:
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
	_label.text = "%s   ·   %s   %s %s   FPS %d" % [MODE_NAMES[mode], what,
			"· settling" if _terrain.is_settling() else "", wet, Engine.get_frames_per_second()]
	_bar.size.x = 216.0 * clampf(fill / cap, 0.0, 1.0)
	if free and not _tool.infinite_bucket:
		_bar.color = Soil.mix_color(_tool.bucket_mix)
	elif not free and machine and machine.primary_bucket():
		_bar.color = Soil.mix_color(machine.primary_bucket().load_mix)
	_help.visible = show_help
	if free:
		_help.text = HELP_FREE
	elif machine:
		_help.text = machine.help_text() + "\n" + HELP_COMMON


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
