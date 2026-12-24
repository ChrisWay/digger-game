class_name GroundSynth
extends RefCounted
## Makes the sound of the ground being worked and driven on, to go under a
## machine's own sound (see [MachineSynth]):
##
## - Loose soil landing and sliding: a shower of grains hitting each other. Sand
##   is so many tiny ones that it hisses, gravel is fewer, hard and bright, topsoil
##   crumbles and clay comes in dull lumps. Damp soil is duller and quieter.
## - Cutting: a deep growl that comes in heaves as lumps of ground tear loose,
##   with a little grit on top. Only gravel crackles: anything else that does
##   sounds like paper being crumpled.
## - Steel: the bucket or blade rings with what it cuts, and a truck's empty body
##   booms when soil drops in.
## - Running gear: each bar of a track or tyre as it comes down. Steel tracks
##   clank and now and then squeak, rubber ones thrum.
## - Knocks: a thud when the bucket or the machine comes down.

const RATE := MachineSynth.RATE
const MASK := MachineSynth.NOISE_SIZE - 1

## For topsoil, clay, sand and gravel, all GUESSES set by looking at the
## spectrum: pitch of the grains (Hz) and how wide a band they fill, how many
## a second when there is plenty moving, how long each lasts (s), how much bigger
## the odd one is (stones, which make it crackle), the steady hiss between them,
## the low rumble under them, and how loud it all is.
const GRAIN_HZ: Array[float] = [520.0, 300.0, 2600.0, 2700.0]
const GRAIN_WIDTH: Array[float] = [1.4, 1.2, 1.3, 0.55]
const GRAINS: Array[float] = [900.0, 110.0, 5000.0, 300.0]
const GRAIN_TIME: Array[float] = [0.003, 0.014, 0.0006, 0.0011]
const STONES: Array[float] = [0.8, 0.8, 0.0, 2.6]
const HISS: Array[float] = [0.2, 0.08, 1.0, 0.05]
const RUMBLE: Array[float] = [0.7, 1.1, 0.35, 0.8]
const LOUD: Array[float] = [0.42, 0.85, 0.13, 0.75]

## Cutting topsoil, clay, sand and gravel. GUESSES. Pitch of the growl (Hz), how
## many lumps tear loose a second at a good speed, how long each lasts (s), how
## much of the growl goes on between them, the pitch and level of the grit, how
## much of the shower of grains is heard with it, and how loud it all is.
const CUT_HZ: Array[float] = [280.0, 200.0, 420.0, 300.0]
const CUT_LUMPS: Array[float] = [9.0, 5.0, 6.0, 13.0]
const CUT_TIME: Array[float] = [0.075, 0.13, 0.12, 0.05]
const CUT_STEADY: Array[float] = [0.25, 0.18, 0.7, 0.25]
const GRIT_HZ: Array[float] = [900.0, 600.0, 1900.0, 1700.0]
const GRIT: Array[float] = [0.3, 0.16, 0.85, 0.25]
const CUT_GRAINS: Array[float] = [0.0, 0.0, 0.0, 0.9]
const CUT_LOUD: Array[float] = [2.9, 3.2, 0.95, 1.8]

## Volume of soil landing (m^3/s), and speeds of banks sliding and of scraping
## (m/s), that count as plenty.
const PLENTY_LANDING := 0.12
const PLENTY_SLIDING := 0.8
const PLENTY_SCRAPING := 0.9
## Most that several things at once add up to.
const MOST := 1.6

## For each [enum GroundMarks.Kind]: pitch of a bar coming down (Hz), how long it
## rings as a share of a cycle-wide band, how long the blow is (s), how loud, and
## the rumble of rolling along. GUESSES.
const BAR_HZ: Array[float] = [240.0, 1150.0, 170.0, 110.0]
const BAR_WIDTH: Array[float] = [0.9, 0.22, 0.9, 1.0]
const BAR_TIME: Array[float] = [0.008, 0.003, 0.012, 0.02]
const BAR_LOUD: Array[float] = [2.5, 2.8, 0.75, 0.0]
const ROLL_LOUD: Array[float] = [0.8, 1.2, 0.7, 3.0]
## Chance of a steel track squeaking as a bar comes down.
const SQUEAKS := 0.07

const VOLUME := 0.5

var voice := EngineVoice.new()
## How wet the ground is, 0..1.
var wet := 0.0

