extends Entity
## light: a lamp is a dial you twist. One big knob for the brightness, with the bulb on
## its face in the light's own colour; press the face to switch it. Beside it, as the
## light supports them: colour swatches (the last one opens the full colour wheel), a
## strip for warm to cool white, and effect chips.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

@export var color_off = Color(0.23, 0.23, 0.23)
@export var color_on = Color(1.0, 0.85, 0.0)

## Quick colours: [name, colour, colour temperature in kelvin for lights that do white]
const SWATCHES = [
	["Warm white", Color("#ffd9a8"), 2700],
	["Cool white", Color("#e6f0ff"), 6000],
	["Amber", Color("#ffb347"), 0],
	["Rose", Color("#ff7a9c"), 0],
	["Violet", Color("#9d7aff"), 0],
]
## Colours closer than this to a swatch count as that swatch.
const SWATCH_MATCH = 0.08
## More effects than this get a dropdown instead of chips.
const MAX_EFFECT_CHIPS = 6
const COLOR_MODES = ["rgb", "rgbw", "rgbww", "hs", "xy"]

const PAD = 0.016
const COLUMN_WIDTH = 0.15
const COLUMN_GAP = 0.018

@onready var brightness_knob: Knob3D = $Brightness
@onready var color_wheel = $ColorWheel
@onready var modes: Select3D = $Modes
@onready var snap_sound = $SnapSound
@onready var settings = $Settings
@onready var movable = $Movable

var panel: Panel3D
var name_label: Label3D
var colour_caption: Label3D
var white_caption: Label3D
var effects_caption: Label3D
var swatches: Array = []
var wheel_swatch: Button3D
## For lights that only switch: one big key.
var power_key: Button3D
var white_strip: Slider3D
var white_gradient: MeshInstance3D
var effect_chips: Array = []
var _effect_names: Array = []

var active = R.state(false)
var brightness = R.state(0) # 0-255
var color = R.state(color_on)
var show_color_wheel = R.state(true)
var color_wheel_supported = R.state(false)
var show_brightness = R.state(true)
var brightness_supported = R.state(true)
var show_modes = R.state(true)
var modes_supported = R.state(false)
var white_supported := false
var color_temp = null
var effect = null
var _wheel_open := false
var _attributes := {}

func _ready():
	super()

	panel = UI.card(self, Vector2(0.3, 0.16))
	name_label = UI.label(self, "", 18, Vector3.ZERO)
	colour_caption = UI.caption(self, "Colour", Vector3.ZERO)
	white_caption = UI.caption(self, "White", Vector3.ZERO)
	effects_caption = UI.caption(self, "Effects", Vector3.ZERO)

	for entry in SWATCHES:
		var swatch = UI.swatch(self, entry[1], Vector3.ZERO, 0.022)
		swatch.on_button_up.connect(func(): _pick_swatch(entry))
		swatches.append(swatch)
	# The last swatch opens the full colour wheel beside the card
	wheel_swatch = UI.icon_button(self, "palette", Vector3.ZERO, 0.022)
	wheel_swatch.get_node("Body/Panel3D").corner_radius = 0.011
	wheel_swatch.on_button_up.connect(func():
		_wheel_open = not _wheel_open
		_layout()
	)

	power_key = UI.icon_button(self, "power_settings_new", Vector3.ZERO, 0.06)
	power_key.on_button_up.connect(func():
		snap_sound.play()
		_toggle()
	)

	white_strip = UI.slider(self, Vector3.ZERO, COLUMN_WIDTH, 2000, 6500, 50)
	white_strip.emit_interval = 400
	white_strip.get_node("Body/MeshInstance3D").visible = false
	white_gradient = _gradient_strip(Vector2(COLUMN_WIDTH, 0.012))
	white_strip.add_child(white_gradient)
	white_strip.on_value_changed.connect(func(kelvin):
		HomeApi.set_state(entity_id, "on", {"color_temp_kelvin": int(kelvin)})
	)

	brightness_knob.on_pressed.connect(func(_from_afar):
		snap_sound.play()
		_toggle()
	)

	# Start in the "off" look
	_apply_visuals(false)

	if HomeApi.has_connected() == false:
		await HomeApi.on_connect

	icon.value = "lightbulb"
	var stateInfo = await HomeApi.get_state(entity_id)
	set_state(stateInfo)

	remove_child(settings)

	R.effect(func(_arg):
		if show_settings.value:
			add_child(settings)
		elif settings.is_inside_tree():
			remove_child(settings)
			camera_follower.reset()
			App.house.save_all_entities()
	)

	R.effect(func(_arg):
		# Any of these changing re-lays the card out
		var _deps = [show_color_wheel.value, color_wheel_supported.value, show_brightness.value,
			brightness_supported.value, show_modes.value, modes_supported.value]
		_layout()
	)

	modes.on_select.connect(_on_mode_selected)

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

	color_wheel.on_color_changed.connect(func(new_color):
		if color.value == new_color:
			return
		snap_sound.play()
		_send_color(new_color)
	)

	brightness_knob.on_value_changed.connect(func(new_value):
		var value = new_value / 100 * 255
		# light.turn_off rejects brightness; dimming an off light turns it on, like in Home Assistant.
		HomeApi.set_state(entity_id, "on", {"brightness": int(value)})
	)

