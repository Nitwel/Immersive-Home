extends Node3D
## Checks the physical controls of the entity widgets: the switch's rocker, and the
## knobs of the light (brightness) and climate (setpoint). Runs against the simulated
## Home Assistant. Run headless:
##   godot --headless res://test/content/entities/physical_controls_check.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const MockHomeApi = preload ("res://lib/home_apis/demo/simulated_api.gd")
const Finger = preload ("res://lib/utils/touch/finger.gd")

const STATES = {
	"switch.plug": {"state": "off", "attributes": {"friendly_name": "Plug"}},
	"light.lamp": {"state": "on", "attributes": {"friendly_name": "Lamp", "brightness": 128, "supported_color_modes": ["brightness"]}},
	"climate.room": {"state": "heat", "attributes": {"friendly_name": "Room", "hvac_modes": ["off", "heat"], "hvac_action": "heating",
		"current_temperature": 20.0, "temperature": 21.0, "min_temp": 7, "max_temp": 30, "target_temp_step": 0.5}},
	"climate.range": {"state": "heat_cool", "attributes": {"friendly_name": "Office", "hvac_modes": ["off", "heat_cool"],
		"target_temp_low": 20, "target_temp_high": 24, "min_temp": 10, "max_temp": 30}},
}

var _failures := 0
var mock: MockHomeApi
var calls := []

func _check(ok: bool, text: String):
	print("%s  %s" % ["PASS" if ok else "FAIL", text])
	if !ok:
		_failures += 1

func _ready():
	HomeApi.reconnect_timer.stop()
	if HomeApi.api != null:
		HomeApi.remove_child(HomeApi.api)
		HomeApi.api.queue_free()
	mock = MockHomeApi.new(STATES.duplicate(true))
	HomeApi.api = mock
	HomeApi.add_child(mock)
	mock.on_call.connect(func(entity, state, attributes): calls.append([entity, state, attributes]))

	await _check_switch()
	await _check_light()
	await _check_climate()

	print("%d failures" % _failures)
	get_tree().quit(_failures)

func _spawn(id: String):
	var entity = EntityFactory.create_entity(id)
	add_child(entity)
	for i in 10:
		await get_tree().process_frame
	return entity

func _push(entity, at: Vector3) -> EventTouch:
	var finger = Finger.new()
	finger.type = Finger.Type.INDEX_RIGHT
	finger.area = Area3D.new()
	add_child(finger.area)
	finger.area.global_position = entity.to_global(at)
	var event = EventTouch.new()
	event.target = entity.get_node("TouchArea")
	event.fingers.assign([finger])
	return event

func _check_switch():
	var plug = await _spawn("switch.plug")
	_check(!plug.active.value, "the switch starts off")

	calls.clear()
	plug._on_touch_enter(_push(plug, Vector3(0, -0.03, 0.03)))
	_check(calls.is_empty(), "pushing the off half of an off switch does nothing")

	plug._last_push_ms = -10000
	plug._on_touch_enter(_push(plug, Vector3(0, 0.03, 0.03)))
	_check(calls.size() == 1 && calls[0][1] == "on", "pushing the top half switches it on: %s" % [calls])
	await get_tree().create_timer(0.3).timeout
	_check(plug.active.value && plug._paddle.rotation.x < 0, "the paddle tips to on")

	calls.clear()
	plug._on_touch_enter(_push(plug, Vector3(0, -0.03, 0.03)))
	_check(calls.is_empty(), "a second push right after doesn't count")
	plug._last_push_ms = -10000
	plug._on_touch_enter(_push(plug, Vector3(0, -0.03, 0.03)))
	_check(calls.size() == 1 && calls[0][1] == "off", "pushing the bottom half switches it off: %s" % [calls])

	calls.clear()
	plug._on_click(null)
	await get_tree().create_timer(0.3).timeout
	_check(calls.size() == 1, "clicking from afar toggles it")
	plug.queue_free()

func _check_light():
	var lamp = await _spawn("light.lamp")
	var knob = lamp.brightness_knob
	_check(knob.get_parent() == lamp, "a dimmable light has a brightness knob")
	_check(absf(knob.value - 50) <= 1, "the knob shows the brightness: %s" % knob.value)

	calls.clear()
	knob.emit_interval = 0
	knob.turn(deg_to_rad(54)) # a fifth of the sweep
	_check(calls.size() == 1 && calls[0][1] == "on" && absi(calls[0][2].get("brightness", 0) - 178) <= 3,
		"turning it up a fifth sends the brightness: %s" % [calls])
	lamp.queue_free()

	var plain = EntityFactory.create_entity("light.lamp")
	mock.entities["light.lamp"].attributes.supported_color_modes = ["onoff"]
	add_child(plain)
	for i in 10:
		await get_tree().process_frame
	_check(plain.brightness_knob.get_parent() != plain, "an on/off light has none")
	plain.queue_free()

func _check_climate():
	var room = await _spawn("climate.room")
	_check(is_equal_approx(room.knob.value, 21.0), "the knob shows the setpoint: %s" % room.knob.value)
	_check(room.knob.min == 7 && room.knob.max == 30 && room.knob.step == 0.5, "within the device's limits and steps")

	calls.clear()
	room.knob.turn(room.knob.SWEEP / 23.0 * 2.0) # two degrees, as 270° spans 23
	_check(room.target_label.text == "23°", "turning shows the new setpoint at once: %s" % room.target_label.text)
	await get_tree().create_timer(room.SEND_DELAY + 0.5).timeout
	_check(calls.size() == 1 && is_equal_approx(calls[0][2].get("temperature", 0), 23.0), "and sends it once the hand rests: %s" % [calls])
	room.queue_free()

	var office = await _spawn("climate.range")
	_check(office.knob.value == 20 && office.knob.max == 26, "a range turns by its lower end, keeping its width")
	calls.clear()
	office.knob.turn(office.knob.SWEEP / 16.0)
	await get_tree().create_timer(office.SEND_DELAY + 0.5).timeout
	_check(calls.size() == 1 && calls[0][2].get("target_temp_low") == 21.0 && calls[0][2].get("target_temp_high") == 25.0,
		"turning moves the whole range: %s" % [calls])
	office.queue_free()
