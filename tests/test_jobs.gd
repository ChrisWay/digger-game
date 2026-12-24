extends SceneTree
## Headless checks that each site job measures progress from the terrain and
## completes when the work is done.
## Run:  godot --headless --path . -s res://tests/test_jobs.gd

var main: Node
var f := 0
var failures := 0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func _physics_process(_dt: float) -> bool:
	f += 1
	if f < 3:
		return false
	var t: DigTerrain = main.get_node("Terrain")
	var board = main.get_node("JobBoard")
	# 1. Footings: carve the pit with a "perfect" operator.
	print("dig the footings")
	board._select(0)
	var job: FoundationJob = board.jobs[0]
	job._check_timer = 0.0
	job._physics_process(0.016)
	check(job.progress < 0.05, "starts at %d%%" % roundi(job.progress * 100))
	var g: Dictionary = board.active_grade()
	check(not g.is_empty() and absf(g.level - (t.global_position.y + job.level)) < 1e-4,
			"grade overlay target is the formation level")
	var mat: ShaderMaterial = t.terrain_material
	check(mat.get_shader_parameter("grade_enabled") == true
			and absf(mat.get_shader_parameter("grade_level") - g.level) < 1e-4, "terrain shader shows the level")
	for i in job._cells:
		var target: float = job.level - 0.02
		if t._ground.Value("height", i) > target:
			t._ground.Remove(i, t._ground.Value("height", i) - target)
	job._check_timer = 0.0
	job._physics_process(0.016)
	check(job.done, "complete once the pit is at depth (%d%%)" % roundi(job.progress * 100))

	print("move the sand")
	board._select(1)
	var sj: StockpileJob = board.jobs[1]
	var lv: Array[float] = t.loose_volumes()
	check(lv[Soil.SAND] >= sj.volume, "sand delivery tipped (%.1f m3)" % lv[Soil.SAND])
	sj._check_timer = 0.0
	sj._physics_process(0.016)
	check(sj.progress < 0.05, "bay starts empty")
	t.deposit(sj.global_position, 1.0, sj.volume + 0.5, Soil.pure(Soil.SAND))
	t.settle_fully()
	sj._check_timer = 0.0
	sj._physics_process(0.016)
	check(sj.done, "complete with %.1f m3 in the bay" % sj._have)

	print("level the pad")
	board._select(2)
	var lj: LevelJob = board.jobs[2]
	lj._check_timer = 0.0
	lj._physics_process(0.016)
	var start_p := lj.progress
	for i in lj._cells:
		t._ground.SetValue("height", i, lj.target_level)
	lj._check_timer = 0.0
	lj._physics_process(0.016)
	check(start_p < 0.9, "natural ground isn't level (%d%%)" % roundi(start_p * 100))
	check(lj.done, "complete once graded")

	print("load the trucks")
	board._select(3)
	var tj: TruckJob = board.jobs[3]
	var truck: DumpTruck = main.get_node("DumpTruck")
	var inside := truck.global_transform * (truck._body_origin + Vector3(0, 0.02, 0))
	var outside := inside + Vector3(0, 0, 6)
	check(not truck.try_catch(outside, [0.0, 0.01, 0.0, 0.0] as Array[float]), "soil beside the truck isn't caught")
	for load in 3:
		var n := 0
		while truck.state == DumpTruck.State.WAITING and n < 1000:
			truck.try_catch(inside, [0.0, 0.05, 0.0, 0.0] as Array[float])
			n += 1
		# Fast-forward the truck's trip.
		for s in 500:
			truck._physics_process(0.1)
	tj._check_timer = 0.0
	tj._physics_process(0.016)
	check(truck.loads_delivered == 3, "%d loads delivered" % truck.loads_delivered)
	check(tj.done, "job complete")

	print("roll the fill")
	board._select(4)
	var cj: CompactJob = board.jobs[4]
	cj._check_timer = 0.0
	cj._physics_process(0.016)
	var fill := 0.0
	for i in cj._cells:
		fill += t._ground.Value("loose", i)
	fill /= maxf(cj._cells.size(), 1)
	check(fill > 0.15, "fill spread on the pad (mean %.0f cm)" % (fill * 100.0))
	check(cj.progress < 0.2, "starts uncompacted (%d%%)" % roundi(cj.progress * 100))
	for i in cj._cells:
		t._ground.SetValue("compaction", i, 1.0)
	cj._check_timer = 0.0
	cj._physics_process(0.016)
	check(cj.done, "complete once rolled")
	if failures == 0:
		print("ALL TESTS PASSED")
	quit(1 if failures > 0 else 0)
	return true
