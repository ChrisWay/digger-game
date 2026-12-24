class_name LevelMenu
extends CanvasLayer
## The menu (Esc) of levels and free dig sites, and the results shown at the
## end of a level. The game is paused while the menu is up. Works with a mouse,
## the keyboard or a gamepad.

signal play(level: Level)
## Carry on with the site played last.
signal free_dig
signal open_site(slot: int)
signal clear_site(slot: int)
## The menu is about to open.
signal opening
## The menu was opened or closed.
signal toggled(open: bool)

@export var career_path: NodePath
@export var sites_path: NodePath
@export var sound_path: NodePath

## Seconds between finishing a level and showing the results.
const RESULTS_AFTER := 1.2

var _career: Career
var _sites: Sites
var _sound: SoundSettings
var _mute: Button
var _volume: HSlider
var _chime: AudioStreamPlayer  ## to hear the volume by
var _root: Control
var _rank: Label
var _stars: Label
var _cards := {}  ## Level -> its Button
var _site_cards: Array[Button] = []
var _resume: Button
var _restart: Button
var _unlock: Button
var _about_title: Label
var _about_text: Label
var _about_goals: VBoxContainer
var _clear: Button
var _clear_slot := -1  ## the site it is about
var _clear_asked := false
var _results: Control
var _results_box: VBoxContainer
var _results_wait := 0.0
var _pending: Array = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 10
	_career = get_node(career_path) as Career
	_sites = get_node(sites_path) as Sites
	_sound = get_node(sound_path) as SoundSettings
	_career.level_finished.connect(func(l: Level, earned: int, unlocked: Array[Level]) -> void:
		_pending = [l, earned, unlocked]
		_results_wait = RESULTS_AFTER)
	_career.level_started.connect(func(_l: Level) -> void: _hide_results())
	_career.level_left.connect(_hide_results)
	_sites.write_failed.connect(func(slot: int, why: String) -> void:
		if is_open():
			_refresh()
			_describe_site(slot)
			_about_text.text = "Site %d couldn't be saved: %s" % [slot + 1, why])
	_build_menu()
	_build_results()
	_sound.changed.connect(_refresh_sound)
	_refresh_sound()


func is_open() -> bool:
	return _root.visible


## Opens the menu on what is being played, or on the site in [param slot].
func open(slot := -1) -> void:
	if not is_open():
		opening.emit()
	_results.visible = false
	_refresh()
	_root.visible = true
	get_tree().paused = true
	toggled.emit(true)
	if slot < 0 and _career.current == null:
		slot = _sites.open_slot
	var to := _career.current if _career.current else _career.next_level()
	var card: Button = _site_cards[slot] if slot >= 0 else _cards[to if to else _career.levels[0]]
	card.grab_focus()
	card.focus_entered.emit()  # it may have had the focus already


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
			_carry_on()
		else:
			open()
	elif is_open() and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_carry_on()


func _process(delta: float) -> void:
	if _results_wait > 0.0 and not get_tree().paused:
		_results_wait -= delta
		if _results_wait <= 0.0:
			_show_results()


## Back to what was being played, or to the last site if nothing was.
func _carry_on() -> void:
	close()
	if not _playing():
		free_dig.emit()


func _playing() -> bool:
	return _career.current != null or _sites.open_slot >= 0


func _choose_site(slot: int) -> void:
	if _sites.problem(slot) != "":
		return
	var there := _career.current == null and slot == _sites.open_slot
	_hide_results()
	close()
	if not there:
		open_site.emit(slot)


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
	_resume.text = "Resume" if _playing() else "Free dig"
	_restart.visible = _career.current != null
	for k in _site_cards.size():
		_refresh_site(k)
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


