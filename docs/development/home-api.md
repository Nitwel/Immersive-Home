# HomeApi

The `HomeApi` global (`app/lib/globals/home_api.gd`) is how the app talks to the smart home. Widgets, menus and the Map View only use `HomeApi`, never Home Assistant directly. `HomeApi` forwards each call to an **adapter**, which talks to one smart home system.

![HomeApi forwards to the Home Assistant adapter or the demo adapter](/img/home-api.svg)

There are two adapters, listed in `HomeApi.apis`:

| Type | Adapter | Talks to |
|---|---|---|
| `hass_ws` | `lib/home_apis/hass_ws/hass.gd` | Home Assistant over its WebSocket API. The helpers next to it handle the connection, authentication, network discovery, the voice assistant, history and the Immersive Home integration. |
| `demo` | `lib/home_apis/demo/demo.gd` | A made-up home in memory, see [Demo Mode](/getting-started/demo-mode). It extends `simulated_api.gd`, which the [entity gallery](/development/testing#desktop-galleries) uses too. |

::: info
It is possible to write your own adapters for different smart home environments. For the time being, only Home Assistant is supported and extended by us. If you want to add support for another smart home environment, please reach out to us on [GitHub](https://github.com/nitwel/immersive-home) or [Discord](https://discord.gg/QgUnAzNVTx).
:::

## Using HomeApi

```gdscript
var state = await HomeApi.get_state("light.kitchen")   # {state, attributes}
HomeApi.watch_state("light.kitchen", func(new_state):
	print(new_state["state"])
)
HomeApi.set_state("light.kitchen", "on", {"brightness": 128})
```

- Most calls assert `HomeApi.has_connected()`. Wait for `HomeApi.on_connect` before calling them.
- `on_disconnect` fires when the connection is lost. `HomeApi` tries to start the adapter again every 60 s.
- `on_integration_ready` fires when Home Assistant has the [Immersive Home integration](/home-assistant/). Only then are the floor plan and the tracked devices available, and the [house sync](/development/house-and-store#house-sync) starts.

`set_state` asks for a state, not a service. The adapter decides which service gives that state. See [Adding an Entity Widget](/development/entity-widgets#reading-and-changing-the-state).

`HomeApi` also handles **entity groups** (`lib/utils/entity_group.gd`): several entities shown as one. `set_state` on a group sets every entity in it, `get_state` reads the first.

All calls are listed in the [reference](/reference/HomeApi.html).

## Starting an Adapter

On start, `HomeApi` loads the settings and starts the adapter of `Store.settings.state.type` (`"HASS_WS"` or `"DEMO"`, lowercased) with the URL and token:

```gdscript
api = apis[type].new(url, token)
add_child(api)
api.on_connect.connect(_on_connect)
```

`start_adapter(type, url, token)` switches adapters at runtime. The **Connect** button in the settings uses it, and `start_demo()` / `stop_demo()` switch to and from the demo. The demo keeps its own house file, so switching never changes the real house.

## The Adapter Interface

An adapter is a `Node` with these signals and methods. `HomeApi` calls the required ones directly and checks the optional ones with `has_method()`, so an adapter can leave them out.

**Required**

| | |
|---|---|
| `signal on_connect()` | Emitted once the adapter can answer calls. |
| `signal on_disconnect()` | Emitted when the connection is lost. |
| `_init(url: String, token: String)` | Start connecting. The demo ignores both. |
| `has_connected() -> bool` | Whether it's connected. |
| `get_devices() -> Array` | All devices: `[{id, name, area, manufacturer, model, entities: [{id, name, category?}]}]`. The [Widgets panel](/getting-started/placing-devices#the-widgets-panel) lists them. |
| `get_device(id)` | One device. |
| `get_state(entity_id)` | `{state, attributes}`, or `null` if the entity isn't known. |
| `watch_state(entity_id, callback) -> Callable` | Call `callback` with the new state on every change. Return a function that stops watching. |
| `set_state(entity_id, state, attributes)` | Do what gives the entity that state, see [the states widgets ask for](/development/entity-widgets#reading-and-changing-the-state). |

**Optional**

| | Without it |
|---|---|
| `unwatch_owner(target)`: stop every watch whose callback belongs to `target`. Called when a widget is freed. | Watches of freed widgets stay. |
| `get_history`, `get_state_history` | Charts and paths stay empty. |
| `get_forecast`, `get_calendar_events`, `get_todo_items` | Those widgets show nothing. |
| `get_entity_ids(domains)` | The Map View finds no people. |
| `get_http_url()` | No pictures from the server: camera and image widgets, media covers, portraits. |
| `get_voice_assistant()` | No voice assistant. |
| `has_integration()`, `update_room(room)` | The headset's room isn't sent. |
| `signal on_integration_ready`, `subscribe_floor_plan`, `update_floor_plan` | The house isn't shared. |
| `subscribe_tracking(callback)` | No tracked phones and watches. |

Check the doc comments in `home_api.gd` and `hass.gd` for the exact shapes these return.

## Writing an Adapter

The demo adapter is the smallest complete example. It never connects anywhere, so it shows only what the app needs.

**1. Keep the states.** `simulated_api.gd` keeps every entity's state in a dictionary and the watchers in a [CallbackMap](/reference/CallbackMap.html):

```gdscript
var entities: Dictionary = {}
var entity_callbacks := CallbackMap.new()

func get_state(entity: String):
	return entities.get(entity)

func watch_state(entity: String, callback: Callable):
	entity_callbacks.add(entity, callback)
	return func():
		entity_callbacks.remove(entity, callback)

func unwatch_owner(target: Object):
	entity_callbacks.remove_owner(target)
```

**2. Report changes.** When a state changes, store it and call the watchers. In the Home Assistant adapter the changes come from the `subscribe_entities` subscription; in the demo from its timer.

**3. Turn states into actions.** `set_state` gets the state a widget asks for. The simulation applies it directly; the Home Assistant adapter looks up the service in its `SERVICES` table and calls it:

```gdscript
func set_state(entity: String, state: Variant, attributes: Dictionary = {}):
	var current: Dictionary = entities[entity]
	match entity.split(".")[0]:
		"switch", "input_boolean", "automation":
			if state in ["on", "off"]:
				current.state = state
		"light":
			_simulate_light(current, state, attributes)
		# ...
```

**4. Connect.** Emit `on_connect` when ready. The demo is ready at once, so it emits it deferred from `_ready()`, after `HomeApi` connected to the signal:

```gdscript
func _ready():
	# HomeApi connects to on_connect right after adding the adapter.
	on_connect.emit.call_deferred()
```

**5. Register it.** Add the adapter to `apis` in `home_api.gd` and a way to choose it in the settings (`app/content/ui/menu/settings/menus/api_menu.gd`).

Use the entity names and state shapes Home Assistant uses (`light.kitchen`, `{"state": "on", "attributes": {...}}`). The widgets are written for them, so an adapter for another system translates its devices into them.
