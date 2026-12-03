@tool
extends Container3D
class_name Knob3D
## A physical rotary knob, like on an amplifier or an oven.
##
## Within reach it turns like a real one: pinch it with thumb and index finger and
## twist, or circle a fingertip along its rim. From a distance, point at it, hold the
## trigger (or pinch) and twist the wrist: the hand's roll around the ray turns the
## knob one to one. Let go and grab again to turn further, like regripping a real
## knob.
##
## The value sweeps 270° clockwise from [member min] (lower left) to [member max]
## (lower right). Each [member step] is a detent that ticks, and buzzes a controller.
## [member size].x is the diameter, [member size].z how far it stands out.

## Emitted when the user turns the knob, at most every [member emit_interval] ms
## while turning; the last value is always emitted. Setting [member value] from code
## does not emit it.
signal on_value_changed(value: float)
## Emitted when the user lets go of the knob.
signal on_released(value: float)

const ClickSound = preload ("res://assets/sound/click.wav")
const FingerCollision = preload ("res://lib/utils/touch/finger_collision.gd")

## Angle of [member min] and [member max], clockwise from the top.
const SWEEP = deg_to_rad(270.0)
## Wrist roll ignored at the start of a turn, so pressing doesn't already turn it.
const DEADZONE = deg_to_rad(4.0)
## A finger closer to the centre than this (of the radius) doesn't turn it alone.
const MIN_FINGER_RADIUS = 0.35
## Detents faster than this don't each tick.
const TICK_INTERVAL_MS = 35

const TRACK_COLOR = Color(1, 1, 1, 0.18)
@export var accent := Color(1.0, 0.78, 0.3):
	set(new_value):
		accent = new_value
		if is_node_ready():
			_update_arc()

@export var min: float = 0.0:
	set(new_value):
		min = new_value
		if is_node_ready():
			value = value

@export var max: float = 100.0:
	set(new_value):
		max = new_value
		if is_node_ready():
			value = value

@export var step: float = 1.0

@export var value: float = 0.0:
	set(new_value):
		value = _snap(new_value)
		if is_node_ready():
			_update_value()

## Text after the value in the label, e.g. "%" or "°C".
@export var label_unit: String = ""
@export var show_label: bool = true:
	set(new_value):
		show_label = new_value
		if is_node_ready():
			_label.visible = show_label

## How many degrees the knob turns per degree of wrist roll from a distance.
@export var twist_gain: float = 1.0
## Extra speed for fast turns, by hand or wrist: slow turns stay one to one for fine
## control, a quick twist turns up to 1 + acceleration times as far. 0 turns it off,
## right for a thermostat; a light's 0-100 % wants about 2.5.
@export_range(0.0, 5.0, 0.1) var acceleration: float = 0.0
@export var emit_interval: int = 300
@export var disabled: bool = false:
	set(new_value):
		disabled = new_value
		if is_node_ready():
			_update_value()

var _dial: Node3D
var _cap: MeshInstance3D
var _arc: MeshInstance3D
var _label: Label3D
var _body: StaticBody3D
var _body_shape: CollisionShape3D
var _area: Area3D
var _area_shape: CollisionShape3D
var _sound: AudioStreamPlayer
var _throttled_changed: Callable

## Turning from a distance: the ray that holds the knob and how it was turned
## when the press started.
var _ray: Node3D = null
var _initiator = null
var _start_basis := Basis()
var _twisting := false
var _last_roll := 0.0
var _roll := 0.0

## Turning by touch: the angle of the fingers last tick, and which fingers it was.
var _touch_angle = null
var _touch_fingers := []

var _last_tick_ms := 0

## While turning: the value before snapping to a step, so slow turns add up, and how
## fast the hand turns (radians per second, smoothed), for [member acceleration].
var _exact := 0.0
var _speed := 0.0
var _last_touch_usec := 0

## Below this speed a turn is one to one; at the fast one it gets all of [member acceleration].
const SLOW_SPEED = deg_to_rad(60.0)
const FAST_SPEED = deg_to_rad(400.0)
## Time constant of the speed smoothing, so tracking jitter doesn't count as speed.
const SPEED_SMOOTHING = 0.08

func _init():
	size = Vector3(0.06, 0.06, 0.02)

func _ready():
	_build()
	_update()
	_update_value()

func is_turning() -> bool:
	return _ray != null || _touch_angle != null

# ---------------------------------------------------------------------------
# Value and angle
# ---------------------------------------------------------------------------

