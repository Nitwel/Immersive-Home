extends Entity
## switch: a rocker like a wall switch, its name and state written on the plate below.
## input_boolean, automation: a slim card with a slide toggle, which for automations
## also says when they last ran.
##
## Within reach, push the rocker's top half to switch it on and the bottom half to switch
## it off. From a distance, click it to toggle. The paddle tilts towards the half that
## is pressed in and an LED above it glows in the accent colour while it's on.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

const ACCENT = Color(1.0, 0.78, 0.3)
const PADDLE_SIZE = Vector3(0.054, 0.08, 0.012)
## The plate around the paddle, with room for the name and state below it.
const PLATE_SIZE = Vector3(0.09, 0.165, 0.008)
const PLATE_TOP = 0.05
## How far the paddle tips towards the pressed half.
const TILT = deg_to_rad(9.0)
## A finger pushing in again sooner than this doesn't toggle again.
const PUSH_COOLDOWN_MS = 400
## Domains that get the slim toggle card rather than the rocker.
const SLIM_DOMAINS = ["input_boolean", "automation"]
const SLIM_SIZE = Vector2(0.22, 0.056)

@onready var snap_sound = $SnapSound

var active = R.state(false)
var available = true

var name_label: Label3D
var state_label: Label3D
var toggle: Button3D

var _slim := false
var _paddle: Node3D
var _paddle_material: StandardMaterial3D
var _led_material: StandardMaterial3D
var _plate_material: StandardMaterial3D
var _tilt_tween: Tween
var _on_mark: Label3D
var _last_push_ms := -PUSH_COOLDOWN_MS

func _ready():
	super()
	_slim = entity_id.split(".")[0] in SLIM_DOMAINS
	if _slim:
		_build_slim()
	else:
		_build()
	_update_looks(false)

	var stateInfo = await HomeApi.get_state(entity_id)

	set_state(stateInfo)

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(stateInfo):
	if stateInfo == null:
		return

	var state = str(stateInfo["state"])
	var attributes = UI.attributes_of(stateInfo)
	active.value = state == "on"
	available = not UI.is_unavailable(state)
	# Only "on" and "off" have a toggle icon; anything else would be an unknown icon name.
	icon.value = "toggle_on" if active.value else "toggle_off"

	var title = UI.entity_name(entity_id, attributes)
	if _slim:
		UI.fit_label(name_label, title, SLIM_SIZE.x - 0.08)
		state_label.text = _subtitle(attributes)
	else:
		name_label.text = title
		state_label.text = _state_text(state, attributes)
	_update_looks(true)

## "On · 1240 W" when the switch reports its power, else the state.
static func _state_text(state: String, attributes: Dictionary) -> String:
	var text = state.capitalize()
	var power = attributes.get("current_power_w", attributes.get("power"))
	if state == "on" and power != null and str(power).is_valid_float():
		text += " · %d W" % roundi(float(power))
	return text

## "automation · ran 21:04", or just the domain.
func _subtitle(attributes: Dictionary) -> String:
	var text = entity_id.split(".")[0]
	var ran = UI.parse_timestamp(attributes.get("last_triggered"))
	if ran > 0:
		var day = UI.format_day(ran)
		text += " · ran " + (UI.format_clock(ran) if day == "Today" else day)
	return text

func _on_click(event):
	if not available:
		return
	# The slim card's toggle handles its own presses
	if event != null and toggle != null and event.target != null and (event.target == toggle or toggle.is_ancestor_of(event.target)):
		return
	snap_sound.play()
	_toggle()

## A finger pushing into the paddle presses the half it touches.
func _on_touch_enter(event: EventTouch):
	if event.target != $TouchArea:
		return
	event.bubbling = false
	if not available or event.fingers.is_empty():
		return

	var now = Time.get_ticks_msec()
	if now - _last_push_ms < PUSH_COOLDOWN_MS:
		return
	_last_push_ms = now

	var turn_on = to_local(event.fingers[0].area.global_position).y > 0
	if turn_on == active.value:
		return
	snap_sound.play()
	_set_on(turn_on)

func quick_action():
	_toggle()

func _toggle():
	_set_on(not active.value)

func _set_on(on: bool):
	# Tip the paddle (or slide the toggle) right away; the light follows the real state
	if _slim:
		UI.set_toggle(toggle, on, ACCENT)
	else:
		_tilt_to(on)
	HomeApi.set_state(entity_id, "on" if on else "off")

# ---------------------------------------------------------------------------
# Looks
# ---------------------------------------------------------------------------

func _build_slim():
	UI.card(self, SLIM_SIZE)
	var left = -SLIM_SIZE.x / 2 + 0.014
	name_label = UI.label(self, entity_id, 14, Vector3(left, 0.008, 0))
	name_label.font = UI.CaptionFont
	state_label = UI.label(self, "", 10, Vector3(left, -0.01, 0))
	state_label.modulate = UI.MUTED_COLOR
	toggle = UI.toggle(self, Vector3(SLIM_SIZE.x / 2 - 0.014 - 0.0525 / 2, 0, 0), 0.03)
	toggle.on_button_up.connect(func():
		if available:
			snap_sound.play()
			_toggle()
	)

