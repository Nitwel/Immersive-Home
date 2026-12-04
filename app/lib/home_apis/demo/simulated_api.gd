extends Node
## In-memory stand-in for the Home Assistant adapter (lib/home_apis/hass_ws/hass.gd).
##
## Implements the same interface HomeApi forwards to, so entities can run without a
## server. set_state() simulates what the matching Home Assistant service would do and
## notifies watchers, so toggling a light really turns it on. Used by the entity
## gallery (test/content/entities) and, extended, by the demo mode (./demo.gd).

# Part of the adapter interface HomeApi connects to; the mock is always connected.
@warning_ignore("unused_signal")
signal on_connect()
@warning_ignore("unused_signal")
signal on_disconnect()

var entities: Dictionary = {}
var entity_callbacks := CallbackMap.new()

## Devices in the shape of the Home Assistant adapter's get_devices() (see
## hass_ws/templates/devices.j2): [{id, name, area, manufacturer, model, entities: [{id, name}]}]
var devices: Array = []

## Every service call an entity made, newest last: {entity, state, attributes}.
var calls: Array = []
signal on_call(entity: String, state: Variant, attributes: Dictionary)

func _init(initial_states: Dictionary = {}):
	add_child(entity_callbacks)
	for id in initial_states:
		entities[id] = _normalize(initial_states[id])

func _normalize(state: Dictionary) -> Dictionary:
	# Like Home Assistant: when the state last changed (unix). Fixtures can set it; an hour
	# ago otherwise.
	var changed = state.get("last_changed", Time.get_unix_time_from_system() - 3600.0)
	return {"state": str(state.get("state", "unknown")), "attributes": state.get("attributes", {}).duplicate(true),
		"last_changed": changed}

# ---------------------------------------------------------------------------
# Adapter interface used by HomeApi
# ---------------------------------------------------------------------------

func has_connected():
	return true

func get_http_url() -> String:
	return ""

func get_devices():
	return devices.duplicate(true)

func get_device(_id: String):
	return null

func get_state(entity: String):
	return entities.get(entity)

func watch_state(entity: String, callback: Callable):
	entity_callbacks.add(entity, callback)
	return func():
		entity_callbacks.remove(entity, callback)

func unwatch_owner(target: Object):
	entity_callbacks.remove_owner(target)

func set_state(entity: String, state: Variant, attributes: Dictionary = {}):
	calls.append({"entity": entity, "state": state, "attributes": attributes})
	on_call.emit(entity, state, attributes)
	print("simulated_api: %s -> %s %s" % [entity, state, attributes])

	if not entities.has(entity):
		return null

	var current: Dictionary = entities[entity]
	var attrs: Dictionary = current.attributes

	match entity.split(".")[0]:
		"switch", "input_boolean", "automation":
			if state in ["on", "off"]:
				current.state = state
		"light":
			_simulate_light(current, state, attributes)
		"media_player":
			_simulate_media_player(current, state, attributes)
		"script":
			_simulate_script(entity, current, state)
		"counter":
			var counter_step = int(attrs.get("step", 1))
			match state:
				"increment": current.state = str(int(current.state) + counter_step)
				"decrement": current.state = str(int(current.state) - counter_step)
				"reset": current.state = str(attrs.get("initial", 0))
		"button", "input_button", "scene":
			current.state = Time.get_datetime_string_from_system(true) + "+00:00"
		"number", "input_number", "text", "input_text", "date", "time", "datetime":
			current.state = str(state)
		"select", "input_select":
			if str(state) in attrs.get("options", []):
				current.state = str(state)
		"timer":
			_simulate_timer(current, state, attributes)
		"climate":
			_simulate_climate(current, state, attributes)
		"lock":
			_simulate_lock(entity, current, state)
		"cover":
			_simulate_cover(entity, current, state, attributes)
		"fan":
			_simulate_fan(current, state, attributes)
		"vacuum":
			_simulate_vacuum(entity, current, state, attributes)
		"alarm_control_panel":
			_simulate_alarm(entity, current, state, attributes)
		"humidifier":
			_simulate_humidifier(current, state, attributes)
		"water_heater":
			_simulate_water_heater(current, state, attributes)
		"update":
			_simulate_update(entity, current, state)
		"todo":
			_simulate_todo(current, state, attributes)
		_:
			return null

	update_entity(entity, current.state, attrs)
	return current

