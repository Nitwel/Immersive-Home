extends Entity
## line_chart: the history of a numeric sensor on a card, in the sensor widget's look.
## The name and the time range to show (chips: 1 h, 24 h, 7 d, 30 d, 1 y) on top, the
## current reading large in the colour of what it measures with the range's lowest and
## highest beside it, then the chart with its values on the left and times beneath.
## Opened from a sensor's tile; any sensor with statistics in Home Assistant works.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const CardEntities = preload ("../device_card/card_entities.gd")
const SensorScript = preload ("../sensor/sensor.gd")

const WIDTH = 0.34
const PAD = 0.016
const CHART_HEIGHT = 0.12
## Room left of the chart for its values.
const AXIS_WIDTH = 0.036
const VALUE_SIZE = 36
const REFRESH = 300.0

const HOUR = 3600
const DAY = 24 * HOUR
## The ranges offered: seconds, chip text, Home Assistant statistics period, and how
## the times beneath the chart read.
const RANGES = [
	{"seconds": HOUR, "text": "1 h", "period": "5minute", "ticks": "clock"},
	{"seconds": DAY, "text": "24 h", "period": "5minute", "ticks": "clock"},
	{"seconds": 7 * DAY, "text": "7 d", "period": "hour", "ticks": "weekday"},
	{"seconds": 30 * DAY, "text": "30 d", "period": "hour", "ticks": "date"},
	{"seconds": 365 * DAY, "text": "1 y", "period": "day", "ticks": "month"},
]
## Saved before ranges were seconds: an index into RANGES.
const OLD_DURATIONS = [HOUR, DAY, 7 * DAY, 30 * DAY, 365 * DAY]

## The range shown, in seconds.
var duration := DAY

var panel: Panel3D
var name_label: Label3D
var value_label: Label3D
var unit_label: Label3D
var stats_label: Label3D
var message_label: Label3D
var chart: MeshInstance3D
var chart_dot: Panel3D
var axis_labels: Array = []
var time_labels: Array = []
var chips: Array = []

var state := "unknown"
var unit = null
var device_class = null
var title := ""
## Readings in the range, oldest first: Vector2(unix time, value)
var points: Array = []
var loading := true
var _refresh_timer: Timer
## Ignores an answer that arrives after the range changed again.
var _request_id := 0

