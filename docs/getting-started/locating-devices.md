# Locating Phones and Watches

Immersive Home can show where your phones, watches and Bluetooth tags are inside your house, as live dots in the [Map View](/getting-started/map-view)'s dollhouse and, if you like, life size in the rooms around you. It uses the Bluetooth distances from the [Bermuda BLE](https://github.com/agittins/bermuda) integration, together with your rooms, walls and doors from the [room setup](/getting-started/room-setup).

Bermuda on its own puts a device in the area of the Bluetooth scanner that hears it best, which is often wrong next to a wall between two rooms. Immersive Home knows where each scanner is and where the walls are. It weighs every scanner's distance and estimates:

- a position in the room,
- the most likely room, with a probability ("Kitchen 82%"),
- how sure it is.

::: warning Experimental
This feature is new. Expect a position within 1–2 m and the right room most of the time. Bluetooth signals are noisy, so don't expect sub-meter precision.
:::

## What You Need

- **Bermuda BLE** installed in Home Assistant, with the phones, watches or tags you want to track set up in it.
- **Bluetooth scanners** that Bermuda uses, for example ESPHome Bluetooth proxies or Shelly Gen2+ devices. Use at least 3, ideally one per room.
- Your **rooms and doors** set up in the app. People can only move between rooms through doors, so missing doors make the dots stick in rooms.

## Setup

### 1. Turn on Bermuda's Distance Sensors

Bermuda creates one **Distance to &lt;scanner&gt;** sensor for each tracked device and each scanner, for example "Nils Phone Distance to Kitchen Proxy". These sensors are **disabled by default**.

In Home Assistant, open **Settings → Devices & services → Bermuda BLE**. Open each device you want to track and turn on its "Distance to …" sensors.

::: tip
The app finds a scanner by the name at the end of these sensors, so they have to end with the scanner's device name. If you renamed a scanner after Bermuda created the sensors, rename the sensors to match.
:::

### 2. Place Your Scanners

Every scanner has to be placed in your house so the app knows where it is. There's nothing special to place: put the scanner's device in your rooms like any other device.

- In the [Widgets panel](/getting-started/placing-devices#the-widgets-panel), select the scanner's device and press **Place all**. This places a device card with all its entities. Put the card where the scanner is.
- Or place any single entity of the scanner's device, for example a Shelly's switch that you'd place anyway.

Place scanners at their real height too: a proxy on top of a cupboard and one on the floor are heard differently.

### 3. When the Card Isn't at the Device

You may want a device card somewhere easy to reach, while the scanner itself is hidden behind the TV or in a cabinet. To place the card where you like:

1. Point at the device card with your left hand or controller and press the settings button on your left hand.
2. Turn on **Not at this card**. A small marker appears with a line to the card.
3. Grab the marker and move it to where the scanner really is.
4. Close the settings to save.

Moving the card later doesn't move the marker. To see or move the marker again, open the card's settings.

### 4. Open the Map View

Open the [Map View](/getting-started/map-view) and zoom into your house. After a few seconds, every tracked device shows up as a dot:

- **Dot:** where the device most likely is. It glides to new positions as Bermuda reports new distances.
- **Shaded circle on the floor:** how sure the estimate is. A small circle means confident; a large one means the device could be anywhere in it.
- **Label** (when zoomed in): the device's name and its most likely room with a probability.

A device that no scanner has heard for 20 seconds is hidden.

Tracking starts the first time you open the Map View (or turn on the setting below) and keeps running in the background, so the dots are already up to date the next time you open it.

## Seeing Devices Around You

You can also see the tracked devices life size, in the rooms around you. Open the menu's **Settings**, go to **Features** and turn on **Tracked Devices**.

Every tracked device then shows as a small dot at chest height, with a shaded circle on the floor and its name and room above it. The dots show through walls, so you can see who is in the next room.

If you carry a tracked phone yourself, its dot follows you around. That's a quick way to check how accurate the tracking is in each room.

## Getting Better Results

- **More scanners help most.** One per room is a good start. Rooms with only distant scanners are hard to tell apart.
- **Spread them out.** Scanners in a line, or all along one wall, can't tell positions along that line apart.
- **Place them accurately**, including their height, and use the marker for hidden scanners. A scanner placed 2 m off pulls every estimate with it.
- **Check your doors.** A missing door between two rooms means a dot can only move between them by losing track and finding the device again.
- **Keep Bermuda's attenuation at its default of 3.** The app turns Bermuda's distances back into signal strengths and currently assumes this value.

## Troubleshooting

**No dots at all.** Make sure the "Distance to …" sensors are turned on and that their names end with the scanner's device name. Check that at least one scanner is placed in your rooms and that the tracked device is in range.

**Dots jump between rooms.** Add a scanner to the rooms involved, or move one so it hears only one of the rooms well.

**Dots are always off in the same direction.** One scanner is probably placed in the wrong spot, or its device card sits away from the scanner without a marker.

## How It Works

Each tracked device is followed by a few hundred guesses of where it could be (a particle filter):

1. Every half second, each guess moves a little at walking speed. Guesses can't pass through walls, only through doors.
2. Each scanner's distance from Bermuda is compared with what a device at each guess would give: the distance to the scanner, plus a loss for every wall in between. A scanner that doesn't hear the device at all counts too: it points away from that scanner.
3. Guesses that explain the readings well are kept, poor ones are dropped.

The dot is the average of the guesses. The circle is how far they spread, and the room probability is the share of guesses in each room.

## Limitations

- Positions are only shown in the headset (Map View and life size). They aren't sent to Home Assistant yet, so they can't be used in automations.
- One floor only.
- Tracking runs only while the app is open.
