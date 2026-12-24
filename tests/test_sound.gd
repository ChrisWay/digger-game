extends SceneTree
## Headless checks of the sound: how the engine holds its revs, that every
## machine sounds different and clean, that each soil and tread has its own sound,
## that the game reports what the ground is doing, and the volume settings.
## Run:  godot --headless --path . -s res://tests/test_sound.gd

const DT := 1.0 / 60.0

var machine_synth = load("res://scripts/audio/MachineSynth.cs")
var ground_synth = load("res://scripts/audio/GroundSynth.cs")

var main: Node
var audio
var settings
var cfg := "user://test_sound_%d.cfg" % OS.get_process_id()
var f := 0
var failures := 0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


func _process(_dt: float) -> bool:
	f += 1
	if f == 1:
		audio = main.get_node("MachineAudio")
		settings = main.get_node("SoundSettings")
		settings.save_path = cfg
		for m in main.machines:
			m.controls_enabled = false
		_test_revs()
		_test_synth()
		_test_rough()
		_test_loads()
		_test_soils()
		_test_treads()
		_test_settings()
		main.active.controls_enabled = true
	elif f == 10:
		check(audio._voiced == main.active, "it plays the machine being driven")
		check(audio.revs._neutral > 0.0 and audio.synth.Flow == 0.0, "nobody is at the levers")
		Input.action_press("boom_up")
	elif f == 20:
		check(audio.revs._neutral == 0.0 and audio.synth.Flow > 0.0 and audio.synth.Rpm == audio.revs.rpm, "it hears a lever being pushed")
		Input.action_release("boom_up")
		var next = main.machines[2]
		main._activate(next)
	elif f == 60:
		check(audio._voiced == main.active, "changing machine changes the sound")
		check(audio.ground.Tread == main.active.treads()[0].kind and audio.ground.Tread != main.machines[0].treads()[0].kind, "and what it drives on")
		print("In the game")
		_start_digging()
	elif f > 60 and _dug():
		print("ALL TESTS PASSED" if failures == 0 else "%d FAILURES" % failures)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(cfg))
		quit(1 if failures > 0 else 0)
		return true
	return false


func _run(revs, voice, load: float, working: bool, pedal: float, seconds: float) -> void:
	for k in int(seconds / DT):
		revs.step(voice, load, working, pedal, DT)


func _test_revs() -> void:
	print("Revs")
	for m in main.machines:
		var v = m.voice
		var r = load("res://scripts/audio/engine_revs.gd").new()
		r.reset(v)
		_run(r, v, 0.0, false, -1.0, 2.0)
		check(absf(r.rpm - v.idle_rpm) < 10.0, "%s ticks over at %d rpm" % [m.display_name, r.rpm])
		_run(r, v, 0.0, true, -1.0, 2.0)
		check(absf(r.rpm - v.work_rpm) < 10.0, "  works at %d rpm" % r.rpm)
		_run(r, v, 1.0, true, -1.0, 4.0)
		check(r.rpm < v.work_rpm - v.droop * 0.4 and r.rpm > v.work_rpm - v.droop * 1.5,
				"  labours at %d rpm under full load" % r.rpm)
		_run(r, v, 0.0, true, -1.0, 2.0)
		check(absf(r.rpm - v.work_rpm) < 10.0, "  picks up again")
		if v.auto_idle:
			_run(r, v, 0.0, false, -1.0, 3.5)
			check(absf(r.rpm - v.work_rpm) < 10.0, "  holds its revs just after the levers are let go")
			_run(r, v, 0.0, false, -1.0, 4.0)
			check(absf(r.rpm - v.idle_rpm) < 10.0, "  then idles")
	var v = main.get_node("Machines/BackhoeLoader").voice
	var r = load("res://scripts/audio/engine_revs.gd").new()
	r.reset(v)
	_run(r, v, 0.0, true, 0.5, 3.0)
	check(absf(r.rpm - (v.idle_rpm + v.top_rpm) * 0.5) < 10.0, "a foot throttle half down gives half the revs")
	# A slow computer mustn't make the governor hunt.
	for k in 40:
		r.step(v, 0.5, true, 1.0, 0.2)
	check(r.rpm > v.top_rpm - v.droop and r.rpm < v.top_rpm + 5.0, "steady at 5 frames a second")


