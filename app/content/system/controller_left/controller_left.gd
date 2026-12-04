extends XRController3D

const Pointer = preload ("res://lib/utils/pointer/pointer.gd")
const Initiator = preload ("res://lib/utils/pointer/initiator.gd")
const Finger = preload ("res://lib/utils/touch/finger.gd")
const Touch = preload ("res://lib/utils/touch/touch.gd")
const Collide = preload ("res://lib/utils/touch/collide.gd")
const FingerCollision = preload ("res://lib/utils/touch/finger_collision.gd")
const Entity = preload ("res://content/entities/entity.gd")

@onready var hand = $hand_l
@onready var hand_mesh = $hand_l/Armature/Skeleton3D/mesh_Hand_L
@onready var auto_hand = $AutoHandtracker

@onready var index_tip = $IndexTip
@onready var thumb_tip = $ThumbTip
@onready var middle_tip = $MiddleTip

@onready var map_view_button = $Palm/QuickActions/MapView
@onready var menu_button = $Palm/QuickActions/Menu
@onready var voice_button = $Palm/QuickActions/Voice

@onready var palm = $Palm
@onready var ray: RayCast3D = $Raycast
@onready var quick_actions = $Palm/QuickActions
@onready var entity_settings = $Palm/Settings
@onready var entity_settings_button = $Palm/Settings/SettingsButton

@export var show_grid = false:
	set(value):
		show_grid = value

		if ray != null:
			ray.with_grid = value

var hand_active = false:
	set(value):
		hand_active = value

		if pointer != null:
			pointer.set_physics_process(value)

var initiator: Initiator = Initiator.new()
var collide: Collide
var thumb_area: Area3D
var pointer: Pointer
var press_distance = 0.02
var grip_distance = 0.02

var pressed = false
var grabbed = false

var moving_entity = null

## The hand material (render priority 50/51) erases transparent geometry drawn
## before it. Offset added to the palm buttons' priorities so they draw after the hand.
const PALM_UI_PRIORITY_OFFSET = 50
## Distance between the palm buttons' centres, in meters.
const QUICK_ACTION_SPACING = 0.06

func _notification(what):
	# Out of the tree while the voice assistant is off, so free it with the controller.
	if what == NOTIFICATION_PREDELETE and is_instance_valid(voice_button) and voice_button.get_parent() == null:
		voice_button.free()

func _ready():
	_setup_hand()

	_draw_after_hand(quick_actions)
	_draw_after_hand(entity_settings)

	palm.remove_child(entity_settings)

	# The voice button only shows while the voice assistant is turned on.
	R.effect(func(_arg):
		_layout_quick_actions(Store.settings.state.voice_assistant == true)
	)

	EventSystem.on_ray_enter.connect(func(event: EventPointer):
		if event.initiator.is_right() == true: return
		if moving_entity != null: return

		var entity=_get_entity(event.target)

		if entity != null&&entity.has_method("toggle_settings")&&entity_settings.is_inside_tree() == false:
			palm.add_child(entity_settings)
			moving_entity=entity
	)

	EventSystem.on_ray_leave.connect(func(event: EventPointer):
		if event.initiator.is_right() == true: return
		var entity=_get_entity(event.target)

		if moving_entity != null&&moving_entity == entity&&entity_settings.is_inside_tree():
			palm.remove_child(entity_settings)
			moving_entity=null
	)

	entity_settings_button.on_button_up.connect(func():
		if moving_entity == null:
			return

		moving_entity.toggle_settings()
	)

## Whether the hand tracker reports the hand as active, regardless of its source.
var hand_tracked = false

func _apply_hand_active(value: bool):
	if !value: _release_pinches()
	hand_active = value
	$IndexTip/TouchArea/CollisionShape3D.disabled = !value
	if thumb_area != null:
		thumb_area.get_child(0).disabled = !value
	hand_mesh.visible = value

func _process(_delta):
	# The tracking source can switch between optical and controller data
	# without hand_active_changed firing, so re-check it every frame.
	if hand_tracked:
		var value = _is_hand_simulated() == false
		if value != hand_active:
			_apply_hand_active(value)

	if !hand_active:
		if quick_actions.is_inside_tree(): palm.remove_child(quick_actions)
		return

	if App.camera.global_transform.basis.z.dot(palm.global_transform.basis.x) > 0.85:
		if quick_actions.is_inside_tree() == false: palm.add_child(quick_actions)
	else:
		if quick_actions.is_inside_tree(): palm.remove_child(quick_actions)