func _snap(new_value: float) -> float:
	var clamped = clampf(new_value, minf(min, max), maxf(min, max))
	if step > 0:
		clamped = min + roundf((clamped - min) / step) * step
	return clampf(clamped, minf(min, max), maxf(min, max))

## Clockwise angle from the top for [param for_value], -SWEEP/2 at min.
func angle_of(for_value: float) -> float:
	var t = 0.0 if is_equal_approx(max, min) else (for_value - min) / (max - min)
	return -SWEEP / 2 + clampf(t, 0.0, 1.0) * SWEEP

## A hand starts turning: what follows adds to the current value, from rest.
func _start_turn():
	_exact = value
	_speed = 0.0

## The hand turned [param clockwise] radians in [param elapsed] seconds.
func _turn_by_hand(clockwise: float, elapsed: float):
	_exact = clampf(_exact + accelerated(clockwise, elapsed) / SWEEP * (max - min), minf(min, max), maxf(min, max))
	_set_from_input(_exact)

## How far a turn of [param clockwise] radians in [param elapsed] seconds turns the
## knob: as far while slow, up to 1 + [member acceleration] times as far when fast.
func accelerated(clockwise: float, elapsed: float) -> float:
	if acceleration <= 0.0 || elapsed <= 0.0:
		return clockwise
	_speed = lerpf(_speed, absf(clockwise) / elapsed, 1.0 - exp(-elapsed / SPEED_SMOOTHING))
	return clockwise * (1.0 + acceleration * smoothstep(SLOW_SPEED, FAST_SPEED, _speed))

## Turns the knob by [param clockwise] radians, as the user does.
func turn(clockwise: float):
	_set_from_input(value + clockwise / SWEEP * (max - min))

func _set_from_input(new_value: float):
	if disabled:
		return
	var old_value = value
	value = new_value
	if is_equal_approx(value, old_value):
		return

	_tick()

	if emit_interval <= 0:
		on_value_changed.emit(value)
		return
	if !_throttled_changed.is_valid():
		_throttled_changed = ProcessTools.throttle(func(throttled: float): on_value_changed.emit(throttled), emit_interval)
	_throttled_changed.call(value)

## A detent: a soft click, and a short buzz on the controller that turns it.
func _tick():
	var now = Time.get_ticks_msec()
	if now - _last_tick_ms < TICK_INTERVAL_MS:
		return
	_last_tick_ms = now

	if _sound != null && _sound.is_inside_tree():
		_sound.pitch_scale = randf_range(1.6, 1.8)
		_sound.play()

	if _initiator != null && XRServer.primary_interface != null \
			&& _initiator.type in [_initiator.Type.CONTROLLER_LEFT, _initiator.Type.CONTROLLER_RIGHT]:
		XRServer.primary_interface.trigger_haptic_pulse("haptic", "right_hand" if _initiator.is_right() else "left_hand", 0, 0.25, 0.015, 0)

# ---------------------------------------------------------------------------
# From a distance: twist the wrist while holding the trigger
# ---------------------------------------------------------------------------

func _on_press_down(event: EventPointer):
	if disabled || event.ray == null:
		return
	_ray = event.ray
	_initiator = event.initiator
	_start_basis = _ray.global_transform.basis.orthonormalized()
	_start_turn()
	_twisting = false
	_roll = 0.0
	_last_roll = 0.0
	_set_held(true)

func _on_press_up(_event: EventPointer):
	if _ray == null:
		return
	_ray = null
	_initiator = null
	_set_held(false)
	on_released.emit(value)

## Roll of the ray around its own pointing direction since the press, clockwise as
## the user sees it. The pointing direction itself may wander, only the twist counts.
func roll_since_press() -> float:
	if _ray == null || !is_instance_valid(_ray):
		return 0.0
	var current = _ray.global_transform.basis.orthonormalized()
	var delta = Quaternion(_start_basis.inverse() * current)
	# Twist part around the local z axis; the ray points along -z, and a positive
	# turn around an axis pointing away from the viewer looks clockwise.
	return -2.0 * atan2(delta.z, delta.w)

func _process(delta):
	if Engine.is_editor_hint() || _ray == null:
		return

	# Unwrap, so turning past 180° keeps counting instead of jumping back
	var roll = roll_since_press()
	var rolled = wrapf(roll - _last_roll, -PI, PI)
	_last_roll = roll

	if !_twisting:
		_roll += rolled
		if absf(_roll) < DEADZONE:
			return
		_twisting = true
		rolled = _roll - signf(_roll) * DEADZONE

	_turn_by_hand(rolled * twist_gain, delta)

