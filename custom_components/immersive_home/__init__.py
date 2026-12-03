"""The Immersive Home integration."""

from __future__ import annotations

from pathlib import Path

import voluptuous as vol

from homeassistant.components import frontend, panel_custom
from homeassistant.components.frontend import add_extra_js_url
from homeassistant.components.http import StaticPathConfig
from homeassistant.config_entries import SOURCE_IMPORT, ConfigEntry
from homeassistant.const import Platform
from homeassistant.core import HomeAssistant
from homeassistant.helpers import device_registry as dr
from homeassistant.helpers import issue_registry as ir
from homeassistant.helpers.typing import ConfigType

from . import websocket_api
from .const import (
    DOMAIN,
    FLOOR_PLAN_CARD,
    FRONTEND_URL,
    HUB_UNIQUE_ID,
    MANUFACTURER,
    PANEL_ELEMENT,
    PANEL_URL_PATH,
)
from .calibration import Calibration
from .floor_plan import FloorPlan
from .heatmap import Heatmap
from .hub import Device, Hub
from .rooms import Rooms, room_of_device
from .tracking import Tracking
from .zones import ZoneDevices, Zones

PLATFORMS: list[Platform] = [Platform.BINARY_SENSOR, Platform.NOTIFY, Platform.SENSOR]

# The integration is set up from the UI. Older versions needed an empty
# `immersive_home:` line in configuration.yaml, which is still accepted and
# imported into a config entry, so existing installs keep working.
CONFIG_SCHEMA = vol.Schema(
    {vol.Optional(DOMAIN): vol.Any(None, {})},
    extra=vol.ALLOW_EXTRA,
)

ImmersiveHomeConfigEntry = ConfigEntry[Device | None]


def is_hub_entry(entry: ConfigEntry) -> bool:
    """Whether the entry is the integration's own entry rather than a headset."""
    return entry.unique_id == HUB_UNIQUE_ID


async def async_setup(hass: HomeAssistant, config: ConfigType) -> bool:
    """Set up the Immersive Home component.

    Runs when the integration has a config entry (or the old YAML line), before
    the entries are set up. Registers the websocket commands headsets use to add
    themselves, and the floor plan cards.
    """

    floor_plan = FloorPlan(hass)
    await floor_plan.async_load()

    # Custom zones drawn on the floor plan in Home Assistant.
    zones = Zones(hass)
    await zones.async_load()

    # Where people spend their time, for the heatmap of the sidebar page.
    heatmap = Heatmap(hass)
    await heatmap.async_load()

    # Spots recorded on the sidebar page to calibrate the Bluetooth localization.
    calibration = Calibration(hass)
    await calibration.async_load()

    # Where the tracked phones and watches (Bermuda BLE) are, for headsets and cards.
    tracking = Tracking(hass, floor_plan, zones, heatmap, calibration)
    tracking.async_start()

    hass.data[DOMAIN] = {
        "hub": Hub(hass),
        "floor_plan": floor_plan,
        "zones": zones,
        "heatmap": heatmap,
        "calibration": calibration,
        "tracking": tracking,
    }

    websocket_api.async_setup_commands(hass)
    await _async_register_frontend(hass)

    if DOMAIN in config:
        hass.async_create_task(
            hass.config_entries.flow.async_init(
                DOMAIN, context={"source": SOURCE_IMPORT}, data={}
            )
        )
        ir.async_create_issue(
            hass,
            DOMAIN,
            "yaml_not_needed",
            is_fixable=False,
            severity=ir.IssueSeverity.WARNING,
            translation_key="yaml_not_needed",
        )
    else:
        ir.async_delete_issue(hass, DOMAIN, "yaml_not_needed")

    return True


