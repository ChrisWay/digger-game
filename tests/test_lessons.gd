extends SceneTree
## Plays every training lesson from start to finish with a scripted driver
## that only uses the player's controls, so each one is known to be possible,
## and prints how long it took. Then checks the levels: unlocking, stars and
## saved progress.
## Run:  godot --headless --fixed-fps 60 --path . -s res://tests/test_lessons.gd
## One lesson only: add  -- dig  (the ids are in scripts/career/career.gd).

const TIME_LIMIT := 200.0

var main: Node
var career
var t
var f := 0
var failures := 0
var todo: Array = []
var level
var lesson
var m              ## the machine
var held := {}     ## actions the driver holds now
var last_step := -1
var step_from := 0.0
# The dig cycle's phase, and how long it has lasted.
var phase := 0
var phase_t := 0.0
var memo := {}     ## whatever a lesson's driver has to remember
var finished: Array = []
var ground: Array = []  ## the site as it starts


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func _physics_process(dt: float) -> bool:
	f += 1
	if f < 3:
		return false
	if f == 3:
		career = main.get_node("Career")
		t = main.get_node("Terrain")
		ground = [t.height.duplicate(), t.loose_mat.duplicate(), t.compaction.duplicate()]
		career.save_path = "user://test_career_%d.cfg" % OS.get_process_id()
		career.load_progress()
		main.get_node("Sites").dir = "user://test_lessons_%d" % OS.get_process_id()  # not the player's
		career.level_finished.connect(func(l, earned, unlocked): finished.append([l, earned, unlocked]))
		var only := OS.get_cmdline_user_args()
		for l in career.in_group(true):
			if only.is_empty() or l.id in only:
				todo.append(l)
		if only.is_empty():
			_check_locks()
		return false
	if level == null:
		if todo.is_empty():
			_release_all()
			_check_progress()
			return _finish()
		_start(todo.pop_front())
		return false
	if lesson.done:
		var earned: int = finished[-1][1] if not finished.is_empty() else 0
		check(true, "finished in %.0f s (time for the second star: %.0f s)" % [lesson.elapsed, level.par])
		check(lesson.elapsed <= level.par, "a steady driver earns the time star")
		check(earned & 4 != 0, "done cleanly (%s)" % level.goal_text(4))
		check(not m.can_operate(), "controls are off once it's finished")
		level = null
		_release_all()
		return false
	if lesson.index != last_step:
		if last_step >= 0:
			print("         %5.1f s  %s" % [lesson.elapsed - step_from, lesson.steps[last_step].title])
		last_step = lesson.index
		step_from = lesson.elapsed
		memo.erase("step")
	if lesson.elapsed > TIME_LIMIT:
		check(false, "stuck on “%s” (%d%%)" % [lesson.step().title, lesson.step_progress * 100])
		level = null
		_release_all()
		return false
	var want := {}
	phase_t += dt
	call("_play_" + level.id, want)
	_hold(want)
	if "trace" in OS.get_cmdline_user_args() and f % 60 == 0:
		_trace(want)
	return false


## Add  -- <id> trace  to see what the driver is up to, once a second.
func _trace(want: Dictionary) -> void:
	var line := "%6.1f s  %s %d%%  phase %d  at %s  " % [lesson.elapsed, lesson.step().title,
			lesson.step_progress * 100, phase, m.global_position - lesson.start_pos]
	for j in ["slew", "boom", "stick", "bucket", "lift", "tilt", "blade_height"]:
		if m.get(j) != null:
			line += "%s %.2f  " % [j, m.get(j)]
	var b = m.primary_bucket()
	if b:
		line += "fill %.2f  free %.2f  edge %.2f above ground  " % [b.fill / b.capacity, b.resistance,
				b.edge_world.y - t.get_height_at(b.edge_world)]
	print(line, want)


func _start(l) -> void:
	level = l
	lesson = l.job
	print(career.heading(l), ": ", lesson.title)
	main.play_level(l)
	m = l.machine
	last_step = -1
	phase = 0
	phase_t = 0.0
	memo.clear()
	check(main.active == m and m.can_operate(), "starts in the %s" % m.display_name)


func _finish() -> bool:
	if FileAccess.file_exists(career.save_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(career.save_path))
	var sites = main.get_node("Sites")
	if DirAccess.dir_exists_absolute(sites.dir):
		sites.erase(0)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(sites.dir))
	if failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if failures > 0 else 0)
	return true