## The engine [method _sound] ran last.
var engine


## One second of sound from a machine with [param voice] in a given state, mono.
func _sound(voice, work: float, flow: float, relief: float, drum := 0.0) -> PackedFloat32Array:
	var synth = machine_synth.new()
	synth.SetVoice(voice)
	synth.Flow = flow
	synth.Relief = relief
	synth.Drum = drum
	engine = load("res://scripts/audio/engine_revs.gd").new()
	engine.reset(voice)
	var out := PackedFloat32Array()
	for k in 180:
		engine.step(voice, work, true, -1.0, DT)
		synth.Rpm = engine.rpm
		synth.Fuel = engine.fuel
		synth.Advance(DT)
		var part: PackedVector2Array = synth.Render(367, null)
		if k >= 120:
			for s in part:
				out.append(s.x)
	return out


func _loudness(x: PackedFloat32Array) -> float:
	var sum := 0.0
	for v in x:
		sum += v * v
	return linear_to_db(sqrt(sum / x.size()))


## Share of the power at a few pitches, as a rough fingerprint.
func _pitch(x: PackedFloat32Array, hz: float) -> float:
	var re := 0.0
	var im := 0.0
	for k in x.size():
		re += x[k] * cos(TAU * hz * k / 22050.0)
		im += x[k] * sin(TAU * hz * k / 22050.0)
	return sqrt(re * re + im * im) / x.size()


func _test_synth() -> void:
	print("Synth")
	for m in main.machines:
		var quiet := _loudness(_sound(m.voice, 0.0, 0.0, 0.0))
		var x := _sound(m.voice, 0.95, 1.0, 1.0, 1.0)
		var loud := _loudness(x)
		var peak := 0.0
		var mean := 0.0
		for v in x:
			peak = maxf(peak, absf(v))
			mean += v / x.size()
		check(is_finite(loud) and loud > quiet + 1.0 and loud > -24.0 and loud < -8.0,
				"%s is louder working (%.1f dB) than not (%.1f dB)" % [m.display_name, loud, quiet])
		check(peak < 0.98 and absf(mean) < 0.02, "  without distortion (peak %.2f)" % peak)
		# The exhaust fires once per cylinder every two turns.
		var fire: float = engine.rpm / 120.0 * m.voice.cylinders
		check(_pitch(x, fire) > 2.0 * _pitch(x, fire * 1.31), "  firing at %.0f Hz" % fire)
	var synth = machine_synth.new()
	synth.SetVoice(main.active.voice)
	synth.Rpm = 2000.0
	synth.Fuel = 1.0
	synth.Gain = 0.0
	synth.Advance(DT)
	synth.Render(367, null)
	var silent := 0.0
	for v: Vector2 in synth.Render(367, null):
		silent = maxf(silent, absf(v.x))
	check(silent == 0.0, "faded out is silent")


func _test_loads() -> void:
	print("What the machine is doing")
	var m = main.machines[0]
	m._set_hydraulics([0.0, 0.0] as Array[float], 0, 0.0, 1.0)
	check(not m.levers_used and m.engine_load == 0.0, "nothing with the levers let go")
	m._set_hydraulics([1.0, 0.0] as Array[float], 0, 0.0, 1.0)
	var air: float = m.engine_load
	check(m.levers_used and m.relief_valve == 0.0, "no relief valve waving the arm about")
	m._set_hydraulics([1.0, 0.0] as Array[float], 0, 0.0, 0.4)
	check(m.engine_load > air * 2.0 and m.relief_valve == 0.0, "digging is harder work")
	m._set_hydraulics([1.0, 0.0] as Array[float], 0, 0.0, 0.0)
	check(m.relief_valve == 1.0, "stalled in the ground the relief valve blows")
	m._set_hydraulics([0.0] as Array[float], 1, 0.0, 1.0)
	check(m.relief_valve == 1.0, "and at the end of a ram")
	check(m._at_stops([[62.0, 1.0, -38.0, 62.0], [62.0, -1.0, -38.0, 62.0], [0.0, 1.0, -38.0, 62.0]]) == 1,
			"only a ram pushed further counts")


