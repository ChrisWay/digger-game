class_name MachineAudio
extends AudioStreamPlayer
## Plays the sound of the machine being driven, which [MachineSynth] makes on
## the fly, so there are no audio files to ship.
##
## Sound waiting to be played is sound that is late, so only as much is made
## ahead as it takes to get to the next frame. If that ever runs out, it keeps
## a little more from then on.

const VOLUME_DB := -6.0
## How much to have waiting on top of the longest recent frame, s: the sound
## card takes it in lumps of 10 ms or so.
const SPARE := 0.02
const MORE_SPARE := 0.01  ## added each time it runs dry
const FADE_OUT := 0.06    ## changing machine, s
const FADE_IN := 0.3

var machine: Machine
var synth := MachineSynth.new()
## Sound waiting to be played after the last frame, s.
var queued := 0.0

var _playback: AudioStreamGeneratorPlayback
var _size := 0       ## of the playback's buffer
var _voiced: Machine ## the machine being heard
var _slowest := 1.0 / 60.0
var _spare := SPARE
var _dry := 0


func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MachineSynth.RATE
	gen.buffer_length = 0.15  # the most it can have waiting
	stream = gen
	volume_db = VOLUME_DB
	synth.gain = 0.0
	play()
	_playback = get_stream_playback() as AudioStreamGeneratorPlayback
	_size = _playback.get_frames_available()


## Called when soil lands, with the volume in m^3.
func soil_landed(volume: float) -> void:
	synth.soil_landed(volume)


func _process(delta: float) -> void:
	if _playback == null:
		return
	_listen(delta)
	synth.advance(delta)
	var waiting := _size - _playback.get_frames_available()
	var frames := clampi(int(_keep(delta) * MachineSynth.RATE) - waiting, 0, _size - waiting)
	if frames > 0:
		_playback.push_buffer(synth.render(frames))
	queued = (waiting + frames) / MachineSynth.RATE


## How much sound to have waiting, s.
func _keep(delta: float) -> float:
	_slowest = maxf(delta, lerpf(_slowest, delta, clampf(delta * 0.5, 0.0, 1.0)))
	var dry := _playback.get_skips()
	if dry > _dry:
		_spare = minf(_spare + MORE_SPARE, 0.1)
	_dry = dry
	return _slowest * 1.25 + _spare


## Tells the synth what the machine is up to, and fades from one machine to the
## next.
func _listen(delta: float) -> void:
	if machine != _voiced:
		synth.gain = move_toward(synth.gain, 0.0, delta / FADE_OUT)
		if synth.gain > 0.0:
			return
		_voiced = machine
		if machine:
			synth.set_voice(machine.voice)
	if _voiced == null:
		return
	synth.gain = move_toward(synth.gain, 1.0, delta / FADE_IN)
	synth.load = _voiced.engine_load
	synth.flow = _voiced.hydraulic_flow
	synth.relief = _voiced.relief_valve
	synth.drum = _voiced.drum_shake
	synth.working = _voiced.levers_used
	synth.pedal = _voiced.foot_throttle
