extends Entity
## sun: its arc across today's sky from sunrise to sunset with the sun where it is now,
## the times beneath the horizon and how long until it sets or rises.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

const WIDTH = 0.24
const PAD = 0.016
const ARC_HEIGHT = 0.058
const SUN = 0.016
const SUN_COLOR = Color(1.0, 0.8, 0.3)
const DAY = 86400.0

var panel: Panel3D
var header_icon: Label3D
var name_label: Label3D
var arc: MeshInstance3D
var sun_dot: Panel3D
var rise_label: Label3D
var set_label: Label3D
var detail_label: Label3D

var state := "unknown"
var attributes := {}

func _ready():
	super()
	icon.value = "wb_sunny"

	panel = UI.card(self, Vector2(WIDTH, 0.14))
	header_icon = UI.label(self, "wb_sunny", 18, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 14, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	arc = UI.drawing(self)
	sun_dot = UI.glass(self, Vector2(SUN, SUN))
	sun_dot.corner_radius = SUN / 2
	sun_dot.fill_border = Color(1, 1, 1, 0.5)
	sun_dot.material_override.render_priority = 12
	rise_label = UI.label(self, "", 12, Vector3.ZERO)
	set_label = UI.label(self, "", 12, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
	detail_label = UI.label(self, "", 11, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
	detail_label.modulate = UI.MUTED_COLOR

	# The sun moves along
	var tick = Timer.new()
	tick.wait_time = 60.0
	tick.timeout.connect(_layout)
	add_child(tick)
	tick.start()

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return
	state = str(state_info["state"])
	attributes = UI.attributes_of(state_info)
	_layout()

## Today's (or, at night, the coming day's) sunrise and sunset, unix; -1 when unknown.
func _day() -> Array:
	var rising = UI.parse_timestamp(attributes.get("next_rising"))
	var setting = UI.parse_timestamp(attributes.get("next_setting"))
	if rising < 0 or setting < 0:
		return [-1, -1]
	# While it is up, the next sunrise is tomorrow's; today's was about a day earlier
	if state == "above_horizon" and rising > setting:
		rising -= int(DAY)
	return [rising, setting]

func _layout():
	var left = -WIDTH / 2 + PAD
	var right = WIDTH / 2 - PAD
	var now = Time.get_unix_time_from_system()
	var up = state == "above_horizon"

	var y = -PAD
	header_icon.text = "wb_sunny" if up else "bedtime"
	header_icon.modulate = SUN_COLOR if up else Color(0.78, 0.8, 1.0)
	header_icon.position = Vector3(left + 0.009, y - 0.009, 0)
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - PAD * 2 - 0.026)
	name_label.position = Vector3(left + 0.024, y - 0.009, 0)
	y -= 0.03

	var times = _day()
	var known = times[0] >= 0
	var horizon = y - ARC_HEIGHT - SUN / 2
	var part = clampf((now - times[0]) / float(times[1] - times[0]), 0.0, 1.0) if known and up else 0.0

	# The whole path faint, the part the sun has gone bright
	UI.clear_drawing(arc)
	var path = PackedVector2Array()
	var gone = PackedVector2Array()
	for i in 33:
		var t = i / 32.0
		var point = Vector2(lerpf(left + 0.01, right - 0.01, t), horizon + ARC_HEIGHT * sin(PI * t))
		path.append(point)
		if t <= part:
			gone.append(point)
	gone.append(Vector2(lerpf(left + 0.01, right - 0.01, part), horizon + ARC_HEIGHT * sin(PI * part)))
	UI.draw_rects(arc, [Rect2(left, horizon - 0.0005, right - left, 0.001)], Color(1, 1, 1, 0.22))
	UI.draw_line(arc, path, 0.0014, Color(1, 1, 1, 0.16))
	if up:
		UI.draw_line(arc, gone, 0.002, SUN_COLOR, horizon)
	sun_dot.visible = known and up
	sun_dot.position = Vector3(gone[-1].x, gone[-1].y, 0.0006)
	sun_dot.fill = SUN_COLOR
	y = horizon - 0.006

	rise_label.text = "↑ " + UI.format_clock(times[0]) if known else ""
	set_label.text = "↓ " + UI.format_clock(times[1]) if known else ""
	rise_label.position = Vector3(left, y - 0.008, 0)
	set_label.position = Vector3(right, y - 0.008, 0)
	y -= 0.018

	var details = []
	if UI.is_unavailable(state):
		details.append(state.capitalize())
	elif known:
		var next = times[1] if up else UI.parse_timestamp(attributes.get("next_rising"))
		details.append("%s in %s" % ["Sets" if up else "Rises", UI.format_duration(next - now)])
	if attributes.get("elevation") != null and up:
		details.append("%d° up" % roundi(float(attributes.elevation)))
	detail_label.text = " · ".join(details)
	detail_label.position = Vector3(0, y - 0.007, 0)
	y -= 0.016

	var height = -y + PAD - 0.004
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2)
