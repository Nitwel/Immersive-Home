extends Entity
## fan: power button, a speed knob with a click per gear, preset mode and oscillation.
## Rows for features the fan doesn't support are left out and the card shrinks.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")

const ACCENT = Color(0.35, 0.82, 0.91)
## Fans with up to this many speeds get them written around the knob.
const MAX_NAMED_SPEEDS = 6
## Height of the speed row: the knob with its gears around it.
const SPEED_ROW = 0.1

const WIDTH = 0.24
## Top edge of the card; rows are stacked downwards from here.
const TOP = 0.08

## FanEntityFeature flags
const FEATURE_SET_SPEED = 1
const FEATURE_OSCILLATE = 2
const FEATURE_PRESET_MODE = 8

var panel: Panel3D
var type_icon: Label3D
var name_label: Label3D
var power_button: Button3D
var speed_label: Label3D
var speed_knob: Knob3D
## Percent per speed, or 0 when the fan takes any percentage.
var percent_per_speed := 0.0
var preset_select: Select3D
var oscillate_button: Button3D

var state := "unknown"
var oscillating := false

var _applying_state = false

func _ready():
	super()
	icon.value = "mode_fan"

	panel = UI.card(self, Vector2(WIDTH, 0.15))
	type_icon = UI.label(self, "mode_fan", 22, Vector3(-WIDTH / 2 + 0.02, TOP - 0.02, 0), HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 22, Vector3(-WIDTH / 2 + 0.034, TOP - 0.02, 0))
	power_button = UI.icon_button(self, "power_settings_new", Vector3(WIDTH / 2 - 0.022, TOP - 0.022, 0), 0.03)
	speed_label = UI.label(self, "", 36, Vector3(0, TOP - 0.06, 0), HORIZONTAL_ALIGNMENT_CENTER)
	speed_knob = KnobScene.instantiate()
	speed_knob.size = Vector3(0.06, 0.06, 0.018)
	speed_knob.show_label = false
	speed_knob.accent = ACCENT
	preset_select = UI.select(self, Vector3.ZERO, WIDTH - 0.024)
	preset_select.sort_options = false
	oscillate_button = UI.icon_button(self, "sync", Vector3.ZERO, 0.03)

	power_button.on_button_up.connect(_toggle)
	speed_knob.on_value_changed.connect(_on_speed_turned)
	preset_select.on_select.connect(func(mode):
		if _applying_state or mode == null:
			return
		HomeApi.set_state(entity_id, "preset_mode", {"preset_mode": mode})
	)
	oscillate_button.on_button_up.connect(func():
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
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - 0.084)
	# mode_fan_off renders with MSDF artefacts in the icon font, so dim the fan instead.
	type_icon.modulate = Color(1, 1, 1, 1.0 if is_on else 0.5)

	var percentage = attributes.get("percentage")
	var presets = attributes.get("preset_modes")
	if not presets is Array:
		presets = []
	oscillating = attributes.get("oscillating") == true

	var fallback = (FEATURE_SET_SPEED if percentage != null else 0) \
		| (FEATURE_OSCILLATE if attributes.has("oscillating") else 0) \
		| (FEATURE_PRESET_MODE if not presets.is_empty() else 0)
	var features = UI.features_of(attributes, fallback)
	var has_speed = (features & FEATURE_SET_SPEED) != 0
	var has_presets = (features & FEATURE_PRESET_MODE) != 0 and not presets.is_empty()
	var has_oscillate = (features & FEATURE_OSCILLATE) != 0

	_read_speeds(attributes)
	speed_label.text = _speed_text(state, available, is_on, percentage, has_speed)

	power_button.active = is_on
	power_button.disabled = not available
	UI.dim_button(power_button, not available)

	_applying_state = true
	speed_knob.disabled = not available
	# A hand still turning it wins over the state it is about to change
	if not speed_knob.is_turning():
		var current = float(percentage) if is_on and percentage != null else 0.0
		speed_knob.value = roundf(current / percent_per_speed) if percent_per_speed > 0 else current

	var options = {}
	for mode in presets:
		options[str(mode)] = str(mode).capitalize()
	if preset_select.options != options:
		preset_select.options = options
	preset_select.selected = UI.option_or_null(options, str(attributes.get("preset_mode")))
	_applying_state = false

	oscillate_button.active = oscillating
	oscillate_button.disabled = not available
	UI.dim_button(oscillate_button, not available)

	_layout(has_speed, has_presets, has_oscillate)

## Stacks the optional rows below the speed label and fits the card around them.
func _layout(has_speed: bool, has_presets: bool, has_oscillate: bool):
	var y = TOP - 0.085

	# With a knob the speed sits beside it; without, it is the big centred text.
	# Detached rather than hidden, so its body doesn't catch rays and fingers
	if has_speed and speed_knob.get_parent() != self:
		add_child(speed_knob)
	elif not has_speed and speed_knob.get_parent() == self:
		remove_child(speed_knob)
	if has_speed:
		var row_centre = TOP - 0.04 - SPEED_ROW / 2
		speed_knob.position = Vector3(-0.05, row_centre, 0.002)
		speed_label.position = Vector3(0.055, row_centre, 0)
		speed_label.font_size = 28
		y = row_centre - SPEED_ROW / 2
	else:
		speed_label.position = Vector3(0, TOP - 0.06, 0)
		speed_label.font_size = 36

	UI.set_shown(preset_select, has_presets)
	UI.set_shown(oscillate_button, has_oscillate)
	if has_presets or has_oscillate:
		var select_width = WIDTH - 0.024 - (0.038 if has_oscillate else 0.0)
		preset_select.size = Vector3(select_width, 0.03, 0.01)
		preset_select.position = Vector3(-WIDTH / 2 + 0.012 + select_width / 2, y - 0.02, 0)
		oscillate_button.position = Vector3(WIDTH / 2 - 0.027 if has_presets else 0.0, y - 0.02, 0)
		y -= 0.04

	var height = TOP - y + 0.008
	UI.resize_card(self, panel, Vector2(WIDTH, height), TOP - height / 2)

func _toggle():
	if UI.is_unavailable(state):
		return
	HomeApi.set_state(entity_id, "off" if state == "on" else "on")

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
			speed_knob.acceleration = 0.0
			speed_knob.stops = names
	else:
		percent_per_speed = 0.0
		speed_knob.acceleration = 2.5
		if speed_knob.max != 100 or not speed_knob.stops.is_empty() or speed_knob.step != maxf(step, 1.0):
			speed_knob.step = maxf(step, 1.0)
			speed_knob.min = 0
			speed_knob.max = 100
			speed_knob.acceleration = 2.5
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
