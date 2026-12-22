class_name StarRow
extends Control
## A row of three stars, filled in for the goals earned. Drawn as polygons so
## it doesn't depend on the font having a star.

@export var star_size := 18.0:
	set(v):
		star_size = v
		custom_minimum_size = Vector2(v * 3.3, v)
		queue_redraw()
## [enum Level.Goal] flags.
var goals := 0:
	set(v):
		goals = v
		queue_redraw()

const LIT := Color(1.0, 0.78, 0.2)
const DARK := Color(1, 1, 1, 0.16)


func _init(p_size := 18.0, p_goals := 0) -> void:
	star_size = p_size
	goals = p_goals
	mouse_filter = MOUSE_FILTER_IGNORE


func _draw() -> void:
	var k := 0
	for g: int in Level.Goal.values():
		draw_star(self, Vector2(star_size * (0.5 + k * 1.15), size.y * 0.5), star_size * 0.5,
				LIT if goals & g else DARK)
		k += 1


static func draw_star(on: CanvasItem, centre: Vector2, r: float, color: Color) -> void:
	var pts := PackedVector2Array()
	for i in 10:
		var a := -PI * 0.5 + TAU * i / 10.0
		pts.append(centre + Vector2(cos(a), sin(a)) * r * (1.0 if i % 2 == 0 else 0.45))
	on.draw_colored_polygon(pts, color)
