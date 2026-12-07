extends Entity
## A whole device placed as one object, shown with more detail the closer you are.
##
## Affordances depend on distance: within arm's reach people expect to touch things,
## further away a ray is noisy and small text can't be read. So the card has three
## stages (see card_views.gd):
##   ORB        far away: the device's icon, glowing while it is on, and one value.
##              A press toggles the main entity, holding it brings the panel to you.
##   SHORTCUTS  pointed at from beyond reach: a bubble per entity around the orb.
##              A press runs the entity's shortcut (toggle, play, ...).
##   TOUCH      within reach: a panel of physical controls, push buttons and sliders,
##              readings as tiles, settings and diagnostics folded below. Pressing an
##              entity opens its full widget beside the panel.
##
## Saved as a single house entity "device_card.<device id>". Everything inside lives in
## its options, see get_options(). Each child is {id, interface?, options?, category?},
## category being Home Assistant's entity category ("config" or "diagnostic").
##
## The card counts as being where the device is (Home Assistant's localization places
## Bluetooth scanners there). If the device is somewhere else, the settings put a
## marker at its real location instead, saved as device_offset. The way the device
## faces can be set in Home Assistant, saved as device_facing.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const BoundingBoxTools = preload ("res://lib/utils/mesh/bounding_box_tools.gd")
const DeviceMarker = preload ("./device_marker.gd")
const CardEntities = preload ("./card_entities.gd")
const CardViews = preload ("./card_views.gd")

enum Stage {ORB, SHORTCUTS, TOUCH}

## Arm's reach plus a little: closer than this the touch panel shows.
const TOUCH_DISTANCE = 0.9
## How fast the distant views turn to face the user.
const FACING_SPEED = 8.0
## Extra distance before going back a stage, so standing at a border doesn't flicker.
const HYSTERESIS = 0.15
## How long the shortcuts stay after the ray left the card.
const HOVER_GRACE = 0.8
## The orb and the shortcuts grow with distance up to this factor, to stay readable
## and easy to hit with a ray that gets noisier the further it reaches.
const MAX_DISTANT_SCALE = 2.2
const DISTANT_SCALE_START = 1.5

const CARD_DEPTH = 0.004
## Children size their widgets once their state arrives, so the pop-out is laid out regularly.
const LAYOUT_INTERVAL = 0.25
const POPOUT_GAP = 0.02
const SETTINGS_SIZE = Vector2(0.2, 0.1)
const PADDING = 0.012
## Where a new marker appears, from the card: a bit below it.
const NEW_MARKER_OFFSET = Vector3(0, -0.12, 0.03)
const FALLBACK_SIZE = Vector3(0.05, 0.05, 0.01)

var title := ""
var device_icon := "widgets"

## Where the device really is, if not at the card: offset from the card's position in
## its unscaled frame, so scaling the card doesn't move it. null: at the card.
var device_offset = null

## The way the device faces, if set on the page in Home Assistant (mmWave sensors):
## the angle on the floor in degrees, 0 facing +z, 90 facing +x. Not turned with the
## card. null: the way the card faces. Only kept here, Home Assistant reads it.
var device_facing = null

## The stage shown. forced_stage pins it (galleries and tests), null follows the user.
var stage: int = Stage.ORB
var forced_stage = null

## Current state of each child entity, by id.
var states := {}
## Whether the touch panel lists the diagnostic entities.
var diagnostics_open := false

var _settings: Node3D
var _elsewhere_button: Button3D
var _marker_hint: Label3D
var _marker: DeviceMarker
var _marker_line: MeshInstance3D

## One entry per child as saved: {id, interface?, options?, category?}
var _children_data: Array = []
var _watched := {}

var _collision: CollisionShape3D
var _views := {}
var _views_queued := false
var _distant_scale := 1.0
## Rotation of the distant views in the card's frame, turning them toward the user's
## head so they are as easy to point at from the side as from the front.
var _facing := Basis()

## The full widget opened from the touch panel, with its close button.
var _popout: Node3D = null
var _popout_root: Node3D
var _popout_close: Button3D
var _layout_timer := 0.0

