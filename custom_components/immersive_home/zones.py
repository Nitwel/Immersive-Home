"""Custom zones drawn on the floor plan in Home Assistant, to trigger automations
when someone is on the couch or at the desk.

Zones are stored by the integration, apart from the floor plan: the headsets own
the floor plan and replace it whenever they sync, and they don't know zones.
[{id, name, polygon: [[x, z], ...]}] in the floor plan's house frame.

Every zone is a device of the hub entry with an occupancy and a people sensor (see
binary_sensor.py, sensor.py), put in the area of the room it lies in when it's
made. Who is in a zone is worked out by the tracking (tracking.py, see
localization/zones.py), which also fires immersive_home_zone_entered and
immersive_home_zone_left for the tracked devices.
"""

from __future__ import annotations

import logging
import math
import uuid
from collections.abc import Callable
from typing import Any

from homeassistant.config_entries import ConfigEntry
from homeassistant.core import CALLBACK_TYPE, HomeAssistant, callback
from homeassistant.helpers import device_registry as dr
from homeassistant.helpers.device_registry import DeviceInfo
from homeassistant.helpers.dispatcher import async_dispatcher_connect, async_dispatcher_send
from homeassistant.helpers.entity import Entity
from homeassistant.helpers.entity_platform import AddEntitiesCallback
from homeassistant.helpers.storage import Store

from .const import DOMAIN, MANUFACTURER, SIGNAL_ZONE_PRESENCE_UPDATED, SIGNAL_ZONES_UPDATED
from .floor_plan import FloorPlan
from .localization.geometry import point_in_polygon

_LOGGER = logging.getLogger(__name__)

STORAGE_VERSION = 1
STORAGE_KEY = f"{DOMAIN}.zones"
ZONE_PREFIX = "zone:"
MAX_POINTS = 32
MAX_NAME = 64


class InvalidZone(ValueError):
    """A zone that can't be stored."""


def zone_identifier(zone_id: str) -> tuple[str, str]:
    """The device registry identifier of a zone's device."""
    return (DOMAIN, f"{ZONE_PREFIX}{zone_id}")


def zone_of_device(device: dr.DeviceEntry) -> str | None:
    """The zone a device of the integration stands for, None if it isn't a zone."""
    for domain, identifier in device.identifiers:
        if domain == DOMAIN and identifier.startswith(ZONE_PREFIX):
            return identifier[len(ZONE_PREFIX):]
    return None


def clean_zone(name: Any, polygon: Any) -> tuple[str, list[list[float]]]:
    """The zone's name and polygon checked and rounded to millimeters."""
    name = str(name or "").strip()
    if not name or len(name) > MAX_NAME:
        raise InvalidZone(f"A zone needs a name of 1 to {MAX_NAME} characters")
    if not isinstance(polygon, list) or not 3 <= len(polygon) <= MAX_POINTS:
        raise InvalidZone(f"A zone needs 3 to {MAX_POINTS} corners")
    points = []
    for point in polygon:
        if not isinstance(point, (list, tuple)) or len(point) != 2:
            raise InvalidZone("Corners are [x, z]")
        x, z = point
        if isinstance(x, bool) or isinstance(z, bool) or not all(isinstance(v, (int, float)) and math.isfinite(v) for v in (x, z)):
            raise InvalidZone("Corners are finite numbers")
        points.append([round(float(x), 3), round(float(z), 3)])
    return name, points


class Zones:
    """Loads, stores and announces the zones."""

    def __init__(self, hass: HomeAssistant) -> None:
        self._hass = hass
        self._store: Store[dict[str, Any]] = Store(hass, STORAGE_VERSION, STORAGE_KEY)
        self._zones: list[dict] = []

    async def async_load(self) -> None:
        data = await self._store.async_load() or {}
        self._zones = [zone for zone in data.get("zones") or [] if zone.get("id")]

    @property
    def zones(self) -> list[dict]:
        return self._zones

    def get(self, zone_id: str) -> dict | None:
        return next((zone for zone in self._zones if zone["id"] == zone_id), None)

    @callback
    def async_save_zone(self, zone_id: str | None, name: Any, polygon: Any) -> dict:
        """Adds a zone (no id) or changes one. Raises InvalidZone."""
        name, points = clean_zone(name, polygon)
        if zone_id is not None and self.get(zone_id) is None:
            raise InvalidZone("No such zone")

        zone = {"id": zone_id or uuid.uuid4().hex, "name": name, "polygon": points}
        if zone_id is None:
            self._zones = [*self._zones, zone]
        else:
            self._zones = [zone if z["id"] == zone_id else z for z in self._zones]
        self._changed()
        return zone

    @callback
    def async_delete_zone(self, zone_id: str) -> bool:
        if self.get(zone_id) is None:
            return False
        self._zones = [zone for zone in self._zones if zone["id"] != zone_id]
        self._changed()
        return True

    @callback
    def _changed(self) -> None:
        self._store.async_delay_save(lambda: {"zones": self._zones}, 1.0)
        async_dispatcher_send(self._hass, SIGNAL_ZONES_UPDATED)


