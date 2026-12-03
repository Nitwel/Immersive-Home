extends Entity
## button, input_button, scene, script: a push button on a little plate.
##
## Within reach, push the cap in with a fingertip: it travels with the finger and
## fires once it is most of the way in, then wants to come back out before it fires
## again. From a distance, click it. The ring around the cap flashes when it fires.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const FingerCollision = preload ("res://lib/utils/touch/finger_collision.gd")

const ACCENT = Color(0.45, 0.75, 1.0)
const PLATE_SIZE = Vector3(0.09, 0.1, 0.008)
const CAP_RADIUS = 0.024
const CAP_HEIGHT = 0.012
## How far the cap goes in, and how far it must go to fire / come back out to re-arm.
const TRAVEL = 0.008
const FIRE_AT = 0.65
const REARM_AT = 0.3
## The cap sits this far above the plate's middle, the name below it.
const CAP_Y = 0.012

## Icons on the cap when the name is written below it.
const DOMAIN_ICONS = {"scene": "palette", "script": "code", "input_button": "radio_button_checked"}

@onready var click_sound = $ClickSound

var available = true
## The name, or null when the button's friendly_name is an "icon:" one.
var name_label: Label3D

var _plate: MeshInstance3D
var _cap: Node3D
var _cap_icon: Label3D
var _ring_material: StandardMaterial3D
var _plate_material: StandardMaterial3D
var _cap_material: StandardMaterial3D
var _armed := true
var _pushing := false
var _flash: Tween
var _spring: Tween

func _ready():
	super()
	icon.value = DOMAIN_ICONS.get(entity_id.split(".")[0], "radio_button_checked")
	_build()

	var stateInfo = await HomeApi.get_state(entity_id)

	set_state(stateInfo)

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state):
	if state == null:
		return

	var attributes = UI.attributes_of(state)
	available = str(state.get("state", "")) != "unavailable"
	var title = UI.entity_name(entity_id, attributes)

	# "icon:power_settings_new" puts that icon on the cap and no name below
	if title.begins_with("icon:"):
		_cap_icon.text = title.substr(5)
		name_label.visible = false
		_fit_plate(false)
	else:
		_cap_icon.text = icon.value
		name_label.text = title
		name_label.visible = true
		_fit_plate(true)

	var alpha = 1.0 if available else 0.35
	for material in [_plate_material, _cap_material]:
		material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED if available else BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color.a = alpha
	_cap_icon.modulate.a = alpha
	name_label.modulate.a = 0.85 * alpha

func _on_click(_event):
	if not available:
		return
	_sink(1.0)
	_spring_back(0.08)
	_fire()

## A fingertip pushing the cap in: it follows the finger, and fires most of the way in.
func _on_touch_enter(event: EventTouch):
	_touch(event)

func _on_touch_move(event: EventTouch):
	_touch(event)

func _on_touch_leave(event: EventTouch):
	if event.target != $TouchArea:
		return
	event.bubbling = false
	_pushing = false
	_armed = true
	_spring_back(0.0)

func _touch(event: EventTouch):
	if event.target != $TouchArea:
		return
	event.bubbling = false
	if not available or event.fingers.is_empty():
		return

	var front = PLATE_SIZE.z + CAP_HEIGHT
	var depth = 0.0
	for finger in event.fingers:
		var tip = to_local(finger.area.global_position)
		depth = maxf(depth, clampf((front - tip.z) / TRAVEL, 0.0, 1.0))
	_pushing = true
	_sink(depth)

	if depth >= FIRE_AT and _armed:
		_armed = false
		_fire()
	elif depth <= REARM_AT:
		_armed = true

func quick_action():
	_fire()

func _fire():
	click_sound.play()
	HomeApi.set_state(entity_id, "pressed")
	# The ring flashes and fades
	if _flash != null and _flash.is_valid():
		_flash.kill()
	_ring_material.emission_energy_multiplier = 3.0
	_flash = create_tween()
	_flash.tween_property(_ring_material, "emission_energy_multiplier", 0.25, 0.7).set_ease(Tween.EASE_OUT)

## Pushes the cap in by [param amount] of its travel.
func _sink(amount: float):
	if _spring != null and _spring.is_valid():
		_spring.kill()
	_cap.position.z = PLATE_SIZE.z + CAP_HEIGHT / 2 - amount * TRAVEL

func _spring_back(delay: float):
	if _spring != null and _spring.is_valid():
		_spring.kill()
	_spring = create_tween()
	_spring.tween_interval(delay)
	_spring.tween_property(_cap, "position:z", PLATE_SIZE.z + CAP_HEIGHT / 2, 0.15).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