## What is going on now, set before [method advance].
var scrape: Array[float] = Soil.empty()
var firm := 0.0
var rolling: Array[float] = [0.0, 0.0]
var scuff := 0.0
var on := Soil.TOPSOIL
var tread := GroundMarks.Kind.TYRE
var bar_pitch := 0.15   ## from one bar of the tread to the next, m

# Since the last advance.
var _landed: Array[float] = Soil.empty()
var _in_truck := 0.0
var _slid: Array[float] = Soil.empty()

# Levels now, and as of the last block.
var _scraping: Array[float] = Soil.empty()
var _landing: Array[float] = Soil.empty()
var _sliding: Array[float] = Soil.empty()
var _truck := 0.0
var _landing_rate: Array[float] = Soil.empty()  ## m^3/s
var _sliding_rate: Array[float] = Soil.empty()  ## m/s
var _truck_rate := 0.0
var _soil: Array[float] = Soil.empty()
var _soil_was: Array[float] = Soil.empty()
var _roll: Array[float] = [0.0, 0.0]
var _scuff := 0.0
var _rumble := 0.0
var _rumble_was := 0.0

var _bed := PackedFloat32Array()
var _steel := PackedFloat32Array()
var _tin := PackedFloat32Array()

# Cutting, as a blend of the soils being cut.
var _cut_level := 0.0
var _cut_was := 0.0
var _lump := 0.0       ## how much is tearing loose
var _lump_soft := 0.0  ## the same without the hard edge
var _lump_pitch := 1.0
var _cut_ring := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0])

# Oscillators and filters.
var _rng := RandomNumberGenerator.new()
var _grain: Array[float] = Soil.empty()
var _soil_ring := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
var _steel_ring := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _tin_ring := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _bar_ring := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _bar := 0.0
var _bar_at: Array[float] = [0.0, 0.5]  ## the two sides are never quite in step
var _low := 0.0
var _low2 := 0.0
var _thud := 0.0
var _thud_phase := 0.0
var _rattle := 0.0
var _squeak := 0.0
var _squeak_hz := 1800.0
var _squeak_phase := 0.0


## Changes to another machine's bucket and running gear.
func set_voice(v: EngineVoice, treads: Array[GroundMarks.Tread]) -> void:
	voice = v
	if not treads.is_empty():
		tread = treads[0].kind
		bar_pitch = treads[0].pitch
	_scraping = Soil.empty()
	_roll = [0.0, 0.0]
	_scuff = 0.0


## Soil landed: [param amounts] m^3 of each kind, as loud as [param near] (0..1).
## [param hollow] is 1 for an empty steel truck body, 0 for the ground.
func soil_landed(amounts: Array[float], near: float, hollow: float) -> void:
	for m in Soil.COUNT:
		_landed[m] += amounts[m] * near
	_in_truck += Soil.total(amounts) * near * hollow


## A bank slid by [param drop] m.
func soil_slid(drop: float, material: int, near: float) -> void:
	_slid[material] += drop * near


## Something came down, 0..1.
func knock(strength: float) -> void:
	if strength > _thud:
		_thud = strength
		_thud_phase = 0.0
		_rattle = strength


## Catches up with what has been happening for [param delta] seconds.
func advance(delta: float) -> void:
	var quick := clampf(delta * 18.0, 0.0, 1.0)
	# Soil arrives once a physics step, however often this is called.
	var slow := clampf(delta * 9.0, 0.0, 1.0)
	var per_second := 1.0 / maxf(delta, 0.001)
	for m in Soil.COUNT:
		var rub := pow(minf(scrape[m] / PLENTY_SCRAPING, 1.2), 0.7) * lerpf(0.65, 1.0, firm)
		_scraping[m] = lerpf(_scraping[m], rub, quick)
		_landing_rate[m] = lerpf(_landing_rate[m], _landed[m] * per_second, slow)
		_landing[m] = sqrt(_landing_rate[m] / PLENTY_LANDING)
		_sliding_rate[m] = lerpf(_sliding_rate[m], _slid[m] * per_second, slow)
		_sliding[m] = sqrt(_sliding_rate[m] / PLENTY_SLIDING)
		_landed[m] = 0.0
		_slid[m] = 0.0
	_truck_rate = lerpf(_truck_rate, _in_truck * per_second, slow)
	_truck = sqrt(_truck_rate / PLENTY_LANDING)
	_in_truck = 0.0
	for side in 2:
		_roll[side] = lerpf(_roll[side], absf(rolling[side]), quick)
	_scuff = lerpf(_scuff, scuff, quick)
	var fast := (_roll[0] + _roll[1]) * 0.5
	_rumble = ROLL_LOUD[tread] * minf(sqrt(fast) * 0.5, 1.2)
	for m in Soil.COUNT:
		var underfoot := (minf(sqrt(fast) * 0.35, 0.65) + minf(_scuff, 1.0) * 0.6) if m == on else 0.0
		_soil[m] = minf(_scraping[m] * CUT_GRAINS[m] + _landing[m] + _sliding[m] + underfoot, MOST) * lerpf(1.0, 0.6, wet)
		if _soil[m] < 0.004:
			_soil[m] = 0.0
		_rumble += _soil[m] * RUMBLE[m]
	_cut_level = minf(Soil.total(_scraping), 1.2)
	if _cut_level < 0.004:
		_cut_level = 0.0