func has_integration():
	return false

func update_room(_room: String):
	pass

func get_voice_assistant():
	return null

func get_entity_ids(domains: Array) -> Array:
	return entities.keys().filter(func(id): return domains.has(id.split(".")[0]))

## Made-up position history: every 10 minutes along a wandering route from the home
## zone to the current position (the same route every time for an entity).
func get_state_history(entity_ids: Array, start: String, _end = null) -> Dictionary:
	var from = Time.get_unix_time_from_datetime_string(start.trim_suffix("Z").trim_suffix(".000"))
	var now = Time.get_unix_time_from_system()
	var home = entities.get("zone.home", {}).get("attributes", {})
	var history = {}

	for id in entity_ids:
		var current = entities.get(id)
		if current == null:
			continue
		var attrs = current.attributes
		var entries = []
		if attrs.get("latitude") != null:
			var target = Vector2(attrs.latitude, attrs.longitude)
			var origin = Vector2(home.get("latitude", target.x), home.get("longitude", target.y))
			if origin.distance_to(target) < 0.001:
				origin = target + Vector2(0.006, -0.008) # stayed home: show a trip and back
			var rng = RandomNumberGenerator.new()
			rng.seed = hash(id)
			var steps = clampi(int((now - from) / 600.0), 2, 400)
			var wander = Vector2.ZERO
			for i in steps + 1:
				var t = float(i) / steps
				wander = wander * 0.8 + Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * 0.0008
				# Out and back when the trip ends where it started
				var along = t if origin.distance_to(target) > 0.001 else 1.0 - abs(2.0 * t - 1.0)
				var p = origin.lerp(target, along) + wander * sin(PI * t)
				var entry_attrs = attrs.duplicate()
				entry_attrs.latitude = p.x
				entry_attrs.longitude = p.y
				entries.append({"state": current.state, "attributes": entry_attrs, "time": from + t * (now - from)})
		elif id.begins_with("binary_sensor."):
			entries = _binary_history(id, current, from)
		elif attrs.has("_history"):
			# Earlier events of an event entity: [[event_type, seconds ago], ...]
			for past in attrs._history:
				var fired = now - float(past[1])
				if fired >= from:
					var past_attrs = attrs.duplicate()
					past_attrs.event_type = past[0]
					entries.append({"state": Time.get_datetime_string_from_unix_time(int(fired)) + "+00:00", "attributes": past_attrs, "time": fired})
			entries.sort_custom(func(a, b): return a.time < b.time)
			entries.append({"state": current.state, "attributes": attrs.duplicate(), "time": now})
		else:
			entries.append({"state": current.state, "attributes": attrs.duplicate(), "time": now})
		history[id] = entries
	return history
## Made-up on/off history of a binary sensor since [param from]: short spells of on
## (a door opened, motion) between longer ones of off, ending in its current state.
func _binary_history(id: String, current: Dictionary, from: float) -> Array:
	var rng = RandomNumberGenerator.new()
	rng.seed = hash(id)
	var motion = current.attributes.get("device_class") in ["motion", "occupancy", "presence"]
	var t: float = current.get("last_changed", Time.get_unix_time_from_system() - 3600.0)
	var state: String = current.state
	var entries = [{"state": state, "attributes": current.attributes.duplicate(), "time": t}]
	while t > from:
		state = "off" if state == "on" else "on"
		var minutes = rng.randf_range(2, 12) if state == "on" else rng.randf_range(15, 70 if motion else 160)
		t -= minutes * 60.0
		entries.push_front({"state": state, "attributes": current.attributes.duplicate(), "time": maxf(t, from)})
	return entries

