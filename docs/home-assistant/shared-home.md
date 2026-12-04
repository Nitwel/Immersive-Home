# Shared Home

With the integration, Home Assistant stores your home: the rooms, doors, placed devices with their settings, the reference and the linked QR code. It is the source of truth, so you can use several headsets with the same Home Assistant and they all show the same home.

Without the integration, each headset keeps its own home.

## How It Works

- **First headset:** when it connects, it shares the home you set up on it.
- **Other headsets:** when they connect, they load the shared home. A new headset doesn't know where your real home is yet, so line it up once: press **Scan** in the Room Setup and look at the [linked QR code](/getting-started/room-setup#aligning-with-a-qr-code), or use [Fix](/getting-started/room-setup#fixing-the-alignment-by-hand). From then on the headset keeps it lined up by itself.
- **Changes:** when you change something on a headset, it is sent to Home Assistant a few seconds later and shows up on the other headsets right away. Changes from another headset wait until you finish editing a room, a door or the reference.
- **Offline:** each headset keeps a copy of the home, so it also works while Home Assistant can't be reached. Changes made meanwhile are sent when it connects again.

Rooms and doors can also be changed in Home Assistant, on the **Rooms** tab of the [Immersive Home dashboard](/home-assistant/dashboard#editing-rooms). Those changes reach the headsets right away too.

## Conflicts

If two headsets change the home at the same time, the change that reaches Home Assistant first wins. The other headset gets the newer home, and its own changes are kept in a backup file in the app's `house_backups` folder.

::: warning
**Clear Save** in the app's [settings](/getting-started/settings#other) clears the shared home too, once the headset saves. It can't be undone.
:::

## Upgrading from an Older Version

Older versions only sent a copy of the home to Home Assistant and kept the real one on the headset. After updating both the app and the integration, the first headset that connects shares its home. If another headset had a different home, it loads the shared one and keeps its own in a backup.
