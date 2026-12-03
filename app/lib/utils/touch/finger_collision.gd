extends SkeletonModifier3D
## Keeps the hand's fingertips out of solid things, like a knob.
##
## Each frame, after hand tracking has posed the skeleton, a fingertip-sized sphere
## is swept from each finger's knuckle to its tracked tip. If it hits a body on the
## [constant LAYER] physics layer, the finger bends so its tip rests on the surface
## instead of sinking into it. Only what the hand shows changes: hand tracking
## itself is untouched.
##
## A body can also hold fingers to itself, like a knob being turned: give it the
## meta [code]"finger_stick"[/code], a Callable taking the finger's type and its tip
## position and returning where the tip should be (a global Vector3), or null to
## leave it.

const Finger = preload ("res://lib/utils/touch/finger.gd")

## Physics layer of bodies fingers can't go into (layer 6, "finger_solid").
const LAYER = 1 << 5
## Radius of a fingertip.
const TIP_RADIUS = 0.008
## How far from a sticky body a fingertip is still pulled onto it.
const STICK_DISTANCE = 0.02

## Whether the right or the left hand's bones are corrected.
@export var right := true

## [Finger.Type, knuckle, middle joint, tip] bone indices per finger.
var _chains := []
var _sphere := SphereShape3D.new()
var _stick_sphere := SphereShape3D.new()

## Gives a hand finger collision, and a touch area on its thumb so it can pinch
## things like a knob along with the index finger. Returns the thumb's touch area,
## to turn it off while the hand isn't tracked.
static func setup_hand(skeleton: Skeleton3D, is_right: bool, thumb_tip: Node3D) -> Area3D:
	var modifier = new()
	modifier.name = "FingerCollision"
	modifier.right = is_right
	skeleton.add_child(modifier)

	var area = Area3D.new()
	area.name = "TouchArea"
	area.collision_layer = 0
	area.collision_mask = 4
	var shape = CollisionShape3D.new()
	shape.shape = SphereShape3D.new()
	shape.shape.radius = TIP_RADIUS
	area.add_child(shape)
	thumb_tip.add_child(area)
	TouchManager.add_finger(Finger.Type.THUMB_RIGHT if is_right else Finger.Type.THUMB_LEFT, area)
	return area

func _ready():
	_sphere.radius = TIP_RADIUS
	_stick_sphere.radius = TIP_RADIUS + STICK_DISTANCE

func _setup_chains(skeleton: Skeleton3D):
	var side = "_R" if right else "_L"
	var fingers = [
		[Finger.Type.THUMB_RIGHT if right else Finger.Type.THUMB_LEFT, "Thumb_Proximal", "Thumb_Distal", "Thumb_Tip"],
		[Finger.Type.INDEX_RIGHT if right else Finger.Type.INDEX_LEFT, "Index_Proximal", "Index_Intermediate", "Index_Tip"],
		[Finger.Type.MIDDLE_RIGHT if right else Finger.Type.MIDDLE_LEFT, "Middle_Proximal", "Middle_Intermediate", "Middle_Tip"],
		[Finger.Type.RING_RIGHT if right else Finger.Type.RING_LEFT, "Ring_Proximal", "Ring_Intermediate", "Ring_Tip"],
		[Finger.Type.LITTLE_RIGHT if right else Finger.Type.LITTLE_LEFT, "Little_Proximal", "Little_Intermediate", "Little_Tip"],
	]
	_chains = []
	for finger in fingers:
		var bones = [finger[1], finger[2], finger[3]].map(func(bone_name): return skeleton.find_bone(bone_name + side))
		if not bones.has(-1):
			_chains.append([finger[0]] + bones)

func _process_modification_with_delta(_delta: float):
	var skeleton := get_skeleton()
	if skeleton == null or not is_inside_tree():
		return
	if _chains.is_empty():
		_setup_chains(skeleton)

	var space = get_world_3d().direct_space_state
	var skeleton_to_world := skeleton.global_transform
	for chain in _chains:
		var knuckle = skeleton_to_world * skeleton.get_bone_global_pose(chain[1]).origin
		var tip = skeleton_to_world * skeleton.get_bone_global_pose(chain[3]).origin
		var target = tip_target(space, chain[0], knuckle, tip)
		if target != null:
			bend_to(skeleton, chain[1], chain[2], chain[3], skeleton_to_world.affine_inverse() * target)

