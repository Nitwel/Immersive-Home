extends RefCounted
## What a device card shows of each of its entities: icon, short value, whether it
## counts as on, its shortcut (the one action a press does from a distance) and the
## slider it gets within reach. Pure functions of the entity id and its state, so the
## card's stages and the tests share them.

const DeviceUtils = preload ("res://content/ui/menu/edit/device_utils.gd")
const UI = preload ("../entity_ui.gd")

const ON_COLOR = Color(1.0, 0.78, 0.3)
const OFF_COLOR = Color(1, 1, 1, 0.85)

## Domains a press turns on and off.
const TOGGLE_DOMAINS = ["light", "switch", "input_boolean", "automation", "fan", "humidifier"]
## Domains a press runs once.
const PRESS_DOMAINS = ["button", "input_button", "scene", "script"]

const SENSOR_ICONS = {
	"temperature": "thermostat",
	"humidity": "humidity_percentage",
	"moisture": "water_drop",
	"power": "bolt",
	"energy": "electric_meter",
	"voltage": "electric_bolt",
	"current": "electric_bolt",
	"battery": "battery_full",
	"signal_strength": "signal_cellular_alt",
	"illuminance": "light_mode",
	"carbon_dioxide": "co2",
	"pressure": "speed",
	"pm25": "air",
	"pm10": "air",
	"aqi": "air",
	"duration": "timer",
	"timestamp": "schedule",
}

const BINARY_ICONS = {
	"door": "door_front",
	"garage_door": "garage",
	"window": "window",
	"opening": "sensor_door",
	"motion": "directions_walk",
	"occupancy": "directions_walk",
	"presence": "directions_walk",
	"moisture": "water_drop",
	"battery": "battery_alert",
	"connectivity": "wifi",
	"problem": "warning",
	"smoke": "detector_smoke",
	"plug": "power",
	"power": "power",
}

const OPEN_CLASSES = ["door", "garage_door", "window", "opening"]
const DETECT_CLASSES = ["motion", "occupancy", "presence", "moisture", "smoke", "gas", "sound", "vibration"]

## What a binary sensor's on and off mean, by device class: a door is Open, a leak
## sensor Wet, never just On.
const BINARY_MEANINGS = {
	"door": ["Open", "Closed"], "garage_door": ["Open", "Closed"], "window": ["Open", "Closed"],
	"opening": ["Open", "Closed"], "motion": ["Motion", "Clear"], "occupancy": ["Occupied", "Clear"],
	"presence": ["Home", "Away"], "moisture": ["Wet", "Dry"], "smoke": ["Smoke", "Clear"], "gas": ["Gas", "Clear"],
	"carbon_monoxide": ["CO", "Clear"], "sound": ["Sound", "Quiet"], "vibration": ["Vibration", "Still"],
	"moving": ["Moving", "Still"], "battery": ["Low", "Normal"], "battery_charging": ["Charging", "Not charging"],
	"connectivity": ["Connected", "Disconnected"], "problem": ["Problem", "OK"], "safety": ["Unsafe", "Safe"],
	"tamper": ["Tampered", "Clear"], "lock": ["Unlocked", "Locked"], "plug": ["Plugged in", "Unplugged"],
	"power": ["Power", "No power"], "light": ["Light", "Dark"], "heat": ["Hot", "Normal"], "cold": ["Cold", "Normal"],
	"running": ["Running", "Stopped"], "update": ["Update", "Up to date"],
}

## "Pressed", "Double press", "Rang": an event type as something that happened.
static func event_name(event_type) -> String:
	var type = str(event_type)
	match type:
		"press", "single_press", "pressed", "short_release", "initial_press": return "Pressed"
		"ring": return "Rang"
		"motion": return "Motion"
	if type == "":
		return "Fired"
	var words = type.replace("_", " ")
	return words.substr(0, 1).to_upper() + words.substr(1)

