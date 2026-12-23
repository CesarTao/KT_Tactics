"""Generate Tomb World rule geometry and local-cache display placements from TTS."""

import argparse
from functools import lru_cache
import json
import os
from pathlib import Path
import re

import numpy as np


MAPS = Path(__file__).resolve().parents[1] / "data/maps"
PASSAGE_COUNTS = {1: (6, 3), 2: (6, 4), 3: (6, 4), 4: (6, 4), 5: (6, 4), 6: (6, 4)}
# These markers lack nicknames. Use the diagram's light, dark, orange ordering.
UNNAMED_OBJECTIVES = {
    4: ("649b68", "38375f", "17e2c3"),
    5: ("93b0bd", "cb3366", "765c05"),
    6: ("e0b1c3", "d15595", "670b9c"),
}
# Restore the closed-state coordinate on the axis of each misplaced alternate.
OPEN_STATE_ALIGNMENT = {(3, "efcd9e"): "posX", (4, "b2c3cc"): "posZ"}
BOARD = (27.68, 23.86)
DEPLOY_DEPTH = 4.30
PAD_HEIGHT = 0.34
# Layouts 01–03 use TTS -Z east and -X south. Layouts 04–06 use +X east and -Z south.
# OBJ X was exported in the opposite direction from the TTS object coordinates.
BOARD_AXES = np.array(((0, 0, -1), (0, 1, 0), (-1, 0, 0)))
NORTH_SOUTH_AXES = np.diag((1, 1, -1))
BOARD_CENTER = np.array((BOARD[0] / 2, 0, BOARD[1] / 2))


def cache_key(url):
    return re.sub(r"[^A-Za-z0-9]", "", url).lower()


@lru_cache(None)
def obj_geometry(path):
    vertices, faces = [], []
    with path.open(encoding="utf-8-sig") as stream:
        for line in stream:
            fields = line.split()
            if not fields:
                continue
            if fields[0] == "v":
                x, y, z = map(float, fields[1:4])
                vertices.append((-x, y, z))
            elif fields[0] == "f":
                values = [int(field.split("/")[0]) for field in fields[1:]]
                faces.append([index - 1 if index > 0 else len(vertices) + index for index in values])
    return np.array(vertices), faces


def pose(transform):
    ax, ay, az = np.deg2rad([transform["rot" + axis] for axis in "XYZ"])
    cx, cy, cz = np.cos((ax, ay, az))
    sx, sy, sz = np.sin((ax, ay, az))
    rx = np.array(((1, 0, 0), (0, cx, -sx), (0, sx, cx)))
    ry = np.array(((cy, 0, sy), (0, 1, 0), (-sy, 0, cy)))
    rz = np.array(((cz, -sz, 0), (sz, cz, 0), (0, 0, 1)))
    scale = np.diag([transform["scale" + axis] for axis in "XYZ"])
    return ry @ rx @ rz @ scale, np.array([transform["pos" + axis] for axis in "XYZ"])


def parts(obj, cache, parent_axes, parent_origin):
    local_axes, local_origin = pose(obj["Transform"])
    basis = parent_axes @ local_axes
    origin = parent_axes @ local_origin + parent_origin
    refs = obj["CustomMesh"]
    mesh = cache["Models"][cache_key(refs["MeshURL"])]
    image = cache["Images"][cache_key(refs["DiffuseURL"])]
    vertices, faces = obj_geometry(mesh)
    yield (mesh.name, image.name, basis, origin), vertices @ basis.T + origin, faces
    for child in obj.get("ChildObjects", []):
        # The TTS save attaches equipment tokens to a few walls. They are not wall pieces.
        if child["Name"] != "Custom_Token":
            yield from parts(child, cache, basis, origin)


def measure_opening(vertices, faces, width_axis, height=1.0):
    """Measure the free section between the two jambs at a representative height."""
    middle = (vertices[:, width_axis].min() + vertices[:, width_axis].max()) / 2
    left, right = -np.inf, np.inf
    for face in faces:
        crossings = []
        for a, b in zip(vertices[face], vertices[face[1:] + face[:1]]):
            if min(a[1], b[1]) <= height < max(a[1], b[1]):
                ratio = (height - a[1]) / (b[1] - a[1])
                crossings.append(a[width_axis] + ratio * (b[width_axis] - a[width_axis]))
        if crossings:
            lo, hi = min(crossings), max(crossings)
            if lo <= middle <= hi:
                raise ValueError("The saved open-state mesh has no free center slice")
            if hi < middle:
                left = max(left, hi)
            else:
                right = min(right, lo)
    if not np.isfinite([left, right]).all() or left >= right:
        raise ValueError("Could not measure both sides of the opening")
    return left, right


def packed_parts(assembly, stretch=(1, 1, 1), shift=(0, 0, 0)):
    shape = np.diag(stretch)
    return [
        {"mesh": mesh, "texture": image, "axes": (shape @ axes).T.round(8).tolist(),
         "origin": (shape @ origin + shift).round(7).tolist()}
        for (mesh, image, axes, origin), _, _ in assembly
    ]


