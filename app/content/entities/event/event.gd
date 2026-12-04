extends Entity
## event: what fired last ("Pressed", "Long press", "Rang") and how long ago, then a
## short history of the ones before it, so a ring you missed is still there. The state
## is the time of the last event, its type is in the attributes.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const CardEntities = preload ("../device_card/card_entities.gd")

const WIDTH = 0.24
const PAD = 0.014
const HISTORY = 4
const ROW_HEIGHT = 0.02
## How far back the history goes, in seconds.
const WINDOW = 3 * 86400
const FRESH_COLOR = Color(1.0, 0.78, 0.3)

# The "doorbell" glyph renders with MSDF artefacts in the icon font.
const ICONS = {"doorbell": "notifications", "button": "touch_app", "motion": "motion_sensor_active"}

var panel: Panel3D
var header_icon: Label3D
var name_label: Label3D
var last_label: Label3D
var ago_label: Label3D
## Per history row: [what, when]
var rows: Array = []

var state := "unknown"
## Fired events, newest first: [{type, time}]
var events: Array = []
var _tick := Timer.new()

func _ready():
	super()
	icon.value = "event"

	panel = UI.card(self, Vector2(WIDTH, 0.12))
	header_icon = UI.label(self, "event", 18, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 15, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	last_label = UI.label(self, "", 26, Vector3.ZERO)
	last_label.font = UI.CaptionFont
	ago_label = UI.label(self, "", 13, Vector3.ZERO)
	ago_label.modulate = UI.MUTED_COLOR
	for i in HISTORY:
		var what = UI.label(self, "", 12, Vector3.ZERO)
		what.modulate = Color(0.82, 0.83, 0.86)
		var when = UI.label(self, "", 12, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
		when.modulate = UI.MUTED_COLOR
		rows.append([what, when])

	# Keeps "just now" and "5 min ago" current
	_tick.wait_time = 15.0
	_tick.timeout.connect(_layout)
	add_child(_tick)
	_tick.start()

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

	_request_history()

## Shared with the device card, which says the same from afar
static func event_name(event_type) -> String:
	return CardEntities.event_name(event_type)

static func when_text(unix: int) -> String:
	return CardEntities.when_text(unix)

func set_state(state_info):
	if state_info == null:
		return
	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	var device_class = str(attributes.get("device_class", ""))
	icon.value = ICONS.get(device_class, "event")
	header_icon.text = icon.value
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - PAD * 2 - 0.026)

	var fired = UI.parse_timestamp(state)
	if fired >= 0 and attributes.get("event_type") != null and (events.is_empty() or events[0].time != fired):
		events.push_front({"type": attributes.event_type, "time": fired})
	_layout()

func _request_history():
	var start = Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system() - WINDOW)) + ".000Z"
	var history = await HomeApi.get_state_history([entity_id], start)
	var recorded = []
	for entry in history.get(entity_id, []):
		var fired = UI.parse_timestamp(entry.state)
		var type = UI.attributes_of(entry).get("event_type")
		if fired >= 0 and type != null:
			recorded.push_front({"type": type, "time": fired})
	if recorded.is_empty():
		return
	# Recorded ones plus any that fired since
	for event in events:
		if not recorded.any(func(other): return other.time == event.time):
			recorded.push_front(event)
	recorded.sort_custom(func(a, b): return a.time > b.time)
	events = recorded
	_layout()

func _layout():
	var left = -WIDTH / 2 + PAD
	var right = WIDTH / 2 - PAD
	var y = -PAD
	header_icon.position = Vector3(left + 0.009, y - 0.009, 0)
	name_label.position = Vector3(left + 0.024, y - 0.009, 0)
	y -= 0.028

	var now = Time.get_unix_time_from_system()
	if state == "unavailable":
		last_label.text = "Unavailable"
		last_label.modulate = UI.MUTED_COLOR
		ago_label.text = ""
	elif events.is_empty():
		last_label.text = "Nothing yet"
		last_label.modulate = UI.MUTED_COLOR
		ago_label.text = ""
	else:
		last_label.text = event_name(events[0].type)
		# Fresh for a minute, so a ring catches the eye
		last_label.modulate = FRESH_COLOR if now - events[0].time < 60 else UI.TEXT_COLOR
		ago_label.text = when_text(events[0].time)
	last_label.position = Vector3(left, y - 0.016, 0)
	ago_label.position = Vector3(left + UI.text_width(last_label.text, 26, UI.CaptionFont) + 0.008, y - 0.019, 0)
	y -= 0.038

	var older = events.slice(1, HISTORY + 1)
	if not older.is_empty():
		y -= 0.002
	for i in HISTORY:
		var shown = i < older.size()
		rows[i][0].visible = shown
		rows[i][1].visible = shown
		if not shown:
			continue
		rows[i][0].text = event_name(older[i].type)
		rows[i][1].text = when_text(older[i].time)
		rows[i][0].position = Vector3(left, y - ROW_HEIGHT / 2, 0)
		rows[i][1].position = Vector3(right, y - ROW_HEIGHT / 2, 0)
		y -= ROW_HEIGHT

	var height = -y + PAD - 0.004
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2)