# --- driving ------------------------------------------------------------

func _hold(want: Dictionary) -> void:
	for a in held:
		if not want.has(a):
			Input.action_release(a)
	for a in want:
		Input.action_press(a, want[a])
	held = want


func _release_all() -> void:
	_hold({})


## A single press, for buttons handled as events.
func _tap(action: String) -> void:
	for down in [true, false]:
		var ev := InputEventAction.new()
		ev.action = action
		ev.pressed = down
		Input.parse_input_event(ev)


## Once per step, half a second in.
func _tap_once(action: String) -> void:
	if not memo.has("step") and lesson.step_time > 0.5:
		memo.step = true
		_tap(action)


## Moves joints towards [param pose] (degrees), returns true when there.
func _aim(want: Dictionary, pose: Dictionary, within := 3.0) -> bool:
	const LEVERS := {"slew": ["slew_right", "slew_left"], "boom": ["boom_down", "boom_up"],
		"stick": ["stick_in", "stick_out"], "bucket": ["bucket_curl", "bucket_dump"],
		"lift": ["boom_down", "boom_up"], "tilt": ["bucket_dump", "bucket_curl"]}
	var there := true
	for joint in pose:
		var off: float = pose[joint] - m.get(joint)
		if absf(off) > within:
			there = false
		if absf(off) > within * 0.5:
			want[LEVERS[joint][1 if off > 0.0 else 0]] = clampf(absf(off) / 12.0, 0.25, 1.0)
	return there


func _bearing(to: Vector3, from: Vector3 = m.global_position) -> float:
	var d: Vector3 = to - from
	var fwd: Vector3 = -m.global_basis.z
	# Positive = to the right.
	return rad_to_deg(Vector2(fwd.x, fwd.z).angle_to(Vector2(d.x, d.z)))


func _go(want: Dictionary, to: Vector3, pace := 1.0) -> void:
	var off := _bearing(to)
	if absf(off) > 2.0:
		want["turn_right" if off > 0.0 else "turn_left"] = clampf(absf(off) / 15.0, 0.2, 1.0)
	if m.wheeled or absf(off) < 20.0:
		want["drive_forward"] = pace


func _next_phase(n: int) -> void:
	phase = n
	phase_t = 0.0


## Joint angles that put an open bucket over [param spot] from where the
## machine stands now, with the boom at [param boom].
func _over(spot: Vector3, boom: float, behind := false) -> Dictionary:
	var pivot: Vector3 = m._kingpost.global_position if behind else m.global_position
	var slew := -_bearing(spot, pivot)
	if behind:
		slew = wrapf(slew + 180.0, -180.0, 180.0)
	var pose := {"slew": slew, "boom": boom, "stick": -130.0, "bucket": -40.0}
	var far: float = lesson._flat_distance(spot, pivot)
	while pose.stick < -45.0 and lesson._flat_distance(lesson._edge_at(pose), pivot) < far:
		pose.stick += 3.0
	pose.erase("bucket")
	return pose


