# FloorPlan
**Inherits:** [Object](https://docs.godotengine.org/en/stable/classes/class_object.html)

## Description

The floor plan is the house as it is shared through the home automation system: the source of truth every headset loads and keeps in sync, see house_sync.gd. Other apps (the Home Assistant cards) read it to draw the rooms and the entities inside them in 2D or 3D.

The house store keeps everything in the headset's tracking space, which differs between headsets and moves whenever tracking is recentered. The floor plan is instead expressed in the house frame, which is the same for every headset: +Y:     up, the floor is at y = 0 origin, +X, +Z: fixed when the house was first set up (the first corner of the align reference back then, +X towards its second corner, +Z = X cross Y) Each headset keeps where the house frame is in its own tracking space (house_frame in the house store). It moves along with the house when the house is lined up again (House.shift_house), so the floor plan doesn't change then. A 2D view uses the [x, z] floor coordinates. Units are meters, angles radians.  Format (version 2): version: int units: "m" heading: float, compass bearing in degrees (clockwise from north) the -Z axis points to rooms: [{name, height, polygon: [[x, z], ...]}] doors: [{id, rooms: [room1, room2], room1: [[x, y, z], [x, y, z]], room2: [[x, y, z], [x, y, z]]}] entities: [{id, room, interface, position: [x, y, z], rotation: [x, y, z], scale, options?, children?}] rotation is an Euler rotation in YXZ order, so rotation[1] is the yaw. options are the widget's settings (VariantSerializer format). Device cards (id "device_card.&lt;device id>") show several entities of one device at their position: children lists their entity ids, the device's main entity first. Only for readers (the Home Assistant cards), apply() ignores it: the card's options hold the children. reference: [[x, y, z], [x, y, z]], the two corners of the align reference qr?: {text, position: [x, y, z], rotation: [x, y, z]}, the linked QR code, see house_qr.gd Version 1 had no options, reference and qr, and its frame followed the align reference.

## Methods

| Returns                                                                              | Name                                                                                                                                                                                                                 |
| ------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [Array](https://docs.godotengine.org/en/stable/classes/class_array.html)             | [_child_ids](#-child-ids) ( children: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) )                                                                                                 |
| [float](https://docs.godotengine.org/en/stable/classes/class_float.html)             | [_get_heading](#-get-heading) ( state: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html), frame: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html) )   |
| [float](https://docs.godotengine.org/en/stable/classes/class_float.html)             | [_get_turn](#-get-turn) ( frame: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html) )                                                                                              |
| [Array](https://docs.godotengine.org/en/stable/classes/class_array.html)             | [_point](#-point) ( value: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) )                                                                                                            |
| [float](https://docs.godotengine.org/en/stable/classes/class_float.html)             | [_round](#-round) ( value: [float](https://docs.godotengine.org/en/stable/classes/class_float.html) )                                                                                                                |
| [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html)         | [_vector](#-vector) ( value: [Array](https://docs.godotengine.org/en/stable/classes/class_array.html) )                                                                                                              |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)         | [apply](#apply) ( state: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html), plan: [Dictionary](https://docs.godotengine.org/en/stable/classes/class_dictionary.html) )                    |
| [Dictionary](https://docs.godotengine.org/en/stable/classes/class_dictionary.html)   | [build](#build) ( state: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) )                                                                                                              |
| [String](https://docs.godotengine.org/en/stable/classes/class_string.html)           | [canonical](#canonical) ( plan: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) )                                                                                                       |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)         | [fix_house_frame](#fix-house-frame) ( state: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) )                                                                                          |
| [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html) | [frame_from_reference](#frame-from-reference) ( p1: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html), p2: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) ) |
| [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html) | [get_house_frame](#get-house-frame) ( state: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) )                                                                                          |

## Constants

### PRECISION = `0.001` {#const-PRECISION}

Coordinates are rounded to millimeters, finer is noise from the hand tracking.

### VERSION = `2` {#const-VERSION}

No description provided yet.

### VariantSerializer = `<Object>` {#const-VariantSerializer}

No description provided yet.

## Method Descriptions

### static _child_ids (children: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)  ) -> [Array](https://docs.godotengine.org/en/stable/classes/class_array.html) {#-child-ids}

The entity ids of a device card's children (see device_card.gd), in its order.

### static _get_heading (state: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) , frame: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html)  ) -> [float](https://docs.godotengine.org/en/stable/classes/class_float.html) {#-get-heading}

The house store's map_heading is the bearing of tracking space's -Z axis, turn it into the bearing of the house frame's -Z axis.

### static _get_turn (frame: [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html)  ) -> [float](https://docs.godotengine.org/en/stable/classes/class_float.html) {#-get-turn}

Degrees the house frame's -Z axis is turned from tracking space's, counter-clockwise seen from above like all angles around +Y. Bearings turn clockwise, so a bearing in the house frame is the one in tracking space minus this.

### static _point (value: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html)  ) -> [Array](https://docs.godotengine.org/en/stable/classes/class_array.html) {#-point}

No description provided yet.

### static _round (value: [float](https://docs.godotengine.org/en/stable/classes/class_float.html)  ) -> [float](https://docs.godotengine.org/en/stable/classes/class_float.html) {#-round}

No description provided yet.

### static _vector (value: [Array](https://docs.godotengine.org/en/stable/classes/class_array.html)  ) -> [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) {#-vector}

No description provided yet.

### static apply (state: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) , plan: [Dictionary](https://docs.godotengine.org/en/stable/classes/class_dictionary.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#apply}

Replaces the rooms, doors, entities, align reference, heading and QR code of the house store with the ones of `plan`, placed in this headset's tracking space using its house frame. The headset's own data (the house frame and the spatial anchor) stays.

### static build (state: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)  ) -> [Dictionary](https://docs.godotengine.org/en/stable/classes/class_dictionary.html) {#build}

Builds the floor plan from the state of the house store.

### static canonical (plan: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)  ) -> [String](https://docs.godotengine.org/en/stable/classes/class_string.html) {#canonical}

The floor plan as a string that only differs if the floor plan does: keys are sorted and every number is a float, like after a trip through JSON.

### static fix_house_frame (state: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#fix-house-frame}

Fixes the house frame where it is now, so moving the align reference no longer moves it. Called once the floor plan is shared.

### static frame_from_reference (p1: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html) , p2: [Vector3](https://docs.godotengine.org/en/stable/classes/class_vector3.html)  ) -> [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html) {#frame-from-reference}

A frame on the floor at `p1`, its +X axis towards `p2`.

### static get_house_frame (state: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)  ) -> [Transform3D](https://docs.godotengine.org/en/stable/classes/class_transform3d.html) {#get-house-frame}

The house frame in tracking space: transforms house coordinates to tracking space. Until the headset fixed one (see [`fix_house_frame()`](#fix-house-frame)), it follows the align reference.
