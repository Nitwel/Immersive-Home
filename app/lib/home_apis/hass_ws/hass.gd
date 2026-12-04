extends Node

const IntegrationHandler = preload ("./handlers/integration.gd")
const AssistHandler = preload ("./handlers/assist.gd")
const HistoryHandler = preload ("./handlers/history.gd")
const Connection = preload ("./connection.gd")

signal on_connect()
signal on_disconnect()
## Emitted once Home Assistant confirmed the Immersive Home integration is installed
signal on_integration_ready()

var devices_template := FileAccess.get_file_as_string("res://lib/home_apis/hass_ws/templates/devices.j2")

var entities: Dictionary = {}
var entitiy_callbacks := CallbackMap.new()

var connection: Connection
var integration_handler: IntegrationHandler
var assist_handler: AssistHandler
var history_handler: HistoryHandler

var url: String
var token: String

func _init(url: String, token: String):
	self.url = url
	self.token = token

	connection = Connection.new(self)
	add_child(connection)

	connection.on_disconnect.connect(func():
		on_disconnect.emit()
	)

	var error = await connection.start(url, token)

	if error != Connection.ConnectionError.OK:
		print("Error starting connection: ", error)
		return

	integration_handler = IntegrationHandler.new(self)
	assist_handler = AssistHandler.new(self)
	history_handler = HistoryHandler.new(self)

	start_subscriptions()

	devices_template = devices_template.replace("\n", " ").replace("\t", "").replace("\r", " ")

func start_subscriptions():
	connection.send_subscribe_packet({
		"type": "subscribe_entities"
	}, func(packet: Dictionary):
		if packet.type != "event":
			return

		if packet.event.has("a"):
			for entity in packet.event.a.keys():
				entities[entity]={
					"state": packet.event.a[entity]["s"],
					"attributes": packet.event.a[entity]["a"],
					# Unix time of the last state change, e.g. for "open for 12 min"
					"last_changed": packet.event.a[entity].get("lc", packet.event.a[entity].get("lu", 0.0))
				}
				entitiy_callbacks.call_key(entity, [entities[entity]])
			on_connect.emit()

		if packet.event.has("c"):
			for entity in packet.event.c.keys():
				if !entities.has(entity):
					continue

				if packet.event.c[entity].has("+"):
					if packet.event.c[entity]["+"].has("lc"):
						entities[entity]["last_changed"]=packet.event.c[entity]["+"]["lc"]
					if packet.event.c[entity]["+"].has("s"):
						entities[entity]["state"]=packet.event.c[entity]["+"]["s"]
					if packet.event.c[entity]["+"].has("a"):
						entities[entity]["attributes"].merge(packet.event.c[entity]["+"]["a"], true)
					entitiy_callbacks.call_key(entity, [entities[entity]])
	)

## Converts the websocket URL (ws:// or wss://) to its HTTP(S) equivalent without a trailing slash.
func get_http_url() -> String:
	var base = url.strip_edges().rstrip("/")
	var lower = base.to_lower()

	if lower.begins_with("wss://"):
		return "https://" + base.substr(6)
	if lower.begins_with("ws://"):
		return "http://" + base.substr(5)

	return base

func has_connected():
	return connection.connected

func get_devices():
	var request = {
		"type": "render_template",
		"template": devices_template,
		# Seconds Home Assistant may spend rendering before giving up, large installs need a while
		"timeout": 10,
		"report_errors": true
	}
	var response = await connection.send_request_packet(request, true, 30.0)

	# render_template is a subscription that re-renders on every state change, only the first render is needed
	connection.unsubscribe(request.id)

	if response.status != Promise.Status.RESOLVED:
		return _devices_error("no answer from Home Assistant")

	var payload: Dictionary = response.payload

	# A failed result, e.g. the template took too long or the user isn't an admin
	if payload.get("type") == "result":
		var error = payload.get("error", {})
		return _devices_error("%s (%s)" % [error.get("message", "unknown error"), error.get("code", "")])

	# With report_errors, template warnings and errors arrive as an event without a result
	var event: Dictionary = payload.get("event", {})
	if !event.has("result"):
		return _devices_error(str(event.get("error", event)))

	var devices = event.result
	var categories = await _get_entity_categories()
	if devices is Array:
		for device in devices:
			for entity in device.get("entities", []):
				if categories.has(entity["id"]):
					entity["category"] = categories[entity["id"]]

	return devices

## The entity category ("config" or "diagnostic") of each entity that has one, from the
## entity registry. Templates can't read it. Empty if Home Assistant doesn't answer.
func _get_entity_categories() -> Dictionary:
	var response = await connection.send_request_packet({"type": "config/entity_registry/list_for_display"})
	if response.status != Promise.Status.RESOLVED||response.payload.get("success") != true:
		push_warning("Could not load the entity categories from Home Assistant")
		return {}

	var result = response.payload.get("result")
	if not result is Dictionary:
		return {}

	# Compressed format: ei = entity id, ec = index into entity_categories
	var names: Dictionary = result.get("entity_categories", {})
	var categories = {}
	for entry in result.get("entities", []):
		if entry is Dictionary&&entry.has("ei")&&entry.get("ec") != null:
			var key = str(int(entry["ec"]))
			if names.has(key):
				categories[entry["ei"]] = names[key]
	return categories

