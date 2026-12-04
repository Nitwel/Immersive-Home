extends Node3D
## Checks that fingers don't go into a knob: the shown fingertip rests on its
## surface, and while turning it, fingers stick to its rim. Run headless:
##   godot --headless res://test/ui/finger_collision_check.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")
const HandScene = preload ("res://content/system/controller_right/controller_right.tscn")
const Finger = preload ("res://lib/utils/touch/finger.gd")
const FingerCollision = preload ("res://lib/utils/touch/finger_collision.gd")

var _failures := 0
var hand: Node3D
var skeleton: Skeleton3D
var knob
## Shown (after the modifiers) global tip positions, recorded when the skeleton updates.
var _shown_positions := {}

func _check(ok: bool, text: String):
	print("%s  %s" % ["PASS" if ok else "FAIL", text])
	if !ok:
		_failures += 1

func _ready():
	knob = KnobScene.instantiate()
	knob.size = Vector3(0.07, 0.07, 0.02)
	add_child(knob)

	hand = HandScene.instantiate()
	add_child(hand)
	skeleton = hand.get_node("hand_r/Armature/Skeleton3D")
	skeleton.skeleton_updated.connect(func():
		for bone in skeleton.get_bone_count():
			_shown_positions[bone] = skeleton.global_transform * skeleton.get_bone_global_pose(bone).origin
	)
	await _frames()
	_check(skeleton.get_node_or_null("FingerCollision") != null, "the hand has finger collision")

	var index_tip = skeleton.find_bone("Index_Tip_R")
	var thumb_tip = skeleton.find_bone("Thumb_Tip_R")
	var depth = knob.size.z
	var radius = knob.size.x / 2

	# Free in the air, nothing changes
	hand.global_position = Vector3(0.5, 0, 0)
	await _frames()
	var free_index = _tracked(index_tip)
	_check(_shown(index_tip).distance_to(free_index) < 0.0005, "away from the knob the finger is where it's tracked")

	# Push the index finger into the knob's face
	await _move_tip_to(index_tip, Vector3(0, 0, depth * 0.3))
	var shown = _shown(index_tip)
	_check(shown.z >= depth + FingerCollision.TIP_RADIUS * 0.6, "a finger pushed into the face rests on it: tip at z %.3f, face at %.3f" % [shown.z, depth])
	_check(Vector2(shown.x, shown.y).length() < radius, "on the face, not beside the knob: %s" % shown)
	_check(_tracked(index_tip).z < depth, "tracking itself still has the finger inside")
	var attachment: Node3D = hand.get_node("IndexTip")
	_check(attachment.global_position.z >= depth, "the index tip's touch area follows the shown finger: %.3f" % attachment.global_position.z)
	_check(_shown(thumb_tip).distance_to(_tracked(thumb_tip)) < 0.0005, "the thumb, outside, isn't moved")

	# Held by the fingers that turn it, a finger near the rim sticks to it
	await _move_tip_to(index_tip, Vector3(radius + 0.012, 0, depth * 0.5))
	_check(Vector2(_shown(index_tip).x, _shown(index_tip).y).length() > radius + 0.01, "not turning it, a finger beside the knob stays where it is")
	knob._touch_fingers = [Finger.Type.INDEX_RIGHT]
	knob._touch_angle = 0.0
	await _frames()
	var stuck = _shown(index_tip)
	_check(absf(Vector2(stuck.x, stuck.y).length() - (radius + FingerCollision.TIP_RADIUS)) < 0.003, "turning it, the finger sticks to the rim: %.3f from the axis" % Vector2(stuck.x, stuck.y).length())
	knob._touch_angle = null
	knob._touch_fingers = []

	# Bodies that aren't solid to fingers don't stop them
	knob._body.collision_layer = 2
	await _move_tip_to(index_tip, Vector3(0, 0, depth * 0.3))
	_check(_shown(index_tip).z < depth, "things off the finger_solid layer don't stop fingers")

	print("%d failures" % _failures)
	get_tree().quit(_failures)

func _frames():
	# Hand tracking poses the bones every frame; do the same so the skeleton updates
	skeleton.set_bone_pose_rotation(0, skeleton.get_bone_pose_rotation(0))
	for i in 4:
		skeleton.set_bone_pose_rotation(0, skeleton.get_bone_pose_rotation(0))
		await get_tree().physics_frame
		await get_tree().process_frame

## Moves the whole hand so the tracked tip of [param bone] is at [param point].
func _move_tip_to(bone: int, point: Vector3):
	hand.global_position += point - _tracked(bone)
	await _frames()

func _tracked(bone: int) -> Vector3:
	var pose = skeleton.global_transform
	var parent = bone
	var chain = []
	while parent != -1:
		chain.push_front(parent)
		parent = skeleton.get_bone_parent(parent)
	for b in chain:
		pose = pose * skeleton.get_bone_pose(b)
	return pose.origin

func _shown(bone: int) -> Vector3:
	return _shown_positions.get(bone, Vector3.INF)
