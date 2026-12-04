extends Entity
## air_quality: the air quality index and its band ("Good"), a leaf in the band's
## colour, where the index sits on the scale, and the pollutants measured below. The
## index is worked out from PM2.5 (the state) when the sensor doesn't report it.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const CardEntities = preload ("../device_card/card_entities.gd")

const WIDTH = 0.24
const PAD = 0.016
const SCALE_HEIGHT = 0.008
const SEGMENT_GAP = 0.002
const MARKER = 0.014

## Attribute -> short name
const POLLUTANTS = [
	["particulate_matter_10", "PM10"], ["particulate_matter_0_1", "PM0.1"],
	["carbon_dioxide", "CO₂"], ["carbon_monoxide", "CO"], ["nitrogen_dioxide", "NO₂"], ["nitrogen_oxide", "N₂O"],
	["nitrogen_monoxide", "NO"], ["ozone", "O₃"], ["sulphur_dioxide", "SO₂"],
]

var panel: Panel3D
var leaf: Label3D
var name_label: Label3D
var value_label: Label3D
var band_label: Label3D
var scale_bar: MeshInstance3D
var marker: Panel3D
var detail_label: Label3D

var state := "unknown"

func _ready():
	super()
	icon.value = "air"

	panel = UI.card(self, Vector2(WIDTH, 0.12))
	leaf = UI.label(self, "eco", 18, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 14, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	value_label = UI.label(self, "", 30, Vector3.ZERO)
	value_label.font = UI.CaptionFont
	band_label = UI.label(self, "", 14, Vector3.ZERO)
	band_label.font = UI.CaptionFont
	scale_bar = UI.drawing(self)
	marker = UI.glass(self, Vector2(MARKER, MARKER))
	marker.corner_radius = MARKER / 2
	marker.fill_border = Color(0, 0, 0, 0.5)
	marker.material_override.render_priority = 12
	detail_label = UI.label(self, "", 11, Vector3.ZERO)
	detail_label.modulate = UI.MUTED_COLOR
	UI.wrap(detail_label, WIDTH - PAD * 2)

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return
	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	var aqi = CardEntities.air_quality_index(state_info) if not UI.is_unavailable(state) else -1
	var band = CardEntities.aqi_band(aqi) if aqi >= 0 else -1

	leaf.modulate = CardEntities.AQI_BANDS[band][2] if band >= 0 else UI.MUTED_COLOR
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - PAD * 2 - 0.026)
	value_label.text = "AQI %d" % aqi if aqi >= 0 else state.capitalize()
	value_label.modulate = UI.TEXT_COLOR if aqi >= 0 else UI.MUTED_COLOR
	band_label.text = CardEntities.AQI_BANDS[band][1] if band >= 0 else ""
	band_label.modulate = CardEntities.AQI_BANDS[band][2] if band >= 0 else UI.MUTED_COLOR

	var values = []
	if state.is_valid_float():
		values.append("PM2.5 %s %s" % [_format(float(state)), attributes.get("unit_of_measurement", "µg/m³")])
	for entry in POLLUTANTS:
		var value = attributes.get(entry[0])
		if value != null:
			values.append("%s %s" % [entry[1], _format(value)])
	detail_label.text = " · ".join(values)

	_layout(aqi)

static func _format(value) -> String:
	if value is float and not is_equal_approx(value, round(value)):
		return "%.1f" % value
	return str(int(value)) if (value is float or value is int) else str(value)

func _layout(aqi: int):
	var left = -WIDTH / 2 + PAD
	var right = WIDTH / 2 - PAD

	var y = -PAD
	leaf.position = Vector3(left + 0.009, y - 0.009, 0)
	name_label.position = Vector3(left + 0.024, y - 0.009, 0)
	y -= 0.026

	value_label.position = Vector3(left, y - 0.018, 0)
	band_label.position = Vector3(left + UI.text_width(value_label.text, 30, UI.CaptionFont) + 0.01, y - 0.02, 0)
	y -= 0.04

	# Six equal bands, the marker within its band
	UI.clear_drawing(scale_bar)
	var shown = aqi >= 0
	scale_bar.visible = shown
	marker.visible = shown
	if shown:
		var bands = CardEntities.AQI_BANDS
		var segment = (right - left - SEGMENT_GAP * (bands.size() - 1)) / bands.size()
		var rects = []
		var colors = []
		for i in bands.size():
			rects.append(Rect2(left + i * (segment + SEGMENT_GAP), y - SCALE_HEIGHT, segment, SCALE_HEIGHT))
			colors.append(Color(bands[i][2], 0.85))
		UI.draw_rects(scale_bar, rects, colors)
		var band = CardEntities.aqi_band(aqi)
		var lower = bands[band - 1][0] if band > 0 else 0
		var within = clampf(inverse_lerp(lower, bands[band][0], aqi), 0.0, 1.0)
		marker.position = Vector3(left + band * (segment + SEGMENT_GAP) + within * segment, y - SCALE_HEIGHT / 2, 0.0006)
		marker.fill = Color.WHITE
		y -= SCALE_HEIGHT + 0.01

	detail_label.visible = detail_label.text != ""
	if detail_label.visible:
		var lines = ceili(UI.text_width(detail_label.text, 11) / (WIDTH - PAD * 2) + 0.05)
		var text_height = lines * 0.0145
		detail_label.position = Vector3(left, y - text_height / 2, 0)
		y -= text_height + 0.002

	var height = -y + PAD - 0.004
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2)