## Made-up forecast around the current weather: the hours ahead turn to rain for a
## while, the days ahead vary. The same for an entity every time.
func get_forecast(entity_id: String, type: String) -> Array:
	var current = entities.get(entity_id)
	if current == null or not entity_id.begins_with("weather.") or current.state in ["unknown", "unavailable"]:
		return []
	var rng = RandomNumberGenerator.new()
	rng.seed = hash(entity_id)
	var base = float(current.attributes.get("temperature", 15.0))
	var now = Time.get_unix_time_from_system()
	var forecast = []
	if type == "hourly":
		var rain_from = rng.randi_range(2, 6)
		var hour = ceilf(now / 3600.0) * 3600.0
		for i in 24:
			var condition = current.state
			if i >= rain_from and i < rain_from + 3 and current.state not in ["snowy", "lightning-rainy"]:
				condition = "rainy"
			elif i >= rain_from + 3:
				condition = "cloudy"
			forecast.append({"datetime": Time.get_datetime_string_from_unix_time(int(hour + i * 3600)) + "+00:00",
				"condition": condition, "temperature": snappedf(base + 1.5 * sin(i / 4.0) - i * 0.25, 0.1),
				"precipitation_probability": 70 if condition == "rainy" else 5})
	else:
		var offset = int(Time.get_time_zone_from_system().bias) * 60
		var midnight = floorf((now + offset) / 86400.0) * 86400.0 - offset
		for i in 5:
			var high = snappedf(base + (rng.randf_range(-3, 3) if i > 0 else 1.0), 0.1)
			forecast.append({"datetime": Time.get_datetime_string_from_unix_time(int(midnight + i * 86400)) + "+00:00",
				"condition": current.state if i == 0 else ["sunny", "partlycloudy", "rainy", "cloudy"][rng.randi_range(0, 3)],
				"temperature": high, "templow": snappedf(high - rng.randf_range(5, 9), 0.1)})
	return forecast

## Adds an item or ticks it off (or on again), counting the open ones like Home Assistant.
func _simulate_todo(current: Dictionary, state, service_data: Dictionary):
	var items: Array = current.attributes.get("_items", [])
	match state:
		"add":
			items.append({"uid": str(Time.get_ticks_usec()), "summary": str(service_data.get("item", "")), "status": "needs_action"})
		"update":
			for item in items:
				if item.uid == str(service_data.get("item")) or item.summary == str(service_data.get("item")):
					item.status = str(service_data.get("status", item.status))
	current.attributes["_items"] = items
	current.state = str(items.filter(func(item): return item.status != "completed").size())

## A calendar's events are kept in its "_events" attribute: [{summary, start, end}].
## Without them, the one event Home Assistant puts in the attributes.
func get_calendar_events(entity_id: String, start: String, end: String) -> Array:
	var current = entities.get(entity_id)
	if current == null:
		return []
	var attrs = current.attributes
	var events = attrs.get("_events", [])
	if events.is_empty() and attrs.get("message") != null:
		events = [{"summary": attrs.message, "start": attrs.get("start_time"), "end": attrs.get("end_time"), "location": attrs.get("location", "")}]
	var from = _parse_iso(start)
	var to = _parse_iso(end)
	return events.filter(func(event): return _parse_iso(str(event.end)) > from and _parse_iso(str(event.start)) < to).duplicate(true)

static func _parse_iso(text: String) -> int:
	const UI = preload ("res://content/entities/entity_ui.gd")
	return UI.parse_timestamp(text)

## To-do items are kept in the entity's "_items" attribute.
func get_todo_items(entity_id: String):
	var state = entities.get(entity_id)
	if state == null:
		return []
	return state.attributes.get("_items", []).duplicate(true)

## Fake hourly statistics: a smooth curve around the entity's current value.
func get_history(entity_id, start, interval, _end = null):
	var state = entities.get(entity_id)
	if state == null:
		return null

	var base = float(state.state) if state.state.is_valid_float() else 20.0
	var from = Time.get_unix_time_from_datetime_string(str(start).trim_suffix(".000Z"))
	var now = Time.get_unix_time_from_system()
	var step = {"hour": 3600.0, "day": 86400.0}.get(interval, 300.0)

	var data = []
	var t = from
	while t < now:
		# Ends at the current value
		var mean = base + (sin(t / 3600.0 / 3.0) - sin(now / 3600.0 / 3.0)) * 2.0 + (sin(t / 3600.0 / 11.0) - sin(now / 3600.0 / 11.0)) * 1.0
		data.append({"start": t * 1000.0, "end": (t + step) * 1000.0, "mean": mean})
		t += step

	return {
		"unit": state.attributes.get("unit_of_measurement", ""),
		"has_mean": true,
		"unit_class": state.attributes.get("device_class"),
		"data": data,
	}

# ---------------------------------------------------------------------------
# Test helpers
# ---------------------------------------------------------------------------

