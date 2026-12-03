"""Home Assistant websocket API."""

from __future__ import annotations

import math
from typing import Any

import voluptuous as vol

from homeassistant.components import websocket_api
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers import area_registry as ar
from homeassistant.helpers import device_registry as dr
from homeassistant.helpers.dispatcher import async_dispatcher_connect

from .const import (
    CONF_ASSIGN_AREAS,
    DOMAIN,
    HUB_UNIQUE_ID,
    SIGNAL_FLOOR_PLAN_UPDATED,
    SIGNAL_ROOM_PRESENCE_UPDATED,
    SIGNAL_ROOMS_UPDATED,
    SIGNAL_TRACKING_UPDATED,
    SIGNAL_ZONE_PRESENCE_UPDATED,
    SIGNAL_ZONES_UPDATED,
)
from .floor_plan import FloorPlan
from .heatmap import Heatmap
from .hub import REGISTRATION_FIELDS, Hub
from .rooms import Rooms, room_identifier
from .tracking import Tracking
from .zones import InvalidZone, Zones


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
    websocket_api.async_register_command(hass, handle_subscribe_notifications)
    websocket_api.async_register_command(hass, handle_subscribe_zones)
    websocket_api.async_register_command(hass, handle_save_zone)
    websocket_api.async_register_command(hass, handle_delete_zone)
    websocket_api.async_register_command(hass, handle_subscribe_rooms)
    websocket_api.async_register_command(hass, handle_set_room_area)
    websocket_api.async_register_command(hass, handle_set_options)
    websocket_api.async_register_command(hass, handle_get_heatmap)
    websocket_api.async_register_command(hass, handle_set_heatmap_recording)
    websocket_api.async_register_command(hass, handle_clear_heatmap)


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

    device = hub.get_or_create_device(registration)
    # The headset is connected while this connection is open.
    connection.subscriptions[msg["id"]] = device.connection_opened()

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
        vol.Required("type"): "immersive_home/zones/subscribe",
    }
)
@callback
def handle_subscribe_zones(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Send the zones and who is in them, {zones: [{id, name, polygon}], presence:
    {zone id: {people, names, occupied}}}, now and on every change. See zones.py."""

    zones: Zones = hass.data[DOMAIN]["zones"]
    tracking: Tracking = hass.data[DOMAIN]["tracking"]

    @callback
    def forward(*_args: Any) -> None:
        connection.send_message(
            websocket_api.event_message(msg["id"], {"zones": zones.zones, "presence": tracking.zone_presence})
        )

    unsubs = [
        async_dispatcher_connect(hass, SIGNAL_ZONES_UPDATED, forward),
        async_dispatcher_connect(hass, SIGNAL_ZONE_PRESENCE_UPDATED, forward),
    ]

    @callback
    def unsubscribe() -> None:
        for unsub in unsubs:
            unsub()

    connection.subscriptions[msg["id"]] = unsubscribe
    connection.send_result(msg["id"])
    forward()


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/zones/save",
        vol.Optional("zone_id"): str,
        vol.Required("name"): str,
        vol.Required("polygon"): vol.All([POINT_SCHEMA], vol.Length(min=3, max=32)),
    }
)
@websocket_api.require_admin
@callback
def handle_save_zone(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Add a zone (without zone_id) or change one. Returns {zone}."""

    zones: Zones = hass.data[DOMAIN]["zones"]
    try:
        zone = zones.async_save_zone(msg.get("zone_id"), msg["name"], msg["polygon"])
    except InvalidZone as err:
        connection.send_error(msg["id"], "invalid_zone", str(err))
        return
    connection.send_result(msg["id"], {"zone": zone})


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/zones/delete",
        vol.Required("zone_id"): str,
    }
)
@websocket_api.require_admin
@callback
def handle_delete_zone(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Delete a zone, with its device and sensors."""

    zones: Zones = hass.data[DOMAIN]["zones"]
    if not zones.async_delete_zone(msg["zone_id"]):
        connection.send_error(msg["id"], "not_found", "No such zone")
        return
    connection.send_result(msg["id"])


@callback
def _hub_entry(hass: HomeAssistant) -> ConfigEntry | None:
    return next((entry for entry in hass.config_entries.async_entries(DOMAIN) if entry.unique_id == HUB_UNIQUE_ID), None)


@callback
def _rooms_data(hass: HomeAssistant) -> dict[str, Any]:
    """{rooms: [{name, device_id, area_id, people, names, occupied}], areas:
    [{area_id, name}], assign_areas, ready}: ready is false while the integration's
    entry isn't set up."""
    rooms: Rooms | None = hass.data[DOMAIN].get("rooms")
    tracking: Tracking = hass.data[DOMAIN]["tracking"]
    device_registry = dr.async_get(hass)
    areas = sorted(
        ({"area_id": area.id, "name": area.name} for area in ar.async_get(hass).async_list_areas()),
        key=lambda area: area["name"].casefold(),
    )
    entry = _hub_entry(hass)
    listed = []
    for name in rooms.names if rooms else []:
        device = device_registry.async_get_device(identifiers={room_identifier(name)})
        presence = tracking.room_presence.get(name) or {"people": 0, "names": [], "occupied": False}
        listed.append({
            "name": name,
            "device_id": device.id if device else None,
            "area_id": device.area_id if device else None,
            **presence,
        })
    return {
        "rooms": listed,
        "areas": areas,
        "assign_areas": bool(entry and entry.options.get(CONF_ASSIGN_AREAS, False)),
        "ready": rooms is not None,
    }


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/rooms/subscribe",
    }
)
@websocket_api.require_admin
@callback
def handle_subscribe_rooms(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Send the floor plan's rooms with their areas and who is in them, the areas to
    choose from and the integration's options, now and on every change."""

    @callback
    def forward(*_args: Any) -> None:
        connection.send_message(websocket_api.event_message(msg["id"], _rooms_data(hass)))

    unsubs = [
        async_dispatcher_connect(hass, SIGNAL_ROOMS_UPDATED, forward),
        async_dispatcher_connect(hass, SIGNAL_ROOM_PRESENCE_UPDATED, forward),
        # Areas renamed, added or removed
        hass.bus.async_listen(ar.EVENT_AREA_REGISTRY_UPDATED, forward),
    ]

    @callback
    def unsubscribe() -> None:
        for unsub in unsubs:
            unsub()

    connection.subscriptions[msg["id"]] = unsubscribe
    connection.send_result(msg["id"])
    forward()


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/rooms/set_area",
        vol.Required("room"): str,
        # None takes the room out of its area
        vol.Exclusive("area_id", "area"): vol.Any(str, None),
        # The name of an area to put it in, made if there is none
        vol.Exclusive("new_area", "area"): vol.All(str, vol.Strip, vol.Length(min=1, max=100)),
    }
)
@websocket_api.require_admin
@callback
def handle_set_room_area(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Put a room in an area: the area of the room's device. Returns {area_id}."""

    device = dr.async_get(hass).async_get_device(identifiers={room_identifier(msg["room"])})
    if device is None:
        connection.send_error(msg["id"], "not_found", "No such room")
        return

    area_registry = ar.async_get(hass)
    if "new_area" in msg:
        area = area_registry.async_get_area_by_name(msg["new_area"]) or area_registry.async_create(msg["new_area"])
        area_id = area.id
    else:
        area_id = msg.get("area_id")
        if area_id is not None and area_registry.async_get_area(area_id) is None:
            connection.send_error(msg["id"], "not_found", "No such area")
            return

    dr.async_get(hass).async_update_device(device.id, area_id=area_id)
    connection.send_result(msg["id"], {"area_id": area_id})


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/options/set",
        vol.Optional(CONF_ASSIGN_AREAS): bool,
    }
)
@websocket_api.require_admin
@callback
def handle_set_options(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Change the integration's options, as in its options flow."""

    entry = _hub_entry(hass)
    if entry is None:
        connection.send_error(msg["id"], "not_found", "The integration isn't set up")
        return
    options = {**entry.options, **{key: msg[key] for key in (CONF_ASSIGN_AREAS,) if key in msg}}
    # The entry reloads, which announces the rooms again.
    hass.config_entries.async_update_entry(entry, options=options)
    connection.send_result(msg["id"])


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/heatmap/get",
        vol.Optional("days", default=7): vol.All(int, vol.Range(min=1, max=14)),
        vol.Optional("person"): str,
    }
)
@websocket_api.require_admin
@callback
def handle_get_heatmap(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Where people spent their time in the last days: {cell, cells: [[i, j, seconds]],
    people, since, recording}. See heatmap.py."""

    heatmap: Heatmap = hass.data[DOMAIN]["heatmap"]
    connection.send_result(msg["id"], heatmap.query(msg["days"], msg.get("person")))


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/heatmap/recording",
        vol.Required("recording"): bool,
    }
)
@websocket_api.require_admin
@callback
def handle_set_heatmap_recording(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Start or stop recording the heatmap."""

    heatmap: Heatmap = hass.data[DOMAIN]["heatmap"]
    heatmap.async_set_recording(msg["recording"])
    connection.send_result(msg["id"])


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/heatmap/clear",
    }
)
@websocket_api.require_admin
@callback
def handle_clear_heatmap(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Forget everything the heatmap recorded."""

    heatmap: Heatmap = hass.data[DOMAIN]["heatmap"]
    heatmap.async_clear()
    connection.send_result(msg["id"])


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/notifications/subscribe",
        vol.Required("device_id"): str,
    }
)
@callback
def handle_subscribe_notifications(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Send the notifications for a headset, {message, title}, sent with its notify
    entity (notify.py)."""

    hub: Hub = hass.data[DOMAIN]["hub"]
    device = hub.get_device(msg["device_id"])

    if device is None:
        connection.send_error(msg["id"], "device_not_found", "Device not found")
        return

    @callback
    def forward(data: dict[str, Any]) -> None:
        connection.send_message(websocket_api.event_message(msg["id"], data))

    connection.subscriptions[msg["id"]] = device.add_notifier(forward)
    connection.send_result(msg["id"])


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
