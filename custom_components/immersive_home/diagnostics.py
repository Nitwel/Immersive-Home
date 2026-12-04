"""Diagnostics to download from the integration's page and attach to a bug report.

The hub entry: the options, the floor plan, the rooms with their areas and who is in
them, and what the tracking found and publishes. A headset: what it registered with
and whether it is connected.
"""

from __future__ import annotations

from typing import Any

from homeassistant.components.diagnostics import async_redact_data
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant

from .const import DOMAIN, HUB_UNIQUE_ID
from .floor_plan import FloorPlan
from .hub import Device
from .rooms import Rooms
from .tracking import Tracking

# The linked QR code's text, and the headsets' unique ids
TO_REDACT = {"text", "device_id"}


async def async_get_config_entry_diagnostics(hass: HomeAssistant, entry: ConfigEntry) -> dict[str, Any]:
    if entry.unique_id != HUB_UNIQUE_ID:
        device: Device = entry.runtime_data
        return {
            "name": device.name,
            "version": device.version,
            "platform": device.platform,
            "room": device.room,
            "connected": device.connected,
            "connections": device.connections,
            "shows_notifications": device.can_notify,
        }

    floor_plan: FloorPlan = hass.data[DOMAIN]["floor_plan"]
    tracking: Tracking = hass.data[DOMAIN]["tracking"]
    rooms: Rooms | None = hass.data[DOMAIN].get("rooms")

    return {
        "options": dict(entry.options),
        "floor_plan": async_redact_data(floor_plan.data or {}, TO_REDACT),
        "rooms": {room: {"area": rooms.area_of(room)} for room in rooms.names} if rooms else None,
        "room_presence": tracking.room_presence,
        "zones": hass.data[DOMAIN]["zones"].zones,
        "zone_presence": tracking.zone_presence,
        # Whether it records and how much, not where people were
        "heatmap": hass.data[DOMAIN]["heatmap"].summary(),
        "calibration": hass.data[DOMAIN]["calibration"].summary(),
        "tracking": tracking.debug_data,
    }
