class_name GroundNoise
extends RefCounted
## What a machine is doing to the ground that can be heard: steel dragged
## through soil, tracks or tyres rolling and things coming down hard. The machine
## fills it in as it moves and GroundSynth.cs turns it into sound.

## Slowest a bucket or a machine can come down and still be heard, m/s.
const SOFTEST_HIT := 0.25

## Speed of buckets and blades through each soil, m/s, and how much of what
## they cut is undisturbed ground (0..1).
var scrape: Array[float] = Soil.empty()
var firm := 0.0
## Speed of the left and right track or wheels over the ground, m/s, and how fast
## they are being dragged sideways by turning.
var rolling: Array[float] = [0.0, 0.0]
var scuff := 0.0
var on := Soil.TOPSOIL  ## what it is standing on
## Hardest knock since it was last heard, 0..1. The listener sets it back to 0.
var knock := 0.0


## Call at the start of each physics step. Knocks stay until they are heard.
func begin() -> void:
	for m in Soil.COUNT:
		scrape[m] = 0.0
	firm = 0.0
	rolling[0] = 0.0
	rolling[1] = 0.0
	scuff = 0.0


## Steel moving at [param speed] m/s through soil mixed like [param mix] (at any
## scale), of which [param solid] (0..1) is undisturbed.
func steel(mix: Array[float], speed: float, solid: float) -> void:
	var all := Soil.total(mix)
	if all <= 0.0:
		return
	for m in Soil.COUNT:
		scrape[m] += mix[m] / all * speed
	firm = maxf(firm, solid)


## Something came down at [param speed] m/s. [param weight] is how heavy it is
## for this machine, 0..1.
func hit(speed: float, weight: float) -> void:
	if speed > SOFTEST_HIT:
		knock = maxf(knock, clampf(speed / 1.5, 0.0, 1.0) * weight)
