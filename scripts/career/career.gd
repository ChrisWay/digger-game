class_name Career
extends Node
## Levels and progress. Training lessons ([Lesson]) teach one skill each and
## unlock the site jobs that need it. Each level has three stars to earn (see
## [enum Level.Goal]); stars add up to a rank. Progress is saved in
## [member save_path].
##
## Outside a level the game is in free dig: every machine, every job on the
## board and the terrain brush, with nothing locked.

signal level_started(level: Level)
## [param earned] are the goals met this time, [param unlocked] the levels it
## opened up.
signal level_finished(level: Level, earned: int, unlocked: Array[Level])
signal level_left

## Times for the second star (s) are GUESSES: about three times what the
## scripted driver in tests/test_lessons.gd needs for the lessons.
const LESSONS := [
	["drive", preload("res://scripts/training/drive_lesson.gd"), "MiniDigger", [], 75.0],
	["levers", preload("res://scripts/training/arm_lesson.gd"), "MiniDigger", ["drive"], 90.0],
	["dig", preload("res://scripts/training/dig_lesson.gd"), "MiniDigger", ["levers"], 120.0],
	["depth", preload("res://scripts/training/trench_lesson.gd"), "MiniDigger", ["dig"], 240.0],
	["blade", preload("res://scripts/training/blade_lesson.gd"), "MiniDigger", ["drive"], 75.0],
	["loader", preload("res://scripts/training/loader_lesson.gd"), "BackhoeLoader", ["drive"], 150.0],
	["backhoe", preload("res://scripts/training/backhoe_lesson.gd"), "BackhoeLoader", ["dig", "loader"], 150.0],
	["truck", preload("res://scripts/training/truck_lesson.gd"), "BigExcavator", ["dig"], 150.0],
	["roller", preload("res://scripts/training/roller_lesson.gd"), "Roller", ["drive"], 120.0],
]
## Site jobs: [id, node under Jobs, machine, needs, time (s, GUESS)].
const JOBS := [
	["footings", "Foundation", "MiniDigger", ["depth"], 1500.0],
	["pad", "Pad", "MiniDigger", ["blade"], 900.0],
	["sand", "SandBay", "BackhoeLoader", ["loader"], 600.0],
	["trucks", "LoadTrucks", "BigExcavator", ["truck"], 600.0],
	["roll", "RollFill", "Roller", ["roller"], 300.0],
]
## [share of all stars needed, name]
const RANKS := [[0.0, "Trainee"], [0.2, "Site hand"], [0.45, "Operator"], [0.7, "Skilled operator"], [1.0, "Master operator"]]

@export var jobs_path: NodePath
@export var machines_path: NodePath
@export var truck_path: NodePath
@export var terrain_path: NodePath
@export var camera_rig_path: NodePath

var levels: Array[Level] = []
## The level being played, or null in free dig.
var current: Level
## Lets the player start any level.
var unlock_all := false
var save_path := "user://career.cfg"
var _tipped := false


func _ready() -> void:
	var terrain := get_node(terrain_path) as DigTerrain
	for d: Array in LESSONS:
		var lesson: Lesson = d[1].new()
		lesson.truck = get_node(truck_path) as DumpTruck
		lesson.rig = get_node(camera_rig_path) as OrbitCamera
		lesson.visible = false
		add_child(lesson)
		lesson.setup(terrain)
		_add_level(d, lesson, true)
		lesson.machine = levels[-1].machine
	for d: Array in JOBS:
		_add_level(d, get_node(jobs_path).get_node(d[1]) as Job, false)
	load_progress()


func _add_level(d: Array, job: Job, training: bool) -> void:
	var l := Level.new()
	l.id = d[0]
	l.job = job
	l.training = training
	l.machine = get_node(machines_path).get_node(d[2]) as Machine
	l.needs = d[3]
	l.par = d[4]
	job.completed.connect(_on_completed.bind(l))
	levels.append(l)


func level(id: String) -> Level:
	for l in levels:
		if l.id == id:
			return l
	return null