## Rays that entered the card or one of its parts. Enter events always bubble up to
## the card, but leave events don't reliably (a press resets the pointer's hover
## without one, a rebuilt part leaves with no target), so whether a ray is still on
## the card is asked of the ray itself every frame, see _update_pointed().
var _rays: Array = []
## When a ray was last on the card, for the grace after it left.
var _pointed_at := -INF
## Brought in front of the user by holding the orb.
var _summoned := false
## Where the card rests while it is brought in front of the user (summoned or its
## settings open), null while it is at its place. It is moved there once and stays,
## it doesn't follow the user's head.
var _rest_transform = null
var _returning_to = null
var _move_tween: Tween

func _ready():
	super()
	icon.value = "widgets"

	_collision = get_node("CollisionShape3D")
	_collision.shape = BoxShape3D.new()

	_popout_root = Node3D.new()
	_popout_root.name = "Popout"
	add_child(_popout_root)

	_popout_close = UI.icon_button(_popout_root, "close", Vector3.ZERO, 0.03)
	_popout_close.on_button_up.connect(close_popout)
	UI.set_shown(_popout_close, false)

	_build_settings()
	_build_marker()

	R.effect(func(_arg):
		if show_settings.value:
			close_popout()
			_stop_following()
			_bring_close()
			if _settings.get_parent() == null:
				add_child(_settings)
		elif _settings.get_parent() == self:
			remove_child(_settings)
			_summoned = false
			_send_back()
			if App.house != null:
				App.house.save_all_entities()
		_update_marker_shown()
		_update_settings_position()
	)

	HomeApi.on_connect.connect(_watch_states)
	_rebuild()

func _process(delta):
	_stop_following()
	# Grabbed while brought close or on its way back: where the user puts it is its place now
	if get_node("Movable").initiator != null && (_rest_transform != null || _returning_to != null):
		_rest_transform = null
		_returning_to = null
		if _move_tween != null && _move_tween.is_valid():
			_move_tween.kill()
	_update_marker()

	_update_pointed()
	var target = _target_stage()
	if target != stage:
		_set_stage(target)

	_update_distant_scale(delta)

	_layout_timer -= delta
	if _layout_timer <= 0:
		_layout_timer = LAYOUT_INTERVAL
		_layout_popout()

## house.gd calls this after the card entered the tree, so it rebuilds right away.
func set_options(options):
	if typeof(options) != TYPE_DICTIONARY:
		return

	title = str(options.get("title", ""))
	device_icon = str(options.get("icon", "widgets"))
	# Galleries pin a stage this way; never saved
	if options.has("preview_stage"):
		forced_stage = int(options["preview_stage"])

	_children_data = []
	for data in options.get("children", []):
		if typeof(data) == TYPE_DICTIONARY && data.has("id"):
			_children_data.append(data.duplicate(true))

	device_offset = null
	var offset = options.get("device_offset")
	if offset is Array && offset.size() == 3:
		device_offset = Vector3(float(offset[0]), float(offset[1]), float(offset[2]))

	device_facing = null
	var facing = options.get("device_facing")
	if typeof(facing) == TYPE_FLOAT || typeof(facing) == TYPE_INT:
		device_facing = float(facing)

	if is_node_ready():
		_rebuild()
		_update_marker_shown()

func get_options():
	_sync_popout()
	var options = {
		"version": 2,
		"title": title,
		"icon": device_icon,
		"children": _children_data.duplicate(true),
	}

	# A plain array, so the floor plan readers (localization, cards) need no parsing.
	if device_offset != null:
		options["device_offset"] = [snappedf(device_offset.x, 0.001), snappedf(device_offset.y, 0.001), snappedf(device_offset.z, 0.001)]
	if device_facing != null:
		options["device_facing"] = device_facing

	return options

## The full widgets shown by this card (the opened one, if any), for code that needs
## every placed entity.
func get_child_entities() -> Array:
	return [_popout] if is_instance_valid(_popout) else []

## The children as saved, for the views.
func get_children_data() -> Array:
	return _children_data

