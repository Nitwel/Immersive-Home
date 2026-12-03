extends Entity
## climate: a thermostat dial. The knob is the setpoint: its face says what the device
## does ("heating to"), the setpoint and the temperature now. Beside it the modes are
## keys to press (a dropdown when there are many) and the fan's modes are chips.
## Supports single setpoints ("temperature") and ranges (target_temp_low/high).
##
## Also the base of the humidifier and water_heater widgets, which override the
## _read_* / _send_* hooks below for their own attributes and services.

const Entity = preload ("../entity.gd")
const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")
const UI = preload ("../entity_ui.gd")

const WIDTH = 0.32
const HEIGHT = 0.19
const PAD = 0.016
const KNOB_SIZE = 0.12
const COLUMN_WIDTH = 0.13
## Wait this long after the knob last turned before sending the new setpoint.
const SEND_DELAY = 0.6
## More modes than this get a dropdown instead of keys.
const MAX_MODE_KEYS = 6
const MODE_KEY_HEIGHT = 0.028

const MODE_NAMES = {
	"off": "Off", "heat": "Heat", "cool": "Cool", "heat_cool": "Heat/Cool",
	"auto": "Auto", "dry": "Dry", "fan_only": "Fan only",
}
const ACTION_NAMES = {
	"off": "Off", "heating": "Heating", "cooling": "Cooling", "drying": "Drying",
	"idle": "Idle", "fan": "Fan", "preheating": "Preheating", "defrosting": "Defrosting",
}
## What the face says above the setpoint, by what the device is doing.
const FACE_TITLES = {
	"heating": "heating to", "preheating": "heating to", "cooling": "cooling to",
	"drying": "drying to", "humidifying": "humidifying to",
}

var panel: Panel3D
var header_icon: Label3D
var name_label: Label3D
var knob: Knob3D
var mode_caption: Label3D
var mode_select: Select3D
var mode_keys: Array = []
var fan_caption: Label3D
var fan_chips: Array = []
var send_timer := Timer.new()

var available = false
var min_temp = 7.0
var max_temp = 35.0
var step = 0.5
## Shown setpoint(s); a range uses low/high, a single setpoint uses target.
var target = null
var target_low = null
var target_high = null
## Appended to the setpoint ("°" or "%").
var unit := "°"
## Room the name may take up; subclasses with a header button make it smaller.
var name_width := WIDTH - 0.046

var _modes_shown := {}
## Mode keys go in two columns unless a name is too long for half the column.
var _mode_columns := 2
var _mode := ""
var _fan_modes: Array = []
var _fan_mode := ""
var _details_text := ""
var _doing := ""
var _applying_state = false

func _ready():
	super()
	icon.value = "thermostat"

	panel = UI.card(self, Vector2(WIDTH, HEIGHT))
	header_icon = UI.label(self, "thermostat", 20, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 20, Vector3.ZERO)
	# A thermostat dial: pinch and twist it, or hold the trigger and roll the wrist.
	knob = KnobScene.instantiate()
	knob.size = Vector3(KNOB_SIZE, KNOB_SIZE, 0.024)
	add_child(knob)
	mode_caption = UI.caption(self, "Mode", Vector3.ZERO)
	fan_caption = UI.caption(self, "Fan", Vector3.ZERO)
	mode_select = UI.select(self, Vector3.ZERO, COLUMN_WIDTH)
	mode_select.sort_options = false

	knob.on_value_changed.connect(_on_knob_turned)
	mode_select.on_select.connect(func(mode):
		if _applying_state or mode == null:
			return
		_send_mode(mode)
	)

	send_timer.one_shot = true
	send_timer.wait_time = SEND_DELAY
	send_timer.timeout.connect(_send_target)
	add_child(send_timer)

	_build()

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return

	var state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	available = not UI.is_unavailable(state)

	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), name_width)
	_read_limits(attributes)

	# Don't overwrite a setpoint the user is still adjusting.
	if send_timer.is_stopped() and not knob.is_turning():
		_read_target(attributes)

	var details = _details(state, attributes)
	_details_text = " · ".join(details) if available else state.capitalize()
	_doing = str(attributes.get("hvac_action", attributes.get("action", "")))

	_applying_state = true
	var modes = _modes(attributes)
	if modes != _modes_shown:
		_modes_shown = modes
		_build_mode_keys()
	if mode_select.options != modes and modes.size() > MAX_MODE_KEYS:
		mode_select.options = modes
	_mode = _current_mode(state, attributes)
	if modes.size() > MAX_MODE_KEYS:
		mode_select.selected = UI.option_or_null(modes, _mode)
	_applying_state = false

	var fan_modes = _fan_mode_list(attributes)
	if fan_modes != _fan_modes:
		_fan_modes = fan_modes
		_build_fan_chips()
	_fan_mode = str(attributes.get("fan_mode", ""))

	knob.accent = _accent(state, attributes)
	_state_changed(state, attributes)
	_update_target_label()
	_light_keys()
	_layout()

