# Settings

Open the menu and press the gear button at the bottom of the side bar. The settings have three tabs: **Api**, **Features** and **Other**.

## Api

Connects the app to Home Assistant: the URL, the token, **Connect** and the connection status. See the [Quick Start](/#creating-a-token-to-access-home-assistant) for how to fill it in.

The **Demo mode** button switches to a made-up home, see [Demo Mode](/getting-started/demo-mode).

![The Api tab of the settings panel, with the URL and token fields, the search and Connect buttons and the status](/img/settings-api.webp)

## Features

![The Features tab of the settings with Voice Assistant on, the round cursor selected, Snap Entities on and Tracked Devices off](/img/settings-features.webp)

| Setting | What it does | Default |
|---|---|---|
| **Voice Assistant** | Listens for the wake word you set up in Home Assistant, and adds a microphone button to your left palm. The first time, the headset asks for permission to use the microphone. See [Voice Assistant](/getting-started/voice-assistant). | Off |
| **Snap Entities** | Lines up a widget while you move it with one hand, and shows guides for what it lined up with. See [Snapping](#snapping) below. | On |
| **Tracked Devices** | Shows phones and watches located with Bermuda BLE life size in the rooms around you. See [Locating Phones and Watches](/getting-started/locating-devices#seeing-devices-around-you). | Off |
| **Cursor Style** | The look of the dot at the end of the pointer ray: a round cursor or a retro arrow. | Round |

### Snapping

While **Snap Entities** is on, a widget you move snaps into place when it gets close, and lets go once you move it further away:

- **Upright:** a widget that is only tilted a little stands straight.
- **Facing:** a widget turned almost the same way as a nearby widget, or as a wall it is close to, faces the same way.
- **On the wall:** a widget whose back comes close to a wall sits flat on it.
- **Aligned:** a widget whose top, middle or bottom is close to that of a nearby widget moves to the same height. Side by side and facing the same way, it also lines up its left, middle or right edge with the other widget.

Turn snapping off to place widgets freely.

## Other

- **Manual Save** saves your rooms and all placed widgets right away. The app saves on its own when you change something, so you only need this if something didn't stick.
- **Clear Save** removes all your rooms and placed widgets from the headset.

::: danger
**Clear Save** can't be undone. With the [Home Assistant integration](/home-assistant/shared-home), your home is shared between headsets, so clearing it on one headset can clear it on the others too.
:::

## Version and Bug Reports

The version of the app is shown in the settings. **Report a Bug** opens the issues page on GitHub in the headset's browser. Please add the version, and for problems with the Home Assistant integration, its [diagnostics](/home-assistant/diagnostics).

The heart button shows the credits for the assets the app uses.
