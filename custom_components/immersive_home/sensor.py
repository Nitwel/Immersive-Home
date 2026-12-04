"""Platform for sensor integration.

- A headset's entry: the room the headset is in.
- The hub entry: the room of every tracked phone and watch (Bermuda BLE), see
  tracking.py, attached to the tracked device; and how many people are in each room
  of the floor plan, see rooms.py.

Room sensors tell the area of their room in their "area" attribute.
"""

from __future__ import annotations

from typing import Any

from homeassistant.components.sensor import RestoreSensor, SensorEntity, SensorStateClass
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.device import async_device_info_to_link_from_device_id
from homeassistant.helpers.device_registry import DeviceInfo
from homeassistant.helpers.dispatcher import async_dispatcher_connect
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import (
    DOMAIN,
    HUB_UNIQUE_ID,
    SIGNAL_ROOMS_UPDATED,
    SIGNAL_TRACKED_DEVICES_UPDATED,
    SIGNAL_TRACKING_UPDATED,
    SIGNAL_ZONE_PRESENCE_UPDATED,
)
from .hub import Device
from .localization.room_sensor import room_sensor_values
from .rooms import RoomEntity, Rooms, async_setup_room_entities
from .tracking import Tracking
from .zones import ZoneEntity, Zones, async_setup_zone_entities


async def async_setup_entry(
    hass: HomeAssistant,
    entry: ConfigEntry[Device | None],
    async_add_entities: AddEntitiesCallback,
) -> None:
    """Set up the room sensor of the entry's headset, or the tracked devices' room
    sensors and the rooms' people sensors for the hub entry."""
    if entry.unique_id == HUB_UNIQUE_ID:
        _setup_tracked_rooms(hass, entry, async_add_entities)
        async_setup_room_entities(hass, entry, async_add_entities, RoomPeopleSensor)
        async_setup_zone_entities(hass, entry, async_add_entities, ZonePeopleSensor)
        return

    async_add_entities([RoomSensor(entry.runtime_data)])


def _area_of(hass: HomeAssistant, room: str | None) -> str | None:
    """The id of the area of a room of the floor plan."""
    rooms: Rooms | None = hass.data.get(DOMAIN, {}).get("rooms")
    return rooms.area_of(room) if rooms else None


@callback
def _setup_tracked_rooms(hass: HomeAssistant, entry: ConfigEntry, async_add_entities: AddEntitiesCallback) -> None:
    """Adds a room sensor for every device tracked, now and whenever more are tracked.
    A device that isn't tracked anymore keeps its sensor, unavailable."""
    tracking: Tracking = hass.data[DOMAIN]["tracking"]
    added: set[str] = set()

    @callback
    def add_new() -> None:
        new = [
            TrackedRoomSensor(hass, tracking, device_id, name)
            for device_id, name in tracking.tracked_devices.items()
            if device_id not in added
        ]
        added.update(sensor.tracked_device_id for sensor in new)
        if new:
            async_add_entities(new)

    add_new()
    entry.async_on_unload(async_dispatcher_connect(hass, SIGNAL_TRACKED_DEVICES_UPDATED, add_new))


class RoomSensor(RestoreSensor):
    """The room the headset is currently in."""

    _attr_has_entity_name = True
    _attr_name = "Room"
    _attr_icon = "mdi:floor-plan"
    _attr_should_poll = False

    def __init__(self, device: Device) -> None:
        """Initialize the sensor."""
        self._device = device
        self._attr_unique_id = f"{device.id}_room"
        self._attr_device_info = DeviceInfo(identifiers={(DOMAIN, device.id)})

    @property
    def native_value(self) -> str | None:
        return self._device.room

    @property
    def extra_state_attributes(self) -> dict[str, Any]:
        return {"area": _area_of(self.hass, self._device.room)}

    async def async_added_to_hass(self) -> None:
        """Restore the last room and listen for updates of the device and the areas."""
        await super().async_added_to_hass()

        if self._device.room is None:
            last_data = await self.async_get_last_sensor_data()
            if last_data is not None and last_data.native_value is not None:
                self._device.room = str(last_data.native_value)

        self.async_on_remove(self._device.add_callback(self.async_write_ha_state))
        self.async_on_remove(async_dispatcher_connect(self.hass, SIGNAL_ROOMS_UPDATED, self.async_write_ha_state))


class TrackedRoomSensor(SensorEntity):
    """The most likely room of a tracked phone or watch, unknown while no scanner hears
    it. Attributes in room_sensor_values, and its room's area."""

    _attr_has_entity_name = True
    _attr_icon = "mdi:home-map-marker"
    _attr_should_poll = False
    # They change with every move, the room and zones are what's worth a history.
    _unrecorded_attributes = frozenset({"rooms", "x", "z", "radius"})

    def __init__(self, hass: HomeAssistant, tracking: Tracking, device_id: str, name: str) -> None:
        self.tracked_device_id = device_id
        self._tracking = tracking
        self._attr_unique_id = f"{device_id}_tracked_room"
        # Shown with the device's own entities, Bermuda's among them.
        self._attr_device_info = async_device_info_to_link_from_device_id(hass, device_id)
        self._attr_name = "Room" if self._attr_device_info else f"{name} Room"

    @property
    def available(self) -> bool:
        return self.tracked_device_id in self._tracking.tracked_devices

    async def async_added_to_hass(self) -> None:
        self._update_values()
        for signal in (
            SIGNAL_TRACKING_UPDATED,
            SIGNAL_TRACKED_DEVICES_UPDATED,
            SIGNAL_ROOMS_UPDATED,
            SIGNAL_ZONE_PRESENCE_UPDATED,
        ):
            self.async_on_remove(async_dispatcher_connect(self.hass, signal, self._updated))

    @callback
    def _updated(self, *_args: Any) -> None:
        self._update_values()
        self.async_write_ha_state()

    @callback
    def _update_values(self) -> None:
        estimate = self._tracking.data["targets"].get(self.tracked_device_id)
        state, attributes = room_sensor_values(estimate)
        self._attr_native_value = state
        self._attr_extra_state_attributes = {
            **attributes,
            "area": _area_of(self.hass, state),
            "zones": self._tracking.zones_of(self.tracked_device_id),
        }


class RoomPeopleSensor(RoomEntity, SensorEntity):
    """How many people are in a room: tracked devices (a person's devices once) and
    people mmWave sensors see without one. Their names in the "people" attribute."""

    _attr_name = "People"
    _attr_icon = "mdi:account-group"
    _attr_state_class = SensorStateClass.MEASUREMENT

    def __init__(self, rooms: Rooms, tracking: Tracking, room: str) -> None:
        super().__init__(rooms, tracking, room, "people")

    @property
    def native_value(self) -> int:
        return int(self.presence["people"])

    @property
    def extra_state_attributes(self) -> dict[str, Any]:
        return {"people": list(self.presence["names"]), "area": self._rooms.area_of(self.room)}


class ZonePeopleSensor(ZoneEntity, SensorEntity):
    """How many people are in a zone, their names in the "people" attribute."""

    _attr_name = "People"
    _attr_icon = "mdi:account-group"
    _attr_state_class = SensorStateClass.MEASUREMENT

    def __init__(self, zones: Zones, tracking: Tracking, zone_id: str) -> None:
        super().__init__(zones, tracking, zone_id, "people")

    @property
    def native_value(self) -> int:
        return int(self.presence["people"])

    @property
    def extra_state_attributes(self) -> dict[str, Any]:
        return {"people": list(self.presence["names"])}
