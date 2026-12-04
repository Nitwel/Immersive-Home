# Floor Plan Cards

The integration ships two dashboard cards that show the floor plan of your [shared home](/home-assistant/shared-home) with the live state of your devices: a 2D floor plan and a 3D dollhouse.

They are loaded automatically, you don't need to add a resource. Add them from the card picker in the dashboard editor or with YAML. Both cards have a visual editor.

![The 2D floor plan card with the temperature map, and the 3D dollhouse card, both with lights and sensor values](/img/floor-plan-cards.webp)

## What Both Cards Show

- lights that are on in their colour, and other active devices in Home Assistant's active colour,
- sensor values under their markers,
- one marker per device: a device card placed in the app is one marker, and so are the entities of one device placed in the same room. The number on a marker is how many entities the device has,
- the rooms a headset is in, highlighted,
- phones and watches [located with Bermuda BLE](/getting-started/locating-devices), as live dots,
- the rooms coloured by **temperature** or **humidity**, using the temperature and humidity sensors and climate entities placed in each room. The scales are 16–30 °C and 20–80 %, the same as in the app's [Map View](/getting-started/map-view). Switch between the maps with the buttons below the plan.

Markers that would overlap are pushed apart, with a line to their real position.

## Using the Markers

- **Click** a marker to run the device's main action: toggle a light, switch, fan or cover, play or pause media, press a button, run a scene or script. Other devices (locks, alarms, climate, sensors, ...) open their details instead, so nothing is unlocked by accident.
- **Hold** a marker, right-click it or press the context menu key to list all entities of the device with their switches. Click an entity in the list for its details.

## 2D Floor Plan

```yaml
type: custom:immersive-home-floor-plan-card
title: Home
north_up: false        # turn the plan so north is up
rotation: 0            # degrees clockwise, when north_up is off
show_compass: true
show_room_names: true
show_headsets: true    # highlight the rooms a headset is in
show_tracked: true     # phones and watches located with Bermuda BLE, see Locating Phones and Watches
show_zones: true       # the zones drawn in the Immersive Home dashboard, filled while someone is in them
debug: false           # what the tracking found and what each sensor reads, to check the setup
overlay: none          # none, temperature or humidity
group_devices: true    # one marker per device; false: one per entity, click opens it
hide_entities: []      # placed entities not to show
```

With `debug: true` (**Debug tracking** in the visual editor), the card shows the same as the [Setup check](/getting-started/locating-devices#checking-the-setup) below the plan.

## 3D Dollhouse

```yaml
type: custom:immersive-home-floor-plan-3d-card
title: Home
pitch: 55              # degrees the view looks down, 15 (side) to 90 (top)
rotation: 30           # starting turn in degrees, when north_up is off
aspect_ratio: 1.333    # width / height of the view
show_lighting: true    # lights that are on light up their room
# plus all the options of the 2D card
```

The 3D card shows your rooms at their real height with door openings, and devices at the height you placed them.

- **Turn and tilt:** drag, or use the arrow keys.
- **Zoom:** scroll wheel, trackpad or pinch, or the `+` and `-` keys.
- **Pan:** right-drag, shift-drag or drag with two fingers.
- **Reset:** double-click, press Home or use the reset button.

On touch screens a horizontal swipe turns the house and a vertical swipe scrolls the page.
