"""Home Assistant websocket API."""

from __future__ import annotations

import math
from collections.abc import Callable
from typing import Any

import voluptuous as vol

from homeassistant.components import websocket_api
from homeassistant.config_entries import ConfigEntry, ConfigEntryState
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
from .calibration import Calibration, CalibrationError
from .floor_plan import FloorPlan
from .heatmap import Heatmap
from .localization.calibration import MIN_SPOTS as CALIBRATION_MIN_SPOTS
from .localization.mmwave_calibration import MIN_SPOTS as MMWAVE_MIN_SPOTS
from .hub import REGISTRATION_FIELDS, Hub
from .localization.plan_edits import (
    PlanEditError,
    delete_door,
    edit_room,
    KEEP_FACING,
    place_device,
    remove_device_card,
    save_door,
)
from .rooms import Rooms, async_migrate_room, room_identifier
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

# Who changed the floor plan, for the changes made on the page in Home Assistant.
HOME_ASSISTANT_SOURCE = "home_assistant"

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
    websocket_api.async_register_command(hass, handle_edit_room)
    websocket_api.async_register_command(hass, handle_save_door)
    websocket_api.async_register_command(hass, handle_delete_door)
    websocket_api.async_register_command(hass, handle_list_scanners)
    websocket_api.async_register_command(hass, handle_place_device)
    websocket_api.async_register_command(hass, handle_remove_device)
    websocket_api.async_register_command(hass, handle_get_calibration)
    websocket_api.async_register_command(hass, handle_record_calibration)
    websocket_api.async_register_command(hass, handle_delete_calibration_spot)
    websocket_api.async_register_command(hass, handle_clear_calibration)
    websocket_api.async_register_command(hass, handle_use_calibration)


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


async def _async_edit_floor_plan(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
    edit: Callable[[dict], tuple[dict, Any]],
    rename: tuple[str, str] | None = None,
) -> None:
    """Changes the floor plan with `edit` (the floor plan → (new floor plan, result)),
    on top of the revision the page knows (base_revision), as the headsets do: a
    floor plan changed meanwhile is refused with "conflict". Sends {revision, result}.

    For `rename` (old, new) the room's device and entities move to the new name, with
    the hub entry unloaded meanwhile so they aren't made again for it.
    """
    floor_plan: FloorPlan = hass.data[DOMAIN]["floor_plan"]
    data = floor_plan.data
    plan = data.get("floor_plan") if data else None
    if not isinstance(plan, dict):
        connection.send_error(msg["id"], "not_found", "There is no floor plan yet")
        return
    if msg["base_revision"] != floor_plan.revision:
        connection.send_error(msg["id"], "conflict", "The floor plan changed meanwhile, try again")
        return
    try:
        new_plan, result = edit(plan)
    except PlanEditError as err:
        connection.send_error(msg["id"], "invalid", str(err))
        return

    entry = _hub_entry(hass) if rename and rename[0] != rename[1] else None
    reload = entry is not None and entry.state is ConfigEntryState.LOADED
    if reload:
        await hass.config_entries.async_unload(entry.entry_id)
        # A headset may have changed it while unloading.
        if msg["base_revision"] != floor_plan.revision:
            await hass.config_entries.async_setup(entry.entry_id)
            connection.send_error(msg["id"], "conflict", "The floor plan changed meanwhile, try again")
            return
    if rename and rename[0] != rename[1]:
        async_migrate_room(hass, *rename)

    revision = floor_plan.async_set(HOME_ASSISTANT_SOURCE, new_plan)
    if reload:
        await hass.config_entries.async_setup(entry.entry_id)
    connection.send_result(msg["id"], {"revision": revision, "result": result})