## "just now", "5 min ago", "14:02" today, else "Yesterday" or the day.
static func when_text(unix: int) -> String:
	var age = Time.get_unix_time_from_system() - unix
	if age < 120:
		return "just now"
	if age < 3600:
		return UI.format_relative(unix)
	var day = UI.format_day(unix)
	return UI.format_clock(unix) if day == "Today" else day

## The calendar's event in a few words: "Dentist · now", "Dinner at 19:00",
## "Holidays Fri 24 Dec", or "" without one.
static func calendar_text(state_info) -> String:
	var attributes = attributes_of(state_info)
	var message = attributes.get("message")
	if message == null or str(message) == "":
		return ""
	if state_of(state_info) == "on":
		return "%s · now" % message
	var start = UI.parse_timestamp(attributes.get("start_time"))
	if start < 0:
		return str(message)
	var day = UI.format_day(start)
	if attributes.get("all_day") == true:
		return "%s %s" % [message, day.to_lower() if day in ["Today", "Tomorrow"] else day]
	return "%s at %s" % [message, UI.format_clock(start)] if day == "Today" else "%s %s" % [message, day]

## The colour a sensor's value is drawn in, by device class.
const SENSOR_COLORS = {
	"temperature": Color(1.0, 0.62, 0.36),
	"humidity": Color(0.42, 0.71, 1.0), "moisture": Color(0.42, 0.71, 1.0), "precipitation": Color(0.42, 0.71, 1.0),
	"power": Color(1.0, 0.82, 0.34), "current": Color(1.0, 0.82, 0.34), "voltage": Color(1.0, 0.82, 0.34),
	"energy": Color(0.52, 0.86, 0.56), "battery": Color(0.52, 0.86, 0.56),
	"illuminance": Color(1.0, 0.9, 0.52),
	"carbon_dioxide": Color(0.42, 0.85, 0.76), "pm25": Color(0.42, 0.85, 0.76), "pm10": Color(0.42, 0.85, 0.76),
	"aqi": Color(0.42, 0.85, 0.76), "volatile_organic_compounds": Color(0.42, 0.85, 0.76),
	"pressure": Color(0.71, 0.66, 1.0), "atmospheric_pressure": Color(0.71, 0.66, 1.0),
	"wind_speed": Color(0.6, 0.85, 0.95),
}

static func sensor_color(device_class) -> Color:
	return SENSOR_COLORS.get(device_class, Color(0.93, 0.94, 0.96))

## "Open", "Motion", "Wet": what the binary sensor's state means; "On"/"Off" without a
## device class.
static func binary_meaning(device_class, on: bool) -> String:
	var words = BINARY_MEANINGS.get(device_class, ["On", "Off"])
	return words[0] if on else words[1]

## The colour of a binary sensor that is on: red for something to go and look at, amber
## for an opening, cyan for presence and motion.
static func binary_color(device_class) -> Color:
	if device_class in ALERT_CLASSES:
		return ALERT_COLOR
	if device_class in ["motion", "occupancy", "presence", "sound", "vibration", "moving"]:
		return Color(0.35, 0.82, 0.91)
	return ON_COLOR

## Weather conditions: [glyph, name, colour].
const WEATHER = {
	"clear-night": ["bedtime", "Clear", Color(0.78, 0.8, 1.0)],
	"cloudy": ["cloud", "Cloudy", Color(0.78, 0.8, 0.85)],
	"fog": ["foggy", "Fog", Color(0.78, 0.8, 0.85)],
	"hail": ["weather_hail", "Hail", Color(0.75, 0.88, 1.0)],
	"lightning": ["thunderstorm", "Thunder", Color(0.75, 0.66, 1.0)],
	"lightning-rainy": ["thunderstorm", "Thunderstorm", Color(0.75, 0.66, 1.0)],
	"partlycloudy": ["partly_cloudy_day", "Partly cloudy", Color(1.0, 0.86, 0.5)],
	"pouring": ["rainy_heavy", "Pouring", Color(0.42, 0.71, 1.0)],
	"rainy": ["rainy", "Rain", Color(0.42, 0.71, 1.0)],
	"snowy": ["weather_snowy", "Snow", Color(0.88, 0.94, 1.0)],
	"snowy-rainy": ["weather_mix", "Sleet", Color(0.75, 0.88, 1.0)],
	"sunny": ["sunny", "Sunny", Color(1.0, 0.8, 0.3)],
	"windy": ["air", "Windy", Color(0.6, 0.85, 0.95)],
	"windy-variant": ["air", "Windy", Color(0.6, 0.85, 0.95)],
	"exceptional": ["warning", "Exceptional", Color(1.0, 0.36, 0.3)],
}
## Conditions that count as the weather turning wet.
const WET_WEATHER = ["rainy", "pouring", "lightning-rainy", "snowy", "snowy-rainy", "hail"]