## Replaces the state of [param entity] like a Home Assistant state_changed event would.
func update_entity(entity: String, state: Variant, attributes: Dictionary = {}, merge := true):
	var now = Time.get_unix_time_from_system()
	if not entities.has(entity) or not merge:
		var changed = now if not entities.has(entity) or entities[entity].state != str(state) else entities[entity].get("last_changed", now)
		entities[entity] = {"state": str(state), "attributes": attributes.duplicate(true), "last_changed": changed}
	else:
		if entities[entity].state != str(state) or not entities[entity].has("last_changed"):
			entities[entity].last_changed = now
		entities[entity].state = str(state)
		if attributes != entities[entity].attributes:
			entities[entity].attributes.merge(attributes.duplicate(true), true)
	entity_callbacks.call_key(entity, [entities[entity]])

# ---------------------------------------------------------------------------
# Service simulation
# ---------------------------------------------------------------------------

func _simulate_light(current: Dictionary, state, service_data: Dictionary):
	var attrs: Dictionary = current.attributes
	if state == "off":
		if not service_data.is_empty():
			# light.turn_off doesn't accept brightness/colour; Home Assistant rejects the call.
			push_warning("simulated_api: light.turn_off with %s would be rejected by Home Assistant" % service_data)
			return
		current.state = "off"
		# Home Assistant reports colour attributes as null while a light is off.
		for key in ["brightness", "rgb_color", "effect"]:
			if attrs.has(key):
				attrs[key] = null
		return

	if state == "on" or service_data.has("brightness"):
		current.state = "on"
		if attrs.has("brightness") or service_data.has("brightness"):
			attrs["brightness"] = service_data.get("brightness", attrs.get("brightness") if attrs.get("brightness") != null else 255)
		if attrs.has("rgb_color"):
			attrs["rgb_color"] = service_data.get("rgb_color", attrs.get("rgb_color") if attrs.get("rgb_color") != null else [255, 220, 120])
		if service_data.has("effect"):
			attrs["effect"] = service_data["effect"]

func _simulate_media_player(current: Dictionary, state, service_data: Dictionary):
	var attrs: Dictionary = current.attributes
	match state:
		"play": current.state = "playing"
		"pause": current.state = "paused"
		"volume": attrs["volume_level"] = service_data.get("volume_level", attrs.get("volume_level", 0.5))
		"next", "previous":
			var tracks = attrs.get("_tracks", [])
			if tracks.size() > 0:
				var index = (int(attrs.get("_track", 0)) + (1 if state == "next" else -1) + tracks.size()) % tracks.size()
				attrs["_track"] = index
				attrs["media_title"] = tracks[index][0]
				attrs["media_artist"] = tracks[index][1]

## A script runs for a few seconds, then is off again.
func _simulate_script(entity: String, current: Dictionary, state):
	if state == "off":
		current.state = "off"
	elif state == "pressed":
		current.state = "on"
		current.attributes["last_triggered"] = Time.get_datetime_string_from_system(true) + "+00:00"
		get_tree().create_timer(3.0).timeout.connect(func():
			if entities.has(entity) and entities[entity].state == "on":
				update_entity(entity, "off")
		)

func _simulate_timer(current: Dictionary, state, service_data: Dictionary = {}):
	var attrs: Dictionary = current.attributes
	# Like Home Assistant, a start with a duration runs for it until the timer is idle again
	if not attrs.has("_configured"):
		attrs["_configured"] = attrs.get("duration", "00:05:00")
	if state == "start" and service_data.has("duration") and current.state == "idle":
		attrs["duration"] = service_data["duration"]
	var duration = _parse_duration(attrs.get("duration", "00:05:00"))
	var now = Time.get_unix_time_from_system()

	match state:
		"start":
			var remaining = _parse_duration(attrs.get("remaining", attrs.get("duration", "00:05:00"))) if current.state == "paused" else duration
			attrs["finishes_at"] = Time.get_datetime_string_from_unix_time(int(now + remaining)) + "+00:00"
			current.state = "active"
		"pause":
			if current.state == "active" and attrs.get("finishes_at") != null:
				var left = max(0, Time.get_unix_time_from_datetime_string(attrs["finishes_at"]) - now)
				attrs["remaining"] = _format_duration(left)
			attrs["finishes_at"] = null
			current.state = "paused"
		"change":
			# Like Home Assistant: only a running timer, and never past its duration
			if current.state == "active" and attrs.get("finishes_at") != null:
				var ends = Time.get_unix_time_from_datetime_string(attrs["finishes_at"]) + _parse_duration(service_data.get("duration", "0:00:00"))
				ends = mini(ends, int(now + duration))
				attrs["finishes_at"] = Time.get_datetime_string_from_unix_time(ends) + "+00:00"
		"cancel":
			attrs["finishes_at"] = null
			attrs["duration"] = attrs["_configured"]
			attrs["remaining"] = attrs.get("duration")
			current.state = "idle"