func _refresh_site(slot: int) -> void:
	var card := _site_cards[slot]
	var info := _sites.info(slot)
	var bad := _sites.problem(slot) != ""
	(card.get_meta("played") as Label).text = "" if info.is_empty() else "Played %s" % _duration(info.played)
	var state: Label = card.get_meta("state")
	if bad:
		state.text = "Can't be opened"
	elif slot == _sites.open_slot:
		state.text = "Playing"
	else:
		state.text = "Empty" if info.is_empty() else _when(info.saved)
	card.modulate = Color(1, 1, 1, 0.45) if bad else Color.WHITE
	var picture: TextureRect = card.get_meta("picture")
	var jpg: PackedByteArray = info.get("picture", PackedByteArray())
	if jpg != picture.get_meta("jpg", PackedByteArray()):
		picture.set_meta("jpg", jpg)
		var img := Image.new()
		picture.texture = ImageTexture.create_from_image(img) \
				if not jpg.is_empty() and img.load_jpg_from_buffer(jpg) == OK else null


func _describe_site(slot: int) -> void:
	_about_title.text = "Free dig: Site %d" % (slot + 1)
	_clear_goals()
	_offer_clear(slot if _sites.used(slot) else -1)
	var info := _sites.info(slot)
	if _sites.problem(slot) != "":
		_about_text.text = "This site can't be opened. %s It is kept in %s" % [_sites.problem(slot),
				ProjectSettings.globalize_path(_sites.path(slot))]
	elif info.is_empty():
		_about_text.text = "Start a new site: every machine, every job and the terrain brush, with nothing locked. " \
				+ "It saves itself as you play."
	else:
		_about_text.text = ("Your holes, heaps and machines are as you left them. This site saves itself as you play, "
				+ "and was last saved %s.") % _when(info.saved)


## Shows the button that empties [param slot] (-1 hides it).
func _offer_clear(slot: int) -> void:
	_clear_slot = slot
	_clear_asked = false
	_clear.visible = slot >= 0
	_clear.text = "Clear this site"


## The first press asks, the second does it.
func _on_clear() -> void:
	if not _clear_asked:
		_clear_asked = true
		_clear.text = "Press again to clear Site %d for good" % (_clear_slot + 1)
		return
	var slot := _clear_slot
	clear_site.emit(slot)
	_refresh()
	_site_cards[slot].grab_focus()
	_describe_site(slot)


func _clear_goals() -> void:
	for c in _about_goals.get_children():
		c.queue_free()


func _describe(l: Level) -> void:
	_offer_clear(-1)
	_about_title.text = "%s: %s" % [_career.heading(l), l.job.title]
	_clear_goals()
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
		var grid := _section(page, "Training" if training else "Site jobs")
		for l in _career.in_group(training):
			grid.add_child(_card(l))
	var plots := _section(page, "Free dig")
	for k in Sites.SLOTS:
		plots.add_child(_site_card(k))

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
	_clear = _button("", _on_clear)
	_clear.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_clear.visible = false
	av.add_child(_clear)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	page.add_child(row)
	_resume = _button("Resume", _carry_on)
	row.add_child(_resume)
	_restart = _button("Start level again", func() -> void: _choose(_career.current))
	row.add_child(_restart)
	row.add_child(_button("Quit", func() -> void: get_tree().quit()))
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(gap)
	_add_sound(row)
	_unlock = _button("", func() -> void:
		_career.unlock_all = not _career.unlock_all
		_career.save_progress()
		_refresh())
	row.add_child(_unlock)


## A button that turns the sound off and on, and a slider for how loud it is.
func _add_sound(row: Container) -> void:
	_mute = _button("", func() -> void:
		_sound.toggle_mute()
		_try_sound())
	_mute.custom_minimum_size.x = 116.0
	row.add_child(_mute)
	_volume = HSlider.new()
	_volume.custom_minimum_size = Vector2(150, 0)
	_volume.size_flags_vertical = Control.SIZE_FILL
	_volume.max_value = 1.0
	_volume.step = 0.05
	_volume.value_changed.connect(func(v: float) -> void:
		_sound.set_volume(v)
		_try_sound())
	row.add_child(_volume)
	_chime = AudioStreamPlayer.new()
	_chime.stream = LessonPanel.make_chime()
	_chime.volume_db = -12.0
	add_child(_chime)


