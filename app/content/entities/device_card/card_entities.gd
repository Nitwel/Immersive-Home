extends RefCounted
## What a device card shows of each of its entities: icon, short value, whether it
## counts as on, its shortcut (the one action a press does from a distance) and the
## slider it gets within reach. Pure functions of the entity id and its state, so the
## card's stages and the tests share them.

const DeviceUtils = preload ("res://content/ui/menu/edit/device_utils.gd")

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
	return EntityFactory.get_entity_icon(domain)

## The entity's state in a few characters, like "21.4 °C", "On · 80 %" or "Closed".
static func value_text(entity_id: String, state_info) -> String:
	if state_info == null:
		return "…"
	# Their state is when they were last pressed, nothing to read
	if domain_of(entity_id) in PRESS_DOMAINS:
		return ""
	if domain_of(entity_id) == "binary_sensor" && !is_unavailable(state_info):
		var on = state_of(state_info) == "on"
		var device_class = attributes_of(state_info).get("device_class")
		if device_class in OPEN_CLASSES:
			return "Open" if on else "Closed"
		if device_class in DETECT_CLASSES:
			return "Detected" if on else "Clear"
		return "On" if on else "Off"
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
	return []

## Whether the entity has a shortcut at all, whatever its current state.
static func has_shortcut(entity_id: String) -> bool:
	var domain = domain_of(entity_id)
	return domain in TOGGLE_DOMAINS || domain in PRESS_DOMAINS || domain in ["cover", "media_player"]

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
			return {"min": 0.0, "max": 100.0, "step": 1.0, "value": float(attributes.get("percentage", 0)) if attributes.get("percentage") != null else 0.0, "unit": "%"}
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
