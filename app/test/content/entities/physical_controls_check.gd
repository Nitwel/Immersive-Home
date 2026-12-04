extends Node3D
## Checks the physical controls of the entity widgets: the switch's rocker, and the
## knobs of the light (brightness), climate (setpoint), number, media player (volume), fan (speed), select, timer, cover (pull handle) lock (thumb-turn), push button and the alarm's keypad,
## the reading cards (sensor, binary sensor, weather, air quality), the camera, the person,
## the to-do list, the update and the event. Runs against the simulated
## Home Assistant. Run headless:
##   godot --headless res://test/content/entities/physical_controls_check.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const MockHomeApi = preload ("res://lib/home_apis/demo/simulated_api.gd")
const Finger = preload ("res://lib/utils/touch/finger.gd")
const Initiator = preload ("res://lib/utils/pointer/initiator.gd")
const Keyboard = preload ("res://content/system/keyboard/keyboard.gd")

const STATES = {
	"switch.plug": {"state": "off", "attributes": {"friendly_name": "Plug"}},
	"light.lamp": {"state": "on", "attributes": {"friendly_name": "Lamp", "brightness": 128, "supported_color_modes": ["brightness"]}},
	"climate.room": {"state": "heat", "attributes": {"friendly_name": "Room", "hvac_modes": ["off", "heat"], "hvac_action": "heating",
		"current_temperature": 20.0, "temperature": 21.0, "min_temp": 7, "max_temp": 30, "target_temp_step": 0.5}},
	"climate.range": {"state": "heat_cool", "attributes": {"friendly_name": "Office", "hvac_modes": ["off", "heat_cool"],
		"target_temp_low": 20, "target_temp_high": 24, "min_temp": 10, "max_temp": 30}},
	"number.percent": {"state": "40", "attributes": {"min": 0, "max": 100, "step": 1, "unit_of_measurement": "%"}},
	"number.setpoint": {"state": "21.5", "attributes": {"min": 15, "max": 30, "step": 0.5, "unit_of_measurement": "°C"}},
	"media_player.speaker": {"state": "playing", "attributes": {"friendly_name": "Speaker", "volume_level": 0.3}},
	"fan.geared": {"state": "on", "attributes": {"friendly_name": "Fan", "percentage": 66, "percentage_step": 33.333333}},
	"fan.smooth": {"state": "on", "attributes": {"friendly_name": "Smooth", "percentage": 40, "percentage_step": 1}},
	"select.mode": {"state": "medium", "attributes": {"friendly_name": "Mode", "options": ["low", "medium", "high"]}},
	"timer.egg": {"state": "idle", "attributes": {"friendly_name": "Eggs", "duration": "0:05:00", "remaining": "0:05:00"}},
	"cover.blind": {"state": "open", "attributes": {"friendly_name": "Blind", "current_position": 60}},
	"cover.garage": {"state": "closed", "attributes": {"friendly_name": "Garage", "device_class": "garage", "supported_features": 11}},
	"lock.door": {"state": "locked", "attributes": {"friendly_name": "Door"}},
	"input_button.bell": {"state": "unknown", "attributes": {"friendly_name": "Ring doorbell"}},
	"scene.movie": {"state": "unknown", "attributes": {"friendly_name": "Movie time", "entity_id": ["light.a", "light.b", "media_player.tv", "cover.blind"]}},
	"script.night": {"state": "off", "attributes": {"friendly_name": "Good night"}},
	"counter.cups": {"state": "7", "attributes": {"friendly_name": "Cups", "step": 1, "minimum": 0}},
	"alarm_control_panel.shed": {"state": "armed_away", "attributes": {"friendly_name": "Shed", "code_format": "number", "_code": "1234", "supported_features": 3}},
	"select.long": {"state": "a", "attributes": {"friendly_name": "Long", "options": ["a", "b", "c", "d", "e", "f", "g"]}},
	"sensor.room": {"state": "21.4", "attributes": {"friendly_name": "Room", "unit_of_measurement": "°C", "device_class": "temperature"}},
	"binary_sensor.door": {"state": "on", "attributes": {"friendly_name": "Door", "device_class": "door"}},
	"weather.home": {"state": "sunny", "attributes": {"friendly_name": "Home", "temperature": 18.2, "apparent_temperature": 17.1}},
	"air_quality.out": {"state": "12.4", "attributes": {"friendly_name": "Out"}},
	"camera.door": {"state": "idle", "attributes": {"friendly_name": "Door cam", "entity_picture": "res://assets/logo.png"}},
	"person.ann": {"state": "home", "attributes": {"friendly_name": "Ann", "device_trackers": ["device_tracker.ann_phone"]}},
	"device_tracker.ann_phone": {"state": "home", "attributes": {"friendly_name": "Ann phone", "battery_level": 64}},
	"sensor.ann_phone_area": {"state": "Kitchen", "attributes": {}},
	"todo.groceries": {"state": "2", "attributes": {"friendly_name": "Groceries", "_items": [
		{"uid": "a", "summary": "Milk", "status": "needs_action"}, {"uid": "b", "summary": "Basil", "status": "needs_action"}]}},
	"update.box": {"state": "on", "attributes": {"friendly_name": "Box", "installed_version": "1.0", "latest_version": "1.1",
		"release_summary": "Faster.", "supported_features": 5, "in_progress": false}},
	"event.bell": {"state": "unknown", "attributes": {"friendly_name": "Bell", "event_types": ["ring"]}},
	"date.trip": {"state": "2026-12-14", "attributes": {"friendly_name": "Trip"}},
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
	await _check_number()
	await _check_media()
	await _check_fan()
	await _check_select()
	await _check_timer()
	await _check_cover()
	await _check_lock()
	await _check_button()
	await _check_alarm()
	await _check_routines()
	await _check_counter()
	await _check_readings()
	await _check_camera_and_person()
	await _check_lists_and_updates()
	await _check_drums()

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
	_check(room.target_text() == "23°", "turning shows the new setpoint at once: %s" % room.target_text())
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

func _check_number():
	var percent = await _spawn("number.percent")
	_check(percent.knob.value == 40 && percent.knob.label_unit == "%", "a number shows its value on a knob: %s" % percent.knob.value)
	_check(percent.knob.acceleration > 0, "a wide range (100 steps) turns faster with a quick twist")
	calls.clear()
	percent.knob.emit_interval = 0
	percent.knob.turn(deg_to_rad(27)) # a tenth of the sweep
	_check(calls.size() == 1 && is_equal_approx(float(calls[0][1]), 50.0), "turning it sends the new value: %s" % [calls])
	percent.queue_free()

	var setpoint = await _spawn("number.setpoint")
	_check(setpoint.knob.value == 21.5 && setpoint.knob.step == 0.5, "the knob takes the number's range and step")
	_check(setpoint.knob.acceleration == 0, "a narrow range (30 steps) stays one to one")
	setpoint.queue_free()

func _check_media():
	var speaker = await _spawn("media_player.speaker")
	_check(absf(speaker.volume_knob.value - 30) < 0.5, "the speaker's volume is on a knob: %s" % speaker.volume_knob.value)
	calls.clear()
	speaker.volume_knob.emit_interval = 0
	speaker.volume_knob.turn(deg_to_rad(54)) # a fifth of the sweep
	_check(calls.size() == 1 && calls[0][1] == "volume" && is_equal_approx(calls[0][2].get("volume_level", 0), 0.5),
		"turning it sets the volume: %s" % [calls])
	speaker.queue_free()
func _check_fan():
	var fan = await _spawn("fan.geared")
	var knob = fan.speed_knob
	_check(knob.get_parent() == fan && knob.max == 3 && knob.value == 2, "a fan with three speeds clicks through them: %s of %s" % [knob.value, knob.max])
	_check(knob.stops.size() == 4 && knob.stops[0] == "Off", "its stops read Off, 1, 2, 3: %s" % [knob.stops])
	calls.clear()
	knob.emit_interval = 0
	knob.turn(-knob.SWEEP / 3.0 * 2.0)
	_check(calls.size() == 1 && calls[0][1] == "off", "turning to Off switches it off: %s" % [calls])
	fan.queue_free()

	var smooth = await _spawn("fan.smooth")
	_check(smooth.speed_knob.max == 100 && smooth.speed_knob.acceleration > 0, "a stepless fan turns 0-100 %, faster with a quick twist")
	smooth.queue_free()

func _check_select():
	var mode = await _spawn("select.mode")
	var knob = mode.knob
	_check(knob.get_parent() == mode && knob.value == 1, "three options sit around a knob, on the current one: %s" % knob.value)
	_check(Array(knob.stops) == ["low", "medium", "high"], "in Home Assistant's order: %s" % [knob.stops])
	calls.clear()
	knob.emit_interval = 0
	knob.turn(knob.SWEEP / 2.0)
	_check(calls.size() == 1 && calls[0][1] == "high", "turning one click selects the next option: %s" % [calls])
	mode.queue_free()

	var long = await _spawn("select.long")
	_check(long.knob.get_parent() != long && long.dropdown.visible, "seven options get a dropdown instead")
	long.queue_free()
func _check_timer():
	var egg = await _spawn("timer.egg")
	var knob = egg.knob
	_check(knob.value == 5 && !knob.read_only, "an idle timer's knob shows its minutes: %s" % knob.value)
	knob.emit_interval = 0
	knob.turn(knob.SWEEP / 120.0 * 5.0)
	_check(knob.face_text == "10:00", "winding it shows the new time: %s" % knob.face_text)
	calls.clear()
	knob.on_pressed.emit(true)
	_check(calls.size() == 1 && calls[0][1] == "start" && calls[0][2].get("duration") == "0:10:00",
		"pressing the knob starts it for the wound time: %s" % [calls])
	for i in 10:
		await get_tree().process_frame
	_check(egg.running && knob.read_only && knob.value == 10, "while it runs the knob shows the minutes left: %s" % knob.value)
	calls.clear()
	knob.on_pressed.emit(true)
	_check(calls.size() == 1 && calls[0][1] == "pause", "pressing it again pauses: %s" % [calls])
	egg.stop_button.on_button_up.emit()
	for i in 10:
		await get_tree().process_frame
	_check(egg.timer_state == "idle" && knob.value == 5, "cancelled, it winds back to the configured time: %s" % knob.value)
	calls.clear()
	egg.play_button.on_button_up.emit()
	_check(calls.size() == 1 && calls[0][2].is_empty(), "unchanged, play starts it as configured: %s" % [calls])
	egg.queue_free()
func _check_cover():
	var blind = await _spawn("cover.blind")
	var handle = blind.handle
	_check(handle.get_parent() == blind && handle.value == 60, "a cover with positions has a blind to pull: %s" % handle.value)

	# From afar: point at the window, hold and move the ray down
	var ray = RayCast3D.new()
	add_child(ray)
	ray.global_position = handle.to_global(Vector3(0, handle.bar_y(60), 1))
	ray.look_at(handle.to_global(Vector3(0, handle.bar_y(60), 0)))
	var event = EventPointer.new()
	event.ray = ray
	event.initiator = Initiator.new()
	event.initiator.type = Initiator.Type.HAND_RIGHT
	calls.clear()
	handle._on_press_down(event)
	ray.look_at(handle.to_global(Vector3(0, handle.bar_y(20), 0)))
	handle._process(0.016)
	_check(absf(handle.value - 20) <= 1 && calls.is_empty(), "the bar follows the ray, nothing is sent yet: %s" % handle.value)
	handle._on_press_up(event)
	_check(calls.size() == 1 && calls[0][1] == "position" && absi(calls[0][2].get("position", -1) - 20) <= 1,
		"letting go moves the cover there: %s" % [calls])
	await get_tree().process_frame
	_check(absf(handle.value - 20) <= 1 && handle.actual > 20, "the bar waits at the target while the blind catches up: %s / %s" % [handle.value, handle.actual])
	await get_tree().create_timer(2.5).timeout
	_check(blind.state == "open" && absf(handle.actual - 20) <= 1, "and the blind arrives: %s %s" % [blind.state, handle.actual])

	# Within reach: a finger on the bar slides it up
	calls.clear()
	var finger = Finger.new()
	finger.type = Finger.Type.INDEX_RIGHT
	finger.area = Area3D.new()
	add_child(finger.area)
	finger.area.global_position = handle.to_global(Vector3(0, handle.bar_y(20) + 0.01, 0.015))
	var touch = EventTouch.new()
	touch.fingers.assign([finger])
	handle._on_touch_enter(touch)
	finger.area.global_position += handle.global_transform.basis.y * (handle.bar_y(70) - handle.bar_y(20))
	handle._on_touch_move(touch)
	handle._on_touch_leave(touch)
	_check(calls.size() == 1 && absi(calls[0][2].get("position", -1) - 70) <= 1, "a finger slides the bar up: %s" % [calls])

	calls.clear()
	finger.area.global_position = handle.to_global(Vector3(0, handle.bar_y(70) - 0.05, 0.015))
	handle._on_touch_enter(touch)
	handle._on_touch_leave(touch)
	_check(calls.is_empty(), "a finger far from the bar doesn't take hold of it")
	blind.queue_free()

	var garage = await _spawn("cover.garage")
	_check(garage.handle.get_parent() != garage, "a cover that only opens and closes keeps the buttons alone")
	garage.queue_free()
func _check_lock():
	var door = await _spawn("lock.door")
	var knob = door.knob
	_check(knob.value == 1 && knob.sweep_degrees == 90, "a locked door's thumb-turn lies across: %s" % knob.value)
	calls.clear()
	knob.emit_interval = 0
	knob._start_turn()
	knob._turn_by_hand(-deg_to_rad(30), 0.5) # a third of the way back
	knob.on_released.emit(knob.value)
	_check(calls.is_empty() && knob.value == 1, "turned only a little, it springs back and stays locked: %s" % [calls])

	# All the way back, but let go at once: it springs back
	var hand = Node3D.new()
	add_child(hand)
	knob._ray = hand # held from afar
	knob._start_turn()
	knob._turn_by_hand(-deg_to_rad(90), 0.5)
	await get_tree().create_timer(0.3).timeout
	_check(calls.is_empty() && door.state_label.text == "Hold to unlock…", "held upright, it asks to keep holding: %s" % door.state_label.text)
	knob._ray = null
	knob.on_released.emit(knob.value)
	await get_tree().process_frame
	_check(calls.is_empty() && knob.value == 1 && door.state_label.text == "Locked", "let go too soon, it springs back locked: %s %s %s" % [calls, knob.value, door.state_label.text])

	# Held upright long enough, it unlocks
	knob._ray = hand
	knob._start_turn()
	knob._turn_by_hand(-deg_to_rad(90), 0.5)
	await get_tree().create_timer(1.2).timeout
	_check(calls.size() == 1 && calls[0][1] == "unlock", "held upright for a second, it unlocks: %s" % [calls])
	knob._ray = null
	knob.on_released.emit(knob.value)
	_check(calls.size() == 1, "letting go after doesn't send again")
	await get_tree().create_timer(1.3).timeout
	_check(door.state == "unlocked" && knob.value == 0 && !knob.disabled, "unlocked, the bar stands upright: %s" % knob.value)

	calls.clear()
	knob.on_pressed.emit(false)
	_check(calls.is_empty(), "poking it up close doesn't lock it")
	knob.on_pressed.emit(true)
	_check(calls.size() == 1 && calls[0][1] == "lock", "a click from afar locks it: %s" % [calls])
	await get_tree().create_timer(1.3).timeout
	calls.clear()
	knob.on_pressed.emit(true)
	door.quick_action()
	_check(calls.is_empty() && door.state_label.text == "Unlock up close", "but never unlocks it: %s" % door.state_label.text)
	door.queue_free()
func _check_button():
	var movie = await _spawn("input_button.bell")
	_check(movie.name_label.text == "Ring doorbell" && movie._cap_icon.text == "radio_button_checked", "a button shows its icon and name")
	var finger = Finger.new()
	finger.type = Finger.Type.INDEX_RIGHT
	finger.area = Area3D.new()
	add_child(finger.area)
	var touch = EventTouch.new()
	touch.target = movie.get_node("TouchArea")
	touch.fingers.assign([finger])
	var front = movie.PLATE_SIZE.z + movie.CAP_HEIGHT
	var at = func(depth): finger.area.global_position = movie.to_global(Vector3(0, movie.CAP_Y, front - depth * movie.TRAVEL))

	calls.clear()
	at.call(-0.5)
	movie._on_touch_enter(touch)
	at.call(0.4)
	movie._on_touch_move(touch)
	_check(calls.is_empty() && movie._cap.position.z < front - movie.CAP_HEIGHT / 2, "pushed in a little, the cap gives but nothing fires")
	at.call(0.9)
	movie._on_touch_move(touch)
	_check(calls.size() == 1 && calls[0][1] == "pressed", "pushed most of the way in, it fires: %s" % [calls])
	at.call(1.0)
	movie._on_touch_move(touch)
	at.call(0.7)
	movie._on_touch_move(touch)
	_check(calls.size() == 1, "held in, it fires only once")
	at.call(0.1)
	movie._on_touch_move(touch)
	at.call(0.9)
	movie._on_touch_move(touch)
	_check(calls.size() == 2, "out and in again fires again")
	movie._on_touch_leave(touch)
	calls.clear()
	movie._on_click(null)
	_check(calls.size() == 1 && calls[0][1] == "pressed", "a click from afar fires it too")
	movie.queue_free()
func _check_alarm():
	var shed = await _spawn("alarm_control_panel.shed")
	_check(shed.keypad.visible && !shed.code_field.visible, "a number code gets a keypad, not a text field")
	var keys = {}
	for key in shed.keypad.get_children():
		keys[key.label] = key
	for digit in ["1", "2", "9", "backspace", "3", "4"]:
		keys[digit].on_button_down.emit()
	_check(shed.code_label.text == "● ● ● ●", "typing shows a dot per digit, never the digits: %s" % shed.code_label.text)
	calls.clear()
	keys["check"].on_button_down.emit()
	_check(calls.size() == 1 && calls[0][1] == "disarm" && calls[0][2].get("code") == "1234", "Enter disarms with the typed code: %s" % [calls])
	_check(shed._code == "", "and forgets it")
	keys["7"].on_button_down.emit()
	keys["backspace"].on_button_down.emit()
	_check(shed._code == "", "backspace takes the digit back")
	shed.queue_free()
func _check_routines():
	var scene = await _spawn("scene.movie")
	_check(scene.detail_label.text == "2 lights · player · blind", "a scene says what it sets: %s" % scene.detail_label.text)
	calls.clear()
	scene.action_key.on_button_up.emit()
	_check(calls.size() == 1 && calls[0][1] == "pressed", "Activate activates it: %s" % [calls])
	scene.queue_free()

	var night = await _spawn("script.night")
	_check(night.action_key.label == "Run" && night.detail_label.text == "never run", "an idle script can be run")
	calls.clear()
	night.action_key.on_button_up.emit()
	for i in 5:
		await get_tree().process_frame
	_check(calls.size() == 1 && calls[0][1] == "pressed" && night.action_key.label == "Stop", "running, its key stops it: %s" % [calls])
	calls.clear()
	night.action_key.on_button_up.emit()
	_check(calls.size() == 1 && calls[0][1] == "off", "Stop stops it: %s" % [calls])
	night.queue_free()
func _check_counter():
	var cups = await _spawn("counter.cups")
	var shown = "".join(cups._digits.map(func(digit): return digit.text))
	_check(shown == "07", "a counter is an odometer, a tile per digit: %s" % shown)
	calls.clear()
	cups.up_key.on_button_up.emit()
	for i in 5:
		await get_tree().process_frame
	shown = "".join(cups._digits.map(func(digit): return digit.text))
	_check(calls.size() == 1 && calls[0][1] == "increment" && shown == "08", "+ counts up: %s %s" % [calls, shown])
	cups.queue_free()

func _check_readings():
	mock.entities["binary_sensor.door"].last_changed = Time.get_unix_time_from_system() - 720
	var door = await _spawn("binary_sensor.door")
	_check(door.meaning_label.text == "Open" and door.since_label.text == "for 12 min",
		"a door says Open for 12 min: %s %s" % [door.meaning_label.text, door.since_label.text])
	_check(door.history.size() > 2, "with when it was open over the last 12 hours (%d changes)" % door.history.size())
	mock.update_entity("binary_sensor.door", "off")
	_check(door.meaning_label.text == "Closed" and door.since_label.text == "for 0 s", "closing it starts the time again: %s" % door.since_label.text)

	var room = await _spawn("sensor.room")
	await get_tree().process_frame
	_check(room.value_label.text == "21.4" and room.unit_label.text == "°C", "a sensor shows its reading with the unit apart")
	_check(room.points.size() > 10 and room.chart.visible, "and the last 12 hours as a chart (%d readings)" % room.points.size())
	_check(room.min_label.text.begins_with("min ") and room.max_label.text.begins_with("max "), "with their low and high")

	var weather = await _spawn("weather.home")
	await get_tree().process_frame
	_check(weather.temp_label.text == "18°" and weather.condition_label.text == "Sunny · feels 17°",
		"the weather shows now: %s %s" % [weather.temp_label.text, weather.condition_label.text])
	_check(weather.hour_cells.all(func(cell): return cell.hour.visible), "the next six hours")
	_check(weather.day_rows.all(func(row): return row.day.visible), "and three days")
	_check(weather.outlook_label.text.begins_with("H "), "and today''s high and low: %s" % weather.outlook_label.text)

	var air = await _spawn("air_quality.out")
	_check(air.value_label.text == "AQI 57" and air.band_label.text == "Moderate", "air quality works its index out from PM2.5: %s %s" % [air.value_label.text, air.band_label.text])

	for node in [door, room, weather, air]:
		node.queue_free()

func _check_camera_and_person():
	var cam = await _spawn("camera.door")
	for i in 5:
		await get_tree().process_frame
	_check(cam.feed.picture.visible, "the camera shows its picture")
	cam.live_key.on_button_up.emit()
	await get_tree().process_frame
	_check(cam.cam_active.value and cam.feed.live and cam.feed.dot.visible, "Live streams it with a red dot: %s %s %s" % [cam.cam_active.value, cam.feed.live, cam.feed.dot.visible])
	calls.clear()
	cam.snapshot_key.on_button_up.emit()
	_check(calls.size() == 1 and calls[0][1] == "snapshot" and str(calls[0][2].get("filename", "")).begins_with("/config/www/snapshots/door_"),
		"Snapshot saves the picture to www/snapshots: %s" % [calls])
	_check(cam.state_label.text.begins_with("Saved "), "and says so")
	var small = cam.panel.size.x
	cam.size_key.on_button_up.emit()
	await get_tree().process_frame
	_check(cam.panel.size.x > small * 1.5 and cam.size_key.label == "Smaller", "Bigger makes the picture bigger")

	mock.entities["person.ann"].last_changed = Time.get_unix_time_from_system() - 600
	var ann = await _spawn("person.ann")
	for i in 5:
		await get_tree().process_frame
	var texts = ann.rows.filter(func(row): return row[1].visible).map(func(row): return row[1].text)
	_check(texts.size() == 3 and texts[0] == "Kitchen · via Bermuda" and texts[1].begins_with("Home since ") and texts[2] == "Phone 64 %",
		"a person shows the room, since when and the phone: %s" % [texts])
	_check(ann.zone_chip.fill.is_equal_approx(Color(ann.HOME_COLOR, 0.18)), "and a green Home chip")
	for node in [cam, ann]:
		node.queue_free()

func _check_lists_and_updates():
	var list = await _spawn("todo.groceries")
	await get_tree().process_frame
	_check(list.left_label.text == "2 left" and list.rows[0][1].text == "Milk", "a list shows what's left: %s, %s" % [list.left_label.text, list.rows[0][1].text])
	calls.clear()
	list.rows[0][0].on_button_up.emit()
	_check(calls.size() == 1 and calls[0][1] == "update" and calls[0][2] == {"item": "a", "status": "completed"}, "touching a box ticks the item off: %s" % [calls])
	for i in 3:
		await get_tree().process_frame
	_check(list.left_label.text == "1 left", "and one is left: %s" % list.left_label.text)
	list.field.text = "Bread"
	calls.clear()
	list.add_key.on_button_up.emit()
	_check(calls.size() == 1 and calls[0][1] == "add" and calls[0][2] == {"item": "Bread"} and list.field.text == "", "Add puts the typed item on the list")

	var box = await _spawn("update.box")
	calls.clear()
	box.install_key.on_button_up.emit()
	_check(calls.size() == 1 and calls[0][1] == "install", "Install installs")
	mock.update_entity("update.box", "on", {"in_progress": true, "update_percentage": 30})
	_check(box.progress_track.visible and not box.install_key.visible and box.progress_label.text == "Installing… 30 %",
		"while installing the key becomes the progress: %s" % box.progress_label.text)

	var bell = await _spawn("event.bell")
	_check(bell.last_label.text == "Nothing yet", "an event that never fired says so")
	mock.update_entity("event.bell", Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system())) + "+00:00", {"event_type": "ring"})
	_check(bell.last_label.text == "Rang" and bell.ago_label.text == "just now", "a ring shows: %s %s" % [bell.last_label.text, bell.ago_label.text])

	for node in [list, box, bell]:
		node.queue_free()

