class_name RollerLesson
extends Lesson
## Compacting fill with the roller.

const SIZE := Vector2(1.6, 4.0)
## The strip thins out at its edges, where the drum rides on the middle and
## can't reach. Only this deep and deeper counts.
const COUNTED := 0.15
const LAYER := 0.2
const TARGET := 0.65

var _centre := Vector3.ZERO
var _cells := PackedInt32Array()


func _init() -> void:
	title = "Roll it firm"
	brief = "Loose fill ruts and slumps. Roll this strip until it's packed: it goes darker as it firms up."
	start_pos = Vector3(-40, 0, -8)


func _build_markers() -> void:
	_centre = _at(0.0, 7.0)
	var n := roundi(SIZE.y / 0.5)
	for k in n:
		for x: float in [-0.4, 0.4]:
			terrain.deposit(_centre + Vector3(x, 0.0, (k + 0.5) * 0.5 - SIZE.y * 0.5), 0.5,
					SIZE.x * SIZE.y * LAYER / (n * 2.0), Soil.pure(Soil.TOPSOIL))
	terrain.settle_fully()
	_cells.clear()
	var strip := _cells_in_rect(_centre, SIZE)
	var loose := terrain.read("loose", strip)
	for k in strip.size():
		if loose[k] >= COUNTED:
			_cells.append(strip[k])
	for x: float in [-1.0, 1.0]:
		for z: float in [-0.5, 0.5]:
			_peg(_centre + Vector3(x * (SIZE.x * 0.5 + 0.5), 0.0, z * SIZE.y), 1.0)


func _packed() -> float:
	var ok := 0
	var loose := terrain.read("loose", _cells)
	var compaction := terrain.read("compaction", _cells)
	for k in _cells.size():
		if loose[k] < 0.02 or compaction[k] >= TARGET:
			ok += 1
	return float(ok) / maxf(_cells.size(), 1)


func _make_steps() -> Array[LessonStep]:
	var far := _at(0.0, 13.5)
	return [
		LessonStep.new("Vibration on", "Press {swap_seat} to switch the drum's vibration on. Each pass then packs the soil much harder.",
				["swap_seat"], func() -> float: return 1.0 if machine.get("vibrating") else 0.0),
		LessonStep.new("Roll the strip", "Roll slowly over the strip, forward ({drive_forward}) and back ({drive_back}), until it's all packed.",
				["drive_forward", "drive_back", "turn_left", "turn_right"], func() -> float: return _packed() / 0.72)
				.with_begin(func() -> void: _show_spot(_centre, 0.8))
				.with_hint("Run the drum right off both ends. Steer a little to catch the edges."),
		LessonStep.new("Vibration off", "Press {swap_seat} again. Vibrating on firm ground only shakes the machine.",
				["swap_seat"], func() -> float: return 0.0 if machine.get("vibrating") else 1.0),
		LessonStep.new("Drive off", "Drive over the firm strip to the ring ({drive_forward}). See how it carries you without rutting.",
				["drive_forward", "turn_left", "turn_right"], _reaches(far, 1.2))
				.with_begin(func() -> void: _show_spot(far, 1.2)),
	]
