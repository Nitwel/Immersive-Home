"""Finds the Bermuda BLE scanners among the devices placed in the floor plan, so
scanners need no placement of their own: an ESPHome proxy or Shelly placed as a
device card (or any one of its entities) is a scanner when Bermuda has distance
sensors for it.

Bermuda gives every tracked device one "Distance to <scanner>" sensor per scanner
(disabled by default, they have to be enabled), named after the scanner's device:
"Nils Phone Distance to Kitchen Proxy", sensor.nils_phone_distance_to_kitchen_proxy.
Scanners are matched by that name.

Where a scanner is, best first:
  a device card whose device is marked elsewhere: at the marker (device_offset)
  a device card: at the card
  one of the device's entities placed on its own: at that entity
"""

from __future__ import annotations

import math
import re
from typing import Any

NAME_MARKER = "distance to "
ID_MARKER = "_distance_to_"
CARD_PREFIX = "device_card."


def slug(text: str) -> str:
    """Lowercase, everything but a-z and 0-9 turned into single underscores, close to
    how Home Assistant builds entity ids from names. Names are compared by their slugs."""
    return re.sub(r"[^a-z0-9]+", "_", str(text).lower()).strip("_")


def scanner_name_of(entity_id: str, name: str | None = None) -> str:
    """The name of the scanner a Bermuda "Distance to <scanner>" entity measures to, as
    written, "" if it isn't one. Bermuda's unfiltered variants are skipped, the filtered
    distance is steadier. `name` is the friendly name, or the entity's own name."""
    if not entity_id.startswith("sensor."):
        return ""

    if name:
        text = " " + str(name)
        index = text.lower().rfind(" " + NAME_MARKER)
        if index != -1:
            if text[:index].lower().rstrip().endswith("unfiltered"):
                return ""
            return text[index + 1 + len(NAME_MARKER):].strip()

    object_id = entity_id[len("sensor."):]
    index = object_id.rfind(ID_MARKER)
    if index == -1 or object_id[:index].endswith("unfiltered"):
        return ""
    return object_id[index + len(ID_MARKER):]


def scanner_slug_of(entity_id: str, name: str | None = None) -> str:
    """Slug of the scanner a Bermuda "Distance to <scanner>" entity measures to, "" if
    it isn't one, see scanner_name_of."""
    return slug(scanner_name_of(entity_id, name))


def unplaced_scanners(plan: dict, devices: list[dict]) -> list[dict]:
    """The scanners Bermuda measures distances to that can't be used, to tell in the
    debug view: [{name, reason}], reason "not placed" when its device isn't placed in
    the floor plan, "no device" when no device has its name (renamed after Bermuda
    created the sensors?)."""
    measured: dict[str, str] = {}
    for device in devices:
        for entity in device.get("entities") or []:
            name = scanner_name_of(str(entity.get("id", "")), entity.get("name"))
            if name:
                measured.setdefault(slug(name), name)

    placed = placements(plan, devices)
    by_name = {slug(device.get("name") or ""): str(device["id"]) for device in devices}

    result = []
    for scanner_slug, name in sorted(measured.items()):
        device_id = by_name.get(scanner_slug)
        if device_id is None:
            result.append({"name": name, "reason": "no device"})
        elif device_id not in placed:
            result.append({"name": name, "reason": "not placed"})
    return result


PLACED_BY_RANK = {0: "entity", 1: "card", 2: "marker"}


def scanner_list(plan: dict | None, devices: list[dict]) -> list[dict]:
    """Every scanner Bermuda measures distances to and every mmWave sensor, placed or
    not, for placing them on the page in Home Assistant: [{name, device_id (None if no
    device has its name), targets: [distance sensor entity ids], mmwave: None or
    {kind, entities} (see mmwave_entities), placed: None or {position: [x, y, z],
    how: "card" | "marker" | "entity", card: [x, y, z] of its device card or None,
    facing: [x, z] or None, facing_set: whether device_facing sets it}}], sorted by
    name. "marker": at its device card's marker (device_offset), "entity": one of its
    entities is placed on its own. A device that is both is listed once."""
    targets: dict[str, list[str]] = {}
    names: dict[str, str] = {}
    for device in devices:
        for entity in device.get("entities") or []:
            name = scanner_name_of(str(entity.get("id", "")), entity.get("name"))
            if name:
                names.setdefault(slug(name), name)
                targets.setdefault(slug(name), []).append(str(entity["id"]))

    plan = plan or {}
    placed_devices = placements(plan, devices)
    cards = {
        str(entity.get("id", ""))[len(CARD_PREFIX):]: entity
        for entity in plan.get("entities") or []
        if str(entity.get("id", "")).startswith(CARD_PREFIX)
    }
    by_name = {slug(device.get("name") or ""): device for device in devices}

    def placed(device_id: str | None) -> dict | None:
        if device_id not in placed_devices:
            return None
        placement = placed_devices[device_id]
        card = cards.get(device_id)
        facing = placement["facing"]
        return {
            "position": [round(v, 3) for v in placement["position"]],
            "how": PLACED_BY_RANK[placement["rank"]],
            "card": [round(float(v), 3) for v in card["position"]] if card else None,
            "facing": [round(v, 4) for v in facing] if facing else None,
            "facing_set": placement["facing_set"],
        }

    def mmwave(device: dict | None) -> dict | None:
        found = mmwave_entities(device) if device else None
        return {"kind": found[0], "entities": found[1]} if found else None

    result = []
    listed = set()
    for scanner_slug, measured_name in names.items():
        device = by_name.get(scanner_slug)
        device_id = str(device["id"]) if device else None
        listed.add(device_id)
        result.append({
            "name": str(device.get("name") or measured_name) if device else measured_name,
            "device_id": device_id,
            "targets": sorted(targets[scanner_slug]),
            "mmwave": mmwave(device),
            "placed": placed(device_id),
        })
    for device in devices:
        device_id = str(device["id"])
        sensor = mmwave(device)
        if sensor is None or device_id in listed:
            continue
        result.append({
            "name": str(device.get("name") or device_id),
            "device_id": device_id,
            "targets": [],
            "mmwave": sensor,
            "placed": placed(device_id),
        })
    return sorted(result, key=lambda scanner: scanner["name"].lower())


