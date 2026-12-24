class_name EngineRevs
extends RefCounted
## How fast a diesel is turning. Digger engines aren't driven like a car's: the
## operator sets the revs and leaves them there, and a governor feeds in fuel to
## hold them, so sudden load makes the engine sag and labour before it catches
## up. With the levers let go, it turns itself down to idle after a while.

## Seconds with the levers let go before it idles (a Kubota U35-4's manual says
## four).
const IDLE_AFTER := 4.0
## Share of its full power the engine takes just to turn itself over (GUESS).
const DRAG := 0.25
## And by the hardest work, which leaves it a little to catch up with (GUESS).
const WORK := 0.5
## How quickly the governor changes the fuel, s (GUESS).
const FUEL_LAG := 0.09

var rpm := 850.0
## 0..1: how hard it is burning. This is what it sounds like it is doing.
var fuel := DRAG
var _neutral := INF


## Starts again, ticking over.
func reset(voice: EngineVoice) -> void:
	rpm = voice.idle_rpm
	fuel = DRAG
	_neutral = INF


## Moves on by [param delta] seconds. [param load] is the work asked of the
## engine (0..1), [param working] whether a lever is being used and
## [param pedal] how far a foot throttle is down (0..1), or below 0 if the revs
## are set by hand.
func step(voice: EngineVoice, load: float, working: bool, pedal: float, delta: float) -> void:
	_neutral = 0.0 if working else _neutral + delta
	var hold := voice.work_rpm
	if pedal >= 0.0:
		hold = lerpf(voice.idle_rpm, voice.top_rpm, clampf(pedal, 0.0, 1.0))
	elif _neutral > (IDLE_AFTER if voice.auto_idle else IDLE_AFTER * 3.0):
		hold = voice.idle_rpm
	var left := minf(delta, 0.25)
	while left > 0.0:
		var dt := minf(left, 1.0 / 60.0)
		left -= dt
		# Unloaded it settles at [param hold]; each bit of load needs more fuel,
		# which the governor only gives once the revs have dropped.
		var want := clampf(DRAG + (hold - rpm) / voice.droop, 0.0, 1.0)
		fuel += (want - fuel) * (1.0 - exp(-dt / FUEL_LAG))
		var drag := DRAG * clampf(rpm / hold, 0.5, 1.5) if rpm > hold else DRAG
		rpm += (fuel - drag - clampf(load, 0.0, 1.0) * WORK) * voice.pick_up * dt
		rpm = clampf(rpm, voice.idle_rpm * 0.6, voice.top_rpm * 1.1)