## Readings of [param device_class] sensors of this device for the heatmap:
## [{position (global), value, unit}]. The card doesn't keep sensor widgets around.
func get_sensor_readings(device_class: String) -> Array:
	var result = []
	for data in _children_data:
		var state_info = states.get(data["id"])
		if CardEntities.domain_of(data["id"]) != "sensor" || state_info == null:
			continue
		var attributes = CardEntities.attributes_of(state_info)
		if attributes.get("device_class") != device_class || !CardEntities.state_of(state_info).is_valid_float():
			continue
		var unit = attributes.get("unit_of_measurement")
		result.append({"position": device_global_position(), "value": float(CardEntities.state_of(state_info)), "unit": str(unit) if unit != null else ""})
	return result

## Where the device is: at the marker if it is somewhere else, else at the card.
func device_global_position() -> Vector3:
	if device_offset == null:
		return global_position
	return _home_frame() * device_offset

# ---------------------------------------------------------------------------
# Actions, called by the views
# ---------------------------------------------------------------------------

func run_shortcut(child_id: String):
	var action = CardEntities.shortcut(child_id, states.get(child_id))
	if action.is_empty():
		return
	HomeApi.set_state(child_id, action[0], action[1])

func set_slider(child_id: String, value: float):
	var action = CardEntities.slider_call(child_id, value)
	HomeApi.set_state(child_id, action[0], action[1])

## Brings the card in front of the user, so the touch panel can be used from anywhere.
func summon():
	if _summoned || show_settings.value:
		return
	_summoned = true
	_bring_close()
	_rebuild_views()

func dismiss():
	if !_summoned:
		return
	_summoned = false
	close_popout()
	_send_back()
	_rebuild_views()

## Where a card brought close goes: in front of the user's head, like the settings of
## other widgets.
const BRING_DISTANCE = 0.5
const MOVE_TIME = 0.4

## Moves the card once in front of the user, unless it is within reach already. It
## stays there: it doesn't follow the head, so it can be read and touched calmly.
func _bring_close():
	if _rest_transform != null || _distance() <= TOUCH_DISTANCE:
		return
	var camera = App.camera if is_instance_valid(App.camera) else get_viewport().get_camera_3d()
	if camera == null:
		return

	_rest_transform = global_transform
	var front = camera.global_transform.translated_local(Vector3(0, 0, -BRING_DISTANCE))
	var card_scale = global_transform.basis.get_scale()
	_move_to(Transform3D(front.basis.orthonormalized().scaled(card_scale), front.origin))

## Puts a card brought close back to its place.
func _send_back():
	if _rest_transform == null:
		return
	_returning_to = _rest_transform
	_rest_transform = null
	_move_to(_returning_to)
	_move_tween.finished.connect(func(): _returning_to = null)

## Where the card belongs, for saving: its place while it is brought close or on its
## way back, else where it is.
func get_place() -> Transform3D:
	if _rest_transform != null:
		return _rest_transform
	if _returning_to != null:
		return _returning_to
	return global_transform

func _move_to(target: Transform3D):
	if _move_tween != null && _move_tween.is_valid():
		_move_tween.kill()
	_move_tween = create_tween()
	_move_tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_move_tween.tween_property(self, "global_transform", target, MOVE_TIME)

## Entities follow the head while their settings are open (entity.gd); the card is
## moved once instead, see _bring_close().
func _stop_following():
	if camera_follower != null && camera_follower.enabled:
		camera_follower.enabled = false

func is_summoned() -> bool:
	return _summoned

func toggle_diagnostics():
	diagnostics_open = !diagnostics_open
	_rebuild_views()

## Opens the full widget of the child at [param index] beside the touch panel, or
## closes it if it is the one open.
func toggle_popout(index: int):
	if is_instance_valid(_popout) && _popout.get_meta("card_index", -1) == index:
		close_popout()
		return
	close_popout()

	if index < 0 || index >= _children_data.size():
		return
	var data = _children_data[index]
	var child = EntityFactory.create_entity(str(data["id"]), data.get("interface", null))
	if child == null:
		return

	child.set_meta("card_index", index)
	_popout_root.add_child(child)

	# Grabbing the widget moves the whole card: the event bubbles up to the card's Movable.
	var movable = child.get_node_or_null("Movable")
	if movable != null:
		movable.disabled = true

	if data.has("options") && child.has_method("set_options"):
		child.set_options(data["options"])

	_popout = child
	_popout.visible = false
	UI.set_shown(_popout_close, true)
	_layout_timer = 0.0

