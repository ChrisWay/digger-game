class_name Level
extends RefCounted
## One level of the [Career]: a job or lesson, the machine it is played with,
## what has to be finished before it, and how the player has done so far.

## What earns each star. A star is kept once earned, even if a later attempt
## misses it.
enum Goal { FINISH = 1, TIME = 2, CLEAN = 4 }

var id := ""
var training := false
var job: Job
var machine: Machine
## Ids of the levels that unlock this one.
var needs: Array = []
## Time for the second star (s).
var par := 60.0

var goals := 0       ## earned so far (Goal flags)
var best_time := 0.0 ## 0 = never finished


func stars() -> int:
	return stars_of(goals)


static func stars_of(flags: int) -> int:
	var n := 0
	for g: int in Goal.values():
		if flags & g:
			n += 1
	return n


func finished() -> bool:
	return goals & Goal.FINISH != 0


## What the player has to do for [param goal].
func goal_text(goal: Goal) -> String:
	match goal:
		Goal.FINISH: return "Finish the level"
		Goal.TIME: return "Finish within %d:%02d" % [int(par) / 60, int(par) % 60]
	return job.clean_goal()
