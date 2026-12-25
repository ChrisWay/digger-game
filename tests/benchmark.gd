extends SceneTree
## Times the game at its busiest: soil pouring onto a big heap next to the 20 t
## excavator, and the second after that. For comparing two versions of the game on
## the same computer. It checks nothing, and nothing is drawn, so what the graphics
## card would need isn't in it.
## Run:  godot --headless --path . --fixed-fps 60 -s res://tests/benchmark.gd
## and with "-- wide" after that for cells of 12.5 cm (without fine_cells).

const WARM_UP := 40  ## frames
const POURING := 300
const AFTER := 60
const CLUMPS := 60   ## poured each frame
const HEAP := 60.0   ## m^3
const AWAY := 14.0   ## from the excavator to the middle of the heap, m

var t
var particles
var _then := 0  ## when the last frame was measured, us
var _settle_was := 0.0
var _mesh_was := 0.0


func _initialize() -> void:
	_run()


func _run() -> void:
	seed(1)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	t = main.get_node("Terrain")
	t.fine_cells = not "wide" in OS.get_cmdline_user_args()
	# Nothing gets saved here, but these aren't the player's in any case.
	main.get_node("Sites").dir = "user://benchmark"
	main.get_node("Career").save_path = "user://benchmark/career.cfg"
	root.add_child(main)
	particles = main.get_node("SoilParticles")
	particles._rng.seed = 1
	await process_frame
	var memory := _memory()

	var big = main.get_node("Machines/BigExcavator")
	main._activate(big)
	var heap: Vector3 = big.global_position + big.global_basis.x * AWAY
	var ground: float = t.get_height_at(heap)
	t.deposit(heap, 3.0, HEAP, Soil.pure(Soil.CLAY))
	t.settle_fully()
	print("%.2f cm cells, a heap of %d m3 and %.1f m high, %d clumps a frame" % [t.cell_size * 100.0, HEAP,
			t.get_height_at(heap) - ground, CLUMPS])
	await _measure(WARM_UP)
	var pouring := await _measure(POURING, heap)
	var after := await _measure(AFTER)

	print("%-28s%10s%10s" % ["ms a frame, on average", "pouring", "after"])
	for what: String in pouring:
		if what != "whole frame":
			print("%-28s%10.2f%10.2f" % [what, _average(pouring[what]), _average(after[what])])
	for part: Array in [["whole frame, median", 0.5], ["whole frame, 95% are below", 0.95], ["whole frame, worst", 1.0]]:
		print("%-28s%10.2f%10.2f" % [part[0], _at(pouring["whole frame"], part[1]), _at(after["whole frame"], part[1])])
	print("memory in use: %s at the start, %s now" % [memory, _memory()])
	quit()


## Runs so many frames and returns what each of them took, by what it was for.
## Soil is poured on the heap at [param onto], if that is given.
func _measure(frames: int, onto := Vector3.INF) -> Dictionary:
	var out := {"soil clumps": [], "machines": [], "settling": [], "  passes": [], "terrain meshes": [],
			"  chunks waiting": [], "whole frame": []}
	var sand := Soil.empty()
	sand[Soil.SAND] = (CLUMPS - 0.5) * particles.clump_volume  # part of a clump makes one too
	for k in frames:
		if onto.is_finite():
			var from := Vector3(onto.x, t.get_height_at(onto) + 1.0, onto.z)
			particles.spawn(from, Vector3.DOWN, sand, 0.6)
		await process_frame
		var now := Time.get_ticks_usec()
		out["whole frame"].append((now - _then) / 1000.0)
		out["soil clumps"].append(particles.stats_us / 1000.0)
		out["machines"].append(Machine.stats_us / 1000.0)
		out["settling"].append(_alone(t.stats_settle_ms, _settle_was))
		out["  passes"].append(t.stats_passes)
		out["terrain meshes"].append(_alone(t.chunks.stats_ms, _mesh_was))
		out["  chunks waiting"].append(t.chunks.waiting().x)
		particles.stats_us = 0
		Machine.stats_us = 0
		_settle_was = t.stats_settle_ms
		_mesh_was = t.chunks.stats_ms
		_then = Time.get_ticks_usec()
	return out


## The time of the last frame alone, out of one that is smoothed for the F3
## overlay (a tenth of the way there each frame).
func _alone(smoothed: float, was: float) -> float:
	return was + (smoothed - was) / 0.1


func _average(numbers: Array) -> float:
	return numbers.reduce(func(a, b): return a + b, 0.0) / numbers.size()


## The number that [param share] of them are no bigger than.
func _at(numbers: Array, share: float) -> float:
	var sorted := numbers.duplicate()
	sorted.sort()
	return sorted[ceili(share * sorted.size()) - 1]


## What the whole game has in memory. Godot only knows about its own part, not C#'s.
func _memory() -> String:
	var said := []
	var id := OS.get_process_id()
	if OS.get_name() == "Windows":
		OS.execute("powershell.exe", ["-NoProfile", "-Command", "(Get-Process -Id %d).WorkingSet64 / 1kb" % id], said)
	else:
		OS.execute("ps", ["-o", "rss=", "-p", str(id)], said)
	var kb: int = said[0].to_int() if not said.is_empty() else 0
	return "%d MB" % (kb * 1024 / 1e6) if kb > 0 else "unknown"