func _simulate_climate(current: Dictionary, state, service_data: Dictionary):
	var attrs: Dictionary = current.attributes
	match state:
		"temperature":
			for key in ["temperature", "target_temp_low", "target_temp_high"]:
				if service_data.has(key):
					attrs[key] = service_data[key]
		"hvac_mode":
			var mode = service_data.get("hvac_mode")
			if mode in attrs.get("hvac_modes", []):
				current.state = mode
		"fan_mode":
			if service_data.get("fan_mode") in attrs.get("fan_modes", []):
				attrs["fan_mode"] = service_data["fan_mode"]
	var actions = {"off": "off", "heat": "heating", "cool": "cooling", "dry": "drying", "fan_only": "fan"}
	attrs["hvac_action"] = actions.get(current.state, "idle")

## Locks report "locking"/"unlocking" first and settle a moment later, like real ones.
func _simulate_lock(entity: String, current: Dictionary, state):
	var target = {"lock": "locked", "unlock": "unlocked", "open": "open"}.get(state)
	if target == null:
		return
	current.state = {"locked": "locking", "unlocked": "unlocking", "open": "opening"}[target]
	get_tree().create_timer(1.0).timeout.connect(func():
		update_entity(entity, target)
	)

## Increases on every cover command, so a running movement notices it was replaced.
var _cover_moves := {}

## Covers move 10 % every 0.3 s and report opening/closing meanwhile. Covers without
## current_position switch after a second.
func _simulate_cover(entity: String, current: Dictionary, state, service_data: Dictionary):
	var attrs: Dictionary = current.attributes
	if state == "tilt_position":
		attrs["current_tilt_position"] = clampi(int(service_data.get("tilt_position", 0)), 0, 100)
		return
	var move_id = _cover_moves.get(entity, 0) + 1
	_cover_moves[entity] = move_id

	if state == "stop":
		if current.state in ["opening", "closing"]:
			current.state = "closed" if attrs.get("current_position", 1) == 0 else "open"
		return

	var target = {"open": 100, "close": 0}.get(state, service_data.get("position"))
	if target == null:
		return
	target = clampi(int(target), 0, 100)

	if attrs.get("current_position") == null:
		current.state = "opening" if target > 0 else "closing"
		get_tree().create_timer(1.0).timeout.connect(func():
			if _cover_moves[entity] == move_id:
				update_entity(entity, "open" if target > 0 else "closed")
		)
		return

	var position = int(attrs["current_position"])
	if position == target:
		return
	current.state = "opening" if target > position else "closing"
	_move_cover(entity, move_id, target)

func _move_cover(entity: String, move_id: int, target: int):
	await get_tree().create_timer(0.3).timeout
	if _cover_moves.get(entity) != move_id or not entities.has(entity):
		return
	var position = int(entities[entity].attributes["current_position"])
	position = int(move_toward(position, target, 10))
	if position == target:
		update_entity(entity, "closed" if position == 0 else "open", {"current_position": position})
	else:
		update_entity(entity, entities[entity].state, {"current_position": position})
		_move_cover(entity, move_id, target)

func _simulate_fan(current: Dictionary, state, service_data: Dictionary):
	var attrs: Dictionary = current.attributes
	match state:
		"on":
			current.state = "on"
			if attrs.has("percentage") and not attrs.get("percentage"):
				attrs["percentage"] = attrs.get("_last_percentage", 50)
		"off":
			current.state = "off"
			if attrs.get("percentage"):
				attrs["_last_percentage"] = attrs["percentage"]
				attrs["percentage"] = 0
		"percentage":
			var percentage = int(service_data.get("percentage", 0))
			attrs["percentage"] = percentage
			current.state = "on" if percentage > 0 else "off"
		"preset_mode":
			if service_data.get("preset_mode") in attrs.get("preset_modes", []):
				attrs["preset_mode"] = service_data["preset_mode"]
				current.state = "on"
		"oscillate":
			attrs["oscillating"] = service_data.get("oscillating", false)
		"direction":
			if service_data.get("direction") in ["forward", "reverse"]:
				attrs["direction"] = service_data["direction"]

