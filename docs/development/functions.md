# Node Functions

Node functions are small nodes you add as a child to give their parent a behaviour, like being movable or following the user. They live in `app/content/functions/`.

Every function extends `Function` (`function.gd`), an empty `Node` that marks it as one. The [Event System](/development/event-system) treats functions specially: when an event bubbles through a node, it also calls the event's method on each `Function` child of that node. So a `Movable` child gets `_on_grab_down(event)` whenever its parent is grabbed, without the parent's script doing anything.

To add one, add a `Node` child to your scene and set its script to the function, or create it in code:

```gdscript
var follower = CameraFollower.new()
add_child(follower)
```

## Clickable

`clickable.gd` turns the events that reach its parent into signals. Use it to react to a node from another script, without giving the node a script of its own.

| Signal | When |
|---|---|
| `on_click(event: EventPointer)` | Trigger or pinch released within 400 ms |
| `on_press_down`, `on_press_move`, `on_press_up` | Trigger or index pinch held |
| `on_grab_down`, `on_grab_move`, `on_grab_up` | Grip or middle-finger pinch held |
| `on_ray_enter`, `on_ray_leave` | The ray starts or stops pointing at the parent |

See [Interaction System](/development/interaction) for when each event fires. The doors in the Room Setup connect to the clickable corners like this (`app/content/system/house/doors/doors.gd`):

```gdscript
corner.get_node("Clickable").on_grab_move.connect(_move_corner.bind(room, corner))
```

## Movable

`movable.gd` lets the user move its parent by grabbing it. The parent has to be a `StaticBody3D`; the editor warns otherwise. Every [entity widget](/development/entity-widgets) has one.

- **One hand:** the parent follows the hand. The thumbstick pushes it away or pulls it closer (up and down) and turns it (left and right).
- **Two hands:** grab it with the second hand too to turn it freely, and, if `resizable` is on, to resize it. The size snaps to steps of 25 % (100 %, 125 %, …) and is shown between the hands while resizing.

| Property | |
|---|---|
| `resizable: bool` | Two hands can change its size. Off: they only turn it. |
| `restricted: bool` | Only a grab on the parent itself moves it, not one on its children. |
| `lock_rotation: bool` | It keeps its rotation while moved with one hand. |
| `restrict_movement: Callable` | Called with each new position, returns the position to use. For example to keep a handle on a line. |
| `disabled: bool` | It can't be grabbed. |
| `snapping` | An object that snaps the parent while it's moved, see below. Not exported, set it in code. |

| Signal | When |
|---|---|
| `on_move(position, rotation)` | Every frame while moved with one hand |
| `on_moved()` | It was let go, or `reset()` put it back |

`reset()` puts the parent back where it was when the grab started.

### Snapping

`snapping` takes an object with `begin(node)`, `snap(transform) -> Transform3D`, `clear_guides()` and `end()`. While the parent is moved with one hand, Movable passes the transform the hand asks for through `snap()` each frame. Because it starts from the hand's transform every frame, the snap holds while the parent is close and lets go once it is moved further.

Entity widgets use `lib/utils/entity_snapping.gd`. It stands the widget upright, turns it to face the same way as a nearby widget or away from a wall it is close to, puts it flat on that wall, and lines up its top, middle or bottom with nearby widgets. Guide lines show what it lined up with. The **Snap Entities** option in the settings turns it off (`Store.settings.state.snapping`). Moving with two hands never snaps.

## CameraFollower

`camera_follower.gd` keeps its parent half a meter in front of the user while `enabled`. It checks on the [slow tick](/reference/EventSystem.html) (every 0.1 s) and only moves the parent when the spot in front of the user moved more than 20 cm, with a short animation. Entity widgets use it to bring their settings panel along.

| Property | |
|---|---|
| `enabled: bool` | Follows while on. Turning it on remembers where the parent was. |
| `focus_point: Node3D` | A node inside the parent to put in front of the user, instead of the parent's origin. |

`reset()` turns it off and puts the parent back where it was when it was turned on.

## FacingCamera

`facing_camera.gd` turns its parent to face the user every frame, like a billboard.

| Property | |
|---|---|
| `enabled: bool` | Faces the user while on. |
| `upright: bool` | Stays upright, turning only around the vertical axis. Off: it also tilts with the user's head. |

## Writing a Function

Extend `Function` and add the event methods you need, named `_on_` plus the event, like the ones on a node. They're called with the event when it bubbles through the parent:

```gdscript
extends Function
class_name Highlight

func _on_ray_enter(_event: EventPointer):
	get_parent().scale = Vector3.ONE * 1.05

func _on_ray_leave(_event: EventPointer):
	get_parent().scale = Vector3.ONE
```