func _physics_process(_delta):
	if !hand_active: return

	var distance_trigger = index_tip.global_position.distance_to(thumb_tip.global_position)
	var distance_grab = middle_tip.global_position.distance_to(thumb_tip.global_position)

	var trigger_close = distance_trigger <= press_distance
	var grab_close = distance_grab <= grip_distance

	if trigger_close&&!pressed:
		pointer.pressed(Initiator.EventType.TRIGGER)
		pressed = true
	elif !trigger_close&&pressed:
		pointer.released(Initiator.EventType.TRIGGER)
		pressed = false

	if grab_close&&!grabbed:
		pointer.pressed(Initiator.EventType.GRIP)
		grabbed = true
	elif !grab_close&&grabbed:
		pointer.released(Initiator.EventType.GRIP)
		grabbed = false

## Ends any running pinch, otherwise losing hand tracking mid-pinch leaves the
## pointer pressed/grabbed forever, as no release is detected anymore.
func _release_pinches():
	if pressed:
		pointer.released(Initiator.EventType.TRIGGER)
		pressed = false
	if grabbed:
		pointer.released(Initiator.EventType.GRIP)
		grabbed = false

func _setup_hand():
	TouchManager.add_finger(Finger.Type.INDEX_LEFT, $IndexTip/TouchArea)

	collide = Collide.new(hand, hand_mesh, index_tip.get_node("Marker3D"), Finger.Type.INDEX_LEFT)
	add_child(collide)

	thumb_area = FingerCollision.setup_hand(hand_mesh.get_parent(), false, thumb_tip)

	auto_hand.hand_active_changed.connect(func(hand: int, active: bool):
		if hand != 0: return

		hand_tracked=active
		_apply_hand_active(hand_tracked&&_is_hand_simulated() == false)
	)

	# The tracker only emits hand_active_changed when tracking starts, so when the
	# app starts with controllers it never fires. Start hidden until it does.
	_apply_hand_active(false)

	# The rooms are shown on the Map View.
	map_view_button.on_button_up.connect(func():
		App.miniature.map_view.value=!App.miniature.map_view.value
	)

	menu_button.on_button_up.connect(func():
		App.menu.toggle_open()
	)

	# Push to talk: listens for a command without the wake word.
	voice_button.on_button_up.connect(func():
		if App.main.voice_assistant != null:
			App.main.voice_assistant.listen()
	)

	initiator.type = Initiator.Type.HAND_LEFT
	initiator.node = self

	pointer = Pointer.new(initiator, ray)
	add_child(pointer)

## Lines up the palm buttons, centred: Map, the voice button if [param with_voice],
## and Menu. A hidden button is taken out of the tree, so it can't be pressed.
func _layout_quick_actions(with_voice: bool):
	if with_voice and voice_button.get_parent() == null:
		quick_actions.add_child(voice_button)
	elif not with_voice and voice_button.get_parent() != null:
		quick_actions.remove_child(voice_button)

	var buttons = [map_view_button, voice_button, menu_button] if with_voice else [map_view_button, menu_button]
	for i in buttons.size():
		buttons[i].position.x = (i - (buttons.size() - 1) / 2.0) * QUICK_ACTION_SPACING

func _draw_after_hand(node: Node):
	if node is Label3D:
		node.render_priority += PALM_UI_PRIORITY_OFFSET
		node.outline_render_priority += PALM_UI_PRIORITY_OFFSET
	elif node is GeometryInstance3D and node.material_override != null:
		# Button panel materials are local to scene, so this only affects these buttons.
		node.material_override.render_priority += PALM_UI_PRIORITY_OFFSET

	for child in node.get_children():
		_draw_after_hand(child)

func _is_hand_simulated():
	var hand_trackers = XRServer.get_trackers(XRServer.TRACKER_HAND)

	for tracker in hand_trackers.values():
		if tracker.hand != XRPositionalTracker.TrackerHand.TRACKER_HAND_LEFT:
			continue

		return tracker.hand_tracking_source == XRHandTracker.HAND_TRACKING_SOURCE_CONTROLLER

	return false

func _get_entity(node: Node):
	if node is Entity:
		return node

	if node.get_parent() == null:
		return null

	return _get_entity(node.get_parent())