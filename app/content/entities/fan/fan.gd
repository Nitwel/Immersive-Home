extends Entity
## fan: a speed knob with a click per gear and the gears written around it, like the
## dial on a real fan; press it to switch the fan on or off. Beside it oscillation is a
## toggle, presets are chips and the direction two keys. What the fan doesn't support is
## left out and the card shrinks.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")

const ACCENT = Color(0.35, 0.82, 0.91)
## Fans with up to this many speeds get them written around the knob.
const MAX_NAMED_SPEEDS = 6
## More presets than this get a dropdown instead of chips.
const MAX_PRESET_CHIPS = 6

const WIDTH = 0.36
const PAD = 0.016
const NAME_ROW = 0.038
const KNOB_SIZE = 0.11
const COLUMN_WIDTH = 0.165
const KEY_HEIGHT = 0.028

## FanEntityFeature flags
const FEATURE_SET_SPEED = 1
const FEATURE_OSCILLATE = 2
const FEATURE_DIRECTION = 4
const FEATURE_PRESET_MODE = 8

const DIRECTIONS = {"forward": "Forward", "reverse": "Reverse"}

var panel: Panel3D
var type_icon: Label3D
var name_label: Label3D
var power_button: Button3D
## The state in big text, for a fan without speeds.
var speed_label: Label3D
var speed_knob: Knob3D
## Percent per speed, or 0 when the fan takes any percentage.
var percent_per_speed := 0.0
var oscillate_title: Label3D
var oscillate_hint: Label3D
var oscillate_toggle: Button3D
var preset_caption: Label3D
var preset_chips: Array = []
var preset_select: Select3D
var direction_caption: Label3D
var direction_keys: Array = []

var state := "unknown"
var oscillating := false
var direction := ""

var _presets: Array = []
var _preset := ""
var _applying_state = false

func _ready():
	super()
	icon.value = "mode_fan"

	panel = UI.card(self, Vector2(WIDTH, 0.15))
	type_icon = UI.label(self, "mode_fan", 20, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 20, Vector3.ZERO)
	power_button = UI.icon_button(self, "power_settings_new", Vector3.ZERO, 0.028)
	speed_label = UI.label(self, "", 32, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)

	speed_knob = KnobScene.instantiate()
	speed_knob.size = Vector3(KNOB_SIZE, KNOB_SIZE, 0.022)
	speed_knob.accent = ACCENT
	speed_knob.face_icon = "mode_fan"
	add_child(speed_knob)

	oscillate_title = UI.label(self, "Oscillate", 14, Vector3.ZERO)
	oscillate_title.font = UI.CaptionFont
	oscillate_hint = UI.label(self, "sweeps left and right", 10, Vector3.ZERO)
	oscillate_hint.modulate = UI.MUTED_COLOR
	oscillate_toggle = UI.toggle(self, Vector3.ZERO)

	preset_caption = UI.caption(self, "Preset", Vector3.ZERO)
	preset_select = UI.select(self, Vector3.ZERO, COLUMN_WIDTH)
	preset_select.sort_options = false

	direction_caption = UI.caption(self, "Direction", Vector3.ZERO)
	var key_width = (COLUMN_WIDTH - 0.006) / 2
	for value in DIRECTIONS:
		var key = UI.text_key(self, DIRECTIONS[value], Vector3.ZERO, KEY_HEIGHT, 13)
		key.size = Vector3(key_width, KEY_HEIGHT, 0.01)
		key.on_button_up.connect(func():
			if not UI.is_unavailable(state):
				HomeApi.set_state(entity_id, "direction", {"direction": value})
		)
		direction_keys.append(key)

	power_button.on_button_up.connect(_toggle)
	speed_knob.on_value_changed.connect(_on_speed_turned)
	speed_knob.on_pressed.connect(func(_from_afar): _toggle())
	preset_select.on_select.connect(func(mode):
		if _applying_state or mode == null:
			return
		_send_preset(mode)
	)
	oscillate_toggle.on_button_up.connect(func():
		if not UI.is_unavailable(state):
			HomeApi.set_state(entity_id, "oscillate", {"oscillating": not oscillating})
	)

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return

	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	var available = not UI.is_unavailable(state)
	var is_on = state == "on"

	# Leave room for the power button on the right.
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - 0.1)
	# mode_fan_off renders with MSDF artefacts in the icon font, so dim the fan instead.
	type_icon.modulate = Color(1, 1, 1, 1.0 if is_on else 0.5)

	var percentage = attributes.get("percentage")
	var presets = attributes.get("preset_modes")
	presets = presets.map(func(mode): return str(mode)) if presets is Array else []
	oscillating = attributes.get("oscillating") == true
	direction = str(attributes.get("direction", ""))

	var fallback = (FEATURE_SET_SPEED if percentage != null else 0) \
		| (FEATURE_OSCILLATE if attributes.has("oscillating") else 0) \
		| (FEATURE_DIRECTION if attributes.has("direction") else 0) \
		| (FEATURE_PRESET_MODE if not presets.is_empty() else 0)
	var features = UI.features_of(attributes, fallback)
	var has_speed = (features & FEATURE_SET_SPEED) != 0
	var has_oscillate = (features & FEATURE_OSCILLATE) != 0
	var has_direction = (features & FEATURE_DIRECTION) != 0
	if (features & FEATURE_PRESET_MODE) == 0:
		presets = []

	_read_speeds(attributes)
	var text = _speed_text(state, available, is_on, percentage, has_speed)
	speed_label.text = text
	speed_knob.face_text = text
	speed_knob.label_unit = ""

	UI.style_key(power_button, ACCENT if is_on and available else Color(0, 0, 0, 0))
	power_button.disabled = not available
	UI.dim_button(power_button, not available)

	_applying_state = true
	speed_knob.disabled = not available
	speed_knob.accent = ACCENT if is_on else Color(0.6, 0.6, 0.6)
	# A hand still turning it wins over the state it is about to change
	if not speed_knob.is_turning():
		var current = float(percentage) if is_on and percentage != null else 0.0
		speed_knob.value = roundf(current / percent_per_speed) if percent_per_speed > 0 else current

	if presets != _presets:
		_presets = presets
		_build_preset_chips()
	_preset = str(attributes.get("preset_mode"))
	if presets.size() > MAX_PRESET_CHIPS:
		var options = {}
		for mode in presets:
			options[mode] = mode.capitalize()
		if preset_select.options != options:
			preset_select.options = options
		preset_select.selected = UI.option_or_null(options, _preset)
	_applying_state = false

	for i in preset_chips.size():
		UI.set_chip(preset_chips[i], available and presets[i] == _preset, ACCENT)
		UI.dim_button(preset_chips[i], not available)

	UI.set_toggle(oscillate_toggle, oscillating and available, ACCENT)
	oscillate_toggle.disabled = not available
	UI.dim_button(oscillate_toggle, not available)

	var values = DIRECTIONS.keys()
	for i in direction_keys.size():
		UI.style_key(direction_keys[i], ACCENT if available and values[i] == direction else Color(0, 0, 0, 0))
		direction_keys[i].disabled = not available
		UI.dim_button(direction_keys[i], not available)

	_layout(has_speed, has_oscillate, not presets.is_empty(), has_direction)

