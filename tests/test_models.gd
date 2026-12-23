extends SceneTree
## Checks the machine models hold together: over the whole range of every
## joint the rams stay in their barrels and the bucket links reach, the tracks
## run opposite ways when turning on the spot, and a digger's bucket stops at
## its own body.
## Run:  godot --headless --path . -s res://tests/test_models.gd

var main: Node
var f := 0
var failures := 0
var mini
var big
var pads := []


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print("  ok   " if cond else "  FAIL ", msg)
	if not cond:
		failures += 1


## Sweeps the joints in [param ranges] together, as [name, lowest, highest].
func _sweep(m, ranges: Array) -> void:
	const N := 12
	var was := []
	for r in ranges:
		was.append(m.get(r[0]))
	var gap := 0.0
	var loose := 0
	for i in int(pow(N + 1, ranges.size())):
		var rest := i
		for r in ranges:
			m.set(r[0], lerpf(r[1], r[2], float(rest % (N + 1)) / N))
			rest /= N + 1
		m._pose_arm()
		m._update_rams()
		for l in m._linkages:
			gap = maxf(gap, l.gap())
		for r in m._rams:
			var now: float = r.length()
			if now > r.barrel_length + r.rod_length or now < r.rod_length or now < r.barrel_length:
				loose += 1
	for k in ranges.size():
		m.set(ranges[k][0], was[k])
	m._pose_arm()
	var names := ", ".join(ranges.map(func(r): return r[0]))
	check(loose == 0, "%s: rams stay in their barrels (%s)" % [m.display_name, names])
	check(gap < 0.002, "%s: bucket links reach (%s, %.1f mm)" % [m.display_name, names, gap * 1000.0])


func _clear_start(m) -> void:
	check(m._own_depth() == 0.0, "%s: starts clear of itself" % m.display_name)


func _physics_process(_dt: float) -> bool:
	f += 1
	if f == 3:
		mini = main.get_node("Machines/MiniDigger")
		big = main.get_node("Machines/BigExcavator")
		var jcb = main.get_node("Machines/BackhoeLoader")
		var roller = main.get_node("Machines/Roller")
		for m in [mini, big]:
			for r in [["boom", m.boom_min, m.boom_max], ["stick", m.stick_min, m.stick_max], ["bucket", m.bucket_min, m.bucket_max]]:
				_sweep(m, [r])
		_sweep(mini, [["blade_height", mini.BLADE_MIN, mini.BLADE_MAX]])
		_sweep(jcb, [["lift", jcb.LIFT_MIN, jcb.LIFT_MAX], ["tilt", jcb.TILT_MIN, jcb.TILT_MAX]])
		for r in [["boom", jcb.BOOM_MIN, jcb.BOOM_MAX], ["stick", jcb.STICK_MIN, jcb.STICK_MAX], ["bucket", jcb.BUCKET_MIN, jcb.BUCKET_MAX]]:
			_sweep(jcb, [r])
		_sweep(roller, [["steer", -roller.max_steer_deg, roller.max_steer_deg]])
		for m in [mini, big, jcb]:
			_clear_start(m)
		pads = mini._track_run.duplicate()
		main._activate(mini)
		Input.action_press("turn_left")
	elif f == 60:
		Input.action_release("turn_left")
		check(mini._track_run[0] < pads[0] - 0.05 and mini._track_run[1] > pads[1] + 0.05,
				"turning left on the spot runs the left track back and the right one forward")
	elif f == 100:
		# In the air, reach in under the boom towards the raised blade.
		mini.boom = -5.0
		mini.stick = -120.0
		mini.bucket = -60.0
		mini.blade_height = 0.4
		mini._pose_arm()
		_clear_start(mini)
		Input.action_press("stick_in")
		Input.action_press("boom_down")
	elif f > 100 and f < 340:
		if SolidBox.depth(mini._tool_solids, mini._body_solids) > SolidBox.TOUCH + 0.001:
			check(false, "the bucket stays out of the digger's own body")
			f = 339
	elif f == 340:
		check(true, "the bucket stays out of the digger's own body")
		print("ALL TESTS PASSED" if failures == 0 else "%d FAILED" % failures)
		quit(0 if failures == 0 else 1)
	return false
