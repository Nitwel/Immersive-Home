# Headset Entities

Every headset that connects to Home Assistant becomes its own device under **Settings → Devices & services → Immersive Home**, with three entities.

## Room Sensor

Shows the name of the room the headset is in, as you named it in the [room setup](/getting-started/room-setup). It keeps its last value when Home Assistant restarts.

![The Room sensor of a Quest 3 on its device page, with its history of rooms over the last day](/img/ha-headset-room.webp)

Its `area` attribute is the Home Assistant [area of that room](/home-assistant/rooms-and-areas), so automations can act on the area you are in:

```yaml
triggers:
  - trigger: state
    entity_id: sensor.quest_3_room
    to: Kitchen
actions:
  - action: light.turn_on
    target:
      area_id: "{{ state_attr('sensor.quest_3_room', 'area') }}"
```

## Connected Sensor

A binary sensor that is on while the app is connected to Home Assistant, for example to pause other things while someone uses the headset.

## Notify Entity

Shows a message in the headset, as one of the app's notifications. It's unavailable while the headset isn't connected.

```yaml
actions:
  - action: notify.send_message
    target:
      entity_id: notify.quest_3
    data:
      title: Washing machine
      message: The laundry is done.
```

::: tip
The entity ids above use `quest_3` as an example. Look up the ones of your headset on its device page.
:::
