class_name MachineSynth
extends RefCounted
## Makes a machine's sound, sample by sample, from its [EngineVoice]:
##
## - Exhaust: every cylinder's firing is a puff that rings the pipe and
##   silencer (three resonators). No two cylinders are quite alike, which is
##   the difference between an engine and a buzzer.
## - Clatter: a burst of noise with each firing, and fan roar with the revs.
## - Hydraulics: the pump's whine follows the engine and gets louder with the
##   oil flow; the valves hiss, and squeal when a relief valve blows.
## - Soil: a low rumble when material lands.
## - A roller's drum: the thud of its shaking weight.
##
## Doesn't play anything itself: see [MachineAudio].

const RATE := 22050.0
const NOISE_SIZE := 65536
const PUMP_SIZE := 4096
const DRUM_HZ := 31.0  ## rollers shake at about 30 Hz
const VOLUME := 0.55   ## of everything, before the soft clip

var voice := EngineVoice.new()
var revs := EngineRevs.new()

## What the machine is doing now, 0..1. Set before [method advance].
var load := 0.0
var flow := 0.0
var relief := 0.0
var drum := 0.0
var working := false
var pedal := -1.0
## 0..1: fades the machine in and out.
var gain := 1.0

static var _noise := PackedFloat32Array()
var _pump_wave := PackedFloat32Array()
var _sizes := PackedFloat32Array()  ## strength of each cylinder
var _out := PackedVector2Array()

# Levels, eased towards the above, and what they were a block ago.
var _flow := 0.0
var _relief := 0.0
var _drum := 0.0
var _soil := 0.0
var _was := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])

# Oscillators and filters.
var _fire := 0.0
var _cylinder := 0
var _puff := 0.0
var _puff_mean := 0.0
var _knock := 0.0
var _fan := 0.0
var _rumble := 0.0
var _rumble2 := 0.0
var _last_noise := 0.0
var _pump_phase := 0.0
var _turbo_phase := 0.0
var _squeal_phase := 0.0
var _drum_phase := 0.0
var _at := 0
var _ring := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
var _coef := PackedFloat32Array()  ## gain, c1 and c2 of each resonator


func _init() -> void:
	if _noise.is_empty():
		var rng := RandomNumberGenerator.new()
		rng.seed = 1
		_noise.resize(NOISE_SIZE)
		for k in NOISE_SIZE:
			_noise[k] = rng.randf_range(-1.0, 1.0)
	set_voice(voice)


## Changes to another machine, ticking over.
func set_voice(v: EngineVoice) -> void:
	voice = v
	revs.reset(v)
	_flow = 0.0
	_relief = 0.0
	_drum = 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	_sizes.resize(v.cylinders)
	for k in v.cylinders:
		_sizes[k] = 1.0 + rng.randf_range(-v.uneven, v.uneven)
	_sizes[0] = 1.0 + v.uneven
	# One turn of the pump. Its pistons aren't all alike either.
	_pump_wave.resize(PUMP_SIZE)
	for k in PUMP_SIZE:
		var turn := TAU * k / PUMP_SIZE
		var a := turn * v.pump_teeth
		_pump_wave[k] = (sin(a) + 0.5 * sin(a * 2.0 + 0.6) + 0.3 * sin(a * 3.0 + 1.9)) * (1.0 + 0.2 * sin(turn))
	_coef.clear()
	for k in 3:
		_add_ring(v.pipe_hz[k], v.pipe_hz[k] * 0.7)
	_add_ring(v.knock_hz, v.knock_hz * 0.8)


## Coefficients of a resonator at [param hz] with a peak gain of about 1.
func _add_ring(hz: float, width: float) -> void:
	var r := exp(-PI * width / RATE)
	var w := TAU * hz / RATE
	_coef.append_array([(1.0 - r * r) * sin(w), 2.0 * r * cos(w), r * r])


## Soil landed, m^3.
func soil_landed(volume: float) -> void:
	_soil = minf(_soil + volume * 8.0, 1.5)


## Catches up with what the machine has been doing for [param delta] seconds.
func advance(delta: float) -> void:
	revs.step(voice, load, working, pedal, delta)
	_flow = lerpf(_flow, flow, clampf(delta * 10.0, 0.0, 1.0))
	_relief = lerpf(_relief, relief, clampf(delta * 14.0, 0.0, 1.0))
	_drum = lerpf(_drum, drum, clampf(delta * 6.0, 0.0, 1.0))
	_soil = maxf(_soil - delta * 1.5, 0.0)