func _simulate_vacuum(entity: String, current: Dictionary, state, service_data: Dictionary):
	var attrs: Dictionary = current.attributes
	match state:
		"start", "clean_spot": current.state = "cleaning"
		"pause": current.state = "paused"
		"stop": current.state = "idle"
		"locate": pass
		"fan_speed":
			if service_data.get("fan_speed") in attrs.get("fan_speed_list", []):
				attrs["fan_speed"] = service_data["fan_speed"]
		"return_to_base":
			current.state = "returning"
			get_tree().create_timer(2.0).timeout.connect(func():
				if entities[entity].state == "returning":
					update_entity(entity, "docked")
			)

## Arming takes a moment ("arming"), disarming is immediate. A code_format panel
## checks the code against "_code".
func _simulate_alarm(entity: String, current: Dictionary, state, service_data: Dictionary):
	var attrs: Dictionary = current.attributes
	if attrs.get("code_format") != null and (state == "disarm" or attrs.get("code_arm_required", true)):
		if str(service_data.get("code", "")) != str(attrs.get("_code", "")):
			push_warning("simulated_api: wrong alarm code for %s" % entity)
			return
	if state == "disarm":
		current.state = "disarmed"
		return
	var target = {"arm_home": "armed_home", "arm_away": "armed_away", "arm_night": "armed_night",
		"arm_vacation": "armed_vacation", "arm_custom_bypass": "armed_custom_bypass"}.get(state)
	if target == null:
		return
	current.state = "arming"
	get_tree().create_timer(1.5).timeout.connect(func():
		if entities[entity].state == "arming":
			update_entity(entity, target)
	)

func _simulate_humidifier(current: Dictionary, state, service_data: Dictionary):
	var attrs: Dictionary = current.attributes
	match state:
		"on", "off": current.state = state
		"humidity": attrs["humidity"] = service_data.get("humidity", attrs.get("humidity"))
		"mode":
			if service_data.get("mode") in attrs.get("available_modes", []):
				attrs["mode"] = service_data["mode"]
	if attrs.has("action"):
		var wants_more = float(attrs.get("current_humidity", 0)) < float(attrs.get("humidity", 0))
		attrs["action"] = "off" if current.state == "off" else ("humidifying" if wants_more else "idle")

func _simulate_water_heater(current: Dictionary, state, service_data: Dictionary):
	var attrs: Dictionary = current.attributes
	match state:
		"temperature": attrs["temperature"] = service_data.get("temperature", attrs.get("temperature"))
		"operation_mode":
			var mode = service_data.get("operation_mode")
			if mode in attrs.get("operation_list", []):
				current.state = mode
				attrs["operation_mode"] = mode
		"on", "off":
			current.state = "eco" if state == "on" else "off"
			attrs["operation_mode"] = current.state

## Installs in 10 % steps, then reports the latest version as installed.
func _simulate_update(entity: String, current: Dictionary, state):
	var attrs: Dictionary = current.attributes
	match state:
		"skip":
			attrs["skipped_version"] = attrs.get("latest_version")
			current.state = "off"
		"install":
			attrs["in_progress"] = true
			attrs["update_percentage"] = 0
			_install_update(entity)

func _install_update(entity: String):
	await get_tree().create_timer(0.3).timeout
	if not entities.has(entity):
		return
	var attrs = entities[entity].attributes
	var progress = int(attrs.get("update_percentage", 0)) + 10
	if progress >= 100:
		update_entity(entity, "off", {"in_progress": false, "update_percentage": null,
			"installed_version": attrs.get("latest_version")})
	else:
		update_entity(entity, "on", {"update_percentage": progress})
		_install_update(entity)

static func _parse_duration(text) -> int:
	var parts = str(text).split(":")
	if parts.size() != 3:
		return 0
	return int(parts[0]) * 3600 + int(parts[1]) * 60 + int(parts[2])

static func _format_duration(seconds: float) -> String:
	var s = int(seconds)
	return "%d:%02d:%02d" % [floori(s / 3600.0), floori(s / 60.0) % 60, s % 60]
