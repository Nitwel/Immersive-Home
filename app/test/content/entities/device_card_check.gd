extends Node3D
## Checks the device card: which stage it shows at which distance, that only pointing
## at it brings up the shortcuts, that it faces the user from afar, what it shows of each entity and that its
## options round-trip. Run headless:
##   godot --headless res://test/content/entities/device_card_check.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const DeviceCardScene = preload ("res://content/entities/device_card/device_card.tscn")
const CardEntities = preload ("res://content/entities/device_card/card_entities.gd")
const UI = preload ("res://content/entities/entity_ui.gd")

var _failures := 0

func _check(ok: bool, text: String):
	print("%s  %s" % ["PASS" if ok else "FAIL", text])
	if !ok:
		_failures += 1

const CHILDREN = [
	{"id": "switch.plug"},
	{"id": "sensor.plug_power"},
	{"id": "switch.plug_child_lock", "category": "config"},
	{"id": "sensor.plug_voltage", "category": "diagnostic"},
]

func _ready():
	_check_entities()
	await _check_stages()
	_check_options()
	_check_orb_looks()
	_check_wrist_roll()
	_check_readings()

	print("%d failures" % _failures)
	get_tree().quit(_failures)

func _check_entities():
	var on = {"state": "on", "attributes": {}}
	_check(CardEntities.shortcut("light.lamp", on) == ["off", {}], "a light that is on is turned off")
	_check(CardEntities.shortcut("cover.blinds", {"state": "closed", "attributes": {}}) == ["open", {}], "closed blinds open")
	_check(CardEntities.shortcut("lock.front_door", {"state": "locked", "attributes": {}}).is_empty(), "no shortcut that unlocks a door")
	_check(CardEntities.shortcut("switch.plug", {"state": "unavailable", "attributes": {}}).is_empty(), "nothing to press while unavailable")

	var power = {"state": "1240.0", "attributes": {"unit_of_measurement": "W", "device_class": "power"}}
	_check(CardEntities.value_text("sensor.plug_power", power) == "1240 W", "power reads %s" % CardEntities.value_text("sensor.plug_power", power))
	var energy = {"state": "0.8412", "attributes": {"unit_of_measurement": "kWh"}}
	_check(CardEntities.value_text("sensor.energy", energy) == "0.84 kWh", "energy reads %s" % CardEntities.value_text("sensor.energy", energy))
	var window = {"state": "on", "attributes": {"device_class": "window"}}
	_check(CardEntities.value_text("binary_sensor.window", window) == "Open", "an open window reads Open")
	_check(CardEntities.value_text("button.restart", {"state": "unknown", "attributes": {}}) == "", "a button has no value")

	var light = {"state": "on", "attributes": {"brightness": 128, "supported_color_modes": ["brightness"]}}
	_check(CardEntities.slider("light.lamp", light).value == 50.0, "a dimmable light gets a brightness slider")
	_check(CardEntities.slider("light.plain", {"state": "on", "attributes": {"supported_color_modes": ["onoff"]}}).is_empty(), "an on/off light gets none")
	_check(CardEntities.slider_call("light.lamp", 0.0) == ["off", {}], "sliding a light to 0 turns it off")

	var parts = CardEntities.split(CHILDREN)
	_check(parts.main.id == "switch.plug" && parts.primary.size() == 1 && parts.config.size() == 1 && parts.diagnostic.size() == 1,
		"children split into main, primary, config and diagnostic")
	var states = {"switch.plug": on, "sensor.plug_power": power}
	_check(CardEntities.key_value(parts, states) == "1240 W", "the orb shows the device's reading")

