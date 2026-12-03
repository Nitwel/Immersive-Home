@tool
extends Container3D
class_name PullHandle3D
## A blind in a little window, pulled up and down by the bar at its bottom.
##
## Within reach, put a finger on the bar (or just above or below it) and slide it up
## or down. From a distance, point anywhere at the window, hold the trigger (or pinch)
## and move the hand up or down: the bar follows the ray from where it was grabbed.
##
## [member value] is how far it is open, 0 (closed, the blind all the way down) to 100
## (open, rolled up). The bar shows [member value], where the user pulled it; the
## fabric shows [member actual], where the cover really is, and catches up as it
## moves. [member size].x and .y are the window, .z how far the bar stands out.

## Emitted while the bar is pulled, at most every [member emit_interval] ms.
signal on_value_changed(value: float)
## Emitted when the user lets go of the bar: the time to move the cover.
signal on_released(value: float)

const ClickSound = preload ("res://assets/sound/click.wav")
const FingerCollision = preload ("res://lib/utils/touch/finger_collision.gd")

## A finger this close to the bar (in metres, up or down) takes hold of it.
const GRAB_DISTANCE = 0.03
## Ticks every this many percent while pulling.
const DETENT = 10.0
const ROLL_HEIGHT = 0.012
const BAR_HEIGHT = 0.007

@export var accent := Color(0.95, 0.86, 0.66):
	set(new_value):
		accent = new_value
		if is_node_ready():
			_update_colors()

@export_range(0.0, 100.0) var value: float = 100.0:
	set(new_value):
		value = clampf(roundf(new_value), 0.0, 100.0)
		if is_node_ready():
			_update_value()

## Where the cover really is, 0-100; follows [member value] when never set.
var actual = null:
	set(new_value):
		if new_value == null:
			actual = null
		else:
			actual = clampf(float(new_value), 0.0, 100.0)
		if is_node_ready():
			_update_value()

@export var emit_interval: int = 300
@export var disabled: bool = false:
	set(new_value):
		disabled = new_value
		if is_node_ready():
			_update_colors()

var _window: MeshInstance3D
var _fabric: MeshInstance3D
var _roll: MeshInstance3D
var _bar: Node3D
var _bar_material: StandardMaterial3D
var _fabric_material: StandardMaterial3D
var _body: StaticBody3D
var _body_shape: CollisionShape3D
var _area: Area3D
var _area_shape: CollisionShape3D
var _sound: AudioStreamPlayer
var _throttled_changed: Callable

## Pulling: the height on the window where the hand took hold, and the value then.
var _grab_y = null
var _grab_value := 0.0
var _ray: Node3D = null
var _initiator = null
var _finger_type = null

func _init():
	size = Vector3(0.09, 0.11, 0.012)

func _ready():
	_build()
	_update()

func is_pulling() -> bool:
	return _grab_y != null

## Height of the bar's middle for [param for_value], in the window's space.
func bar_y(for_value: float) -> float:
	var bottom = -size.y / 2 + BAR_HEIGHT / 2
	var top = size.y / 2 - ROLL_HEIGHT - BAR_HEIGHT / 2
	return lerpf(bottom, top, for_value / 100.0)

## The value whose bar sits [param height] above where it was grabbed.
func _value_at(height: float) -> float:
	var travel = bar_y(100.0) - bar_y(0.0)
	return _grab_value + (height - _grab_y) / travel * 100.0

func _start_pull(height: float):
	_grab_y = height
	_grab_value = value
	_set_held(true)

func _pull_to(height: float):
	if _grab_y == null:
		return
	_set_from_input(_value_at(height))

func _end_pull():
	if _grab_y == null:
		return
	_grab_y = null
	_ray = null
	_initiator = null
	_finger_type = null
	_set_held(false)
	on_released.emit(value)

