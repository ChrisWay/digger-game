class_name MachineAudio
extends AudioStreamPlayer
## Procedural engine and hydraulics sound for the active machine, synthesised
## sample by sample so there are no audio assets to ship.
##
## - Diesel: a firing-frequency pulse train (4 cylinders) with a few
##   harmonics and some combustion noise. RPM rises from idle with load.
## - Hydraulics: a pump whine whose pitch and level follow the oil flow, plus
##   a relief-valve squeal when a ram is held against its end stop.
## - Soil: a low rumble when material lands (fed by SoilParticles).

@export var volume_scale := 0.5
@export var idle_rpm := 850.0
@export var max_rpm := 2300.0

var machine: Machine
var _playback: AudioStreamGeneratorPlayback
var _rate := 22050.0
var _rpm := 850.0
var _phase := 0.0
var _whine_phase := 0.0
var _flow := 0.0
var _relief := 0.0
var _soil := 0.0
var _rng := RandomNumberGenerator.new()
var _noise_lp := 0.0
var _rumble_lp := 0.0


func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = _rate
	gen.buffer_length = 0.15
	stream = gen
	volume_db = linear_to_db(volume_scale)
	play()
	_playback = get_stream_playback() as AudioStreamGeneratorPlayback


## Called when soil lands, with the volume in m^3.
func soil_landed(volume: float) -> void:
	_soil = minf(_soil + volume * 8.0, 1.5)


func _process(delta: float) -> void:
	if _playback == null:
		return
	var load := 0.0
	var flow := 0.0
	var relief := 0.0
	if machine:
		load = machine.engine_load
		flow = machine.hydraulic_flow
		relief = machine.relief_valve
	var target_rpm := lerpf(idle_rpm, max_rpm, clampf(load, 0.0, 1.0))
	# The governor ramps the engine up quickly and lets it fall back slowly.
	_rpm = move_toward(_rpm, target_rpm, (2500.0 if target_rpm > _rpm else 900.0) * delta)
	_flow = lerpf(_flow, flow, clampf(delta * 8.0, 0.0, 1.0))
	_relief = lerpf(_relief, relief, clampf(delta * 12.0, 0.0, 1.0))
	_soil = maxf(_soil - delta * 1.5, 0.0)
	var frames := _playback.get_frames_available()
	var firing := _rpm / 60.0 * 2.0          # 4-stroke, 4 cylinders
	var whine := 180.0 + _rpm * 0.18 + _flow * 120.0
	var dphase := firing / _rate
	var dwhine := whine / _rate
	var rpm_t := (_rpm - idle_rpm) / (max_rpm - idle_rpm)
	for i in frames:
		_phase = fmod(_phase + dphase, 1.0)
		_whine_phase = fmod(_whine_phase + dwhine, 1.0)
		# Sharp pressure pulse each firing event, softened by the exhaust.
		var pulse := pow(1.0 - _phase, 6.0) - 0.15
		var body := sin(TAU * _phase) * 0.5 + sin(TAU * _phase * 2.0) * 0.25 + sin(TAU * _phase * 3.0) * 0.12
		var n := _rng.randf_range(-1.0, 1.0)
		_noise_lp = lerpf(_noise_lp, n, 0.08 + rpm_t * 0.15)
		var engine := (pulse * 0.55 + body * 0.35 + _noise_lp * (0.25 + rpm_t * 0.3)) * (0.35 + rpm_t * 0.4)
		var hyd := sin(TAU * _whine_phase) * 0.05 * _flow + sin(TAU * _whine_phase * 3.7) * 0.06 * _relief
		_rumble_lp = lerpf(_rumble_lp, n, 0.02)
		var soil := _rumble_lp * _soil * 1.5
		var s := clampf((engine + hyd + soil) * 0.6, -1.0, 1.0)
		_playback.push_frame(Vector2(s, s))
