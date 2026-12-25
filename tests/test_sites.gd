extends SceneTree
## Headless checks of the saved free dig sites: a worked site comes back as it
## was (ground, machines and their loads, truck, jobs, weather), also in a new
## game and after playing a level, and so do its water and pumps. Checks slots,
## clearing, resets, files from before something was added to the game, and files
## that can't be used.
## Run:  godot --headless --path . -s res://tests/test_sites.gd

const GROUND := ["height", "loose", "loose_mat", "layers", "grass", "compaction", "orig", "sand_mask"]

var main: Node
var t
var sites
var menu
var folder := "user://test_sites_%d" % OS.get_process_id()
var failures := 0
var was := {}
var fresh: PackedFloat32Array  ## the ground as the game starts


func _initialize() -> void:
	_run()


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


## Starts the game afresh.
func _new_game() -> void:
	if main:
		main.queue_free()
		await process_frame
	paused = false
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	t = main.get_node("Terrain")
	sites = main.get_node("Sites")
	menu = main.get_node("LevelMenu")
	main.get_node("Career").save_path = folder.path_join("career.cfg")
	main.get_node("Career").load_progress()
	sites.dir = folder
	await _frames(3)
	fresh = t.read_all("height")


func _frames(n: int) -> void:
	for k in n:
		await physics_frame


func _machine(id: String):
	return main.get_node("Machines/" + id)


## Everything that has to come back.
func _look() -> Dictionary:
	var out := {"moisture": t.moisture, "volume": t.soil_volume()}
	for a: String in GROUND:
		out[a] = t.read_all(a)
	out.layer_mat = t.save_state().layer_mat
	for m in main.machines:
		out[m.name] = m.save_state()
	for id: String in ["DumpTruck", "Weather", "JobBoard", "SoilParticles"]:
		out[id] = main.get_node(id).save_state()
	out.pegs = main.job_board.jobs[0].get_children().filter(func(c): return not c.is_queued_for_deletion()) \
			.map(func(c): return c.global_position)
	return out


func _compare(now: Dictionary, what: String) -> void:
	for a: String in GROUND:
		if now[a] != was[a]:
			check(false, "%s: %s is the same" % [what, a])
	check(now.height == was.height and now.loose_mat == was.loose_mat and now.layer_mat == was.layer_mat,
			"%s: the ground is the same" % what)
	for id: String in ["MiniDigger", "BackhoeLoader", "BigExcavator", "Roller"]:
		var a: Dictionary = now[id]
		var b: Dictionary = was[id]
		check(a.pos.distance_to(b.pos) < 0.02 and is_equal_approx(a.yaw, b.yaw) and a.pose == b.pose
				and a.loads == b.loads and a.get("tip") == b.get("tip"), "%s: %s is as it was" % [what, id])
	for id: String in ["DumpTruck", "Weather", "SoilParticles"]:
		check(str(now[id]) == str(was[id]), "%s: %s is as it was" % [what, id])
	check(now.JobBoard == was.JobBoard, "%s: the jobs are where they were" % what)
	check(now.pegs == was.pegs and now.pegs.size() == 8, "%s: the pegs and string are where they were" % what)
	check(absf(now.moisture - was.moisture) < 1e-9, "%s: the ground is as wet" % what)


