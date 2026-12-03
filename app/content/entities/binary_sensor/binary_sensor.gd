extends Entity
## binary_sensor: what it means, large ("Open", "Motion", "Wet", never "On") and how
## long it has been so; below, a timeline of the last 12 hours with the times it was
## open or active marked.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const CardEntities = preload ("../device_card/card_entities.gd")

const WIDTH = 0.24
const PAD = 0.016
const BAR_HEIGHT = 0.012
## How far back the timeline goes, in seconds.
const WINDOW = 12 * 3600
const TRACK_COLOR = Color(1, 1, 1, 0.08)

var panel: Panel3D
var class_icon: Label3D
var name_label: Label3D
var meaning_label: Label3D
var since_label: Label3D
var timeline: MeshInstance3D
var start_label: Label3D
var now_label: Label3D

var state := "unknown"
var device_class = null
var changed_at := -1.0
## State changes, oldest first: [{state, time}]
var history: Array = []
var _tick: Timer

func _ready():
	super()

	icon.value = "sensors"

	panel = UI.card(self, Vector2(WIDTH, 0.12))
	class_icon = UI.label(self, "sensors", 18, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 14, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	meaning_label = UI.label(self, "", 30, Vector3.ZERO)
	meaning_label.font = UI.CaptionFont
	since_label = UI.label(self, "", 13, Vector3.ZERO)
	since_label.modulate = UI.MUTED_COLOR
	timeline = UI.drawing(self)
	start_label = UI.label(self, "", 10, Vector3.ZERO)
	now_label = UI.label(self, "now", 10, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
	start_label.modulate = UI.MUTED_COLOR
	now_label.modulate = UI.MUTED_COLOR

	# "for 12 min" counts up and the timeline moves on
	_tick = Timer.new()
	_tick.wait_time = 30.0
	_tick.timeout.connect(_layout)
	add_child(_tick)
	_tick.start()

	set_text(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_text(new_state)
	)

	_request_history()

func set_text(state_info):
	if state_info == null:
		return

	var new_state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	device_class = attributes.get("device_class")
	changed_at = UI.last_changed(state_info)
	if new_state != state:
		history.append({"state": new_state, "time": changed_at if changed_at > 0 else Time.get_unix_time_from_system()})
	state = new_state

	var on = state == "on"
	var color = CardEntities.binary_color(device_class)
	if UI.is_unavailable(state):
		meaning_label.text = state.capitalize()
		meaning_label.modulate = UI.MUTED_COLOR
	else:
		meaning_label.text = CardEntities.binary_meaning(device_class, on)
		meaning_label.modulate = color if on else UI.TEXT_COLOR
	class_icon.text = CardEntities.BINARY_ICONS.get(device_class, "sensors")
	class_icon.modulate = color if on else UI.MUTED_COLOR
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - PAD * 2 - 0.026)

	_layout()

func _request_history():
	var start = Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system() - WINDOW)) + ".000Z"
	var recorded = await HomeApi.get_state_history([entity_id], start)
	var entries = recorded.get(entity_id, [])
	if entries.is_empty():
		return
	history = entries.map(func(entry): return {"state": str(entry.state), "time": float(entry.time)})
	if history[-1].state != state:
		history.append({"state": state, "time": changed_at if changed_at > 0 else Time.get_unix_time_from_system()})
	_layout()

func _layout():
	var left = -WIDTH / 2 + PAD
	var right = WIDTH / 2 - PAD
	var now = Time.get_unix_time_from_system()

	var y = -PAD
	class_icon.position = Vector3(left + 0.009, y - 0.009, 0)
	name_label.position = Vector3(left + 0.024, y - 0.009, 0)
	y -= 0.026

	var meaning_height = 0.036
	meaning_label.position = Vector3(left, y - meaning_height / 2, 0)
	var available = not UI.is_unavailable(state)
	since_label.text = "for " + UI.format_duration(now - changed_at) if available and changed_at > 0 else ""
	since_label.position = Vector3(left + UI.text_width(meaning_label.text, 30, UI.CaptionFont) + 0.008, y - meaning_height / 2 - 0.004, 0)
	y -= meaning_height + 0.008

	_draw_timeline(Rect2(left, y - BAR_HEIGHT, right - left, BAR_HEIGHT), now)
	y -= BAR_HEIGHT + 0.004
	start_label.text = UI.format_clock(int(now - WINDOW))
	start_label.position = Vector3(left, y - 0.007, 0)
	now_label.position = Vector3(right, y - 0.007, 0)
	y -= 0.016

	var height = -y + PAD
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2)

## The track, with a mark for each time the sensor was on.
func _draw_timeline(area: Rect2, now: float):
	UI.clear_drawing(timeline)
	var rects = [area]
	var colors = [TRACK_COLOR]
	var color = CardEntities.binary_color(device_class)
	var from = now - WINDOW
	for i in history.size():
		if history[i].state != "on":
			continue
		var start = maxf(history[i].time, from)
		var end = history[i + 1].time if i + 1 < history.size() else now
		if end <= from:
			continue
		var x0 = remap(start, from, now, area.position.x, area.end.x)
		# At least a sliver, so a short burst of motion still shows
		var x1 = maxf(remap(end, from, now, area.position.x, area.end.x), x0 + 0.0015)
		rects.append(Rect2(x0, area.position.y, minf(x1, area.end.x) - x0, area.size.y))
		colors.append(color)
	UI.draw_rects(timeline, rects, colors)