# ---------------------------------------------------------------------------
# Within reach: pinch and twist, or circle a finger along the rim
# ---------------------------------------------------------------------------

func _on_touch_enter(event: EventTouch):
	_touch(event)

func _on_touch_move(event: EventTouch):
	_touch(event)

func _on_touch_leave(_event: EventTouch):
	if _touch_angle != null:
		on_released.emit(value)
	_touch_angle = null
	_touch_fingers = []
	_set_held(false)

func _touch(event: EventTouch):
	if disabled || event.fingers.is_empty():
		return

	var fingers = event.fingers.duplicate()
	fingers.sort_custom(func(a, b): return a.type < b.type)
	var types = fingers.map(func(finger): return finger.type)
	var angle = _fingers_angle(fingers)

	# A different set of fingers starts over, the knob doesn't jump
	if types != _touch_fingers || _touch_angle == null || angle == null:
		_touch_fingers = types
		_touch_angle = angle
		_start_turn()
		_last_touch_usec = Time.get_ticks_usec()
		_set_held(angle != null)
		return

	var turned = wrapf(angle - _touch_angle, -PI, PI)
	_touch_angle = angle
	var now = Time.get_ticks_usec()
	var elapsed = maxf((now - _last_touch_usec) / 1000000.0, 1.0 / 120.0)
	_last_touch_usec = now
	# Angles count counter-clockwise, the knob's value grows clockwise
	_turn_by_hand(-turned, elapsed)

## While fingers turn the knob they stick to it: a finger at the side rests on the
## rim, one in front on the face. Called by the hands' FingerCollision.
func _stick_finger(finger_type: int, tip: Vector3):
	if _touch_angle == null or not _touch_fingers.has(finger_type):
		return null
	var radius = size.x / 2
	var depth = size.z
	var local = to_local(tip)
	var flat = Vector2(local.x, local.y)
	var margin = FingerCollision.TIP_RADIUS
	if flat.length() > radius * 0.75 and local.z <= depth + margin:
		if flat.length() < 0.0001:
			return null
		flat = flat.normalized() * (radius + margin)
		return to_global(Vector3(flat.x, flat.y, clampf(local.z, depth * 0.2, depth)))
	if flat.length() <= radius:
		return to_global(Vector3(local.x, local.y, depth + margin))
	return null

## Angle in the knob's face of what the fingers hold: the line between the first
## two fingers (a pinch twists it), else one finger's position around the centre.
func _fingers_angle(fingers: Array):
	var points = fingers.map(func(finger): var p = to_local(finger.area.global_position); return Vector2(p.x, p.y))
	if points.size() >= 2:
		var between: Vector2 = points[1] - points[0]
		if between.length() < 0.005:
			return null
		return between.angle()
	var point: Vector2 = points[0]
	if point.length() < size.x / 2 * MIN_FINGER_RADIUS:
		return null
	return point.angle()

# ---------------------------------------------------------------------------
# Looks
# ---------------------------------------------------------------------------

## The cap glows a little while it is held.
func _set_held(held: bool):
	if _cap == null:
		return
	var material: StandardMaterial3D = _cap.material_override
	material.emission_enabled = held
	material.emission = accent * 0.25

func _build():
	_dial = Node3D.new()
	_dial.name = "Dial"
	add_child(_dial)

	_cap = MeshInstance3D.new()
	_cap.mesh = CylinderMesh.new()
	_cap.rotation.x = PI / 2
	var material = StandardMaterial3D.new()
	material.albedo_color = Color(0.22, 0.2, 0.28)
	material.metallic = 0.7
	material.roughness = 0.32
	material.rim_enabled = true
	material.rim = 0.4
	_cap.material_override = material
	_dial.add_child(_cap)

	# Ridges around the rim, so it looks like something to grip
	var ridges = MultiMeshInstance3D.new()
	ridges.name = "Ridges"
	ridges.multimesh = MultiMesh.new()
	ridges.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	ridges.multimesh.mesh = BoxMesh.new()
	ridges.material_override = material
	_dial.add_child(ridges)

	var indicator = MeshInstance3D.new()
	indicator.name = "Indicator"
	indicator.mesh = BoxMesh.new()
	var indicator_material = StandardMaterial3D.new()
	indicator_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	indicator_material.albedo_color = Color.WHITE
	indicator.material_override = indicator_material
	_dial.add_child(indicator)

	_arc = MeshInstance3D.new()
	_arc.mesh = ImmediateMesh.new()
	var arc_material = StandardMaterial3D.new()
	arc_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	arc_material.vertex_color_use_as_albedo = true
	arc_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	arc_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_arc.material_override = arc_material
	add_child(_arc)

	_label = Label3D.new()
	_label.pixel_size = 0.001
	_label.font_size = 16
	_label.outline_size = 0
	_label.render_priority = 30
	_label.outline_render_priority = 29
	_label.visible = show_label
	add_child(_label)

	_body = StaticBody3D.new()
	# Pointable (interface), and solid to fingers, which rest on it instead of going in
	_body.collision_layer = 2 | FingerCollision.LAYER
	_body.set_meta("finger_stick", _stick_finger)
	_body.collision_mask = 0
	_body_shape = CollisionShape3D.new()
	_body_shape.shape = CylinderShape3D.new()
	_body_shape.rotation.x = PI / 2
	_body.add_child(_body_shape)
	add_child(_body)

	_area = Area3D.new()
	_area.collision_layer = 4
	_area.collision_mask = 0
	_area_shape = CollisionShape3D.new()
	_area_shape.shape = CylinderShape3D.new()
	_area_shape.rotation.x = PI / 2
	_area.add_child(_area_shape)
	add_child(_area)

	_sound = AudioStreamPlayer.new()
	_sound.stream = ClickSound
	_sound.volume_db = -14
	add_child(_sound)

