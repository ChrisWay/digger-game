class_name LessonStep
extends RefCounted
## One thing to do in a [Lesson]: what the player is told, which controls it
## takes, and how to tell when it's done.

## Short name for the checklist.
var title := ""
## What to do. [code]{action}[/code] becomes the key or gamepad control for
## that action.
var text := ""
## Extra help, shown when the player has been on the step for a while.
var hint := ""
## Input actions to light up on the control diagram.
var actions: Array[String] = []
## Returns how far along the step is, 0..1.
var check: Callable
## Called when the step comes up, e.g. to put a marker down.
var begin: Callable
## Seconds the check has to stay complete.
var hold := 0.15


func _init(p_title: String, p_text: String, p_actions: Array[String], p_check: Callable) -> void:
	title = p_title
	text = p_text
	actions = p_actions
	check = p_check


func with_hint(h: String) -> LessonStep:
	hint = h
	return self


func with_begin(c: Callable) -> LessonStep:
	begin = c
	return self


func holding(seconds: float) -> LessonStep:
	hold = seconds
	return self