func _check_stages():
	var camera = Camera3D.new()
	add_child(camera)
	camera.current = true

	var card = DeviceCardScene.instantiate()
	card.entity_id = "device_card.plug"
	add_child(card)
	card.set_options({"title": "Plug", "children": CHILDREN})

	for distance in [[5.0, card.Stage.ORB], [2.0, card.Stage.ORB], [0.6, card.Stage.TOUCH]]:
		card.position = Vector3(0, 0, -distance[0])
		await get_tree().process_frame
		_check(card.stage == distance[1], "at %.1f m the card shows stage %d (got %d)" % [distance[0], distance[1], card.stage])

	card.position = Vector3(0, 0, -(card.TOUCH_DISTANCE + card.HYSTERESIS / 2))
	await get_tree().process_frame
	_check(card.stage == card.Stage.TOUCH, "just past arm's reach the panel stays (hysteresis)")

	# A ray from the head straight at the card
	card.position = Vector3(0, 0, -5)
	var ray = RayCast3D.new()
	ray.target_position = Vector3(0, 0, -10)
	add_child(ray)
	var enter = EventPointer.new()
	enter.ray = ray
	for i in 3:
		await get_tree().physics_frame
	_check(ray.get_collider() == card || card.is_ancestor_of(ray.get_collider()), "the test ray hits the card")
	card._on_ray_enter(enter)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(card.stage == card.Stage.SHORTCUTS, "pointing at it from far shows the shortcuts")
	for i in 30:
		await get_tree().process_frame
	_check(card.stage == card.Stage.SHORTCUTS, "they stay open while the ray is on them")

	# The ray enters again without having left, as after a press, then points away:
	# no leave event ever comes
	card._on_ray_enter(enter)
	ray.rotation_degrees = Vector3(0, 60, 0)
	for i in 3:
		await get_tree().physics_frame
	_check(card.stage == card.Stage.SHORTCUTS, "they stay a moment after the ray left")
	card._pointed_at = -INF
	await get_tree().process_frame
	await get_tree().process_frame
	_check(card.stage == card.Stage.ORB, "then it is an orb again, though no leave event came")
	ray.queue_free()

	# Seen from the side, the orb turns to the user's head; its collision turns along
	card.position = Vector3(-3, 0, -3)
	await get_tree().create_timer(1.0).timeout
	var orb_view = card._views[card.Stage.ORB]
	var front = orb_view.global_transform.basis.z.normalized()
	var to_head = (camera.global_position - orb_view.global_position).normalized()
	_check(front.dot(to_head) > 0.99, "the orb faces the user from the side (%.3f)" % front.dot(to_head))
	var collision_front = card._collision.global_transform.basis.z.normalized()
	_check(collision_front.dot(to_head) > 0.99, "and so does what the ray hits (%.3f)" % collision_front.dot(to_head))
	card.position = Vector3(0, 0, -5)

	# Scaling the card must not change how far away it counts
	for card_scale in [0.5, 3.0]:
		card.scale = Vector3.ONE * card_scale
		for distance in [[5.0, card.Stage.ORB], [2.0, card.Stage.ORB], [0.6, card.Stage.TOUCH]]:
			card.position = Vector3(0, 0, -distance[0])
			await get_tree().process_frame
			_check(card.stage == distance[1], "scaled %.1fx, at %.1f m the card shows stage %d (got %d)" % [card_scale, distance[0], distance[1], card.stage])

	# Holding the orb from afar brings the card once in front of the user. It doesn't
	# follow the head afterwards and goes back to its place when closed.
	card.scale = Vector3.ONE
	card.position = Vector3(0, 0, -4)
	await get_tree().process_frame
	card.summon()
	await get_tree().create_timer(card.MOVE_TIME + 0.2).timeout
	_check(card.global_position.distance_to(Vector3(0, 0, -card.BRING_DISTANCE)) < 0.01, "summoned, it comes in front of the user: %s" % card.global_position)
	_check(card.stage == card.Stage.TOUCH, "and shows the touch panel")
	_check(card.get_place().origin.is_equal_approx(Vector3(0, 0, -4)), "while it is close, its place stays where it was")
	camera.position = Vector3(0.6, 0.2, 0)
	await get_tree().create_timer(1.0).timeout
	_check(card.global_position.distance_to(Vector3(0, 0, -card.BRING_DISTANCE)) < 0.01, "it doesn't follow the head: %s" % card.global_position)
	card.dismiss()
	_check(card.get_place().origin.is_equal_approx(Vector3(0, 0, -4)), "on its way back it saves its place")
	await get_tree().create_timer(card.MOVE_TIME + 0.2).timeout
	_check(card.global_position.is_equal_approx(Vector3(0, 0, -4)), "dismissed, it goes back: %s" % card.global_position)

	# Within reach it stays where it is, also for its settings
	camera.position = Vector3.ZERO
	card.position = Vector3(0.2, 0, -0.6)
	await get_tree().process_frame
	card.summon()
	card.dismiss()
	card.show_settings.value = true
	await get_tree().create_timer(1.0).timeout
	_check(card.global_position.is_equal_approx(Vector3(0.2, 0, -0.6)), "within reach it isn't moved: %s" % card.global_position)
	_check(!card.camera_follower.enabled, "its settings don't follow the head")
	card.show_settings.value = false

	camera.queue_free()
	card.queue_free()

