extends Node3D
## Checks the knob: twisting the wrist while holding the trigger turns it, and so do
## fingers that pinch and twist it or circle its rim. Run headless:
##   godot --headless res://test/ui/knob_check.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")
const Initiator = preload ("res://lib/utils/pointer/initiator.gd")
const Finger = preload ("res://lib/utils/touch/finger.gd")

var _failures := 0

func _check(ok: bool, text: String):
	print("%s  %s" % ["PASS" if ok else "FAIL", text])
	if !ok:
		_failures += 1

func _ready():
	var knob = KnobScene.instantiate()
	knob.min = 0
	knob.max = 270
	knob.step = 1
	knob.emit_interval = 0
	add_child(knob)
	knob.value = 100

	_check(is_equal_approx(knob.angle_of(0), deg_to_rad(-135)) && is_equal_approx(knob.angle_of(270), deg_to_rad(135)), "the value sweeps 270° from lower left to lower right")
	_check(is_equal_approx(knob.get_node("Dial").rotation.z, -knob.angle_of(100)), "the dial points at the value")

	var emitted = []
	knob.on_value_changed.connect(func(value): emitted.append(value))

	# From a distance: a ray in front of the knob, pointing at it (along -z)
	var ray = RayCast3D.new()
	ray.position = Vector3(0, 0, 2)
	add_child(ray)
	var event = EventPointer.new()
	event.ray = ray
	event.initiator = Initiator.new()
	event.initiator.type = Initiator.Type.HAND_RIGHT
	knob._on_press_down(event)

	# Rolling the wrist clockwise (as the user sees it) by 30° turns it up by 30 (1 per degree here)
	ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(30))
	knob._process(0.016)
	_check(absf(knob.value - (100 + 30 - 4)) <= 1, "a clockwise twist of 30° turns it up, minus the dead zone: %s" % knob.value)

	# Pointing somewhere else without rolling doesn't turn it
	var before = knob.value
	ray.rotate(Vector3.UP, deg_to_rad(20))
	knob._process(0.016)
	_check(absf(knob.value - before) <= 1, "aiming elsewhere without twisting keeps the value: %s" % knob.value)

	# Past 180° it keeps counting
	for i in 8:
		ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(-30))
		knob._process(0.016)
	_check(knob.value == 0, "twisting back far stops at the minimum: %s" % knob.value)
	knob._on_press_up(event)
	_check(!knob.is_turning(), "letting go ends the turn")
	_check(!emitted.is_empty() && emitted[-1] == knob.value, "changes are reported")

	ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(60))
	knob._process(0.016)
	_check(knob.value == 0, "after letting go the wrist doesn't turn it")

	# Within reach: a pinch of thumb and index finger, twisted clockwise by 45°
	knob.value = 100
	var thumb = _finger(Finger.Type.THUMB_RIGHT, Vector2(-0.025, 0))
	var index = _finger(Finger.Type.INDEX_RIGHT, Vector2(0.025, 0))
	var touch = EventTouch.new()
	touch.fingers.assign([thumb, index])
	knob._on_touch_enter(touch)
	_place(thumb, Vector2(-0.025, 0).rotated(deg_to_rad(-45)))
	_place(index, Vector2(0.025, 0).rotated(deg_to_rad(-45)))
	knob._on_touch_move(touch)
	_check(absf(knob.value - 145) <= 1, "a pinch twisted 45° clockwise turns it up by 45: %s" % knob.value)

	# One finger circling the rim counter-clockwise turns it down
	var single = EventTouch.new()
	single.fingers.assign([index])
	_place(index, Vector2(0, 0.028))
	knob._on_touch_move(single)
	_check(absf(knob.value - 145) <= 1, "a new set of fingers doesn't make it jump: %s" % knob.value)
	_place(index, Vector2(0, 0.028).rotated(deg_to_rad(60)))
	knob._on_touch_move(single)
	_check(absf(knob.value - 85) <= 1, "a finger circling the rim 60° counter-clockwise turns it down by 60: %s" % knob.value)

	# A finger at the centre has no direction to turn
	_place(index, Vector2(0.002, 0.001))
	knob._on_touch_move(single)
	_place(index, Vector2(-0.002, 0.001))
	knob._on_touch_move(single)
	_check(absf(knob.value - 85) <= 1, "a finger at the centre doesn't turn it: %s" % knob.value)
	knob._on_touch_leave(single)
	_check(!knob.is_turning(), "taking the fingers away ends the turn")

	# Pressing without turning is a click: from a distance, or a fingertip on the face
	var presses = [0]
	var afar = []
	knob.on_pressed.connect(func(from_afar): presses[0] += 1; afar.append(from_afar))
	ray.rotation = Vector3.ZERO
	knob._on_press_down(event)
	ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(2)) # within the dead zone
	knob._process(0.016)
	knob._on_press_up(event)
	_check(presses[0] == 1, "a click from afar without twisting presses it")
	knob._on_press_down(event)
	ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(30))
	knob._process(0.016)
	knob._on_press_up(event)
	_check(presses[0] == 1, "a click that twisted it isn't a press")
	_place(index, Vector2(0.001, 0.001))
	knob._on_touch_enter(single)
	knob._on_touch_leave(single)
	_check(presses[0] == 2 && afar == [true, false], "a fingertip pushed onto the middle presses it, and says it was close: %s" % [afar])
	_place(index, Vector2(0, 0.028))
	knob._on_touch_enter(single)
	_place(index, Vector2(0, 0.028).rotated(deg_to_rad(30)))
	knob._on_touch_move(single)
	knob._on_touch_leave(single)
	_check(presses[0] == 2, "a finger turning the rim doesn't press it")
	knob.value = 85

	knob.disabled = true
	knob.turn(deg_to_rad(90))
	_check(absf(knob.value - 85) <= 1, "a disabled knob doesn't turn")
	knob.disabled = false

	# Acceleration: slow turns stay one to one, a quick twist goes further
	knob.acceleration = 2.5
	knob.value = 100
	ray.rotation = Vector3.ZERO
	knob._on_press_down(event)
	ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(4)) # past the dead zone
	knob._process(0.1)
	var slow_start = knob.value
	for i in 30: # 30° in 1.5 s, 20°/s
		ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(1))
		knob._process(0.05)
	_check(absf(knob.value - slow_start - 30) <= 1, "turned slowly, 30° of wrist is still 30: %s" % (knob.value - slow_start))
	var fast_start = knob.value
	for i in 6: # 30° in 0.06 s, 500°/s
		ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(5))
		knob._process(0.01)
	_check(knob.value - fast_start > 45, "turned quickly, 30° of wrist goes much further: %s" % (knob.value - fast_start))
	knob._on_press_up(event)

	# A light's full range in one comfortable flick of the wrist
	knob.min = 0
	knob.max = 100
	knob.value = 0
	knob._on_press_down(event)
	ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(4))
	knob._process(0.01)
	for i in 12: # 120° in 0.24 s
		ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(10))
		knob._process(0.02)
	_check(knob.value == 100, "a quick 120° twist takes a light from 0 to 100 %%: %s" % knob.value)
	knob._on_press_up(event)

	knob.acceleration = 0.0
	knob.value = 0
	knob._on_press_down(event)
	ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(4))
	knob._process(0.01)
	for i in 12:
		ray.rotate_object_local(Vector3.FORWARD, deg_to_rad(10))
		knob._process(0.02)
	_check(absf(knob.value - 120.0 / 270.0 * 100) <= 1, "without acceleration the same twist turns it one to one: %s" % knob.value)
	knob._on_press_up(event)

	print("%d failures" % _failures)
	get_tree().quit(_failures)

func _finger(type, at: Vector2):
	var finger = Finger.new()
	finger.type = type
	finger.area = Area3D.new()
	add_child(finger.area)
	_place(finger, at)
	return finger

func _place(finger, at: Vector2):
	finger.area.global_position = Vector3(at.x, at.y, 0.02)