ROOM_POINT_SCHEMA = vol.All([_coordinate], vol.Length(min=2, max=2))


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/floor_plan/edit_room",
        vol.Required("base_revision"): vol.All(int, vol.Range(min=0)),
        vol.Required("room"): str,
        vol.Optional("name"): str,
        vol.Optional("polygon"): vol.All([ROOM_POINT_SCHEMA], vol.Length(min=3, max=64)),
        vol.Optional("height"): vol.Coerce(float),
    }
)
@websocket_api.require_admin
@websocket_api.async_response
async def handle_edit_room(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Rename a room, reshape it or change its height. See localization/plan_edits.py."""

    def edit(plan: dict) -> tuple[dict, Any]:
        new = edit_room(plan, msg["room"], name=msg.get("name"), polygon=msg.get("polygon"), height=msg.get("height"))
        name = next((r["name"] for r, old in zip(new["rooms"], plan["rooms"]) if old.get("name") == msg["room"]), msg["room"])
        return new, {"room": name}

    rename = None
    if "name" in msg:
        rename = (msg["room"], msg["name"].strip())
    await _async_edit_floor_plan(hass, connection, msg, edit, rename)


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/floor_plan/save_door",
        vol.Required("base_revision"): vol.All(int, vol.Range(min=0)),
        vol.Optional("door_id"): int,
        vol.Required("points"): vol.All([ROOM_POINT_SCHEMA], vol.Length(min=2, max=2)),
        vol.Optional("height"): vol.Coerce(float),
    }
)
@websocket_api.require_admin
@websocket_api.async_response
async def handle_save_door(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Add a door (without door_id) or move one, between two points on the floor. Its
    rooms are the two whose walls it is on. Result: {door_id}."""

    def edit(plan: dict) -> tuple[dict, Any]:
        new, door_id = save_door(plan, msg.get("door_id"), msg["points"], msg.get("height"))
        return new, {"door_id": door_id}

    await _async_edit_floor_plan(hass, connection, msg, edit)


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/floor_plan/delete_door",
        vol.Required("base_revision"): vol.All(int, vol.Range(min=0)),
        vol.Required("door_id"): int,
    }
)
@websocket_api.require_admin
@websocket_api.async_response
async def handle_delete_door(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Delete a door."""
    await _async_edit_floor_plan(hass, connection, msg, lambda plan: (delete_door(plan, msg["door_id"]), None))


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/scanners/list",
    }
)
@websocket_api.require_admin
@callback
def handle_list_scanners(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """The Bluetooth scanners Bermuda measures distances to and the mmWave sensors, and
    where they are on the floor plan, for placing them: {scanners: [{name, device_id,
    placed, hears, mmwave: None or {kind, sees, targets, calibrated, mirrored}}]}, see
    discovery.scanner_list. hears: how many tracked devices it measures right now;
    sees: how many people the mmWave sensor sees right now (presence sensors: 1 if
    someone is there). For sensors that track people, targets: [[x entity, y entity]]
    for the page to show what they see live, calibrated: whether the tracking uses its
    calibration, mirrored: whether that found its x reversed."""

    tracking: Tracking = hass.data[DOMAIN]["tracking"]
    calibration: Calibration | None = hass.data[DOMAIN].get("calibration")
    poses = calibration.mmwave_poses(tracking.mmwave_sensors) if calibration else {}

    def number(entity_id: str) -> float | None:
        state = hass.states.get(entity_id)
        try:
            value = float(state.state) if state is not None else math.nan
        except ValueError:
            return None
        return value if math.isfinite(value) else None

    def hears(entity_ids: list[str]) -> int:
        return sum(1 for entity_id in entity_ids if number(entity_id) is not None)

    def sees(sensor: dict) -> int:
        if sensor["kind"] == "presence":
            return int(any(getattr(hass.states.get(entity_id), "state", None) == "on" for entity_id in sensor["entities"]))
        # The LD2450 reports 0, 0 for a target it doesn't track.
        count = 0
        for x_entity, y_entity in sensor["entities"].values():
            x, y = number(x_entity), number(y_entity)
            if x is not None and y is not None and (x or y):
                count += 1
        return count

    def mmwave(scanner: dict) -> dict | None:
        sensor = scanner["mmwave"]
        if not sensor:
            return None
        result = {"kind": sensor["kind"], "sees": sees(sensor)}
        if sensor["kind"] == "targets":
            pose = poses.get(scanner["device_id"])
            result["targets"] = [list(pair) for _, pair in sorted(sensor["entities"].items())]
            result["calibrated"] = pose is not None
            result["mirrored"] = bool(pose and pose.get("mirrored"))
        return result

    scanners = [
        {
            **{key: value for key, value in scanner.items() if key not in ("targets", "mmwave")},
            "hears": hears(scanner["targets"]),
            "bluetooth": bool(scanner["targets"]),
            "mmwave": mmwave(scanner),
        }
        for scanner in tracking.scanner_list()
    ]
    connection.send_result(msg["id"], {"scanners": scanners})


POSITION_SCHEMA = vol.All([_coordinate], vol.Length(min=3, max=3))


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/floor_plan/place_device",
        vol.Required("base_revision"): vol.All(int, vol.Range(min=0)),
        vol.Required("device_id"): str,
        vol.Required("position"): POSITION_SCHEMA,
        vol.Optional("facing"): vol.Any(None, _coordinate),
    }
)
@websocket_api.require_admin
@websocket_api.async_response
async def handle_place_device(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Place a device (a Bluetooth scanner or an mmWave sensor) at [x, y, z]: its
    device card's marker moves there, or it gets a card of its own. facing: the angle
    on the floor it faces in degrees, null for the way its card faces, left out to
    keep it. Result: {how: "card" | "marker"}. See plan_edits.place_device."""

    device = dr.async_get(hass).async_get(msg["device_id"])
    if device is None:
        connection.send_error(msg["id"], "not_found", "There is no such device")
        return
    title = device.name_by_user or device.name or ""

    def edit(plan: dict) -> tuple[dict, Any]:
        new, how = place_device(plan, device.id, msg["position"], title, msg.get("facing", KEEP_FACING))
        return new, {"how": how}

    await _async_edit_floor_plan(hass, connection, msg, edit)


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/floor_plan/remove_device",
        vol.Required("base_revision"): vol.All(int, vol.Range(min=0)),
        vol.Required("device_id"): str,
    }
)
@websocket_api.require_admin
@websocket_api.async_response
async def handle_remove_device(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Remove a device's card from the floor plan, in the headsets too."""
    await _async_edit_floor_plan(hass, connection, msg, lambda plan: (remove_device_card(plan, msg["device_id"]), None))


def _spot_summary(spot: dict) -> dict[str, Any]:
    readings = spot.get("readings") or {}
    mmwave = spot.get("mmwave") or {}
    return {
        "id": spot["id"],
        "device": spot.get("device"),
        "device_name": spot.get("device_name") or spot.get("device"),
        "position": spot["position"],
        "at": spot.get("at"),
        "scanners": len(readings),
        "heard": sum(1 for reading in readings.values() if reading.get("distance") is not None),
        "mmwave": len(mmwave),
        "mmwave_seen": sum(1 for reading in mmwave.values() if reading.get("point")),
        "mmwave_crowded": sum(1 for reading in mmwave.values() if not reading.get("point") and reading.get("crowded")),
    }


def _mmwave_evaluation(result: dict) -> dict[str, Any]:
    """An mmWave sensor's calibration for the page, see mmwave_calibration.evaluate_sensor."""
    fit = result["fit"]
    return {
        **{key: result[key] for key in ("id", "name", "placed", "applied", "spots", "stale", "shift", "turn",
                                        "error_before", "error_after", "left_out", "results")},
        "fit": {key: fit[key] for key in ("position", "facing", "mirrored", "rms", "mirror_known")} if fit else None,
    }


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/calibration/get",
    }
)
@websocket_api.require_admin
@websocket_api.async_response
async def handle_get_calibration(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """The calibration of the localization, for its tab of the page:
    {use, recording, min_spots, devices: [{id, name}] that can be recorded,
    scanners: [{id, name, position}] placed, mmwave_sensors: [{id, name}] placed
    that track people, min_mmwave_spots, spots: [{id, device (None: recorded for the
    mmWave sensors only), device_name, position, at, scanners, heard, mmwave,
    mmwave_seen, mmwave_crowded}], evaluation: None or {wall_loss (None without
    enough Bluetooth spots), scanner_offsets: [{id, name, offset}], device_offsets:
    [{id, name, offset}], rms_before, rms_after, error_before, error_after,
    left_out, spots: {id: {before, after, error_before, error_after}}, mmwave:
    [{id, name, placed, fit, applied, spots, stale, shift, turn, error_before,
    error_after, left_out, results: {spot id: {before, after, error_before,
    error_after}}}]}. See localization/calibration.py and mmwave_calibration.py."""

    calibration: Calibration = hass.data[DOMAIN]["calibration"]
    tracking: Tracking = hass.data[DOMAIN]["tracking"]
    floor_plan: FloorPlan = hass.data[DOMAIN]["floor_plan"]
    data = floor_plan.data
    plan = data.get("floor_plan") if data else None

    measured = {target for scanner in tracking.scanners for target in scanner["targets"]}
    names = tracking.tracked_devices
    mmwave_targets = [sensor for sensor in tracking.mmwave_sensors if sensor.get("kind") == "targets"]
    evaluation = None
    try:
        evaluated = await calibration.async_evaluate(plan, floor_plan.revision, tracking.attenuation, mmwave_targets)
    except Exception:  # noqa: BLE001 - a broken spot mustn't break the page
        evaluated = None
    if evaluated is not None:
        scanner_names = {
            scanner_id: reading.get("name") or scanner_id
            for spot in calibration.spots
            for scanner_id, reading in (spot.get("readings") or {}).items()
        }
        scanner_names.update({scanner["device_id"]: scanner.get("name") or scanner["device_id"] for scanner in tracking.scanners})
        device_names = {spot["device"]: spot.get("device_name") or spot["device"] for spot in calibration.ble_spots}
        ble = evaluated["ble"] or {"fit": None, "spots": {}, **dict.fromkeys(("rms_before", "rms_after", "error_before", "error_after", "left_out"))}
        fit = ble["fit"]
        evaluation = {
            "wall_loss": fit["wall_loss"] if fit else None,
            "scanner_offsets": [
                {"id": scanner_id, "name": scanner_names.get(scanner_id, scanner_id), "offset": offset}
                for scanner_id, offset in sorted((fit or {}).get("scanner_offsets", {}).items(), key=lambda item: scanner_names.get(item[0], item[0]).lower())
            ],
            "device_offsets": [
                {"id": device_id, "name": device_names.get(device_id, device_id), "offset": offset}
                for device_id, offset in (fit or {}).get("device_offsets", {}).items()
            ],
            **{key: ble[key] for key in ("rms_before", "rms_after", "error_before", "error_after", "left_out", "spots")},
            "mmwave": [_mmwave_evaluation(result) for result in evaluated["mmwave"]],
        }

    connection.send_result(msg["id"], {
        "use": calibration.use,
        "recording": calibration.recording,
        "min_spots": CALIBRATION_MIN_SPOTS,
        "min_mmwave_spots": MMWAVE_MIN_SPOTS,
        "mmwave_sensors": [
            {"id": sensor["device_id"], "name": sensor.get("name") or sensor["device_id"]}
            for sensor in sorted(mmwave_targets, key=lambda sensor: str(sensor.get("name") or "").lower())
        ],
        "devices": sorted(
            ({"id": device_id, "name": name} for device_id, name in names.items() if device_id in measured),
            key=lambda device: device["name"].lower(),
        ),
        "scanners": [
            {"id": scanner["device_id"], "name": scanner.get("name") or scanner["device_id"], "position": list(scanner["position"])}
            for scanner in tracking.scanners
        ],
        "spots": [_spot_summary(spot) for spot in calibration.spots],
        "evaluation": evaluation,
    })


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/calibration/record",
        # None: only the mmWave sensors are read
        vol.Optional("device_id"): vol.Any(str, None),
        vol.Required("position"): POINT_SCHEMA,
        vol.Optional("seconds", default=20): vol.All(int, vol.Range(min=3, max=120)),
    }
)
@websocket_api.require_admin
@websocket_api.async_response
async def handle_record_calibration(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Record a spot: someone stands still at `position` [x, z], with the tracked
    device if one is given; its distances and what the mmWave sensors that track
    people see are read for `seconds`. Answers once done: {spot}."""

    calibration: Calibration = hass.data[DOMAIN]["calibration"]
    tracking: Tracking = hass.data[DOMAIN]["tracking"]
    data = hass.data[DOMAIN]["floor_plan"].data
    plan = data.get("floor_plan") if data else None
    if not isinstance(plan, dict):
        connection.send_error(msg["id"], "not_found", "There is no floor plan yet")
        return
    device_id = msg.get("device_id") or None
    name = tracking.tracked_devices.get(device_id, device_id) if device_id else None
    try:
        spot = await calibration.async_record(plan, tracking.scanners, tracking.attenuation, device_id, name,
                                              msg["position"], msg["seconds"], tracking.mmwave_sensors)
    except CalibrationError as err:
        connection.send_error(msg["id"], "invalid", str(err))
        return
    connection.send_result(msg["id"], {"spot": _spot_summary(spot)})


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/calibration/delete_spot",
        vol.Required("spot_id"): str,
    }
)
@websocket_api.require_admin
@callback
def handle_delete_calibration_spot(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Forget a recorded spot."""
    calibration: Calibration = hass.data[DOMAIN]["calibration"]
    if not calibration.async_delete(msg["spot_id"]):
        connection.send_error(msg["id"], "not_found", "There is no such spot")
        return
    connection.send_result(msg["id"])


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/calibration/clear",
    }
)
@websocket_api.require_admin
@callback
def handle_clear_calibration(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Forget every recorded spot, and so the calibration."""
    hass.data[DOMAIN]["calibration"].async_clear()
    connection.send_result(msg["id"])


@websocket_api.websocket_command(
    {
        vol.Required("type"): "immersive_home/calibration/use",
        vol.Required("use"): bool,
    }
)
@websocket_api.require_admin
@callback
def handle_use_calibration(
    hass: HomeAssistant,
    connection: websocket_api.ActiveConnection,
    msg: dict[str, Any],
) -> None:
    """Turn the calibration on or off for the tracking, the spots stay."""
    hass.data[DOMAIN]["calibration"].async_set_use(msg["use"])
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
