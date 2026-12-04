"""Platform for notify entities: shows a message in a headset, as the app's own
notifications. Only headsets have one; it is available while the headset is
connected with an app version that shows them."""

from __future__ import annotations

from homeassistant.components.notify import NotifyEntity
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers.device_registry import DeviceInfo
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import DOMAIN, HUB_UNIQUE_ID
from .hub import Device


async def async_setup_entry(
    hass: HomeAssistant,
    entry: ConfigEntry[Device | None],
    async_add_entities: AddEntitiesCallback,
) -> None:
    if entry.unique_id != HUB_UNIQUE_ID:
        async_add_entities([HeadsetNotify(entry.runtime_data)])


class HeadsetNotify(NotifyEntity):
    """Sends a notification to the headset."""

    _attr_has_entity_name = True
    _attr_name = None
    _attr_should_poll = False

    def __init__(self, device: Device) -> None:
        self._device = device
        self._attr_unique_id = f"{device.id}_notify"
        self._attr_device_info = DeviceInfo(identifiers={(DOMAIN, device.id)})

    @property
    def available(self) -> bool:
        return self._device.can_notify

    async def async_send_message(self, message: str, title: str | None = None) -> None:
        if not self._device.notify(message, title):
            raise HomeAssistantError(f"{self._device.name} isn't connected")

    async def async_added_to_hass(self) -> None:
        self.async_on_remove(self._device.add_callback(self.async_write_ha_state))