## Makes the next [param frames] samples.
func render(frames: int) -> PackedVector2Array:
	_out.resize(frames)
	if frames <= 0:
		return _out
	var rpm := revs.rpm
	var fast := clampf(rpm / voice.work_rpm, 0.0, 1.3)
	var burn := revs.fuel
	# Levels glide from the last block's to this one's, or they'd click.
	var now := PackedFloat32Array([
		gain * voice.level * VOLUME,
		(0.25 + 0.85 * burn) * (0.75 + 0.25 * fast),
		voice.fan_level * fast * fast,
		voice.pump_level * (0.12 + 0.88 * _flow) * fast,
		voice.hiss_level * (0.25 * _flow + _relief),
		_soil,
		voice.turbo_level * burn * fast * fast,
	])
	var step := PackedFloat32Array()
	for k in now.size():
		step.append((now[k] - _was[k]) / frames)
	var level := _was[0]
	var puff_level := _was[1]
	var fan_level := _was[2]
	var pump_level := _was[3]
	var hiss_level := _was[4]
	var soil_level := _was[5]
	var turbo_level := _was[6]
	_was = now
	var d_level := step[0]
	var d_puff := step[1]
	var d_fan := step[2]
	var d_pump := step[3]
	var d_hiss := step[4]
	var d_soil := step[5]
	var d_turbo := step[6]

	# Local copies: members are slow to reach.
	var noise := _noise
	var pump_wave := _pump_wave
	var g0 := _coef[0] * voice.pipe_level[0]
	var a0 := _coef[1]
	var b0 := _coef[2]
	var g1 := _coef[3] * voice.pipe_level[1]
	var a1 := _coef[4]
	var b1 := _coef[5]
	var g2 := _coef[6] * voice.pipe_level[2]
	var a2 := _coef[7]
	var b2 := _coef[8]
	var g3 := _coef[9] * voice.knock_level
	var a3 := _coef[10]
	var b3 := _coef[11]
	var y0 := _ring[0]
	var z0 := _ring[1]
	var y1 := _ring[2]
	var z1 := _ring[3]
	var y2 := _ring[4]
	var z2 := _ring[5]
	var y3 := _ring[6]
	var z3 := _ring[7]
	var fire := _fire
	var puff := _puff
	var puff_mean := _puff_mean
	var knock := _knock
	var fan := _fan
	var rumble := _rumble
	var rumble2 := _rumble2
	var last := _last_noise
	var pump_at := _pump_phase
	var turbo := _turbo_phase
	var squeal := _squeal_phase
	var shake := _drum_phase
	var at := _at
	var d_fire := rpm / 120.0 * voice.cylinders / RATE
	var d_pump_at := rpm / 60.0 / RATE * PUMP_SIZE
	var d_turbo_at := TAU * (1900.0 + 1500.0 * burn * fast) / RATE
	var d_squeal := TAU * (1750.0 + 250.0 * fast) / RATE
	var d_shake := DRUM_HZ / RATE
	var puff_fade := exp(-1.0 / (0.0009 * RATE))
	var knock_fade := exp(-1.0 / (0.003 * RATE))
	var squeal_level := _relief * _relief * 0.05
	var drum_level := _drum * 0.6
	for i in frames:
		level += d_level
		puff_level += d_puff
		fan_level += d_fan
		pump_level += d_pump
		hiss_level += d_hiss
		soil_level += d_soil
		turbo_level += d_turbo
		at = (at + 1) & 65535
		var n := noise[at]
		fire += d_fire
		if fire >= 1.0:
			fire -= 1.0
			_cylinder = (_cylinder + 1) % voice.cylinders
			var hit := _sizes[_cylinder] * (1.0 + 0.12 * n) * puff_level
			puff += hit
			knock += hit
			if _cylinder == 0:
				at = (at + randi() % 97) & 65535  # so the noise never repeats
		puff *= puff_fade
		knock *= knock_fade
		puff_mean += (puff - puff_mean) * 0.002
		var push := (puff - puff_mean) * (1.0 + 0.5 * n)
		var y := g0 * push + a0 * y0 - b0 * z0
		z0 = y0
		y0 = y
		y = g1 * push + a1 * y1 - b1 * z1
		z1 = y1
		y1 = y
		y = g2 * push + a2 * y2 - b2 * z2
		z2 = y2
		y2 = y
		y = g3 * n * knock + a3 * y3 - b3 * z3
		z3 = y3
		y3 = y
		fan += (n - fan) * 0.12
		rumble += (n - rumble) * 0.03
		rumble2 += (rumble - rumble2) * 0.08
		pump_at += d_pump_at
		if pump_at >= 4096.0:
			pump_at -= 4096.0
		var s := (y0 + y1 + y2) * 1.5 + y3 * 2.6 + fan * fan_level * 0.5 \
				+ pump_wave[int(pump_at)] * pump_level * 0.18 + (n - last) * hiss_level * 0.09
		last = n
		if soil_level > 0.001:
			s += (rumble2 * 2.6 + fan * 0.3) * soil_level
		if turbo_level > 0.001:
			turbo += d_turbo_at
			s += sin(turbo) * turbo_level * 0.12
		if squeal_level > 0.0005:
			squeal += d_squeal
			s += sin(squeal + 2.5 * fan) * squeal_level
		if drum_level > 0.001:
			shake += d_shake
			if shake >= 1.0:
				shake -= 1.0
			# A heavy thump each turn, with the frame rattling along.
			var t := 1.0 - shake
			s += (sin(TAU * shake) * 0.5 + sin(TAU * shake * 3.0) * 0.35 * t + n * t * t * t * t * 0.22) * drum_level
		s = tanh(s * level)
		_out[i] = Vector2(s, s)
	_fire = fire
	_puff = puff
	_puff_mean = puff_mean
	_knock = knock
	_fan = fan
	_rumble = rumble
	_rumble2 = rumble2
	_last_noise = last
	_pump_phase = pump_at
	_turbo_phase = fmod(turbo, TAU)
	_squeal_phase = fmod(squeal, TAU)
	_drum_phase = shake
	_at = at
	_ring = PackedFloat32Array([y0, z0, y1, z1, y2, z2, y3, z3])
	return _out
