extends Entity
## date / time / datetime: the value split into fields (day, month, year, hour,
## minute), each a drum you flick up or down. Changes are sent once the user stops.
##
## Internally the value is kept as "wall clock" seconds: local time expressed as if
## it were UTC, so Time's dict helpers can be used without time zone math. For the
## time domain it is the seconds since midnight. datetime states are UTC in Home
## Assistant and get converted to local time for display.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const DrumScript = preload ("res://content/ui/components/drum/drum.gd")

const SEND_DELAY = 0.8
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
const DAY = 86400

## [field, drum width, separator drawn after it]
const LAYOUTS = {
	"date": [["day", 0.036, ""], ["month", 0.056, ""], ["year", 0.066, ""]],
	"time": [["hour", 0.04, ":"], ["minute", 0.04, ""]],
	"datetime": [["day", 0.036, ""], ["month", 0.056, ""], ["year", 0.066, ""], ["hour", 0.04, ":"], ["minute", 0.04, ""]],
}
const PAD = 0.014
## Height of a drum's row; a drum is three rows high
const ROW = 0.032
const GAP = 0.005
const SEPARATOR = 0.012
## Between the year and the hour in datetime mode
const DATE_TIME_GAP = 0.016
const WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

var mode := "date"
var name_label: Label3D
var relation_label: Label3D
var drums := {}
var send_timer := Timer.new()

## Wall clock seconds, or null when the state is unknown/unavailable.
var value = null
var available = false

func _ready():
	super()
	mode = entity_id.split(".")[0]
	if not LAYOUTS.has(mode):
		mode = "datetime"
	icon.value = {"date": "calendar_today", "time": "schedule", "datetime": "event"}[mode]

	_build()

	send_timer.one_shot = true
	send_timer.wait_time = SEND_DELAY
	send_timer.timeout.connect(_send)
	add_child(send_timer)

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

## A drum per field, like the wheels of a combination lock: flick it up or down, or
## tap a faded neighbour. The name on top and how far away the value is beneath.
func _build():
	var layout = LAYOUTS[mode]
	var content_width = 0.0
	for i in layout.size():
		content_width += layout[i][1] + (SEPARATOR if layout[i][2] != "" else (GAP if i < layout.size() - 1 else 0.0))
	if mode == "datetime":
		content_width += DATE_TIME_GAP
	var width = maxf(content_width + PAD * 2, 0.2)
	var height = PAD * 2 + 0.026 + ROW * 3 + 0.008 + 0.018
	var top = height / 2

	UI.card(self, Vector2(width, height))
	name_label = UI.label(self, entity_id, 14, Vector3(-width / 2 + PAD, top - PAD - 0.009, 0))
	name_label.font = UI.CaptionFont
	relation_label = UI.label(self, "", 11, Vector3(0, -top + PAD + 0.007, 0), HORIZONTAL_ALIGNMENT_CENTER)
	relation_label.modulate = UI.MUTED_COLOR

	var drum_y = top - PAD - 0.026 - ROW * 1.5
	var x = -content_width / 2
	for i in layout.size():
		var field = layout[i][0]
		var column = layout[i][1]
		var drum = DrumScript.new()
		drum.width = column
		drum.row = ROW
		drum.position = Vector3(x + column / 2, drum_y, 0.0005)
		add_child(drum)
		drum.stepped.connect(func(direction): _step(field, direction))
		drums[field] = drum

		x += column
		if layout[i][2] != "":
			var separator = UI.label(self, layout[i][2], 24, Vector3(x + SEPARATOR / 2, drum_y, 0), HORIZONTAL_ALIGNMENT_CENTER)
			separator.font = UI.CaptionFont
			separator.modulate = UI.MUTED_COLOR
			x += SEPARATOR
		elif i < layout.size() - 1:
			x += GAP
		if field == "year" and mode == "datetime":
			x += DATE_TIME_GAP
func set_state(state_info):
	if state_info == null:
		return

	var state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)

	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), 0.2 - PAD * 2)
	# "unknown" means never set: still editable (the first press starts from now).
	available = state != "unavailable"
	for field in drums:
		drums[field].disabled = not available

	# Keep the value the user is still adjusting.
	if send_timer.is_stopped():
		value = _parse(state) if not UI.is_unavailable(state) else null
	_update_labels()

func _update_labels():
	if value == null:
		for field in drums:
			drums[field].show_values("", "–", "")
		relation_label.text = "Not set" if available else "Unavailable"
		return

	for field in drums:
		drums[field].show_values(_field_text(field, _shifted(value, field, -1)),
			_field_text(field, value), _field_text(field, _shifted(value, field, 1)))
	relation_label.text = _relation()

func _field_text(field: String, at: int) -> String:
	var d = Time.get_datetime_dict_from_unix_time(at)
	match field:
		"day": return "%02d" % d.day
		"month": return MONTHS[d.month - 1]
		"year": return str(d.year)
		"hour": return "%02d" % d.hour
		_: return "%02d" % d.minute