func close_popout():
	if !is_instance_valid(_popout):
		_popout = null
		return
	_sync_popout()
	_popout_root.remove_child(_popout)
	_popout.queue_free()
	_popout = null
	UI.set_shown(_popout_close, false)
	if App.house != null:
		App.house.save_all_entities()

func popout_index() -> int:
	return _popout.get_meta("card_index", -1) if is_instance_valid(_popout) else -1

## Copies the opened widget's options back into its saved entry.
func _sync_popout():
	if !is_instance_valid(_popout):
		return
	var index = _popout.get_meta("card_index", -1)
	if index < 0 || index >= _children_data.size():
		return
	var data = _children_data[index]
	if _popout.has_method("get_interface"):
		data["interface"] = _popout.get_interface()
	var options = _popout.get_options() if _popout.has_method("get_options") else {}
	if typeof(options) == TYPE_DICTIONARY && !options.is_empty():
		data["options"] = options

# ---------------------------------------------------------------------------
# Stages
# ---------------------------------------------------------------------------

func _target_stage() -> int:
	if forced_stage != null:
		return forced_stage
	if show_settings.value || _summoned:
		return Stage.TOUCH
	# Don't change shape under the hand that carries the card
	if get_node("Movable").initiator != null:
		return stage

	var distance = _distance()
	if distance <= TOUCH_DISTANCE + (HYSTERESIS if stage == Stage.TOUCH else 0.0):
		return Stage.TOUCH
	# Only pointing opens the shortcuts: walking past a card shouldn't change it
	if is_hovered():
		return Stage.SHORTCUTS
	return Stage.ORB

## Distance from the user's head in meters, whatever the card's scale: arm's reach
## doesn't grow with the card.
func _distance() -> float:
	var camera = App.camera if is_instance_valid(App.camera) else get_viewport().get_camera_3d()
	if camera == null:
		return INF
	return camera.global_position.distance_to(global_position)

func is_hovered() -> bool:
	return Time.get_ticks_msec() / 1000.0 - _pointed_at < HOVER_GRACE

func _on_ray_enter(event):
	if event != null && is_instance_valid(event.ray) && !_rays.has(event.ray):
		_rays.append(event.ray)
		_pointed_at = Time.get_ticks_msec() / 1000.0

## Keeps the rays still on the card and drops the others.
func _update_pointed():
	for ray in _rays.duplicate():
		if is_instance_valid(ray) && _ray_on_card(ray):
			_pointed_at = Time.get_ticks_msec() / 1000.0
		else:
			_rays.erase(ray)

## Whether [param ray] points at the card, or holds trigger or grip on a part of it:
## turning a knob keeps the shortcuts open even when the ray drifts off.
func _ray_on_card(ray: RayCast3D) -> bool:
	var pointer = ray.get_meta("pointer") if ray.has_meta("pointer") else null
	if is_instance_valid(pointer):
		if pointer.is_pressed && _is_part(pointer.press_target):
			return true
		if pointer.is_grabbed && _is_part(pointer.grab_target):
			return true
	return ray.enabled && ray.is_colliding() && _is_part(ray.get_collider())

func _is_part(node) -> bool:
	return node is Node && is_instance_valid(node) && (node == self || is_ancestor_of(node))

func _set_stage(new_stage: int):
	if new_stage != Stage.TOUCH:
		close_popout()
		diagnostics_open = false
	stage = new_stage
	_show_stage()

func _show_stage():
	for key in _views:
		UI.set_shown(_views[key], key == stage)
	var view = _views.get(stage)
	if view != null:
		view.refresh()
		view.pop_in()
	_update_collision()
	_update_settings_position()

