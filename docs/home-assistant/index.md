# Home Assistant

Immersive Home works with [Home Assistant](https://www.home-assistant.io/) on its own: connect the app with a URL and a token, see the [Quick Start](/#creating-a-token-to-access-home-assistant). Everything on these pages needs the **Immersive Home integration**, an optional add-on you install in Home Assistant.

![The Immersive Home integration in Home Assistant: the hub with a device for every room and zone, and a Quest 3 headset as its own entry](/img/ha-integration.webp)

## What the Integration Adds

| | |
|---|---|
| [Headset Entities](/home-assistant/headset-entities) | A **Room** sensor for every headset that shows which room you are in, a **Connected** sensor, and a notify entity to show messages in the headset. |
| [Rooms and Areas](/home-assistant/rooms-and-areas) | An **Occupancy** and a **People** sensor for every room, and rooms linked to your Home Assistant areas. |
| [Zones](/home-assistant/zones) | Areas you draw on the floor plan, like the couch or the desk, with their own sensors and events to trigger automations. |
| [Dashboard](/home-assistant/dashboard) | A dashboard in the sidebar for administrators: draw zones, edit rooms, place scanners, calibrate the tracking, see a heatmap and check the setup. |
| [Shared Home](/home-assistant/shared-home) | Your rooms, doors and placed devices are stored in Home Assistant, so every headset connected to it shows the same home. |
| [Floor Plan Cards](/home-assistant/floor-plan-cards) | Two dashboard cards that show your floor plan with the live state of your devices: a 2D floor plan and a 3D dollhouse. |
| [Locating Phones and Watches](/getting-started/locating-devices) | Where your phones, watches and Bluetooth tags are in your house, with Bermuda BLE and mmWave sensors. |

The app detects the integration automatically. Each headset is added as its own device when the app connects, and stays set up after Home Assistant restarts.

The integration needs Home Assistant 2024.7 or newer. To get started, [install it](/home-assistant/installation), or open it right away in the Marketplace of your Home Assistant (2026.11 or newer):

[![Open your Home Assistant instance and show Immersive Home in the Marketplace](https://my.home-assistant.io/badges/marketplace_repository.svg)](https://my.home-assistant.io/redirect/marketplace_repository/?owner=Nitwel&repository=Immersive-Home&category=integration)

If something doesn't work, attach the integration's [diagnostics](/home-assistant/diagnostics) when you report the problem.