func _ready():
	super()
	icon.value = "finance"
	title = entity_id

	panel = UI.card(self, Vector2(WIDTH, 0.2))
	name_label = UI.label(self, entity_id, 14, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	name_label.modulate = UI.MUTED_COLOR
	value_label = UI.label(self, "", VALUE_SIZE, Vector3.ZERO)
	value_label.font = UI.CaptionFont
	unit_label = UI.label(self, "", 16, Vector3.ZERO)
	unit_label.modulate = UI.MUTED_COLOR
	stats_label = UI.label(self, "", 11, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
	stats_label.modulate = UI.MUTED_COLOR
	message_label = UI.label(self, "", 12, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
	message_label.modulate = UI.MUTED_COLOR

	chart = UI.drawing(self)
	chart_dot = UI.glass(self, Vector2(0.008, 0.008))
	chart_dot.corner_radius = 0.004
	chart_dot.fill_border = Color(0, 0, 0, 0)
	chart_dot.material_override.render_priority = 12

	for i in 3:
		var label = UI.label(self, "", 10, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
		label.modulate = UI.MUTED_COLOR
		axis_labels.append(label)
	for i in 4:
		var alignment = HORIZONTAL_ALIGNMENT_LEFT if i == 0 else (HORIZONTAL_ALIGNMENT_RIGHT if i == 3 else HORIZONTAL_ALIGNMENT_CENTER)
		var label = UI.label(self, "", 10, Vector3.ZERO, alignment)
		label.modulate = UI.MUTED_COLOR
		time_labels.append(label)

	for range_info in RANGES:
		var chip = UI.chip(self, range_info.text, Vector3.ZERO, 12)
		var seconds: int = range_info.seconds
		chip.on_button_up.connect(func(): _select_range(seconds))
		chips.append(chip)

	_refresh_timer = Timer.new()
	_refresh_timer.wait_time = REFRESH
	_refresh_timer.timeout.connect(_request_history)
	add_child(_refresh_timer)

	_layout()

	if not HomeApi.has_connected():
		await HomeApi.on_connect

	_set_state(await HomeApi.get_state(entity_id))
	HomeApi.watch_state(entity_id, func(new_state): _set_state(new_state))

	_request_history()
	_refresh_timer.start()

func _set_state(state_info):
	if state_info == null:
		return
	state = str(state_info.get("state", "unknown"))
	var attributes = UI.attributes_of(state_info)
	device_class = attributes.get("device_class")
	if attributes.get("unit_of_measurement") != null:
		unit = str(attributes["unit_of_measurement"])
	title = UI.entity_name(entity_id, attributes)

	# Held until now: the chart ends at the current reading
	if state.is_valid_float() and not loading:
		var value = float(state)
		if points.is_empty() or points[-1].y != value:
			points.append(Vector2(Time.get_unix_time_from_system(), value))
	_layout()

func _select_range(seconds: int):
	if seconds == duration:
		return
	duration = seconds
	_request_history()
	if App.house != null:
		App.house.save_all_entities()

func _range_info() -> Dictionary:
	for range_info in RANGES:
		if range_info.seconds == duration:
			return range_info
	return RANGES[1]

func _request_history():
	if not HomeApi.has_connected():
		return
	_request_id += 1
	var request = _request_id
	loading = true
	_layout()

	var readings = await fetch_readings(entity_id, duration, _range_info().period)
	if request != _request_id or not is_inside_tree():
		return
	if state.is_valid_float():
		readings.append(Vector2(Time.get_unix_time_from_system(), float(state)))
	points = readings
	loading = false
	_layout()

## The readings of a numeric sensor over the last [param window] seconds, oldest first:
## [Vector2(unix time, value)]. Statistics of [param period] where Home Assistant keeps
## them, the recorded states otherwise.
static func fetch_readings(id: String, window: float, period: String) -> Array:
	var readings = []
	if not HomeApi.has_connected():
		return readings
	var start = Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system() - window)) + ".000Z"
	var result = await HomeApi.get_history(id, start, period)
	if result != null and not result.get("data", []).is_empty():
		for point in result.data:
			var mean = point.get("mean", point.get("state"))
			if mean != null:
				# Statistics are in milliseconds; the middle of each period
				readings.append(Vector2((float(point.start) + float(point.end)) / 2000.0, float(mean)))
	else:
		var history = await HomeApi.get_state_history([id], start)
		for entry in history.get(id, []):
			if str(entry.state).is_valid_float():
				readings.append(Vector2(float(entry.time), float(entry.state)))
	return readings

## Lowest and highest reading in the range.
func _stats() -> Dictionary:
	var since = Time.get_unix_time_from_system() - duration
	var low = INF
	var high = -INF
	for p in points:
		if p.x >= since:
			low = minf(low, p.y)
			high = maxf(high, p.y)
	return {"low": low, "high": high}

func _unit_short() -> String:
	if unit == null:
		return ""
	return "°" if unit in ["°C", "°F"] else " " + unit

func _layout():
	if panel == null:
		return
	var left = -WIDTH / 2 + PAD
	var right = WIDTH / 2 - PAD
	var numeric = state.is_valid_float()
	var y = -PAD

	# Header: the name, and the ranges on the right
	var chips_width = 0.0
	for chip in chips:
		chips_width += chip.size.x + 0.004
	var x = right - chips_width + 0.004
	for i in chips.size():
		var chip: Button3D = chips[i]
		chip.position = Vector3(x + chip.size.x / 2, y - 0.012, 0)
		x += chip.size.x + 0.004
		UI.set_chip(chip, RANGES[i].seconds == duration, CardEntities.sensor_color(device_class))
	UI.fit_label(name_label, title, right - left - chips_width - 0.008)
	name_label.position = Vector3(left, y - 0.012, 0)
	y -= 0.032

	# The reading, large, and the range's lowest and highest
	var value_height = VALUE_SIZE * 0.0011
	var stats = _stats()
	var has_chart = numeric and points.size() >= 2 and stats.low <= stats.high
	if numeric:
		var value = float(state)
		value_label.font_size = VALUE_SIZE
		value_label.text = state if state.is_valid_int() else CardEntities._trim_float(value)
		value_label.modulate = CardEntities.sensor_color(device_class)
	else:
		# Words don't fit at the size of a number
		value_label.font_size = 22
		UI.fit_label(value_label, state.capitalize() if UI.is_unavailable(state) else state, right - left)
		value_label.modulate = UI.MUTED_COLOR
	value_label.position = Vector3(left, y - value_height / 2, 0)
	var value_width = UI.text_width(value_label.text, value_label.font_size, UI.CaptionFont)
	unit_label.text = unit if unit != null and numeric else ""
	unit_label.position = Vector3(left + value_width + 0.004, y - value_height / 2 - 0.006, 0)
	stats_label.text = "min %s   max %s" % [SensorScript._number(stats.low) + _unit_short(), SensorScript._number(stats.high) + _unit_short()] if has_chart else ""
	stats_label.position = Vector3(right, y - value_height / 2 - 0.006, 0)
	y -= value_height + 0.012

	# The chart, its values on the left and its times beneath
	var area = Rect2(left + AXIS_WIDTH, y - CHART_HEIGHT, right - left - AXIS_WIDTH, CHART_HEIGHT)
	_draw_chart(area, stats, has_chart)
	y -= CHART_HEIGHT + 0.006
	_place_times(area, y - 0.007, has_chart)
	y -= 0.018

	message_label.visible = not has_chart
	message_label.text = "Loading…" if loading else ("No history to show" if numeric or UI.is_unavailable(state) else "Not a number, nothing to chart")
	message_label.position = Vector3(area.get_center().x, area.get_center().y, 0.001)

	var height = -y + PAD
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2)

## The chart's value range: the readings with some room above and below, a flat line
## in the middle rather than on the floor.
static func value_range(low: float, high: float) -> Vector2:
	if high - low < 0.001:
		return Vector2(low - 1.0, high + 1.0)
	var margin = (high - low) * 0.12
	return Vector2(low - margin, high + margin)

func _draw_chart(area: Rect2, stats: Dictionary, has_chart: bool):
	UI.clear_drawing(chart)
	chart_dot.visible = has_chart
	for label in axis_labels:
		label.visible = has_chart

	# Three faint lines across: at the lowest, the middle and the highest reading
	var span = value_range(stats.low, stats.high) if has_chart else Vector2(0, 1)
	var levels = [stats.low, (stats.low + stats.high) / 2.0, stats.high] if has_chart else [0.1, 0.5, 0.9]
	var grid = []
	for i in levels.size():
		var line_y = remap(levels[i], span.x, span.y, area.position.y, area.end.y)
		grid.append(Rect2(area.position.x, line_y, area.size.x, 0.0006))
		if has_chart:
			axis_labels[i].text = SensorScript._number(levels[i])
			axis_labels[i].position = Vector3(area.position.x - 0.005, line_y, 0)
	UI.draw_rects(chart, grid, Color(1, 1, 1, 0.07))
	if not has_chart:
		return

	var now = Time.get_unix_time_from_system()
	var line = PackedVector2Array()
	for p in points:
		if p.x < now - duration:
			continue
		line.append(Vector2(remap(p.x, now - duration, now, area.position.x, area.end.x), remap(p.y, span.x, span.y, area.position.y, area.end.y)))
	if line.is_empty():
		return
	# Held until now
	if line[-1].x < area.end.x:
		line.append(Vector2(area.end.x, line[-1].y))
	var color = CardEntities.sensor_color(device_class)
	UI.draw_line(chart, line, 0.0018, color, area.position.y)
	chart_dot.position = Vector3(line[-1].x, line[-1].y, 0.0004)
	chart_dot.fill = color

func _place_times(area: Rect2, at_y: float, shown: bool):
	var now = Time.get_unix_time_from_system()
	for i in time_labels.size():
		var label: Label3D = time_labels[i]
		label.visible = shown
		var fraction = i / float(time_labels.size() - 1)
		label.text = "now" if i == time_labels.size() - 1 else tick_text(now - duration * (1.0 - fraction), _range_info().ticks)
		label.position = Vector3(area.position.x + area.size.x * fraction, at_y, 0)

## A time beneath the chart: "14:00", "Mon", "21 Nov" or "Nov".
static func tick_text(unix: float, style: String) -> String:
	var d = Time.get_datetime_dict_from_unix_time(int(unix) + UI.utc_offset())
	match style:
		"weekday":
			return UI.WEEKDAYS[d.weekday]
		"date":
			return "%d %s" % [d.day, UI.MONTHS[d.month - 1]]
		"month":
			return UI.MONTHS[d.month - 1]
	return "%02d:%02d" % [d.hour, d.minute]

func get_interface():
	return "line_chart"

func get_options():
	return {"duration": duration}

func set_options(options):
	if typeof(options) != TYPE_DICTIONARY or not options.has("duration"):
		return
	var value = int(options["duration"])
	# Saved as an index into the ranges by earlier versions
	if value >= 0 and value < OLD_DURATIONS.size():
		value = OLD_DURATIONS[value]
	var known = RANGES.any(func(range_info): return range_info.seconds == value)
	duration = value if known else DAY
	if is_node_ready() and HomeApi.has_connected():
		_request_history()
	_layout()
