@tool
extends Node3D
## The voice assistant's card, in the widgets' look: a heading with the mic, level bars
## while it listens, then what it heard and the answer. It grows with the text.

const UI = preload ("res://content/entities/entity_ui.gd")

enum Stage {LISTENING, THINKING, ANSWER, FAILED}

const WIDTH = 0.24
const PAD = 0.014
const BAR_COUNT = 5
const BAR_WIDTH = 0.006
const BAR_GAP = 0.005
const BAR_MIN = 0.006
const BAR_MAX = 0.03
## Mic peak that fills the bars; speech is usually well below full scale.
const LEVEL_FULL = 0.4
const ERROR_COLOR = Color(0.96, 0.45, 0.4)

var panel: Panel3D
var icon_label: Label3D
var caption_label: Label3D
var heard_label: Label3D
var answer_label: Label3D
var bars: Array[Panel3D] = []

var stage := Stage.LISTENING
var _level := 0.0
var _time := 0.0
var _tween: Tween

func _ready():
	panel = UI.backdrop(self, Vector2(WIDTH, 0.1))
	panel.corner_radius = 0.016

	icon_label = UI.label(self, "mic", 18, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	caption_label = UI.caption(self, "", Vector3.ZERO)

	heard_label = UI.label(self, "", 14, Vector3.ZERO)
	heard_label.modulate = UI.MUTED_COLOR
	heard_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	UI.wrap(heard_label, WIDTH - PAD * 2)

	answer_label = UI.label(self, "", 18, Vector3.ZERO)
	answer_label.modulate = UI.TEXT_COLOR
	answer_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	UI.wrap(answer_label, WIDTH - PAD * 2)

	for i in BAR_COUNT:
		var bar: Panel3D = UI.glass(self, Vector2(BAR_WIDTH, BAR_MIN))
		bar.fill = Panel3D.ACCENT
		bar.fill_border = Color(0, 0, 0, 0)
		bar.corner_radius = BAR_WIDTH / 2
		# Over the card, which is drawn first
		bar.material_override.render_priority = 3
		bars.append(bar)

	_layout()

## Shows the card listening, with the bars following the mic.
func listen():
	heard_label.text = ""
	answer_label.text = ""
	_set_stage(Stage.LISTENING)
	_pop_in()

## Shows what was understood while Home Assistant works out an answer.
func heard(text: String):
	heard_label.text = text
	_set_stage(Stage.THINKING)

func answer(text: String):
	answer_label.text = text
	_set_stage(Stage.ANSWER)

func failed(text := "Didn't catch that"):
	answer_label.text = ""
	heard_label.text = text
	_set_stage(Stage.FAILED)

## The mic's peak this frame, 0 to 1, for the level bars.
func set_level(peak: float):
	_level = maxf(_level, clampf(peak / LEVEL_FULL, 0.0, 1.0))

func close():
	if _tween != null:
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(self, "scale", Vector3.ONE * 0.85, 0.15).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)
	_tween.tween_callback(func(): visible = false)

func _pop_in():
	if _tween != null:
		_tween.kill()
	visible = true
	scale = Vector3.ONE * 0.85
	_tween = create_tween()
	_tween.tween_property(self, "scale", Vector3.ONE, 0.2).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK)

func _set_stage(value: Stage):
	stage = value
	match stage:
		Stage.LISTENING:
			caption_label.text = "LISTENING"
			icon_label.text = "mic"
			icon_label.modulate = Panel3D.ACCENT
		Stage.THINKING:
			caption_label.text = "THINKING"
			icon_label.text = "mic"
			icon_label.modulate = UI.MUTED_COLOR
		Stage.ANSWER:
			caption_label.text = "ASSISTANT"
			icon_label.text = "mic"
			icon_label.modulate = UI.MUTED_COLOR
		Stage.FAILED:
			caption_label.text = "ASSISTANT"
			icon_label.text = "error"
			icon_label.modulate = ERROR_COLOR
	_layout()

func _process(delta):
	if not visible or bars.is_empty():
		return

	_time += delta
	# Falls back slowly, so the bars don't flicker between frames
	_level = maxf(_level - delta * 2.5, 0.0)

	for i in BAR_COUNT:
		var shape = 1.0 - absf(i - (BAR_COUNT - 1) / 2.0) / BAR_COUNT
		var amount: float
		if stage == Stage.LISTENING:
			var wobble = 0.75 + 0.25 * sin(_time * 14.0 + i * 1.7)
			amount = maxf(_level * shape * wobble, 0.08 + 0.06 * sin(_time * 3.0 + i))
		else:
			# Thinking: a wave runs through the bars
			amount = 0.15 + 0.35 * maxf(sin(_time * 6.0 - i * 0.9), 0.0)
		bars[i].size = Vector2(BAR_WIDTH, lerpf(BAR_MIN, BAR_MAX, amount))

func _layout():
	var left = -WIDTH / 2 + PAD
	var y = -PAD - 0.008

	icon_label.position = Vector3(left + 0.008, y, 0)
	caption_label.position = Vector3(left + 0.022, y, 0)
	y -= 0.008 + 0.01

	var show_bars = stage == Stage.LISTENING or stage == Stage.THINKING
	for i in BAR_COUNT:
		UI.set_shown(bars[i], show_bars)
		bars[i].position = Vector3((i - (BAR_COUNT - 1) / 2.0) * (BAR_WIDTH + BAR_GAP), y - BAR_MAX / 2, 0)
	if show_bars:
		y -= BAR_MAX + 0.01

	heard_label.visible = heard_label.text != ""
	if heard_label.visible:
		heard_label.position = Vector3(left, y, 0)
		y -= _text_height(heard_label) + 0.008

	answer_label.visible = answer_label.text != ""
	if answer_label.visible:
		answer_label.position = Vector3(left, y, 0)
		y -= _text_height(answer_label) + 0.008

	var height = -y + PAD - 0.008
	panel.size = Vector2(WIDTH, height)
	panel.position = Vector3(0, -height / 2, 0)

static func _text_height(node: Label3D) -> float:
	var font = node.font if node.font != null else UI.DefaultFont
	var size = font.get_multiline_string_size(node.text, HORIZONTAL_ALIGNMENT_LEFT, node.width,
		node.font_size, -1, TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND)
	return size.y * node.pixel_size