func _devices_error(reason: String) -> Array:
	push_error("Could not load the devices from Home Assistant: %s" % reason)
	EventSystem.notify("Could not load the devices from Home Assistant: %s" % reason, EventNotify.Type.DANGER)
	return []

func get_device(id: String):
	pass

func get_state(entity: String):
	if entities.has(entity):
		return entities[entity]
	return null

func watch_state(entity: String, callback: Callable):
	entitiy_callbacks.add(entity, callback)

	return func():
		entitiy_callbacks.remove(entity, callback)

## Stops all state watches whose callback belongs to [param target].
func unwatch_owner(target: Object):
	entitiy_callbacks.remove_owner(target)

## Maps the state an entity widget asks for to the Home Assistant service that
## produces it. Each domain maps a requested state to a service name.
const SERVICES = {
	"switch": {"on": "turn_on", "off": "turn_off"},
	"input_boolean": {"on": "turn_on", "off": "turn_off"},
	"automation": {"on": "turn_on", "off": "turn_off"},
	"light": {"on": "turn_on", "off": "turn_off"},
	"media_player": {"play": "media_play", "pause": "media_pause", "next": "media_next_track",
		"previous": "media_previous_track", "volume": "volume_set"},
	"button": {"pressed": "press"},
	"input_button": {"pressed": "press"},
	"scene": {"pressed": "turn_on"},
	"script": {"pressed": "turn_on", "off": "turn_off"},
	"counter": {"increment": "increment", "decrement": "decrement", "reset": "reset"},
	"timer": {"start": "start", "cancel": "cancel", "pause": "pause", "change": "change"},
	"climate": {"temperature": "set_temperature", "hvac_mode": "set_hvac_mode", "fan_mode": "set_fan_mode"},
	"lock": {"lock": "lock", "unlock": "unlock", "open": "open"},
	"cover": {"open": "open_cover", "close": "close_cover", "stop": "stop_cover", "position": "set_cover_position",
		"tilt_position": "set_cover_tilt_position"},
	"fan": {"on": "turn_on", "off": "turn_off", "percentage": "set_percentage", "preset_mode": "set_preset_mode",
		"oscillate": "oscillate", "direction": "set_direction"},
	"vacuum": {"start": "start", "pause": "pause", "stop": "stop", "return_to_base": "return_to_base",
		"locate": "locate", "clean_spot": "clean_spot", "fan_speed": "set_fan_speed"},
	"alarm_control_panel": {"disarm": "alarm_disarm", "arm_home": "alarm_arm_home", "arm_away": "alarm_arm_away",
		"arm_night": "alarm_arm_night", "arm_vacation": "alarm_arm_vacation", "arm_custom_bypass": "alarm_arm_custom_bypass"},
	"humidifier": {"on": "turn_on", "off": "turn_off", "humidity": "set_humidity", "mode": "set_mode"},
	"water_heater": {"on": "turn_on", "off": "turn_off", "temperature": "set_temperature",
		"operation_mode": "set_operation_mode"},
	"update": {"install": "install", "skip": "skip"},
	"camera": {"snapshot": "snapshot"},
	# item: the uid or summary of the item, status: needs_action / completed
	"todo": {"add": "add_item", "update": "update_item"},
}

## Domains whose widgets send the new value itself as the state. The value is passed
## to the service in this field.
const VALUE_SERVICES = {
	"number": ["set_value", "value"],
	"input_number": ["set_value", "value"],
	"select": ["select_option", "option"],
	"input_select": ["select_option", "option"],
	"text": ["set_value", "value"],
	"input_text": ["set_value", "value"],
	"date": ["set_value", "date"],
	"time": ["set_value", "time"],
	"datetime": ["set_value", "datetime"],
}

func set_state(entity: String, state: Variant, attributes: Dictionary={}):
	var domain = entity.split(".")[0]
	var service := ""
	var service_data = attributes.duplicate()

	if VALUE_SERVICES.has(domain):
		service = VALUE_SERVICES[domain][0]
		service_data[VALUE_SERVICES[domain][1]] = state
	elif SERVICES.has(domain):
		service = SERVICES[domain].get(str(state), "")

	if service == "":
		push_warning("No Home Assistant service for %s -> %s" % [entity, state])
		return null

	return await connection.send_request_packet({
		"type": "call_service",
		"domain": domain,
		"service": service,
		"service_data": service_data,
		"target": {
			"entity_id": entity
		}
	})

func has_integration():
	return integration_handler.integration_exists

func update_room(room: String):
	var response = await connection.send_request_packet({
		"type": "immersive_home/update",
		"device_id": OS.get_unique_id(),
		"room": room
	})

	if response.status != Promise.Status.RESOLVED||response.payload.get("success") != true:
		push_warning("Could not update the room in Home Assistant: %s" % (response.payload.get("error") if response.payload is Dictionary else response.payload.reason))

