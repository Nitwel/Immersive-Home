# Rooms and Areas

Every room you set up in the app becomes a device in Home Assistant, named like the room, under **Settings → Devices & services → Immersive Home**.

## Room Sensors

Each room has two sensors:

- **Occupancy** (`binary_sensor.kitchen_occupancy`): on while someone is in the room.
- **People** (`sensor.kitchen_people`): how many people are in it. Its `people` attribute lists who.

They need [located phones and watches](/getting-started/locating-devices) or mmWave sensors; without them, the rooms stay empty. Who counts:

- every tracked phone, watch or tag in the room. Devices that belong to the same [person](https://www.home-assistant.io/integrations/person/) (their Bermuda device trackers are assigned to that person) count once, as that person, in the room of the device that's most certainly there. A phone lying on the kitchen table counts as someone in the kitchen.
- every person an mmWave target tracking sensor (LD2450) sees without a tracked device, as **Someone**.
- an mmWave presence sensor (LD2410, FP1) that senses someone makes its room occupied, even without anyone counted.

```yaml
triggers:
  - trigger: state
    entity_id: binary_sensor.living_room_occupancy
    to: "off"
    for: "00:10:00"
actions:
  - action: light.turn_off
    target:
      area_id: living_room
```

## Areas

![The Rooms tab of the Immersive Home dashboard: each room on the plan shows its area below its name, and the list shows the areas and how many people are in each room](/img/ha-page-rooms.webp)

A new room device is put in the Home Assistant area with the same name as the room; case, spaces and accents don't matter, and area aliases count too. To use another area, pick it on the **Rooms** tab of the [Immersive Home dashboard](/home-assistant/dashboard#editing-rooms), or change the area on the room's device page like for any device.

The room sensors of [tracked devices](/getting-started/locating-devices#using-rooms-in-automations) and [headsets](/home-assistant/headset-entities) show the area of their room in their `area` attribute, so automations can act on the area someone is in:

```yaml
actions:
  - action: light.turn_on
    target:
      area_id: "{{ state_attr('sensor.nils_phone_room', 'area') }}"
```

## Assigning Areas to Devices

On the **Rooms** tab of the Immersive Home dashboard, or in the integration's options (**Settings → Devices & services → Immersive Home → Configure**), you can turn on **Assign areas to placed devices**. Devices you place in a room in the app then get that room's area, if they have no area yet. Devices that already have one keep it.

## Renaming and Removing Rooms

Rooms are known by their name. Rename a room on the **Rooms** tab of the [Immersive Home dashboard](/home-assistant/dashboard#editing-rooms) to keep its device, sensors and area. Renaming it in the app makes a new device, with new sensors.

The device of a room that's gone shows as unavailable; delete it from its device page.

For places smaller than a room, like the couch or the desk, draw [zones](/home-assistant/zones).