func _set_from_input(new_value: float):
	if disabled:
		return
	var old_value = value
	value = new_value
	if is_equal_approx(value, old_value):
		return
	if floorf(old_value / DETENT) != floorf(value / DETENT):
		_tick()

	if emit_interval <= 0:
		on_value_changed.emit(value)
		return
	if !_throttled_changed.is_valid():
		_throttled_changed = ProcessTools.throttle(func(throttled: float): on_value_changed.emit(throttled), emit_interval)
	_throttled_changed.call(value)

func _tick():
	if _sound != null && _sound.is_inside_tree():
		_sound.pitch_scale = randf_range(1.3, 1.5)
		_sound.play()
	if _initiator != null && XRServer.primary_interface != null \
			&& _initiator.type in [_initiator.Type.CONTROLLER_LEFT, _initiator.Type.CONTROLLER_RIGHT]:
		XRServer.primary_interface.trigger_haptic_pulse("haptic", "right_hand" if _initiator.is_right() else "left_hand", 0, 0.25, 0.015, 0)

# ---------------------------------------------------------------------------
# From a distance: hold the trigger and move the ray up or down
# ---------------------------------------------------------------------------

## Where [param ray] meets the window's face, in its space; null if it misses.
func _ray_height(ray: Node3D):
	var origin = to_local(ray.global_position)
	var direction = global_transform.basis.inverse() * -ray.global_transform.basis.z
	var hit = Plane(Vector3.BACK, size.z).intersects_ray(origin, direction)
	return null if hit == null else hit.y

func _on_press_down(event: EventPointer):
	if disabled || event.ray == null:
		return
	var height = _ray_height(event.ray)
	if height == null:
		return
	_ray = event.ray
	_initiator = event.initiator
	_start_pull(height)

## The ray is followed every frame: the pointer only sends press_move after a while.
func _process(_delta):
	if Engine.is_editor_hint() || _ray == null || !is_instance_valid(_ray):
		return
	var height = _ray_height(_ray)
	if height != null:
		_pull_to(height)

func _on_press_up(_event: EventPointer):
	if _ray != null:
		_end_pull()

# ---------------------------------------------------------------------------
# Within reach: slide the bar with a finger
# ---------------------------------------------------------------------------

func _on_touch_enter(event: EventTouch):
	_touch(event)

func _on_touch_move(event: EventTouch):
	_touch(event)

func _on_touch_leave(_event: EventTouch):
	if _finger_type != null:
		_end_pull()

func _touch(event: EventTouch):
	if disabled || event.fingers.is_empty() || _ray != null:
		return
	# Keep following the finger that took hold, while it is there
	for finger in event.fingers:
		if finger.type == _finger_type:
			_pull_to(to_local(finger.area.global_position).y)
			return
	if _finger_type != null:
		_end_pull()
	for finger in event.fingers:
		var height = to_local(finger.area.global_position).y
		if absf(height - bar_y(value)) <= GRAB_DISTANCE:
			_finger_type = finger.type
			_start_pull(height)
			return

## The finger sliding the bar rests on the window's face instead of sinking in.
## Called by the hands' FingerCollision.
func _stick_finger(finger_type: int, tip: Vector3):
	if _finger_type == null or finger_type != _finger_type:
		return null
	var local = to_local(tip)
	return to_global(Vector3(clampf(local.x, -size.x / 2, size.x / 2), local.y, size.z + FingerCollision.TIP_RADIUS))

# ---------------------------------------------------------------------------
# Looks
# ---------------------------------------------------------------------------

func _set_held(held: bool):
	if _bar_material == null:
		return
	_bar_material.emission_enabled = held
	_bar_material.emission = accent * 0.3

func _unshaded(color: Color) -> StandardMaterial3D:
	var material = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	return material