func _build():
	_plate_material = _material(Color(0.07, 0.075, 0.09), 0.2, 0.6)
	var plate = _box("Plate", PLATE_SIZE, _plate_material)
	var plate_y = PLATE_TOP - PLATE_SIZE.y / 2
	plate.position = Vector3(0, plate_y, PLATE_SIZE.z / 2)
	add_child(plate)

	# The paddle tilts around its middle, just in front of the plate
	_paddle = Node3D.new()
	_paddle.name = "Paddle"
	_paddle.position = Vector3(0, -0.006, PLATE_SIZE.z + PADDLE_SIZE.z / 2)
	add_child(_paddle)
	_paddle_material = _material(Color(0.19, 0.2, 0.24), 0.3, 0.45)
	_paddle.add_child(_box("Body", PADDLE_SIZE, _paddle_material))

	for mark in [["I", 1], ["O", -1]]:
		var label = Label3D.new()
		label.text = mark[0]
		label.font_size = 28
		label.pixel_size = 0.0005
		label.outline_size = 0
		label.modulate = Color(1, 1, 1, 0.55)
		label.position = Vector3(0, mark[1] * PADDLE_SIZE.y / 4, PADDLE_SIZE.z / 2 + 0.0005)
		_paddle.add_child(label)
		if mark[0] == "I":
			_on_mark = label

	_led_material = _material(Color(0.25, 0.26, 0.3), 0.0, 0.4)
	var led = _box("Led", Vector3(0.03, 0.004, 0.003), _led_material)
	led.position = Vector3(0, PLATE_TOP - 0.009, PLATE_SIZE.z + 0.0015)
	add_child(led)

	# The name and state on the plate, below the paddle
	var front = PLATE_SIZE.z + 0.0005
	name_label = UI.label(self, "", 12, Vector3(0, -0.071, front), HORIZONTAL_ALIGNMENT_CENTER)
	name_label.font = UI.CaptionFont
	UI.wrap(name_label, PLATE_SIZE.x - 0.008)
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	state_label = UI.label(self, "", 10, Vector3(0, -0.1, front), HORIZONTAL_ALIGNMENT_CENTER)
	state_label.modulate = UI.MUTED_COLOR

	var shape = BoxShape3D.new()
	shape.size = Vector3(PLATE_SIZE.x, PLATE_SIZE.y, PLATE_SIZE.z + PADDLE_SIZE.z)
	$CollisionShape3D.shape = shape
	$CollisionShape3D.position = Vector3(0, plate_y, shape.size.z / 2)

	# Where fingers press: the paddle's front and a little in front of it
	var touch_shape = BoxShape3D.new()
	touch_shape.size = Vector3(PADDLE_SIZE.x, PADDLE_SIZE.y, 0.02)
	$TouchArea/CollisionShape3D.shape = touch_shape
	$TouchArea/CollisionShape3D.position = Vector3(0, _paddle.position.y, PLATE_SIZE.z + PADDLE_SIZE.z + 0.004)

func _update_looks(animate: bool):
	if _slim:
		if toggle != null:
			UI.set_toggle(toggle, active.value and available, ACCENT)
			UI.dim_button(toggle, not available)
			name_label.modulate.a = 1.0 if available else 0.45
		return
	if _paddle == null:
		return
	if animate:
		_tilt_to(active.value)
	else:
		_paddle.rotation.x = -TILT if active.value else TILT

	_led_material.emission_enabled = active.value && available
	_led_material.emission = ACCENT
	_led_material.emission_energy_multiplier = 2.0
	_led_material.albedo_color = ACCENT if active.value && available else Color(0.25, 0.26, 0.3)
	_on_mark.modulate = ACCENT if active.value && available else Color(1, 1, 1, 0.55)
	state_label.modulate = ACCENT if active.value && available else UI.MUTED_COLOR

	# An unavailable switch fades, so it doesn't look like it's simply off
	var alpha = 1.0 if available else 0.35
	for material in [_plate_material, _paddle_material]:
		material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED if available else BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color.a = alpha

## Tips the paddle so the half that switches it [param on] is pressed in.
func _tilt_to(on: bool):
	# A positive turn around x brings the top edge forward, so on (top pressed) is negative
	var target = -TILT if on else TILT
	if _tilt_tween != null && _tilt_tween.is_valid():
		_tilt_tween.kill()
	_tilt_tween = create_tween()
	_tilt_tween.tween_property(_paddle, "rotation:x", target, 0.12).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

static func _material(color: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var material = StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = metallic
	material.roughness = roughness
	return material

static func _box(box_name: String, box_size: Vector3, material: Material) -> MeshInstance3D:
	var mesh = BoxMesh.new()
	mesh.size = box_size
	var instance = MeshInstance3D.new()
	instance.name = box_name
	instance.mesh = mesh
	instance.material_override = material
	return instance