## Where the tip should be shown, globally, or null where it may stay.
func tip_target(space: PhysicsDirectSpaceState3D, finger_type: int, knuckle: Vector3, tip: Vector3):
	var target = null

	var query = PhysicsShapeQueryParameters3D.new()
	query.shape = _sphere
	query.collision_mask = LAYER
	query.transform = Transform3D(Basis(), knuckle)
	query.motion = tip - knuckle
	# A knuckle already inside something can't be helped by bending the finger
	if space.intersect_shape(query, 1).is_empty():
		var fractions = space.cast_motion(query)
		if fractions[0] < 1.0:
			target = knuckle + (tip - knuckle) * fractions[0]

	var stick_query = PhysicsShapeQueryParameters3D.new()
	stick_query.shape = _stick_sphere
	stick_query.collision_mask = LAYER
	stick_query.transform = Transform3D(Basis(), tip if target == null else target)
	for hit in space.intersect_shape(stick_query, 4):
		var collider = hit.collider
		if collider != null and collider.has_meta("finger_stick"):
			var stuck = collider.get_meta("finger_stick").call(finger_type, tip)
			if stuck != null:
				return stuck

	return target

## Bends a finger so its tip reaches [param target] (in skeleton space): the knuckle
## turns towards it and the middle joint folds to make up the distance, like a
## finger pressing on something.
static func bend_to(skeleton: Skeleton3D, knuckle_bone: int, middle_bone: int, tip_bone: int, target: Vector3):
	var knuckle_pose = skeleton.get_bone_global_pose(knuckle_bone)
	var middle_pose = skeleton.get_bone_global_pose(middle_bone)
	var p = knuckle_pose.origin
	var m = middle_pose.origin
	var t = skeleton.get_bone_global_pose(tip_bone).origin

	var a = p.distance_to(m)
	var b = m.distance_to(t)
	if a < 0.0001 or b < 0.0001 or p.distance_to(target) < 0.0001:
		return
	var reach = clampf(p.distance_to(target), absf(a - b) + 0.0005, a + b - 0.0005)
	var direction = (target - p).normalized()

	# Fold in the finger's own plane, the way it is already bent
	var axis = (m - p).cross(t - m)
	if axis.length() < 0.000001:
		axis = knuckle_pose.basis.x
	axis = axis.normalized()
	var cos_angle = clampf((a * a + reach * reach - b * b) / (2.0 * a * reach), -1.0, 1.0)
	var angle = acos(cos_angle)
	# The first segment lies on the side of the reach line the middle joint was on
	var side = signf((t - p).cross(m - p).dot(axis))
	if side == 0.0:
		side = -1.0
	var new_m = p + direction.rotated(axis, side * angle) * a
	var new_t = p + direction * reach

	var turn_knuckle = _rotation_between(m - p, new_m - p)
	knuckle_pose.basis = Basis(turn_knuckle) * knuckle_pose.basis
	skeleton.set_bone_global_pose(knuckle_bone, knuckle_pose)

	# The middle joint moved with the knuckle; now fold it towards the tip
	middle_pose = skeleton.get_bone_global_pose(middle_bone)
	var tip_now = skeleton.get_bone_global_pose(tip_bone).origin
	var turn_middle = _rotation_between(tip_now - middle_pose.origin, new_t - middle_pose.origin)
	middle_pose.basis = Basis(turn_middle) * middle_pose.basis
	skeleton.set_bone_global_pose(middle_bone, middle_pose)

static func _rotation_between(from: Vector3, to: Vector3) -> Quaternion:
	if from.length() < 0.000001 or to.length() < 0.000001:
		return Quaternion()
	return Quaternion(from.normalized(), to.normalized())