## Digs in front and dumps on [param spot] over and over, with the boom at
## [param boom]. [param bite] is how deep the teeth go in.
func _dig(want: Dictionary, spot: Vector3, boom: float, bite: float, reach := -70.0) -> void:
	var e: Vector3 = lesson._edge_now()
	var b = m.primary_bucket()
	var ground: float = t.get_height_at(e)
	var behind: bool = m.get("rear_mode") == true
	if phase < 4 or not memo.has("dump"):
		memo.dump = _over(spot, boom, behind)
	var dump: Dictionary = memo.dump
	match phase:
		0:  # reach out
			if _aim(want, {"slew": 0.0, "boom": 28.0, "stick": reach, "bucket": -15.0}):
				_next_phase(1)
		1:  # teeth in
			_aim(want, {"stick": reach, "bucket": -15.0})
			want["boom_down"] = 0.7
			if e.y < ground - bite or b.fill > b.capacity * 0.4 or phase_t > 4.0:
				_next_phase(2)
		2:  # pull and curl
			_aim(want, {"stick": -135.0})
			if m.stick < reach - 18.0:
				_aim(want, {"bucket": -110.0})
			if b.resistance < 0.25:
				want["boom_up"] = 0.5
			if b.fill > b.capacity * 0.95 or m.stick < -128.0 or phase_t > 9.0:
				_next_phase(3)
		3:  # curl in and lift
			_aim(want, {"bucket": -125.0})
			if m.bucket < -95.0:
				_aim(want, {"boom": maxf(dump.boom, 40.0), "bucket": -125.0})
			if m.boom > dump.boom - 4.0 and m.bucket < -115.0 and phase_t > 1.0 or phase_t > 8.0:
				_next_phase(4 if b.fill > b.capacity * 0.2 else 0)
		4:  # swing over
			if _aim(want, {"slew": dump.slew, "boom": dump.boom, "stick": dump.stick, "bucket": -110.0}) and phase_t > 1.0:
				memo.over = memo.get("over", 0.0) + 1.0
				if memo.over > 70.0:
					memo.over = 0.0
					_next_phase(5)
		5:  # dump
			if _aim(want, {"slew": dump.slew, "boom": dump.boom, "stick": dump.stick, "bucket": 25.0}) and phase_t > 1.5 \
					and b.fill < b.capacity * 0.1 or phase_t > 6.0:
				_next_phase(0)


func _play_drive(want: Dictionary) -> void:
	match lesson.index:
		0: _go(want, lesson._at(0.0, 5.0))
		1: want["turn_right"] = 0.6
		2: _go(want, lesson._at(5.0, 8.5))
		3: want["drive_back"] = 1.0
		_: _tap_once("camera_cycle")


func _play_levers(want: Dictionary) -> void:
	var i: int = lesson.index
	if i < 8:
		want[["boom_up", "boom_down", "stick_out", "stick_in", "bucket_dump", "bucket_curl", "slew_left", "slew_right"][i]] = 1.0
	else:
		_aim(want, [{"slew": 0.0, "boom": 45.0, "stick": -60.0, "bucket": -20.0},
				{"slew": 60.0, "boom": 28.0, "stick": -100.0, "bucket": -50.0},
				{"slew": -50.0, "boom": 18.0, "stick": -70.0, "bucket": -20.0}][i - 8], 1.0)


func _play_dig(want: Dictionary) -> void:
	_dig(want, lesson._bay, 32.0, 0.12)


func _play_depth(want: Dictionary) -> void:
	# Slices the trench from the far end to the near one, 10 cm at a time and
	# never below the level, keeping the teeth on a flat line.
	const FAR := 3.05
	const NEAR := 1.85
	var level_y: float = lesson._level + t.global_position.y - 0.01
	var b = m.primary_bucket()
	if phase >= 3:
		_dig(want, lesson._at(3.2, 0.5), 32.0, 0.0)
		return
	if phase == 0:
		# Start where there is most left to dig.
		var r := FAR
		var most := -INF
		for k in 7:
			var at := lerpf(FAR, NEAR, k / 6.0)
			var left: float = t.get_height_at(lesson._at(0.09, at)) - level_y
			if left > most + 0.05:
				most = left
				r = at
		memo.r = minf(r + 0.15, FAR)
		if _aim(want, _reach_to(memo.r, level_y + 0.75)):
			_next_phase(1)
	elif phase == 1:
		memo.y = maxf(level_y, t.get_height_at(lesson._at(0.09, memo.r)) - 0.1) if phase_t < 0.05 else memo.y
		if _aim(want, _reach_to(memo.r, memo.y), 1.5) or phase_t > 4.0:
			_next_phase(2)
	else:
		if _aim(want, _reach_to(memo.r, memo.y), 5.0):
			memo.r -= 0.012
		if b.fill > b.capacity or memo.r < NEAR or phase_t > 12.0:
			_next_phase(3)


