"""The floor plan's rooms in Home Assistant.

Every room of the floor plan is a device of the hub entry, named like the room, with
its occupancy and people sensors (binary_sensor.py, sensor.py). The room's area is
the area of its device: a new room device gets the area named like the room (see
localization.areas.match_area), and is moved to another one like any device. The
tracked devices' and the headsets' room sensors tell the area of their room too.

Rooms are known by their name: renaming a room in the app makes a new device. The
device of a room that is gone can be deleted from its page. Renamed on the
integration's page in Home Assistant, the room keeps its device (async_migrate_room).

With the hub entry's "assign areas" option, devices placed in a room that have no
area yet get the room's area.
"""

from __future__ import annotations

import logging
from collections.abc import Callable
from typing import Any

from homeassistant.config_entries import ConfigEntry
from homeassistant.core import CALLBACK_TYPE, HomeAssistant, callback
from homeassistant.helpers import area_registry as ar
from homeassistant.helpers import device_registry as dr
from homeassistant.helpers import entity_registry as er
from homeassistant.helpers.debounce import Debouncer
from homeassistant.helpers.device_registry import DeviceInfo
from homeassistant.helpers.dispatcher import async_dispatcher_connect, async_dispatcher_send
from homeassistant.helpers.entity import Entity
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import (
    CONF_ASSIGN_AREAS,
    DOMAIN,
    MANUFACTURER,
    SIGNAL_FLOOR_PLAN_UPDATED,
    SIGNAL_ROOM_PRESENCE_UPDATED,
    SIGNAL_ROOMS_UPDATED,
)
from .floor_plan import FloorPlan
from .localization.areas import match_area, placed_rooms, room_names
from .tracking import Tracking, async_devices

_LOGGER = logging.getLogger(__name__)

ROOM_PREFIX = "room:"
# Seconds to wait after the floor plan changed before assigning areas: a device
# being carried through the hall shouldn't end up in the hall.
ASSIGN_DELAY = 10.0


def room_identifier(room: str) -> tuple[str, str]:
    """The device registry identifier of a room's device."""
    return (DOMAIN, f"{ROOM_PREFIX}{room}")


def room_of_device(device: dr.DeviceEntry) -> str | None:
    """The room a device of the integration stands for, None if it isn't a room."""
    for domain, identifier in device.identifiers:
        if domain == DOMAIN and identifier.startswith(ROOM_PREFIX):
            return identifier[len(ROOM_PREFIX):]
    return None


@callback
def async_migrate_room(hass: HomeAssistant, old: str, new: str) -> None:
    """Moves the device and entities of room `old` to `new`, for a rename made in Home
    Assistant: they keep their area, entity ids and history. Done while the hub entry
    is unloaded, its entities would otherwise be made again for the new name."""
    device_registry = dr.async_get(hass)
    device = device_registry.async_get_device(identifiers={room_identifier(old)})
    if device is None or device_registry.async_get_device(identifiers={room_identifier(new)}) is not None:
        return

    device_registry.async_update_device(device.id, new_identifiers={room_identifier(new)}, name=new)
    entity_registry = er.async_get(hass)
    prefix = f"{ROOM_PREFIX}{old}_"
    for entry in er.async_entries_for_device(entity_registry, device.id, include_disabled_entities=True):
        if entry.unique_id.startswith(prefix):
            try:
                entity_registry.async_update_entity(
                    entry.entity_id, new_unique_id=f"{ROOM_PREFIX}{new}_{entry.unique_id[len(prefix):]}"
                )
            except ValueError as err:
                _LOGGER.warning("Could not move %s to the room %s: %s", entry.entity_id, new, err)


