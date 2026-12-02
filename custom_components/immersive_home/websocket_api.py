"""Home Assistant websocket API."""

from __future__ import annotations

import math
from typing import Any

import voluptuous as vol

from homeassistant.components import websocket_api
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.dispatcher import async_dispatcher_connect

from .const import DOMAIN, SIGNAL_FLOOR_PLAN_UPDATED, SIGNAL_TRACKING_UPDATED
from .floor_plan import FloorPlan
from .hub import REGISTRATION_FIELDS, Hub
from .tracking import Tracking


def _coordinate(value: Any) -> float:
    """A finite number, bools are not accepted even though they are ints."""
    if (
        isinstance(value, bool)
        or not isinstance(value, (int, float))
        or not math.isfinite(value)
    ):
        raise vol.Invalid("expected a finite number")
    return float(value)


# A floor point as [x, z].
POINT_SCHEMA = vol.All([_coordinate], vol.Length(min=2, max=2))

ROOM_SCHEMA = vol.Schema(
    {vol.Required("polygon"): [POINT_SCHEMA]},
    extra=vol.ALLOW_EXTRA,
)

# The outline and the room shapes are checked, the app owns the rest
# (app/lib/utils/floor_plan.gd).
FLOOR_PLAN_SCHEMA = vol.Schema(
    {
        vol.Required("version"): int,
        vol.Required("rooms"): [ROOM_SCHEMA],
        vol.Required("doors"): [dict],
        vol.Required("entities"): [dict],
    },
    extra=vol.ALLOW_EXTRA,
)

# Sent when no headset synced a floor plan yet.
NO_FLOOR_PLAN = {"floor_plan": None, "device_id": None, "updated_at": None, "revision": 0}


@callback
def async_setup_commands(hass: HomeAssistant) -> None:
    """Set up the Immersive Home websocket API."""
    websocket_api.async_register_command(hass, handle_register)
    websocket_api.async_register_command(hass, handle_update)
    websocket_api.async_register_command(hass, handle_update_floor_plan)
    websocket_api.async_register_command(hass, handle_get_floor_plan)
    websocket_api.async_register_command(hass, handle_subscribe_floor_plan)
    websocket_api.async_register_command(hass, handle_subscribe_tracking)
    websocket_api.async_register_command(hass, handle_subscribe_tracking_debug)


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/register",
        vol.Required("device_id"): str,
        vol.Required("name"): str,
        vol.Required("version"): str,
        vol.Required("platform"): str,
    }
)
@websocket_api.async_response
async def handle_register(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Register a headset, creating its config entry on the first connect."""

    hub: Hub = hass.data[DOMAIN]["hub"]
    registration = {key: msg[key] for key in REGISTRATION_FIELDS}

    hub.get_or_create_device(registration)

    await hass.config_entries.flow.async_init(
        DOMAIN, data=registration, context={"source": "registration"}
    )

    connection.send_result(msg["id"], {"result": "success"})


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/update",
        vol.Required("device_id"): str,
        vol.Optional("room"): str,
    }
)
@callback
def handle_update(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Update the data of a headset."""

    hub: Hub = hass.data[DOMAIN]["hub"]
    device = hub.get_device(msg["device_id"])

    if device is None:
        connection.send_error(msg["id"], "device_not_found", "Device not found")
        return

    if "room" in msg:
        device.set_room(msg["room"])

    connection.send_result(msg["id"], {"result": "success"})


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/floor_plan/update",
        vol.Required("device_id"): str,
        vol.Required("floor_plan"): FLOOR_PLAN_SCHEMA,
        # The revision the change is based on. Without it the floor plan is
        # replaced whatever changed meanwhile, as older app versions expect.
        vol.Optional("base_revision"): vol.All(int, vol.Range(min=0)),
    }
)
@callback
def handle_update_floor_plan(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Replace the floor plan with the one of a headset, returns {revision}.

    Fails with "conflict" if another headset changed the floor plan since
    base_revision. The headset then gets the newer floor plan through its
    subscription.
    """

    hub: Hub = hass.data[DOMAIN]["hub"]

    if hub.get_device(msg["device_id"]) is None:
        connection.send_error(msg["id"], "device_not_found", "Device not found")
        return

    floor_plan: FloorPlan = hass.data[DOMAIN]["floor_plan"]

    if "base_revision" in msg and msg["base_revision"] != floor_plan.revision:
        connection.send_error(
            msg["id"],
            "conflict",
            f"The floor plan changed meanwhile, it is at revision {floor_plan.revision}",
        )
        return

    revision = floor_plan.async_set(msg["device_id"], msg["floor_plan"])

    connection.send_result(msg["id"], {"result": "success", "revision": revision})


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/floor_plan/get",
    }
)
@callback
def handle_get_floor_plan(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Return the floor plan: {floor_plan, device_id, updated_at}."""

    floor_plan: FloorPlan = hass.data[DOMAIN]["floor_plan"]
    connection.send_result(msg["id"], floor_plan.data or NO_FLOOR_PLAN)


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/floor_plan/subscribe",
    }
)
@callback
def handle_subscribe_floor_plan(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Send the floor plan now and each time a headset changes it."""

    floor_plan: FloorPlan = hass.data[DOMAIN]["floor_plan"]

    @callback
    def forward(data: dict[str, Any]) -> None:
        connection.send_message(websocket_api.event_message(msg["id"], data))

    connection.subscriptions[msg["id"]] = async_dispatcher_connect(
        hass, SIGNAL_FLOOR_PLAN_UPDATED, forward
    )
    connection.send_result(msg["id"])
    forward(floor_plan.data or NO_FLOOR_PLAN)


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/tracking/subscribe",
    }
)
@callback
def handle_subscribe_tracking(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Send where the tracked phones and watches are now and on every change:
    {targets: {device id: {name, position: [x, z], radius, room, rooms}}, updated_at},
    positions in the floor plan's house frame. See tracking.py."""

    tracking: Tracking = hass.data[DOMAIN]["tracking"]

    @callback
    def forward(data: dict[str, Any]) -> None:
        connection.send_message(websocket_api.event_message(msg["id"], data))

    connection.subscriptions[msg["id"]] = async_dispatcher_connect(
        hass, SIGNAL_TRACKING_UPDATED, forward
    )
    connection.send_result(msg["id"])
    forward(tracking.data)


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/tracking/debug",
    }
)
@callback
def handle_subscribe_tracking_debug(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Send what the tracking works with now and after every step, for the floor plan
    card's debug view: what was found, the scanners' readings, the mmWave sensors,
    the particles. See Tracking.debug_data."""

    tracking: Tracking = hass.data[DOMAIN]["tracking"]

    @callback
    def forward(data: dict[str, Any]) -> None:
        connection.send_message(websocket_api.event_message(msg["id"], data))

    connection.subscriptions[msg["id"]] = tracking.async_listen_debug(forward)
    connection.send_result(msg["id"])
    forward(tracking.debug_data)