func _build_preset_chips():
	for chip in preset_chips:
		chip.queue_free()
	preset_chips = []
	if _presets.size() > MAX_PRESET_CHIPS:
		return
	for mode in _presets:
		var chip = UI.chip(self, mode.capitalize(), Vector3.ZERO)
		chip.on_button_up.connect(func():
			if not UI.is_unavailable(state):
				_send_preset(mode)
		)
		preset_chips.append(chip)

## The name on top; the knob on the left, oscillation, presets and direction beside it.
func _layout(has_speed: bool, has_oscillate: bool, has_presets: bool, has_direction: bool):
	var has_column = has_oscillate or has_presets or has_direction
	var left = -WIDTH / 2 + PAD
	# Room for the gears written around the knob
	var knob_x = left + KNOB_SIZE / 2 + 0.024
	var column_x = left + KNOB_SIZE + 0.055

	# Detached rather than hidden, so its body doesn't catch rays and fingers
	if has_speed and speed_knob.get_parent() != self:
		add_child(speed_knob)
	elif not has_speed and speed_knob.get_parent() == self:
		remove_child(speed_knob)
	speed_label.visible = not has_speed

	# The column is laid out from 0 down, then moved under the name row
	var y = 0.0
	for node in [oscillate_title, oscillate_hint, oscillate_toggle]:
		UI.set_shown(node, has_oscillate)
	if has_oscillate:
		oscillate_title.position = Vector3(column_x, y - 0.009, 0)
		oscillate_hint.position = Vector3(column_x, y - 0.024, 0)
		oscillate_toggle.position = Vector3(column_x + COLUMN_WIDTH - oscillate_toggle.size.x / 2, y - 0.016, 0)
		y -= 0.04

	UI.set_shown(preset_caption, has_presets)
	var use_select = has_presets and preset_chips.is_empty()
	UI.set_shown(preset_select, use_select)
	if has_presets:
		preset_caption.position = Vector3(column_x, y - 0.006, 0)
		y -= 0.018
		if use_select:
			preset_select.position = Vector3(column_x + COLUMN_WIDTH / 2, y - 0.015, 0)
			y -= 0.036
		else:
			y -= UI.flow(preset_chips, Vector3(column_x, y - 0.012, 0), COLUMN_WIDTH) + 0.008

	UI.set_shown(direction_caption, has_direction)
	for key in direction_keys:
		UI.set_shown(key, has_direction)
	if has_direction:
		direction_caption.position = Vector3(column_x, y - 0.006, 0)
		y -= 0.018
		var key_width = direction_keys[0].size.x
		for i in direction_keys.size():
			direction_keys[i].position = Vector3(column_x + key_width / 2 + i * (key_width + 0.006), y - KEY_HEIGHT / 2, 0)
		y -= KEY_HEIGHT + 0.006

	var knob_height = KNOB_SIZE + 0.05 if has_speed else 0.06
	var body = maxf(-y, knob_height)
	var height = NAME_ROW + body + PAD
	var top = height / 2
	var shift = top - NAME_ROW - PAD * 0.4
	for node in [oscillate_title, oscillate_hint, oscillate_toggle, preset_caption, preset_select, direction_caption] + preset_chips + direction_keys:
		node.position.y += shift

	type_icon.position = Vector3(left + 0.006, top - 0.02, 0)
	name_label.position = Vector3(left + 0.022, top - 0.02, 0)
	power_button.position = Vector3(WIDTH / 2 - PAD - 0.008, top - 0.02, 0)
	var centre_y = top - NAME_ROW - body / 2
	speed_knob.position = Vector3(knob_x if has_column else 0.0, centre_y, 0.002)
	speed_label.position = Vector3((left + column_x - 0.01) / 2 if has_column else 0.0, centre_y, 0)
	UI.resize_card(self, panel, Vector2(WIDTH, height))