## Distant stages grow with the distance, the touch panel keeps its size.
## They also turn to face the user's head, upright.
func _update_distant_scale(delta: float):
	var target = 1.0
	if stage != Stage.TOUCH && forced_stage == null:
		target = clampf(_distance() / DISTANT_SCALE_START, 1.0, MAX_DISTANT_SCALE)
	var target_facing = _target_facing()

	var scale_changed = !is_equal_approx(target, _distant_scale)
	var facing_changed = !_facing.is_equal_approx(target_facing)
	if !scale_changed && !facing_changed:
		return
	_distant_scale = move_toward(_distant_scale, target, delta * 2.0)
	_facing = _facing.slerp(target_facing, minf(delta * FACING_SPEED, 1.0)).orthonormalized()
	_apply_distant_transforms()
	_update_collision()

## The rotation, in the card's frame, that turns the views' front (+z) to the user's head.
func _target_facing() -> Basis:
	if forced_stage != null:
		return Basis()
	var camera = App.camera if is_instance_valid(App.camera) else get_viewport().get_camera_3d()
	if camera == null:
		return _facing
	var to_camera = camera.global_position - global_position
	# Straight above or below there is no upright way to face the head
	if to_camera.length_squared() < 0.0001 || absf(to_camera.normalized().y) > 0.99:
		return _facing
	var card_rotation = Basis(global_transform.basis.get_rotation_quaternion())
	return card_rotation.inverse() * Basis.looking_at(to_camera, Vector3.UP, true)

func _apply_distant_transforms():
	for key in _views:
		if key != Stage.TOUCH:
			_views[key].basis = _facing * Basis.from_scale(Vector3.ONE * _distant_scale)

## The card's own collision, for grabbing it, covers the shown view.
func _update_collision():
	var view = _views.get(stage)
	if view == null:
		return
	var bounds: Rect2 = view.bounds
	var distant = stage != Stage.TOUCH
	var factor = _distant_scale if distant else 1.0
	var turn = _facing if distant else Basis()
	_collision.shape.size = Vector3(maxf(bounds.size.x * factor, 0.01), maxf(bounds.size.y * factor, 0.01), CARD_DEPTH)
	var center = Vector3(bounds.get_center().x * factor, bounds.get_center().y * factor, view.back - CARD_DEPTH / 2)
	_collision.transform = Transform3D(turn, turn * center)

func _rebuild():
	close_popout()
	_rebuild_views()
	_watch_states()

func _rebuild_views():
	_views_queued = false
	for key in _views:
		remove_child(_views[key])
		_views[key].queue_free()
	_views = {
		Stage.ORB: CardViews.Orb.new(self),
		Stage.SHORTCUTS: CardViews.Shortcuts.new(self),
		Stage.TOUCH: CardViews.Touch.new(self),
	}
	for key in _views:
		add_child(_views[key])
	_apply_distant_transforms()
	_show_stage()

func _watch_states():
	if !HomeApi.has_connected():
		return
	for data in _children_data:
		var id = str(data["id"])
		if _watched.has(id):
			continue
		_watched[id] = true
		_set_child_state(id, await HomeApi.get_state(id))
		HomeApi.watch_state(id, func(new_state): _set_child_state(id, new_state))

func _set_child_state(id: String, state_info):
	if state_info == null:
		return
	var first = !states.has(id)
	states[id] = state_info

	# What a view shows of an entity (a slider, a row or a tile) depends on its state
	if first:
		if !_views_queued:
			_views_queued = true
			_rebuild_views.call_deferred()
		return

	var view = _views.get(stage)
	if view != null:
		view.refresh()

# ---------------------------------------------------------------------------
# Pop-out
# ---------------------------------------------------------------------------

## Visible bounds of [param child] in its own space.
## While its settings are open the child keeps its last bounds, the panel isn't part of it.
func _measure(child: Node3D) -> AABB:
	if child.show_settings.value && child.has_meta("card_bounds"):
		return child.get_meta("card_bounds")

	var result = BoundingBoxTools.get_visible_bounds(child)
	if result == null:
		result = AABB(-FALLBACK_SIZE / 2, FALLBACK_SIZE)
	child.set_meta("card_bounds", result)
	return result

