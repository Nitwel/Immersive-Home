@tool
extends MeshInstance3D
class_name Panel3D

const PanelMaterial = preload ("panel.material")
const GlassShader = preload ("glass.gdshader")
const BackdropShader = preload ("backdrop.gdshader")

## The app's look, shared by the menu, the widgets and every other panel: dark cards,
## keys a shade lighter, wells (fields, tracks, tiles with a value) a shade darker,
## and orange for what is selected.
const CARD_COLOR = Color(0.11, 0.118, 0.145, 0.96)
const CARD_BORDER = Color(1, 1, 1, 0.1)
const KEY_COLOR = Color(0.17, 0.18, 0.216, 1)
const KEY_BORDER = Color(1, 1, 1, 0.14)
const WELL_COLOR = Color(0.07, 0.075, 0.09)
const WELL_BORDER = Color(1, 1, 1, 0.08)
const ACCENT = Color(0.949, 0.353, 0.22)

## Without a [member fill], a panel looks like a key.
const COLOR = KEY_COLOR
const BORDER_COLOR = KEY_BORDER
const COLOR_ACTIVE = Color(0.36, 0.16, 0.11, 1)
const BORDER_COLOR_ACTIVE = ACCENT
const COLOR_HOVER = Color(0.23, 0.24, 0.28, 1)
const BORDER_COLOR_HOVER = Color(1, 1, 1, 0.3)
## Border solid line and inner fade width in meters at border = 1.0
const BORDER_SIZE = 1.0 / 2000.0
const BORDER_FADE_IN = 5.0 / 2000.0

@export var hovering = false:
	set(value):
		hovering = value
		_update_style()

@export var active = false:
	set(value):
		active = value
		_update_style()

@export var size = Vector2(1, 1):
	set(value):
		size = value
		_update_size()

## Corner radius in meters. Clamped to half the shorter side, so a large value
## gives a pill or circle.
@export var corner_radius = 0.006:
	set(value):
		corner_radius = value
		_update_corner_radius()

## Fills the panel with this colour, edged with [member fill_border], e.g. [constant CARD_COLOR]
## for a background. Fully transparent (the default) gives the key look, which lights up
## while hovered and turns orange while active.
@export var fill := Color(0, 0, 0, 0):
	set(value):
		fill = value
		_update_style()

@export var fill_border := Color(1, 1, 1, 0.1):
	set(value):
		fill_border = value
		_update_style()

## Drawn before everything on it, so it can't cover the keys and labels on it, and
## hides what is behind it (backdrop.gdshader): for a card or a settings panel. Set by
## UI.card and UI.backdrop.
@export var background := false:
	set(value):
		background = value
		_update_background()

## Edges a filled panel in [constant ACCENT] while [member active], e.g. a focused field.
@export var show_active := false:
	set(value):
		show_active = value
		_update_style()

## Border thickness multiplier for BORDER_SIZE / BORDER_FADE_IN.
@export var border = 0.6:
	set(value):
		border = value
		_update_border()

var _priority := 0

func _ready():
	mesh = QuadMesh.new()
	material_override = PanelMaterial.duplicate()
	_priority = material_override.render_priority
	_update_background()
	_update_style()
	_update_size()
	_update_corner_radius()
	_update_border()

func _update_background():
	if material_override == null:
		return
	material_override.render_priority = 1 if background else _priority
	material_override.shader = BackdropShader if background else GlassShader

func _update_border():
	material_override.set_shader_parameter("border_size", border * BORDER_SIZE)
	material_override.set_shader_parameter("border_fade_in", border * BORDER_FADE_IN)

func _update_corner_radius():
	material_override.set_shader_parameter("corner_radius", corner_radius)

func _update_style():
	if material_override == null:
		return
	if fill.a > 0:
		# Pointing at a filled panel lightens it a little
		material_override.set_shader_parameter("color", fill.lightened(0.12) if hovering else fill)
		material_override.set_shader_parameter("border_color", ACCENT if active and show_active else fill_border)
	elif active:
		material_override.set_shader_parameter("color", COLOR_ACTIVE)
		material_override.set_shader_parameter("border_color", BORDER_COLOR_ACTIVE)
	elif hovering:
		material_override.set_shader_parameter("color", COLOR_HOVER)
		material_override.set_shader_parameter("border_color", BORDER_COLOR_HOVER)
	else:
		material_override.set_shader_parameter("color", COLOR)
		material_override.set_shader_parameter("border_color", BORDER_COLOR)

func _update_size():
	mesh.size = size