## True if there is anything to hear.
func active() -> bool:
	return _rumble > 0.002 or _cut_level > 0.0 or _cut_was > 0.0 or _rumble_was > 0.0 or _thud > 0.001 or _squeak > 0.001


## Makes the next [param frames] samples.
func render(frames: int) -> PackedFloat32Array:
	_bed.resize(frames)
	_bed.fill(0.0)
	if frames <= 0 or not active():
		return _bed
	_steel.resize(frames)
	_steel.fill(0.0)
	_tin.resize(frames)
	_tin.fill(0.0)
	for m in Soil.COUNT:
		if _soil[m] > 0.0 or _soil_was[m] > 0.0:
			_shower(m, frames)
	if _cut_level > 0.0 or _cut_was > 0.0:
		_cut(frames)
	_rest(frames)
	return _bed


## Gain, c1 and c2 of a resonator at [param hz], [param width] of that wide.
func _ring(hz: float, width: float) -> PackedFloat32Array:
	var r := exp(-PI * width * hz / RATE)
	var w := TAU * hz / RATE
	return PackedFloat32Array([(1.0 - r * r) * sin(w), 2.0 * r * cos(w), r * r])


## Adds the grains of soil [param m] to the bed, and what they do to the
## truck they land in.
func _shower(m: int, frames: int) -> void:
	var noise := MachineSynth.noise()
	var level := _soil_was[m] * LOUD[m]
	var d_level := (_soil[m] * LOUD[m] - level) / frames
	var busy := maxf(_soil[m], _soil_was[m])
	_soil_was[m] = _soil[m]
	var odds := 1.0 - 2.0 * GRAINS[m] * clampf(busy, 0.15, 1.3) / RATE
	var fade := exp(-1.0 / (GRAIN_TIME[m] * lerpf(1.0, 1.8, wet) * RATE))
	var hiss := HISS[m]
	var big := STONES[m]
	var c := _ring(GRAIN_HZ[m] * lerpf(1.0, 0.65, wet), GRAIN_WIDTH[m])
	var g := c[0]
	var a := c[1]
	var b := c[2]
	var y := _soil_ring[m * 2]
	var z := _soil_ring[m * 2 + 1]
	var grain := _grain[m]
	var on_tin := 1.7 * _truck / maxf(Soil.total(_landing), 0.05) if _landing[m] > 0.0 else 0.0
	var bed := _bed
	var tin := _tin
	var at := _rng.randi()
	var other := at + 1 + _rng.randi() % 9973
	for i in frames:
		level += d_level
		var n := noise[(at + i) & MASK]
		grain *= fade
		if noise[(other + i * 3) & MASK] > odds:
			grain += 0.4 + big * n * n * n * n  # mostly small, now and then a big one
		var x := n * (grain + hiss) * level
		var s := g * x + a * y - b * z
		z = y
		y = s
		bed[i] += s
		tin[i] += x * on_tin
	_bed = bed
	_tin = tin
	_grain[m] = grain
	_soil_ring[m * 2] = y
	_soil_ring[m * 2 + 1] = z


## Average of [param values] over the soils being cut.
func _of_cut(values: Array[float]) -> float:
	var sum := 0.0
	var all := 0.0
	for m in Soil.COUNT:
		sum += values[m] * _scraping[m]
		all += _scraping[m]
	return sum / all if all > 0.0 else values[on]


