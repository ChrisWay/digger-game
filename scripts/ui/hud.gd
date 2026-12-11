extends CanvasLayer
## On-screen readouts and control help.

@export var dig_tool_path: NodePath
@export var terrain_path: NodePath
@export var digger_path: NodePath

var mode := 0
var show_help := true

var _label: Label
var _help: Label
var _tool: DigTool
var _terrain: DigTerrain
var _digger: Excavator
var _bar_bg: ColorRect
var _bar: ColorRect

const MODE_NAMES := ["Follow camera", "Cab view", "Free camera + terrain brush"]
const HELP_MACHINE := """Drive       W / S   forward / back      A / D  turn
Slew        ← / →                       Stick  ↑ out / ↓ in
Boom        I up / K down               Bucket J curl (dig) / L dump
Blade       T up / G down
Camera      C cycle   MMB drag look   Wheel zoom
F5 reset    H hide help
Gamepad: left stick slew + stick, right stick boom + bucket (ISO),
         D-pad drive, LB / RB blade, Back camera"""
const HELP_FREE := """LMB dig   RMB dump   [ ] brush size   I infinite bucket   1-4 infinite topsoil / clay / sand / gravel
MMB drag orbit   Shift+MMB pan   Wheel zoom   WASD pan   Q/E rotate
C cycle camera   F5 reset   H hide help"""


func _ready() -> void:
	_tool = get_node(dig_tool_path) as DigTool
	_terrain = get_node(terrain_path) as DigTerrain
	_digger = get_node(digger_path) as Excavator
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
	else:
		fill = _digger.fill
		cap = _digger.bucket_capacity
		what = "Bucket %.0f / %.0f litres %s" % [fill * 1000.0, cap * 1000.0, _mix_text(_digger.load_mix)]
	_label.text = "%s   ·   %s   %s   FPS %d" % [MODE_NAMES[mode], what,
			"· settling" if _terrain.is_settling() else "", Engine.get_frames_per_second()]
	_bar.size.x = 216.0 * clampf(fill / cap, 0.0, 1.0)
	if free and not _tool.infinite_bucket:
		_bar.color = Soil.mix_color(_tool.bucket_mix)
	elif not free:
		_bar.color = Soil.mix_color(_digger.load_mix)
	_help.visible = show_help
	_help.text = HELP_FREE if free else HELP_MACHINE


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
