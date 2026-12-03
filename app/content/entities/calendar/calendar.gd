extends Entity
## calendar: an agenda of what's left of today and what's on tomorrow. Each event is a
## time block in the calendar's colour: "Now" while it runs, its start time, or "All
## day", with its title and until when or where. The events come from the
## calendar.get_events service; without it, the one event Home Assistant puts into the
## calendar's attributes.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

const WIDTH = 0.28
const PAD = 0.014
const ROWS = 5
const ROW_HEIGHT = 0.036
const TIME_WIDTH = 0.052
const DAY_CAPTION = 0.02
## How often the agenda is fetched again, in seconds.
const REFRESH = 300.0
const NOW_COLOR = Color(1.0, 0.62, 0.36)
## Colours a calendar gets, picked by its id
const PALETTE = [Color(0.42, 0.71, 1.0), Color(0.45, 0.85, 0.55), Color(1.0, 0.62, 0.36),
	Color(0.71, 0.61, 1.0), Color(1.0, 0.82, 0.34), Color(0.35, 0.82, 0.91)]

var panel: Panel3D
var header_icon: Label3D
var name_label: Label3D
var empty_label: Label3D
var day_captions: Array = []
## Per row: {time, bar, title, detail}
var rows: Array = []

var state := "unknown"
var attributes := {}
var events: Array = []
var _refresh := Timer.new()

func _ready():
	super()
	icon.value = "calendar_month"

	panel = UI.card(self, Vector2(WIDTH, 0.12))
	header_icon = UI.label(self, "calendar_month", 18, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 15, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	empty_label = UI.label(self, "Nothing planned", 13, Vector3.ZERO)
	empty_label.modulate = UI.MUTED_COLOR
	for i in 2:
		day_captions.append(UI.caption(self, "", Vector3.ZERO))
	for i in ROWS:
		var time = UI.label(self, "", 12, Vector3.ZERO)
		time.font = UI.CaptionFont
		var bar = UI.glass(self, Vector2(0.004, ROW_HEIGHT - 0.008))
		bar.corner_radius = 0.002
		bar.fill_border = Color(0, 0, 0, 0)
		bar.material_override.render_priority = 2
		var title = UI.label(self, "", 13, Vector3.ZERO)
		var detail = UI.label(self, "", 11, Vector3.ZERO)
		detail.modulate = UI.MUTED_COLOR
		rows.append({"time": time, "bar": bar, "title": title, "detail": detail})

	_refresh.wait_time = REFRESH
	_refresh.timeout.connect(_request_events)
	add_child(_refresh)
	_refresh.start()

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
		_request_events()
	)

	_request_events()

static func calendar_color(id: String) -> Color:
	return PALETTE[absi(hash(id)) % PALETTE.size()]

func set_state(state_info):
	if state_info == null:
		return
	state = str(state_info["state"])
	attributes = UI.attributes_of(state_info)
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - PAD * 2 - 0.026)
	if events.is_empty():
		events = _attribute_event(attributes)
	_layout()

## The event in the attributes (running or next), in the get_events shape.
static func _attribute_event(attrs: Dictionary) -> Array:
	if attrs.get("message") == null or str(attrs.message) == "":
		return []
	var start = str(attrs.get("start_time", ""))
	var end = str(attrs.get("end_time", ""))
	if attrs.get("all_day") == true:
		start = start.substr(0, 10)
		end = end.substr(0, 10)
	return [{"summary": attrs.message, "start": start, "end": end, "location": attrs.get("location", "")}]

