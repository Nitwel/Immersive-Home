"""In-memory state of the connected Immersive Home headsets."""

from __future__ import annotations

from collections.abc import Callable
from typing import Any

from homeassistant.core import HomeAssistant, callback

# Fields of a registration that are stored in the config entry.
REGISTRATION_FIELDS = ("device_id", "name", "version", "platform")


class Hub:
    """Keeps track of the known devices, keyed by device id."""

    def __init__(self, hass: HomeAssistant) -> None:
        self._hass = hass
        self.devices: dict[str, Device] = {}

    def get_device(self, device_id: str) -> Device | None:
        return self.devices.get(device_id)

    def get_or_create_device(self, registration: dict[str, Any]) -> Device:
        """Return the device of a registration, creating or updating it.

        The existing Device object is kept, so entities listening to it stay attached.
        """
        device = self.devices.get(registration["device_id"])

        if device is None:
            device = Device(
                registration["device_id"],
                registration["name"],
                registration["version"],
                registration["platform"],
            )
            self.devices[device.id] = device
        else:
            device.name = registration["name"]
            device.version = registration["version"]
            device.platform = registration["platform"]

        return device

    def remove_device(self, device_id: str) -> None:
        self.devices.pop(device_id, None)


class Device:
    """A headset running Immersive Home."""

    def __init__(self, device_id: str, name: str, version: str, platform: str) -> None:
        self.id = device_id
        self.name = name
        self.version = version
        self.platform = platform
        self.room: str | None = None
        # Open websocket connections the headset registered on
        self.connections = 0

        self._callbacks: set[Callable[[], None]] = set()
        # Called with {message, title} to show a notification in the headset
        self._notifiers: list[Callable[[dict[str, Any]], None]] = []

    @property
    def connected(self) -> bool:
        return self.connections > 0

    @property
    def can_notify(self) -> bool:
        """Whether the headset listens for notifications: connected, with an app that
        shows them."""
        return bool(self._notifiers)

    @callback
    def set_room(self, room: str) -> None:
        self.room = room
        self.publish_updates()

    @callback
    def connection_opened(self) -> Callable[[], None]:
        """Counts a connection the headset registered on. Returns a function to call
        when it closes."""
        self.connections += 1
        self.publish_updates()

        @callback
        def closed() -> None:
            self.connections = max(0, self.connections - 1)
            self.publish_updates()

        return closed

    @callback
    def add_notifier(self, notifier: Callable[[dict[str, Any]], None]) -> Callable[[], None]:
        """Registers a connection that shows notifications. Returns a function that
        removes it again."""
        self._notifiers.append(notifier)
        self.publish_updates()

        @callback
        def remove() -> None:
            if notifier in self._notifiers:
                self._notifiers.remove(notifier)
                self.publish_updates()

        return remove

    @callback
    def notify(self, message: str, title: str | None = None) -> bool:
        """Shows a notification in the headset. False if it doesn't listen for any."""
        for notifier in list(self._notifiers):
            notifier({"message": message, "title": title})
        return bool(self._notifiers)

    @callback
    def add_callback(self, update_callback: Callable[[], None]) -> Callable[[], None]:
        """Register a callback that is called when the device changes.

        Returns a function that removes the callback again.
        """
        self._callbacks.add(update_callback)
        return lambda: self._callbacks.discard(update_callback)

    @callback
    def publish_updates(self) -> None:
        for update_callback in list(self._callbacks):
            update_callback()
