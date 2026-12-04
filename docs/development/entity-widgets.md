# Adding an Entity Widget

Every Home Assistant entity you can place in a room is shown by a widget: a scene in `app/content/entities/<name>/`. This page shows how a widget is built and what to touch when you add one for a new domain.

## How a Widget Is Created

[EntityFactory](/reference/EntityFactory.html) (`app/lib/utils/entity_factory.gd`) maps each Home Assistant domain to a widget scene:

```gdscript
const Switch = preload ("res://content/entities/switch/switch.tscn")

const SCENES = {
	"switch": Switch,
	"input_boolean": Switch,
	"automation": Switch,
	# ...
}
```

Several domains can share one widget when they behave the same, like `input_boolean` and `automation` above. `EntityFactory.create_entity(id)` takes the domain from the entity id, instantiates the scene and sets its `entity_id`. The house (`app/content/system/house/house.gd`) calls it when you place an entity and when it loads the saved ones.

Only domains in `SCENES` can be placed. `EntityFactory.is_supported()` decides which entities the [Widgets panel](/getting-started/placing-devices#the-widgets-panel) offers and which it greys out. Two entries aren't Home Assistant domains: `line_chart` and `device_card` are listed in `VIRTUAL_TYPES` and created with an explicit type.

`ICONS` holds the icon of each domain, used in the Widgets panel and as the device card's fallback icon.

## Files of a Widget

A widget is a folder with a scene and a script:

```plaintext
app/content/entities/switch/
├── switch.tscn
└── switch.gd
```

The scene's root is a `StaticBody3D` with the widget's script. It needs these children:

| Node | Why |
|---|---|
| `CollisionShape3D` | So the ray can hit the widget. `UI.card()` sizes it for you. |
| `Movable` | A `Node` with `res://content/functions/movable.gd`, see [Node Functions](/development/functions#movable). The base script expects it: it turns on snapping and saves the house after a move. |
| `TouchArea` (optional) | An `Area3D` on collision layer 3 (**touch**, value `4`) with its own `CollisionShape3D`, for widgets you press with a finger. |

The simplest way to start is to copy `button.tscn` or `switch.tscn` and change the script.

## The Script

Widgets extend `app/content/entities/entity.gd`. It gives every widget:

- `entity_id`, set by EntityFactory before `_ready()`,
- `icon` and `icon_color`, reactive states for the icon,
- `show_settings`, toggled by the settings button on the left hand (`toggle_settings()`),
- a `CameraFollower`, so an open settings panel follows the user,
- snapping while it is moved, and saving the house when the move ends,
- `set_options()` and `get_options()` to save its settings, see [below](#saving-settings).

When the widget is freed, `entity.gd` calls `HomeApi.unwatch_owner(self)`, so state updates never reach a freed node. You don't have to keep the function `watch_state` returns.

`app/content/entities/entity_ui.gd` builds the shared look: `UI.card()`, `UI.label()`, `UI.icon_button()`, `UI.toggle()`, `UI.chip()` and more, with the card, key and text colours. Use it, so your widget matches the others. It also has helpers to read states: `UI.attributes_of()`, `UI.entity_name()` and `UI.is_unavailable()`.

A minimal widget for a domain that turns on and off:

```gdscript
extends Entity

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

const SIZE = Vector2(0.22, 0.056)

var name_label: Label3D
var toggle: Button3D
var on := false

func _ready():
	super()
	UI.card(self, SIZE)
	name_label = UI.label(self, entity_id, 14, Vector3(-SIZE.x / 2 + 0.014, 0, 0))
	toggle = UI.toggle(self, Vector3(SIZE.x / 2 - 0.04, 0, 0), 0.03)
	toggle.on_button_up.connect(quick_action)

	set_state(await HomeApi.get_state(entity_id))
	HomeApi.watch_state(entity_id, set_state)

func set_state(state_info):
	if state_info == null:
		return
	on = str(state_info["state"]) == "on"
	name_label.text = UI.entity_name(entity_id, UI.attributes_of(state_info))
	UI.set_toggle(toggle, on)

## The main action, also used by the palm and the device card.
func quick_action():
	HomeApi.set_state(entity_id, "off" if on else "on")
```

Always call `super()` first in `_ready()`.

### Reading and Changing the State

- `HomeApi.get_state(entity_id)` returns the current state: `{state, attributes}`, or `null` if it isn't known.
- `HomeApi.watch_state(entity_id, callback)` calls `callback` with the new state on every change.
- `HomeApi.set_state(entity_id, state, attributes)` asks Home Assistant for a new state.

`set_state` doesn't take a service name. The widget asks for a state, like `"on"`, `"play"` or `"position"`, and the adapter turns it into a service call. In the Home Assistant adapter (`app/lib/home_apis/hass_ws/hass.gd`) that's two tables:

```gdscript
const SERVICES = {
	"switch": {"on": "turn_on", "off": "turn_off"},
	"cover": {"open": "open_cover", "close": "close_cover", "position": "set_cover_position", ...},
	# ...
}
## Domains whose widgets send the new value itself as the state.
const VALUE_SERVICES = {
	"number": ["set_value", "value"],
	# ...
}
```

For a new domain, add its states to `SERVICES` (or `VALUE_SERVICES`). The `attributes` you pass are sent as the service data, for example `HomeApi.set_state("cover.blinds", "position", {"position": 40})`. A state without a service is dropped with a warning.

Don't change your widget's state when you call `set_state`. Wait for `watch_state` to report the new state, so the widget never shows something Home Assistant didn't do. Moving a control right away (a switch's paddle, a slider) is fine.

### More Data

[HomeApi](/reference/HomeApi.html) has more for widgets that need it: `get_history()` and `get_state_history()` for charts, `get_forecast()`, `get_calendar_events()`, `get_todo_items()` and `get_http_url()` for pictures. They return empty results when the adapter can't answer, so check for that.

### Events

Widgets receive the [interaction events](/development/interaction) as methods: `_on_click(event)`, `_on_press_down(event)`, `_on_touch_enter(event: EventTouch)` and so on. Events bubble up from the node that was hit, so a click on any part of the widget reaches its root. Set `event.bubbling = false` to stop it there.

`quick_action()` is the widget's main action. Widgets that have one define it.

## Saving Settings

Widget settings, like the camera's frame rate, are saved with the house. Return them from `get_options()` and apply them in `set_options()`:

```gdscript
func get_options():
	return {"cam_active": cam_active.value, "cam_fps": cam_fps.value}

func set_options(options):
	if options.has("cam_active"): cam_active.value = options["cam_active"]
	if options.has("cam_fps"): cam_fps.value = options["cam_fps"]
```

`set_options()` can be called before or after `_ready()`: the house calls it after adding the widget, the entity gallery before. Options can be missing in older saves; keep a default for each.

To show a settings panel, react to `show_settings`: add the panel while it's `true` and save the house when it closes, see `camera.gd`:

```gdscript
R.effect(func(_arg):
	if show_settings.value:
		add_child(settings)
	elif settings.is_inside_tree():
		remove_child(settings)
		camera_follower.reset()
		App.house.save_all_entities()
)
```

## The Device Card

A [device card](/getting-started/placing-devices#placing-a-whole-device) shows the entities of a device as an orb, as shortcuts and as a touch panel. What it shows per domain is in `app/content/entities/device_card/card_entities.gd`: `icon()`, `value_text()`, `is_active()`, `shortcut()`, `slider()` and `orb_look()`. The card works without changes for a new domain, but it only gets a shortcut, a slider or a value if you add the domain there.

## Trying It on Desktop

The [entity gallery](/development/testing#desktop-galleries) shows every widget without a headset or Home Assistant.

1. Add states for your entities to `_initial_states()` in `app/test/content/entities/entity_gallery.gd`, shaped like Home Assistant's:

	```gdscript
	"siren.hallway": {"state": "off", "attributes": {"friendly_name": "Hallway siren"}},
	```

2. Add a cell with the variants you want to see. Each variant is `[caption, entity id]`:

	```gdscript
	_entity_cell("Siren", [["Off", "siren.hallway"], ["Unavailable", "siren.broken"]])
	```

3. Make clicks work: `set_state()` in `app/lib/home_apis/demo/simulated_api.gd` simulates what each Home Assistant service does. Add your domain to its `match`:

	```gdscript
	"siren":
		if state in ["on", "off"]:
			current.state = state
	```

	The demo mode uses the same simulation, see [Demo Mode](/development/testing#demo-mode). To show the widget in the demo apartment too, add the entity to `app/lib/home_apis/demo/demo.gd` and place it in `demo_house.gd`.

4. Remove the domain from `HA_DOMAINS` in the gallery if it was listed as unsupported, and run the gallery with **Run Current Scene** (F6).

Press `U` to send random state updates, and run it with `--edge-cases` to catch crashes on minimal states. A screenshot of a single cell, for a pull request or these docs:

```bash
godot --path app res://test/content/entities/entity_gallery.tscn -- --focus=Siren --screenshot=siren.png
```

`--focus` takes the cell's name. Run `demo_check` too, it creates every widget placed in the demo apartment:

```bash
godot --headless --path app res://test/lib/home_apis/demo/demo_check.tscn
```

## Checklist

- [ ] Scene and script in `app/content/entities/<name>/`
- [ ] Domain added to `SCENES` and `ICONS` in `entity_factory.gd`
- [ ] Its states mapped to services in `SERVICES` or `VALUE_SERVICES` in `hass.gd`
- [ ] Simulated in `simulated_api.gd` and shown in the entity gallery
- [ ] Shortcut, slider or value added to `card_entities.gd`, if it has one
- [ ] A row in the [Supported Entities](/getting-started/placing-devices#supported-entities) table, and the domain count there and in the README updated
