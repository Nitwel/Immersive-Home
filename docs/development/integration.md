# Home Assistant Integration

The Immersive Home integration lives in `custom_components/immersive_home/`. It is plain Python running inside Home Assistant, with one JavaScript file for the dashboard cards and the sidebar page. What it does for users is described in [Integration with Home Assistant](/home-assistant/).

![The headset talks to the integration's websocket commands. The integration stores the floor plan, locates tracked devices from Bermuda and mmWave sensors, and publishes sensors, events and the data for the floor plan cards](/img/integration-overview.svg)

The headset owns the floor plan: it sends it with `immersive_home/floor_plan/update`, and the integration stores it and passes it on. The tracking of phones and watches runs in Home Assistant all the time, whether a headset is connected or not. Headsets and cards only show what it publishes.

## File Structure

```plaintext
custom_components/immersive_home/
├── __init__.py        (Setup: serves the frontend, registers the sidebar page and the websocket commands)
├── config_flow.py     (The hub entry and one entry per headset, the options flow)
├── const.py           (Domain, event names and dispatcher signals)
├── hub.py             (In-memory state of the connected headsets)
├── websocket_api.py   (All immersive_home/* websocket commands)
├── floor_plan.py      (The shared floor plan, stored in .storage)
├── rooms.py           (A device per room, with its area)
├── zones.py           (Zones drawn on the Immersive Home dashboard, a device per zone, zone events)
├── tracking.py        (Connects localization/ to Home Assistant and publishes the positions)
├── calibration.py     (Records calibration spots, stored in .storage)
├── heatmap.py         (Records the heatmap, stored in .storage)
├── sensor.py          (Room sensors of headsets and tracked devices, People sensors)
├── binary_sensor.py   (Occupancy sensors, the headsets' Connected sensor)
├── notify.py          (A notify entity per headset)
├── diagnostics.py     (Diagnostics to attach to bug reports)
├── localization/      (Locating tracked devices, plain Python without Home Assistant)
├── frontend/          (immersive-home-floor-plan-card.js: the cards and the sidebar page)
├── translations/      (en.json)
├── strings.json
└── manifest.json
```

### Config Entries

There are two kinds of config entries, see `config_flow.py`:

- **The hub entry** is created once, when the user adds the integration. It has no device. Home Assistant only loads an integration at startup when it has a config entry, and the headsets register through websocket commands, so this entry has to exist first. Rooms and zones are devices of the hub entry.
- **A headset entry** is created by `immersive_home/register` the first time a headset connects. It holds the headset's device with its Room and Connected sensors and its notify entity.

### The localization Package

`localization/` holds the tracking of phones and watches. It doesn't import Home Assistant, so it can be tested on its own. `tracking.py` feeds it the sensor states and publishes what it returns.

| File | |
|---|---|
| `geometry.py` | The house as the localization sees it: room polygons, walls and door openings, in 2D on the floor. |
| `discovery.py` | Finds the Bermuda scanners among the devices placed in the floor plan, and the mmWave sensors. |
| `sensors.py` | Sensor models: how likely a person is at a spot, given what a sensor reads. To add a sensor type, subclass `SensorModel`. |
| `particle_filter.py` | One cloud of guesses per tracked device: predict, weight by the sensor models, resample. |
| `localizer.py` | Keeps the latest reading of every sensor and steps one particle filter per device. |
| `stabilizer.py` | Decides which estimates are worth publishing, so the dots don't wobble. |
| `calibration.py` | Fits scanner, device and wall losses from recorded spots. |
| `mmwave_calibration.py` | Fits where an mmWave sensor that tracks people really is, which way it faces and the sign of its x, from recorded spots. |
| `presence.py`, `room_sensor.py`, `zones.py` | Who is in which room or zone, and what the room sensors show. |
| `areas.py` | Matches rooms to Home Assistant areas by name. |
| `heatmap.py` | Seconds per grid cell, per day and per person. |
| `plan_edits.py` | Edits to the floor plan made on the Immersive Home dashboard: rename or reshape rooms, doors, place scanners. |
| `issues.py` | Which setup problems to show in Home Assistant's repairs. |

How the particle filter works is explained for users in [Locating Phones and Watches](/getting-started/locating-devices#how-it-works). The module docstrings go into the details.

### The Frontend

`frontend/immersive-home-floor-plan-card.js` is a single file without a build step. It defines the 2D card (`immersive-home-floor-plan-card`), the 3D card (`immersive-home-floor-plan-3d-card`), their editors and the sidebar page (`immersive-home-panel`).

`__init__.py` serves the folder at `/immersive_home/frontend`, loads the file in every dashboard with `add_extra_js_url` and registers the sidebar page with the same URL, for admins only. The URL carries the file's modification time, so browsers load a changed file after Home Assistant restarts.

## Websocket Commands

All commands are in `websocket_api.py`.

**Used by the app** (`app/lib/home_apis/hass_ws/hass.gd` and `handlers/integration.gd`):

| Command | |
|---|---|
| `immersive_home/register` | Register a headset, creating its config entry on the first connect. |
| `immersive_home/update` | Tell the room the headset is in. |
| `immersive_home/floor_plan/update` | Replace the floor plan with the headset's. Returns the new revision. |
| `immersive_home/floor_plan/subscribe` | The floor plan now and on every change. |
| `immersive_home/tracking/subscribe` | Where the tracked devices are, now and on every change. |
| `immersive_home/notifications/subscribe` | Messages sent to the headset's notify entity. |

**Used by the cards and the Immersive Home dashboard**:

| Commands | |
|---|---|
| `floor_plan/get`, `floor_plan/subscribe`, `tracking/subscribe` | The plan and the dots. |
| `floor_plan/edit_room`, `floor_plan/save_door`, `floor_plan/delete_door` | The Rooms tab. |
| `scanners/list`, `floor_plan/place_device`, `floor_plan/remove_device` | The Sensors tab: Bluetooth scanners and mmWave sensors. `place_device` takes an optional `facing` (degrees, saved as the device card's `device_facing`). |
| `zones/subscribe`, `zones/save`, `zones/delete` | The Zones tab. |
| `rooms/subscribe`, `rooms/set_area`, `options/set` | Rooms, their areas and the integration's options. |
| `calibration/get`, `calibration/record`, `calibration/delete_spot`, `calibration/clear`, `calibration/use` | The Calibration tab. |
| `heatmap/get`, `heatmap/recording`, `heatmap/clear` | The Heatmap tab. |
| `tracking/debug` | The Setup check tab and the cards' debug view. |

All of them start with `immersive_home/`. The floor plan's format is documented in `app/lib/utils/floor_plan.gd`.

## Running It in Home Assistant

1. Copy or link the `custom_components/immersive_home` folder into the `custom_components` folder of a Home Assistant config. On Linux and macOS a symlink keeps it up to date:

   ```bash
   ln -s /path/to/Immersive-Home/custom_components/immersive_home /path/to/config/custom_components/immersive_home
   ```

2. Restart Home Assistant and add the integration under **Settings → Devices & services**.
3. Connect the app to this Home Assistant, from a headset or from the editor on desktop. The [demo mode](/getting-started/demo-mode) doesn't use Home Assistant, so it doesn't reach the integration.

Python changes need a restart of Home Assistant. Changes to the frontend file only need a restart so the URL changes, then a reload of the browser.

To see what the integration does, turn on debug logging:

```yaml
logger:
  logs:
    custom_components.immersive_home: debug
```

## Tests

The tests in `tests/localization/` cover the `localization` package. They only need Python and pytest, not Home Assistant: `conftest.py` puts the integration's folder on the path, so `localization` is imported on its own.

```bash
pip install pytest
python -m pytest tests/localization
```

There are no tests for the Home Assistant side (`tracking.py`, `websocket_api.py`, …) yet, and the tests don't run in CI. Run them before you open a pull request that changes `localization/`.

## Validation in CI

Two workflows check the integration on every push and pull request, and once a day:

- `hassfest.yml` runs Home Assistant's [hassfest](https://developers.home-assistant.io/blog/2020/04/16/hassfest/), which checks `manifest.json`, `strings.json` and the translations.
- `validate-hacs.yml` runs the [HACS action](https://hacs.xyz/docs/publish/action), which checks that the repository meets the requirements of the Home Assistant Marketplace, the successor of HACS. The Marketplace still reads `hacs.json`. Immersive Home is listed in the Marketplace's default catalog, [hacs/default](https://github.com/hacs/default).

How the integration is packaged into `Integration.zip` for a release is described in [Releasing](/development/releasing).
