class_name LevelMenu
extends CanvasLayer
## The level menu (Esc) and the results shown at the end of a level. The game
## is paused while the menu is up. Works with a mouse, the keyboard or a
## gamepad.

signal play(level: Level)
signal free_dig
## The menu was opened or closed.
signal toggled(open: bool)

@export var career_path: NodePath

## Seconds between finishing a level and showing the results.
const RESULTS_AFTER := 1.2

var _career: Career
var _root: Control
var _rank: Label
var _stars: Label
var _cards := {}  ## Level -> its Button
var _resume: Button
var _restart: Button
var _free: Button
var _unlock: Button
var _about_title: Label
var _about_text: Label
var _about_goals: VBoxContainer
var _results: Control
var _results_box: VBoxContainer
var _results_wait := 0.0
var _pending: Array = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 10
	_career = get_node(career_path) as Career
	_career.level_finished.connect(func(l: Level, earned: int, unlocked: Array[Level]) -> void:
		_pending = [l, earned, unlocked]
		_results_wait = RESULTS_AFTER)
	_career.level_started.connect(func(_l: Level) -> void: _hide_results())
	_career.level_left.connect(_hide_results)
	_build_menu()
	_build_results()


func is_open() -> bool:
	return _root.visible


func open() -> void:
	_results.visible = false
	_refresh()
	_root.visible = true
	get_tree().paused = true
	toggled.emit(true)
	var to := _career.current if _career.current else _career.next_level()
	(_cards[to if to else _career.levels[0]] as Button).grab_focus()


func close() -> void:
	_root.visible = false
	get_tree().paused = false
	toggled.emit(false)
	# Back to the results if the menu was opened over them.
	if not _pending.is_empty() and _results_wait <= 0.0:
		_show_results()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("menu"):
		get_viewport().set_input_as_handled()
		if is_open():
			close()
		else:
			open()
	elif is_open() and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		close()


func _process(delta: float) -> void:
	if _results_wait > 0.0 and not get_tree().paused:
		_results_wait -= delta
		if _results_wait <= 0.0:
			_show_results()


func _choose(l: Level) -> void:
	if not _career.is_unlocked(l):
		return
	_hide_results()
	close()
	play.emit(l)


func _hide_results() -> void:
	_pending = []
	_results_wait = 0.0
	_results.visible = false


# --- menu ---------------------------------------------------------------

func _refresh() -> void:
	_rank.text = _career.rank()
	_stars.text = "%d of %d stars" % [_career.total_stars(), _career.max_stars()]
	_unlock.text = "Every level unlocked: %s" % ("on" if _career.unlock_all else "off")
	_resume.text = "Resume" if _career.current else "Free dig"
	_restart.visible = _career.current != null
	_free.visible = _career.current != null
	for l: Level in _cards:
		var card: Button = _cards[l]
		var open_ := _career.is_unlocked(l)
		(card.get_meta("stars") as StarRow).goals = l.goals
		(card.get_meta("stars") as StarRow).visible = open_
		var state: Label = card.get_meta("state")
		if not open_:
			state.text = "Locked"
		elif l == _career.current:
			state.text = "Playing"
		else:
			state.text = "Best %s" % _time(l.best_time) if l.finished() else "New"
		# Dimmed rather than disabled, so it can still be read about.
		card.modulate = Color.WHITE if open_ else Color(1, 1, 1, 0.45)


func _describe(l: Level) -> void:
	_about_title.text = "%s: %s" % [_career.heading(l), l.job.title]
	for c in _about_goals.get_children():
		c.queue_free()
	if not _career.is_unlocked(l):
		var names: Array[String] = []
		for m in _career.missing(l):
			names.append("“%s”" % m.job.title)
		_about_text.text = "Finish %s to unlock this level." % " and ".join(names)
		return
	_about_text.text = l.job.brief
	for g: int in Level.Goal.values():
		_about_goals.add_child(_goal_line(l, g, l.goals & g != 0))


func _goal_line(l: Level, goal: int, earned: bool) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var star := Control.new()
	star.custom_minimum_size = Vector2(16, 16)
	star.draw.connect(func() -> void:
		StarRow.draw_star(star, star.size * 0.5, 8.0, StarRow.LIT if earned else StarRow.DARK))
	row.add_child(star)
	row.add_child(_label(l.goal_text(goal), 14, Color.WHITE if earned else Color(1, 1, 1, 0.7)))
	return row