func _toggle():
	if UI.is_unavailable(state):
		return
	HomeApi.set_state(entity_id, "off" if state == "on" else "on")

func _send_preset(mode: String):
	HomeApi.set_state(entity_id, "preset_mode", {"preset_mode": mode})

func quick_action():
	_toggle()

## Gears from Home Assistant's percentage_step (100 / number of speeds): one stop
## per speed plus Off. Fans that take any percentage get a smooth 0-100 knob.
func _read_speeds(attributes: Dictionary):
	var step = float(attributes.get("percentage_step", 0)) if attributes.get("percentage_step") != null else 0.0
	var speeds = roundi(100.0 / step) if step > 0 else 0
	if speeds > 0 and speeds <= MAX_NAMED_SPEEDS:
		percent_per_speed = 100.0 / speeds
		speed_knob.acceleration = 0.0
		var names = PackedStringArray(["Off"])
		for speed in speeds:
			names.append(str(speed + 1))
		if speed_knob.max != speeds or speed_knob.stops != names:
			speed_knob.step = 1
			speed_knob.min = 0
			speed_knob.max = speeds
			speed_knob.stops = names
	else:
		percent_per_speed = 0.0
		speed_knob.acceleration = 2.5
		if speed_knob.max != 100 or not speed_knob.stops.is_empty() or speed_knob.step != maxf(step, 1.0):
			speed_knob.step = maxf(step, 1.0)
			speed_knob.min = 0
			speed_knob.max = 100
			speed_knob.stops = PackedStringArray()

func _speed_text(fan_state: String, available: bool, is_on: bool, percentage, has_speed: bool) -> String:
	if not available:
		return fan_state.capitalize()
	if not is_on or percentage == null or not has_speed:
		return "On" if is_on else "Off"
	if percent_per_speed > 0:
		return "Speed %d" % roundi(float(percentage) / percent_per_speed)
	return "%d %%" % int(percentage)

## Turning to Off switches the fan off; any other gear sets its percentage.
func _on_speed_turned(value: float):
	if _applying_state or UI.is_unavailable(state):
		return
	var percentage = roundi(value * percent_per_speed) if percent_per_speed > 0 else roundi(value)
	if percentage <= 0:
		HomeApi.set_state(entity_id, "off")
	else:
		HomeApi.set_state(entity_id, "percentage", {"percentage": percentage})

## A control taken out of the card isn't freed with it.
func _notification(what):
	if what == NOTIFICATION_PREDELETE and is_instance_valid(speed_knob) and speed_knob.get_parent() == null:
		speed_knob.queue_free()