func _check_options():
	var card = DeviceCardScene.instantiate()
	card.entity_id = "device_card.plug"
	add_child(card)
	card.set_options({"title": "Plug", "children": CHILDREN, "preview_stage": 2, "columns": 3})
	var options = card.get_options()
	_check(options.children == CHILDREN, "children and their categories are kept")
	_check(!options.has("preview_stage") && !options.has("columns"), "previews and the old grid columns aren't saved")
	_check(card.forced_stage == 2, "a preview pins the stage")
	card.queue_free()

func _check_orb_looks():
	var Look = CardEntities.Look
	var look = func(id, state, attributes = {}): return CardEntities.orb_look(id, {"state": state, "attributes": attributes})
	var red = look.call("light.lamp", "on", {"rgb_color": [255, 0, 0]})
	_check(red.look == Look.ON && red.color.r > 0.8 && red.color.g < 0.2, "a lit light glows in its own colour")
	_check(look.call("switch.plug", "off").look == Look.OFF, "off is a hollow ring")
	_check(look.call("switch.plug", "unavailable").look == Look.UNAVAILABLE, "unavailable is a dashed outline")
	_check(look.call("scene.movie", "unknown").look == Look.OFF, "a scene that never ran isn't unavailable")
	_check(look.call("lock.door", "locked").look == Look.ON && look.call("lock.door", "unlocked").look == Look.ALERT,
		"a lock is lit while locked and pulses red while unlocked")
	_check(look.call("vacuum.robot", "error").look == Look.ALERT, "a vacuum in error pulses red")
	_check(look.call("binary_sensor.leak", "on", {"device_class": "moisture"}).look == Look.ALERT, "a leak pulses red")
	_check(look.call("climate.room", "heat", {"hvac_action": "heating"}).color == CardEntities.HEAT_COLOR, "heating glows orange")
	var fast = look.call("fan.ceiling", "on", {"percentage": 100})
	var slow = look.call("fan.ceiling", "on", {"percentage": 33})
	_check(fast.spin > slow.spin && slow.spin > 0, "a fan turns, faster with each speed")
	var song = look.call("media_player.tv", "playing", {"media_position": 60, "media_duration": 240})
	_check(is_equal_approx(song.progress, 0.25), "a playing track fills its ring: %s" % song.progress)
	var finishes = Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system()) + 150) + "+00:00"
	var timer = {"state": "active", "attributes": {"duration": "0:10:00", "finishes_at": finishes}}
	_check(absf(CardEntities.orb_look("timer.egg", timer).progress - 0.25) < 0.01, "a timer's ring runs down with the time left")
	_check(CardEntities.timer_text(timer) in ["02:30", "02:29"], "and the time left floats under it: %s" % CardEntities.timer_text(timer))