## Adds the bucket or blade cutting through the ground to the bed, and
## what that does to its steel.
func _cut(frames: int) -> void:
	var noise := MachineSynth.noise()
	var loud := _of_cut(CUT_LOUD) * lerpf(1.0, 0.8, wet)
	var level := _cut_was * loud
	var d_level := (_cut_level * loud - level) / frames
	_cut_was = _cut_level
	var odds := _of_cut(CUT_LUMPS) * lerpf(0.4, 1.2, minf(_cut_level, 1.0)) / RATE
	var fade := exp(-1.0 / (_of_cut(CUT_TIME) * RATE))
	var steady := _of_cut(CUT_STEADY)
	var grit := _of_cut(GRIT) * lerpf(1.0, 0.5, wet)
	var hz := _of_cut(CUT_HZ) * lerpf(1.0, 0.8, wet)
	var c := _ring(hz * _lump_pitch, 1.1)
	var g0 := c[0] * 2.4
	var a0 := c[1]
	var b0 := c[2]
	c = _ring(_of_cut(GRIT_HZ), 1.3)
	var g1 := c[0] * grit
	var a1 := c[1]
	var b1 := c[2]
	var y0 := _cut_ring[0]
	var z0 := _cut_ring[1]
	var y1 := _cut_ring[2]
	var z1 := _cut_ring[3]
	var dull := _cut_ring[4]
	var smooth := minf(TAU * hz * 2.2 / RATE, 0.9)
	var lump := _lump
	var soft := _lump_soft
	var bed := _bed
	var steel := _steel
	var at := _rng.randi()
	var other := at + 1 + _rng.randi() % 9973
	var next := -log(1.0 - _rng.randf()) / odds
	for i in frames:
		level += d_level
		lump *= fade
		next -= 1.0
		if next <= 0.0:
			next = -log(1.0 - _rng.randf()) / odds
			var size := _rng.randf()
			lump = maxf(lump, 0.35 + 1.1 * size * size)
			# Big lumps are deeper.
			_lump_pitch = 1.25 - 0.5 * size
		soft += (lump - soft) * 0.008
		var heave := (steady + soft) * level
		var x := noise[(at + i) & MASK]
		var y := g0 * x + a0 * y0 - b0 * z0
		z0 = y0
		y0 = y
		dull += (y - dull) * smooth
		var body := dull * heave
		y = g1 * noise[(other + i * 3) & MASK] + a1 * y1 - b1 * z1
		z1 = y1
		y1 = y
		bed[i] += body + y * heave
		steel[i] += (body + y * heave) * 0.25
	_bed = bed
	_steel = steel
	_lump = lump
	_lump_soft = soft
	_cut_ring = PackedFloat32Array([y0, z0, y1, z1, dull])