func _test_settings() -> void:
	print("Volume")
	settings.set_volume(0.5)
	check(settings.text() == "Sound 50%" and absf(AudioServer.get_bus_volume_db(0) + 12.04) < 0.1, "sets how loud it is")
	settings.toggle_mute()
	check(AudioServer.is_bus_mute(0) and settings.text() == "Sound off", "mutes")
	settings.save_settings()
	settings.muted = false
	settings.volume = 1.0
	settings.load_settings()
	check(settings.muted and settings.volume == 0.5, "remembers both")
	settings.turn(0.1)
	check(not settings.muted and is_equal_approx(settings.volume, 0.6), "turning it up unmutes it")
	for k in 9:
		settings.turn(-0.1)
	check(settings.volume == 0.0 and AudioServer.is_bus_mute(0), "all the way down is silent")
	settings.set_volume(0.8)
	settings.save_settings()


## How like the last turn of the engine the next one sounds: 1 is a buzzer.
func _sameness(x: PackedFloat32Array, cycle: float) -> float:
	var lag := roundi(cycle)
	var both := 0.0
	var all := 0.0
	for k in x.size() - lag:
		both += x[k] * x[k + lag]
		all += x[k] * x[k]
	return both / all


func _test_rough() -> void:
	print("Roughness")
	for m in main.machines:
		var same := []
		for grit: float in [0.0, 1.0]:
			var was: float = m.voice.grit
			m.voice.grit = grit
			var x := _sound(m.voice, 0.6, 0.0, 0.0)
			same.append(_sameness(x, 120.0 * 22050.0 / engine.rpm))
			m.voice.grit = was
		check(same[1] < 0.6 and same[1] < same[0] - 0.15,
				"%s burns unevenly (%.2f alike, %.2f if it were clean)" % [m.display_name, same[1], same[0]])
		check(same[1] > 0.1, "  but still has a beat")


## Digs and drives for real, noting what can be heard, until it all has been.
var heard := {}
var hush := 0


func _start_digging() -> void:
	# Soil dropping on the ground beside the machine and into the truck.
	var soil: Array[float] = [0.0, 0.0, 0.05, 0.0]
	var beside: Vector3 = main.active.global_position + Vector3(4.0, 0.0, 0.0)
	beside.y = main.terrain.get_height_at(beside) + 1.0
	main.get_node("SoilParticles").spawn(beside, Vector3.ZERO, soil, 0.2)
	var truck = get_nodes_in_group("soil_containers")[0]
	main.get_node("SoilParticles").spawn(truck.global_position + Vector3.UP * 4.0, Vector3.ZERO, soil, 0.2)
	Input.action_press("boom_down")
	Input.action_press("drive_back")
	hush = Time.get_ticks_msec() + 15000


func _dug() -> bool:
	var g = audio.ground
	for what: Array in [["soil landing", g.Landing(Soil.SAND) > 0.01], ["the truck's body booming", g.Truck() > 0.01],
			["tracks rolling", g.RollSpeed() > 0.3], ["the bucket hitting the ground", g.Thud() > 0.05],
			["the bucket scraping", g.Scraping() > 0.05]]:
		if what[1] and not heard.has(what[0]):
			heard[what[0]] = true
			check(true, "heard " + what[0])
	if heard.size() < 5 and Time.get_ticks_msec() < hush:
		return false
	check(heard.size() == 5, "heard all five")
	Input.action_release("boom_down")
	Input.action_release("drive_back")
	return true


## One second of the ground while [param happens] is called every frame.
func _ground(m, happens: Callable, wet := 0.0) -> PackedFloat32Array:
	var g = ground_synth.new()
	g.SetVoice(m.voice, m.treads()[0].kind, m.treads()[0].pitch)
	g.Wet = wet
	var out := PackedFloat32Array()
	for k in 90:
		happens.call(g)
		g.Advance(DT)
		var part: PackedFloat32Array = g.Render(367)
		if k >= 30:
			out.append_array(part)
	return out


## How bright it sounds: the size of its slope against its own size.
func _bright(x: PackedFloat32Array) -> float:
	var slope := 0.0
	var all := 0.0
	for k in x.size() - 1:
		slope += (x[k + 1] - x[k]) ** 2
		all += x[k] * x[k]
	return sqrt(slope / all)


