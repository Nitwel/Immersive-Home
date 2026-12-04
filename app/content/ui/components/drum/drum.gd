extends Node3D
class_name Drum3D
## A drum, like the wheels of a combination lock: the value in a dark tile with the
## one before it faded above and the one after faded below. Flick it up or down with
## a finger, or point at it, hold the trigger and drag, to roll it a step per row; tap
## a faded neighbour to step to it. The owner listens to [signal stepped] and sets
## the three texts.

const ClickSound = preload ("res://assets/sound/click.wav")
const CaptionFont = preload ("res://assets/fonts/Montserrat-SemiBold.ttf")
const PanelScene = preload ("res://content/ui/components/panel/panel.tscn")

## -1 to the value before, +1 to the one after.
signal stepped(direction: int)

const TILE_COLOR = Color(0.07, 0.075, 0.09)
const NEIGHBOUR_ALPHA = 0.38
## A move shorter than this (metres) is a tap.
const TAP_SLOP = 0.004

@export var width := 0.04
## Height of one row; the drum is three rows high.
@export var row := 0.034
@export var font_size := 24
@export var disabled := false

var previous_label: Label3D
var current_label: Label3D
var next_label: Label3D
var tile: Panel3D

var _body: StaticBody3D
var _area: Area3D
var _sound: AudioStreamPlayer
var _ray: RayCast3D = null
## Local y where the drag started and how many rows it has rolled since
var _grab_y = null
var _rolled := 0
var _moved := false
var _touching := false

func _ready():
	tile = PanelScene.instantiate()
	add_child(tile)
	tile.size = Vector2(width, row * 1.15)
	tile.corner_radius = 0.006
	tile.fill = TILE_COLOR
	tile.fill_border = Color(1, 1, 1, 0.08)
	tile.material_override.render_priority = 2

	previous_label = _label(font_size - 6, row)
	current_label = _label(font_size, 0)
	next_label = _label(font_size - 6, -row)
	for neighbour in [previous_label, next_label]:
		neighbour.modulate.a = NEIGHBOUR_ALPHA

	var shape = BoxShape3D.new()
	shape.size = Vector3(width, row * 3, 0.01)
	_body = StaticBody3D.new()
	_body.collision_layer = 2
	_body.collision_mask = 0
	var body_shape = CollisionShape3D.new()
	body_shape.shape = shape
	body_shape.position.z = 0.005
	_body.add_child(body_shape)
	add_child(_body)
	_area = Area3D.new()
	_area.collision_layer = 4
	_area.collision_mask = 0
	var area_shape = CollisionShape3D.new()
	area_shape.shape = shape
	area_shape.position.z = 0.005
	_area.add_child(area_shape)
	add_child(_area)

	_sound = AudioStreamPlayer.new()
	_sound.stream = ClickSound
	_sound.volume_db = -14
	add_child(_sound)
	set_process(false)

func _label(size: int, y: float) -> Label3D:
	var node = Label3D.new()
	node.pixel_size = 0.001
	node.font_size = size
	node.font = CaptionFont
	node.outline_size = 0
	node.render_priority = 15
	node.position = Vector3(0, y, 0.001)
	add_child(node)
	return node

## The value and its neighbours; "" for a neighbour there isn't.
func show_values(previous: String, current: String, next: String):
	previous_label.text = previous
	current_label.text = current
	next_label.text = next

## Rolls the labels in from [param direction]'s side, after a step.
func roll(direction: int):
	for node in [previous_label, current_label, next_label]:
		var rest = node.position.y
		node.position.y = rest - direction * row * 0.5
		create_tween().tween_property(node, "position:y", rest, 0.14).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_sound.play()

func _step(direction: int):
	if disabled:
		return
	stepped.emit(direction)
	roll(direction)

# --- dragging ------------------------------------------------------------------

## Where a ray meets the drum's plane, in local coordinates, or null.
func _ray_y(ray: RayCast3D):
	if ray == null or not is_instance_valid(ray):
		return null
	var origin = to_local(ray.global_position)
	var direction = to_local(ray.global_position - ray.global_basis.z) - origin
	if absf(direction.z) < 0.0001:
		return null
	var t = -origin.z / direction.z
	return (origin + direction * t).y if t > 0 else null

func _begin(y: float):
	_grab_y = y
	_rolled = 0
	_moved = false

## Rolls a step for every row the hand moved: down brings the value before into the
## middle, up the one after.
func _drag(y: float):
	if _grab_y == null:
		return
	if absf(y - _grab_y) > TAP_SLOP:
		_moved = true
	var rows = int((y - _grab_y) / row)
	while _rolled < rows:
		_rolled += 1
		_step(-1)
	while _rolled > rows:
		_rolled -= 1
		_step(1)

## A tap on a faded neighbour steps to it.
func _end(y):
	if _grab_y != null and not _moved and y != null:
		if _grab_y > row / 2:
			_step(-1)
		elif _grab_y < -row / 2:
			_step(1)
	_grab_y = null

func _on_press_down(event: EventPointer):
	if disabled or event.ray == null:
		return
	_ray = event.ray
	var y = _ray_y(_ray)
	if y != null:
		_begin(y)
		set_process(true)

func _on_press_up(_event: EventPointer):
	if _ray == null:
		return
	_end(_ray_y(_ray))
	_ray = null
	set_process(false)

func _process(_delta):
	var y = _ray_y(_ray)
	if y != null:
		_drag(y)

func _on_touch_enter(event: EventTouch):
	if disabled or event.fingers.is_empty():
		return
	_touching = true
	_begin(to_local(event.fingers[0].area.global_position).y)

func _on_touch_move(event: EventTouch):
	if _touching and not event.fingers.is_empty():
		_drag(to_local(event.fingers[0].area.global_position).y)

func _on_touch_leave(_event: EventTouch):
	if not _touching:
		return
	_touching = false
	# Where it ended doesn't matter: a tap is one that didn't move
	_end(0.0)