async def _async_register_frontend(hass: HomeAssistant) -> None:
    """Serve the Lovelace cards and load them in the frontend, no resource needs adding."""
    frontend_dir = Path(__file__).parent / "frontend"

    await hass.http.async_register_static_paths(
        [StaticPathConfig(FRONTEND_URL, str(frontend_dir), True)]
    )

    # Browsers cache the card, the modification time makes them load a changed one.
    modified = await hass.async_add_executor_job(
        lambda: int((frontend_dir / FLOOR_PLAN_CARD).stat().st_mtime)
    )
    url = f"{FRONTEND_URL}/{FLOOR_PLAN_CARD}?v={modified}"
    add_extra_js_url(hass, url)

    # The sidebar page to draw the zones on, for admins. Defined in the same file as
    # the cards: the same URL, so the browser loads it once.
    if PANEL_URL_PATH not in hass.data.get(frontend.DATA_PANELS, {}):
        await panel_custom.async_register_panel(
            hass,
            frontend_url_path=PANEL_URL_PATH,
            webcomponent_name=PANEL_ELEMENT,
            sidebar_title="Immersive Home",
            sidebar_icon="mdi:floor-plan",
            module_url=url,
            require_admin=True,
            config={},
        )


async def async_setup_entry(hass: HomeAssistant, entry: ImmersiveHomeConfigEntry) -> bool:
    """Set up a headset from its config entry.

    The device is rebuilt from the stored registration, so it is available again
    after a restart, before the headset reconnects. The hub entry sets up the floor
    plan's rooms and the sensors about who is where, async_setup did the rest.
    """
    if is_hub_entry(entry):
        entry.runtime_data = None
        rooms = Rooms(hass, entry, hass.data[DOMAIN]["floor_plan"])
        hass.data[DOMAIN]["rooms"] = rooms
        rooms.async_start()
        zone_devices = ZoneDevices(hass, entry, hass.data[DOMAIN]["zones"], hass.data[DOMAIN]["floor_plan"], rooms.area_of)
        zone_devices.async_start()
        entry.async_on_unload(zone_devices.async_stop)
        await hass.config_entries.async_forward_entry_setups(entry, PLATFORMS)
        entry.async_on_unload(entry.add_update_listener(_async_options_updated))
        return True

    hub: Hub = hass.data[DOMAIN]["hub"]
    registration = entry.data

    device = hub.get_or_create_device(registration)
    entry.runtime_data = device

    device_registry = dr.async_get(hass)
    device_registry.async_get_or_create(
        config_entry_id=entry.entry_id,
        identifiers={(DOMAIN, device.id)},
        manufacturer=MANUFACTURER,
        model=device.platform,
        name=device.name,
        sw_version=device.version,
    )

    await hass.config_entries.async_forward_entry_setups(entry, PLATFORMS)

    return True


async def async_unload_entry(hass: HomeAssistant, entry: ImmersiveHomeConfigEntry) -> bool:
    """Unload a config entry."""
    unloaded = await hass.config_entries.async_unload_platforms(entry, PLATFORMS)
    if unloaded and is_hub_entry(entry):
        rooms: Rooms | None = hass.data[DOMAIN].pop("rooms", None)
        if rooms:
            rooms.async_stop()
    return unloaded


async def _async_options_updated(hass: HomeAssistant, entry: ImmersiveHomeConfigEntry) -> None:
    await hass.config_entries.async_reload(entry.entry_id)


async def async_remove_config_entry_device(
    hass: HomeAssistant, entry: ImmersiveHomeConfigEntry, device: dr.DeviceEntry
) -> bool:
    """Only the device of a room that is gone from the floor plan can be deleted."""
    room = room_of_device(device)
    rooms: Rooms | None = hass.data[DOMAIN].get("rooms")
    return room is not None and (rooms is None or room not in rooms.names)


async def async_remove_entry(hass: HomeAssistant, entry: ImmersiveHomeConfigEntry) -> None:
    """Forget the headset when its config entry is deleted."""
    if is_hub_entry(entry):
        return

    hub: Hub = hass.data[DOMAIN]["hub"]
    hub.remove_device(entry.data["device_id"])