func set_state(stateInfo):
	if stateInfo == null:
		return

	var attributes = UI.attributes_of(stateInfo)
	_attributes = attributes
	name_label.text = UI.entity_name(entity_id, attributes)

	update_capabilities(attributes)

	active.value = stateInfo["state"] == "on"

	if attributes.get("brightness") != null:
		brightness.value = attributes["brightness"]
		# Don't fight a hand that is still turning it.
		if not brightness_knob.is_turning():
			brightness_knob.value = attributes["brightness"] / 255.0 * 100

	var rgb = attributes.get("rgb_color")
	if rgb is Array and rgb.size() >= 3:
		color.value = Color(rgb[0] / 255.0, rgb[1] / 255.0, rgb[2] / 255.0, 1)
		color_wheel.color = color.value

	color_temp = attributes.get("color_temp_kelvin")
	effect = attributes.get("effect")
	if white_supported:
		white_strip.min = float(attributes.get("min_color_temp_kelvin", 2000))
		white_strip.max = float(attributes.get("max_color_temp_kelvin", 6500))
		if color_temp != null:
			white_strip.value = float(color_temp)

	_apply_visuals(true)
	_select_swatch()
	_select_effect()

## The light's colour as it shows: its own colour when it has one, else a warm yellow.
func _shown_color() -> Color:
	return color.value if color_wheel_supported.value and show_color_wheel.value else color_on

func _apply_visuals(_animate: bool):
	var lit = _shown_color()
	var level = brightness.value / 255.0 if brightness.value != null else 1.0
	icon_color.value = color_off.lerp(lit, level) if active.value else color_off
	# The knob's arc and bulb are lit in the light's own colour, grey while it's off.
	brightness_knob.accent = lit if active.value else Color(0.6, 0.6, 0.6)
	brightness_knob.label_unit = "press to switch off" if active.value else "press to switch on"
	if power_key != null:
		UI.style_key(power_key, lit if active.value else Color(0, 0, 0, 0))

## Detects effect, colour and white support from the entity attributes. Runs on every
## state update so lights whose state arrives after spawn still get their controls.
func update_capabilities(attributes: Dictionary):
	# Only write on change: writes always notify effects, which re-lay the card out.
	var effect_list = attributes.get("effect_list")
	var has_modes = effect_list is Array and effect_list.size() > 0
	var names = effect_list.map(func(e): return str(e)) if has_modes else []
	if names != _effect_names:
		_effect_names = names
		_build_effects()
	if modes_supported.value != has_modes:
		modes_supported.value = has_modes

	var color_modes = attributes.get("supported_color_modes")
	var has_rgb = color_modes is Array and color_modes.any(func(mode): return mode in COLOR_MODES)
	white_supported = color_modes is Array and color_modes.has("color_temp")
	if color_wheel_supported.value != (has_rgb or white_supported):
		color_wheel_supported.value = has_rgb or white_supported

	# Every color mode except "onoff" can be dimmed. Without the attribute we can't tell,
	# so keep the knob rather than hide a control that might work.
	var has_brightness = not (color_modes is Array) or color_modes.any(func(mode): return mode != "onoff")
	if brightness_supported.value != has_brightness:
		brightness_supported.value = has_brightness