func _run() -> void:
	await _new_game()
	print("a worked site comes back")
	check(sites.latest() == 0, "a new player starts in the first slot")
	main.free_dig()
	check(sites.open_slot == 0 and not sites.used(0), "it is a new site")
	await _work()
	was = _look()
	var t0 := Time.get_ticks_usec()
	main.save_site()
	var t1 := Time.get_ticks_usec()
	sites.finish_writing()
	var t2 := Time.get_ticks_usec()
	print("  saving takes %.1f ms, and %.0f ms in the background, for %.1f MB" % [(t1 - t0) / 1000.0,
			(t2 - t1) / 1000.0, FileAccess.get_file_as_bytes(sites.path(0)).size() / 1e6])
	main.play_level(main.career.levels[0])
	check(sites.open_slot == -1 and _look().volume != was.volume, "a level starts on clean ground")
	check(main.get_node("SoilParticles")._count == 0, "without soil in the air")
	check(_machine("MiniDigger").bucket_soil.fill == 0.0, "and with empty buckets")
	await _frames(5)
	t0 = Time.get_ticks_usec()
	main.open_site(0)
	print("  opening takes %.0f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	check(main.career.current == null, "opening the site leaves the level")
	_compare(_look(), "after a level")
	check(main.active == _machine("BigExcavator"), "the same machine is in use")

	print("and in a new game")
	await _new_game()
	check(sites.latest() == 0 and sites.info(0).played > 0.0, "the site is listed")
	main.free_dig()
	_compare(_look(), "new game")
	var meshes_ok := true
	for c in t.chunks._shapes.size():
		meshes_ok = meshes_ok and t.chunks._shapes[c].map_data == t._ground.ChunkHeights(c)
	check(meshes_ok, "collision matches the ground everywhere")
	await _frames(240)
	var now := _look()
	check(absf(_total(now) - _total(was)) < 1e-3, "no soil lost or gained as play goes on (%.6f m3)"
			% (_total(now) - _total(was)))
	var moved := 0.0
	for id: String in ["MiniDigger", "BackhoeLoader", "BigExcavator", "Roller"]:
		moved = maxf(moved, now[id].pos.distance_to(was[id].pos))
	check(moved < 0.05, "machines stay where they were left (%.3f m)" % moved)
	check(_machine("BigExcavator").propped and absf(_machine("BigExcavator").tip_angle - was.BigExcavator.tip.angle) < 0.02,
			"the excavator still holds itself up on its bucket")
	check(_machine("Roller").tipped_over, "the roller is still on its side")
	main.reset_site()
	check(t.read_all("height") == fresh and t.read_all("orig") == was.orig, "a reset gives the starting ground")
	main._since_save = 0.0  # keep the file as it is, for later

	print("slots")
	main.open_site(2)
	check(t.read_all("height") == fresh and t.moisture == 0.0 and not main.get_node("Weather").raining,
			"another slot is a new, dry site")
	var first_was := FileAccess.get_md5(sites.path(0))
	await _frames(2)
	t.deposit(Vector3(5, 0, 5), 1.0, 2.0)
	menu.open()
	sites.finish_writing()
	check(FileAccess.file_exists(sites.path(2)), "opening the menu saves it")
	check(sites.latest() == 2, "it is now the last one played")
	var saved_at: float = sites.info(2).saved
	menu.close()
	main.save_site()
	check(sites.info(2).saved == saved_at, "and it isn't saved again without playing on")
	await _frames(3)
	main.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	check(sites.info(2).saved > saved_at, "closing the game saves it")
	main._since_save = main.SAVE_EVERY
	saved_at = sites.info(2).saved
	await process_frame
	await process_frame
	check(sites.info(2).saved > saved_at, "it is saved every so often")
	var h: PackedFloat32Array = t.read_all("height")
	_f5()
	check(t.read_all("height") == h, "F5 asks first")
	_f5()
	check(t.read_all("height") == fresh, "and then clears the ground")
	menu.open(2)
	menu._on_clear()
	check(sites.used(2), "clearing a slot asks first")
	menu._on_clear()
	check(not sites.used(2) and not FileAccess.file_exists(sites.path(2)), "and then empties it")
	menu.close()
	check(FileAccess.get_md5(sites.path(0)) == first_was, "the first site hasn't changed")

	print("a flooded site")
	var w = main.get_node("Water")
	main.open_site(2)
	check(w.is_dry(), "a new site is dry")
	var at := Vector3(-2.0, 0.0, -30.0)
	var level: float = t.get_height_at(at) - 1.0
	for z in 8:
		for x in 8:
			t.carve(at + Vector3(x - 3.5, 0.0, z - 3.5) * 0.4, 0.45, level)
	t.settle_fully()
	w.pour(at, 4.0, 1.0)
	w.run(15.0)
	w.toggle_pump(at)
	await _frames(20)
	var water: float = w.volume()
	main.save_site()
	sites.finish_writing()
	main.play_level(main.career.levels[0])
	check(w.is_dry() and w.pumps.is_empty(), "a level starts dry")
	await _new_game()
	w = main.get_node("Water")
	main.open_site(2)
	check(water > 3.0 and absf(w.volume() - water) < 1e-3, "the water comes back in a new game (%.3f, %.3f m3)"
			% [w.volume(), water])
	check(w.pumps.size() == 1, "and so does the pump")
	await _frames(60)
	check(w.pumps[0].running and w.volume() < water - 0.05, "which carries on pumping")
	main.clear_site(2)
	check(w.is_dry() and w.pumps.is_empty(), "clearing the site dries it")
	main._since_save = 0.0

	print("files from other versions, and broken ones")
	var good := FileAccess.get_file_as_bytes(sites.path(0))
	var things: Dictionary = sites.load_site(0)
	for id: String in ["Weather", "SoilParticles", "DigTool", "Machines/Roller", "JobBoard", "View"]:
		things.erase(id)
	things["Something removed since"] = {"a": 1}
	sites.save_site(1, sites.info(0), things)
	main.open_site(1)
	check(sites.open_slot == 1 and t.read_all("height") == was.height, "a file without newer things opens")
	check(not _machine("Roller").tipped_over, "and those start as new")
	check(t.read_all("layers") == was.layers and was.layers.count(0) < was.layers.size() - 50, "with its soil in layers")
	var rows: PackedFloat32Array = things.Terrain.layer_mat
	things.Terrain.layer_mat = rows.slice(4)
	check(not t.fits(things.Terrain), "but not if some of them are missing")
	things.Terrain.erase("layers")
	things.Terrain.erase("layer_mat")
	sites.save_site(1, sites.info(0), things)
	main.open_site(1)
	check(sites.open_slot == 1 and t.read_all("loose_mat") == was.loose_mat and t.read_all("layers").count(0) == t.read_all("layers").size(),
			"so does one from before soil had layers, with it all mixed")
	var older: Dictionary = sites.load_site(0)
	var wide := DigTerrain.new()
	wide.cells = t.cells / 2
	wide.chunk_cells = 64
	root.add_child(wide)
	var hole := Vector3(20, 0, -20)
	var grass := wide.get_height_at(hole)
	for k in 10:
		wide.carve(hole, 1.0, grass - 0.1 * (k + 1), 5.0)
	wide.deposit(hole + Vector3(4, 0, 0), 1.0, 2.0, Soil.pure(Soil.SAND))
	wide.settle_fully()
	older.Terrain = wide.save_state()
	sites.save_site(1, sites.info(0), older)
	main.open_site(1)
	check(sites.open_slot == 1 and sites.problem(1) == "", "one from before the cells were this small opens too")
	check(absf(t.get_height_at(hole) - wide.get_height_at(hole)) < 1e-4 and t.get_height_at(hole) < grass - 0.7,
			"with its hole (%.2f m deep)" % (grass - t.get_height_at(hole)))
	check(absf(t.loose_volumes()[Soil.SAND] - wide.loose_volumes()[Soil.SAND]) < 1e-3, "and all of its sand")
	await _frames(20)
	main.save_site()
	sites.finish_writing()
	check(sites.load_site(1).Terrain.cells == t.cells, "and is saved with the small ones from then on")
	wide.queue_free()
	var cut := good.slice(0, good.size() / 2)
	_refuses(cut, "half a file")
	_refuses(good.slice(0, 9), "a few bytes")
	_refuses(PackedByteArray(), "an empty file")
	var junk := PackedByteArray()
	for k in 5000:
		junk.append((k * 7919) % 251)
	_refuses(junk, "a file of something else")
	var newer := good.duplicate()
	newer[8] = 99
	_refuses(newer, "a newer version's file")
	var peak := OS.get_static_memory_peak_usage()
	_refuses(_claiming(good, Sites.MOST_BYTES + 1), "a file that claims to be huge")
	check(OS.get_static_memory_peak_usage() - peak < Sites.MOST_BYTES / 2, "without making room for all that")
	for size: Variant in [-1, 0, 1000, "big"]:
		_refuses(_claiming(good, size), "one that claims a size of %s" % size)
	things["Terrain"].cells = 512
	sites.save_site(3, sites.info(0), things)
	main.open_site(3)
	check(sites.open_slot == 1 and sites.problem(3) != "", "refuses ground of another size: %s" % sites.problem(3))
	menu.close()

	sites.dir = folder.path_join("blocked/sites")
	FileAccess.open(folder.path_join("blocked"), FileAccess.WRITE).close()
	var told := []
	sites.write_failed.connect(func(slot, why): told.append([slot, why]))
	main.open_site(4)
	await _frames(3)
	main.save_site()
	sites.finish_writing()
	check(told.size() == 1, "says so when it can't save: %s" % str(told))
	check(not sites.used(4) and sites.info(4).is_empty(), "and doesn't show the site as saved")
	sites.dir = folder

	for k in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(folder.path_join(k)))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(folder))
	print("ALL TESTS PASSED" if failures == 0 else "%d FAILURES" % failures)
	quit(1 if failures else 0)


