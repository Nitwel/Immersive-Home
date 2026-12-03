extends Entity
## climate: target temperature on a knob, current temperature and HVAC mode.
## Supports single setpoints ("temperature") and ranges (target_temp_low/high).
##
## Also the base of the humidifier and water_heater widgets, which override the
## _read_* / _send_* hooks below for their own attributes and services.

const Entity = preload ("../entity.gd")
const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")
const UI = preload ("../entity_ui.gd")

const WIDTH = 0.28
const HEIGHT = 0.17
## Height without the mode dropdown.
const HEIGHT_COMPACT = 0.135
## Wait this long after the knob last turned before sending the new setpoint.
const SEND_DELAY = 0.6

const MODE_NAMES = {
	"off": "Off", "heat": "Heat", "cool": "Cool", "heat_cool": "Heat/Cool",
	"auto": "Auto", "dry": "Dry", "fan_only": "Fan only",
}
const ACTION_NAMES = {
	"off": "Off", "heating": "Heating", "cooling": "Cooling", "drying": "Drying",
	"idle": "Idle", "fan": "Fan", "preheating": "Preheating", "defrosting": "Defrosting",
}

var panel: Panel3D
var header_icon: Label3D
var name_label: Label3D
var target_label: Label3D
var current_label: Label3D
var knob: Knob3D
var mode_select: Select3D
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
## Font size of a single setpoint; ranges use a smaller one.
var target_font_size := 56
## Room the name may take up; subclasses with a header button make it smaller.
var name_width := WIDTH - 0.046

var _applying_state = false

func _ready():
	super()
	icon.value = "thermostat"

	panel = UI.card(self, Vector2(WIDTH, HEIGHT))
	header_icon = UI.label(self, "thermostat", 22, Vector3(-WIDTH / 2 + 0.02, HEIGHT / 2 - 0.02, 0), HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 22, Vector3(-WIDTH / 2 + 0.034, HEIGHT / 2 - 0.02, 0))
	target_label = UI.label(self, "–", 56, Vector3(-0.045, 0.02, 0), HORIZONTAL_ALIGNMENT_CENTER)
	current_label = UI.label(self, "", 16, Vector3(-0.045, -0.017, 0), HORIZONTAL_ALIGNMENT_CENTER)
	current_label.modulate = Color(1, 1, 1, 0.7)
	# A thermostat dial: pinch and twist it, or hold the trigger and roll the wrist.
	knob = KnobScene.instantiate()
	knob.size = Vector3(0.075, 0.075, 0.02)
	knob.show_label = false
	knob.position = Vector3(WIDTH / 2 - 0.05, 0.005, 0.002)
	add_child(knob)
	mode_select = UI.select(self, Vector3(0, -HEIGHT / 2 + 0.025, 0), WIDTH - 0.024)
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

	# Beside the knob there's room for about 16 cm of text.
	UI.fit_label(current_label, " · ".join(_details(state, attributes)) if available else state.capitalize(), 0.16)

	_applying_state = true
	var modes = _modes(attributes)
	if mode_select.options != modes:
		mode_select.options = modes
	mode_select.selected = UI.option_or_null(modes, _current_mode(state, attributes))
	_applying_state = false

	UI.set_shown(mode_select, not modes.is_empty())
	if modes.is_empty():
		UI.resize_card(self, panel, Vector2(WIDTH, HEIGHT_COMPACT), HEIGHT / 2 - HEIGHT_COMPACT / 2)
	else:
		UI.resize_card(self, panel, Vector2(WIDTH, HEIGHT))

	_update_target_label()
	knob.accent = _accent(state, attributes)
	_state_changed(state, attributes)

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
		details.append("Now %s°" % _format(float(attributes["current_temperature"])))
	if attributes.get("hvac_action") != null:
		details.append(ACTION_NAMES.get(str(attributes["hvac_action"]), str(attributes["hvac_action"]).capitalize()))
	return details

## Options of the mode dropdown {value: label}; empty hides it.
func _modes(attributes: Dictionary) -> Dictionary:
	return _mode_options(attributes.get("hvac_modes"), MODE_NAMES)

func _current_mode(state: String, _attributes: Dictionary) -> String:
	return state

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

func quick_action():
	if mode_select.options.size() < 2:
		return
	# Toggle between off and the first other mode
	var current = mode_select.selected
	var other = mode_select.options.keys().filter(func(mode): return mode != "off")
	_send_mode(other[0] if current == "off" else "off")

# ---------------------------------------------------------------------------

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

	# A range needs a smaller font to fit beside the knob.
	target_label.font_size = target_font_size
	if target != null:
		target_label.text = _format(target) + unit
	elif target_low != null and target_high != null:
		target_label.text = "%s–%s%s" % [_format(target_low), _format(target_high), unit]
		target_label.font_size = 36
	else:
		# No setpoint, e.g. while the device is off
		target_label.text = "–"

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

## Colour of the knob's arc: what the device is doing, grey when it's off.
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
