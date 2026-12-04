"""Platform for binary sensors:
- the hub entry: whether someone is in a room of the floor plan (rooms.py) or in a
  zone (zones.py)
- a headset's entry: whether the headset is connected
"""

from __future__ import annotations

from homeassistant.components.binary_sensor import BinarySensorDeviceClass, BinarySensorEntity
from homeassistant.config_entries import ConfigEntry
from homeassistant.const import EntityCategory
from homeassistant.core import HomeAssistant
from homeassistant.helpers.device_registry import DeviceInfo
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import DOMAIN, HUB_UNIQUE_ID
from .hub import Device
from .rooms import RoomEntity, Rooms, async_setup_room_entities
from .tracking import Tracking
from .zones import ZoneEntity, Zones, async_setup_zone_entities


async def async_setup_entry(
    hass: HomeAssistant,
    entry: ConfigEntry[Device | None],
    async_add_entities: AddEntitiesCallback,
) -> None:
    if entry.unique_id == HUB_UNIQUE_ID:
        async_setup_room_entities(hass, entry, async_add_entities, RoomOccupancySensor)
        async_setup_zone_entities(hass, entry, async_add_entities, ZoneOccupancySensor)
        return

    async_add_entities([HeadsetConnectedSensor(entry.runtime_data)])


class RoomOccupancySensor(RoomEntity, BinarySensorEntity):
    """On while a tracked device or a person an mmWave sensor senses is in the room."""

    _attr_device_class = BinarySensorDeviceClass.OCCUPANCY

    def __init__(self, rooms: Rooms, tracking: Tracking, room: str) -> None:
        super().__init__(rooms, tracking, room, "occupancy")

    @property
    def is_on(self) -> bool:
        return bool(self.presence["occupied"])


class ZoneOccupancySensor(ZoneEntity, BinarySensorEntity):
    """On while someone is in the zone."""

    _attr_device_class = BinarySensorDeviceClass.OCCUPANCY

    def __init__(self, zones: Zones, tracking: Tracking, zone_id: str) -> None:
        super().__init__(zones, tracking, zone_id, "occupancy")

    @property
    def is_on(self) -> bool:
        return bool(self.presence["occupied"])


class HeadsetConnectedSensor(BinarySensorEntity):
    """On while the app on the headset is connected to Home Assistant."""

    _attr_has_entity_name = True
    _attr_name = "Connected"
    _attr_device_class = BinarySensorDeviceClass.CONNECTIVITY
    _attr_entity_category = EntityCategory.DIAGNOSTIC
    _attr_should_poll = False

    def __init__(self, device: Device) -> None:
        self._device = device
        self._attr_unique_id = f"{device.id}_connected"
        self._attr_device_info = DeviceInfo(identifiers={(DOMAIN, device.id)})

    @property
    def is_on(self) -> bool:
        return self._device.connected

    async def async_added_to_hass(self) -> None:
        self.async_on_remove(self._device.add_callback(self.async_write_ha_state))