## The opened widget hangs right of the touch panel, top edges lined up.
func _layout_popout():
	if !is_instance_valid(_popout) || !_views.has(Stage.TOUCH):
		return
	var panel: Rect2 = _views[Stage.TOUCH].bounds
	var box = _measure(_popout)
	var target = Vector3(panel.end.x + POPOUT_GAP - box.position.x, panel.end.y - box.end.y, 0)

	# The camera follower pulls a child out while its settings are open; leave it there.
	if !_popout.show_settings.value && !_popout.position.is_equal_approx(target):
		_popout.position = target
	_popout.visible = true
	_popout_close.position = Vector3(target.x + box.end.x + 0.022, panel.end.y - 0.015, 0)

# ---------------------------------------------------------------------------
# Settings and the device's real location
# ---------------------------------------------------------------------------

func _update_settings_position():
	if _settings == null || !_views.has(Stage.TOUCH):
		return
	var panel: Rect2 = _views[Stage.TOUCH].bounds
	_settings.position = Vector3(panel.end.x + 0.01 + SETTINGS_SIZE.x / 2, panel.end.y - SETTINGS_SIZE.y / 2, _views[Stage.TOUCH].back)

func _build_settings():
	_settings = Node3D.new()
	UI.backdrop(_settings, SETTINGS_SIZE)

	var left = -SETTINGS_SIZE.x / 2 + PADDING
	var right = SETTINGS_SIZE.x / 2 - 0.02
	var top = SETTINGS_SIZE.y / 2 - 0.018

	UI.label(_settings, "Device location", 18, Vector3(left, top, 0.001))
	var close = UI.icon_button(_settings, "close", Vector3(right, top, 0), 0.025)
	close.on_button_up.connect(func(): show_settings.value = false)

	UI.label(_settings, "Not at this card:", 16, Vector3(left, -0.004, 0.001))
	_elsewhere_button = UI.icon_button(_settings, "close", Vector3(right, -0.004, 0), 0.025)
	_elsewhere_button.toggleable = true
	_elsewhere_button.on_toggled.connect(_set_elsewhere)

	_marker_hint = UI.label(_settings, "Move the marker to the device.", 12, Vector3(left, -0.03, 0.001))
	_marker_hint.modulate = Color(1, 1, 1, 0.6)

## Where the card rests: while it is brought in front of the user, the marker stays
## relative to the card's place.
func _home_frame() -> Transform3D:
	var home = global_transform if _rest_transform == null else _rest_transform
	return Transform3D(home.basis.orthonormalized(), home.origin)

func _set_elsewhere(elsewhere: bool):
	if elsewhere == (device_offset != null):
		return

	if elsewhere:
		# Next to the card where the user sees it, which is in front of them while
		# the settings are open.
		var start = global_transform * NEW_MARKER_OFFSET
		device_offset = _home_frame().affine_inverse() * start
	else:
		device_offset = null

	_update_marker_shown()

func _build_marker():
	_marker = DeviceMarker.new()
	add_child(_marker)

	_marker_line = MeshInstance3D.new()
	_marker_line.top_level = true
	_marker_line.mesh = ImmediateMesh.new()
	var material = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = DeviceMarker.COLOR
	_marker_line.material_override = material
	add_child(_marker_line)

## The marker is shown while the settings are open and the device is elsewhere.
func _update_marker_shown():
	if _marker == null:
		return

	var shown = show_settings.value&&device_offset != null
	UI.set_shown(_marker, shown)
	_marker_line.visible = shown
	_marker_hint.visible = device_offset != null

	_elsewhere_button.active = device_offset != null
	_elsewhere_button.label = "check" if device_offset != null else "close"

## Keeps the marker at the device: it follows the card when the card is placed by
## code (loading, lining up the house), but not when the user moves the card or the
## marker, then the offset follows the marker.
func _update_marker():
	if device_offset == null||_marker == null||!_marker.visible:
		return

	var home = _home_frame()
	var card_grabbed = get_node("Movable").initiator != null

	if _marker.is_grabbed()||card_grabbed:
		device_offset = home.affine_inverse() * _marker.global_position
	else:
		_marker.global_position = home * device_offset

	var line: ImmediateMesh = _marker_line.mesh
	line.clear_surfaces()
	line.surface_begin(Mesh.PRIMITIVE_LINES)
	line.surface_add_vertex(global_position)
	line.surface_add_vertex(_marker.global_position)
	line.surface_end()
