# Troubleshooting

If your problem isn't listed here, ask on [Discord](https://discord.gg/QgUnAzNVTx) or [report a bug](https://github.com/Nitwel/Immersive-Home/issues). The **Report a Bug** button in the [settings](/getting-started/settings) opens the issues page.

## Connecting to Home Assistant

**The status stays "Disconnected".**

- The URL has to start with `ws://` (or `wss://` for `https`), not `http://`. For example `ws://homeassistant.local:8123` or `wss://my-home.example.com`.
- Leave out `/api/websocket` and any path after the port. The app adds it.
- The headset has to reach Home Assistant. Open the URL with `http://` in the headset's browser to check. If `homeassistant.local` doesn't work, try the IP address, e.g. `ws://192.168.0.10:8123`.
- Self-signed certificates are accepted for `wss://`.

**"Failed to authenticate with Home Assistant."** The token is wrong or was deleted. Create a new [Long-Lived Access Token](/#creating-a-token-to-access-home-assistant). Typing a token by hand is error prone: scan it as a QR code or copy it from a pastebin.

**"No Home Assistant found on your network."** The search uses mDNS (zeroconf), which some routers and mesh networks block, as do VLANs and guest networks. Enter the URL by hand.

## Rooms and Widgets

**"Entities can only be placed inside a room."** Set up your [rooms](/getting-started/room-setup) first, and drop the widget inside one.

**Rooms and widgets are in the wrong place after a restart.** The headset moved its tracking space, for example after you redid the boundary. See [Reference Point](/getting-started/room-setup#reference-point) for how to fix the alignment, or line it up with a [QR code](/getting-started/room-setup#aligning-with-a-qr-code).

**An entity is greyed out in the Widgets panel.** The app has no widget for that kind of entity yet. See [Supported Entities](/getting-started/placing-devices#supported-entities).

**A widget won't sit where I want it.** It snaps to nearby widgets and walls. Move it further away, or turn off **Snap Entities** in the [settings](/getting-started/settings#snapping).

**My widgets are gone on my second headset.** With the [Home Assistant integration](/home-assistant/shared-home) every headset loads the same home. Without it, each headset keeps its own.

## Voice Assistant

**It doesn't react to the wake word.** Check that the voice assistant is on in **Settings → Features** and that the app was allowed to use the microphone. If it still doesn't hear you, restart the app, see [Voice Assistant](/getting-started/voice-assistant). To check whether the wake word is the problem, press the microphone button on your left palm and say a command without it.

## QR Codes

**Scanning doesn't start.** QR code scanning needs Meta Quest with Horizon OS v83 or newer, and the spatial data permission. If you denied it, allow it again in the headset's settings under the app's permissions.

## Locating Phones and Watches

See [Troubleshooting](/getting-started/locating-devices#troubleshooting) on the Locating Phones and Watches page.
