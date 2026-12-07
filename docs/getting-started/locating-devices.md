# Locating Phones and Watches

Immersive Home can show where your phones, watches and Bluetooth tags are inside your house, as live dots:

- on the [floor plan cards](/home-assistant/floor-plan-cards) in Home Assistant, 2D and 3D,
- in the [Map View](/getting-started/map-view)'s dollhouse,
- and, if you like, life size in the rooms around you.

It uses the Bluetooth distances from the [Bermuda BLE](https://github.com/agittins/bermuda) integration, together with your rooms, walls and doors from the [room setup](/getting-started/room-setup). The Immersive Home integration in Home Assistant works out the positions, all the time, whether a headset is on or not. The headset only shows them.

Bermuda on its own puts a device in the area of the Bluetooth scanner that hears it best, which is often wrong next to a wall between two rooms. Immersive Home knows where each scanner is and where the walls are. It weighs every scanner's distance and estimates:

- a position in the room,
- the most likely room, with a probability ("Kitchen 82%"),
- how sure it is.

::: warning Experimental
This feature is new. Expect a position within 1–2 m and the right room most of the time. Bluetooth signals are noisy, so don't expect sub-meter precision.
:::

## What You Need

- The **[Immersive Home integration](/home-assistant/)** in Home Assistant, in its latest version.
- **Bermuda BLE** installed in Home Assistant, with the phones, watches or tags you want to track set up in it.
- **Bluetooth scanners** that Bermuda uses, for example ESPHome Bluetooth proxies or Shelly Gen2+ devices. Use at least 3, ideally one per room.
- Your **rooms and doors** set up in the app. People can only move between rooms through doors, so missing doors make the dots stick in rooms.

## Setup

### 1. Turn on Bermuda's Distance Sensors

Bermuda creates one **Distance to &lt;scanner&gt;** sensor for each tracked device and each scanner, for example "Nils Phone Distance to Kitchen Proxy". These sensors are **disabled by default**.

In Home Assistant, open **Settings → Devices & services → Bermuda BLE**. Open each device you want to track and turn on its "Distance to …" sensors.

::: tip
A scanner is found by the name at the end of these sensors, so they have to end with the scanner's device name. If you renamed a scanner after Bermuda created the sensors, rename the sensors to match.
:::

### 2. Place Your Scanners

Every scanner has to be placed in your house so Immersive Home knows where it is. There's nothing special to place: put the scanner's device in your rooms like any other device. The headset shares the floor plan with Home Assistant, so the positions update a few seconds after you move a scanner.

- In the [Widgets panel](/getting-started/placing-devices#the-widgets-panel), select the scanner's device and press **Place device**. This places a device card with all its entities. Put the card where the scanner is.
- Or place any single entity of the scanner's device, for example a Shelly's switch that you'd place anyway.
- Or, without the headset: on the **Sensors** tab of the [Immersive Home dashboard](/home-assistant/dashboard#placing-sensors) in Home Assistant's sidebar, select the scanner and click where it is on the plan.

Place scanners at their real height too: a proxy on top of a cupboard and one on the floor are heard differently.

![The Scanners tab of the Immersive Home dashboard with the Bluetooth scanners placed in their rooms](/img/ha-page-scanners.webp)

### 3. When the Card Isn't at the Device

You may want a device card somewhere easy to reach, while the scanner itself is hidden behind the TV or in a cabinet. To place the card where you like:

1. Point at the device card with your left hand or controller and press the settings button on your left hand.
2. Turn on **Not at this card**. A small marker appears with a line to the card.
3. Grab the marker and move it to where the scanner really is.
4. Close the settings to save.

Moving the card later doesn't move the marker. To see or move the marker again, open the card's settings. Dragging a scanner on the Sensors tab moves its marker too.

### 4. See Where They Are

Every tracked device shows up as a dot:

- **Dot:** where the device most likely is. Positions are worked out every second, but a dot only moves when the device really moved (further than the estimate is unsure about), changed room or got clearly more or less certain, so the dots don't wobble. It glides over to the new position.
- **Shaded circle on the floor:** how sure the estimate is. A small circle means confident; a large one means the device could be anywhere in it.
- **Label:** the device's name and its most likely room with a probability.

A device that no scanner hears anymore is removed.

**In Home Assistant**, the 2D and 3D [floor plan cards](/home-assistant/floor-plan-cards) show the dots. Turn them off with the card's **Tracked devices** option.

![The 2D and 3D floor plan cards with a phone located in the bedroom: its dot, its shaded circle and the label "Nils Phone, Bedroom 100%"](/img/tracked-devices-card.webp)

**In the headset**, open the [Map View](/getting-started/map-view) and zoom into your house. The labels show when you are zoomed in.

## Seeing Devices Around You

You can also see the tracked devices life size, in the rooms around you. Open the menu's **Settings**, go to **Features** and turn on **Tracked Devices**.

Every tracked device then shows as a small dot at chest height, with a shaded circle on the floor and its name and room above it. The dots show through walls, so you can see who is in the next room.

If you carry a tracked phone yourself, its dot follows you around. That's a quick way to check how accurate the tracking is in each room.

## Using Rooms in Automations

Every tracked device gets a **Room** sensor in Home Assistant, for example `sensor.nils_phone_room`. You find it on the device's page, next to Bermuda's sensors. Its state is the device's most likely room, the room name you gave it in the app. It changes when the dot changes room.

| Attribute | |
|---|---|
| `probability` | How likely the device is in that room, in percent. |
| `rooms` | The probability of every room it could be in, in percent. |
| `x`, `z` | Where it is in the floor plan, in meters. |
| `radius` | How unsure the position is, in meters: the shaded circle. |
| `area` | The Home Assistant area of the room, see [Rooms and Areas](/home-assistant/rooms-and-areas). |
| `zones` | The names of the [zones](/home-assistant/zones) the device is in. |

The sensor is **unknown** while no scanner hears the device, and when it is outside every room. It is **unavailable** when the device isn't tracked anymore, for example when its "Distance to …" sensors were turned off. Only the room and its probability are kept in the history, the position changes too often.

For an automation that shouldn't react to a dot briefly passing through a room, add a `for:` to its trigger, or a condition on `probability`:

```yaml
triggers:
  - trigger: state
    entity_id: sensor.nils_phone_room
    to: Kitchen
    for: "00:00:30"
conditions:
  - condition: numeric_state
    entity_id: sensor.nils_phone_room
    attribute: probability
    above: 60
```

Every room also gets **Occupancy** and **People** sensors, which count the people mmWave sensors see too. See [Rooms and Areas](/home-assistant/rooms-and-areas).

For places smaller than a room, like the couch or the desk, draw [zones](/home-assistant/zones) on the floor plan in Home Assistant. They get the same sensors, and fire an event when a device enters or leaves them.

## mmWave Sensors

mmWave presence sensors make the positions more reliable, and some can find people who don't carry a tracked phone. Place them like the Bluetooth scanners: put the sensor's device in your rooms, where the sensor really is, or use the device card's **Not at this card** marker. Or place and turn them on the [Sensors tab](/home-assistant/dashboard#placing-sensors) in Home Assistant, which lists every mmWave sensor, placed or not. Immersive Home picks them up by their entities:

| Sensor | Examples | What it adds |
|---|---|---|
| **Presence**: a binary sensor with device class *presence* or *occupancy* | HLK-LD2410, Aqara FP1 | When it reports nobody, no tracked device can be in its area. Dots no longer stick to an empty room next door. |
| **Target tracking**: sensors named *target 1 x*, *target 1 y*, … | HLK-LD2450 in ESPHome | Sees up to 3 people as points. A point close to a tracked device pulls its dot there, much more precisely than Bluetooth alone. People it sees without a tracked device show up as grey **Someone** dots. |

**Which way the sensor looks matters.** A sensor covers a cone of ±60° in front of it, up to 5 m (6 m for target tracking), and doesn't look through walls. It looks out of the front of its widget or device card, so place the card flat on the wall facing into the room, the way the sensor is mounted, or turn the sensor on the Sensors tab. A presence sensor card turned to face the floor counts as mounted on the ceiling and covers a circle of 3 m below it. Target tracking sensors measure from their front, so they have to hang on a wall.

::: info
Motion sensors (PIR, device class *motion*) aren't used: they miss people who sit still, and "nobody here" is what the localization relies on.
:::

::: tip
If the grey dots of an LD2450 appear mirrored, left and right swapped, the sensor reports x the other way around. Record 3 or more spots on the [Calibration tab](/home-assistant/dashboard#mmwave-sensors): it finds that out and corrects it.
:::

## Getting Better Results

- **More scanners help most.** One per room is a good start. Rooms with only distant scanners are hard to tell apart.
- **Spread them out.** Scanners in a line, or all along one wall, can't tell positions along that line apart.
- **Place them accurately**, including their height, and use the marker for hidden scanners. A scanner placed 2 m off pulls every estimate with it.
- **Check your doors.** A missing door between two rooms means a dot can only move between them by losing track and finding the device again.
- **Bermuda's attenuation setting** is used to turn its distances back into signal strengths. If it can't be read, the default of 3 is assumed.
- **Calibrate.** Scanners and phones differ by a few dB, and walls block more or less than the default 5 dB. Record a few spots on the [Calibration tab](/home-assistant/dashboard#calibrating-the-tracking) in Home Assistant, and the tracking learns how yours behave.

## Checking the Setup

Common setup problems show up in Home Assistant under **Settings → Repairs**, and disappear once they're fixed:

- none of Bermuda's "Distance to …" sensors are turned on,
- a tracked device has its "Distance to …" sensors turned off for some placed scanners,
- scanners Bermuda measures to that aren't placed in your rooms, or whose name matches no device,
- a floor plan with several rooms but no doors.

They're only shown when Bermuda is set up and your floor plan has rooms. If you don't want to fix one, for example a scanner in the garage you left out on purpose, ignore it in the repair's menu.

To see what the tracking works with, open the **Setup check** tab of the [Immersive Home dashboard](/home-assistant/dashboard) in the sidebar. You can also turn on **Debug tracking** in a floor plan card's options (or `debug: true` in its YAML), which shows the same below the plan.

![The Setup check tab: the scanners on the plan with dashed circles at the distance each reports, the phone's guesses as small dots, and on the right the checklist and the distance of every scanner to the phone](/img/ha-setup-check.webp)

A checklist tells:

- whether the floor plan and the rooms are there,
- how many Bermuda scanners and mmWave sensors were found,
- how many of Bermuda's "Distance to …" sensors are still disabled,
- scanners Bermuda measures to that aren't placed in the house, or whose name matches no device,
- mmWave sensors that aren't placed, and other devices with a presence or occupancy sensor that aren't placed, in case they are mmWave sensors,
- which devices are tracked.

Target tracking sensors (LD2450) that aren't placed also show up in Home Assistant's repairs.

Then, updated every second:

- a table of every scanner and the distance it reports to each device, or *not heard*,
- the mmWave sensors, whether they sense someone and how they are mounted,
- each device's room, how unsure its position is, whether an mmWave sensor sees it, and how far its dot lags behind the newest estimate.

The page and the 2D card also draw it on the plan:

- **Black squares:** the scanners. Around each one, a dashed circle per device at the distance Bermuda reports. Where the circles of a device meet is where the distances point to.
- **Small dots:** each device's guesses, in its color. Spread out means unsure.
- **Hollow ring:** a device's newest estimate. The solid dot only follows when it moved enough.
- **Shaded areas:** what each mmWave sensor covers, green while it senses nobody and orange while it senses someone. Crosses are the people a target tracking sensor sees, with a line to the device it matched.

::: tip
A scanner whose circles are always too big or too small is placed wrong, or its signal is weaker or stronger than Bermuda assumes. A device that's never heard by a scanner in the same room points to a scanner that's off, or far from where it's placed.
:::

## Troubleshooting

**No dots at all.** Open the Setup check, its checklist shows what's missing. Make sure the "Distance to …" sensors are turned on and that their names end with the scanner's device name. Check that at least one scanner is placed in your rooms, that the tracked device is in range, and that the Immersive Home integration is up to date. With debug logging for `custom_components.immersive_home`, it logs how many devices and scanners it found.

**Dots jump between rooms.** Add a scanner to the rooms involved, or move one so it hears only one of the rooms well.

**Dots are always off in the same direction.** One scanner is probably placed in the wrong spot, or its device card sits away from the scanner without a marker.

## How It Works

The Immersive Home integration follows each tracked device with a few hundred guesses of where it could be (a particle filter):

1. Every second, each guess moves a little at walking speed. Guesses can't pass through walls, only through doors.
2. Each scanner's distance from Bermuda is compared with what a device at each guess would give: the distance to the scanner, plus a loss for every wall in between. A scanner that doesn't hear the device at all counts too: it points away from that scanner.
3. mmWave sensors that sense nobody rule out the guesses in their area. A point a target tracking sensor sees is matched to the tracked device most of whose guesses are close to it, once Bluetooth has narrowed that device down, and favors the guesses near the point.
4. Guesses that explain the readings well are kept, poor ones are dropped.

The dot is the average of the guesses. The circle is how far they spread, and the room probability is the share of guesses in each room.

## Limitations

- People only an mmWave sensor sees (the grey **Someone** dots) have no sensors of their own, they only count in the People sensors of rooms and zones, and fire no zone events.
- One floor only.
- Bluetooth alone places a device to 1–2 m, too coarse for small zones. See [How small can a zone be?](/home-assistant/zones#how-small-can-a-zone-be)
- mmWave sensors don't know who they see. Two people standing close together can be mixed up until they move apart.
