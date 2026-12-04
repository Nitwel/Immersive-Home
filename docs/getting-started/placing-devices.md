# Placing Devices

Once your [rooms are set up](/getting-started/room-setup), you can place widgets for your Home Assistant entities anywhere in them, for example a light switch next to the lamp it controls, or the weather next to your bed.

## The Widgets Panel

Open the menu. It opens on the **Widgets** panel, titled **Devices** (the second button in the side bar, below the map button).

- **Room chips** at the top are built from your Home Assistant areas, plus **All** and **No room**. The panel opens on the room you are standing in.
- The **device list** shows each device with its type, the number of entities you can place, and a live on/off dot for lights, switches and media players.
- Select a device to see its **entities** with their live state. Entities that are already in your house show a **Placed** badge. Entities the app can't show yet are greyed out.
- The **search** field finds entities across all devices, word by word. For example "bed temp" finds "Bedroom Temperature".

Devices without any entity the app can show are hidden.

![The menu in a kitchen with the Widgets panel open: the Kitchen room chip selected, the kitchen's devices on the left, and the entities of a plant sensor, all placed, on the right](/img/widgets-panel.webp)

## Placing an Entity

There are two ways to place an entity:

- Press **Place** on the entity. The widget appears next to the menu.
- **Grab** the entity row (grip button, or pinch your middle finger and thumb) to pull out a preview, move it to where you want it and let go. While you hold it, the thumbstick moves it closer or further away. The preview shows "Not in a room" while it is outside your rooms.

Entities can only be placed inside a room.

## Placing a Whole Device

Press **Place device** on a device to place it as one device card with all its entities. The card shows more when you point at it or come close:

![A smart plug's device card three ways: a glowing orb with its power from across the room, a ring with its power and energy when pointed at, and a panel with switches and readings within reach](/img/device-card-stages.webp)

- **From across the room** it is an orb with the device's icon and one value, such as the power it draws. The orb tells the state by its shape:
  - While the device is on, it glows in the device's colour, for example a light in its own colour or a heating thermostat in orange.
  - While off, it is a hollow ring; while unavailable, a dashed one.
  - When something needs attention, such as an unlocked door, a triggered alarm, a leak or a vacuum in error, it pulses red.
  - A ring fills as a track plays or runs down with a timer, which counts down under the orb. A fan's icon turns, faster at higher speeds.
  - A person is ringed green at home and blue at a named zone. A camera is a small window with its latest picture.
  - A device with an update waiting gets a small green badge. A doorbell or button sends ripples out of its orb when it fires. A calendar shows what's on now or next, a to-do list how much is left.
  - Weather shows the weather as its icon with the temperature beneath. Air quality is a leaf in the colour of its band. A door or motion sensor says what it means, like Open or Clear.

  ![Orbs of a coloured light, a switch that is off, an unavailable device, an unlocked and a locked lock, a heating thermostat, a running timer, a playing speaker, a turning fan and a vacuum in error](/img/device-card-orbs.webp)

  Press the orb to turn the device on or off. Hold it to bring the card in front of you.
- **When you point at it**, a ring of bubbles opens around the orb, one per entity. Pressing a bubble does that entity's main action: turn it on or off, play or pause, open or close. Something with a value to set is a small knob: a light's brightness, a speaker's volume, a fan's speed, a blind's position, a thermostat's target temperature or a number. Point at it, hold the trigger and roll your wrist to turn it, one click per step, like turning a knob up close. A press without turning does the main action. Locks and alarms have no shortcut, so they can't be opened by accident from across the room. A sensor shows the last three hours as a line under the ring, with how much it changed in the last hour. Weather shows today's high and low and when the rain starts. A person shows the room or zone they're in and since when. A camera's picture grows and goes live, with when motion was last seen. An update waiting shows its versions and becomes an Install bubble. A calendar shows the rest of today, a to-do list its next items.
- **Within arm's reach** it becomes a panel to touch: push buttons, sliders for brightness, position or volume, and readings as tiles. Press an entity's name to open its full widget next to the card. The device's settings and diagnostics, such as firmware or signal strength, are folded into one line at the bottom.

![A smart plug's device card next to a kitchen window, pointed at with the hand: the ring of bubbles shows its power, energy, voltage and current around the switch](/img/device-card-pointed.webp)

![A light's device card within reach, with its switch, brightness slider and diagnostics, and the light's full widget opened next to it](/img/device-card-touch.webp)

## Moving and Removing Widgets

- **Move** a widget by grabbing it. While you hold it, push the thumbstick forward or back to move it away from you or closer.
- **Resize** a widget by grabbing it with both hands or controllers and pulling them apart or pushing them together. The size shows between your hands and snaps to 100 %, 125 %, 150 % and so on. Not every widget can be resized.
- **Snap:** while you move a widget with one hand, it lines up with nearby widgets and walls. See [Snapping](/getting-started/settings#snapping).
- **Remove** a widget by grabbing it and dropping it into the trash bin that appears while you hold it.
- **Settings:** point at a widget with your left hand or controller. A settings button appears on your left hand; press it to open the widget's settings. Depending on the widget you can, for example, switch a camera between snapshots and video, change its refresh rate, or change the time range of a chart.

## Supported Entities

The app supports 42 Home Assistant domains. Widgets only show the controls a device supports, so a simple on/off light has no brightness knob.

![A plant's humidity sensor placed at the plant as a small orb, with its 7-day chart hanging next to it](/img/sensor-chart-room.webp)

Some widgets have physical controls you use like real ones. A **knob** turns three ways: pinch it with thumb and index finger and twist, run a fingertip around its rim, or, from a distance, point at it, hold the trigger and roll your wrist. It clicks at every step. A **rocker switch** switches on when you push its top half and off when you push its bottom half; from a distance, click it to toggle. A **push button** fires when you push its cap most of the way in. Blinds and curtains have a little window with a **pull bar**: slide it up or down with a finger, or point at the window, hold the trigger and move your hand. The cover moves when you let go. A **lock** has a thumb-turn like the inside of a door: turn it a quarter and let go to lock. To unlock, turn it all the way back and hold it there for a second. From a distance you can only lock it.

![Physical controls: a rocker switch, a number knob, blinds with a pull bar and a tilt knob, and a lock's thumb-turn](/img/physical-controls.webp)

![Widgets for a thermostat, blinds, a robot vacuum, a fan, a door lock and a speaker](/img/widgets.webp)

| Widget | Domains |
|---|---|
| Light: on/off, a brightness knob, color and color temperature. Touch the bulb with your finger to toggle it. | `light` |
| Switch: a rocker switch with a light that glows while it's on, its name and state below it | `switch` |
| Toggle: a slim card with a slide switch; automations also say when they last ran | `input_boolean`, `automation` |
| Button: a push button with its name or icon | `button`, `input_button` |
| Scene and script: what the scene sets, or whether the script is running, and a key to activate, run or stop it | `scene`, `script` |
| Number: a knob over its range, with the lowest and highest value on its rim | `number`, `input_number` |
| Sensor: the reading in the colour of what it measures, how it changed in the last hour, and the last 12 hours as a chart with their low and high. The chart key opens the full line chart. Text sensors show their text and since when. | `sensor` |
| Counter: the count as an odometer, with keys to count down and up | `counter` |
| Binary sensor: what it means, like Open, Motion or Wet, how long it has been so, and a 12-hour timeline of when it was open or active | `binary_sensor` |
| Media player: the cover, title and artist, how far the track has played, playback keys and a volume knob | `media_player` |
| Camera: the picture in a frame, with keys to go live (a red dot shows while it streams), save a snapshot to Home Assistant's `www/snapshots` folder and make it bigger. The settings set the live frame rate. | `camera` |
| Line chart of a sensor's history. Press the chart key on a numeric sensor widget to add one. | `sensor` |
| Timer: turn the knob to set the minutes, then press it to start. While the timer runs, the knob turns back down. Keys pause it, add a minute or cancel it. | `timer` |
| Weather: now, with how it feels, today's high and low and when rain starts; the next six hours and the next three days with their range | `weather` |
| Climate: a knob for the target temperature, the current temperature and HVAC mode | `climate` |
| Water heater: a knob for the target temperature, and the operation mode | `water_heater` |
| Humidifier: a knob for the target humidity, power and mode | `humidifier` |
| Cover: open, stop, close, a pull bar for the position, and a small knob to tilt the slats | `cover` |
| Fan: power, a speed knob, an oscillation switch, preset chips and the direction | `fan` |
| Vacuum: the robot ringed in the colour of what it's doing, its state and battery, keys to start or pause, dock, locate, stop and spot clean, and suction levels as chips | `vacuum` |
| Alarm panel: for a number code, a keypad: choose how to arm, type the code and press Enter. Without a code, a key per arm mode or a Disarm key; text codes get a text field. | `alarm_control_panel` |
| Lock: a thumb-turn with Unlock and Lock at its two ends | `lock` |
| Select: a selector knob with the options around it, or a dropdown for long lists | `select`, `input_select` |
| Text: its name and a field; touching the field opens the keyboard right below it. How many characters are used counts up under the field and turns amber near the limit. | `text`, `input_text` |
| Date and time: a drum per day, month, year, hour and minute, with the value before and after faded above and below it. Flick a drum up or down, or tap a faded value to step to it. Beneath, the weekday and how far away it is. The change is sent once the drums rest. | `date`, `time`, `datetime` |
| Update: the installed and the new version, a line of what's new and a big Install key that fills with the progress. Release notes shows the whole summary; Skip skips the version. | `update` |
| To-do list: big boxes you tick by touching them (touch a ticked one to bring it back), how many are left, and a field to add an item | `todo` |
| Calendar: an agenda of the rest of today and tomorrow, with what's on now, start times, all-day events and places | `calendar` |
| Person and device tracker: the portrait ringed in the zone's colour (green home, blue at a named zone, grey away), a 2D or 3D map, the room from a [Bermuda](https://github.com/agittins/bermuda) BLE tracker, since when they're there, and the phone's battery | `person`, `device_tracker` |
| Sun: its arc across the sky with sunrise and sunset | `sun` |
| Air quality: the air quality index, its band and where it sits on the scale, and the pollutants measured | `air_quality` |
| Event: what fired last, like a doorbell ring or a double press, how long ago, and the ones before it | `event` |
| Zone: who is there, as round badges with their initials, and the zone's radius | `zone` |
| Image: the picture in a frame and when it last changed | `image` |

### Known Limitations

- Locks that need a code can't be unlocked from the widget.
- Maps on the person and device tracker widgets need an internet connection the first time an area is shown. Map data comes from OpenFreeMap and AWS Terrain Tiles.
