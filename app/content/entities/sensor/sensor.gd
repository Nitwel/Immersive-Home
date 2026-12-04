extends Entity
## sensor: a tile with the reading, large and in the colour of what it measures, the
## unit small beside it and how it changed in the last hour; below, the last 12 hours
## as a chart with their lowest and highest value. A key opens the full line chart.
## Text sensors show their text and since when.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const CardEntities = preload ("../device_card/card_entities.gd")

const WIDTH = 0.24
const PAD = 0.016
const CHART_HEIGHT = 0.056
const VALUE_SIZE = 40
## How far back the chart goes, in seconds.
const WINDOW = 12 * 3600
## How often the history is fetched again, in seconds.
const REFRESH = 600.0

var panel: Panel3D
var name_label: Label3D
var value_label: Label3D
var unit_label: Label3D
var change_label: Label3D
var chart: MeshInstance3D
var chart_dot: Panel3D
var min_label: Label3D
var span_label: Label3D
var max_label: Label3D
var chart_button: Button3D

var sensor_data = {}
var unit = null
var is_text = true
var state := "unknown"
var device_class = null
## The chart's readings, oldest first: Vector2(unix time, value)
var points: Array = []
var _refresh_timer: Timer

func _ready():
	super()

	icon.value = "sensors"

	panel = UI.card(self, Vector2(WIDTH, 0.15))
	name_label = UI.label(self, entity_id, 14, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	name_label.modulate = UI.MUTED_COLOR
	value_label = UI.label(self, "", VALUE_SIZE, Vector3.ZERO)
	value_label.font = UI.CaptionFont
	unit_label = UI.label(self, "", 16, Vector3.ZERO)
	unit_label.modulate = UI.MUTED_COLOR
	change_label = UI.label(self, "", 11, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
	change_label.modulate = UI.MUTED_COLOR
	chart = UI.drawing(self)
	chart_dot = UI.glass(self, Vector2(0.008, 0.008))
	chart_dot.corner_radius = 0.004
	chart_dot.fill_border = Color(0, 0, 0, 0)
	chart_dot.material_override.render_priority = 12
	min_label = UI.label(self, "", 10, Vector3.ZERO)
	span_label = UI.label(self, "last 12 h", 10, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
	max_label = UI.label(self, "", 10, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
	for node in [min_label, span_label, max_label]:
		node.modulate = UI.MUTED_COLOR

	chart_button = UI.icon_button(self, "open_in_full", Vector3.ZERO, 0.026)
	chart_button.on_button_up.connect(_open_chart)

	_refresh_timer = Timer.new()
	_refresh_timer.wait_time = REFRESH
	_refresh_timer.timeout.connect(_request_history)
	add_child(_refresh_timer)

	set_text(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_text(new_state)
	)

	_request_history()
	_refresh_timer.start()

func set_text(state_info):
	if state_info == null:
		return

	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	device_class = attributes.get("device_class")
	var was_text = is_text
	is_text = not state.is_valid_float()
	var unavailable = UI.is_unavailable(state)
	unit = null
	if attributes.get("unit_of_measurement") != null:
		unit = str(attributes["unit_of_measurement"])

	if device_class != null:
		sensor_data[device_class] = state

	if not is_text:
		var value = float(state)
		var now = Time.get_unix_time_from_system()
		if points.is_empty() or points[-1].y != value:
			points.append(Vector2(now, value))
		value_label.text = state if state.is_valid_int() else CardEntities._trim_float(value)
		value_label.font_size = VALUE_SIZE
		value_label.modulate = CardEntities.sensor_color(device_class)
		unit_label.text = unit if unit != null else ""
		if was_text and is_inside_tree():
			_request_history()
	elif unavailable:
		value_label.text = state.capitalize()
		value_label.font_size = 22
		value_label.modulate = UI.MUTED_COLOR
		unit_label.text = ""
		change_label.text = ""
	else:
		var since = UI.last_changed(state_info)
		value_label.text = _timestamp_text(state) if device_class == "timestamp" else state
		value_label.font_size = 22
		value_label.modulate = UI.TEXT_COLOR
		unit_label.text = ""
		change_label.text = "since " + UI.format_clock(int(since)) if since > 0 else ""

	_layout(UI.entity_name(entity_id, attributes))

## A timestamp sensor's time, like "in 3 h" or "12 min ago".
static func _timestamp_text(value: String) -> String:
	var unix = UI.parse_timestamp(value)
	return UI.format_relative(unix) if unix >= 0 else value

func _request_history():
	if is_text:
		return
	var readings = await fetch_readings(entity_id, WINDOW)
	if state.is_valid_float():
		readings.append(Vector2(Time.get_unix_time_from_system(), float(state)))
	points = readings
	_layout(name_label.text)

## The readings of a numeric sensor over the last [param window] seconds, oldest first:
## [Vector2(unix time, value)]. 5-minute statistics where Home Assistant keeps them,
## the recorded states otherwise.
static func fetch_readings(id: String, window: float) -> Array:
	var readings = []
	if not HomeApi.has_connected():
		return readings
	var start = Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system() - window)) + ".000Z"
	var result = await HomeApi.get_history(id, start, "5minute")
	if result != null and not result.get("data", []).is_empty():
		for point in result.data:
			var mean = point.get("mean", point.get("state"))
			if mean != null:
				# Statistics are in milliseconds; the middle of each 5 minutes
				readings.append(Vector2((float(point.start) + float(point.end)) / 2000.0, float(mean)))
	else:
		var history = await HomeApi.get_state_history([id], start)
		for entry in history.get(id, []):
			if str(entry.state).is_valid_float():
				readings.append(Vector2(float(entry.time), float(entry.state)))
	return readings

## "↑ 0.6 in 1 h", "steady for 1 h", or "" without a reading an hour back.
static func change_text(readings: Array, current: float) -> String:
	var now = Time.get_unix_time_from_system()
	var hour_ago = null
	for p in readings:
		if p.x <= now - 3600:
			hour_ago = p.y
	if hour_ago == null and not readings.is_empty() and readings[0].x <= now - 1800:
		hour_ago = readings[0].y
	if hour_ago == null:
		return ""
	var change = current - hour_ago
	if absf(change) < 0.05:
		return "steady for 1 h"
	return "%s %s in 1 h" % ["↑" if change > 0 else "↓", _number(absf(change))]
## Lowest and highest reading in the window.
func _stats() -> Dictionary:
	var now = Time.get_unix_time_from_system()
	var low = INF
	var high = -INF
	for p in points:
		if p.x >= now - WINDOW:
			low = minf(low, p.y)
			high = maxf(high, p.y)
	return {"low": low, "high": high}

## One decimal below 100 ("19.7", "0.6"), none above ("1240").
static func _number(value: float) -> String:
	return str(roundi(value)) if absf(value) >= 100 else "%.1f" % value

func _unit_short() -> String:
	if unit == null:
		return ""
	return "°" if unit in ["°C", "°F"] else " " + unit

func _layout(title: String):
	var left = -WIDTH / 2 + PAD
	var right = WIDTH / 2 - PAD
	var numeric = not is_text
	var has_chart = numeric and points.size() >= 2

	var y = -PAD
	UI.set_shown(chart_button, numeric)
	UI.fit_label(name_label, title, WIDTH - PAD * 2 - (0.034 if numeric else 0.0))
	name_label.position = Vector3(left, y - 0.009, 0)
	chart_button.position = Vector3(right - 0.013, y - 0.009, 0)
	y -= 0.026

	if numeric:
		var value_height = VALUE_SIZE * 0.0011
		value_label.position = Vector3(left, y - value_height / 2, 0)
		var value_width = UI.text_width(value_label.text, VALUE_SIZE, UI.CaptionFont)
		unit_label.position = Vector3(left + value_width + 0.004, y - value_height / 2 - 0.006, 0)
		var stats = _stats()
		change_label.text = change_text(points, float(state))
		change_label.position = Vector3(right, y - value_height / 2 - 0.006, 0)
		y -= value_height + 0.008
		_draw_chart(Rect2(left, y - CHART_HEIGHT, right - left, CHART_HEIGHT), stats)
		if has_chart:
			y -= CHART_HEIGHT + 0.006
			min_label.text = "min " + _number(stats.low) + _unit_short()
			max_label.text = "max " + _number(stats.high) + _unit_short()
			for node in [min_label, span_label, max_label]:
				node.position.y = y - 0.007
			min_label.position.x = left
			span_label.position.x = 0
			max_label.position.x = right
			y -= 0.016
	else:
		UI.wrap(value_label, WIDTH - PAD * 2)
		var lines = ceili(UI.text_width(value_label.text, value_label.font_size, UI.CaptionFont) / (WIDTH - PAD * 2))
		var text_height = 0.006 + clampi(lines, 1, 3) * value_label.font_size * 0.00125
		value_label.position = Vector3(left, y - text_height / 2, 0)
		y -= text_height
		change_label.position = Vector3(right, y - 0.006, 0)
		y -= 0.014 if change_label.text != "" else 0.0

	if numeric:
		value_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	for node in [min_label, span_label, max_label, chart_dot]:
		node.visible = has_chart
	chart.visible = has_chart
	unit_label.visible = numeric

	var height = -y + PAD
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2)

func _draw_chart(area: Rect2, stats: Dictionary):
	UI.clear_drawing(chart)
	if points.size() < 2:
		return
	var now = Time.get_unix_time_from_system()
	var low: float = stats.low
	var high: float = stats.high
	# A flat line sits in the middle rather than on the floor
	if high - low < 0.001:
		low -= 1.0
		high += 1.0
	var margin = (high - low) * 0.12
	low -= margin
	high += margin

	var line = PackedVector2Array()
	for p in points:
		if p.x < now - WINDOW:
			continue
		line.append(Vector2(remap(p.x, now - WINDOW, now, area.position.x, area.end.x), remap(p.y, low, high, area.position.y, area.end.y)))
	# Held until now
	if not line.is_empty() and line[-1].x < area.end.x:
		line.append(Vector2(area.end.x, line[-1].y))
	var color = CardEntities.sensor_color(device_class)
	UI.draw_rects(chart, [Rect2(area.position.x, area.position.y, area.size.x, 0.0008)], Color(1, 1, 1, 0.1))
	UI.draw_line(chart, line, 0.0018, color, area.position.y)
	if not line.is_empty():
		chart_dot.position = Vector3(line[-1].x, line[-1].y, 0.0004)
		chart_dot.fill = color

## Places the full line chart beside the tile, top edges lined up.
func _open_chart():
	var LineChart = load("res://content/entities/line_chart/line_chart.gd")
	App.house.create_entity(entity_id, global_position + global_basis.x * (WIDTH / 2 + LineChart.WIDTH / 2 + 0.02), "line_chart")

func get_sensor_data(type: String):
	if sensor_data.has(type) == false:
		return null

	return sensor_data[type]

func get_sensor_unit(type: String):
	if sensor_data.has(type) == false:
		return null

	return unit
