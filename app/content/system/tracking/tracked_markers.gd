extends Node3D
## Markers for tracked devices (phones, watches: Bermuda BLE, located by Home
## Assistant, see tracking.gd): a dot where each one is, a disc on the floor as wide as it
## is unsure, and its name and room.
##
## Used twice, with different sizes: small in the dollhouse (Map View, dollhouse.gd)
## and life size in the room around you (tracking.gd). Built in Store.house's
## coordinates: meters, floor at y = 0.

## Without an estimate for this many seconds a device counts as lost and is hidden
const STALE_AFTER = 20.0
## How fast the dots glide to a new estimate (per second), estimates come in steps
const FOLLOW = 3.0
const COLORS = [
	Color(0.35, 0.75, 1.0),
	Color(1.0, 0.55, 0.35),
	Color(0.6, 0.9, 0.4),
	Color(0.95, 0.45, 0.8),
	Color(1.0, 0.85, 0.3),
	Color(0.65, 0.55, 1.0),
]
## The kind of estimate for someone an mmWave sensor sees without a tracked device:
## grey, and their room without a probability (the sensor is sure).
const ANONYMOUS = "mmwave"
const ANONYMOUS_COLOR = Color(0.65, 0.65, 0.65)

## Size of a dot, meters
var dot_size := 0.3
## Height the dots float at, meters
var dot_height := 0.9
## The uncertainty disc never gets smaller or larger than this radius, meters
var min_radius := 0.3
var max_radius := 3.0
## Seen through walls and furniture: in the room, the point is seeing where people are
var xray := false
## Label above the dot, in pixels on screen
var label_offset := 30

## Whether the markers are shown at all
var shown := false
var labels_shown := true
## Optional (global position) -> bool: hides markers where it returns false, e.g. off
## the Map View's disc.
var clip := Callable()

## target -> {node, disc, label, position: Vector3, radius: float, updated: float}
var _markers := {}

## Shows [param estimate] (ParticleFilter.estimate(), in the floor plan's house frame)
## for [param target], named [param target_name]. [param house_frame] places the house
## frame in Store.house's coordinates (FloorPlan.get_house_frame).
func update_estimate(target: String, target_name: String, estimate: Dictionary, house_frame: Transform3D):
	var floor_point: Vector2 = estimate.position
	var position = house_frame * Vector3(floor_point.x, 0, floor_point.y)
	position.y = dot_height

	var anonymous = estimate.get("kind") == ANONYMOUS

	var marker = _markers.get(target)
	var first = marker == null
	if first:
		marker = _create_marker(target, ANONYMOUS_COLOR if anonymous else color_of(target))
		_markers[target] = marker

	marker.position = position
	marker.radius = clampf(float(estimate.radius), min_radius * (0.6 if anonymous else 1.0), max_radius)
	marker.updated = _now()

	var room = str(estimate.room)
	var share = float(estimate.rooms.get(room, 0.0))
	if room == "":
		marker.label.text = target_name
	elif anonymous:
		marker.label.text = "%s\n%s" % [target_name, room]
	else:
		marker.label.text = "%s\n%s %d%%" % [target_name, room, roundi(share * 100)]

	# Appear where it is, not glide in from the origin
	if first:
		marker.node.position = position
		marker.disc.scale = Vector3(marker.radius, 1, marker.radius)

	_update_visibility()

## Forgets one device, e.g. when no scanner hears it anymore.
func remove(target: String):
	var marker = _markers.get(target)
	if marker != null:
		marker.node.queue_free()
		_markers.erase(target)

## Forgets every device, e.g. when the connection is gone.
func clear():
	for marker in _markers.values():
		marker.node.queue_free()
	_markers = {}

func set_visibility(markers_shown: bool, with_labels := true, clip_by := Callable()):
	shown = markers_shown
	labels_shown = with_labels
	clip = clip_by
	_update_visibility()

func _process(delta):
	if _markers.is_empty()||!shown||!is_visible_in_tree():
		return

	var weight = 1.0 - exp(-FOLLOW * delta)
	for marker in _markers.values():
		var node: Node3D = marker.node
		node.position = node.position.lerp(marker.position, weight)

		var radius = lerpf(marker.disc.scale.x, marker.radius, weight)
		marker.disc.scale = Vector3(radius, 1, radius)

	_update_visibility()

func _update_visibility():
	var now = _now()
	for marker in _markers.values():
		var node: Node3D = marker.node
		var visible_now = shown&&now - marker.updated < STALE_AFTER
		if visible_now&&clip.is_valid()&&node.is_inside_tree():
			visible_now = clip.call(node.global_position)
		node.visible = visible_now
		marker.label.visible = labels_shown

## A device's color: the same string hash as the Home Assistant cards (trackedColor in
## immersive-home-floor-plan-card.js), so a device has one color everywhere.
static func color_of(target: String) -> Color:
	var value := 0
	for character in target:
		value = (value * 31 + character.unicode_at(0)) & 0xFFFFFFFF
	if value >= 0x80000000:
		value -= 0x100000000
	return COLORS[absi(value) % COLORS.size()]

func _create_marker(_target: String, color: Color) -> Dictionary:
	var node = Node3D.new()
	add_child(node)

	var dot = MeshInstance3D.new()
	var sphere = SphereMesh.new()
	sphere.radius = dot_size / 2.0
	sphere.height = dot_size
	sphere.radial_segments = 12
	sphere.rings = 6
	dot.mesh = sphere
	var dot_material = StandardMaterial3D.new()
	dot_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dot_material.albedo_color = color
	dot_material.no_depth_test = xray
	if xray:
		dot_material.render_priority = 18
	dot.material_override = dot_material
	node.add_child(dot)

	# Unit radius, scaled to the uncertainty
	var disc = MeshInstance3D.new()
	var cylinder = CylinderMesh.new()
	cylinder.top_radius = 1.0
	cylinder.bottom_radius = 1.0
	cylinder.height = 0.01
	cylinder.radial_segments = 32
	cylinder.rings = 1
	disc.mesh = cylinder
	var disc_material = StandardMaterial3D.new()
	disc_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	disc_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	disc_material.albedo_color = Color(color, 0.25)
	disc_material.no_depth_test = xray
	disc_material.render_priority = 2
	disc.material_override = disc_material
	# On the floor below the dot
	disc.position.y = 0.03 - dot_height
	node.add_child(disc)

	# Same size on screen at every distance, facing the viewer, over the walls
	var label = Label3D.new()
	label.font_size = 24
	label.outline_size = 8
	label.outline_modulate = Color(0, 0, 0, 0.6)
	label.modulate = color.lightened(0.4)
	label.pixel_size = 0.001
	label.fixed_size = true
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.render_priority = 20
	label.outline_render_priority = 19
	label.offset = Vector2(0, label_offset)
	node.add_child(label)

	return {"node": node, "disc": disc, "label": label, "position": Vector3(), "radius": min_radius, "updated": 0.0}

func _now() -> float:
	return Time.get_ticks_msec() / 1000.0