## Sends the floor plan (see floor_plan.gd) to the integration, as a change on top of
## the floor plan at [param base_revision]. Returns {ok, revision, conflict}: the
## new revision if it was stored, conflict if the floor plan changed meanwhile.
## A negative [param base_revision] replaces it whatever changed, for integrations
## without revisions.
func update_floor_plan(floor_plan: Dictionary, base_revision: int=-1) -> Dictionary:
	var request = {
		"type": "immersive_home/floor_plan/update",
		"device_id": OS.get_unique_id(),
		"floor_plan": floor_plan,
	}

	if base_revision >= 0:
		request["base_revision"] = base_revision

	var response = await connection.send_request_packet(request)

	if response.status == Promise.Status.RESOLVED&&response.payload.get("success") == true:
		var result = response.payload.get("result")
		return {"ok": true, "revision": int(result.get("revision", 0)) if result is Dictionary else 0, "conflict": false}

	var error = response.payload.get("error") if response.payload is Dictionary else response.payload.reason
	var conflict = error is Dictionary&&error.get("code") == "conflict"

	if not conflict:
		push_warning("Could not update the floor plan in Home Assistant: %s" % error)

	return {"ok": false, "revision": 0, "conflict": conflict}

## Calls [param callback] with the floor plan stored in the integration,
## {floor_plan, device_id, updated_at, revision}, now and on every change. Returns
## a function that ends the subscription.
func subscribe_floor_plan(callback: Callable) -> Callable:
	return connection.send_subscribe_packet({
		"type": "immersive_home/floor_plan/subscribe"
	}, func(packet: Dictionary):
		if packet.get("type") == "event"&&packet.get("event") is Dictionary:
			callback.call(packet.event)
	)

## Calls [param callback] with where the tracked phones and watches are, see
## HomeApi.subscribe_tracking. Returns a function that ends the subscription.
func subscribe_tracking(callback: Callable) -> Callable:
	return connection.send_subscribe_packet({
		"type": "immersive_home/tracking/subscribe"
	}, func(packet: Dictionary):
		if packet.get("type") == "event"&&packet.get("event") is Dictionary:
			callback.call(packet.event)
	)

func get_voice_assistant():
	return assist_handler

func get_todo_items(entity_id: String):
	var response = await connection.send_request_packet({
		"type": "todo/item/list",
		"entity_id": entity_id,
	})

	if response.status != Promise.Status.RESOLVED||response.payload.get("success") != true:
		return []

	var result = response.payload.get("result")
	return result.get("items", []) if result is Dictionary else []

func get_history(entity_id, start, interval, end=null):
	return await history_handler.get_history(entity_id, start, interval, end)

func get_state_history(entity_ids: Array, start: String, end=null) -> Dictionary:
	return await history_handler.get_state_history(entity_ids, start, end)

## The forecast of a weather entity, [param type] "hourly" or "daily": [{datetime,
## condition, temperature, templow?, precipitation_probability?}], or [] when it has none.
func get_forecast(entity_id: String, type: String) -> Array:
	var response = await connection.send_request_packet({
		"type": "call_service",
		"domain": "weather",
		"service": "get_forecasts",
		"service_data": {"type": type},
		"target": {"entity_id": entity_id},
		"return_response": true,
	})
	if response.status == Promise.Status.RESOLVED and response.payload.get("success") == true:
		var result = response.payload.get("result")
		var forecasts = result.get("response", {}) if result is Dictionary else {}
		var forecast = forecasts.get(entity_id, {}).get("forecast") if forecasts is Dictionary else null
		if forecast is Array:
			return forecast
	# Before Home Assistant 2024.3 the forecast was an attribute
	var attributes = entities.get(entity_id, {}).get("attributes", {})
	var old = attributes.get("forecast") if attributes is Dictionary else null
	return old if old is Array else []

## Events of a calendar between [param start] and [param end] (ISO times), oldest
## first: [{summary, start, end, location?, description?}]. All-day events have dates
## ("2026-12-24") as start and end.
func get_calendar_events(entity_id: String, start: String, end: String) -> Array:
	var response = await connection.send_request_packet({
		"type": "call_service",
		"domain": "calendar",
		"service": "get_events",
		"service_data": {"start_date_time": start, "end_date_time": end},
		"target": {"entity_id": entity_id},
		"return_response": true,
	})
	if response.status != Promise.Status.RESOLVED or response.payload.get("success") != true:
		return []
	var result = response.payload.get("result")
	var calendars = result.get("response", {}) if result is Dictionary else {}
	var events = calendars.get(entity_id, {}).get("events") if calendars is Dictionary else null
	return events if events is Array else []

## Ids of all known entities in [param domains].
func get_entity_ids(domains: Array) -> Array:
	var result = entities.keys().filter(func(id): return domains.has(id.split(".")[0]))
	return result
