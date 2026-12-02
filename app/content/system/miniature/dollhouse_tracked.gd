extends Node3D
## Tracked devices (phones, watches: Bermuda BLE, see lib/localization) in the
## dollhouse (Map View): a dot where the localization thinks each one is, a disc on
## the floor as wide as it is unsure, and, zoomed in, its name and room.
##
## Fed by miniature.gd with the Localizer's estimates. Built in the dollhouse's
## coordinates: the house's, meters, floor at y = 0.

## Size of a dot, meters in the house
const DOT_SIZE = 0.3
## Dots float at this height, below the dollhouse's cut-away walls (WALL_HEIGHT)
const DOT_HEIGHT = 0.9
## The uncertainty disc never gets smaller or larger than this radius, meters
const MIN_RADIUS = 0.3
const MAX_RADIUS = 3.0
## Without an estimate for this many seconds a device counts as lost and is hidden
const STALE_AFTER = 20.0
## How fast the dots glide to a new estimate (per second), estimates come in steps
const FOLLOW = 3.0
## Labels show from this scale on (panel meters per meter), as dollhouse.gd's
const LABEL_MIN_SCALE = 0.012
const COLORS = [
	Color(0.35, 0.75, 1.0),
	Color(1.0, 0.55, 0.35),
	Color(0.6, 0.9, 0.4),
	Color(0.95, 0.45, 0.8),
	Color(1.0, 0.85, 0.3),
	Color(0.65, 0.55, 1.0),
]

## target -> {node, disc, label, position: Vector3, radius: float, updated: float}
var _markers := {}

var _walls_shown := false
var _labels_shown := false
var _disc = null
var _on_disc: Callable

## Shows [param estimate] (ParticleFilter.estimate(), in the floor plan's house frame)
## for [param target], named [param target_name]. [param house_frame] places the house
## frame in the dollhouse (FloorPlan.get_house_frame).
func update_estimate(target: String, target_name: String, estimate: Dictionary, house_frame: Transform3D):
	var floor_point: Vector2 = estimate.position
	var position = house_frame * Vector3(floor_point.x, 0, floor_point.y)
	position.y = DOT_HEIGHT

	var marker = _markers.get(target)
	var first = marker == null
	if first:
		marker = _create_marker(target)
		_markers[target] = marker

	marker.position = position
	marker.radius = clampf(float(estimate.radius), MIN_RADIUS, MAX_RADIUS)
	marker.updated = _now()

	var room = str(estimate.room)
	var share = float(estimate.rooms.get(room, 0.0))
	marker.label.text = target_name if room == "" else "%s\n%s %d%%" % [target_name, room, roundi(share * 100)]

	# Appear where it is, not glide in from the origin
	if first:
		marker.node.position = position
		marker.disc.scale = Vector3(marker.radius, 1, marker.radius)

## Forgets every device, e.g. when the house changed.
func clear():
	for marker in _markers.values():
		marker.node.queue_free()
	_markers = {}

## Shows the dots at a map's zoom, as dollhouse.gd's set_view: only once the walls
## have grown, labels only zoomed into the rooms, nothing off the map's disc.
func set_view(walls: float, model_scale: float, disc, on_disc: Callable):
	_walls_shown = walls > 0.5
	_labels_shown = model_scale >= LABEL_MIN_SCALE
	_disc = disc
	_on_disc = on_disc
	_update_visibility()

func _process(delta):
	if _markers.is_empty()||!is_visible_in_tree():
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
		var fresh = now - marker.updated < STALE_AFTER
		var shown = _walls_shown&&fresh
		if shown&&_on_disc.is_valid()&&node.is_inside_tree():
			shown = _on_disc.call(node.global_position, _disc)
		node.visible = shown
		marker.label.visible = _labels_shown

func _create_marker(target: String) -> Dictionary:
	var color: Color = COLORS[absi(hash(target)) % COLORS.size()]

	var node = Node3D.new()
	add_child(node)

	var dot = MeshInstance3D.new()
	var sphere = SphereMesh.new()
	sphere.radius = DOT_SIZE / 2.0
	sphere.height = DOT_SIZE
	sphere.radial_segments = 12
	sphere.rings = 6
	dot.mesh = sphere
	var dot_material = StandardMaterial3D.new()
	dot_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dot_material.albedo_color = color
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
	disc_material.render_priority = 2
	disc.material_override = disc_material
	disc.position.y = 0.03 - DOT_HEIGHT
	node.add_child(disc)

	# Same size on screen at every zoom, facing the viewer, over the walls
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
	label.offset = Vector2(0, 30)
	node.add_child(label)

	return {"node": node, "disc": disc, "label": label, "position": Vector3(), "radius": MIN_RADIUS, "updated": 0.0}

func _now() -> float:
	return Time.get_ticks_msec() / 1000.0