class ZoneDevices:
    """Keeps a device for every zone: named like it, in the area of its room when it's
    made, removed with the zone."""

    def __init__(self, hass: HomeAssistant, entry: ConfigEntry, zones: Zones, floor_plan: FloorPlan, area_of_room: Callable[[str | None], str | None]) -> None:
        self._hass = hass
        self._entry = entry
        self._zones = zones
        self._floor_plan = floor_plan
        self._area_of_room = area_of_room
        self._unsub: CALLBACK_TYPE | None = None

    @callback
    def async_start(self) -> None:
        self._unsub = async_dispatcher_connect(self._hass, SIGNAL_ZONES_UPDATED, self._sync)
        self._sync()

    @callback
    def async_stop(self) -> None:
        if self._unsub:
            self._unsub()
            self._unsub = None

    @callback
    def _sync(self) -> None:
        device_registry = dr.async_get(self._hass)
        ids = set()
        for zone in self._zones.zones:
            ids.add(zone["id"])
            device = device_registry.async_get_device(identifiers={zone_identifier(zone["id"])})
            if device is None:
                device = device_registry.async_get_or_create(
                    config_entry_id=self._entry.entry_id,
                    identifiers={zone_identifier(zone["id"])},
                    name=zone["name"],
                    manufacturer=MANUFACTURER,
                    model="Zone",
                )
                area_id = self._area_of_room(self._room_of(zone))
                if area_id:
                    device_registry.async_update_device(device.id, area_id=area_id)
            elif device.name != zone["name"]:
                device_registry.async_update_device(device.id, name=zone["name"])

        for device in dr.async_entries_for_config_entry(device_registry, self._entry.entry_id):
            zone_id = zone_of_device(device)
            if zone_id is not None and zone_id not in ids:
                device_registry.async_update_device(device.id, remove_config_entry_id=self._entry.entry_id)

    def _room_of(self, zone: dict) -> str | None:
        """The room the middle of the zone is in."""
        data = self._floor_plan.data
        plan = data.get("floor_plan") if data else None
        polygon = zone["polygon"]
        middle = (sum(p[0] for p in polygon) / len(polygon), sum(p[1] for p in polygon) / len(polygon))
        for room in (plan or {}).get("rooms") or []:
            points = [tuple(p) for p in room.get("polygon") or []]
            if len(points) >= 3 and point_in_polygon(middle, points):
                return str(room.get("name") or "") or None
        return None


class ZoneEntity(Entity):
    """An entity of a zone's device, about who is in the zone."""

    _attr_has_entity_name = True
    _attr_should_poll = False

    def __init__(self, zones: Zones, tracking: Any, zone_id: str, key: str) -> None:
        self.zone_id = zone_id
        self._zones = zones
        self._tracking = tracking
        self._attr_unique_id = f"{ZONE_PREFIX}{zone_id}_{key}"
        self._attr_device_info = DeviceInfo(identifiers={zone_identifier(zone_id)})

    @property
    def available(self) -> bool:
        return self._zones.get(self.zone_id) is not None

    @property
    def presence(self) -> dict[str, Any]:
        """{people, names, occupied} of the zone."""
        return self._tracking.zone_presence.get(self.zone_id) or {"people": 0, "names": [], "occupied": False}

    async def async_added_to_hass(self) -> None:
        for signal in (SIGNAL_ZONE_PRESENCE_UPDATED, SIGNAL_ZONES_UPDATED):
            self.async_on_remove(async_dispatcher_connect(self.hass, signal, self.async_write_ha_state))


@callback
def async_setup_zone_entities(
    hass: HomeAssistant,
    entry: ConfigEntry,
    async_add_entities: AddEntitiesCallback,
    create: Callable[[Zones, Any, str], Entity],
) -> None:
    """Adds an entity made by `create` for every zone, now and whenever one is added.
    A zone's entities go with its device when it is deleted."""
    zones: Zones = hass.data[DOMAIN]["zones"]
    tracking = hass.data[DOMAIN]["tracking"]
    added: set[str] = set()

    @callback
    def add_new() -> None:
        new = [zone["id"] for zone in zones.zones if zone["id"] not in added]
        added.update(new)
        if new:
            async_add_entities([create(zones, tracking, zone_id) for zone_id in new])

    add_new()
    entry.async_on_unload(async_dispatcher_connect(hass, SIGNAL_ZONES_UPDATED, add_new))
