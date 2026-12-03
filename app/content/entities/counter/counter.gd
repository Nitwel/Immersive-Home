extends Entity
## counter: an odometer, a tile per digit, with keys to count down and up, and what it
## is and its step in small print below.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

const PAD = 0.016
const TILE = Vector2(0.03, 0.044)
const TILE_GAP = 0.004
const KEY = 0.036
const MIN_WIDTH = 0.17
## The odometer shows at least this many digits.
const MIN_DIGITS = 2
const TILE_COLOR = Color(0.07, 0.075, 0.09)

@onready var click_sound = $ClickSound

var panel: Panel3D
var name_label: Label3D
var down_key: Button3D
var up_key: Button3D
var footer_label: Label3D
var _tiles: Array = []
var _digits: Array = []

var state := "unknown"
var value := 0
var step := 1
var minimum = null
var maximum = null

func _ready():
	super()
	icon.value = "tag"

	panel = UI.card(self, Vector2(MIN_WIDTH, 0.15))
	name_label = UI.label(self, entity_id, 15, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
	name_label.font = UI.CaptionFont
	down_key = UI.icon_button(self, "remove", Vector3.ZERO, KEY)
	up_key = UI.icon_button(self, "add", Vector3.ZERO, KEY)
	footer_label = UI.label(self, "", 10, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
	footer_label.modulate = UI.MUTED_COLOR

	down_key.on_button_up.connect(func(): _count("decrement"))
	up_key.on_button_up.connect(func(): _count("increment"))

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return

	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	var available = state.is_valid_int()
	if available:
		value = int(state)
	step = maxi(int(attributes.get("step", 1)), 1) if str(attributes.get("step", "")).is_valid_int() else 1
	minimum = attributes.get("minimum")
	maximum = attributes.get("maximum")

	var text = str(value) if available else "–"
	_show_digits(text.lpad(MIN_DIGITS, "0") if available and value >= 0 else text)
	footer_label.text = "counter · step %d" % step if step != 1 else "counter"
	for key in [down_key, up_key]:
		key.disabled = not available
	down_key.disabled = not available or (minimum != null and value - step < int(minimum))
	up_key.disabled = not available or (maximum != null and value + step > int(maximum))
	UI.dim_button(down_key, down_key.disabled)
	UI.dim_button(up_key, up_key.disabled)

	_layout(UI.entity_name(entity_id, attributes))

## A tile per character; a digit that changed rolls in from below.
func _show_digits(text: String):
	while _tiles.size() < text.length():
		var tile = UI.glass(self, TILE)
		tile.corner_radius = 0.006
		tile.fill = TILE_COLOR
		tile.fill_border = Color(1, 1, 1, 0.08)
		tile.material_override.render_priority = 2
		var digit = UI.label(tile, "", 30, Vector3(0, 0, 0.001), HORIZONTAL_ALIGNMENT_CENTER)
		digit.font = UI.CaptionFont
		_tiles.append(tile)
		_digits.append(digit)
	while _tiles.size() > text.length():
		_tiles.pop_back().queue_free()
		_digits.pop_back()
	for i in text.length():
		var digit: Label3D = _digits[i]
		if digit.text != text[i]:
			var rolls = digit.text != ""
			digit.text = text[i]
			if rolls:
				digit.position.y = -0.008
				digit.modulate.a = 0.0
				var tween = create_tween().set_parallel(true)
				tween.tween_property(digit, "position:y", 0.0, 0.18).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
				tween.tween_property(digit, "modulate:a", 1.0, 0.18)

func _layout(title: String):
	var digits_width = _tiles.size() * TILE.x + (_tiles.size() - 1) * TILE_GAP
	var width = maxf(MIN_WIDTH, digits_width + PAD * 2)
	var height = PAD * 2 + 0.024 + TILE.y + 0.012 + KEY + 0.022
	var top = height / 2
	var y = top - PAD
	UI.fit_label(name_label, title, width - PAD * 2)
	name_label.position = Vector3(0, y - 0.009, 0)
	y -= 0.024
	var x = -digits_width / 2 + TILE.x / 2
	for tile in _tiles:
		tile.position = Vector3(x, y - TILE.y / 2, 0.0005)
		x += TILE.x + TILE_GAP
	y -= TILE.y + 0.012
	down_key.position = Vector3(-KEY / 2 - 0.006, y - KEY / 2, 0)
	up_key.position = Vector3(KEY / 2 + 0.006, y - KEY / 2, 0)
	y -= KEY
	footer_label.position = Vector3(0, y - 0.012, 0)
	UI.resize_card(self, panel, Vector2(width, height))

func _count(action: String):
	if not state.is_valid_int():
		return
	click_sound.play()
	HomeApi.set_state(entity_id, action)

## Counting up is the shortcut: a tally of coffees, of laps.
func quick_action():
	if not up_key.disabled:
		_count("increment")