func _build_menu() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.visible = false
	add_child(_root)
	var dim := ColorRect.new()
	dim.color = Color(0.03, 0.035, 0.045, 0.82)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)
	# Scrolls when the window is too small for it all.
	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.follow_focus = true
	_root.add_child(scroll)
	var centre := CenterContainer.new()
	centre.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	centre.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(centre)
	var page := VBoxContainer.new()
	page.custom_minimum_size = Vector2(1120, 0)
	page.add_theme_constant_override("separation", 12)
	centre.add_child(page)

	var top := HBoxContainer.new()
	page.add_child(top)
	var name_ := _label("Digger Game", 34, Color(1.0, 0.8, 0.3))
	name_.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(name_)
	var score := VBoxContainer.new()
	score.add_theme_constant_override("separation", 0)
	top.add_child(score)
	_rank = _label("", 20)
	_rank.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	score.add_child(_rank)
	_stars = _label("", 14, Color(1, 1, 1, 0.7))
	_stars.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	score.add_child(_stars)

	for training: bool in [true, false]:
		page.add_child(_label("Training" if training else "Site jobs", 18, Color(1, 1, 1, 0.85)))
		var grid := GridContainer.new()
		grid.columns = 5
		grid.add_theme_constant_override("h_separation", 10)
		grid.add_theme_constant_override("v_separation", 10)
		page.add_child(grid)
		for l in _career.in_group(training):
			grid.add_child(_card(l))

	var about := PanelContainer.new()
	about.custom_minimum_size = Vector2(0, 158)
	about.add_theme_stylebox_override("panel", _box(Color(1, 1, 1, 0.06), 12))
	page.add_child(about)
	var av := VBoxContainer.new()
	av.add_theme_constant_override("separation", 5)
	about.add_child(av)
	_about_title = _label("", 18, Color(1.0, 0.8, 0.3))
	av.add_child(_about_title)
	_about_text = _label("", 15)
	_about_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	av.add_child(_about_text)
	_about_goals = VBoxContainer.new()
	_about_goals.add_theme_constant_override("separation", 1)
	av.add_child(_about_goals)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	page.add_child(row)
	_resume = _button("Resume", close)
	row.add_child(_resume)
	_restart = _button("Start level again", func() -> void: _choose(_career.current))
	row.add_child(_restart)
	_free = _button("Free dig", func() -> void:
		close()
		free_dig.emit())
	row.add_child(_free)
	row.add_child(_button("Quit", func() -> void: get_tree().quit()))
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(gap)
	_unlock = _button("", func() -> void:
		_career.unlock_all = not _career.unlock_all
		_career.save_progress()
		_refresh())
	row.add_child(_unlock)


func _card(l: Level) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(216, 92)
	b.add_theme_stylebox_override("normal", _box(Color(0.16, 0.17, 0.2, 0.95), 10))
	b.add_theme_stylebox_override("hover", _box(Color(0.24, 0.25, 0.29, 0.98), 10))
	b.add_theme_stylebox_override("pressed", _box(Color(0.3, 0.27, 0.18, 1.0), 10))
	var focus := _box(Color(0, 0, 0, 0), 10)
	focus.set_border_width_all(2)
	focus.border_color = Color(1.0, 0.8, 0.3)
	b.add_theme_stylebox_override("focus", focus)
	var v := VBoxContainer.new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 10)
	v.add_theme_constant_override("separation", 1)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(v)
	v.add_child(_label("%d. %s" % [_career.in_group(l.training).find(l) + 1, l.job.title], 15))
	v.add_child(_label(l.machine.display_name, 12, Color(1, 1, 1, 0.55)))
	var foot := HBoxContainer.new()
	foot.size_flags_vertical = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(foot)
	var stars := StarRow.new(18.0)
	foot.add_child(stars)
	var state := _label("", 12, Color(1, 1, 1, 0.7))
	state.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	state.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	foot.add_child(state)
	b.set_meta("stars", stars)
	b.set_meta("state", state)
	b.pressed.connect(_choose.bind(l))
	b.focus_entered.connect(_describe.bind(l))
	b.mouse_entered.connect(b.grab_focus)
	_cards[l] = b
	return b


# --- results ------------------------------------------------------------

func _build_results() -> void:
	_results = CenterContainer.new()
	_results.set_anchors_preset(Control.PRESET_FULL_RECT)
	_results.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_results.visible = false
	add_child(_results)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(460, 0)
	panel.add_theme_stylebox_override("panel", _box(Color(0.05, 0.05, 0.06, 0.9), 22))
	_results.add_child(panel)
	_results_box = VBoxContainer.new()
	_results_box.add_theme_constant_override("separation", 8)
	panel.add_child(_results_box)


func _show_results() -> void:
	var l: Level = _pending[0]
	var earned: int = _pending[1]
	var unlocked: Array[Level] = _pending[2]
	for c in _results_box.get_children():
		_results_box.remove_child(c)
		c.queue_free()
	_results_box.add_child(_label("%s complete" % l.job.title, 26, Color(1.0, 0.8, 0.3)))
	var row := StarRow.new(44.0, earned)
	row.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_results_box.add_child(row)
	_results_box.add_child(_label("Time %s  ·  best %s" % [_time(l.job.elapsed), _time(l.best_time)], 15))
	for g: int in Level.Goal.values():
		_results_box.add_child(_goal_line(l, g, earned & g != 0))
	if not unlocked.is_empty():
		var names: Array[String] = []
		for u in unlocked:
			names.append("%s (%s)" % [u.job.title, _career.heading(u).to_lower()])
		var t := _label("Unlocked: " + ", ".join(names), 15, Color(0.6, 1.0, 0.5))
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_results_box.add_child(t)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	_results_box.add_child(buttons)
	var next := _career.next_level(l)
	var first: Button
	if next:
		first = _button("Next: %s" % next.job.title, _choose.bind(next))
		buttons.add_child(first)
	var again := _button("Play again", _choose.bind(l))
	buttons.add_child(again)
	buttons.add_child(_button("All levels", open))
	_results.visible = true
	(first if first else again).grab_focus()


# --- helpers ------------------------------------------------------------

func _time(t: float) -> String:
	return "%d:%02d" % [int(t) / 60, int(t) % 60]


func _label(text: String, font_size: int, color := Color.WHITE) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	return l


func _button(text: String, pressed: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 38)
	for state: String in ["normal", "hover", "pressed"]:
		b.add_theme_stylebox_override(state, _box({"normal": Color(0.2, 0.21, 0.25),
				"hover": Color(0.3, 0.31, 0.36), "pressed": Color(0.4, 0.34, 0.18)}[state], 8, 16))
	b.pressed.connect(pressed)
	return b


func _box(color: Color, margin: int, side := -1) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(6)
	s.set_content_margin_all(margin)
	if side >= 0:
		s.content_margin_left = side
		s.content_margin_right = side
	return s