static func weather_glyph(condition: String) -> String:
	return WEATHER.get(condition, ["partly_cloudy_day"])[0]

static func weather_name(condition: String) -> String:
	return WEATHER[condition][1] if WEATHER.has(condition) else condition.capitalize()

static func weather_color(condition: String) -> Color:
	return WEATHER.get(condition, [null, null, Color(0.93, 0.94, 0.96)])[2]

## US AQI bands: [upper bound, name, colour].
const AQI_BANDS = [
	[50, "Good", Color(0.45, 0.85, 0.5)],
	[100, "Moderate", Color(1.0, 0.86, 0.36)],
	[150, "Unhealthy for some", Color(1.0, 0.6, 0.3)],
	[200, "Unhealthy", Color(1.0, 0.36, 0.3)],
	[300, "Very unhealthy", Color(0.72, 0.42, 0.85)],
	[500, "Hazardous", Color(0.62, 0.22, 0.32)],
]

## Index into AQI_BANDS for an AQI value.
static func aqi_band(aqi: float) -> int:
	for i in AQI_BANDS.size():
		if aqi <= AQI_BANDS[i][0]:
			return i
	return AQI_BANDS.size() - 1

## US EPA AQI of a PM2.5 concentration (µg/m³), for sensors that only report PM2.5.
static func aqi_from_pm25(pm25: float) -> int:
	const POINTS = [[0.0, 9.0, 0, 50], [9.1, 35.4, 51, 100], [35.5, 55.4, 101, 150],
		[55.5, 125.4, 151, 200], [125.5, 225.4, 201, 300], [225.5, 500.0, 301, 500]]
	for p in POINTS:
		if pm25 <= p[1]:
			return roundi(remap(maxf(pm25, p[0]), p[0], p[1], p[2], p[3]))
	return 500

## The AQI of an air_quality entity: its air_quality_index, else worked out from PM2.5
## (its state). -1 when neither is known.
static func air_quality_index(state_info) -> int:
	var aqi = attributes_of(state_info).get("air_quality_index")
	if aqi != null and str(aqi).is_valid_float():
		return roundi(float(aqi))
	var state = state_of(state_info)
	return aqi_from_pm25(float(state)) if state.is_valid_float() else -1

static func domain_of(entity_id: String) -> String:
	return entity_id.split(".")[0]

static func attributes_of(state_info) -> Dictionary:
	if typeof(state_info) != TYPE_DICTIONARY:
		return {}
	var attributes = state_info.get("attributes", {})
	return attributes if attributes is Dictionary else {}

static func state_of(state_info) -> String:
	if typeof(state_info) != TYPE_DICTIONARY:
		return "unknown"
	return str(state_info.get("state", "unknown"))

static func is_unavailable(state_info) -> bool:
	return state_of(state_info) in ["unavailable", "unknown"]

static func icon(entity_id: String, state_info) -> String:
	var domain = domain_of(entity_id)
	var device_class = attributes_of(state_info).get("device_class")
	match domain:
		"sensor":
			return SENSOR_ICONS.get(device_class, "sensors")
		"binary_sensor":
			return BINARY_ICONS.get(device_class, "sensors")
		"switch", "input_boolean":
			return "power_settings_new"
		"lock":
			return "lock_open" if state_of(state_info) in ["unlocked", "open"] else "lock"
		"weather":
			return weather_glyph(state_of(state_info))
		"air_quality":
			return "eco"
	return EntityFactory.get_entity_icon(domain)