## Soil on the site, in the air and in buckets, as it was in the ground.
func _total(look: Dictionary) -> float:
	var out: float = look.volume
	var mix := Soil.empty()
	for m in main.machines:
		for l: Array in look[m.name].loads:
			for k in Soil.COUNT:
				mix[k] += l[k]
	for k in Soil.COUNT:
		mix[k] += look.DumpTruck.load[k]
	for k in look.SoilParticles.mix.size():
		mix[k % Soil.COUNT] += look.SoilParticles.mix[k]
	return out + Soil.in_ground(mix)


## The file [param bytes] with another size for what is packed in it.
func _claiming(bytes: PackedByteArray, size: Variant) -> PackedByteArray:
	var from := Sites.MAGIC.length() + 4
	var end := from + 8 + bytes.decode_u64(from)
	var about: Dictionary = bytes_to_var(bytes.slice(from + 8, end))
	about.size = size
	var head := var_to_bytes(about)
	var out := bytes.slice(0, from + 8)
	out.encode_u64(from, head.size())
	return out + head + bytes.slice(end)


func _refuses(bytes: PackedByteArray, what: String) -> void:
	var f := FileAccess.open(sites.path(3), FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
	sites.refresh()
	var ground: PackedFloat32Array = t.read_all("height")
	main.open_site(3)
	check(sites.problem(3) != "" and sites.open_slot == 1 and t.read_all("height") == ground and menu.is_open(),
			"refuses %s: %s" % [what, sites.problem(3)])
	check(FileAccess.get_file_as_bytes(sites.path(3)) == bytes and sites.latest() != 3, "and leaves it alone")
	menu.close()


func _f5() -> void:
	var ev := InputEventAction.new()
	ev.action = "reset_terrain"
	ev.pressed = true
	main._unhandled_input(ev)


## Makes a mess of the site.
func _work() -> void:
	var mix: Array[float] = Soil.empty()
	for k in 6:
		t.dig(Vector3(-20 + k * 0.8, 0, -20), 1.2, 1.5, INF, mix)
	t.deposit(Vector3(-28, 0, -20), 1.0, Soil.total(mix), mix)
	t.deposit(Vector3(30, 0, 30), 0.8, 6.0, Soil.pure(Soil.SAND))
	t.deposit(Vector3(30.6, 0, 30), 0.6, 0.8, Soil.pure(Soil.CLAY))
	t.press(Vector3(30, 0, 30), 0.8, t.get_height_at(Vector3(30, 0, 30)) - 0.1, Vector3.RIGHT, 0.5, 0.1)
	t.settle_fully()
	t.dig(Vector3(-0.5, 0, -8.0), 1.0, 0.8)  # by a peg of the first job
	# Start the sand job: its delivery mustn't be tipped again later.
	main.job_board._select(1)
	main.job_board._select(2)
	main.job_board.jobs[1].elapsed = 42.0
	main.get_node("Weather").raining = true
	t.moisture = 0.5
	var truck = main.get_node("DumpTruck")
	for k in 20:
		truck.try_catch(truck.global_transform * (truck._body_origin + Vector3(0, 0.02, 0)),
				[0.0, 0.05, 0.0, 0.0] as Array[float])
	truck.loads_delivered = 2
	var mini = _machine("MiniDigger")
	mini.teleport(Vector3(-24, 0, -14), 1.0)
	mini.slew = 70.0
	mini.blade_height = 0.3
	mini.bucket_soil.set_load([0.01, 0.02, 0.0, 0.01])
	var hoe = _machine("BackhoeLoader")
	hoe.rear_mode = true
	hoe.loader_soil.set_load([0.3, 0.0, 0.1, 0.0])
	hoe.hoe_soil.set_load([0.0, 0.1, 0.0, 0.0])
	var roller = _machine("Roller")
	roller.tip_angle = deg_to_rad(80.0)
	roller.tipped_over = true
	roller._set_edge(Vector2(0.85, -1.3), Vector2(0.85, 1.3), Vector2(1, 0))
	# The excavator pushes itself up on its bucket.
	var big = _machine("BigExcavator")
	main._activate(big)
	big.boom = 20.0
	big.stick = -90.0
	big.bucket = 0.0
	big._apply_joints()
	big._reset_motion()
	await _frames(30)
	Input.action_press("boom_down")
	for k in 400:
		await physics_frame
		if big.tip_angle > deg_to_rad(4.0):
			break
	Input.action_release("boom_down")
	await _frames(60)
	check(big.propped, "(the excavator is up on its bucket, %.1f deg)" % rad_to_deg(big.tip_angle))
	# Something still falling.
	main.get_node("SoilParticles").spawn(Vector3(10, 4, -10), Vector3.ZERO, [0.01, 0.02, 0.0, 0.0] as Array[float], 0.5)
	await _frames(3)
