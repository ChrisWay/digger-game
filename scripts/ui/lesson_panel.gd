class_name LessonPanel
extends CanvasLayer
## The instructor: at the bottom of the screen during a [Lesson], says what to
## do next and shows which controls do it.

## Seconds on a step before its hint shows.
const HINT_AFTER := 12.0

@export var career_path: NodePath

var _lesson: Lesson
var _box: PanelContainer
var _style: StyleBoxFlat
var _title: Label
var _text: RichTextLabel
var _hint: RichTextLabel
var _bar: ProgressBar
var _diagram: ControlDiagram
var _flash := 0.0
var _one_key := RegEx.create_from_string("\\(\\{(\\w+)\\}\\)")
var _chime: AudioStreamPlayer


func _ready() -> void:
	_build()
	var career := get_node(career_path) as Career
	career.level_started.connect(func(l: Level) -> void: _set_lesson(l.job as Lesson))
	career.level_left.connect(func() -> void: _set_lesson(null))


## Height of the screen the panel covers, for other readouts to stay clear.
func covered() -> float:
	return _box.size.y + 16.0 if visible else 0.0


## Out of the way while the level menu is up.
func set_covered_by_menu(on: bool) -> void:
	_box.visible = not on


func _set_lesson(l: Lesson) -> void:
	if _lesson:
		_lesson.step_finished.disconnect(_on_step_finished)
	_lesson = l
	_flash = 0.0
	if l:
		l.step_finished.connect(_on_step_finished)
		_diagram.machine = l.machine
	visible = l != null


func _on_step_finished(_step: LessonStep) -> void:
	_flash = 1.0
	_chime.play()


func _process(delta: float) -> void:
	if _lesson == null:
		return
	visible = _lesson.step() != null
	if not visible:
		return
	var s := _lesson.step()
	var w := _lesson.machine.wheeled
	_title.text = "Step %d of %d  ·  %s" % [_lesson.index + 1, _lesson.steps.size(), s.title]
	_set_text(_text, _fill_in(s.text, w))
	_hint.visible = s.hint != "" and _lesson.step_time > HINT_AFTER
	if _hint.visible:
		_set_text(_hint, "[color=#b9d7ff]Tip: %s[/color]" % _fill_in(s.hint, w))
	_diagram.wanted = s.actions
	_bar.value = _lesson.step_progress * 100.0
	_flash = move_toward(_flash, 0.0, delta * 1.6)
	_style.border_color = Color(0.4, 1.0, 0.45, _flash)


## Replaces {action} with its key or gamepad control.
func _fill_in(text: String, wheeled: bool) -> String:
	if not Controls.using_pad:
		# Keys come in square brackets, which is enough brackets.
		text = _one_key.sub(text, "{$1}", true)
	for action: String in Controls.BINDINGS:
		if text.contains("{%s}" % action):
			var control := Controls.label(action, wheeled)
			if not Controls.using_pad:
				control = "[lb]%s[rb]" % control  # so that I doesn't look like l
			text = text.replace("{%s}" % action, "[color=#ffc94d]%s[/color]" % control)
	return text


func _set_text(l: RichTextLabel, text: String) -> void:
	if l.text != text:
		l.text = text


func _build() -> void:
	visible = false
	_box = PanelContainer.new()
	_box.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_box.offset_bottom = -12
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_style = StyleBoxFlat.new()
	_style.bg_color = Color(0.05, 0.05, 0.06, 0.78)
	_style.set_corner_radius_all(8)
	_style.set_border_width_all(3)
	_style.border_color = Color(0.4, 1.0, 0.45, 0.0)
	_style.content_margin_left = 20
	_style.content_margin_right = 20
	_style.content_margin_top = 10
	_style.content_margin_bottom = 10
	_box.add_theme_stylebox_override("panel", _style)
	add_child(_box)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	_box.add_child(v)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 14)
	_title.add_theme_color_override("font_color", Color(1.0, 0.8, 0.3))
	v.add_child(_title)
	_text = _rich(18)
	v.add_child(_text)
	_hint = _rich(15)
	v.add_child(_hint)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(0, 8)
	_bar.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.4, 0.9, 0.45)
	fill.set_corner_radius_all(3)
	_bar.add_theme_stylebox_override("fill", fill)
	v.add_child(_bar)
	_diagram = ControlDiagram.new()
	v.add_child(_diagram)
	_chime = AudioStreamPlayer.new()
	_chime.stream = make_chime()
	_chime.volume_db = -12.0
	add_child(_chime)


func _rich(font_size: int) -> RichTextLabel:
	var l := RichTextLabel.new()
	l.bbcode_enabled = true
	l.fit_content = true
	l.scroll_active = false
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.custom_minimum_size = Vector2(760, 0)
	l.add_theme_font_size_override("normal_font_size", font_size)
	return l


## Two rising notes, synthesised like the rest of the game's sound.
static func make_chime() -> AudioStreamWAV:
	const RATE := 22050
	var n := int(RATE * 0.45)
	var data := PackedByteArray()
	data.resize(n * 2)
	for k in n:
		var t := float(k) / RATE
		var v := sin(TAU * 660.0 * t) * exp(-t * 12.0)
		if t > 0.11:
			v += sin(TAU * 990.0 * (t - 0.11)) * exp(-(t - 0.11) * 9.0)
		data.encode_s16(k * 2, int(clampf(v * 0.5, -1.0, 1.0) * 32000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = data
	return wav