def unrotate_yxz(rotation, vector) -> tuple[float, float, float]:
    """The inverse of rotate_yxz: `vector` in the frame turned by `rotation`."""
    rx, ry, rz = (float(v) for v in rotation)
    x, y, z = (float(v) for v in vector)

    # Y back, then X, then Z
    cy, sy = math.cos(-ry), math.sin(-ry)
    x, z = x * cy + z * sy, -x * sy + z * cy
    cx, sx = math.cos(-rx), math.sin(-rx)
    y, z = y * cx - z * sx, y * sx + z * cx
    cz, sz = math.cos(-rz), math.sin(-rz)
    x, y = x * cz - y * sz, x * sz + y * cz
    return (x, y, z)


def rotate_yxz(rotation, vector) -> tuple[float, float, float]:
    """`vector` turned by an Euler rotation in YXZ order (Godot's default), as placed
    entities are saved in the floor plan."""
    rx, ry, rz = (float(v) for v in rotation)
    x, y, z = (float(v) for v in vector)

    # Z, then X, then Y: Basis.from_euler(YXZ) = Ry * Rx * Rz
    cz, sz = math.cos(rz), math.sin(rz)
    x, y = x * cz - y * sz, x * sz + y * cz
    cx, sx = math.cos(rx), math.sin(rx)
    y, z = y * cx - z * sx, y * sx + z * cx
    cy, sy = math.cos(ry), math.sin(ry)
    x, z = x * cy + z * sy, -x * sy + z * cy
    return (x, y, z)


def discover(plan: dict, devices: list[dict]) -> list[dict]:
    """The scanners placed in the floor plan that Bermuda has distance sensors for.

    `devices` is [{id, name, entities: [{id, name}]}], name being the friendly name.
    Returns [{device_id, name, position: (x, y, z), targets: {tracked device id:
    entity id}, target_names: {tracked device id: name}}], in the house frame.
    """
    distance_sensors: dict[str, dict[str, str]] = {}
    device_names: dict[str, str] = {}

    for device in devices:
        device_id = str(device["id"])
        device_names[device_id] = str(device.get("name") or device_id)
        for entity in device.get("entities") or []:
            scanner = scanner_slug_of(str(entity.get("id", "")), entity.get("name"))
            if scanner:
                distance_sensors.setdefault(scanner, {})[device_id] = str(entity["id"])

    placed = placements(plan, devices)
    scanners = []
    for device in devices:
        device_id = str(device["id"])
        targets = distance_sensors.get(slug(device.get("name") or ""), {})
        if not targets or device_id not in placed:
            continue
        scanners.append({
            "device_id": device_id,
            "name": device_names[device_id],
            "position": placed[device_id]["position"],
            "targets": dict(targets),
            "target_names": {target: device_names.get(target, target) for target in targets},
        })
    return scanners