class Rooms:
    """Keeps a device for every room of the floor plan and knows their areas."""

    def __init__(self, hass: HomeAssistant, entry: ConfigEntry, floor_plan: FloorPlan) -> None:
        self._hass = hass
        self._entry = entry
        self._floor_plan = floor_plan
        self._names: list[str] = []
        self._areas: dict[str, str | None] = {}
        self._unsubs: list[CALLBACK_TYPE] = []
        self._assign_debouncer = Debouncer(
            hass, _LOGGER, cooldown=ASSIGN_DELAY, immediate=False, function=self._async_assign_areas
        )

    @property
    def names(self) -> list[str]:
        """The rooms of the floor plan."""
        return self._names

    def area_of(self, room: str | None) -> str | None:
        """The id of the area of `room`, None if it has none or isn't a room."""
        return self._areas.get(room) if room else None

    @property
    def assign_areas(self) -> bool:
        return bool(self._entry.options.get(CONF_ASSIGN_AREAS, False))

    @callback
    def async_start(self) -> None:
        self._unsubs += [
            async_dispatcher_connect(self._hass, SIGNAL_FLOOR_PLAN_UPDATED, self._floor_plan_changed),
            self._hass.bus.async_listen(dr.EVENT_DEVICE_REGISTRY_UPDATED, self._registry_changed),
            self._hass.bus.async_listen(ar.EVENT_AREA_REGISTRY_UPDATED, self._registry_changed),
        ]
        self._floor_plan_changed()

    @callback
    def async_stop(self) -> None:
        for unsub in self._unsubs:
            unsub()
        self._unsubs = []
        self._assign_debouncer.async_cancel()

    @callback
    def _floor_plan_changed(self, *_args: Any) -> None:
        data = self._floor_plan.data
        plan = data.get("floor_plan") if data else None
        names = room_names(plan)
        for name in names:
            self._ensure_device(name)
        self._names = names
        self._update_areas(force=True)

        if self.assign_areas and plan:
            self._hass.async_create_task(self._assign_debouncer.async_call())

    @callback
    def _registry_changed(self, *_args: Any) -> None:
        self._update_areas()

    @callback
    def _ensure_device(self, room: str) -> None:
        """Creates the room's device if there is none, in the area named like it."""
        device_registry = dr.async_get(self._hass)
        if device_registry.async_get_device(identifiers={room_identifier(room)}) is not None:
            return

        areas = [
            {"id": area.id, "name": area.name, "aliases": list(area.aliases)}
            for area in ar.async_get(self._hass).async_list_areas()
        ]
        device = device_registry.async_get_or_create(
            config_entry_id=self._entry.entry_id,
            identifiers={room_identifier(room)},
            name=room,
            manufacturer=MANUFACTURER,
            model="Room",
        )
        area_id = match_area(room, areas)
        if area_id:
            device_registry.async_update_device(device.id, area_id=area_id)

    @callback
    def _update_areas(self, force: bool = False) -> None:
        device_registry = dr.async_get(self._hass)
        areas = {}
        for name in self._names:
            device = device_registry.async_get_device(identifiers={room_identifier(name)})
            areas[name] = device.area_id if device else None
        if force or areas != self._areas:
            self._areas = areas
            async_dispatcher_send(self._hass, SIGNAL_ROOMS_UPDATED)

    async def _async_assign_areas(self) -> None:
        """Gives the placed devices without an area the area of the room they are in."""
        data = self._floor_plan.data
        plan = data.get("floor_plan") if data else None
        if not plan or not self.assign_areas:
            return

        device_registry = dr.async_get(self._hass)
        assigned = 0
        for device_id, room in placed_rooms(plan, async_devices(self._hass)).items():
            area_id = self.area_of(room)
            device = device_registry.async_get(device_id)
            if area_id and device and device.area_id is None and room_of_device(device) is None:
                device_registry.async_update_device(device_id, area_id=area_id)
                assigned += 1
        if assigned:
            _LOGGER.info("Gave %d placed devices the area of their room", assigned)


class RoomEntity(Entity):
    """An entity of a room's device, about who is in the room."""

    _attr_has_entity_name = True
    _attr_should_poll = False

    def __init__(self, rooms: Rooms, tracking: Tracking, room: str, key: str) -> None:
        self.room = room
        self._rooms = rooms
        self._tracking = tracking
        self._attr_unique_id = f"{ROOM_PREFIX}{room}_{key}"
        self._attr_device_info = DeviceInfo(identifiers={room_identifier(room)})

    @property
    def available(self) -> bool:
        return self.room in self._rooms.names

    @property
    def presence(self) -> dict[str, Any]:
        """{people, names, occupied} of the room."""
        return self._tracking.room_presence.get(self.room) or {"people": 0, "names": [], "occupied": False}

    async def async_added_to_hass(self) -> None:
        for signal in (SIGNAL_ROOM_PRESENCE_UPDATED, SIGNAL_ROOMS_UPDATED):
            self.async_on_remove(async_dispatcher_connect(self.hass, signal, self.async_write_ha_state))


@callback
def async_setup_room_entities(
    hass: HomeAssistant,
    entry: ConfigEntry,
    async_add_entities: AddEntitiesCallback,
    create: Callable[[Rooms, Tracking, str], Entity],
) -> None:
    """Adds an entity made by `create` for every room, now and whenever a room is added."""
    rooms: Rooms = hass.data[DOMAIN]["rooms"]
    tracking: Tracking = hass.data[DOMAIN]["tracking"]
    added: set[str] = set()

    @callback
    def add_new() -> None:
        new = [room for room in rooms.names if room not in added]
        added.update(new)
        if new:
            async_add_entities([create(rooms, tracking, room) for room in new])

    add_new()
    entry.async_on_unload(async_dispatcher_connect(hass, SIGNAL_ROOMS_UPDATED, add_new))