# ---------------------------------------------------------------------------
# Looks
# ---------------------------------------------------------------------------

func _build():
	_plate_material = _material(Color(0.07, 0.075, 0.09), 0.2, 0.6)
	_plate = MeshInstance3D.new()
	_plate.mesh = BoxMesh.new()
	_plate.material_override = _plate_material
	add_child(_plate)
	_fit_plate(true)

	# A ring of light around the cap, glowing softly until it fires
	_ring_material = _material(ACCENT, 0.0, 0.4)
	_ring_material.emission_enabled = true
	_ring_material.emission = ACCENT
	_ring_material.emission_energy_multiplier = 0.25
	var ring = MeshInstance3D.new()
	ring.name = "Ring"
	var torus = TorusMesh.new()
	torus.inner_radius = CAP_RADIUS + 0.0015
	torus.outer_radius = CAP_RADIUS + 0.004
	torus.rings = 48
	ring.mesh = torus
	ring.material_override = _ring_material
	ring.rotation.x = PI / 2
	ring.scale = Vector3(1, 0.4, 1)
	ring.position = Vector3(0, CAP_Y, PLATE_SIZE.z)
	add_child(ring)

	_cap = Node3D.new()
	_cap.name = "Cap"
	_cap.position = Vector3(0, CAP_Y, PLATE_SIZE.z + CAP_HEIGHT / 2)
	add_child(_cap)
	_cap_material = _material(Color(0.2, 0.21, 0.26), 0.35, 0.4)
	var cap_mesh = MeshInstance3D.new()
	var cylinder = CylinderMesh.new()
	cylinder.top_radius = CAP_RADIUS * 0.93
	cylinder.bottom_radius = CAP_RADIUS
	cylinder.height = CAP_HEIGHT
	cylinder.radial_segments = 48
	cap_mesh.mesh = cylinder
	cap_mesh.rotation.x = PI / 2
	cap_mesh.material_override = _cap_material
	_cap.add_child(cap_mesh)

	_cap_icon = UI.label(_cap, icon.value, 26, Vector3(0, 0, CAP_HEIGHT / 2 + 0.0005), HORIZONTAL_ALIGNMENT_CENTER, true)
	_cap_icon.modulate = Color(1, 1, 1, 0.9)

	name_label = UI.label(self, "", 14, Vector3(0, -PLATE_SIZE.y / 2 + 0.019, PLATE_SIZE.z + 0.0005), HORIZONTAL_ALIGNMENT_CENTER)
	UI.wrap(name_label, PLATE_SIZE.x - 0.01)
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	# Where fingers push: in front of the cap, down to the end of its travel
	var touch_shape = CylinderShape3D.new()
	touch_shape.radius = CAP_RADIUS + 0.004
	touch_shape.height = TRAVEL + 0.02
	$TouchArea/CollisionShape3D.shape = touch_shape
	$TouchArea/CollisionShape3D.rotation.x = PI / 2
	$TouchArea/CollisionShape3D.position = Vector3(0, CAP_Y, PLATE_SIZE.z + CAP_HEIGHT - TRAVEL + touch_shape.height / 2)

	# The bottom of the travel is solid to fingers, so a push stops there
	var stop = StaticBody3D.new()
	stop.name = "Stop"
	stop.collision_layer = FingerCollision.LAYER
	stop.collision_mask = 0
	var stop_shape = CollisionShape3D.new()
	stop_shape.shape = CylinderShape3D.new()
	stop_shape.shape.radius = CAP_RADIUS
	stop_shape.shape.height = PLATE_SIZE.z + CAP_HEIGHT - TRAVEL
	stop_shape.rotation.x = PI / 2
	stop_shape.position = Vector3(0, CAP_Y, stop_shape.shape.height / 2)
	stop.add_child(stop_shape)
	add_child(stop)

## The plate holds the cap and, [param with_name], the name below it; without, it is
## square around the cap.
func _fit_plate(with_name: bool):
	var plate_size = PLATE_SIZE if with_name else Vector3(PLATE_SIZE.x, PLATE_SIZE.x, PLATE_SIZE.z)
	var centre_y = 0.0 if with_name else CAP_Y
	(_plate.mesh as BoxMesh).size = plate_size
	_plate.position = Vector3(0, centre_y, PLATE_SIZE.z / 2)
	var shape = BoxShape3D.new()
	shape.size = Vector3(plate_size.x, plate_size.y, PLATE_SIZE.z + CAP_HEIGHT)
	$CollisionShape3D.shape = shape
	$CollisionShape3D.position = Vector3(0, centre_y, shape.size.z / 2)

static func _material(color: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var material = StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = metallic
	material.roughness = roughness
	return material
