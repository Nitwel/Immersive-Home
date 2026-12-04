# EntitySnapping
**Inherits:** [RefCounted](https://docs.godotengine.org/en/stable/classes/class_refcounted.html)

## Description

Snaps an entity into line while it is moved with one hand and draws guides for what it lined up with, see Movable.snapping.

Each frame it adjusts the transform the hand asks for, so it holds while close and lets go once moved further away. In order: upright: tilted less than UPRIGHT_ANGLE, the entity stands straight. facing:  turned less than FACING_ANGLE from a nearby entity, or from a wall it is close to, it faces the same way. wall:    its back closer than WALL_DISTANCE to a wall it faces away from, it sits on the wall. align:   its top, middle or bottom less than ALIGN_DISTANCE from those of a nearby entity, it moves to the same height. Facing the same way and side by side it also lines up its left, middle or right edge and its back with the other entity. Entities are measured by what they draw (BoundingBoxTools.get_visible_bounds), the others once when the move starts as they don't move meanwhile.

## Properties

| Name                           | Type                                                                                               | Default                |
| ------------------------------ | -------------------------------------------------------------------------------------------------- | ---------------------- |
| [_bounds](#prop--bounds)       | [AABB](https://docs.godotengine.org/en/stable/classes/class_aabb.html)                             |                        |
| [_guides](#prop--guides)       | [MeshInstance3D](https://docs.godotengine.org/en/stable/classes/class_meshinstance3d.html)         | `null`                 |
| [_lines](#prop--lines)         | [PackedVector3Array](https://docs.godotengine.org/en/stable/classes/class_packedvector3array.html) | `PackedVector3Array()` |
| [_material](#prop--material)   | [StandardMaterial3D](https://docs.godotengine.org/en/stable/classes/class_standardmaterial3d.html) | `null`                 |
| [_mesh](#prop--mesh)           | [ImmediateMesh](https://docs.godotengine.org/en/stable/classes/class_immediatemesh.html)           | `null`                 |
| [_neighbors](#prop--neighbors) | [Array](https://docs.godotengine.org/en/stable/classes/class_array.html)                           | `[]`                   |
| [_node](#prop--node)           | [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html)                         | `null`                 |
| [_walls](#prop--walls)         | [Array](https://docs.godotengine.org/en/stable/classes/class_array.html)                           | `[]`                   |

## Methods

| Returns                                                                                            | Name                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| -------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html)                       | [_align](#-align) ( target: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html), yaw: [float](https://docs.godotengine.org/en/stable/classes/class_float.html), half: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), on_wall: [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) )                                                                                                |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)                       | [_column_guide](#-column-guide) ( center: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), half: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), right: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), neighbor: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html), side: [int](https://docs.godotengine.org/en/stable/classes/class_int.html) ) |
| [float](https://docs.godotengine.org/en/stable/classes/class_float.html)                           | [_distance_to_wall](#-distance-to-wall) ( point: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), wall: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) )                                                                                                                                                                                                                                                   |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)                       | [_draw_guides](#-draw-guides) (  )                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| [float](https://docs.godotengine.org/en/stable/classes/class_float.html)                           | [_flat_distance](#-flat-distance) ( a: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), b: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) )                                                                                                                                                                                                                                                                |
| [StandardMaterial3D](https://docs.godotengine.org/en/stable/classes/class_standardmaterial3d.html) | [_guide_material](#-guide-material) (  )                                                                                                                                                                                                                                                                                                                                                                                                                              |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)                       | [_height_guide](#-height-guide) ( center: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), half: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), right: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), neighbor: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html), side: [int](https://docs.godotengine.org/en/stable/classes/class_int.html) ) |
| [Array](https://docs.godotengine.org/en/stable/classes/class_array.html)                           | [_house_walls](#-house-walls) (  )                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)                       | [_line](#-line) ( from: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), to: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) )                                                                                                                                                                                                                                                                              |
| [AABB](https://docs.godotengine.org/en/stable/classes/class_aabb.html)                             | [_measure](#-measure) ( node: [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html) )                                                                                                                                                                                                                                                                                                                                                            |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)                       | [_snap_to_wall](#-snap-to-wall) ( target: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html), yaw: [float](https://docs.godotengine.org/en/stable/classes/class_float.html), half: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) )                                                                                                                                                                   |
| [float](https://docs.godotengine.org/en/stable/classes/class_float.html)                           | [_snap_yaw](#-snap-yaw) ( target: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html), yaw: [float](https://docs.godotengine.org/en/stable/classes/class_float.html) )                                                                                                                                                                                                                                                               |
| [float](https://docs.godotengine.org/en/stable/classes/class_float.html)                           | [_yaw](#-yaw) ( basis: [Basis](https://docs.godotengine.org/en/stable/classes/class_basis.html) )                                                                                                                                                                                                                                                                                                                                                                     |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)                       | [begin](#begin) ( node: [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html) )                                                                                                                                                                                                                                                                                                                                                                  |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)                       | [begin_with](#begin-with) ( node: [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html), others: [Array](https://docs.godotengine.org/en/stable/classes/class_array.html), walls: [Array](https://docs.godotengine.org/en/stable/classes/class_array.html), guide_parent: [Node](https://docs.godotengine.org/en/stable/classes/class_node.html) )                                                                                               |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)                       | [clear_guides](#clear-guides) (  )                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)                       | [end](#end) (  )                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| [PackedVector3Array](https://docs.godotengine.org/en/stable/classes/class_packedvector3array.html) | [get_guide_lines](#get-guide-lines) (  )                                                                                                                                                                                                                                                                                                                                                                                                                              |
| [Dictionary](https://docs.godotengine.org/en/stable/classes/class_dictionary.html)                 | [make_wall](#make-wall) ( a: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), b: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), normal: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) )                                                                                                                                                                                    |
| [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html)               | [snap](#snap) ( target: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html) )                                                                                                                                                                                                                                                                                                                                                        |

## Constants

### ALIGN_DISTANCE = `0.03` {#const-ALIGN-DISTANCE}

No description provided yet.

### BoundingBoxTools = `<Object>` {#const-BoundingBoxTools}

No description provided yet.

### FACING_ANGLE = `0.17453292519943295` {#const-FACING-ANGLE}

No description provided yet.

### FALLBACK_SIZE = `Vector3(0.05, 0.05, 0.01)` {#const-FALLBACK-SIZE}

Size of an entity that draws nothing.

### GUIDE_COLOR = `Color(1, 0.62, 0.25, 1)` {#const-GUIDE-COLOR}

No description provided yet.

### GUIDE_OVERHANG = `0.03` {#const-GUIDE-OVERHANG}

How far guides reach past the entities they connect.

### NEIGHBOR_RANGE = `2.5` {#const-NEIGHBOR-RANGE}

How far away other entities count, in meters.

### PLANE_DISTANCE = `0.05` {#const-PLANE-DISTANCE}

No description provided yet.

### SAME_FACING = `0.008726646259971648` {#const-SAME-FACING}

Entities facing within this the same way count as facing the same way.

### SIDE_BY_SIDE = `0.3` {#const-SIDE-BY-SIDE}

How far in front of or behind each other entities still count as side by side.

### UPRIGHT_ANGLE = `0.20943951023931953` {#const-UPRIGHT-ANGLE}

No description provided yet.

### WALL_DISTANCE = `0.08` {#const-WALL-DISTANCE}

No description provided yet.

### WALL_GAP = `0.004` {#const-WALL-GAP}

The gap left between the entity and the wall.

### WALL_RANGE = `0.6` {#const-WALL-RANGE}

How close to a wall the entity turns to face away from it.

## Property Descriptions

### _bounds: [AABB](https://docs.godotengine.org/en/stable/classes/class_aabb.html) {#prop--bounds}

No description provided yet.

### _guides: [MeshInstance3D](https://docs.godotengine.org/en/stable/classes/class_meshinstance3d.html) {#prop--guides}

No description provided yet.

### _lines: [PackedVector3Array](https://docs.godotengine.org/en/stable/classes/class_packedvector3array.html) {#prop--lines}

No description provided yet.

### _material: [StandardMaterial3D](https://docs.godotengine.org/en/stable/classes/class_standardmaterial3d.html) {#prop--material}

No description provided yet.

### _mesh: [ImmediateMesh](https://docs.godotengine.org/en/stable/classes/class_immediatemesh.html) {#prop--mesh}

No description provided yet.

### _neighbors: [Array](https://docs.godotengine.org/en/stable/classes/class_array.html) {#prop--neighbors}

Other entities: {center, half, yaw, upright, right, forward}

### _node: [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html) {#prop--node}

No description provided yet.

### _walls: [Array](https://docs.godotengine.org/en/stable/classes/class_array.html) {#prop--walls}

Room walls: {a, dir, length, normal (into the room), yaw}

## Method Descriptions

### _align (target: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html) , yaw: [float](https://docs.godotengine.org/en/stable/classes/class_float.html) , half: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , on_wall: [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html)  ) -> [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) {#-align}

How far to move the entity to line it up with the nearest entities, and adds guides.

### _column_guide (center: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , half: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , right: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , neighbor: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) , side: [int](https://docs.godotengine.org/en/stable/classes/class_int.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-column-guide}

A plumb line along the edge or middle the entity shares with the other one.

### static _distance_to_wall (point: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , wall: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)  ) -> [float](https://docs.godotengine.org/en/stable/classes/class_float.html) {#-distance-to-wall}

Distance from `point` to the wall, along the floor.

### _draw_guides ( ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-draw-guides}

No description provided yet.

### static _flat_distance (a: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , b: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html)  ) -> [float](https://docs.godotengine.org/en/stable/classes/class_float.html) {#-flat-distance}

No description provided yet.

### static _guide_material ( ) -> [StandardMaterial3D](https://docs.godotengine.org/en/stable/classes/class_standardmaterial3d.html) {#-guide-material}

No description provided yet.

### _height_guide (center: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , half: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , right: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , neighbor: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) , side: [int](https://docs.godotengine.org/en/stable/classes/class_int.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-height-guide}

A level line through the entity and the one it has the same height as.

### static _house_walls ( ) -> [Array](https://docs.godotengine.org/en/stable/classes/class_array.html) {#-house-walls}

The walls of all rooms, see make_wall.

### _line (from: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , to: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-line}

No description provided yet.

### static _measure (node: [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html)  ) -> [AABB](https://docs.godotengine.org/en/stable/classes/class_aabb.html) {#-measure}

No description provided yet.

### _snap_to_wall (target: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html) , yaw: [float](https://docs.godotengine.org/en/stable/classes/class_float.html) , half: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-snap-to-wall}

The entity moved onto the wall behind it, {origin}, or null if it isn't close to one.

### _snap_yaw (target: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html) , yaw: [float](https://docs.godotengine.org/en/stable/classes/class_float.html)  ) -> [float](https://docs.godotengine.org/en/stable/classes/class_float.html) {#-snap-yaw}

The yaw of a nearby entity or wall if `yaw` is close to it.

### static _yaw (basis: [Basis](https://docs.godotengine.org/en/stable/classes/class_basis.html)  ) -> [float](https://docs.godotengine.org/en/stable/classes/class_float.html) {#-yaw}

Which way the front (+Z) of `basis` faces around the up axis.

### begin (node: [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#begin}

Starts snapping `node`, an entity in a room of the house, to the other entities and the walls of the house.

### begin_with (node: [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html) , others: [Array](https://docs.godotengine.org/en/stable/classes/class_array.html) , walls: [Array](https://docs.godotengine.org/en/stable/classes/class_array.html) , guide_parent: [Node](https://docs.godotengine.org/en/stable/classes/class_node.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#begin-with}

Starts snapping `node` to `others` (entities) and `walls` (see make_wall), drawing the guides into `guide_parent`.

### clear_guides ( ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#clear-guides}

Hides the guides while the entity isn't snapped, e.g. while it is scaled.

### end ( ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#end}

Stops snapping and removes the guides.

### get_guide_lines ( ) -> [PackedVector3Array](https://docs.godotengine.org/en/stable/classes/class_packedvector3array.html) {#get-guide-lines}

The guide lines of the last snap, pairs of points. For tests.

### static make_wall (a: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , b: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , normal: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html)  ) -> [Dictionary](https://docs.godotengine.org/en/stable/classes/class_dictionary.html) {#make-wall}

A wall from `a` to `b` on the floor, `normal` pointing into the room.

### snap (target: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html)  ) -> [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html) {#snap}

The transform `target` snapped into line, see the class description.