func _refresh_sound() -> void:
	_mute.text = _sound.text()
	_volume.set_value_no_signal(_sound.volume)


func _try_sound() -> void:
	if not _chime.playing:
		_chime.play()


## A heading and the grid for its cards.
func _section(page: Container, title: String) -> GridContainer:
	page.add_child(_label(title, 18, Color(1, 1, 1, 0.85)))
	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	page.add_child(grid)
	return grid


func _card(l: Level) -> Button:
	var b := _blank_card()
	var foot := _fill_card(b, "%d. %s" % [_career.in_group(l.training).find(l) + 1, l.job.title],
			_label(l.machine.display_name, 12, Color(1, 1, 1, 0.55)))
	var stars := StarRow.new(18.0)
	foot.add_child(stars)
	foot.move_child(stars, 0)
	b.set_meta("stars", stars)
	b.pressed.connect(_choose.bind(l))
	b.focus_entered.connect(_describe.bind(l))
	_cards[l] = b
	return b


## A free dig site: like a level's card, on a picture of the site.
func _site_card(slot: int) -> Button:
	var b := _blank_card()
	var picture := TextureRect.new()
	# Inside the border that shows which card is chosen.
	picture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 3)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	picture.modulate = Color(0.62, 0.62, 0.62)
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(picture)
	var played := _label("", 12, Color(1, 1, 1, 0.85))
	_fill_card(b, "Site %d" % (slot + 1), played)
	for l: Label in b.find_children("*", "Label", true, false):
		l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	b.set_meta("picture", picture)
	b.set_meta("played", played)
	b.pressed.connect(_choose_site.bind(slot))
	b.focus_entered.connect(_describe_site.bind(slot))
	_site_cards.append(b)
	return b


func _blank_card() -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(216, 92)
	b.add_theme_stylebox_override("normal", _box(Color(0.16, 0.17, 0.2, 0.95), 10))
	b.add_theme_stylebox_override("hover", _box(Color(0.24, 0.25, 0.29, 0.98), 10))
	b.add_theme_stylebox_override("pressed", _box(Color(0.3, 0.27, 0.18, 1.0), 10))
	var focus := _box(Color(0, 0, 0, 0), 10)
	focus.set_border_width_all(2)
	focus.border_color = Color(1.0, 0.8, 0.3)
	b.add_theme_stylebox_override("focus", focus)
	b.mouse_entered.connect(b.grab_focus)
	return b


## Puts a title and [param second] line on a card, and returns the row at its
## foot. That ends in a label for the card's state (its "state" meta).
func _fill_card(b: Button, title: String, second: Label) -> HBoxContainer:
	var v := VBoxContainer.new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 10)
	v.add_theme_constant_override("separation", 1)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(v)
	v.add_child(_label(title, 15))
	v.add_child(second)
	var foot := HBoxContainer.new()
	foot.size_flags_vertical = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(foot)
	var state := _label("", 12, Color(1, 1, 1, 0.7))
	state.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	state.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	foot.add_child(state)
	b.set_meta("state", state)
	return foot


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

func _duration(t: float) -> String:
	var minutes := int(t / 60.0)
	if minutes < 1:
		return "under a minute"
	return "%d min" % minutes if minutes < 60 else "%d h %d min" % [minutes / 60, minutes % 60]


## [param unix] time as the player's clock had it: "just now", "today 14:05"
## or "3 Mar 14:05".
func _when(unix: float) -> String:
	var now := Time.get_unix_time_from_system()
	if absf(now - unix) < 60.0:
		return "just now"
	var offset: int = Time.get_time_zone_from_system().bias * 60
	var d := Time.get_datetime_dict_from_unix_time(int(unix) + offset)
	var today := Time.get_datetime_dict_from_unix_time(int(now) + offset)
	var clock := "%02d:%02d" % [d.hour, d.minute]
	if d.year == today.year and d.month == today.month and d.day == today.day:
		return "today " + clock
	const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	return "%d %s %s" % [d.day, MONTHS[d.month - 1], clock]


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
