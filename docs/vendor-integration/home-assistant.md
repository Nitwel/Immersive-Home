# Integration with Home Assistant

The Immersive Home integration connects your headsets with Home Assistant. Installing it is optional, but it adds:

- a **Room** sensor for every headset that shows which room you are in, so you can build automations based on where you are in your home, a **Connected** sensor, and a [notify entity](#headset-entities) to show messages in the headset,
- an **Occupancy** and a **People** sensor for every room, and rooms linked to your [Home Assistant areas](#rooms-and-areas),
- [zones](#zones) you draw on the floor plan in Home Assistant, like the couch or the desk, with their own sensors and events to trigger automations,
- an [Immersive Home page](#the-immersive-home-page) in the sidebar for administrators: draw zones, set the rooms' areas, see a heatmap of where people spend their time and check the tracking setup,
- a **shared home**: your rooms, doors and placed devices are stored in Home Assistant, so every headset connected to it shows the same home,
- two dashboard cards that show your floor plan with the live state of your devices: a [2D floor plan and a 3D dollhouse](#floor-plan-cards).

The app detects the integration automatically. Each headset is added as its own device when the app connects, and stays set up after Home Assistant restarts.

![Integration inside Home Assistant](/img/ha-integration.png)

The integration needs Home Assistant 2024.7 or newer.

## Installation

### With HACS

1. Open HACS in Home Assistant.
2. Open the menu in the top right and select **Custom repositories**.
3. Add `https://github.com/Nitwel/Immersive-Home` with the type **Integration**.
4. Search for **Immersive Home** in HACS and download it.
5. Restart Home Assistant.

### Manually

1. Download the latest release from [GitHub](https://github.com/Nitwel/Immersive-Home/releases/latest/download/Integration.zip).
2. Extract the zip file into a folder called `immersive_home` in the `custom_components` folder of your Home Assistant instance.
3. Restart Home Assistant.

### Adding the Integration

1. Go to **Settings → Devices & services** and click **Add integration**.
2. Search for **Immersive Home** and confirm.

This only has to be done once. It makes Home Assistant load the integration, so your headsets can add themselves.

### Connecting the Headset

Start the app and connect it to Home Assistant. The headset registers itself and shows up under **Settings → Devices & services → Immersive Home** as its own device. You don't need to add headsets by hand.

::: tip Upgrading from an older version
Older versions needed an `immersive_home:` line in `configuration.yaml`. It still works: the integration is set up from it automatically, and Home Assistant shows a repair notice. You can then remove the line from `configuration.yaml` and restart.

Older versions could also create a second "Immersive Home" entry for the same headset. If you see duplicate entries after upgrading, delete them and let the headset register again.
:::

## Headset Entities

Every headset gets:

- a **Room** sensor that shows the name of the room the headset is in. It keeps its last value when Home Assistant restarts. Its `area` attribute is the [area of that room](#rooms-and-areas).
- a **Connected** sensor, on while the app is connected to Home Assistant.
- a **notify** entity that shows a message in the headset, as one of the app's notifications. It's unavailable while the headset isn't connected.

```yaml
actions:
  - action: notify.send_message
    target:
      entity_id: notify.quest_3
    data:
      title: Washing machine
      message: The laundry is done.
```

## Diagnostics

When you report a problem, attach the integration's diagnostics: open **Settings → Devices & services → Immersive Home**, open the menu of the Immersive Home entry and select **Download diagnostics**. It contains your floor plan, your rooms and their areas, your zones, and what the tracking found, so we can see your setup. Of the heatmap it only tells whether it records and how much, not where anyone was. The linked QR code's text and the headsets' ids are left out. Each headset has its own diagnostics with its version and connection.

## Rooms and Areas

Every room you set up in the app becomes a device in Home Assistant, named like the room, under **Settings → Devices & services → Immersive Home**. Each room has two sensors:

- **Occupancy** (`binary_sensor.kitchen_occupancy`): on while someone is in the room.
- **People** (`sensor.kitchen_people`): how many people are in it. Its `people` attribute lists who.

They need [located phones and watches](/getting-started/locating-devices) or mmWave sensors; without them, the rooms stay empty. Who counts:

- every tracked phone, watch or tag in the room. Devices that belong to the same [person](https://www.home-assistant.io/integrations/person/) (their Bermuda device trackers are assigned to that person) count once, as that person, in the room of the device that's most certainly there. A phone lying on the kitchen table counts as someone in the kitchen.
- every person an mmWave target tracking sensor (LD2450) sees without a tracked device, as **Someone**.
- an mmWave presence sensor (LD2410, FP1) that senses someone makes its room occupied, even without anyone counted.

**Areas.** A new room device is put in the Home Assistant area with the same name as the room; case, spaces and accents don't matter, and area aliases count too. To use another area, pick it on the **Rooms** tab of the [Immersive Home page](#the-immersive-home-page), or change the area on the room's device page like for any device. The room sensors of tracked devices and headsets show the area of their room in their `area` attribute, so automations can act on the area someone is in:

```yaml
actions:
  - action: light.turn_on
    target:
      area_id: "{{ state_attr('sensor.nils_phone_room', 'area') }}"
```

**Assigning areas to devices.** On the **Rooms** tab of the Immersive Home page, or in the integration's options (**Settings → Devices & services → Immersive Home → Configure**), you can turn on **Assign areas to placed devices**. Devices you place in a room in the app then get that room's area, if they have no area yet. Devices that already have one keep it.

Rooms are known by their name. Rename a room on the **Rooms** tab of the [Immersive Home page](#editing-rooms) to keep its device, sensors and area. Renaming it in the app makes a new device, with new sensors. The device of a room that's gone shows as unavailable; delete it from its device page.

## Zones

Zones are areas you draw on the floor plan yourself, smaller than a room or across rooms: the couch, the desk, the front door, the kids' play corner. They work like rooms: each has sensors, and automations can react when someone enters or leaves one.

### Drawing Zones

Zones are drawn in Home Assistant, not in the app, on the **Zones** tab of the [Immersive Home page](#the-immersive-home-page). It shows your floor plan from above, with the tracked devices on it.

1. Click **Draw zone** and drag a rectangle on the plan.
2. Type a name for the zone in the list on the right.
3. Change its shape:
   - **Move:** drag the zone.
   - **Move a corner:** drag the corner.
   - **Add a corner:** drag the dot in the middle of a side.
   - **Remove a corner:** right-click it.
4. **Delete:** select the zone and click **Delete zone**, or press the Delete key.

Changes are saved right away. The turn button turns the plan, so it matches how you picture your home. The list shows who is in each zone.

Zones are stored in Home Assistant, separately from the home the headsets share: changing your rooms in the app doesn't change them. A zone stays where you drew it, so redraw it if you move a room in the app.

### Zone Sensors and Events

Every zone becomes a device, named like the zone, with two sensors:

- **Occupancy** (`binary_sensor.couch_occupancy`): on while someone is in the zone.
- **People** (`sensor.couch_people`): how many people are in it. Its `people` attribute lists who.

Who counts works [like in rooms](#rooms-and-areas): every tracked phone, watch or tag, once per person, and the people an mmWave target tracking sensor (LD2450) sees as **Someone**. A new zone's device gets the area of the room around its middle. Renaming the zone renames its device; deleting the zone deletes its device.

The [Room sensor](/getting-started/locating-devices#using-rooms-in-automations) of every tracked device lists the zones the device is in in its `zones` attribute.

When a tracked device enters or leaves a zone, the integration fires an `immersive_home_zone_entered` or `immersive_home_zone_left` event:

| Field | |
|---|---|
| `zone_id` | The zone's id. |
| `zone` | The zone's name. |
| `device_id` | The Home Assistant id of the tracked device. |
| `name` | The tracked device's name. |
| `person` | The person the device belongs to, or `null`. |

```yaml
triggers:
  - trigger: event
    event_type: immersive_home_zone_entered
    event_data:
      zone: Couch
      person: Nils
actions:
  - action: scene.turn_on
    target:
      entity_id: scene.movie_time
```

People only an mmWave sensor sees fire no events, they have no lasting identity. Use the zone's Occupancy sensor for them.

::: tip How small can a zone be?
Phones and watches are only located to 1–2 m with Bluetooth. A device is counted in a zone once most of its likely positions are inside, so a zone smaller than about 2 × 2 m (the page warns below 4 m²) rarely sees one. For a couch or a desk, use an mmWave target tracking sensor (LD2450) covering it: it locates people to about 10 cm, and pulls a tracked device's position there when it sees its owner.
:::

## The Immersive Home Page

The integration adds an **Immersive Home** page to Home Assistant's sidebar, for administrators only. It shows your floor plan from above, with a tab for each task. The turn button at the top turns the plan, so it matches how you picture your home. Zoom in with the mouse wheel, a pinch or the buttons in the plan's corner, and drag the floor to move around; the button below them shows the whole plan again. On the tabs to draw and place things on, a grid shows every meter (every 5 m when zoomed far out), in the house's own directions; the label in the corner says which.

- **Zones:** draw and change [zones](#drawing-zones).
- **Rooms:** every room with who is in it and its area. Select a room on the plan or in the list to [edit it](#editing-rooms). Below the rooms is the **Assign areas to placed devices** option, see [Rooms and Areas](#rooms-and-areas).
- **Scanners:** your Bluetooth scanners, and [where they are](#placing-scanners).
- **Calibration:** [teach the tracking](#calibrating-the-tracking) how your scanners, walls and phones behave.
- **Heatmap:** where people spent their time, see below.
- **Setup check:** what the tracking of phones and watches works with, live: the checklist, what each scanner and mmWave sensor reads, and the scanners, distances and guesses drawn on the plan. See [Checking the Setup](/getting-started/locating-devices#checking-the-setup).

### Editing Rooms

Select a room on the **Rooms** tab to change it. Its details open in the list:

- **Name:** type a new name and press Enter. The room keeps its device, sensors and area in Home Assistant, and its doors and placed devices move along. Names can't contain `. : @ / " %`.
- **Area:** the Home Assistant area of the room, or **New area…** to make one.
- **Height:** the height of its walls.
- **Walls:** on the plan, drag a corner to move it, drag the dot in the middle of a wall to add a corner, right-click a corner to remove it. A corner snaps to the corners and walls of the other rooms, so walls stay shared. Doors on a moved wall stay on it.
- **Doors:** click **Add door**, then click on a wall shared with another room. Select a door in the list or on the plan, then drag its ends to make it wider or narrower, or the door itself to move it along the wall. Delete a door with its button or the Delete key.

Changes are saved right away and reach the headsets at once. If a headset changes the home at the same time, the page says so; try again. New rooms are made in the app.

### Placing Scanners

The **Scanners** tab lists the Bluetooth scanners Bermuda measures distances to, and how many phones and watches each one hears now. Phones and watches are only located with [placed scanners](/getting-started/locating-devices#_2-place-your-scanners), and you can place them here instead of in the headset:

- **Place a scanner:** select it in the list, then click on the plan where it is. Set its **Height above the floor** in the list, before or after.
- **Move it:** drag it on the plan.
- **Its card in the app:** a scanner placed here without a device card gets a small card of its own in the app, at the same spot. A scanner that has a card in the app keeps its card where it hangs: the scanner moves away from it with the card's **Not at this card** marker, drawn on the plan with a dashed line to the card. **Back at its card** removes the marker again.
- **Remove its card:** takes the scanner off the floor plan, in the headsets too.

Changes reach the headsets right away.

### Calibrating the Tracking

The tracking assumes every scanner hears equally well, every phone sends as loud as Bermuda expects, and every wall blocks 5 dB of the signal. Real ones differ: an ESPHome proxy in a metal case hears less, a watch sends quieter than a phone, a concrete wall blocks more than a drywall. The **Calibration** tab measures this in your home:

1. Pick the phone or watch you carry in **Device**.
2. Stand still somewhere in a room, holding the device as you usually carry it, and click on the plan where you stand. The grid helps finding the spot.
3. Click **Record here** and stay where you are while its distances to the scanners are recorded (20 seconds by default).
4. Repeat at 5 or more spots, spread over your rooms, near and far from the scanners. Record with each phone or watch you track, if you can.

From 3 spots on, the tab shows the result:

- how far off the spots are located without and with the calibration. With more than 3 spots each spot is located with a calibration made from the other spots, as a new place would be;
- on the plan, where each spot was located: the grey ring without the calibration, the green dot with it;
- how much each wall blocks, how much louder or quieter each scanner hears than the others, and each recorded device sends.

**Use the calibration for tracking** is on by default; turn it off to compare, the spots stay. The spots keep where the scanners were when they were recorded, so moving a scanner later doesn't spoil them, but record new spots near it. Delete a spot that went wrong, for example because you moved while it was recorded, with its button, or start over with **Clear calibration**.

### Heatmap

The heatmap colors the floor where people spent their time, from blue (a little) to red (most), and lists the time spent in each room. Choose today, the last 7 or the last 14 days, and everyone or one person.

- It needs [located phones and watches](/getting-started/locating-devices) or mmWave target tracking sensors (LD2450).
- Each person counts once at a time: devices of the same Home Assistant [person](https://www.home-assistant.io/integrations/person/) count as that person, at the device that's most certainly located. A tracked device without a person counts under its own name, people only an mmWave sensor sees as **Someone**. A phone left lying on a table counts as someone at that table.
- Devices whose position is unsure by more than 3 m don't count, they would smear the map.

The integration records it in Home Assistant, for the last 14 days only. It's stored with your Home Assistant configuration in `.storage/immersive_home.heatmap`, apart from the recorder and its history. Untick **Record** to stop recording; what was recorded stays until you click **Clear heatmap**.

## Shared Home

With the integration, Home Assistant stores your home: the rooms, doors, placed devices with their settings, the reference and the linked QR code. It is the source of truth, so you can use several headsets with the same Home Assistant and they all show the same home.

- **First headset:** when it connects, it shares the home you set up on it.
- **Other headsets:** when they connect, they load the shared home. A new headset doesn't know where your real home is yet, so line it up once: press **Scan** in the Room Setup and look at the [linked QR code](/getting-started/room-setup#aligning-with-a-qr-code), or use [Fix](/getting-started/room-setup#fixing-the-alignment-by-hand). From then on the headset keeps it lined up by itself.
- **Changes:** when you change something on a headset, it is sent to Home Assistant a few seconds later and shows up on the other headsets right away. Changes from another headset wait until you finish editing a room, a door or the reference.
- **Offline:** each headset keeps a copy of the home, so it also works while Home Assistant can't be reached. Changes made meanwhile are sent when it connects again.

If two headsets change the home at the same time, the change that reaches Home Assistant first wins. The other headset gets the newer home, and its own changes are kept in a backup file in the app's `house_backups` folder.

::: tip Upgrading from an older version
Older versions only sent a copy of the home to Home Assistant and kept the real one on the headset. After updating both the app and the integration, the first headset that connects shares its home. If another headset had a different home, it loads the shared one and keeps its own in a backup.
:::

## Floor Plan Cards

The integration ships two dashboard cards. They are loaded automatically, you don't need to add a resource. Add them from the card picker in the dashboard editor or with YAML. Both cards have a visual editor.

![The 2D floor plan card with the temperature map, and the 3D dollhouse card, both with lights and sensor values](/img/floor-plan-cards.webp)

Both cards:

- show lights that are on in their colour, and other active devices in Home Assistant's active colour,
- show sensor values under their markers,
- show one marker per device: a device card placed in the app is one marker, and so are the entities of one device placed in the same room. The number on a marker is how many entities the device has,
- run the device's main action when you click its marker: toggle a light, switch, fan or cover, play or pause media, press a button, run a scene or script. Other devices (locks, alarms, climate, sensors, ...) open their details instead, so nothing is unlocked by accident,
- list all entities of the device with their switches when you hold a marker, right-click it or press the context menu key. Click an entity in the list for its details,
- highlight the rooms a headset is in,
- push markers that would overlap apart and draw a line to their real position,
- can colour the rooms by **temperature** or **humidity**, using the temperature and humidity sensors and climate entities placed in each room. The scales are 16–30 °C and 20–80 %, the same as in the app's [Map View](/getting-started/map-view). Switch between the maps with the buttons below the plan.

### 2D Floor Plan

```yaml
type: custom:immersive-home-floor-plan-card
title: Home
north_up: false        # turn the plan so north is up
rotation: 0            # degrees clockwise, when north_up is off
show_compass: true
show_room_names: true
show_headsets: true    # highlight the rooms a headset is in
show_tracked: true     # phones and watches located with Bermuda BLE, see Locating Phones and Watches
show_zones: true       # the zones drawn in the Immersive Home page, filled while someone is in them
debug: false           # what the tracking found and what each sensor reads, to check the setup
overlay: none          # none, temperature or humidity
group_devices: true    # one marker per device; false: one per entity, click opens it
hide_entities: []      # placed entities not to show
```

### 3D Dollhouse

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