func _build_effects():
	for chip in effect_chips:
		chip.queue_free()
	effect_chips = []
	if _effect_names.size() > MAX_EFFECT_CHIPS:
		var options = {}
		for effect_name in _effect_names:
			options[effect_name] = effect_name
		if modes.options != options:
			modes.options = options
		return
	for effect_name in _effect_names:
		var chip = UI.chip(self, effect_name, Vector3.ZERO)
		chip.on_button_up.connect(func(): _on_mode_selected(effect_name))
		effect_chips.append(chip)

# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------

## Knob on the left, the colour, white and effect groups stacked beside it; the card
## fits around whatever this light has.
func _layout():
	var has_knob = show_brightness.value and brightness_supported.value
	var has_colour = show_color_wheel.value and color_wheel_supported.value
	var has_rgb = has_colour and (_attributes.get("supported_color_modes", []) as Array).any(func(mode): return mode in COLOR_MODES)
	var has_white = has_colour and white_supported
	var has_effects = show_modes.value and modes_supported.value
	var use_chips = has_effects and _effect_names.size() <= MAX_EFFECT_CHIPS

	_set_child_visible(brightness_knob, has_knob)
	var has_column = has_colour or has_effects
	var knob_space = brightness_knob.size.x + 0.024 if has_knob else 0.0
	var width = PAD * 2 + knob_space + (COLUMN_WIDTH + (COLUMN_GAP if has_knob else 0.0) if has_column else 0.0)
	width = maxf(width, 0.17)
	var left = -width / 2 + PAD

	# The column, top down
	var top = 0.0
	var y = top - 0.026
	var column_x = left + knob_space + (COLUMN_GAP if has_knob else 0.0)
	_place(colour_caption, has_colour and (has_rgb or has_white), Vector3(column_x, y, 0))
	if has_colour and (has_rgb or has_white):
		y -= 0.02
	for i in swatches.size():
		# Warm and cool white need either colour or white; the rest need colour
		var shown = has_colour and (has_rgb or (has_white and SWATCHES[i][2] > 0))
		_place(swatches[i], shown, Vector3(column_x + 0.011 + i * 0.0275, y, 0))
	_place(wheel_swatch, has_rgb, Vector3(column_x + 0.011 + swatches.size() * 0.0275, y, 0))
	if has_colour:
		y -= 0.026
	_place(white_caption, has_white, Vector3(column_x, y, 0))
	_place(white_strip, has_white, Vector3(column_x + COLUMN_WIDTH / 2, y - 0.018, 0))
	if has_white:
		y -= 0.034
	_place(effects_caption, has_effects, Vector3(column_x, y, 0))
	if has_effects:
		y -= 0.022
	for chip in effect_chips:
		_place(chip, use_chips, Vector3.ZERO)
	if use_chips and not effect_chips.is_empty():
		y -= UI.flow(effect_chips, Vector3(column_x, y, 0), COLUMN_WIDTH)
	_place(modes, has_effects and not use_chips, Vector3(column_x + COLUMN_WIDTH / 2, y - 0.012, 0))
	if has_effects and not use_chips:
		modes.size = Vector3(COLUMN_WIDTH, 0.026, 0.01)
		y -= 0.03

	var column_height = -y + 0.004
	var knob_height = brightness_knob.size.x + 0.03 if has_knob else 0.08
	var body = maxf(column_height, knob_height)
	var name_row = 0.026
	var height = body + name_row + PAD
	# Everything above was laid out from 0 down; shift it so the card is centred
	var shift = height / 2 - name_row - PAD * 0.5
	for node in [colour_caption, white_caption, effects_caption, white_strip, modes, wheel_swatch] + swatches + effect_chips:
		node.position.y += shift
	name_label.position = Vector3(left, height / 2 - 0.018, 0)
	UI.fit_label(name_label, name_label.text, width - PAD * 2)
	brightness_knob.position = Vector3(left + knob_space / 2, shift - body / 2, 0.002)
	UI.resize_card(self, panel, Vector2(width, height))
	# The settings open to the right of the card, the colour wheel to its left
	settings.position = Vector3(width / 2 + 0.16, 0, 0)
	_place(power_key, not has_knob, Vector3(0, -name_row / 2, 0.002))

	# The full colour wheel opens to the left of the card
	_place(color_wheel, has_rgb and _wheel_open, Vector3(-width / 2 - 0.09, 0, 0))
	wheel_swatch.active = _wheel_open
	_apply_visuals(false)

