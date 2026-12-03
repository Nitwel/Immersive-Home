extends "../climate/climate.gd"
## humidifier: the target humidity on the knob, the humidity now, a power button and
## the modes (e.g. eco, sleep). Dehumidifiers use the same widget.

var power_button: Button3D
var is_on := false

func _build():
	icon.value = "humidity_percentage"
	header_icon.text = icon.value
	unit = "%"
	min_temp = 0.0
	max_temp = 100.0
	step = 1.0
	name_width = WIDTH - 0.084
	power_button = UI.icon_button(self, "power_settings_new", Vector3.ZERO, 0.03)
	power_button.on_button_up.connect(quick_action)

func _read_limits(attributes: Dictionary):
	if attributes.get("min_humidity") != null: min_temp = float(attributes["min_humidity"])
	if attributes.get("max_humidity") != null: max_temp = float(attributes["max_humidity"])

func _read_target(attributes: Dictionary):
	target = _float_or_null(attributes.get("humidity"))

func _details(state: String, attributes: Dictionary) -> Array:
	var details = []
	if attributes.get("current_humidity") != null:
		details.append("now %s %%" % _format(float(attributes["current_humidity"])))
	if state == "off":
		details.append("off")
	return details

func _modes(attributes: Dictionary) -> Dictionary:
	return _mode_options(attributes.get("available_modes"), {})

func _current_mode(_state: String, attributes: Dictionary) -> String:
	return str(attributes.get("mode"))

func _state_changed(state: String, _attributes: Dictionary):
	is_on = state == "on"
	power_button.disabled = not available
	UI.style_key(power_button, Color(0.42, 0.71, 1.0) if is_on else Color(0, 0, 0, 0))
	UI.dim_button(power_button, not available)

func _place_header(top: float):
	power_button.position = Vector3(WIDTH / 2 - 0.024, top - 0.02, 0)

## Blue while it humidifies, grey while it's off.
func _accent(state: String, _attributes: Dictionary) -> Color:
	if state == "off" or not available:
		return Color(0.6, 0.6, 0.6)
	return Color(0.42, 0.71, 1.0)

func _send_target():
	if target != null:
		HomeApi.set_state(entity_id, "humidity", {"humidity": int(target)})

func _send_mode(mode: String):
	HomeApi.set_state(entity_id, "mode", {"mode": mode})

func quick_action():
	if available:
		HomeApi.set_state(entity_id, "off" if is_on else "on")