## The entity's state in a few characters, like "21.4 °C", "On · 80 %" or "Closed".
static func value_text(entity_id: String, state_info) -> String:
	if state_info == null:
		return "…"
	# Their state is when they were last pressed, nothing to read
	if domain_of(entity_id) in PRESS_DOMAINS:
		return ""
	if domain_of(entity_id) == "binary_sensor" && !is_unavailable(state_info):
		return binary_meaning(attributes_of(state_info).get("device_class"), state_of(state_info) == "on")
	if domain_of(entity_id) == "weather" && !is_unavailable(state_info):
		var temperature = attributes_of(state_info).get("temperature")
		return "%d°" % roundi(float(temperature)) if temperature != null else weather_name(state_of(state_info))
	if domain_of(entity_id) == "air_quality" && air_quality_index(state_info) >= 0:
		return "AQI %d" % air_quality_index(state_info)
	if !is_unavailable(state_info) or domain_of(entity_id) == "event":
		match domain_of(entity_id):
			"event":
				var fired = UI.parse_timestamp(state_of(state_info))
				return when_text(fired) if fired >= 0 else "Nothing yet"
			"calendar":
				return calendar_text(state_info)
			"todo":
				var left = state_of(state_info)
				if left.is_valid_int():
					return "All done" if int(left) == 0 else "%s left" % left
			"update":
				if state_of(state_info) == "on":
					return "Install"
			"zone":
				var count = state_of(state_info)
				if count.is_valid_int():
					return "%s %s" % [count, "person" if int(count) == 1 else "people"]
	if domain_of(entity_id) == "sensor":
		var state = state_of(state_info)
		if state.is_valid_float() && !state.is_valid_int():
			state = _trim_float(float(state))
		var unit = attributes_of(state_info).get("unit_of_measurement")
		if is_unavailable(state_info):
			return state.capitalize()
		return (state + " " + (str(unit) if unit != null else "")).strip_edges()
	return DeviceUtils.format_state(entity_id, state_info)

## Three significant digits at most: 1240, 21.4, 0.84.
static func _trim_float(value: float) -> String:
	if absf(value) >= 100:
		return str(roundi(value))
	if absf(value) >= 10:
		return str(snappedf(value, 0.1))
	return str(snappedf(value, 0.01))

## True while the entity is on, open, playing, ... (drawn in ON_COLOR).
static func is_active(entity_id: String, state_info) -> bool:
	var domain = domain_of(entity_id)
	var state = state_of(state_info)
	if domain == "binary_sensor":
		return state == "on"
	return DeviceUtils.LIVE_DOMAINS.has(domain) && DeviceUtils.LIVE_DOMAINS[domain].has(state)

## The call a press makes, as [state, attributes] for HomeApi.set_state, or [] when the
## entity has no single obvious action. Locks and alarm panels have none on purpose: a
## stray ray from across the room must not open the front door.
static func shortcut(entity_id: String, state_info) -> Array:
	if state_info == null || is_unavailable(state_info):
		return []

	var domain = domain_of(entity_id)
	var state = state_of(state_info)

	if domain in TOGGLE_DOMAINS:
		return ["off" if state == "on" else "on", {}]
	if domain in PRESS_DOMAINS:
		return ["pressed", {}]
	match domain:
		"cover":
			return ["close" if state in ["open", "opening"] else "open", {}]
		"media_player":
			if state == "playing":
				return ["pause", {}]
			if state in ["paused", "idle", "on"]:
				return ["play", {}]
		"update":
			# Only from a bubble: the orb's press never installs
			if state == "on" and update_progress(state_info) == null:
				return ["install", {}]
	return []

