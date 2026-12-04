# BoundingBoxTools
**Inherits:** [RefCounted](https://docs.godotengine.org/en/stable/classes/class_refcounted.html)

## Methods

| Returns                                                                              | Name                                                                                                                                                                                                                       |
| ------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [Rect2](https://docs.godotengine.org/en/stable/classes/class_rect2.html)             | [get_bounding_box_2d](#get-bounding-box-2d) ( points: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) )                                                                                       |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)         | [get_visible_bounds](#get-visible-bounds) ( node: [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html), skip: [Array](https://docs.godotengine.org/en/stable/classes/class_array.html) = `[]` )      |
| [Transform2D](https://docs.godotengine.org/en/stable/classes/class_transform2d.html) | [resize_bounding_box_2d](#resize-bounding-box-2d) ( bbox: [Rect2](https://docs.godotengine.org/en/stable/classes/class_rect2.html), target_box: [Rect2](https://docs.godotengine.org/en/stable/classes/class_rect2.html) ) |

## Method Descriptions

### static get_bounding_box_2d (points: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html)  ) -> [Rect2](https://docs.godotengine.org/en/stable/classes/class_rect2.html) {#get-bounding-box-2d}

No description provided yet.

### static get_visible_bounds (node: [Node3D](https://docs.godotengine.org/en/stable/classes/class_node3d.html) , skip: [Array](https://docs.godotengine.org/en/stable/classes/class_array.html) = `[]`  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#get-visible-bounds}

Bounds of what `node` draws (its visible meshes, labels and sprites) in its own space, or null if it draws nothing. Collision shapes are often smaller than what an entity draws (sliders, labels), so the visuals are measured. Nodes in `skip` are left out with their children.

### static resize_bounding_box_2d (bbox: [Rect2](https://docs.godotengine.org/en/stable/classes/class_rect2.html) , target_box: [Rect2](https://docs.godotengine.org/en/stable/classes/class_rect2.html)  ) -> [Transform2D](https://docs.godotengine.org/en/stable/classes/class_transform2d.html) {#resize-bounding-box-2d}

No description provided yet.