def placements(plan: dict, devices: list[dict]) -> dict[str, dict]:
    """Where each placed device is: {device id: {position, rank}}, highest rank wins."""
    entity_devices = {
        str(entity.get("id", "")): str(device["id"])
        for device in devices
        for entity in device.get("entities") or []
    }

    placements: dict[str, dict] = {}
    for entity in plan.get("entities") or []:
        position = entity.get("position")
        if not isinstance(position, list) or len(position) != 3:
            continue
        entity_id = str(entity.get("id", ""))
        point = tuple(float(v) for v in position)
        rank = 0

        if entity_id.startswith(CARD_PREFIX):
            device_id = entity_id[len(CARD_PREFIX):]
            rank = 1
            options = entity.get("options")
            offset = options.get("device_offset") if isinstance(options, dict) else None
            if isinstance(offset, list) and len(offset) == 3:
                # The offset is in the card's unscaled frame.
                turned = rotate_yxz(entity.get("rotation") or [0, 0, 0], offset)
                point = (point[0] + turned[0], point[1] + turned[1], point[2] + turned[2])
                rank = 2
        elif entity_id in entity_devices:
            device_id = entity_devices[entity_id]
        else:
            continue

        if device_id not in placements or placements[device_id]["rank"] < rank:
            rotation = entity.get("rotation") or [0, 0, 0]
            options = entity.get("options") if rank else None
            set_facing = facing_option(options)
            placements[device_id] = {
                "position": point,
                "rank": rank,
                "rotation": rotation,
                "facing": set_facing if set_facing is not None else facing_of(rotation),
                "facing_set": set_facing is not None,
            }
    return placements


def facing_option(options) -> tuple[float, float] | None:
    """The direction set for the device of a device card (device_facing: the angle on
    the floor in degrees, as Godot turns around y: 0 faces +z, 90 faces +x), None if
    none is set and the card's own rotation tells."""
    angle = options.get("device_facing") if isinstance(options, dict) else None
    if isinstance(angle, bool) or not isinstance(angle, (int, float)) or not math.isfinite(angle):
        return None
    radians = math.radians(angle)
    return (math.sin(radians), math.cos(radians))


# mmWave sensors

# Binary sensors of these device classes tell whether someone is there, even sitting
# still. "motion" (PIR) is left out: it misses people who don't move, and "nobody
# here" is what the localization relies on.
PRESENCE_CLASSES = {"presence", "occupancy"}

# The x and y of a target of a sensor that tracks people (HLK-LD2450 in ESPHome):
# sensor.<device>_target_1_x, ..._target_1_y
TARGET_COORDINATE = re.compile(r"target_?(\d+)_([xy])$")

# A sensor card turned this far from upright looks down from the ceiling.
CEILING = 0.3


def facing_of(rotation) -> tuple[float, float] | None:
    """The direction a placed card faces on the floor (its front, +Z), None if it
    looks down from the ceiling (or up)."""
    x, _, z = rotate_yxz(rotation, (0, 0, 1))
    length = math.hypot(x, z)
    if length < CEILING:
        return None
    return (x / length, z / length)


def discover_mmwave(plan: dict, devices: list[dict]) -> list[dict]:
    """The mmWave sensors placed in the floor plan.

    `devices` as for discover(), entities with their device_class. Returns
    [{kind: "presence" | "targets", device_id, name, position: (x, y, z),
      facing: (x, z) or None, entities}], in the house frame. For "presence",
    entities is [entity id]; for "targets", {target number: (x entity, y entity)}.
    A device with both counts as a target sensor.
    """
    placed = placements(plan, devices)
    sensors = []

    for device in devices:
        device_id = str(device["id"])
        placement = placed.get(device_id)
        found = mmwave_entities(device)
        if placement is None or found is None:
            continue
        kind, entities = found
        sensors.append({
            "device_id": device_id,
            "name": str(device.get("name") or device_id),
            "position": placement["position"],
            "facing": placement["facing"],
            "kind": kind,
            "entities": entities,
        })

    return sensors


def unplaced_mmwave(plan: dict, devices: list[dict]) -> list[dict]:
    """The mmWave sensors not placed in the floor plan, to tell in the debug view and
    the repairs: [{name, kind}], sorted by name."""
    placed = placements(plan, devices)
    result = []
    for device in devices:
        found = mmwave_entities(device)
        if found is not None and str(device["id"]) not in placed:
            result.append({"name": str(device.get("name") or device["id"]), "kind": found[0]})
    return sorted(result, key=lambda sensor: sensor["name"].lower())


def mmwave_entities(device: dict) -> tuple[str, Any] | None:
    """("targets", {target number: (x entity, y entity)}) or ("presence", [entity
    id]) if the device is an mmWave sensor, else None. See discover_mmwave."""
    presence = []
    coordinates: dict[int, dict[str, str]] = {}
    for entity in device.get("entities") or []:
        entity_id = str(entity.get("id", ""))
        domain, _, object_id = entity_id.partition(".")
        if domain == "binary_sensor" and entity.get("device_class") in PRESENCE_CLASSES:
            presence.append(entity_id)
        elif domain == "sensor":
            match = TARGET_COORDINATE.search(object_id)
            if match:
                coordinates.setdefault(int(match.group(1)), {})[match.group(2)] = entity_id

    targets = {n: (c["x"], c["y"]) for n, c in sorted(coordinates.items()) if "x" in c and "y" in c}
    if targets:
        return "targets", targets
    if presence:
        return "presence", presence
    return None