## Percent installed, -1 while installing without progress, null when not installing.
static func update_progress(state_info):
	var attributes = attributes_of(state_info)
	var in_progress = attributes.get("in_progress")
	var percentage = attributes.get("update_percentage")
	# Older Home Assistant versions sent the percentage in in_progress
	if percentage == null and (in_progress is int or in_progress is float):
		percentage = in_progress
	if percentage != null:
		return float(percentage)
	if in_progress == true:
		return -1.0
	return null

## Whether the entity has a shortcut at all, whatever its current state.
static func has_shortcut(entity_id: String) -> bool:
	var domain = domain_of(entity_id)
	return domain in TOGGLE_DOMAINS || domain in PRESS_DOMAINS || domain in ["cover", "media_player", "update"]

## The slider the entity gets within reach, or {} for none:
## {min, max, step, value, unit}. slider_call() turns a value into the call to make.
static func slider(entity_id: String, state_info) -> Dictionary:
	if state_info == null || is_unavailable(state_info):
		return {}

	var attributes = attributes_of(state_info)
	var state = state_of(state_info)

	match domain_of(entity_id):
		"light":
			var modes = attributes.get("supported_color_modes", [])
			if !(modes is Array) || modes.is_empty() || (modes.size() == 1 && modes[0] == "onoff"):
				return {}
			var brightness = float(attributes.get("brightness", 0)) if state == "on" && attributes.get("brightness") != null else 0.0
			return {"min": 0.0, "max": 100.0, "step": 1.0, "value": roundf(brightness / 255.0 * 100.0), "unit": "%"}
		"cover":
			# SET_POSITION
			if int(attributes.get("supported_features", 0)) & 4 == 0:
				return {}
			return {"min": 0.0, "max": 100.0, "step": 1.0, "value": float(attributes.get("current_position", 0)), "unit": "%"}
		"fan":
			# SET_SPEED
			if int(attributes.get("supported_features", 0)) & 1 == 0:
				return {}
			# A detent per speed when the fan has a few
			var fan_step = float(attributes.get("percentage_step", 1)) if attributes.get("percentage_step") != null else 1.0
			return {"min": 0.0, "max": 100.0, "step": fan_step if fan_step >= 10 else 1.0,
				"value": float(attributes.get("percentage", 0)) if attributes.get("percentage") != null else 0.0, "unit": "%"}
		"climate":
			# A single setpoint; a range needs the touch view
			if attributes.get("temperature") == null:
				return {}
			return {"min": float(attributes.get("min_temp", 7)), "max": float(attributes.get("max_temp", 35)),
				"step": float(attributes.get("target_temp_step", 0.5)), "value": float(attributes["temperature"]), "unit": "°"}
		"number", "input_number":
			if !state.is_valid_float():
				return {}
			var unit = attributes.get("unit_of_measurement")
			return {"min": float(attributes.get("min", 0)), "max": float(attributes.get("max", 100)),
				"step": float(attributes.get("step", 1)), "value": float(state), "unit": str(unit) if unit != null else ""}
		"media_player":
			if attributes.get("volume_level") == null:
				return {}
			return {"min": 0.0, "max": 100.0, "step": 1.0, "value": roundf(float(attributes["volume_level"]) * 100.0), "unit": "%"}
	return {}

## The call a slider at [param value] makes, as [state, attributes].
static func slider_call(entity_id: String, value: float) -> Array:
	match domain_of(entity_id):
		"light":
			if value <= 0:
				return ["off", {}]
			return ["on", {"brightness": roundi(value / 100.0 * 255.0)}]
		"cover":
			return ["position", {"position": roundi(value)}]
		"fan":
			return ["percentage", {"percentage": roundi(value)}]
		"media_player":
			return ["volume", {"volume_level": value / 100.0}]
		"climate":
			return ["temperature", {"temperature": value}]
	return [value, {}]

