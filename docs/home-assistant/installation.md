# Installation

The integration is listed in the Marketplace that is built into Home Assistant. It needs Home Assistant 2024.7 or newer, the Marketplace needs 2026.11 or newer.

## From the Marketplace

[![Open your Home Assistant instance and show Immersive Home in the Marketplace](https://my.home-assistant.io/badges/marketplace_repository.svg)](https://my.home-assistant.io/redirect/marketplace_repository/?owner=Nitwel&repository=Immersive-Home&category=integration)

The button opens Immersive Home in the Marketplace of your Home Assistant. The first time, it asks for your Home Assistant's address. Select **Install** and confirm the setup.

Or find it yourself:

1. Go to **Settings → Marketplace**.
2. The first time, read the notice and select **I understand the risks and agree**.
3. Search for **Immersive Home** and select **Install**.
4. Confirm the setup that opens.

That's all: no restart is needed. The Marketplace also tells you when a new version is out. Updates need a restart; a repair notice tells you when and can restart Home Assistant for you.

::: details Home Assistant 2026.10 or older
Older versions don't have the Marketplace. Install the integration with [HACS](https://hacs.xyz/) or [by hand](#manually) instead:

[![Open your Home Assistant instance and show Immersive Home in HACS](https://my.home-assistant.io/badges/hacs_repository.svg)](https://my.home-assistant.io/redirect/hacs_repository/?owner=Nitwel&repository=Immersive-Home&category=integration)

1. Open HACS in Home Assistant, or use the button above.
2. Search for **Immersive Home** and download it.
3. Restart Home Assistant and [add the integration](#adding-the-integration).

When you upgrade to 2026.11, HACS turns into the Marketplace and Immersive Home stays installed.
:::

## Manually

1. Download the latest release from [GitHub](https://github.com/Nitwel/Immersive-Home/releases/latest/download/Integration.zip).
2. Extract the zip file into a folder called `immersive_home` in the `custom_components` folder of your Home Assistant instance.
3. Restart Home Assistant.
4. [Add the integration](#adding-the-integration).

To update, replace the folder with the new release and restart again.

## Adding the Integration

Installed from the Marketplace, this is done for you. Otherwise:

1. Go to **Settings → Devices & services** and click **Add integration**.
2. Search for **Immersive Home** and confirm.

This only has to be done once. It makes Home Assistant load the integration, so your headsets can add themselves.

## Connecting the Headset

Start the app and [connect it to Home Assistant](/#creating-a-token-to-access-home-assistant). The headset registers itself and shows up under **Settings → Devices & services → Immersive Home** as its own device, with its [entities](/home-assistant/headset-entities). You don't need to add headsets by hand.

The first headset that connects shares its rooms, doors and placed devices with Home Assistant. See [Shared Home](/home-assistant/shared-home) for what happens with more headsets.

::: tip Upgrading from an older version
Older versions needed an `immersive_home:` line in `configuration.yaml`. It still works: the integration is set up from it automatically, and Home Assistant shows a repair notice. You can then remove the line from `configuration.yaml` and restart.

Older versions could also create a second "Immersive Home" entry for the same headset. If you see duplicate entries after upgrading, delete them and let the headset register again.
:::

## What's Next?

- Use the headset's [Room sensor](/home-assistant/headset-entities) in automations.
- Add the [floor plan cards](/home-assistant/floor-plan-cards) to a dashboard.
- Open the [Immersive Home dashboard](/home-assistant/dashboard) in the sidebar to link your rooms to areas and draw zones.
- Set up [locating phones and watches](/getting-started/locating-devices).