## Flicks a drum with a finger: begins at [param from], moves to [param to] (drum-local y).
func _flick(drum, from: float, to: float):
	var finger = Finger.new()
	finger.type = Finger.Type.INDEX_RIGHT
	finger.area = Area3D.new()
	add_child(finger.area)
	finger.area.global_position = drum.to_global(Vector3(0, from, 0))
	var event = EventTouch.new()
	event.fingers.assign([finger])
	drum._on_touch_enter(event)
	finger.area.global_position = drum.to_global(Vector3(0, to, 0))
	drum._on_touch_move(event)
	drum._on_touch_leave(event)
	finger.area.queue_free()

func _check_drums():
	var trip = await _spawn("date.trip")
	var day = trip.drums["day"]
	_check(day.current_label.text == "14" and day.previous_label.text == "13" and day.next_label.text == "15",
		"date drum shows 13 / 14 / 15 (got %s / %s / %s)" % [day.previous_label.text, day.current_label.text, day.next_label.text])
	_flick(day, day.row, day.row)
	_check(day.current_label.text == "13", "tapping the faded day above steps to 13 (got %s)" % day.current_label.text)
	_flick(day, 0, -day.row * 2.2)
	_check(day.current_label.text == "15", "flicking the day up two rows rolls to 15 (got %s)" % day.current_label.text)
	_flick(trip.drums["month"], 0, day.row * 1.2)
	_check(trip.drums["month"].current_label.text == "Nov", "flicking the month down a row rolls back to Nov (got %s)" % trip.drums["month"].current_label.text)
	calls.clear()
	await get_tree().create_timer(1.0).timeout
	var sent = calls.filter(func(call): return call[0] == "date.trip")
	_check(not sent.is_empty() and str(sent[-1]).contains("2026-11-15"), "the date is sent once the drums rest (got %s)" % str(sent))
	trip.queue_free()

	# A widget's field opens the keyboard right below it, leaning back, its top at the field
	var field = Transform3D(Basis(), Vector3(0, 1.4, -1))
	var placed = Keyboard.below(field, 0.03)
	var top = placed * Vector3(0, Keyboard.LAYOUT.size() * Keyboard.UNIT / 2, 0)
	_check(placed.origin.y < 1.4 - 0.05 and absf(top.y - (1.4 - 0.027)) < 0.002 and absf(top.z - (-0.99)) < 0.002 and placed.basis.y.z < 0,
		"the keyboard opens below the field, its top edge just under it (top at %s)" % top)