func in_group(training: bool) -> Array[Level]:
	var out: Array[Level] = []
	for l in levels:
		if l.training == training:
			out.append(l)
	return out


## "Training 3" or "Job 2".
func heading(l: Level) -> String:
	return "%s %d" % ["Training" if l.training else "Job", in_group(l.training).find(l) + 1]


# --- playing ------------------------------------------------------------

## Notes that [param l] is being played. Main puts the site and the machine
## in place around it.
func begin(l: Level) -> void:
	current = l
	_tipped = false
	level_started.emit(l)


func leave() -> void:
	current = null
	level_left.emit()


func _physics_process(_delta: float) -> void:
	if current == null:
		return
	# Any of them: a site job can be done with whichever machine you like.
	for m in get_node(machines_path).get_children():
		if m is Machine and m.tipped_over:
			_tipped = true


func _on_completed(job: Job, l: Level) -> void:
	if l != current:
		return  # done in free dig, where there's a brush to cheat with
	var earned: int = Level.Goal.FINISH
	if job.elapsed <= l.par:
		earned |= Level.Goal.TIME
	if not _tipped and job.clean():
		earned |= Level.Goal.CLEAN
	var was_locked: Array[Level] = levels.filter(func(x: Level) -> bool: return not is_unlocked(x))
	l.goals |= earned
	l.best_time = job.elapsed if l.best_time <= 0.0 else minf(l.best_time, job.elapsed)
	var unlocked: Array[Level] = was_locked.filter(is_unlocked)
	save_progress()
	level_finished.emit(l, earned, unlocked)


# --- progress -----------------------------------------------------------

func is_unlocked(l: Level) -> bool:
	return unlock_all or missing(l).is_empty()


## The levels still to finish before [param l] unlocks.
func missing(l: Level) -> Array[Level]:
	var out: Array[Level] = []
	for id: String in l.needs:
		var n := level(id)
		if not n.finished():
			out.append(n)
	return out


## The next level worth playing: the first unlocked one not finished yet,
## looking on from [param after] first. Null when everything is done.
func next_level(after: Level = null) -> Level:
	var from := levels.find(after) + 1
	for k in levels.size():
		var l := levels[(from + k) % levels.size()]
		if l != after and not l.finished() and is_unlocked(l):
			return l
	return null


func total_stars() -> int:
	var n := 0
	for l in levels:
		n += l.stars()
	return n


func max_stars() -> int:
	return levels.size() * 3


func rank() -> String:
	var name := ""
	for r: Array in RANKS:
		if total_stars() >= ceili(r[0] * max_stars()):
			name = r[1]
	return name


func save_progress() -> void:
	var f := ConfigFile.new()
	f.set_value("career", "version", 1)
	f.set_value("career", "unlock_all", unlock_all)
	for l in levels:
		if l.goals != 0:
			f.set_value("levels", l.id, {"goals": l.goals, "best_time": l.best_time})
	var err := f.save(save_path)
	if err != OK:
		push_warning("Couldn't save progress to %s: %s" % [save_path, error_string(err)])


func load_progress() -> void:
	for l in levels:
		l.goals = 0
		l.best_time = 0.0
	unlock_all = false
	if not FileAccess.file_exists(save_path):
		return
	var f := ConfigFile.new()
	var err := f.load(save_path)
	# A file of nonsense loads without an error, but as nothing.
	if err == OK and not f.has_section_key("career", "version"):
		err = ERR_FILE_CORRUPT
	if err != OK:
		# Keep the damaged file: the next save would overwrite it.
		push_warning("Couldn't read progress from %s: %s" % [save_path, error_string(err)])
		DirAccess.rename_absolute(ProjectSettings.globalize_path(save_path),
				ProjectSettings.globalize_path(save_path + ".broken"))
		return
	unlock_all = f.get_value("career", "unlock_all", false) == true
	for l in levels:
		var d: Variant = f.get_value("levels", l.id, {})
		if d is Dictionary:
			l.goals = int(d.get("goals", 0)) & 7
			l.best_time = float(d.get("best_time", 0.0))