# ---------------------------------------------------------------------------
# Hooks for subclasses
# ---------------------------------------------------------------------------

## Called once the shared controls exist, before the first state arrives.
func _build():
	pass

func _read_limits(attributes: Dictionary):
	if attributes.get("min_temp") != null: min_temp = float(attributes["min_temp"])
	if attributes.get("max_temp") != null: max_temp = float(attributes["max_temp"])
	if attributes.get("target_temp_step") != null: step = float(attributes["target_temp_step"])

func _read_target(attributes: Dictionary):
	target = _float_or_null(attributes.get("temperature"))
	target_low = _float_or_null(attributes.get("target_temp_low"))
	target_high = _float_or_null(attributes.get("target_temp_high"))

## Small text under the setpoint, e.g. ["Now 20.4°", "Heating"].
func _details(_state: String, attributes: Dictionary) -> Array:
	var details = []
	if attributes.get("current_temperature") != null:
		details.append("now %s°" % _format(float(attributes["current_temperature"])))
	return details

## {value: label} of the modes; empty hides them.
func _modes(attributes: Dictionary) -> Dictionary:
	return _mode_options(attributes.get("hvac_modes"), MODE_NAMES)

func _current_mode(state: String, _attributes: Dictionary) -> String:
	return state

## The fan's modes (auto, low, high, ...); empty hides them.
func _fan_mode_list(attributes: Dictionary) -> Array:
	var list = attributes.get("fan_modes")
	return list.map(func(mode): return str(mode)) if list is Array else []

## Called at the end of set_state, e.g. to update extra controls.
func _state_changed(_state: String, _attributes: Dictionary):
	pass

func _send_target():
	if target != null:
		HomeApi.set_state(entity_id, "temperature", {"temperature": target})
	elif target_low != null and target_high != null:
		HomeApi.set_state(entity_id, "temperature", {"target_temp_low": target_low, "target_temp_high": target_high})

func _send_mode(mode: String):
	HomeApi.set_state(entity_id, "hvac_mode", {"hvac_mode": mode})

func _send_fan_mode(mode: String):
	HomeApi.set_state(entity_id, "fan_mode", {"fan_mode": mode})

func quick_action():
	if _modes_shown.size() < 2:
		return
	# Toggle between off and the first other mode
	var other = _modes_shown.keys().filter(func(mode): return mode != "off")
	_send_mode(other[0] if _mode == "off" else "off")

# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------

func _build_mode_keys():
	for key in mode_keys:
		key.queue_free()
	mode_keys = []
	if _modes_shown.size() > MAX_MODE_KEYS:
		return
	var half = (COLUMN_WIDTH - 0.006) / 2
	_mode_columns = 2
	for mode in _modes_shown:
		if UI.text_width(_modes_shown[mode], 13) + 0.006 > half:
			_mode_columns = 1
	var key_width = half if _mode_columns == 2 else COLUMN_WIDTH
	for mode in _modes_shown:
		var key = UI.text_key(self, _modes_shown[mode], Vector3.ZERO, MODE_KEY_HEIGHT, 13)
		key.size = Vector3(key_width, MODE_KEY_HEIGHT, 0.01)
		key.on_button_up.connect(func():
			if available:
				_send_mode(mode)
		)
		mode_keys.append(key)

func _build_fan_chips():
	for chip in fan_chips:
		chip.queue_free()
	fan_chips = []
	for mode in _fan_modes:
		var chip = UI.chip(self, mode.replace("_", " ").capitalize(), Vector3.ZERO)
		chip.on_button_up.connect(func():
			if available:
				_send_fan_mode(mode)
		)
		fan_chips.append(chip)

## The current mode's key and fan chip are filled in the colour of what it does.
func _light_keys():
	var keys = _modes_shown.keys()
	for i in mode_keys.size():
		var current = keys[i] == _mode
		UI.style_key(mode_keys[i], _accent(keys[i], {}) if current and available else Color(0, 0, 0, 0))
		UI.dim_button(mode_keys[i], not available)
		mode_keys[i].get_node("Body/Label").modulate = UI.ON_ACCENT if current and available else UI.TEXT_COLOR
	for i in fan_chips.size():
		UI.set_chip(fan_chips[i], _fan_modes[i] == _fan_mode and available)