func _update():
	if _dial == null:
		return
	var radius = size.x / 2
	var depth = size.z

	var cap: CylinderMesh = _cap.mesh
	cap.top_radius = radius * 0.94
	cap.bottom_radius = radius
	cap.height = depth
	cap.radial_segments = 48
	_cap.position = Vector3(0, 0, depth / 2)

	var ridges: MultiMesh = _dial.get_node("Ridges").multimesh
	var count = 36
	(ridges.mesh as BoxMesh).size = Vector3(radius * 0.06, radius * 0.08, depth * 0.8)
	ridges.instance_count = count
	for i in count:
		var angle = TAU * i / count
		var direction = Vector3(sin(angle), cos(angle), 0)
		var placement = Transform3D(Basis(Vector3.BACK, -angle), direction * radius * 0.99 + Vector3(0, 0, depth * 0.45))
		ridges.set_instance_transform(i, placement)

	var indicator: MeshInstance3D = _dial.get_node("Indicator")
	(indicator.mesh as BoxMesh).size = Vector3(radius * 0.09, radius * 0.38, 0.001)
	indicator.position = Vector3(0, radius * 0.6, depth + 0.0006)

	_label.position = Vector3(0, -radius - 0.014, 0.002)

	(_body_shape.shape as CylinderShape3D).radius = radius
	(_body_shape.shape as CylinderShape3D).height = depth
	_body_shape.position = Vector3(0, 0, depth / 2)

	# Fingers count from a bit around and in front of it, so a pinch around the rim works.
	# Fingertips can't go into the knob, so they must count while resting on it.
	(_area_shape.shape as CylinderShape3D).radius = radius + 0.02
	(_area_shape.shape as CylinderShape3D).height = depth + 0.03
	_area_shape.position = Vector3(0, 0, (depth + 0.03) / 2)

	_update_value()

func _update_value():
	if _dial == null:
		return
	_dial.rotation.z = -angle_of(value)
	var text = str(snappedf(value, step)) if step < 1 else str(roundi(value))
	_label.text = (text + " " + label_unit).strip_edges()
	_label.modulate.a = 0.4 if disabled else 1.0
	_update_arc()

## The track around the knob, filled up to the value.
func _update_arc():
	if _arc == null:
		return
	var mesh: ImmediateMesh = _arc.mesh
	mesh.clear_surfaces()
	var inner = size.x / 2 + 0.004
	var outer = inner + 0.004
	var start = -SWEEP / 2
	var current = angle_of(value)
	var segments = 64

	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segments:
		var a0 = start + SWEEP * i / segments
		var a1 = start + SWEEP * (i + 1) / segments
		var filled = TRACK_COLOR * Color(1, 1, 1, 2.2) if disabled else accent
		var color = filled if a1 <= current + 0.0001 else TRACK_COLOR
		var p = [Vector3(sin(a0) * inner, cos(a0) * inner, 0.001), Vector3(sin(a0) * outer, cos(a0) * outer, 0.001),
			Vector3(sin(a1) * inner, cos(a1) * inner, 0.001), Vector3(sin(a1) * outer, cos(a1) * outer, 0.001)]
		for index in [0, 1, 2, 2, 1, 3]:
			mesh.surface_set_color(color)
			mesh.surface_add_vertex(p[index])
	mesh.surface_end()