func _check_wrist_roll():
	var climate = {"state": "heat", "attributes": {"temperature": 21.5, "min_temp": 7, "max_temp": 30, "target_temp_step": 0.5}}
	var setpoint = CardEntities.slider("climate.room", climate)
	_check(setpoint.value == 21.5 && setpoint.step == 0.5, "a thermostat's setpoint can be rolled from afar, 0.5° a click")
	_check(CardEntities.slider_call("climate.room", 22.0) == ["temperature", {"temperature": 22.0}], "rolling it sets the temperature")
	var range = {"state": "heat_cool", "attributes": {"target_temp_low": 20, "target_temp_high": 24}}
	_check(CardEntities.slider("climate.range", range).is_empty(), "a setpoint range waits for the touch view")
	var fan = {"state": "on", "attributes": {"percentage": 66, "percentage_step": 33.333333, "supported_features": 1}}
	_check(is_equal_approx(CardEntities.slider("fan.ceiling", fan).step, 33.333333), "a fan clicks from speed to speed")

func _check_readings():
	_check(CardEntities.binary_meaning("door", true) == "Open", "a door reads Open")
	_check(CardEntities.binary_meaning("moisture", true) == "Wet", "a leak sensor reads Wet, not On")
	_check(CardEntities.binary_meaning("motion", false) == "Clear", "no motion reads Clear")
	_check(CardEntities.binary_meaning(null, true) == "On", "without a device class it is On")
	var weather = {"state": "rainy", "attributes": {"temperature": 12.0}}
	_check(CardEntities.value_text("weather.home", weather) == "12°", "the weather reads its temperature from afar: %s" % CardEntities.value_text("weather.home", weather))
	_check(CardEntities.icon("weather.home", weather) == "rainy", "and its icon is the weather")
	_check(CardEntities.aqi_from_pm25(12.4) == 57, "PM2.5 12.4 is AQI 57: %d" % CardEntities.aqi_from_pm25(12.4))
	var air = {"state": "12.4", "attributes": {"air_quality_index": 42}}
	_check(CardEntities.value_text("air_quality.out", air) == "AQI 42", "air quality reads its index")
	var look = CardEntities.orb_look("air_quality.out", air)
	_check(look.look == CardEntities.Look.ON and look.color == CardEntities.AQI_BANDS[0][2], "good air lights the leaf green")
	_check(UI.format_duration(720) == "12 min" and UI.format_duration(3 * 3600 + 300) == "3 h 5 min", "durations read like 12 min, 3 h 5 min")
	var home = CardEntities.orb_look("person.ann", {"state": "home", "attributes": {}})
	var work = CardEntities.orb_look("person.ann", {"state": "Work", "attributes": {}})
	var away = CardEntities.orb_look("person.ann", {"state": "not_home", "attributes": {}})
	_check(home.color == CardEntities.SAFE_COLOR and work.color == CardEntities.COOL_COLOR and away.look == CardEntities.Look.OFF,
		"a person is ringed green at home, blue at a zone, plain away")
	var dentist = {"state": "on", "attributes": {"message": "Dentist", "start_time": "2026-12-04 14:00:00", "end_time": "2026-12-04 15:30:00"}}
	_check(CardEntities.value_text("calendar.family", dentist) == "Dentist · now", "a calendar says what's on now")
	_check(CardEntities.value_text("todo.shopping", {"state": "3", "attributes": {}}) == "3 left", "a list says how much is left")
	var fired = Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system()) - 30) + "+00:00"
	_check(CardEntities.value_text("event.bell", {"state": fired, "attributes": {"event_type": "ring"}}) == "just now", "an event says when it fired")
	_check(CardEntities.event_name("double_press") == "Double press" and CardEntities.event_name("ring") == "Rang", "events read as what happened")
	var update = {"state": "on", "attributes": {"in_progress": false}}
	_check(CardEntities.shortcut("update.box", update) == ["install", {}], "an update's bubble installs it")
	_check(CardEntities.shortcut("update.box", {"state": "on", "attributes": {"in_progress": true}}).is_empty(), "but not while it installs")