func _build():
	# The window: a pane of evening sky behind the blind
	_window = MeshInstance3D.new()
	_window.mesh = QuadMesh.new()
	_window.material_override = _unshaded(Color(0.36, 0.52, 0.78, 0.45))
	add_child(_window)

	_fabric = MeshInstance3D.new()
	_fabric.mesh = QuadMesh.new()
	_fabric_material = _unshaded(accent)
	_fabric.material_override = _fabric_material
	add_child(_fabric)

	_roll = MeshInstance3D.new()
	_roll.mesh = BoxMesh.new()
	var roll_material = StandardMaterial3D.new()
	roll_material.albedo_color = Color(0.85, 0.85, 0.88)
	roll_material.roughness = 0.4
	_roll.material_override = roll_material
	add_child(_roll)

	# The bar at the blind's bottom, with a pull tab under its middle
	_bar = Node3D.new()
	_bar.name = "Bar"
	add_child(_bar)
	_bar_material = StandardMaterial3D.new()
	_bar_material.albedo_color = Color(0.92, 0.92, 0.95)
	_bar_material.metallic = 0.5
	_bar_material.roughness = 0.3
	var rail = MeshInstance3D.new()
	rail.name = "Rail"
	rail.mesh = BoxMesh.new()
	rail.material_override = _bar_material
	_bar.add_child(rail)
	var tab = MeshInstance3D.new()
	tab.name = "Tab"
	tab.mesh = CapsuleMesh.new()
	tab.material_override = _bar_material
	_bar.add_child(tab)

	_body = StaticBody3D.new()
	# Pointable (interface), and solid to fingers, which rest on the pane
	_body.collision_layer = 2 | FingerCollision.LAYER
	_body.collision_mask = 0
	_body.set_meta("finger_stick", _stick_finger)
	_body_shape = CollisionShape3D.new()
	_body_shape.shape = BoxShape3D.new()
	_body.add_child(_body_shape)
	add_child(_body)

	_area = Area3D.new()
	_area.collision_layer = 4
	_area.collision_mask = 0
	_area_shape = CollisionShape3D.new()
	_area_shape.shape = BoxShape3D.new()
	_area.add_child(_area_shape)
	add_child(_area)

	_sound = AudioStreamPlayer.new()
	_sound.stream = ClickSound
	_sound.volume_db = -14
	add_child(_sound)

func _update():
	if _window == null:
		return
	(_window.mesh as QuadMesh).size = Vector2(size.x, size.y)
	_window.position = Vector3(0, 0, 0.0005)

	(_roll.mesh as BoxMesh).size = Vector3(size.x + 0.006, ROLL_HEIGHT, 0.01)
	_roll.position = Vector3(0, size.y / 2 - ROLL_HEIGHT / 2, 0.005)

	(_bar.get_node("Rail").mesh as BoxMesh).size = Vector3(size.x * 0.96, BAR_HEIGHT, size.z * 0.5)
	_bar.get_node("Rail").position = Vector3(0, 0, size.z * 0.25)
	var tab: CapsuleMesh = _bar.get_node("Tab").mesh
	tab.radius = 0.004
	tab.height = 0.022
	_bar.get_node("Tab").rotation.z = PI / 2
	_bar.get_node("Tab").position = Vector3(0, -BAR_HEIGHT / 2 - 0.004, size.z * 0.75)

	(_body_shape.shape as BoxShape3D).size = Vector3(size.x, size.y, size.z)
	_body_shape.position = Vector3(0, 0, size.z / 2)
	# Fingers count from a little around and in front of it, as they rest on the pane
	(_area_shape.shape as BoxShape3D).size = Vector3(size.x + 0.02, size.y + 0.02, size.z + 0.03)
	_area_shape.position = Vector3(0, 0, (size.z + 0.03) / 2)

	_update_colors()
	_update_value()

func _update_colors():
	if _fabric_material == null:
		return
	_fabric_material.albedo_color = Color(accent, 0.35 if disabled else 0.92)
	_bar.visible = not disabled

func _update_value():
	if _bar == null:
		return
	_bar.position = Vector3(0, bar_y(value), 0)
	# The fabric hangs from the roll down to where the cover really is
	var shown = value if actual == null else actual
	var top = size.y / 2 - ROLL_HEIGHT
	var bottom = bar_y(shown) - BAR_HEIGHT / 2
	(_fabric.mesh as QuadMesh).size = Vector2(size.x, maxf(top - bottom, 0.0005))
	_fabric.position = Vector3(0, (top + bottom) / 2, 0.001)