## Sorts a card's saved children into the parts each stage shows:
## main (the first entry, or null when that is a setting or diagnostic), primary
## (the device's other entities), config and diagnostic. Entries keep their order.
static func split(children: Array) -> Dictionary:
	var parts = {"main": null, "primary": [], "config": [], "diagnostic": []}
	for index in range(children.size()):
		var child: Dictionary = children[index]
		var category = child.get("category")
		if category == "config":
			parts.config.append(child)
		elif category == "diagnostic":
			parts.diagnostic.append(child)
		elif index == 0:
			parts.main = child
		else:
			parts.primary.append(child)
	return parts

## The one value the orb shows: the first reading of the device's own entities
## (e.g. the plug's power), else the main entity's state.
static func key_value(parts: Dictionary, states: Dictionary) -> String:
	for child in parts.primary:
		if domain_of(child.id) == "sensor" && states.has(child.id):
			return value_text(child.id, states[child.id])
	if parts.main != null && states.has(parts.main.id):
		var text = value_text(parts.main.id, states[parts.main.id])
		# "On" / "Off" is already told by the orb's glow
		return "" if text in ["On", "Off"] else text
	return ""

# --- How the orb looks from across the room ------------------------------------

enum Look {ON, OFF, UNAVAILABLE, ALERT}

const ALERT_COLOR = Color(1.0, 0.36, 0.3)
const HEAT_COLOR = Color(1.0, 0.54, 0.3)
const COOL_COLOR = Color(0.42, 0.71, 1.0)
const SAFE_COLOR = Color(0.45, 0.85, 0.55)
const DOMAIN_COLORS = {
	"media_player": Color(0.71, 0.61, 1.0),
	"fan": Color(0.35, 0.82, 0.91),
	"vacuum": Color(0.35, 0.82, 0.91),
	"humidifier": Color(0.42, 0.71, 1.0),
}
## Binary sensors whose "on" is something to go and look at.
const ALERT_CLASSES = ["smoke", "gas", "moisture", "problem", "safety", "carbon_monoxide", "tamper"]

## The orb's look for an entity, the same language for every device: lit in the
## device's colour while on, a hollow ring while off, a dashed outline while
## unavailable, and a red pulsing ring when something needs attention.
## {look: Look, color: Color, progress: 0-1 or -1 for none, spin: turns per second}
static func orb_look(entity_id: String, state_info) -> Dictionary:
	var look = {"look": Look.OFF, "color": OFF_COLOR, "progress": -1.0, "spin": 0.0}
	if state_info == null or state_of(state_info) == "unavailable" or (is_unavailable(state_info) and domain_of(entity_id) not in PRESS_DOMAINS):
		look.look = Look.UNAVAILABLE
		return look

	var domain = domain_of(entity_id)
	var state = state_of(state_info)
	var attributes = attributes_of(state_info)
	var lit = func(color: Color):
		look.look = Look.ON
		look.color = color
	var alert = func():
		look.look = Look.ALERT
		look.color = ALERT_COLOR

	match domain:
		"light":
			if state == "on":
				lit.call(_light_color(attributes))
		"climate":
			var doing = str(attributes.get("hvac_action", state))
			if doing in ["heating", "preheating", "heat"]:
				lit.call(HEAT_COLOR)
			elif doing in ["cooling", "cool"]:
				lit.call(COOL_COLOR)
			elif state != "off":
				lit.call(ON_COLOR)
		"lock":
			if state == "locked":
				lit.call(SAFE_COLOR)
			elif state in ["unlocked", "open", "jammed"]:
				alert.call()
		"alarm_control_panel":
			if state == "triggered":
				alert.call()
			elif state.begins_with("armed"):
				lit.call(SAFE_COLOR)
		"vacuum":
			if state == "error":
				alert.call()
			elif state in ["cleaning", "returning"]:
				lit.call(DOMAIN_COLORS.vacuum)
		"binary_sensor":
			if state == "on":
				if attributes.get("device_class") in ALERT_CLASSES:
					alert.call()
				else:
					lit.call(ON_COLOR)
		"fan":
			if state == "on":
				lit.call(DOMAIN_COLORS.fan)
				# Faster with each speed
				var percentage = attributes.get("percentage")
				look.spin = 0.4 + (float(percentage) / 100.0 * 1.2 if percentage != null else 0.6)
		"timer":
			if state in ["active", "paused"]:
				lit.call(ON_COLOR)
				look.progress = timer_left(state_info)
		"media_player":
			if state in ["playing", "on"]:
				lit.call(DOMAIN_COLORS.media_player)
			var duration = attributes.get("media_duration")
			if state in ["playing", "paused"] and duration != null and float(duration) > 0 and attributes.get("media_position") != null:
				look.progress = clampf(float(attributes["media_position"]) / float(duration), 0.0, 1.0)
		"person", "device_tracker":
			# Ringed in the zone's colour: green home, blue at a named zone; plain away
			if state == "home":
				lit.call(SAFE_COLOR)
			elif state != "not_home":
				lit.call(COOL_COLOR)
		"update":
			if state == "on":
				lit.call(SAFE_COLOR)
		"calendar":
			if state == "on":
				lit.call(ON_COLOR)
		"zone":
			if state.is_valid_int() and int(state) > 0:
				lit.call(SAFE_COLOR if entity_id == "zone.home" else COOL_COLOR)
		"todo":
			if state.is_valid_int() and int(state) > 0:
				lit.call(ON_COLOR)
		"weather":
			lit.call(weather_color(state))
		"air_quality":
			var aqi = air_quality_index(state_info)
			if aqi >= 0:
				lit.call(AQI_BANDS[aqi_band(aqi)][2])
		"number", "input_number":
			look.look = Look.ON
			look.color = ON_COLOR
			var low = float(attributes.get("min", 0))
			var high = float(attributes.get("max", 100))
			if state.is_valid_float() and high > low:
				look.progress = clampf((float(state) - low) / (high - low), 0.0, 1.0)
		_:
			if is_active(entity_id, state_info):
				lit.call(DOMAIN_COLORS.get(domain, ON_COLOR))
	return look