## How spiky the high part of a sound is, 10 ms at a time: 3 is a smooth rush,
## and much more is a crackle.
func _crackle(x: PackedFloat32Array) -> float:
	var sum := 0.0
	var n := 0
	for start in range(3, x.size() - 220, 220):
		var two := 0.0
		var four := 0.0
		for k in range(start, start + 220):
			# Three slopes on end leave only the high part.
			var v := x[k] - 3.0 * x[k - 1] + 3.0 * x[k - 2] - x[k - 3]
			two += v * v
			four += v * v * v * v
		sum += four * 220.0 / maxf(two * two, 1e-30)
		n += 1
	return sum / n


func _some(material: int, amount: float) -> Array[float]:
	var mix := Soil.empty()
	mix[material] = amount
	return mix


func _test_soils() -> void:
	print("Soils")
	var m = main.machines[2]
	var names := ["topsoil", "clay", "sand", "gravel"]
	var bright := []
	for k in Soil.COUNT:
		var land := func(g) -> void: g.SoilLanded(_some(k, 0.002), 1.0, 0.0)
		var x := _ground(m, land)
		bright.append(_bright(x))
		var loud := _loudness(x)
		check(loud > -32.0 and loud < -10.0, "%s lands at %.1f dB, brightness %.2f" % [names[k], loud, bright[k]])
		check(_bright(_ground(m, land, 1.0)) < bright[k], "  and is duller wet")
		var slow := _loudness(_ground(m, func(g) -> void: g.Scrape = _some(k, 0.1)))
		var fast := _loudness(_ground(m, func(g) -> void: g.Scrape = _some(k, 0.9)))
		check(fast > slow + 3.0, "  scraped fast it is louder (%.1f dB) than slowly (%.1f dB)" % [fast, slow])
	check(bright[Soil.CLAY] < bright[Soil.TOPSOIL] and bright[Soil.TOPSOIL] < bright[Soil.GRAVEL]
			and bright[Soil.GRAVEL] < bright[Soil.SAND], "clay is dullest, then topsoil, gravel and sand")
	for k in Soil.COUNT:
		var cut := _crackle(_ground(m, func(g) -> void: g.Scrape = _some(k, 0.8)))
		check(cut > 5.0 if k == Soil.GRAVEL else cut < 4.0,
				"digging %s %s (%.1f)" % [names[k], "crackles" if k == Soil.GRAVEL else "doesn't crackle like paper", cut])
	var tip := _some(Soil.TOPSOIL, 0.002)
	check(_loudness(_ground(m, func(g) -> void: g.SoilLanded(tip, 1.0, 1.0)))
			> _loudness(_ground(m, func(g) -> void: g.SoilLanded(tip, 1.0, 0.0))) + 3.0, "an empty truck booms")
	var slide := _loudness(_ground(m, func(g) -> void: g.SoilSlid(0.02, Soil.SAND, 1.0)))
	check(slide > -35.0, "a bank slides at %.1f dB" % slide)
	var at: Vector3 = main.active.global_position
	audio.machine = main.active
	check(audio._near(at) == 1.0 and audio._near(at + Vector3(30, 0, 0)) < 0.15, "far away is quiet")


func _test_treads() -> void:
	print("Tracks, tyres and drum")
	for m in main.machines:
		var x := _ground(m, func(g) -> void: g.Rolling = [1.4, 1.4] as Array[float])
		check(_loudness(x) > -36.0 and _loudness(x) < -10.0, "%s rolls at %.1f dB" % [m.display_name, _loudness(x)])
	var g = ground_synth.new()
	check(not g.Active(), "nothing going on is silent")
	g.Knock(1.0)
	g.Scrape = _some(Soil.GRAVEL, 1.0)
	g.Advance(DT)
	var peak := 0.0
	for v in g.Render(1000):
		peak = maxf(peak, absf(v))
	check(peak > 0.2, "a knock can be heard (%.2f)" % peak)
	g.Scrape = Soil.empty()
	for k in 180:
		g.Advance(DT)
		g.Render(367)
	check(not g.Active(), "and dies away")
