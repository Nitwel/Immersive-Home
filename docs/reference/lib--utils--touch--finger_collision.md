# FingerCollision
**Inherits:** [SkeletonModifier3D](https://docs.godotengine.org/en/stable/classes/class_skeletonmodifier3d.html)

## Description

Keeps the hand's fingertips out of solid things, like a knob.

Each frame, after hand tracking has posed the skeleton, a fingertip-sized sphere is swept from each finger's knuckle to its tracked tip. If it hits a body on the [`LAYER`](#const-LAYER) physics layer, the finger bends so its tip rests on the surface instead of sinking into it. Only what the hand shows changes: hand tracking itself is untouched.  A body can also hold fingers to itself, like a knob being turned: give it the meta `"finger_stick"`, a Callable taking the finger's type and its tip position and returning where the tip should be (a global Vector3), or null to leave it.

## Properties

| Name                                 | Type                                                                                     | Default |
| ------------------------------------ | ---------------------------------------------------------------------------------------- | ------- |
| [_chains](#prop--chains)             | [Array](https://docs.godotengine.org/en/stable/classes/class_array.html)                 | `[]`    |
| [_sphere](#prop--sphere)             | [SphereShape3D](https://docs.godotengine.org/en/stable/classes/class_sphereshape3d.html) |         |
| [_stick_sphere](#prop--stick-sphere) | [SphereShape3D](https://docs.godotengine.org/en/stable/classes/class_sphereshape3d.html) |         |
| [right](#prop-right)                 | [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html)                   | `true`  |

## Methods

| Returns                                                                            | Name                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| ---------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| void                                                                               | [_process_modification_with_delta](#-process-modification-with-delta) ( _delta: [float](https://docs.godotengine.org/en/stable/classes/class_float.html) )                                                                                                                                                                                                                                                                                                        |
| void                                                                               | [_ready](#-ready) (  )                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| [Quaternion](https://docs.godotengine.org/en/stable/classes/class_quaternion.html) | [_rotation_between](#-rotation-between) ( from: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), to: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) )                                                                                                                                                                                                                                                  |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)       | [_setup_chains](#-setup-chains) ( skeleton: [Skeleton3D](https://docs.godotengine.org/en/stable/classes/class_skeleton3d.html) )                                                                                                                                                                                                                                                                                                                                  |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)       | [bend_to](#bend-to) ( skeleton: [Skeleton3D](https://docs.godotengine.org/en/stable/classes/class_skeleton3d.html), knuckle_bone: [int](https://docs.godotengine.org/en/stable/classes/class_int.html), middle_bone: [int](https://docs.godotengine.org/en/stable/classes/class_int.html), tip_bone: [int](https://docs.godotengine.org/en/stable/classes/class_int.html), target: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) ) |
| [Area3D](https://docs.godotengine.org/en/stable/classes/class_area3d.html)         | [setup_hand](#setup-hand) ( skeleton: [Skeleton3D](https://docs.godotengine.org/en/stable/classes/class_skeleton3d.html), is_right: [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html), thumb_tip: [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html) )                                                                                                                                                               |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)       | [tip_target](#tip-target) ( space: [PhysicsDirectSpaceState3D](https://docs.godotengine.org/en/stable/classes/class_physicsdirectspacestate3d.html), finger_type: [int](https://docs.godotengine.org/en/stable/classes/class_int.html), knuckle: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), tip: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) )                                                |

## Constants

### Finger = `<Object>` {#const-Finger}

No description provided yet.

### LAYER = `32` {#const-LAYER}

Physics layer of bodies fingers can't go into (layer 6, "finger_solid").

### STICK_DISTANCE = `0.02` {#const-STICK-DISTANCE}

How far from a sticky body a fingertip is still pulled onto it.

### TIP_RADIUS = `0.008` {#const-TIP-RADIUS}

Radius of a fingertip.

## Property Descriptions

### _chains: [Array](https://docs.godotengine.org/en/stable/classes/class_array.html) {#prop--chains}

[Finger.Type, knuckle, middle joint, tip] bone indices per finger.

### _sphere: [SphereShape3D](https://docs.godotengine.org/en/stable/classes/class_sphereshape3d.html) {#prop--sphere}

No description provided yet.

### _stick_sphere: [SphereShape3D](https://docs.godotengine.org/en/stable/classes/class_sphereshape3d.html) {#prop--stick-sphere}

No description provided yet.

### right: [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) {#prop-right}

Whether the right or the left hand's bones are corrected.

## Method Descriptions

### _process_modification_with_delta (_delta: [float](https://docs.godotengine.org/en/stable/classes/class_float.html)  ) -> void {#-process-modification-with-delta}

No description provided yet.

### _ready ( ) -> void {#-ready}

No description provided yet.

### static _rotation_between (from: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , to: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html)  ) -> [Quaternion](https://docs.godotengine.org/en/stable/classes/class_quaternion.html) {#-rotation-between}

No description provided yet.

### _setup_chains (skeleton: [Skeleton3D](https://docs.godotengine.org/en/stable/classes/class_skeleton3d.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-setup-chains}

No description provided yet.

### static bend_to (skeleton: [Skeleton3D](https://docs.godotengine.org/en/stable/classes/class_skeleton3d.html) , knuckle_bone: [int](https://docs.godotengine.org/en/stable/classes/class_int.html) , middle_bone: [int](https://docs.godotengine.org/en/stable/classes/class_int.html) , tip_bone: [int](https://docs.godotengine.org/en/stable/classes/class_int.html) , target: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#bend-to}

Bends a finger so its tip reaches `target` (in skeleton space): the knuckle turns towards it and the middle joint folds to make up the distance, like a finger pressing on something.

### static setup_hand (skeleton: [Skeleton3D](https://docs.godotengine.org/en/stable/classes/class_skeleton3d.html) , is_right: [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) , thumb_tip: [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html)  ) -> [Area3D](https://docs.godotengine.org/en/stable/classes/class_area3d.html) {#setup-hand}

Gives a hand finger collision, and a touch area on its thumb so it can pinch things like a knob along with the index finger. Returns the thumb's touch area, to turn it off while the hand isn't tracked.

### tip_target (space: [PhysicsDirectSpaceState3D](https://docs.godotengine.org/en/stable/classes/class_physicsdirectspacestate3d.html) , finger_type: [int](https://docs.godotengine.org/en/stable/classes/class_int.html) , knuckle: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , tip: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#tip-target}

Where the tip should be shown, globally, or null where it may stay.
