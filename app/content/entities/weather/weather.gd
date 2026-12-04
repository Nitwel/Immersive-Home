extends Entity
## weather: now (the weather drawn, the temperature, how it feels, today's high and low
## and when it turns), the next six hours and the next three days with their range.
## The forecast comes from the weather.get_forecasts service.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const CardEntities = preload ("../device_card/card_entities.gd")

const WIDTH = 0.32
const PAD = 0.016
## Edge length of the animated weather icon.
const ICON = 0.072
## Size of a frame of the animations, in pixels.
const FRAME = 512.0
const HOURS = 6
const DAYS = 3
const HOUR_ROW = 0.054
const DAY_ROW = 0.026
## How often the forecast is fetched again, in seconds.
const REFRESH = 1800.0
const RANGE_COLOR = Color(1.0, 0.7, 0.4)

## Condition -> animation of the sprite
const ANIMATIONS = {
	"clear-night": "clear-night", "cloudy": "partly-cloudy-day", "fog": "fog", "hail": "hail",
	"lightning": "thunderstorms", "lightning-rainy": "thunderstorms-rain", "partlycloudy": "partly-cloudy-day",
	"pouring": "rain", "rainy": "drizzle", "snowy": "snow", "snowy-rainy": "sleet", "sunny": "clear-day",
	"windy": "wind", "windy-variant": "wind", "exceptional": "code-red",
}

@onready var animation: AnimatedSprite3D = $AnimatedSprite3D

var panel: Panel3D
var name_label: Label3D
var temp_label: Label3D
var condition_label: Label3D
var outlook_label: Label3D
## Per hour: {hour, icon, temp}
var hour_cells: Array = []
## Per day: {day, icon, low, high, track, range}
var day_rows: Array = []

var state := "unknown"
var attributes := {}
var hourly: Array = []
var daily: Array = []
var _refresh_timer: Timer

