extends Node3D
## A camera's picture in a thin dark frame, shared by the camera widget and the device
## card: a red dot and LIVE while it streams, the time of the still otherwise, and an
## icon while there is no picture. Taller pictures are cropped to 4:3; the height
## follows the picture's shape and [signal resized] tells when it changed.

const UI = preload ("../entity_ui.gd")

signal resized

const BADGE_HEIGHT = 0.018
const BORDER = 0.003
const LIVE_COLOR = Color(1.0, 0.3, 0.27)
## Pictures taller than this are cropped to it.
const MIN_ASPECT = 4.0 / 3.0

var entity_id := ""
var width := 0.236:
	set(value):
		width = value
		if is_inside_tree():
			_apply()
## Streams at [member fps] while true, else shows a still refreshed every [member still_interval] s.
var live := false:
	set(value):
		live = value
		if is_inside_tree():
			_restart_timer()
			_apply()
var fps := 10.0:
	set(value):
		fps = value
		if is_inside_tree():
			_restart_timer()
## Seconds between two stills; 0 keeps the picture until the next state update.
var still_interval := 10.0
## Pictures taller than this are cropped to it.
var min_aspect := MIN_ASPECT
## Shown while there is no picture.
var placeholder_icon := "photo_camera"
## Shows the time of the picture in the corner.
var show_time := true
var height := 0.133

var frame: Panel3D
var picture: MeshInstance3D
var placeholder: Label3D
var badge: Panel3D
var dot: Panel3D
var badge_label: Label3D
var http := HTTPRequest.new()
var _timer := Timer.new()
var _url := ""
var _aspect := 16.0 / 9.0
var _texture: Texture2D = null
var _loaded_at := -1
var _available := true

func _ready():
	frame = UI.glass(self, Vector2(width, height))
	frame.corner_radius = 0.006
	frame.fill = Color(0.05, 0.055, 0.065)
	frame.fill_border = Color(1, 1, 1, 0.12)
	frame.material_override.render_priority = 2

	picture = MeshInstance3D.new()
	picture.mesh = QuadMesh.new()
	var material = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.render_priority = 3
	picture.material_override = material
	picture.position.z = 0.0005
	add_child(picture)

	placeholder = UI.label(self, "photo_camera", 28, Vector3(0, 0, 0.001), HORIZONTAL_ALIGNMENT_CENTER, true)
	placeholder.modulate = UI.MUTED_COLOR

	badge = UI.glass(self, Vector2(0.04, BADGE_HEIGHT))
	badge.corner_radius = BADGE_HEIGHT / 2
	badge.fill = Color(0, 0, 0, 0.6)
	badge.fill_border = Color(0, 0, 0, 0)
	badge.material_override.render_priority = 4
	dot = UI.glass(badge, Vector2(0.007, 0.007))
	dot.corner_radius = 0.0035
	dot.fill = LIVE_COLOR
	dot.fill_border = Color(0, 0, 0, 0)
	dot.material_override.render_priority = 5
	dot.position.z = 0.0003
	badge_label = UI.label(badge, "", 10, Vector3(0, 0, 0.0005))
	badge_label.font = UI.CaptionFont

	add_child(http)
	add_child(_timer)
	_timer.timeout.connect(_load)
	_restart_timer()
	_apply()

func set_state(state_info):
	_available = state_info != null and str(state_info["state"]) != "unavailable"
	var url = UI.attributes_of(state_info).get("entity_picture")
	_url = str(url) if url != null and _available else ""
	if _url == "":
		_texture = null
	_apply()
	_load()

## Loads the picture now, e.g. to see the door right after pointing at it.
func _load():
	if _url == "" or not is_inside_tree():
		return
	var texture = await UI.load_image(http, _url)
	if texture == null or not is_inside_tree():
		return
	_texture = texture
	var size = texture.get_size()
	_aspect = size.x / size.y if size.y > 0 else 16.0 / 9.0
	_loaded_at = int(Time.get_unix_time_from_system())
	_apply()

func _restart_timer():
	_timer.stop()
	var wait = 1.0 / maxf(fps, 0.1) if live else still_interval
	if wait > 0:
		_timer.wait_time = wait
		_timer.start()

func _apply():
	var shown_aspect = maxf(_aspect, min_aspect) if _texture != null else 16.0 / 9.0
	var new_height = width / shown_aspect
	var changed = not is_equal_approx(new_height, height)
	height = new_height

	frame.size = Vector2(width + BORDER * 2, height + BORDER * 2)
	(picture.mesh as QuadMesh).size = Vector2(width, height)
	var material: StandardMaterial3D = picture.material_override
	material.albedo_texture = _texture
	# Crop a tall picture to the middle
	var crop = clampf(_aspect / shown_aspect, 0.0, 1.0) if _texture != null else 1.0
	material.uv1_scale = Vector3(1, crop, 1)
	material.uv1_offset = Vector3(0, (1.0 - crop) / 2, 0)
	picture.visible = _texture != null
	placeholder.visible = _texture == null
	placeholder.text = placeholder_icon if _available else "videocam_off"

	badge.visible = _texture != null and (live or (show_time and _loaded_at > 0))
	dot.visible = live
	badge_label.text = "LIVE" if live else UI.format_clock(_loaded_at)
	var text_width = UI.text_width(badge_label.text, 10, UI.CaptionFont)
	var badge_width = text_width + 0.012 + (0.011 if live else 0.0)
	badge.size = Vector2(badge_width, BADGE_HEIGHT)
	badge.position = Vector3(-width / 2 + 0.006 + badge_width / 2, height / 2 - 0.006 - BADGE_HEIGHT / 2, 0.0008)
	dot.position.x = -badge_width / 2 + 0.0095
	badge_label.position.x = -badge_width / 2 + (0.017 if live else 0.006)
	if changed:
		resized.emit()