## Adds everything that isn't soil.
func _rest(frames: int) -> void:
	var noise := MachineSynth.noise()
	var bed := _bed
	var steel := _steel
	var tin := _tin
	var rumble := _rumble_was
	var d_rumble := (_rumble - rumble) / frames
	_rumble_was = _rumble if _rumble > 0.002 else 0.0
	# The bucket: two notes of a stiff steel shell.
	var c := _ring(voice.shell_hz, 0.12)
	var c2 := _ring(voice.shell_hz * 2.7, 0.09)
	var g0 := c[0] * voice.shell_level * 2.2
	var a0 := c[1]
	var b0 := c[2]
	var g1 := c2[0] * voice.shell_level * 2.2
	var a1 := c2[1]
	var b1 := c2[2]
	var y0 := _steel_ring[0]
	var z0 := _steel_ring[1]
	var y1 := _steel_ring[2]
	var z1 := _steel_ring[3]
	# The truck's body: a big thin box.
	c = _ring(165.0, 0.12)
	c2 = _ring(430.0, 0.07)
	var g2 := c[0] * 4.0
	var a2 := c[1]
	var b2 := c[2]
	var g3 := c2[0] * 4.5
	var a3 := c2[1]
	var b3 := c2[2]
	var y2 := _tin_ring[0]
	var z2 := _tin_ring[1]
	var y3 := _tin_ring[2]
	var z3 := _tin_ring[3]
	# The tread.
	c = _ring(BAR_HZ[tread], BAR_WIDTH[tread])
	c2 = _ring(BAR_HZ[tread] * 2.4, BAR_WIDTH[tread] * 0.8)
	var g4 := c[0] * 3.0
	var a4 := c[1]
	var b4 := c[2]
	var g5 := c2[0] * 1.6
	var a5 := c2[1]
	var b5 := c2[2]
	var y4 := _bar_ring[0]
	var z4 := _bar_ring[1]
	var y5 := _bar_ring[2]
	var z5 := _bar_ring[3]
	var bar := _bar
	var bar_fade := exp(-1.0 / (BAR_TIME[tread] * RATE))
	var bar_level := BAR_LOUD[tread]
	var squeaky := tread == GroundMarks.Kind.STEEL_TRACK
	var left := _bar_at[0]
	var right := _bar_at[1]
	var d_left := _roll[0] / bar_pitch / RATE
	var d_right := _roll[1] / bar_pitch / RATE
	var low := _low
	var low2 := _low2
	var thud := _thud
	var thud_fade := exp(-1.0 / (0.07 * sqrt(90.0 / voice.thud_hz) * RATE))
	var rattle := _rattle
	var rattle_fade := exp(-1.0 / (0.03 * RATE))
	var phase := _thud_phase
	var squeak := _squeak
	var squeak_fade := exp(-1.0 / (0.05 * RATE))
	var squeak_phase := _squeak_phase
	var at := _rng.randi()
	for i in frames:
		rumble += d_rumble
		var n := noise[(at + i) & MASK]
		low += (n - low) * 0.035
		low2 += (low - low2) * 0.05
		var s := bed[i] + low2 * rumble * 2.6

		var x := steel[i] + n * rattle * 0.9
		var y := g0 * x + a0 * y0 - b0 * z0
		z0 = y0
		y0 = y
		s += y
		y = g1 * x + a1 * y1 - b1 * z1
		z1 = y1
		y1 = y
		s += y

		x = tin[i]
		y = g2 * x + a2 * y2 - b2 * z2
		z2 = y2
		y2 = y
		s += y
		y = g3 * x + a3 * y3 - b3 * z3
		z3 = y3
		y3 = y
		s += y

		left += d_left
		right += d_right
		if left >= 1.0 or right >= 1.0:
			var speed := _roll[0] if left >= 1.0 else _roll[1]
			if left >= 1.0:
				left -= 1.0
			if right >= 1.0:
				right -= 1.0
			# Uneven ground: no two bars come down alike.
			bar += bar_level * minf(sqrt(speed), 1.3) * _rng.randf_range(0.35, 1.0)
			if squeaky and _rng.randf() < SQUEAKS * (1.0 + 3.0 * minf(_scuff, 1.0)):
				squeak = _rng.randf_range(0.3, 1.0)
				_squeak_hz = _rng.randf_range(1300.0, 2300.0)
		bar *= bar_fade
		x = n * bar
		y = g4 * x + a4 * y4 - b4 * z4
		z4 = y4
		y4 = y
		s += y
		y = g5 * x + a5 * y5 - b5 * z5
		z5 = y5
		y5 = y
		s += y

		if thud > 0.001:
			thud *= thud_fade
			rattle *= rattle_fade
			phase += TAU * voice.thud_hz * (0.8 + 0.9 * thud) / RATE
			s += sin(phase) * thud * 1.1 + (low2 * 5.0 + low * 2.5) * thud
		if squeak > 0.001:
			squeak *= squeak_fade
			squeak_phase += TAU * _squeak_hz * (1.0 + 0.12 * squeak) / RATE
			s += sin(squeak_phase) * squeak * (1.0 - squeak) * 0.16
		bed[i] = s * VOLUME
	_bed = bed
	_steel_ring = PackedFloat32Array([y0, z0, y1, z1])
	_tin_ring = PackedFloat32Array([y2, z2, y3, z3])
	_bar_ring = PackedFloat32Array([y4, z4, y5, z5])
	_bar = bar
	_bar_at = [left, right]
	_low = low
	_low2 = low2
	_thud = thud if thud > 0.001 else 0.0
	_rattle = rattle
	_thud_phase = fmod(phase, TAU)
	_squeak = squeak
	_squeak_phase = fmod(squeak_phase, TAU)