func _ready():
	super()

	panel = UI.card(self, Vector2(WIDTH, 0.2))
	animation.scale = Vector3.ONE * ICON / (FRAME * animation.pixel_size)
	name_label = UI.label(self, entity_id, 12, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	name_label.modulate = UI.MUTED_COLOR
	temp_label = UI.label(self, "", 44, Vector3.ZERO)
	temp_label.font = UI.CaptionFont
	condition_label = UI.label(self, "", 14, Vector3.ZERO)
	outlook_label = UI.label(self, "", 11, Vector3.ZERO)
	outlook_label.modulate = UI.MUTED_COLOR

	for i in HOURS:
		var hour = UI.label(self, "", 11, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
		hour.modulate = UI.MUTED_COLOR
		hour_cells.append({
			"hour": hour,
			"icon": UI.label(self, "", 20, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true),
			"temp": UI.label(self, "", 13, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER),
		})
	for i in DAYS:
		var low = UI.label(self, "", 12, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
		low.modulate = UI.MUTED_COLOR
		var track = UI.glass(self, Vector2(0.1, 0.006))
		track.corner_radius = 0.003
		track.fill = Color(1, 1, 1, 0.1)
		track.fill_border = Color(0, 0, 0, 0)
		track.material_override.render_priority = 2
		var bar = UI.glass(self, Vector2(0.05, 0.006))
		bar.corner_radius = 0.003
		bar.fill = RANGE_COLOR
		bar.fill_border = Color(0, 0, 0, 0)
		bar.material_override.render_priority = 3
		day_rows.append({
			"day": UI.label(self, "", 13, Vector3.ZERO),
			"icon": UI.label(self, "", 17, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true),
			"low": low,
			"high": UI.label(self, "", 12, Vector3.ZERO),
			"track": track,
			"range": bar,
		})

	_refresh_timer = Timer.new()
	_refresh_timer.wait_time = REFRESH
	_refresh_timer.timeout.connect(_request_forecast)
	add_child(_refresh_timer)

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		var changed = new_state != null and str(new_state["state"]) != state
		set_state(new_state)
		if changed:
			_request_forecast()
	)

	_request_forecast()
	_refresh_timer.start()

func set_state(state_info):
	if state_info == null:
		return

	state = str(state_info["state"])
	attributes = UI.attributes_of(state_info)
	_layout()

func _request_forecast():
	if UI.is_unavailable(state):
		hourly = []
		daily = []
	else:
		hourly = await HomeApi.get_forecast(entity_id, "hourly")
		daily = await HomeApi.get_forecast(entity_id, "daily")
	_layout()

static func _degrees(value) -> String:
	return "%d°" % roundi(float(value))

## The forecast entries from now on, each with its unix "time".
static func _ahead(forecast: Array, from: float) -> Array:
	var result = []
	for entry in forecast:
		if not entry is Dictionary or entry.get("temperature") == null:
			continue
		var unix = UI.parse_timestamp(entry.get("datetime"))
		if unix >= from:
			var copy = entry.duplicate()
			copy.time = unix
			result.append(copy)
	return result

## "H 19° · L 9° · rain from 17:00": today's high and low and when the weather turns
## wet (or dry again); the humidity when the forecast has neither.
static func outlook(condition: String, attributes: Dictionary, hourly: Array, daily: Array) -> String:
	var now = Time.get_unix_time_from_system()
	var parts = []
	var today = _today(daily, now)
	if today != null:
		parts.append("H %s" % _degrees(today.temperature))
		if today.get("templow") != null:
			parts.append("L %s" % _degrees(today.templow))
	var wet_now = condition in CardEntities.WET_WEATHER
	for entry in _ahead(hourly, now):
		var wet = str(entry.get("condition", "")) in CardEntities.WET_WEATHER
		if wet != wet_now:
			var what = "dry" if wet_now else ("snow" if "snow" in str(entry.condition) else "rain")
			parts.append("%s from %s" % [what, UI.format_clock(entry.time)])
			break
	if parts.is_empty() and attributes.get("humidity") != null:
		parts.append("Humidity %d %%" % roundi(float(attributes.humidity)))
	return " · ".join(parts)

## Today's entry of a daily forecast, or null.
static func _today(daily: Array, now: float):
	var days = _ahead(daily, now - 86400)
	return days[0] if not days.is_empty() and UI.format_day(days[0].time) == "Today" else null
func _layout():
	var left = -WIDTH / 2 + PAD
	var right = WIDTH / 2 - PAD
	var now = Time.get_unix_time_from_system()
	var available = not UI.is_unavailable(state)

	var y = -PAD
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - PAD * 2)
	name_label.position = Vector3(left, y - 0.007, 0)
	y -= 0.018

	# Now
	animation.play(ANIMATIONS.get(state, "code-red") if available else "code-red")
	animation.position = Vector3(left + ICON / 2 - 0.004, y - ICON / 2, 0)
	var text_x = left + ICON + 0.006
	var temperature = attributes.get("temperature")
	temp_label.text = _degrees(temperature) if temperature != null else "–"
	temp_label.position = Vector3(text_x, y - 0.022, 0)
	var condition = CardEntities.weather_name(state) if available else state.capitalize()
	if attributes.get("apparent_temperature") != null:
		condition += " · feels " + _degrees(attributes.apparent_temperature)
	UI.fit_label(condition_label, condition, right - text_x)
	condition_label.position = Vector3(text_x, y - 0.052, 0)

	var hours = _ahead(hourly, now - 1800).slice(0, HOURS)
	var days = _ahead(daily, now).filter(func(entry): return UI.format_day(entry.time) != "Today").slice(0, DAYS)

	UI.fit_label(outlook_label, outlook(state, attributes, hourly, daily) if available else "", right - text_x)
	outlook_label.position = Vector3(text_x, y - 0.068, 0)
	y -= ICON + 0.008

	# The next hours
	var column = (right - left) / HOURS
	for i in HOURS:
		var cell = hour_cells[i]
		var shown = i < hours.size()
		for node in cell.values():
			node.visible = shown
		if not shown:
			continue
		var entry = hours[i]
		var x = left + column * (i + 0.5)
		var local = Time.get_datetime_dict_from_unix_time(entry.time + UI.utc_offset())
		cell.hour.text = "%d" % local.hour
		cell.icon.text = CardEntities.weather_glyph(str(entry.get("condition", "")))
		cell.icon.modulate = CardEntities.weather_color(str(entry.get("condition", "")))
		cell.temp.text = _degrees(entry.temperature)
		cell.hour.position = Vector3(x, y - 0.007, 0)
		cell.icon.position = Vector3(x, y - 0.026, 0)
		cell.temp.position = Vector3(x, y - 0.046, 0)
	if not hours.is_empty():
		y -= HOUR_ROW + 0.006

	# The next days, each bar placed on the range of all of them
	var low_all = INF
	var high_all = -INF
	for entry in days:
		low_all = minf(low_all, float(entry.get("templow", entry.temperature)))
		high_all = maxf(high_all, float(entry.temperature))
	var bar_left = left + 0.112
	var bar_right = right - 0.03
	for i in DAYS:
		var row = day_rows[i]
		var shown = i < days.size()
		for node in row.values():
			node.visible = shown
		if not shown:
			continue
		var entry = days[i]
		var low = float(entry.get("templow", entry.temperature))
		var high = float(entry.temperature)
		var cy = y - DAY_ROW / 2
		var local = Time.get_datetime_dict_from_unix_time(entry.time + UI.utc_offset())
		row.day.text = UI.WEEKDAYS[local.weekday]
		row.day.position = Vector3(left, cy, 0)
		row.icon.text = CardEntities.weather_glyph(str(entry.get("condition", "")))
		row.icon.modulate = CardEntities.weather_color(str(entry.get("condition", "")))
		row.icon.position = Vector3(left + 0.05, cy, 0)
		row.low.text = _degrees(low)
		row.low.position = Vector3(bar_left - 0.006, cy, 0)
		row.high.text = _degrees(high)
		row.high.position = Vector3(bar_right + 0.006, cy, 0)
		row.track.size = Vector2(bar_right - bar_left, 0.006)
		row.track.position = Vector3((bar_left + bar_right) / 2, cy, 0.0004)
		var span = maxf(high_all - low_all, 1.0)
		var x0 = remap(low, low_all, low_all + span, bar_left, bar_right)
		var x1 = maxf(remap(high, low_all, low_all + span, bar_left, bar_right), x0 + 0.006)
		row.range.size = Vector2(x1 - x0, 0.006)
		row.range.position = Vector3((x0 + x1) / 2, cy, 0.0006)
		y -= DAY_ROW
	if not days.is_empty():
		y -= 0.004

	var height = -y + PAD - 0.006
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2)