## Joint angles that put the teeth [param r] metres ahead at world height
## [param y], pointing down and back a little.
func _reach_to(r: float, y: float) -> Dictionary:
	const ATTITUDE := -85.0
	var pose := {"slew": 0.0, "boom": m.boom, "stick": m.stick}
	var off := func(p: Dictionary) -> Vector2:
		p.bucket = clampf(ATTITUDE - p.boom - p.stick, -150.0, 30.0)
		var e: Vector3 = lesson._edge_at(p)
		return Vector2(lesson._flat_distance(e, m.global_position), e.y) - Vector2(r, y)
	for k in 10:
		var now: Vector2 = off.call(pose)
		var by_boom: Vector2 = off.call({"slew": 0.0, "boom": pose.boom + 1.0, "stick": pose.stick}) - now
		var by_stick: Vector2 = off.call({"slew": 0.0, "boom": pose.boom, "stick": pose.stick + 1.0}) - now
		var det := by_boom.cross(by_stick)
		if absf(det) < 1e-7:
			break
		pose.boom = clampf(pose.boom - clampf(now.cross(by_stick) / det, -15.0, 15.0), -38.0, 62.0)
		pose.stick = clampf(pose.stick - clampf(by_boom.cross(now) / det, -15.0, 15.0), -160.0, -30.0)
	off.call(pose)
	return pose


func _play_blade(want: Dictionary) -> void:
	match lesson.index:
		0:
			want["blade_down"] = 0.6
		1:
			# Runs forward through the ring with the blade just off the
			# ground, and back again.
			var gap: float = lesson._blade_gap()
			var ahead: float = (m.global_position - lesson._at(0.0, 0.0)).dot(-m.global_basis.z)
			if not memo.has("back"):
				memo.back = false
			if ahead > 5.0:
				memo.back = true
			elif ahead < 1.0:
				memo.back = false
			if memo.back:
				want["drive_back"] = 1.0
			else:
				want["drive_forward"] = 1.0
				if gap > 0.04 and m.bucket_soil.resistance > 0.6:
					want["blade_down"] = 0.4
				elif m.bucket_soil.resistance < 0.4:
					want["blade_up"] = 0.5
		2:
			want["blade_up"] = 1.0
		3:
			want["drive_back"] = 1.0


func _play_loader(want: Dictionary) -> void:
	match lesson.index:
		0: _aim(want, {"lift": -18.0, "tilt": 25.0})
		1: _go(want, lesson._at(0.0, 6.0), 0.6)
		2: _go(want, lesson._at(-4.0, 13.5), 0.6)
		3:
			if m.speed > 0.05:
				want["drive_back"] = 0.6
		4: _aim(want, {"lift": -29.0, "tilt": 0.0}, 2.0)
		5:
			_go(want, lesson._pile, 0.5)
			if m.primary_bucket().fill > 0.25:
				_aim(want, {"tilt": 20.0})
		6: _aim(want, {"lift": -8.0, "tilt": 40.0})
		7:
			# Back out, then drive to the bay; back up again if it's too
			# tight to turn.
			_aim(want, {"lift": -5.0, "tilt": 40.0})
			var to: Vector3 = lesson._bay
			var far: float = lesson._flat_distance(m.global_position, to)
			if not memo.has("back"):
				memo.back = true
				memo.from = m.global_position
			if memo.back:
				want["drive_back"] = 0.7
				# Reversing with the wheels turned away swings the nose round.
				want["turn_left" if _bearing(to) > 0.0 else "turn_right"] = 1.0
				if absf(_bearing(to)) < 25.0 and far > 6.0 or m.global_position.distance_to(memo.from) > 12.0:
					memo.back = false
			else:
				_go(want, to, 0.4)
				if far < 6.0 and absf(_bearing(to)) > 40.0:
					memo.back = true
					memo.from = m.global_position
		8:
			if m.speed > 0.05:
				want["drive_back"] = 0.4
			if _aim(want, {"lift": 8.0}):
				_aim(want, {"lift": 8.0, "tilt": -45.0})


func _play_backhoe(want: Dictionary) -> void:
	var last: int = lesson.steps.size() - 1
	if lesson.index == 0 or lesson.index == last:
		_tap_once("swap_seat")
	elif lesson.index == last - 1:
		_aim(want, {"slew": 0.0, "boom": 55.0, "stick": -150.0, "bucket": -120.0})
	else:
		_dig(want, lesson._bay, 35.0, 0.2, -85.0)


func _play_truck(want: Dictionary) -> void:
	if lesson.index == 0:
		_aim(want, {"slew": 80.0}, 4.0)
		return
	var truck = lesson.truck
	_dig(want, truck.global_transform * truck._body_origin, 48.0, 0.4)


