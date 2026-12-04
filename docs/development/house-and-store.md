# House and Store

The app keeps its state in stores and saves them as JSON files on the headset. The house, with its rooms, doors and placed widgets, is one of them. With the [Home Assistant integration](/home-assistant/shared-home), the house is also shared through Home Assistant, so every headset shows the same home.

## Stores

The `Store` global (`app/lib/globals/main_store.gd`) holds the stores:

| Store | Script | Saved in | Holds |
|---|---|---|---|
| `Store.settings` | `lib/stores/settings.gd` | `user://settings.json` | The adapter, URL and token, and the options of the settings panel: voice assistant, snapping, cursor style, tracked devices, whether the onboarding was completed. |
| `Store.house` | `lib/stores/house.gd` | `user://house.json` | Rooms, doors, placed widgets, the align reference, the spatial anchor, the linked QR code and the sync state. |
| `Store.devices` | `lib/stores/devices.gd` | not saved | The devices and entities from `HomeApi.get_devices()`, sorted by name. Loaded on every connect, emptied on disconnect. |

Each store extends `lib/stores/store.gd`. Its `state` is a reactive store (`R.store()` from the `rdot` addon), so the UI can react to changes:

```gdscript
# features_menu.gd: the button stays pressed while the voice assistant is on
R.bind(voice_assist, "active", Store.settings.state, "voice_assistant")
```

Change a value and save the store to keep it:

```gdscript
Store.settings.state.voice_assistant = true
Store.settings.save_local()
```

- `load_local()` reads the file into `state` and emits `on_loaded`. A missing file counts as loaded, with the defaults.
- `save_local()` writes `state` and emits `on_saved`. Keys starting with `_` aren't saved.
- `is_loaded()` tells whether `load_local()` ran. Wait for `on_loaded` before reading the house.

Values Godot can't put in JSON, like `Vector3` or `Transform3D`, go through `lib/utils/variant_serializer.gd`, which writes them with their type and reads them back.

### When the House Is Saved

Nothing saves the house automatically on a timer. Code that changes it saves it:

- `App.house.save_all_entities()` (`app/content/system/house/house.gd`) writes every widget's place, scale and `get_options()` into `Store.house.state.entities` and saves. Widgets call it after a move, the house after placing one.
- The Room Setup saves after a room, a door or the reference is saved.
- The **Save** tab of the settings has **Manual Save**, which runs `save_all_entities()`, and **Clear Save**, which removes all rooms and placed widgets.

The [demo mode](/getting-started/demo-mode) keeps its own house in `user://demo_house.json`. `HomeApi` switches the file with `Store.house.use_save_path()` when the adapter changes, so the demo never touches the real house.

## The Floor Plan

The house store keeps everything in the headset's tracking space. That space is different on every headset and moves when tracking is recentered, so it can't be shared as it is.

`lib/utils/floor_plan.gd` turns the house into the floor plan: the house in the **house frame**, which is the same for every headset. Its floor is at `y = 0` and its origin and axes were fixed when the house was set up (the first corner of the align reference, `+X` towards its second corner). Each headset stores where the house frame is in its own tracking space, in `house_frame`.

- `FloorPlan.build(state)` makes the floor plan from the house store.
- `FloorPlan.apply(state, plan)` replaces the rooms, doors, widgets, reference, heading and QR code with the floor plan's, placed in this headset's tracking space. The headset's own data, its house frame and spatial anchor, stays.
- `FloorPlan.canonical(plan)` is a string that only changes when the floor plan does. The sync compares these.

The format is documented at the top of `floor_plan.gd` (version 2). The [floor plan cards](/home-assistant/floor-plan-cards) in Home Assistant read the same format.

When the house is lined up again (anchor, QR code or **Fix**), the house frame moves with it, so the floor plan doesn't change.

## House Sync

`lib/home_apis/house_sync.gd` keeps the house in sync with the floor plan the integration stores. `HomeApi` starts it when the integration is ready and stops it on disconnect. Without the integration, nothing is synced and the house only lives on the headset.

![House sync between two headsets and Home Assistant](/img/house-sync.svg)

The floor plan in Home Assistant has a **revision** that goes up with every change. The headset remembers the revision it is in sync with (`sync_revision`) and the floor plan at that revision (`synced_plan`).

**Connecting.** The headset subscribes to the floor plan (`immersive_home/floor_plan/subscribe`):

- If Home Assistant has none yet, the headset shares its house.
- If the house is the same as the floor plan, nothing happens.
- If only this headset changed the house since the last sync, for example while it was offline, it sends its changes.
- Otherwise the floor plan replaces the house. A headset without a house shows a notification to line it up once.

**Sending changes.** Every `Store.house.on_saved` starts a 2 s timer (`UPLOAD_DELAY`), because moving a widget saves many times in a row. Then the floor plan is sent with `immersive_home/floor_plan/update`, on top of the revision the headset knows (`base_revision`). Home Assistant stores it as a new revision.

**Changes from other headsets** arrive through the subscription and replace the house. While a room, a door, the reference or the QR code is being edited, they wait, checked every second (`BUSY_RETRY`).

**Conflicts.** If another headset changed the floor plan since the base revision, Home Assistant answers with a `conflict` and keeps its floor plan. The newer floor plan then arrives through the subscription and replaces the house. The changes that were refused are kept in `user://house_backups/house_<time>.json`, and a notification says so.

**Older integrations** without revisions only get a copy of the house, sent with `base_revision` left out. The headset's house stays the source of truth there.

## Testing

`app/test/lib/home_apis/house_sync/house_sync_check.tscn` checks the floor plan and the sync against a fake integration, see [Testing](/development/testing#house-sync).
