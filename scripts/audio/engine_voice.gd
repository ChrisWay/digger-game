class_name EngineVoice
extends RefCounted
## What makes one machine sound different from another: its engine, exhaust,
## hydraulic pump and bucket. [EngineRevs] uses the engine's speeds, GroundSynth.cs
## the bucket and MachineSynth.cs the rest. The cylinders and rated speeds are from
## data sheets; everything else is a GUESS, set by looking at the spectrum of the
## result.

## Engine.
var cylinders := 4
var idle_rpm := 850.0
var work_rpm := 2000.0  ## what the operator sets the hand throttle to
var top_rpm := 2200.0   ## foot throttle all the way down
## How far full load pulls the revs down before the governor holds them, rpm.
var droop := 260.0
## Speed it gains flat out with nothing to drive, rpm/s: big engines are lazier.
var pick_up := 2600.0
## Turns itself down to idle when the levers have been let go for a while.
var auto_idle := true

## Exhaust: each firing rings the pipe and silencer at these pitches (Hz), at
## these levels.
var pipe_hz: Array[float] = [85.0, 210.0, 520.0]
var pipe_level: Array[float] = [0.35, 0.8, 0.9]
var knock_hz := 1500.0   ## clatter of the combustion
var knock_level := 0.5
var fan_level := 0.3     ## fan and intake roar at working revs
var turbo_level := 0.0   ## whistle under load
## How unevenly the cylinders fire, 0..1: gives small engines their putter.
var uneven := 0.15
## How rough the burning is, 0..1: 0 is a clean, even note, 1 like
## recordings of real diesels.
var grit := 1.0

## Hydraulics.
var pump_teeth := 9.0    ## pistons or teeth passing in one turn of the engine
var pump_level := 0.3
var hiss_level := 0.3    ## oil rushing through the valves

## Bucket or blade: the note its steel rings at when soil scrapes along it, and
## the thud of it or the machine coming down.
var shell_hz := 700.0
var shell_level := 0.5
var thud_hz := 75.0

var level := 1.0         ## of the machine without the ground


## 2.5 t mini digger: a small three cylinder that putters and clatters.
## A Kubota U27-4 has a D1105 rated at 2400 rpm.
static func mini_digger() -> EngineVoice:
	var v := EngineVoice.new()
	v.cylinders = 3
	v.idle_rpm = 1150.0
	v.work_rpm = 2250.0
	v.top_rpm = 2400.0
	v.droop = 310.0
	v.pick_up = 3600.0
	v.pipe_hz = [125.0, 330.0, 860.0]
	v.pipe_level = [0.4, 0.9, 1.0]
	v.knock_hz = 2100.0
	v.knock_level = 0.6
	v.fan_level = 0.2
	v.uneven = 0.28
	v.pump_teeth = 11.0
	v.pump_level = 0.28
	v.hiss_level = 0.25
	v.level = 0.8
	v.shell_hz = 1050.0
	v.shell_level = 0.4
	v.thud_hz = 95.0
	return v


## Backhoe loader: a four cylinder on a foot throttle, with gear pumps that
## whine. A JCB 3CX is rated at 2200 rpm.
static func backhoe_loader() -> EngineVoice:
	var v := EngineVoice.new()
	v.cylinders = 4
	v.idle_rpm = 850.0
	v.work_rpm = 1700.0
	v.top_rpm = 2200.0
	v.droop = 290.0
	v.pick_up = 2600.0
	v.auto_idle = false
	v.pipe_hz = [88.0, 235.0, 610.0]
	v.pipe_level = [0.35, 0.85, 0.9]
	v.knock_hz = 1550.0
	v.knock_level = 0.55
	v.fan_level = 0.3
	v.turbo_level = 0.05
	v.uneven = 0.14
	v.pump_teeth = 12.0
	v.pump_level = 0.42
	v.hiss_level = 0.28
	v.shell_hz = 640.0
	v.shell_level = 0.5
	v.thud_hz = 72.0
	return v


## 20 t excavator: a big, smooth, turbocharged six cylinder.
## A Komatsu PC200-8 is rated at 2000 rpm.
static func big_excavator() -> EngineVoice:
	var v := EngineVoice.new()
	v.cylinders = 6
	v.idle_rpm = 900.0
	v.work_rpm = 1850.0
	v.top_rpm = 2000.0
	v.droop = 240.0
	v.pick_up = 1700.0
	v.pipe_hz = [58.0, 150.0, 390.0]
	v.pipe_level = [0.4, 0.8, 0.95]
	v.knock_hz = 1050.0
	v.knock_level = 0.45
	v.fan_level = 0.5
	v.turbo_level = 0.12
	v.uneven = 0.07
	v.pump_teeth = 9.0
	v.pump_level = 0.36
	v.hiss_level = 0.4
	v.level = 1.15
	v.shell_hz = 430.0
	v.shell_level = 0.6
	v.thud_hz = 52.0
	return v


## Roller: a four cylinder working away under a steel bonnet.
static func roller() -> EngineVoice:
	var v := EngineVoice.new()
	v.cylinders = 4
	v.idle_rpm = 900.0
	v.work_rpm = 2100.0
	v.droop = 240.0
	v.pick_up = 2600.0
	v.pipe_hz = [105.0, 280.0, 700.0]
	v.pipe_level = [0.35, 0.8, 0.8]
	v.knock_hz = 1750.0
	v.knock_level = 0.4
	v.fan_level = 0.35
	v.uneven = 0.1
	v.pump_teeth = 9.0
	v.pump_level = 0.3
	v.hiss_level = 0.2
	v.level = 0.95
	v.thud_hz = 60.0
	return v