## The name on top; the knob on the left, the mode keys and fan chips beside it.
func _layout():
	var has_modes = not _modes_shown.is_empty()
	var has_fan = not fan_chips.is_empty()
	var left = -WIDTH / 2 + PAD
	var column_x = left + KNOB_SIZE + 0.04

	var y = 0.0
	UI.set_shown(mode_caption, has_modes)
	mode_caption.visible = has_modes
	mode_caption.position = Vector3(column_x, y, 0)
	if has_modes:
		y -= 0.018
	if has_modes and mode_keys.is_empty():
		UI.set_shown(mode_select, true)
		mode_select.position = Vector3(column_x + COLUMN_WIDTH / 2, y - 0.014, 0)
		y -= 0.034
	else:
		UI.set_shown(mode_select, false)
		var columns = _mode_columns
		var key_width = (COLUMN_WIDTH - 0.006 * (columns - 1)) / columns
		for i in mode_keys.size():
			mode_keys[i].position = Vector3(column_x + key_width / 2 + (i % columns) * (key_width + 0.006), y - MODE_KEY_HEIGHT / 2 - floori(i / float(columns)) * (MODE_KEY_HEIGHT + 0.006), 0)
		y -= ceili(mode_keys.size() / float(columns)) * (MODE_KEY_HEIGHT + 0.006) + 0.006
	fan_caption.visible = has_fan
	fan_caption.position = Vector3(column_x, y - 0.006, 0)
	if has_fan:
		y -= 0.024
		y -= UI.flow(fan_chips, Vector3(column_x, y - 0.012, 0), COLUMN_WIDTH) + 0.004

	var column_height = -y
	var name_row = 0.038
	var body = maxf(column_height, KNOB_SIZE + 0.03)
	var height = name_row + body + PAD
	var top = height / 2
	# The column was laid out from 0 down; move it under the name row
	var shift = top - name_row - PAD * 0.4
	for node in [mode_caption, fan_caption, mode_select] + mode_keys + fan_chips:
		node.position.y += shift
	header_icon.position = Vector3(left + 0.006, top - 0.02, 0)
	name_label.position = Vector3(left + 0.018, top - 0.02, 0)
	knob.position = Vector3(left + KNOB_SIZE / 2 + 0.016, top - name_row - body / 2, 0.002)
	# Without modes or fan the knob sits in the middle
	if not has_modes and not has_fan:
		knob.position.x = 0
	UI.resize_card(self, panel, Vector2(WIDTH, height))
	_place_header(top)

## Subclasses put buttons in the name row, [param top] being the card's top edge.
func _place_header(_top: float):
	pass

# ---------------------------------------------------------------------------

## The setpoint as written on the knob's face: "21.5°", or "20–24°" for a range.
func target_text() -> String:
	if target != null:
		return _format(target) + unit
	if target_low != null and target_high != null:
		return "%s–%s%s" % [_format(target_low), _format(target_high), unit]
	return "–"

func _update_target_label():
	var adjustable = available and (target != null or (target_low != null and target_high != null))
	knob.disabled = not adjustable
	if not knob.is_turning():
		# A range turns as a whole; the knob holds its lower end.
		var span = (target_high - target_low) if target == null and adjustable else 0.0
		knob.step = step
		knob.min = min_temp
		knob.max = max_temp - span
		if target != null:
			knob.value = target
		elif target_low != null:
			knob.value = target_low

	# The face shows the setpoint as text, so a range reads as one
	knob.face_text = target_text()
	knob.face_title = FACE_TITLES.get(_doing, "set to" if adjustable else "")
	knob.label_unit = _details_text

func _on_knob_turned(value: float):
	if not available:
		return

	if target != null:
		target = value
	elif target_low != null and target_high != null:
		# Move the whole range, keeping its width.
		var width = target_high - target_low
		target_low = value
		target_high = target_low + width
	else:
		return

	_update_target_label()
	send_timer.start()

## Colour of the knob's arc and the current mode's key: heating orange, cooling blue,
## grey when it's off.
func _accent(state: String, attributes: Dictionary) -> Color:
	var doing = str(attributes.get("hvac_action", state))
	if doing in ["heating", "preheating", "heat"]:
		return Color(1.0, 0.54, 0.3)
	if doing in ["cooling", "cool"]:
		return Color(0.42, 0.71, 1.0)
	if state == "off" or not available:
		return Color(0.6, 0.6, 0.6)
	return Color(1.0, 0.78, 0.3)

## {mode: label} for a list of modes, keeping their order.
static func _mode_options(list, names: Dictionary) -> Dictionary:
	var options = {}
	if list is Array:
		for mode in list:
			options[str(mode)] = names.get(str(mode), str(mode).replace("_", " ").capitalize())
	return options

static func _float_or_null(value):
	return float(value) if value != null else null

## 21.0 -> "21", 21.5 -> "21.5"
static func _format(value: float) -> String:
	return str(int(value)) if is_equal_approx(value, round(value)) else "%.1f" % value