func _place(node: Node3D, shown: bool, at: Vector3):
	if node is Knob3D or node == color_wheel:
		_set_child_visible(node, shown)
	else:
		UI.set_shown(node, shown)
	node.position = at

## Attaches or detaches an optional control, so a hidden one doesn't catch rays.
func _set_child_visible(node: Node, shown: bool):
	if shown and node.get_parent() != self:
		add_child(node)
	elif not shown and node.get_parent() == self:
		remove_child(node)

## Warm to cool white, behind the strip's knob.
func _gradient_strip(strip_size: Vector2) -> MeshInstance3D:
	var gradient = Gradient.new()
	gradient.colors = PackedColorArray([Color("#ffb46b"), Color("#fff3e0"), Color("#dbe8ff")])
	var texture = GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 128
	texture.height = 4
	var material = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_texture = texture
	var mesh = QuadMesh.new()
	mesh.size = strip_size
	var instance = MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.position.z = 0.009
	return instance

# ---------------------------------------------------------------------------
# Colours and effects
# ---------------------------------------------------------------------------

func _pick_swatch(entry: Array):
	snap_sound.play()
	if entry[2] > 0 and white_supported:
		HomeApi.set_state(entity_id, "on", {"color_temp_kelvin": entry[2]})
	else:
		_send_color(entry[1])

func _send_color(new_color: Color):
	HomeApi.set_state(entity_id, "on", {"rgb_color": [int(new_color.r * 255), int(new_color.g * 255), int(new_color.b * 255)]})

## Rings the swatch the light is set to, if it is one of them.
func _select_swatch():
	var mode = str(_attributes.get("color_mode", ""))
	for i in swatches.size():
		var entry = SWATCHES[i]
		var selected = false
		if mode == "color_temp" and entry[2] > 0 and color_temp != null:
			selected = absf(float(color_temp) - entry[2]) < 400
		elif mode != "color_temp" and _attributes.get("rgb_color") != null:
			var c: Color = color.value
			selected = Vector3(c.r - entry[1].r, c.g - entry[1].g, c.b - entry[1].b).length() < SWATCH_MATCH
		UI.set_swatch(swatches[i], selected)

func _select_effect():
	for i in effect_chips.size():
		UI.set_chip(effect_chips[i], _effect_names[i] == str(effect), _shown_color())
	if modes.options.has(str(effect)) and modes.selected != str(effect):
		if modes.on_select.is_connected(_on_mode_selected):
			modes.on_select.disconnect(_on_mode_selected)
		modes.selected = str(effect)
		if not modes.on_select.is_connected(_on_mode_selected):
			modes.on_select.connect(_on_mode_selected)

func _on_mode_selected(option):
	HomeApi.set_state(entity_id, "on", {"effect": option})

func _on_click(event):
	if event.target == self:
		snap_sound.play()
		_toggle()

func quick_action():
	_toggle()

func _toggle():
	HomeApi.set_state(entity_id, "off" if active.value else "on")

func get_options():
	return {
		"color_wheel": show_color_wheel.value,
		"brightness": show_brightness.value,
		"modes": show_modes.value,
	}

func set_options(options):
	if options.has("color_wheel"): show_color_wheel.value = options["color_wheel"]
	if options.has("brightness"): show_brightness.value = options["brightness"]
	if options.has("modes"): show_modes.value = options["modes"]

## A control taken out of the card isn't freed with it.
func _notification(what):
	if what == NOTIFICATION_PREDELETE:
		for node in [brightness_knob, color_wheel]:
			if is_instance_valid(node) and node.get_parent() == null:
				node.queue_free()