def terrain(id, name, kind, lo, hi, visual):
    start = np.clip(lo[[0, 2]], (0, 0), BOARD)
    end = np.clip(hi[[0, 2]], (0, 0), BOARD)
    return {"id": id, "name": name, "kind": kind,
            "rect": np.round(np.r_[start, end - start], 5).tolist(),
            "elevation": round(float(hi[1]), 4), "tts_visual": visual}


def write_json(path, scalars, **rows):
    # Keep each placement or terrain record on its own line for diffs.
    fields = [f"  {json.dumps(key)}: {json.dumps(value, ensure_ascii=False)}"
              for key, value in scalars.items()]
    for key, items in rows.items():
        lines = ",\n".join("    " + json.dumps(item, ensure_ascii=False) for item in items)
        fields.append(f"  {json.dumps(key)}: [\n{lines}\n  ]")
    path.write_text("{\n" + ",\n".join(fields) + "\n}\n", encoding="utf-8")


def build(mods, map_number=1):
    tag = f"{map_number:02d}"
    pack = f"Tomb World {tag}"
    scene_name = f"tomb_world_{tag}_scene.json"
    map_id = f"tomb_world_{tag}_tts"
    north_south = map_number >= 4
    board_axes = NORTH_SOUTH_AXES if north_south else BOARD_AXES
    objective_numbers = {guid: number for number, guid in enumerate(UNNAMED_OBJECTIVES.get(map_number, ()), start=1)}
    scene = json.loads((mods / "Workshop/3573927734.json").read_text(encoding="utf-8-sig"))["ObjectStates"]
    for name in ("Hidden bag Close Quarters Killzones", "Killzone Tomb World", "Tomb World", pack):
        scene = next(obj["ContainedObjects"] for obj in scene
                     if obj["Name"] == "Bag" and obj.get("Nickname", "").strip() == name)
    pad_objects = [obj for obj in scene if obj.get("Nickname", "").lower() == "teleport pad"]
    if len(pad_objects) != 2:
        raise ValueError(f"Expected two teleport pads in {pack}")
    south_axis = "posZ" if north_south else "posX"
    south_pad = min(pad_objects, key=lambda obj: obj["Transform"][south_axis])
    cache = {folder: {path.stem.lower(): path for path in (mods / folder).iterdir()
                      if path.is_file() and path.stat().st_size} for folder in ("Models", "Images")}
    floor_obj = next(obj for obj in scene if obj.get("Nickname") == "matObjSurface")
    floor_raw = list(parts(floor_obj, cache, board_axes, np.zeros(3)))[0][1]
    floor_level = np.max(floor_raw[:, 1])
    origin = np.array((0.0, -floor_level, 0.0))
    floor_span = np.ptp(floor_raw, axis=0)
    visuals, terrains, pads, objectives = [], [], [], []

    for obj in scene:
        # Auxiliary ruler planes do not have a diffuse texture or terrain role.
        if not obj.get("CustomMesh", {}).get("DiffuseURL"):
            continue
        guid = obj["GUID"]
        label = obj.get("Nickname", "")
        description = obj.get("Description", "").lower()
        assembly = list(parts(obj, cache, board_axes, origin))
        primary = assembly[0][1]
        lo, hi = primary.min(axis=0), primary.max(axis=0)
        center = ((lo + hi) * 0.5 + BOARD_CENTER)[[0, 2]].round(5).tolist()
        display = {"id": guid, "guid": guid, "parts": packed_parts(assembly)}

        if obj is floor_obj:
            display["id"] = "floor"
            display["parts"] = packed_parts(assembly, (BOARD[0] / floor_span[0], 1, BOARD[1] / floor_span[2]), (0, -0.003, 0))
        elif guid in objective_numbers or label.startswith("Objective "):
            number = objective_numbers[guid] if guid in objective_numbers else int(label.split()[-1])
            display["id"] = f"obj_{number}"
            objectives.append({"id": display["id"], "name": f"{number} 号目标点", "pos": center})
        elif label.lower() == "teleport pad":
            pad_id, pair_id = ("south_pad", "north_pad") if obj is south_pad else ("north_pad", "south_pad")
            display["id"] = pad_id
            height_scale = PAD_HEIGHT / (hi[1] - lo[1])
            display["parts"] = packed_parts(assembly, (1, height_scale, 1), (0, -lo[1] * height_scale, 0))
            pads.append({"id": pad_id, "pair": pair_id,
                         "pos": center, "radius": round(float((hi[0] - lo[0]) / 2), 5)})
        elif label.startswith(("Closed Door ", "Breachable Wall ")):
            kind = "hatch" if label.startswith("Closed") else "breach"
            number = label.split()[-1]
            display["id"] = f"{kind}_{guid}"
            alternate, = obj["States"].values()
            align_axis = OPEN_STATE_ALIGNMENT.get((map_number, guid))
            if align_axis is not None:
                aligned_transform = {**alternate["Transform"], align_axis: obj["Transform"][align_axis]}
                alternate = {**alternate, "Transform": aligned_transform}
            opened = list(parts(alternate, cache, board_axes, origin))
            display["opened"] = packed_parts(opened)
            display["opened_guid"] = alternate["GUID"]
            # Keep each jamb part of the board when the removable blocker is gone.
            width_axis = 0 if hi[0] - lo[0] > hi[2] - lo[2] else 2
            _, frame, faces = opened[0]
            left, right = measure_opening(frame, faces, width_axis)
            if not lo[width_axis] < left < right < hi[width_axis]:
                raise ValueError(f"{pack}: alternate opening for {label} ({guid}) lies outside the closed frame")
            jamb_ids = [display["id"] + suffix for suffix in ("_jamb_a", "_jamb_b")]
            left_top, right_start = hi.copy(), lo.copy()
            left_top[width_axis] = left
            right_start[width_axis] = right
            for id, start, end in zip(jamb_ids, (lo, right_start), (left_top, hi)):
                terrains.append(terrain(id, "门框", "heavy_wall", start + BOARD_CENTER, end + BOARD_CENTER, display["id"]))
            blocker_min, blocker_max = lo.copy(), hi.copy()
            blocker_min[width_axis], blocker_max[width_axis] = left, right
            blocker_max[1] = max(float(vertices[:, 1].max()) for _, vertices, _ in assembly)
            name = f"舱门 {number}" if kind == "hatch" else f"破拆墙 {number}"
            blocker = terrain(display["id"], name, "heavy_wall",
                              blocker_min + BOARD_CENTER, blocker_max + BOARD_CENTER, display["id"])
            blocker["passage"] = {"kind": kind, "axis": 1 if width_axis == 0 else 0, "wall_ids": jamb_ids}
            terrains.append(blocker)
        else:
            is_light = description.startswith(("debris", "sarcophagus"))
            kind = "light" if is_light else "heavy_wall"
            name = ("棺椁" if description.startswith("sarcophagus") else "废墟") if is_light else "墙体"
            for index, (_, vertices, _) in enumerate(assembly):
                terrains.append(terrain(f"wall_{guid}_{index}", name, kind,
                                        vertices.min(0) + BOARD_CENTER, vertices.max(0) + BOARD_CENTER, guid))
        visuals.append(display)

    passage_kinds = [entry["passage"]["kind"] for entry in terrains if "passage" in entry]
    passage_counts = (passage_kinds.count("hatch"), passage_kinds.count("breach"))
    if len(pads) != 2 or len(objectives) != 3 or passage_counts != PASSAGE_COUNTS[map_number]:
        raise ValueError(f"Unexpected stateful terrain or marker count in {pack}")

    width, depth = BOARD
    if north_south:
        deploy_hint = "降落区：南／北两侧长边，纵深约 4.30″"
        zone_a, zone_b = [0.0, round(depth - DEPLOY_DEPTH, 2), width, DEPLOY_DEPTH], [0.0, 0.0, width, DEPLOY_DEPTH]
        spawn_x = (2.4, 6.98, 11.56, 16.12, 20.7, 25.28)
        spawn_a = [[x, round(depth - 2.0, 2)] for x in spawn_x]
        spawn_b = [[x, 2.0] for x in reversed(spawn_x)]
    else:
        deploy_hint = "降落区：西／东两侧短边，纵深约 4.30″"
        zone_a, zone_b = [0.0, 0.0, DEPLOY_DEPTH, depth], [round(width - DEPLOY_DEPTH, 2), 0.0, DEPLOY_DEPTH, depth]
        spawn_y = (2.4, 6.2, 10.0, 13.86, 17.66, 21.46)
        spawn_a = [[2.0, y] for y in spawn_y]
        spawn_b = [[round(width - 2.0, 2), y] for y in reversed(spawn_y)]
    write_json(MAPS / f"{map_id}.json", {
        "id": map_id, "name": f"墓穴世界 · {tag}", "short_label": f"墓穴世界 {map_number}",
        "deploy_hint": deploy_hint,
        "source": f"TTS Workshop 3573927734 / {pack}",
        "width": width, "height": depth, "graybox": True, "module_visuals": True,
        "tts_scene": f"res://data/maps/{scene_name}",
        "drop_zone_a": zone_a,
        "drop_zone_b": zone_b,
        "spawn_a": spawn_a,
        "spawn_b": spawn_b,
    }, teleport_pads=pads, objectives=sorted(objectives, key=lambda entry: entry["id"]), terrains=terrains)
    write_json(MAPS / scene_name, {"source": f"3573927734 / {pack}"}, objects=visuals)
    print(f"Map {tag}: {len(visuals)} TTS assemblies, {len(terrains)} rules rectangles")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mods", type=Path, default=Path(os.environ["USERPROFILE"]) /
                        "Documents/My Games/Tabletop Simulator/Mods")
    parser.add_argument("--map-number", type=int, choices=PASSAGE_COUNTS, default=1)
    args = parser.parse_args()
    build(args.mods, args.map_number)
