# Dashboard

The integration adds the Immersive Home dashboard to Home Assistant's sidebar, as **Immersive Home**. It is for administrators only. It shows your floor plan from above, with a tab for each task:

| Tab | |
|---|---|
| **Zones** | Draw and change [zones](/home-assistant/zones#drawing-zones). |
| **Rooms** | Every room with who is in it and its area. [Edit a room](#editing-rooms): its name, area, walls and doors. |
| **Sensors** | Your Bluetooth scanners and mmWave sensors, and [where they are](#placing-sensors). |
| **Calibration** | [Teach the tracking](#calibrating-the-tracking) how your scanners, walls and phones behave. |
| **Heatmap** | [Where people spent their time](#heatmap). |
| **Setup check** | What the tracking of phones and watches works with, live: the checklist, what each scanner and mmWave sensor reads, and the scanners, distances and guesses drawn on the plan. See [Checking the Setup](/getting-started/locating-devices#checking-the-setup). |

## Moving Around the Plan

- The turn button at the top turns the plan, so it matches how you picture your home.
- Zoom in with the mouse wheel, a pinch or the buttons in the plan's corner. The button below them shows the whole plan again.
- Drag the floor to move around.

On the tabs to draw and place things on, a grid shows every meter (every 5 m when zoomed far out), in the house's own directions; the label in the corner says which.

## Editing Rooms

Select a room on the **Rooms** tab, on the plan or in the list, to change it. Its details open in the list:

![The Rooms tab: the floor plan with four rooms, each with its area, and the list of rooms with who is in them](/img/ha-page-rooms.webp)

- **Name:** type a new name and press Enter. The room keeps its device, sensors and area in Home Assistant, and its doors and placed devices move along. Names can't contain `. : @ / " %`.
- **Area:** the Home Assistant area of the room, or **New area…** to make one. See [Rooms and Areas](/home-assistant/rooms-and-areas#areas).
- **Height:** the height of its walls.
- **Walls:** on the plan, drag a corner to move it, drag the dot in the middle of a wall to add a corner, right-click a corner to remove it. A corner snaps to the corners and walls of the other rooms, so walls stay shared. Doors on a moved wall stay on it.
- **Doors:** click **Add door**, then click on a wall shared with another room. Select a door in the list or on the plan, then drag its ends to make it wider or narrower, or the door itself to move it along the wall. Delete a door with its button or the Delete key.

Below the rooms is the **Assign areas to placed devices** option, see [Assigning Areas to Devices](/home-assistant/rooms-and-areas#assigning-areas-to-devices).

Changes are saved right away and reach the headsets at once. If a headset changes the home at the same time, the dashboard says so; try again. New rooms are made in the app, see [Room Setup](/getting-started/room-setup).

## Placing Sensors

The **Sensors** tab lists the Bluetooth scanners Bermuda measures distances to and the [mmWave sensors](/getting-started/locating-devices#mmwave-sensors), with how many phones and watches each scanner hears now and how many people each mmWave sensor sees. Phones and watches are only located with [placed scanners](/getting-started/locating-devices#_2-place-your-scanners), people only seen by placed mmWave sensors, and you can place them here instead of in the headset:

![The Sensors tab: Bluetooth scanners placed on the floor plan, and the list with the room of each and how many phones it hears](/img/ha-page-scanners.webp)

- **Place a sensor:** select it in the list, then click on the plan where it is. Set its **Height above the floor** in the list, before or after. mmWave sensors start at 1.6 m.
- **Move it:** drag it on the plan.
- **Turn an mmWave sensor:** a placed mmWave sensor is drawn with the area it covers, as the tracking takes it: ±60° and 5 m out of its front (6 m for target tracking), cut off at the walls. Select it, then drag the handle in front of it, type the angle in **Facing**, or use the turn buttons. A sensor whose card in the app looks down counts as mounted on the ceiling and covers 3 m around it; **On a wall instead** turns it onto a wall.
- **See what it sees:** a selected target tracking sensor (LD2450) shows the people it sees right now as orange dots, where they are with the sensor placed and turned as drawn. Stand in front of it alone, then move and turn it until your dot is where you stand. For the exact position, [calibrate it](#mmwave-sensors) afterwards.
- **Its card in the app:** a sensor placed here without a device card gets a small card of its own in the app, at the same spot, turned the way the sensor faces. A sensor that has a card in the app keeps its card where it hangs: the sensor moves away from it with the card's **Not at this card** marker, drawn on the plan with a dashed line to the card. **Back at its card** removes the marker again. An mmWave sensor turned here keeps that direction even when its card is turned in the app; **Face like its card** goes back to the card's direction.
- **Remove its card:** takes the sensor off the floor plan, in the headsets too.

Changes reach the headsets right away.

## Calibrating the Tracking

The tracking assumes every scanner hears equally well, every phone sends as loud as Bermuda expects, and every wall blocks 5 dB of the signal. Real ones differ: an ESPHome proxy in a metal case hears less, a watch sends quieter than a phone, a concrete wall blocks more than a drywall. The **Calibration** tab measures this in your home:

1. Pick the phone or watch you carry in **Device**.
2. Stand still somewhere in a room, holding the device as you usually carry it, and click on the plan where you stand. The grid helps finding the spot.
3. Click **Record here** and stay where you are while its distances to the scanners are recorded (20 seconds by default).
4. Repeat at 5 or more spots, spread over your rooms, near and far from the scanners. Record with each phone or watch you track, if you can.

From 3 spots on, the tab shows the result:

- how far off the spots are located without and with the calibration. With more than 3 spots each spot is located with a calibration made from the other spots, as a new place would be;
- on the plan, where each spot was located: the grey ring without the calibration, the green dot with it;
- how much each wall blocks, how much louder or quieter each scanner hears than the others, and each recorded device sends.

![The Calibration tab with six recorded spots: on the plan, where each spot was located without the calibration (grey rings) and with it (green dots); in the list, the spots and the result](/img/ha-page-calibration.webp)

**Use the calibration for tracking** is on by default; turn it off to compare, the spots stay. The spots keep where the scanners were when they were recorded, so moving a scanner later doesn't spoil them, but record new spots near it. Delete a spot that went wrong, for example because you moved while it was recorded, with its button, or start over with **Clear calibration**.

### mmWave Sensors

An mmWave sensor that tracks people as points, like the HLK-LD2450, reports where it sees someone relative to itself. Where that is on the plan depends on where it is placed and which way it faces, which is rarely exact, and firmwares differ in which side is +x. The same spots calibrate it:

1. Place the sensor on the wall where it hangs, facing into the room, on the [Sensors tab](#placing-sensors) or with its device card in the app.
2. Record spots where the sensor sees you, with nobody else in front of it. Recording reads every placed sensor at each spot, so spots for your phone count too. To record for the sensors only, pick **None, mmWave sensors only** in **Device**.
3. From 2 spots on, the tab shows how far the sensor is from its card and how far it is turned. From 3 spots that aren't in a line, it also tells whether its x axis is mirrored.

On the plan, the grey wedge is where the card places the sensor, the green one where the spots put it; for the selected spot, squares show where the sensor saw you. A sensor whose spots disagree by more than 0.5 m isn't calibrated: one spot is probably wrong, delete it. Spots recorded before the sensor was moved more than 0.75 m or turned more than 30° are left out, so after moving a sensor, place it again and record new spots.

## Heatmap

The heatmap colors the floor where people spent their time, from blue (a little) to red (most), and lists the time spent in each room. Choose today, the last 7 or the last 14 days, and everyone or one person.

![The Heatmap tab for the last 7 days: the bedroom glows where most time was spent, and the list shows the time per room](/img/ha-page-heatmap.webp)

- It needs [located phones and watches](/getting-started/locating-devices) or mmWave target tracking sensors (LD2450).
- Each person counts once at a time: devices of the same Home Assistant [person](https://www.home-assistant.io/integrations/person/) count as that person, at the device that's most certainly located. A tracked device without a person counts under its own name, people only an mmWave sensor sees as **Someone**. A phone left lying on a table counts as someone at that table.
- Devices whose position is unsure by more than 3 m don't count, they would smear the map.

The integration records it in Home Assistant, for the last 14 days only. It's stored with your Home Assistant configuration in `.storage/immersive_home.heatmap`, apart from the recorder and its history. Untick **Record** to stop recording; what was recorded stays until you click **Clear heatmap**.
