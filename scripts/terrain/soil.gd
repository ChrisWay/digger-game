class_name Soil
extends RefCounted
## Soil material table. Each material has its own angle of repose when loose,
## the steepest face it holds when undisturbed, a colour and a bulk density.
##
## All numbers are GUESSES from typical geotechnical ranges and need tuning
## by feel:
##   - loose repose: dry sand ~30-34 deg, loose earth ~32-37, gravel ~35-40,
##     lumpy clay spoil up to ~40-45.
##   - undisturbed faces: clay stands near vertical for a while, sand barely
##     steeper than its repose angle.

enum { TOPSOIL, CLAY, SAND, GRAVEL }
const COUNT := 4

const NAMES: Array[String] = ["Topsoil", "Clay", "Sand", "Gravel"]
const LOOSE_REPOSE_DEG: Array[float] = [35.0, 42.0, 31.0, 38.0]
const SOLID_REPOSE_DEG: Array[float] = [65.0, 78.0, 42.0, 55.0]
## Saturated values. Water does different things to different soils: damp
## sand gains cohesion and stands steeper (sandcastles), wet clay and topsoil
## turn to mud and slump, gravel drains and barely changes. GUESSES.
const LOOSE_REPOSE_WET_DEG: Array[float] = [29.0, 27.0, 40.0, 37.0]
const SOLID_REPOSE_WET_DEG: Array[float] = [55.0, 58.0, 62.0, 52.0]
## How hard each undisturbed material is to cut, relative to clay (1.0).
## Loose spoil is far weaker (see [constant LOOSE_DIG_STRENGTH]) until it is
## compacted. Wet clay and topsoil soften. GUESSES.
const DIG_STRENGTH: Array[float] = [0.55, 1.0, 0.45, 0.8]
const DIG_STRENGTH_WET: Array[float] = [0.4, 0.7, 0.5, 0.8]
const LOOSE_DIG_STRENGTH := 0.18
## How much more room each material takes up once it is dug, as a share of what
## it took up in the ground: 1 m^3 of clay in the ground makes 1.3 m^3 of
## spoil. Compacting it fully takes it back to where it was. GUESSES from
## typical earthmoving figures (sand and gravel 10-15%, soils and clay 20-40%).
const SWELL: Array[float] = [0.25, 0.3, 0.12, 0.12]
## Bulk density, tonnes per m^3 (loose).
const DENSITY: Array[float] = [1.3, 1.7, 1.6, 1.8]
## How lumpy each material breaks up, 0 (runs like sugar) to 1 (big clods). Only
## for looks.
const LUMPS: Array[float] = [0.6, 1.0, 0.1, 0.55]
## How much dust each material makes when it is dry, 0 to 1. Only for looks.
const DUST: Array[float] = [0.8, 0.5, 0.7, 0.5]
const COLOR_LOOSE: Array[Color] = [
	Color(0.36, 0.26, 0.17),
	Color(0.62, 0.36, 0.2),
	Color(0.83, 0.71, 0.48),
	Color(0.5, 0.49, 0.46),
]
const COLOR_SOLID: Array[Color] = [
	Color(0.27, 0.19, 0.12),
	Color(0.55, 0.31, 0.17),
	Color(0.76, 0.64, 0.42),
	Color(0.43, 0.42, 0.4),
]


static func loose_repose(material: int, moisture: float) -> float:
	return lerpf(LOOSE_REPOSE_DEG[material], LOOSE_REPOSE_WET_DEG[material], moisture)


static func solid_repose(material: int, moisture: float) -> float:
	return lerpf(SOLID_REPOSE_DEG[material], SOLID_REPOSE_WET_DEG[material], moisture)


## A mix that is all one material, as fractions summing to 1.
static func pure(material: int) -> Array[float]:
	var m: Array[float] = [0.0, 0.0, 0.0, 0.0]
	m[material] = 1.0
	return m


static func empty() -> Array[float]:
	return [0.0, 0.0, 0.0, 0.0]


static func total(amounts: Array[float]) -> float:
	return amounts[0] + amounts[1] + amounts[2] + amounts[3]


## Volume that [param amounts] of loose soil took up in the ground.
static func in_ground(amounts: Array[float]) -> float:
	var v := 0.0
	for k in COUNT:
		v += amounts[k] / (1.0 + SWELL[k])
	return v


## Index of the material with the largest share.
static func dominant(amounts: Array[float]) -> int:
	var best := 0
	for k in range(1, COUNT):
		if amounts[k] > amounts[best]:
			best = k
	return best


static func mix_color(amounts: Array[float], loose := true) -> Color:
	var t := total(amounts)
	if t <= 0.0:
		return COLOR_LOOSE[TOPSOIL]
	var table := COLOR_LOOSE if loose else COLOR_SOLID
	var c := Color(0, 0, 0)
	for k in COUNT:
		c += table[k] * (amounts[k] / t)
	c.a = 1.0
	return c