## A lit light's own colour, kept bright enough to read as light.
static func _light_color(attributes: Dictionary) -> Color:
	var rgb = attributes.get("rgb_color")
	if rgb is Array and rgb.size() >= 3:
		var color = Color8(int(rgb[0]), int(rgb[1]), int(rgb[2]))
		color.v = maxf(color.v, 0.85)
		return color
	return ON_COLOR

## How much of a running timer is left, 0-1; -1 when it can't tell.
static func timer_left(state_info) -> float:
	var attributes = attributes_of(state_info)
	var total = _seconds(str(attributes.get("duration", "")))
	if total <= 0:
		return -1.0
	var left := -1.0
	if state_of(state_info) == "paused":
		left = _seconds(str(attributes.get("remaining", "")))
	elif attributes.get("finishes_at") != null:
		left = Time.get_unix_time_from_datetime_string(str(attributes["finishes_at"])) - Time.get_unix_time_from_system()
	return clampf(left / total, 0.0, 1.0) if left >= 0 else -1.0

static func _seconds(text: String) -> int:
	var seconds = 0
	for part in text.split(":"):
		if not part.is_valid_int():
			return 0
		seconds = seconds * 60 + int(part)
	return seconds

## A running or paused timer's time left, "04:12" ("1:02:05" from an hour); "" otherwise.
static func timer_text(state_info) -> String:
	var state = state_of(state_info)
	var attributes = attributes_of(state_info)
	var left := -1
	if state == "paused":
		left = _seconds(str(attributes.get("remaining", "")))
	elif state == "active" and attributes.get("finishes_at") != null:
		left = maxi(0, Time.get_unix_time_from_datetime_string(str(attributes["finishes_at"])) - int(Time.get_unix_time_from_system()))
	if left < 0:
		return ""
	if left >= 3600:
		return "%d:%02d:%02d" % [floori(left / 3600.0), floori(left / 60.0) % 60, left % 60]
	return "%02d:%02d" % [floori(left / 60.0), left % 60]