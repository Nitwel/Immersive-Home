extends StaticBody3D
## Marks where a device really is when its card hangs somewhere else, e.g. a
## Bluetooth proxy hidden behind the TV. Home Assistant locates the tracked devices
## with the scanner here (custom_components/immersive_home/localization/discovery.py).
##
## It is a child of the card but stays where it is when the card moves (top_level),
## device_card.gd keeps it in place. Grabbing it moves only the marker: the grab
## would otherwise bubble up to the card's Movable and move the card along.

const UI = preload ("../entity_ui.gd")

const RADIUS = 0.02
const COLOR = Color(0.35, 0.75, 1.0, 0.85)

var movable: Movable

func _ready():
	top_level = true

	var collision = CollisionShape3D.new()
	collision.shape = SphereShape3D.new()
	collision.shape.radius = RADIUS * 1.5
	add_child(collision)

	var sphere = SphereMesh.new()
	sphere.radius = RADIUS
	sphere.height = RADIUS * 2

	var material = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = COLOR
	sphere.material = material

	var mesh = MeshInstance3D.new()
	mesh.mesh = sphere
	add_child(mesh)

	var label = UI.label(self, "sensors", 28, Vector3(0, RADIUS + 0.018, 0), HORIZONTAL_ALIGNMENT_CENTER, true)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED

	movable = Movable.new()
	movable.lock_rotation = true
	add_child(movable)

func is_grabbed() -> bool:
	return movable != null&&movable.initiator != null

func _on_grab_down(event: EventPointer):
	event.bubbling = false
	movable._on_grab_down(event)

func _on_grab_move(event: EventPointer):
	event.bubbling = false
	movable._on_grab_move(event)

func _on_grab_up(event: EventPointer):
	event.bubbling = false
	movable._on_grab_up(event)
