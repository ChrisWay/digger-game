class_name ControlDiagram
extends Control
## The machine's joysticks and levers, with the key or gamepad control for
## each movement. Whatever the player pushes lights up green, and what the
## current lesson step needs pulses amber.

const CLUSTER_H := 116.0
const KEY_H := 24.0
const GAP := 18.0
const AMBER := Color(1.0, 0.72, 0.15)
const GREEN := Color(0.35, 0.9, 0.4)
const KEY := Color(0.24, 0.25, 0.28)

var machine: Machine:
	set(v):
		machine = v
		_layout_changed()
## Actions the player should be using now.
var wanted: Array[String] = []
var _clusters: Array[Dictionary] = []
var _was_pad := false
var _was_rear := false
var _time := 0.0


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE


func _process(delta: float) -> void:
	if not is_visible_in_tree() or machine == null:
		return
	_time += delta
	var rear: bool = machine.get("rear_mode") == true
	if Controls.using_pad != _was_pad or rear != _was_rear:
		_was_pad = Controls.using_pad
		_was_rear = rear
		_layout_changed()
	queue_redraw()


func _layout_changed() -> void:
	_clusters.clear()
	if machine == null:
		return
	for c in machine.control_layout():
		var d := c.duplicate()
		# On a gamepad pulling the right stick back raises the boom, as in a
		# real cab. The keys are laid out the other way: I, on top, is up.
		if Controls.using_pad and d.has("up") and d.up[0] == "boom_up":
			var t: Array = d.up
			d.up = d.down
			d.down = t
		_clusters.append(d)
	var w := 0.0
	for d in _clusters:
		w += _width(d) + GAP
	custom_minimum_size = Vector2(maxf(w - GAP, 0.0), CLUSTER_H)
	queue_redraw()


func _font() -> Font:
	return get_theme_default_font()


func _text_w(s: String, fs: int) -> float:
	return _font().get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x


func _key_w(entry: Array) -> float:
	return maxf(KEY_H, _text_w(_key(entry), 13) + 12.0)


## Stick directions only need the arrow: the cluster's title names the stick.
func _key(entry: Array) -> String:
	var l: String = Controls.label(entry[0], machine.wheeled)
	for prefix: String in ["left stick ", "right stick ", "D-pad "]:
		l = l.trim_prefix(prefix)
	return l


## Half the width a cluster needs on its left or right.
func _side_w(d: Dictionary, side: String) -> float:
	if not d.has(side):
		var w := 0.0
		for v: String in ["up", "down"]:
			if d.has(v):
				w = maxf(w, maxf(_key_w(d[v]), _text_w(d[v][1], 12)) * 0.5)
		return maxf(w, _text_w(d.title, 12) * 0.5) + 4.0
	return 20.0 + _key_w(d[side]) + 6.0 + _text_w(d[side][1], 12)


func _width(d: Dictionary) -> float:
	return _side_w(d, "left") + _side_w(d, "right")


func _draw() -> void:
	var x := (size.x - custom_minimum_size.x) * 0.5
	for d in _clusters:
		_draw_cluster(d, x + _side_w(d, "left"))
		x += _width(d) + GAP


func _draw_cluster(d: Dictionary, cx: float) -> void:
	var used := false
	for side: String in ["up", "down", "left", "right"]:
		used = used or (d.has(side) and d[side][0] in wanted)
	var alpha := 1.0 if used or wanted.is_empty() else 0.45
	var font := _font()
	var tw := _text_w(d.title, 12)
	draw_string(font, Vector2(cx - tw * 0.5, 11), d.title, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.6 * alpha))
	var c := Vector2(cx, 67)
	var push := Vector2.ZERO
	var dirs := {"up": Vector2.UP, "down": Vector2.DOWN, "left": Vector2.LEFT, "right": Vector2.RIGHT}
	for side: String in dirs:
		if not d.has(side):
			continue
		var entry: Array = d[side]
		var amount := Controls.amount(entry[0], machine.wheeled)
		push += dirs[side] * amount
		var kw := _key_w(entry)
		var capw := _text_w(entry[1], 12)
		var r: Rect2
		var cap: Vector2
		match side:
			"up":
				r = Rect2(c.x - kw * 0.5, c.y - 17 - KEY_H, kw, KEY_H)
				cap = Vector2(r.end.x + 5, r.position.y + 16)
			"down":
				r = Rect2(c.x - kw * 0.5, c.y + 17, kw, KEY_H)
				cap = Vector2(r.end.x + 5, r.position.y + 16)
			"left":
				r = Rect2(c.x - 20 - kw, c.y - KEY_H * 0.5, kw, KEY_H)
				cap = Vector2(r.position.x - 6 - capw, c.y + 4)
			"right":
				r = Rect2(c.x + 20, c.y - KEY_H * 0.5, kw, KEY_H)
				cap = Vector2(r.end.x + 6, c.y + 4)
		var col := KEY
		var a := alpha
		if entry[0] in wanted:
			col = KEY.lerp(AMBER, 0.55 + 0.4 * sin(_time * 5.0))
			a = 1.0
		if amount > 0.05:
			col = GREEN
			a = 1.0
		var box := StyleBoxFlat.new()
		box.bg_color = Color(col, a)
		box.set_corner_radius_all(5)
		draw_style_box(box, r)
		var ink := Color(0.05, 0.05, 0.05) if col.get_luminance() > 0.45 else Color(1, 1, 1, a)
		var label := _key(entry)
		draw_string(font, Vector2(r.get_center().x - _text_w(label, 13) * 0.5, r.get_center().y + 5), label,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 13, ink)
		draw_string(font, cap, entry[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.85 * a))
	# The stick itself leans the way it's pushed.
	if d.has("left"):
		draw_circle(c, 12.0, Color(1, 1, 1, 0.10 * alpha))
		draw_circle(c + push.limit_length(1.0) * 7.0, 7.0, Color(1, 1, 1, 0.75 * alpha))