## Today's and tomorrow's events still to come, each with unix "from" and "to" and
## "all_day", ordered by start; all-day ones first within a day.
static func upcoming(list: Array, now: float) -> Array:
	var result = []
	for event in list:
		var start_text = str(event.get("start", ""))
		var from = UI.parse_timestamp(start_text)
		var to = UI.parse_timestamp(event.get("end"))
		if from < 0:
			continue
		if to < from:
			to = from + 3600
		if to <= now:
			continue
		var copy = event.duplicate()
		copy.from = from
		copy.to = to
		copy.all_day = start_text.length() == 10
		result.append(copy)
	result.sort_custom(func(a, b):
		var day_a = UI.format_day(maxi(a.from, int(now)))
		var day_b = UI.format_day(maxi(b.from, int(now)))
		if day_a != day_b:
			return a.from < b.from
		if a.all_day != b.all_day:
			return a.all_day
		return a.from < b.from
	)
	return result

## The range to ask for: from the start of today to the end of tomorrow, ISO.
static func agenda_range(now: float) -> Array:
	var offset = UI.utc_offset()
	var midnight = floorf((now + offset) / 86400.0) * 86400.0 - offset
	return [Time.get_datetime_string_from_unix_time(int(midnight)) + "Z", Time.get_datetime_string_from_unix_time(int(midnight + 2 * 86400)) + "Z"]

func _request_events():
	if UI.is_unavailable(state):
		return
	var range_iso = agenda_range(Time.get_unix_time_from_system())
	var fetched = await HomeApi.get_calendar_events(entity_id, range_iso[0], range_iso[1])
	events = fetched if not fetched.is_empty() else _attribute_event(attributes)
	_layout()

func _layout():
	var left = -WIDTH / 2 + PAD
	var y = -PAD
	header_icon.position = Vector3(left + 0.009, y - 0.009, 0)
	name_label.position = Vector3(left + 0.024, y - 0.009, 0)
	y -= 0.028

	var now = Time.get_unix_time_from_system()
	var shown = upcoming(events, now).slice(0, ROWS) if not UI.is_unavailable(state) else []
	empty_label.visible = shown.is_empty()
	empty_label.text = state.capitalize() if UI.is_unavailable(state) else "Nothing planned today or tomorrow"
	if shown.is_empty():
		empty_label.position = Vector3(left, y - 0.01, 0)
		y -= 0.024

	var color = calendar_color(entity_id)
	var day := ""
	var caption_index = 0
	for caption in day_captions:
		caption.visible = false
	for i in ROWS:
		var row = rows[i]
		var has_row = i < shown.size()
		for node in row.values():
			node.visible = has_row
		if not has_row:
			continue
		var event = shown[i]
		var event_day = UI.format_day(maxi(event.from, int(now)))
		if event_day != day and caption_index < day_captions.size():
			day = event_day
			var caption = day_captions[caption_index]
			caption.text = day.to_upper()
			caption.visible = true
			caption.position = Vector3(left, y - 0.008, 0)
			caption_index += 1
			y -= DAY_CAPTION
		var running = event.from <= now and not event.all_day
		var cy = y - ROW_HEIGHT / 2
		row.time.text = "All day" if event.all_day else ("Now" if running else UI.format_clock(event.from))
		row.time.modulate = NOW_COLOR if running else (UI.MUTED_COLOR if event.all_day else UI.TEXT_COLOR)
		row.time.font_size = 11 if event.all_day else 12
		row.time.position = Vector3(left, cy + 0.006, 0)
		row.bar.fill = color
		row.bar.position = Vector3(left + TIME_WIDTH, cy, 0.0005)
		var text_left = left + TIME_WIDTH + 0.01
		UI.fit_label(row.title, str(event.get("summary", "")), WIDTH / 2 - PAD - text_left)
		row.title.position = Vector3(text_left, cy + 0.006, 0)
		var details = []
		if running:
			details.append("until " + UI.format_clock(event.to))
		elif not event.all_day and UI.format_day(event.to) == UI.format_day(event.from):
			details.append("to " + UI.format_clock(event.to))
		if str(event.get("location", "")) != "":
			details.append(str(event.location))
		UI.fit_label(row.detail, " · ".join(details), WIDTH / 2 - PAD - text_left)
		row.detail.position = Vector3(text_left, cy - 0.009, 0)
		y -= ROW_HEIGHT

	var height = -y + PAD - 0.002
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2)
