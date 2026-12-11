extends CanvasLayer
## Minimal on-screen help and bucket readout.

@export var dig_tool_path: NodePath
@export var terrain_path: NodePath

var _label: Label
var _tool: DigTool
var _terrain: DigTerrain
var _fill := 0.0
var _cap := 1.0


func _ready() -> void:
	_tool = get_node(dig_tool_path) as DigTool
	_terrain = get_node(terrain_path) as DigTerrain
	_tool.bucket_changed.connect(_on_bucket_changed)
	_label = Label.new()
	_label.position = Vector2(12, 10)
	_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	_label.add_theme_constant_override("shadow_offset_x", 1)
	_label.add_theme_constant_override("shadow_offset_y", 1)
	add_child(_label)


func _on_bucket_changed(fill: float, capacity: float) -> void:
	_fill = fill
	_cap = capacity


func _process(_delta: float) -> void:
	var bucket := "infinite" if _tool.infinite_bucket else "%.2f / %.2f m³" % [_fill, _cap]
	_label.text = "\n".join([
		"Bucket: %s   Brush: %.1f m   %s" % [bucket, _tool.brush_radius,
			"settling…" if _terrain.is_settling() else ""],
		"LMB dig   RMB dump   [ ] brush size   I infinite bucket   R reset",
		"MMB drag orbit   Shift+MMB pan   Wheel zoom   WASD pan   Q/E rotate",
		"FPS %d" % Engine.get_frames_per_second(),
	])