## How far away the value is: "Saturday · in 99 days", "in 6 h 12 min", "3 days ago".
func _relation() -> String:
	var now = _now_wall_clock()
	if mode == "time":
		var ahead = posmod(value - posmod(now, DAY), DAY)
		return "now" if ahead < 60 else "in " + UI.format_duration(ahead)
	var d = Time.get_datetime_dict_from_unix_time(value)
	var days = floori(value / float(DAY)) - floori(now / float(DAY))
	var when: String
	match days:
		0: when = "today"
		1: when = "tomorrow"
		-1: when = "yesterday"
		_: when = ("in %d days" % days) if days > 0 else ("%d days ago" % -days)
	if mode == "datetime" and absi(days) <= 1:
		var delta = value - now
		when = ("in " + UI.format_duration(delta)) if delta > 0 else (UI.format_duration(-delta) + " ago")
	return "%s · %s" % [WEEKDAYS[d.weekday], when]
func _step(field: String, direction: int):
	if not available:
		return
	if value == null:
		value = _now_wall_clock()
		if mode == "time":
			value = posmod(value, DAY)
		elif mode == "date":
			value -= posmod(value, DAY)
	value = _shifted(value, field, direction)
	_update_labels()
	send_timer.start()

## [param from] with one field moved a step. A time wraps, 23:59 + 1 minute is 00:00,
## instead of changing the day.
func _shifted(from: int, field: String, direction: int) -> int:
	var to = from
	match field:
		"minute": to += 60 * direction
		"hour": to += 3600 * direction
		"day": to += DAY * direction
		"month", "year":
			var d = Time.get_datetime_dict_from_unix_time(from)
			if field == "month":
				var month = d.month - 1 + direction
				d.year += floori(month / 12.0)
				d.month = posmod(month, 12) + 1
			else:
				d.year += direction
			d.day = min(d.day, _days_in_month(d.year, d.month))
			to = Time.get_unix_time_from_datetime_dict(d)
	return posmod(to, DAY) if mode == "time" else to
func _send():
	if value == null:
		return

	match mode:
		"date":
			HomeApi.set_state(entity_id, Time.get_date_string_from_unix_time(value))
		"time":
			HomeApi.set_state(entity_id, Time.get_time_string_from_unix_time(value))
		"datetime":
			var utc = value - _utc_offset()
			HomeApi.set_state(entity_id, Time.get_datetime_string_from_unix_time(utc) + "+00:00")

## Parses a date ("2024-01-31"), time ("14:30:00") or datetime
## ("2024-01-31T13:30:00+00:00") state into wall clock seconds, or null.
func _parse(state: String):
	match mode:
		"date":
			return _parse_date(state)
		"time":
			return _parse_time(state)
		_:
			var parts = state.replace(" ", "T").split("T")
			if parts.size() != 2:
				return null
			var date = _parse_date(parts[0])
			var time_text = parts[1]
			var offset = 0
			# Split off "+01:00", "-05:00" or "Z"
			if time_text.ends_with("Z"):
				time_text = time_text.trim_suffix("Z")
			else:
				for tz_sign in ["+", "-"]:
					var at = time_text.rfind(tz_sign)
					if at > 0:
						var tz = _parse_time(time_text.substr(at + 1))
						if tz != null:
							offset = tz * (1 if tz_sign == "+" else -1)
						time_text = time_text.substr(0, at)
						break
			var time = _parse_time(time_text)
			if date == null or time == null:
				return null
			return date + time - offset + _utc_offset()

static func _parse_date(text: String):
	var parts = text.split("-")
	if parts.size() != 3 or not (parts[0].is_valid_int() and parts[1].is_valid_int() and parts[2].is_valid_int()):
		return null
	return Time.get_unix_time_from_datetime_dict({"year": int(parts[0]), "month": int(parts[1]), "day": int(parts[2]), "hour": 0, "minute": 0, "second": 0})

static func _parse_time(text: String):
	var parts = text.split(":")
	if parts.size() < 2:
		return null
	var seconds = 0
	for i in range(min(parts.size(), 3)):
		var part = parts[i].split(".")[0] # drop fractional seconds
		if not part.is_valid_int():
			return null
		seconds += int(part) * [3600, 60, 1][i]
	return seconds

static func _days_in_month(year: int, month: int) -> int:
	if month == 2:
		return 29 if (year % 4 == 0 and year % 100 != 0) or year % 400 == 0 else 28
	return 30 if month in [4, 6, 9, 11] else 31

## Seconds to add to UTC to get local time (the system's current offset).
static func _utc_offset() -> int:
	return int(Time.get_time_zone_from_system().bias) * 60

static func _now_wall_clock() -> int:
	return int(Time.get_unix_time_from_system()) + _utc_offset()