func _play_roller(want: Dictionary) -> void:
	match lesson.index:
		0, 2: _tap_once("swap_seat")
		1:
			var ahead: float = (m.global_position - lesson._at(0.0, 0.0)).dot(-m.global_basis.z)
			if ahead > 10.0 and not memo.get("back", false):
				memo.back = true
				memo.runs = memo.get("runs", 0) + 1
			elif ahead < 3.0:
				memo.back = false
			if memo.get("back", false):
				want["drive_back"] = 1.0
			else:
				# Down the middle first, then along each edge.
				_go(want, lesson._at([0.0, 0.5, -0.5][memo.get("runs", 0) % 3], 16.0))
		3: _go(want, lesson._at(0.0, 13.5))


# --- levels -------------------------------------------------------------

func _check_locks() -> void:
	print("levels")
	check(career.levels.size() == 14, "%d levels" % career.levels.size())
	var open_: Array = career.levels.filter(career.is_unlocked)
	check(open_.size() == 1 and open_[0].id == "drive", "a new player can only start with the first lesson")
	check(career.next_level() == open_[0], "and is offered it")
	var ids: Array = career.levels.map(func(l): return l.id)
	for l in career.levels:
		for n in l.needs:
			if not n in ids:
				check(false, "%s needs unknown level %s" % [l.id, n])
	career.unlock_all = true
	check(career.levels.all(career.is_unlocked), "the menu can unlock everything")
	career.unlock_all = false


func _check_progress() -> void:
	if finished.size() < career.in_group(true).size():
		return
	print("progress")
	check(career.levels.all(career.is_unlocked), "finishing the training unlocks every site job")
	check(career.next_level().id == "footings", "the first site job comes next")
	var stars: int = career.total_stars()
	check(stars >= 9, "%d stars, rank %s" % [stars, career.rank()])
	# A site job played as a level.
	var l = career.level("sand")
	main.play_level(l)
	check(main.active == l.machine and main.job_board.current == l.job, "a site job starts with its machine")
	l.job.elapsed = l.par + 1.0
	t.deposit(l.job.global_position, 1.0, l.job.volume + 0.5, Soil.pure(Soil.SAND))
	t.settle_fully()
	l.job._check_timer = 0.0
	l.job._physics_process(0.016)
	check(l.goals == 5, "finished too slowly: two stars, not the one for time")
	# Doing it again quickly but badly keeps the stars already earned.
	main.play_level(l)
	check(not l.job.done and l.job.progress == 0.0 and l.machine.can_operate(), "playing it again starts from scratch")
	career._tipped = true
	t.deposit(l.job.global_position, 1.0, l.job.volume + 0.5, Soil.pure(Soil.SAND))
	t.settle_fully()
	l.job._check_timer = 0.0
	l.job._physics_process(0.016)
	check(finished[-1][1] == 3 and l.goals == 7, "a second go adds the time star and keeps the clean one")
	# Free dig: jobs can be done for fun without touching progress.
	main.free_dig()
	check(career.current == null and main.job_board.level_name == "", "back in free dig")
	check(t.height == ground[0] and t.loose_mat == ground[1] and t.compaction == ground[2],
			"with the ground exactly as it started")
	var stale := 0
	var shown: Array = t._chunk_shapes.map(func(s): return s.map_data)
	t._rebuild_all()
	for k in shown.size():
		if shown[k] != t._chunk_shapes[k].map_data:
			stale += 1
	check(stale == 0, "and drawn that way (%d stale chunks)" % stale)
	var pad = career.level("pad")
	pad.job.completed.emit(pad.job)
	check(not pad.finished(), "jobs done in free dig don't count")
	# Saving.
	stars = career.total_stars()
	var best: float = career.level("drive").best_time
	career.load_progress()
	check(career.total_stars() == stars and absf(career.level("drive").best_time - best) < 1e-3, "progress survives a reload")
	var file := FileAccess.open(career.save_path, FileAccess.WRITE)
	file.store_string("not [ a save")
	file.close()
	career.load_progress()
	var kept: String = career.save_path + ".broken"
	check(career.total_stars() == 0 and FileAccess.file_exists(kept), "a damaged save starts afresh and is kept aside")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(kept))
	# The menu.
	var menu = main.get_node("LevelMenu")
	menu.open()
	check(paused and menu.is_open(), "the menu pauses the game")
	menu.close()
	check(not paused, "and closing it carries on")
