#!/usr/bin/env python3
"""Build Driftline station and ship interiors as Quake III BSP brush maps.

Room shells, corridors, ramps, doorways and trim are convex brushes compiled
with tools/bsp/compile_q3_world.py, following the Signal Breach depot bake.
Consoles, crates, helms and other fittings are separate OBJ props.

Gameplay JSON uses SceneKit metres (+Y up). Brush sources use the compiler's
+Z-up map metres.

  python3 games/driftline/art/build_interiors.py [--q3map2 PATH]
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
GAME = ROOT.parent
REPO = GAME.parents[1]
MAPS = GAME / "maps"
PROPS = GAME / "models" / "props"
TEXTURES = GAME / "textures"
sys.path.insert(0, str(REPO / "tools" / "bsp"))
from compile_q3_world import compile_world  # noqa: E402

UNITS_PER_METER = 32
TILE = 4.0  # 256 px at 64 texels/m


def scene_to_map(p):
    x, y, z = p
    return (x, -z, y)


def map_box(smin, smax):
    a = scene_to_map(smin)
    b = scene_to_map(smax)
    lo = [min(a[i], b[i]) for i in range(3)]
    hi = [max(a[i], b[i]) for i in range(3)]
    return lo, hi


def face_uv(point, normal_axis):
    x, y, z = point
    if normal_axis == 2:
        return (x / TILE, y / TILE)
    if normal_axis == 0:
        return (y / TILE, z / TILE)
    return (x / TILE, z / TILE)


def box_quads(lo, hi):
    # box_faces stores one plane triangle; verification needs the full quad.
    for axis in range(3):
        for upper in (False, True):
            a = [lo[i] for i in range(3)]
            a[axis] = hi[axis] if upper else lo[axis]
            j, k = (axis + 1) % 3, (axis + 2) % 3
            b, c, d = a.copy(), a.copy(), a.copy()
            b[j] = hi[j]
            c[k] = hi[k]
            d[j], d[k] = hi[j], hi[k]
            yield (a, c, d, b) if upper else (a, b, d, c)


def solid_from_map_box(material, lo, hi, detail=True):
    faces = []
    for raw in box_quads(lo, hi):
        axis = next(i for i in range(3) if abs(raw[0][i] - raw[1][i]) < 1e-6 and abs(raw[0][i] - raw[2][i]) < 1e-6)
        face = []
        for p in raw:
            u, v = face_uv(p, axis)
            face.append([p[0], p[1], p[2], u, v])
        faces.append(face)
    return {"material": material, "faces": faces, "detail": detail}


def solid_box(material, smin, smax, detail=True):
    lo, hi = map_box(smin, smax)
    if any(hi[i] - lo[i] < 0.04 for i in range(3)):
        raise ValueError(f"thin brush {smin} {smax}")
    return solid_from_map_box(material, lo, hi, detail)


class World:
    def __init__(self, name, start):
        self.name = name
        self.solids = []
        self.clips = []
        self.lights = []
        self.start = scene_to_map(start)
        self.props = []
        self.patrols = []
        self.terminals = []
        self.zones = []
        self.spawns = {}

    def box(self, material, smin, smax, detail=True):
        self.solids.append(solid_box(material, smin, smax, detail))

    def ramp(self, material, smin, smax, axis="z", low=0.0, high=1.2, steps=6):
        x0, _, z0 = smin
        x1, _, z1 = smax
        for i in range(steps):
            t0, t1 = i / steps, (i + 1) / steps
            y = low + (high - low) * t1
            if axis == "z":
                za, zb = z0 + (z1 - z0) * t0, z0 + (z1 - z0) * t1
                self.box(material, (x0, min(low, 0.0) - 0.2, za), (x1, y, zb))
            else:
                xa, xb = x0 + (x1 - x0) * t0, x0 + (x1 - x0) * t1
                self.box(material, (xa, min(low, 0.0) - 0.2, z0), (xb, y, z1))

    def clip(self, smin, smax, kind="playerclip"):
        lo, hi = map_box(smin, smax)
        self.clips.append({"min": lo, "max": hi, "kind": kind})

    def light(self, pos, radius=18, color=(1.0, 0.92, 0.78)):
        m = scene_to_map(pos)
        self.lights.append([m[0], m[1], m[2], radius, color[0], color[1], color[2]])

    def lamp(self, smin, smax, material="lights/strip-cyan"):
        self.box(material, smin, smax)
        cx = (smin[0] + smax[0]) / 2
        cy = (smin[1] + smax[1]) / 2
        cz = (smin[2] + smax[2]) / 2
        self.light((cx, cy - 0.3, cz), 14, (0.78, 0.9, 1.0) if "cyan" in material else (1.0, 0.82, 0.45))

    def wall_x(self, x, z0, z1, y0, y1, material, doors=()):
        t = 0.2
        cuts = sorted(doors, key=lambda d: d[0])
        cursor = z0
        for zc, width, height in cuts:
            a, b = zc - width / 2, zc + width / 2
            if a > cursor:
                self.box(material, (x - t, y0, cursor), (x + t, y1, a))
            if y0 + height < y1:
                self.box(material, (x - t, y0 + height, a), (x + t, y1, b))
            cursor = b
        if cursor < z1:
            self.box(material, (x - t, y0, cursor), (x + t, y1, z1))

    def wall_z(self, z, x0, x1, y0, y1, material, doors=()):
        t = 0.2
        cuts = sorted(doors, key=lambda d: d[0])
        cursor = x0
        for xc, width, height in cuts:
            a, b = xc - width / 2, xc + width / 2
            if a > cursor:
                self.box(material, (cursor, y0, z - t), (a, y1, z + t))
            if y0 + height < y1:
                self.box(material, (a, y0 + height, z - t), (b, y1, z + t))
            cursor = b
        if cursor < x1:
            self.box(material, (cursor, y0, z - t), (x1, y1, z + t))

    def room(self, smin, smax, floor, wall, ceiling=None, doors=None):
        doors = doors or {}
        x0, y0, z0 = smin
        x1, y1, z1 = smax
        self.box(floor, (x0, y0 - 0.4, z0), (x1, y0, z1), detail=False)
        if ceiling:
            self.box(ceiling, (x0, y1, z0), (x1, y1 + 0.4, z1))
        self.wall_x(x0, z0, z1, y0, y1, wall, doors.get("west", ()))
        self.wall_x(x1, z0, z1, y0, y1, wall, doors.get("east", ()))
        self.wall_z(z0, x0, x1, y0, y1, wall, doors.get("south", ()))
        self.wall_z(z1, x0, x1, y0, y1, wall, doors.get("north", ()))
        self.light(((x0 + x1) / 2, y1 - 0.4, (z0 + z1) / 2), radius=max(12, (x1 - x0 + z1 - z0) * 0.35))

    def place(self, mesh, pos, yaw=0.0, cargo=False, clip=None, sign=None):
        row = {"mesh": mesh, "pos": list(pos), "yaw": yaw}
        if cargo:
            row["cargo"] = True
        if sign:
            row["sign"] = sign
        self.props.append(row)
        if clip:
            x, y, z = pos
            hx, hy, hz = clip
            self.clip((x - hx, y, z - hz), (x + hx, y + hy, z + hz))

    def world_json(self):
        return {
            "solids": self.solids,
            "clip_boxes": self.clips,
            "lights": self.lights,
            "start": list(self.start),
            "ambient": 0.34,
        }

    def gameplay(self):
        return {
            "id": self.name,
            "bsp": self.name,
            "unitsPerMeter": UNITS_PER_METER,
            "spawn": self.spawns.get("start"),
            "spawns": self.spawns,
            "props": self.props,
            "patrols": self.patrols,
            "terminals": self.terminals,
            "zones": self.zones,
        }


def hangar_shell(world: World):
    world.box("industrial/foundry", (-36, -0.4, -48), (36, 0, 48), detail=False)
    world.box("industrial/oxide", (-36, 16, -48), (36, 16.4, 48))
    world.wall_x(-36, -48, 48, 0, 16, "industrial/oxide")
    world.wall_x(36, -48, 48, 0, 16, "industrial/oxide")
    world.wall_z(48, -36, 36, 0, 16, "industrial/oxide", doors=((0, 6.4, 3.6),))
    world.wall_z(-48, -36, -14, 0, 16, "industrial/oxide")
    world.wall_z(-48, 14, 36, 0, 16, "industrial/oxide")
    world.box("industrial/oxide", (-14, 12, -48.2), (14, 16, -47.8))
    world.box("industrial/hazard", (-14, 0, -47.6), (14, 0.08, -46.8))
    world.clip((-14, 0, -48.4), (14, 12, -47.6))
    for x, z in ((-22, -28), (22, -28), (-22, -4), (22, -4), (-22, 20), (22, 20)):
        world.box("andromeda-floor/lift", (x - 7, 0, z - 8), (x + 7, 0.08, z + 8))
        world.box("industrial/hazard", (x - 7.2, 0.08, z - 8.2), (x + 7.2, 0.14, z - 7.9))
    for z in (-30, -10, 10, 30):
        world.lamp((-10, 15.7, z - 0.4), (10, 15.95, z + 0.4))
        world.light((0, 14.2, z), 22, (0.75, 0.88, 1.0))
    world.lamp((-13.6, 1.2, -47.7), (-13.2, 11.4, -47.3))
    world.lamp((13.2, 1.2, -47.7), (13.6, 11.4, -47.3))


def build_drift():
    w = World("drift", (0, 0.1, 38))
    hangar_shell(w)
    w.room((-4, 0, 48), (4, 4.2, 60), "industrial/foundry", "industrial/oxide", "industrial/oxide",
           doors={"south": ((0, 6.4, 3.6),), "north": ((0, 6.4, 3.6),),
                  "west": ((54, 3.2, 3.2),), "east": ((54, 3.2, 3.2),)})
    w.room((-28, 0, 50), (-4, 5.6, 76), "industrial/grate", "industrial/oxide", "industrial/oxide",
           doors={"east": ((54, 3.2, 3.2),)})
    w.room((4, 0, 50), (10, 4.2, 58), "industrial/foundry", "industrial/oxide", "industrial/oxide",
           doors={"west": ((54, 3.2, 3.2),), "east": ((54, 3.2, 3.2),)})
    w.ramp("industrial/foundry", (10, 0, 50.4), (16, 1.2, 57.6), axis="x", low=0.0, high=1.2)
    w.room((16, 1.2, 50), (32, 6.4, 76), "andromeda-floor/lift", "industrial/ceramic", "industrial/oxide",
           doors={"west": ((54, 3.2, 3.2),)})
    w.room((-18, 0, 60), (18, 6.6, 86), "andromeda-floor/loading-lane", "industrial/oxide", "industrial/oxide",
           doors={"south": ((0, 6.4, 3.6),)})
    w.lamp((-2.4, 6.2, 72), (2.4, 6.45, 74.2), "lights/strip-amber")
    w.spawns = {"start": [0, 0.05, 38], "from-ship": [0, 0.05, 32], "airlock": [0, 0.05, 50]}
    w.terminals = [
        {"id": "market", "kind": "market", "pos": [0, 0, 78]},
        {"id": "airlock", "kind": "door", "pos": [0, 0, 49.2]},
    ]
    w.place("Airlock", (0, 0, 48.2))
    w.clip((-1.75, 0, 48.0), (-1.35, 3.2, 48.45))
    w.clip((1.35, 0, 48.0), (1.75, 3.2, 48.45))
    w.place("ScannerArch", (0, 0, 51.4))
    w.clip((-1.95, 0, 51.15), (-1.45, 3.2, 51.65))
    w.clip((1.45, 0, 51.15), (1.95, 3.2, 51.65))
    w.place("CargoLoader", (27.4, 0, 12.5), yaw=1.57, clip=(1.05, 1.3, 0.7))
    w.place("Stanchion", (-6.2, 0, 44.5), clip=(0.2, 1.2, 0.2))
    w.place("Stanchion", (6.2, 0, 44.5), clip=(0.2, 1.2, 0.2))
    w.place("Crate", (-33.2, 0, 40.5), yaw=0.15, clip=(0.7, 1.15, 0.7))
    w.place("Crate", (-33.2, 0, 38.6), yaw=-0.2, clip=(0.7, 1.15, 0.7))
    w.place("Crate", (33.2, 0, 40.2), yaw=0.3, clip=(0.7, 1.15, 0.7))
    w.place("Console", (33.4, 0, 36.4), yaw=-1.57, clip=(0.8, 1.4, 0.45))
    w.place("Crane", (-32.6, 0, -42.4), clip=(0.4, 4.8, 0.4))
    w.place("Crate", (33.0, 0, 8.4), yaw=0.1, clip=(0.7, 1.15, 0.7))
    w.place("Crate", (33.0, 0, 6.5), yaw=-0.25, clip=(0.7, 1.15, 0.7))
    w.place("TradeTerminal", (0, 0, 78), yaw=3.1416, clip=(1.4, 1.8, 0.8))
    w.place("ContractTerminal", (12.2, 0, 72.4), yaw=-1.57, clip=(1.1, 1.9, 0.7))
    w.place("Console", (-12.4, 0, 72.4), yaw=1.57, clip=(0.8, 1.4, 0.45))
    w.terminals.append({"id": "contracts", "kind": "contracts", "pos": [12.2, 0, 72.4]})
    w.terminals.append({"id": "security", "kind": "security", "pos": [-12.4, 0, 72.4]})
    w.place("Crate", (-22, 0, 62), yaw=0.2, clip=(0.7, 1.15, 0.7))
    w.place("Crate", (-19.4, 0, 63.2), yaw=-0.3, clip=(0.7, 1.15, 0.7))
    w.place("Crate", (-24.2, 0, 68), yaw=0.1, clip=(0.7, 1.15, 0.7))
    w.place("Crate", (-21.2, 0, 70.4), yaw=0.4, clip=(0.7, 1.15, 0.7))
    w.place("Crane", (-16, 0, 70), clip=(0.4, 4.8, 0.4))
    w.place("CargoLoader", (-14.8, 0, 58.4), yaw=0.3, clip=(1.05, 1.3, 0.7))
    w.place("Seat", (22, 1.2, 68), yaw=3.14, clip=(0.45, 1.1, 0.45))
    w.place("Seat", (25.2, 1.2, 68), yaw=3.14, clip=(0.45, 1.1, 0.45))
    w.place("HoloTable", (20.4, 1.2, 61.6), clip=(0.9, 1.5, 0.9))
    w.place("BarCounter", (28.6, 1.2, 71.2), yaw=-1.57, clip=(0.55, 1.25, 1.8))
    w.place("Stanchion", (-3.4, 0, 62), clip=(0.2, 1.2, 0.2))
    w.place("Stanchion", (3.4, 0, 62), clip=(0.2, 1.2, 0.2))
    w.place("Console", (28, 1.2, 58), yaw=-1.57, clip=(0.8, 1.4, 0.45))
    w.terminals.append({"id": "shipyard", "kind": "shipyard", "pos": [33.4, 0, 36.4]})
    w.zones = [
        {"name": "{#driftline.zone.hangar}", "min": [-36, 0, -48], "max": [36, 16, 48]},
        {"name": "{#driftline.zone.corridor}", "min": [-4, 0, 48], "max": [4, 4.2, 60]},
        {"name": "{#driftline.zone.cargo}", "min": [-28, 0, 50], "max": [-4, 5.6, 76]},
        {"name": "{#driftline.zone.lounge}", "min": [16, 1.2, 50], "max": [32, 6.4, 76]},
        {"name": "{#driftline.zone.exchange}", "min": [-18, 0, 60], "max": [18, 6.6, 86]},
    ]
    for i, (x, z) in enumerate(((-22, -28), (22, -28), (-22, -4), (22, -4), (-22, 20), (22, 20)), start=1):
        w.place("Sign", (x, 1.8, z - 8.4), yaw=0.0, sign=f"BAY 0{i}")
    w.place("Sign", (0, 1.6, 46.6), yaw=3.1416, sign="DRIFT STATION")
    w.place("Sign", (0, 1.5, 77.2), yaw=3.1416, sign="EXCHANGE")
    w.place("Sign", (14.6, 1.5, 72.4), yaw=-1.57, sign="CONTRACTS")
    w.place("Sign", (-14.6, 1.5, 72.4), yaw=1.57, sign="SECURITY")
    w.place("Sign", (-5.2, 1.2, 54.0), yaw=1.57, sign="CARGO")
    w.place("Sign", (16.6, 1.6, 54.0), yaw=-1.57, sign="LOUNGE")
    w.place("Sign", (34.6, 1.4, 36.4), yaw=-1.57, sign="SHIPYARD")
    w.patrols = [
        [[-24, 0, 34], [-24, 0, -30], [-8, 0, -30], [-8, 0, 34]],
        [[-4, 0, 42], [4, 0, 42], [4, 0, 36], [-4, 0, 36]],
        [[-10, 0, -40], [10, 0, -40], [10, 0, -34], [-10, 0, -34]],
        [[24, 0, 34], [24, 0, -30], [8, 0, -30], [8, 0, 34]],
        [[-22, 0, 58], [-10, 0, 58], [-10, 0, 70], [-22, 0, 70]],
        [[-8, 0, 66], [8, 0, 66], [8, 0, 80], [-8, 0, 80]],
    ]
    return w


def outpost(name, floor, wall, spawn_z=2):
    w = World(name, (0, 0.1, spawn_z))
    if name == "sluice":
        w.room((-12, 0, -8), (12, 5.4, 10), floor, wall, wall,
               doors={"north": ((0, 4.8, 3.2),), "south": ((0, 4.8, 3.2),)})
        w.room((-10, 0, 10), (10, 5.2, 26), "andromeda-floor/loading-lane", wall, wall,
               doors={"south": ((0, 4.8, 3.2),), "east": ((18, 3.4, 3.0),), "west": ((18, 3.4, 3.0),)})
        w.room((-22, 0, 12), (-10, 4.8, 26), "industrial/foundry", wall, wall,
               doors={"east": ((18, 3.4, 3.0),)})
        w.room((10, 0, 12), (22, 4.8, 26), floor, wall, wall,
               doors={"west": ((18, 3.4, 3.0),)})
        market, crates, seats = (0, 0, 22), [(-18, 0, 16), (-16, 0, 20), (-19, 0, 22)], [(16, 0, 20), (18.4, 0, 20)]
        extra = [("Console", (18, 0, 15), -1.57)]
        signs = [("SLUICE", (0, 1.1, 8.6), 3.1416), ("EXCHANGE", (0, 1.0, 21.2), 3.1416),
                 ("CARGO", (-10.6, 0.9, 18), 1.57), ("SHIPYARD", (20.6, 0.9, 15), -1.57),
                 ("CONTRACTS", (7.4, 1.0, 16.2), -1.57), ("SECURITY", (-7.4, 1.0, 16.2), 1.57)]
        jobs, desk = (6.2, 0, 16.2), (-6.2, 0, 16.2)
    elif name == "cinder":
        w.room((-10, 0, -8), (10, 5.6, 8), floor, wall, wall,
               doors={"north": ((0, 4.4, 3.2),), "south": ((0, 4.4, 3.2),)})
        w.room((-8, 0, 8), (8, 5.2, 22), "industrial/grate", wall, wall,
               doors={"south": ((0, 4.4, 3.2),), "east": ((15, 3.2, 3.0),), "west": ((15, 3.2, 3.0),)})
        w.room((-24, 0, 10), (-8, 5.4, 26), "industrial/grate", wall, wall,
               doors={"east": ((15, 3.2, 3.0),)})
        w.room((8, 0, 10), (18, 4.8, 22), floor, wall, wall,
               doors={"west": ((15, 3.2, 3.0),)})
        market, crates, seats = (0, 0, 18), [(-20, 0, 14), (-17, 0, 16), (-21, 0, 20), (-16, 0, 22)], [(13, 0, 18)]
        extra = [("Console", (15, 0, 13), -1.57), ("Crane", (-14, 0, 22), 0)]
        signs = [("CINDER YARD", (0, 1.1, 6.6), 3.1416), ("EXCHANGE", (0, 1.0, 17.2), 3.1416),
                 ("CARGO", (-8.6, 0.9, 15), 1.57), ("SHIPYARD", (16.6, 0.9, 13), -1.57),
                 ("CONTRACTS", (6.2, 1.0, 14.4), -1.57), ("SECURITY", (-6.2, 1.0, 14.4), 1.57)]
        jobs, desk = (5.0, 0, 14.4), (-5.0, 0, 14.4)
    elif name == "helix":
        w.room((-9, 0, -8), (9, 5.0, 10), floor, wall, wall,
               doors={"north": ((0, 4.2, 3.2),), "south": ((0, 4.2, 3.2),)})
        w.room((-8, 0, 10), (8, 5.0, 24), "andromeda-floor/pressure", wall, wall,
               doors={"south": ((0, 4.2, 3.2),), "east": ((17, 3.2, 3.0),), "west": ((17, 3.2, 3.0),)})
        w.room((-18, 0, 12), (-8, 4.6, 24), "andromeda-floor/pressure", wall, wall,
               doors={"east": ((17, 3.2, 3.0),)})
        w.room((8, 0, 12), (20, 4.6, 24), floor, wall, wall,
               doors={"west": ((17, 3.2, 3.0),)})
        market, crates, seats = (0, 0, 20), [(-14, 0, 18)], [(14, 0, 18), (16.4, 0, 18), (14, 0, 21)]
        extra = [("Console", (17, 0, 15), -1.57), ("Console", (-15, 0, 15), 1.57)]
        signs = [("HELIX LAB", (0, 1.0, 8.6), 3.1416), ("EXCHANGE", (0, 0.9, 19.2), 3.1416),
                 ("CARGO", (-8.6, 0.8, 17), 1.57), ("SHIPYARD", (18.6, 0.8, 15), -1.57),
                 ("CONTRACTS", (6.2, 0.9, 16.0), -1.57), ("SECURITY", (-6.2, 0.9, 16.0), 1.57)]
        jobs, desk = (5.0, 0, 16.0), (-5.0, 0, 16.0)
    else:
        w.room((-11, 0, -8), (11, 5.2, 10), floor, wall, wall,
               doors={"north": ((0, 5.0, 3.2),), "south": ((0, 5.0, 3.2),)})
        w.room((-10, 0, 10), (10, 5.0, 24), "andromeda-floor/loading-lane", wall, wall,
               doors={"south": ((0, 5.0, 3.2),), "east": ((17, 3.6, 3.0),), "west": ((17, 3.6, 3.0),)})
        w.room((-22, 0, 12), (-10, 4.8, 24), "industrial/grate", wall, wall,
               doors={"east": ((17, 3.6, 3.0),)})
        w.room((10, 0, 12), (22, 4.8, 24), floor, wall, wall,
               doors={"west": ((17, 3.6, 3.0),)})
        market, crates, seats = (0, 0, 20), [(-18, 0, 16), (-15, 0, 18), (-19, 0, 21), (16, 0, 16)], [(14, 0, 20), (17, 0, 20)]
        extra = [("Console", (18, 0, 14), -1.57), ("Crane", (-16, 0, 21), 0.4)]
        signs = [("FREE PORT", (0, 1.1, 8.6), 3.1416), ("EXCHANGE", (0, 1.0, 19.2), 3.1416),
                 ("CARGO", (-10.6, 0.9, 18), 1.57), ("SHIPYARD", (20.6, 0.9, 14), -1.57),
                 ("CONTRACTS", (7.4, 1.0, 16.2), -1.57), ("SECURITY", (-7.4, 1.0, 16.2), 1.57)]
        jobs, desk = (6.2, 0, 16.2), (-6.2, 0, 16.2)
    w.spawns = {"start": [0, 0.05, spawn_z], "airlock": [0, 0.05, -6.2], "ship": [0, 0.05, -6.2]}
    w.zones = [
        {"name": "{#driftline.zone.dock}", "min": [-12, 0, -8], "max": [12, 5.6, 10]},
        {"name": "{#driftline.zone.exchange}", "min": [-10, 0, 10], "max": [10, 5.2, 26]},
        {"name": "{#driftline.zone.cargo}", "min": [-24, 0, 10], "max": [-8, 5.4, 26]},
        {"name": "{#driftline.zone.lounge}", "min": [8, 0, 10], "max": [22, 4.8, 26]},
    ]
    w.terminals = [
        {"id": "market", "kind": "market", "pos": list(market)},
        {"id": "airlock", "kind": "ship", "pos": [0, 0, -6.4]},
    ]
    w.place("TradeTerminal", market, yaw=3.1416, clip=(1.4, 1.8, 0.8))
    w.terminals.append({"id": "shipyard", "kind": "shipyard", "pos": [extra[0][1][0], extra[0][1][1], extra[0][1][2]]})
    w.terminals.append({"id": "contracts", "kind": "contracts", "pos": list(jobs)})
    w.terminals.append({"id": "security", "kind": "security", "pos": list(desk)})
    w.place("ContractTerminal", jobs, yaw=-1.57, clip=(1.1, 1.9, 0.7))
    w.place("Console", desk, yaw=1.57, clip=(0.8, 1.4, 0.45))
    w.place("Airlock", (0, 0, -7.8))
    w.clip((-1.75, 0, -8.05), (-1.35, 3.2, -7.55))
    w.clip((1.35, 0, -8.05), (1.75, 3.2, -7.55))
    w.place("ScannerArch", (0, 0, -4.4))
    w.clip((-1.95, 0, -4.65), (-1.45, 3.2, -4.15))
    w.clip((1.45, 0, -4.65), (1.95, 3.2, -4.15))
    cargo = crates[0]
    w.place("CargoLoader", (cargo[0] + 2.4, 0, cargo[2] + 1.6), yaw=0.4, clip=(1.05, 1.3, 0.7))
    lounge = seats[0]
    w.place("HoloTable", (lounge[0] - 1.6, 0, lounge[2] - 2.2), clip=(0.9, 1.5, 0.9))
    w.place("BarCounter", (lounge[0] + 1.8, 0, lounge[2] + 1.4), yaw=3.14, clip=(1.8, 1.25, 0.55))
    for i, pos in enumerate(crates):
        w.place("Crate", pos, yaw=0.2 * (i - 1), clip=(0.7, 1.15, 0.7))
    for pos in seats:
        w.place("Seat", pos, yaw=3.14, clip=(0.45, 1.1, 0.45))
    w.place("Stanchion", (-2.2, 0, 12), clip=(0.2, 1.2, 0.2))
    w.place("Stanchion", (2.2, 0, 12), clip=(0.2, 1.2, 0.2))
    for mesh, pos, yaw in extra:
        clip = (0.4, 4.8, 0.4) if mesh == "Crane" else (0.8, 1.4, 0.45)
        w.place(mesh, pos, yaw=yaw, clip=clip)
    for label, pos, yaw in signs:
        w.place("Sign", pos, yaw=yaw, sign=label)
    w.patrols = [
        [[-6, 0, 0], [6, 0, 0], [6, 0, 8], [-6, 0, 8]],
        [[-4, 0, 14], [4, 0, 14], [4, 0, 21], [-4, 0, 21]],
        [[crates[0][0] + 2, 0, crates[0][2]], [crates[0][0] + 6, 0, crates[0][2]],
         [crates[0][0] + 6, 0, crates[0][2] + 4], [crates[0][0] + 2, 0, crates[0][2] + 4]],
    ]
    return w


def build_ship():
    w = World("ship", (0, 0.1, 1.2))
    w.room((-2.4, 0, -1), (2.4, 3.2, 3.4), "industrial/foundry", "industrial/zinc", "industrial/oxide",
           doors={"north": ((0, 2.6, 2.6),), "south": ((0, 2.6, 2.6),)})
    w.ramp("industrial/foundry", (-2.2, 0, 3.4), (2.2, 0.7, 5.2), axis="z", low=0.0, high=0.7, steps=5)
    w.room((-5.0, 0.7, 5.2), (5.0, 3.8, 15.2), "industrial/grate", "industrial/oxide", "industrial/oxide",
           doors={"south": ((0, 2.6, 2.6),), "north": ((0, 2.4, 2.5),)})
    w.room((-1.8, 0.7, 15.2), (1.8, 3.4, 22.2), "industrial/foundry", "industrial/oxide", "industrial/oxide",
           doors={"south": ((0, 2.4, 2.5),), "north": ((0, 2.4, 2.5),)})
    w.room((-3.6, 0.7, 22.2), (3.6, 3.6, 30.2), "andromeda-floor/pressure", "industrial/ceramic", "industrial/oxide",
           doors={"south": ((0, 2.4, 2.5),)})
    w.lamp((-1.2, 3.45, 9.4), (1.2, 3.7, 10.6))
    w.lamp((-1.0, 3.25, 26.4), (1.0, 3.5, 27.6), "lights/strip-amber")
    w.spawns = {"start": [0, 0.05, 1.2], "ramp": [0, 0.05, 1.2], "helm": [0, 0.75, 26.4], "disembark": [0, 0.05, 0.2]}
    w.terminals = [
        {"id": "helm", "kind": "helm", "pos": [0, 0.7, 27.6]},
        {"id": "disembark", "kind": "disembark", "pos": [0, 0, 0.1]},
        {"id": "hold", "kind": "hold", "pos": [0, 0.7, 10]},
    ]
    w.place("Airlock", (0, 0, -0.8))
    w.clip((-1.7, 0, -1.0), (-1.3, 3.0, -0.55))
    w.clip((1.3, 0, -1.0), (1.7, 3.0, -0.55))
    w.place("Helm", (0, 0.7, 27.8), yaw=3.1416, clip=(1.1, 1.4, 0.7))
    w.place("Seat", (-1.7, 0.7, 26.2), yaw=3.1416, clip=(0.45, 1.1, 0.45))
    w.place("Seat", (1.7, 0.7, 26.2), yaw=3.1416, clip=(0.45, 1.1, 0.45))
    w.place("Console", (-2.8, 0.7, 24.4), yaw=1.57, clip=(0.8, 1.4, 0.45))
    for pos, yaw in (
        ((-3.2, 0.7, 6.6), 0.08), ((3.2, 0.7, 6.6), -0.12),
        ((-3.2, 0.7, 8.0), 0.1), ((3.2, 0.7, 8.0), 0.3),
        ((-3.2, 0.7, 10.2), -0.2), ((3.2, 0.7, 10.2), 0.0),
        ((-3.2, 0.7, 12.4), 0.15), ((3.2, 0.7, 12.4), -0.1),
        ((-3.2, 0.7, 13.8), 0.05), ((3.2, 0.7, 13.8), -0.18),
    ):
        w.place("Crate", pos, yaw=yaw, cargo=True)
    w.patrols = [[[-1.0, 0.7, 7], [1.0, 0.7, 7], [1.0, 0.7, 13], [-1.0, 0.7, 13]]]
    return w


MTL_MAP = {
    "Deck": "floors_u_floor_trimmed2.jpg",
    "Bulkhead": "walls_u_pan1_55.jpg",
    "Hazard": "trim_u_trm16_1.jpg",
    "Marking": "floors_u_floor_des_mark.jpg",
    "Pad": "floors_u_floor_pad1.jpg",
    "Vent": "floors_u_floor_gr8_1b.jpg",
    "Light": "lights_u_lamplong1_blue.jpg",
    "LightAmber": "lights_u_lamplong1_or.jpg",
    "Ceramic": "walls_ubase6.jpg",
    "Ochre": "walls_ubase_xpanorange.jpg",
    "Trim": "trim_ubase_trim7.jpg",
    "Pressure": "floors_u_floor_pan1.jpg",
    "SignFace": "signs_exchange.jpg",
}


class PropMesh:
    def __init__(self):
        self.parts = []

    def box(self, material, cx, cy, cz, sx, sy, sz):
        self.parts.append((material, cx, cy, cz, sx, sy, sz))


def write_prop(path: Path, mesh: PropMesh):
    verts, uvs, groups = [], [], {}
    for material, cx, cy, cz, sx, sy, sz in mesh.parts:
        x0, x1 = cx - sx / 2, cx + sx / 2
        y0, y1 = cy - sy / 2, cy + sy / 2
        z0, z1 = cz - sz / 2, cz + sz / 2
        faces = [
            ([(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)], (sx, sy)),
            ([(x1, y0, z0), (x0, y0, z0), (x0, y1, z0), (x1, y1, z0)], (sx, sy)),
            ([(x0, y0, z0), (x0, y0, z1), (x0, y1, z1), (x0, y1, z0)], (sz, sy)),
            ([(x1, y0, z1), (x1, y0, z0), (x1, y1, z0), (x1, y1, z1)], (sz, sy)),
            ([(x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0)], (sx, sz)),
            ([(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1)], (sx, sz)),
        ]
        bucket = groups.setdefault(material, [])
        for quad, (du, dv) in faces:
            ids = []
            if material == "SignFace":
                corners_uv = [(0, 0), (1, 0), (1, 1), (0, 1)]
            else:
                corners_uv = [(0, 0), (du / TILE, 0), (du / TILE, dv / TILE), (0, dv / TILE)]
            for p, uv in zip(quad, corners_uv):
                verts.append(p)
                uvs.append(uv)
                ids.append(len(verts))
            bucket.append(ids)
    used = [name for name in groups]
    mtl = path.with_suffix(".mtl")
    lines = [f"mtllib {mtl.name}", f"o {path.stem}"]
    for x, y, z in verts:
        lines.append(f"v {x:.4f} {y:.4f} {z:.4f}")
    for u, v in uvs:
        lines.append(f"vt {u:.4f} {v:.4f}")
    for material in used:
        lines.append(f"usemtl {material}")
        for a, b, c, d in groups[material]:
            lines.append(f"f {a}/{a} {b}/{b} {c}/{c}")
            lines.append(f"f {a}/{a} {c}/{c} {d}/{d}")
    path.write_text("\n".join(lines) + "\n")
    mtl_lines = []
    for material in used:
        mtl_lines += [f"newmtl {material}", "Kd 1 1 1", f"map_Kd ../../textures/{MTL_MAP[material]}", ""]
    mtl.write_text("\n".join(mtl_lines))


SIGN_LABELS = [
    "BAY 01", "BAY 02", "BAY 03", "BAY 04", "BAY 05", "BAY 06",
    "EXCHANGE", "CARGO", "LOUNGE", "SHIPYARD",
    "DRIFT STATION", "SLUICE", "CINDER YARD", "HELIX LAB", "FREE PORT",
    "CONTRACTS", "SECURITY",
]


def sign_filename(label):
    return "signs_" + label.lower().replace(" ", "_") + ".jpg"


def build_signs():
    from PIL import Image, ImageDraw, ImageFont
    TEXTURES.mkdir(parents=True, exist_ok=True)
    try:
        font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 42)
    except Exception:
        font = ImageFont.load_default()
    for label in SIGN_LABELS:
        img = Image.new("RGB", (512, 128), (18, 28, 36))
        draw = ImageDraw.Draw(img)
        draw.rectangle((4, 4, 507, 123), outline=(80, 210, 230), width=6)
        bbox = draw.textbbox((0, 0), label, font=font)
        tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
        draw.text(((512 - tw) / 2, (128 - th) / 2 - 4), label, fill=(230, 244, 248), font=font)
        img.save(TEXTURES / sign_filename(label), quality=90)


def build_props():
    PROPS.mkdir(parents=True, exist_ok=True)
    specs = {}

    terminal = PropMesh()
    terminal.box("Ochre", 0, 0.55, 0, 2.4, 1.1, 1.1)
    terminal.box("Trim", 0, 1.15, 0, 2.5, 0.12, 1.2)
    terminal.box("Bulkhead", 0, 1.7, -0.42, 2.0, 0.95, 0.12)
    terminal.box("LightAmber", 0, 1.7, -0.34, 1.7, 0.7, 0.04)
    terminal.box("Trim", -1.15, 0.7, 0.2, 0.12, 1.4, 0.12)
    terminal.box("Trim", 1.15, 0.7, 0.2, 0.12, 1.4, 0.12)
    specs["TradeTerminal"] = terminal

    board = PropMesh()
    board.box("Trim", -0.62, 0.7, 0, 0.12, 1.4, 0.12)
    board.box("Trim", 0.62, 0.7, 0, 0.12, 1.4, 0.12)
    board.box("Bulkhead", 0, 1.55, 0, 1.7, 1.35, 0.16)
    board.box("Ochre", 0, 1.55, 0.1, 1.5, 1.15, 0.05)
    board.box("Ceramic", -0.38, 1.72, 0.14, 0.52, 0.38, 0.03)
    board.box("Ceramic", 0.32, 1.78, 0.14, 0.48, 0.32, 0.03)
    board.box("Ceramic", -0.18, 1.28, 0.14, 0.7, 0.28, 0.03)
    board.box("LightAmber", 0, 2.18, 0.1, 1.2, 0.12, 0.04)
    board.box("Hazard", 0, 0.08, 0, 1.5, 0.16, 0.42)
    specs["ContractTerminal"] = board

    helm = PropMesh()
    helm.box("Bulkhead", 0, 0.45, 0.05, 1.9, 0.9, 0.85)
    helm.box("Trim", 0, 0.95, -0.05, 2.0, 0.12, 0.95)
    helm.box("Ceramic", 0, 1.35, -0.28, 1.5, 0.7, 0.1)
    helm.box("Light", 0, 1.35, -0.22, 1.25, 0.5, 0.04)
    helm.box("Hazard", -0.55, 1.05, 0.28, 0.12, 0.28, 0.12)
    helm.box("Hazard", 0.55, 1.05, 0.28, 0.12, 0.28, 0.12)
    specs["Helm"] = helm

    crate = PropMesh()
    crate.box("Trim", 0, 0.48, 0, 1.2, 0.96, 1.2)
    crate.box("Hazard", 0, 0.98, 0, 1.26, 0.1, 1.26)
    crate.box("Bulkhead", 0, 0.48, 0.61, 1.22, 0.18, 0.06)
    specs["Crate"] = crate

    airlock = PropMesh()
    airlock.box("Hazard", -1.55, 1.5, 0, 0.28, 3.0, 0.32)
    airlock.box("Hazard", 1.55, 1.5, 0, 0.28, 3.0, 0.32)
    airlock.box("Hazard", 0, 3.08, 0, 3.4, 0.28, 0.32)
    airlock.box("Trim", -0.72, 1.45, 0.04, 1.2, 2.7, 0.1)
    airlock.box("Trim", 0.72, 1.45, 0.04, 1.2, 2.7, 0.1)
    airlock.box("Light", 0, 3.08, 0.18, 0.5, 0.12, 0.08)
    specs["Airlock"] = airlock

    seat = PropMesh()
    seat.box("Trim", -0.26, 0.18, -0.22, 0.1, 0.36, 0.1)
    seat.box("Trim", 0.26, 0.18, -0.22, 0.1, 0.36, 0.1)
    seat.box("Trim", -0.26, 0.18, 0.22, 0.1, 0.36, 0.1)
    seat.box("Trim", 0.26, 0.18, 0.22, 0.1, 0.36, 0.1)
    seat.box("Ceramic", 0, 0.42, 0, 0.72, 0.14, 0.7)
    seat.box("Ceramic", 0, 0.82, 0.28, 0.72, 0.7, 0.12)
    specs["Seat"] = seat

    stanchion = PropMesh()
    stanchion.box("Trim", 0, 0.06, 0, 0.36, 0.12, 0.36)
    stanchion.box("Trim", 0, 0.58, 0, 0.12, 1.04, 0.12)
    stanchion.box("Hazard", 0, 1.14, 0, 0.28, 0.1, 0.28)
    specs["Stanchion"] = stanchion

    crane = PropMesh()
    crane.box("Hazard", 0, 0.12, 0, 0.7, 0.24, 0.7)
    crane.box("Hazard", 0, 2.4, 0, 0.28, 4.6, 0.28)
    crane.box("Trim", 1.7, 4.55, 0, 3.5, 0.22, 0.22)
    crane.box("Trim", 3.3, 3.7, 0, 0.1, 1.5, 0.1)
    crane.box("Bulkhead", 3.3, 2.85, 0, 0.28, 0.28, 0.28)
    specs["Crane"] = crane

    console = PropMesh()
    console.box("Bulkhead", 0, 0.5, 0, 1.4, 1.0, 0.62)
    console.box("Trim", 0, 1.05, -0.05, 1.5, 0.1, 0.7)
    console.box("LightAmber", 0, 1.35, -0.22, 1.15, 0.48, 0.06)
    specs["Console"] = console

    scanner = PropMesh()
    scanner.box("Hazard", -1.7, 1.55, 0, 0.32, 3.1, 0.42)
    scanner.box("Hazard", 1.7, 1.55, 0, 0.32, 3.1, 0.42)
    scanner.box("Trim", 0, 3.18, 0, 3.7, 0.28, 0.46)
    scanner.box("LightAmber", 0, 3.18, 0.2, 2.4, 0.12, 0.08)
    scanner.box("Light", -1.7, 2.2, 0.18, 0.16, 0.7, 0.06)
    scanner.box("Light", 1.7, 2.2, 0.18, 0.16, 0.7, 0.06)
    specs["ScannerArch"] = scanner

    holo = PropMesh()
    holo.box("Trim", 0, 0.08, 0, 1.7, 0.16, 1.7)
    holo.box("Bulkhead", 0, 0.52, 0, 1.35, 0.72, 1.35)
    holo.box("Trim", 0, 0.92, 0, 1.5, 0.1, 1.5)
    holo.box("Light", 0, 1.02, 0, 1.15, 0.08, 1.15)
    holo.box("Ceramic", 0, 1.28, 0, 0.7, 0.42, 0.7)
    specs["HoloTable"] = holo

    loader = PropMesh()
    loader.box("Hazard", 0, 0.18, 0, 1.9, 0.28, 1.15)
    loader.box("Trim", -0.7, 0.12, 0.42, 0.28, 0.24, 0.28)
    loader.box("Trim", 0.7, 0.12, 0.42, 0.28, 0.24, 0.28)
    loader.box("Trim", -0.7, 0.12, -0.42, 0.28, 0.24, 0.28)
    loader.box("Trim", 0.7, 0.12, -0.42, 0.28, 0.24, 0.28)
    loader.box("Bulkhead", 0, 0.62, -0.15, 1.5, 0.62, 0.7)
    loader.box("Ochre", 0.15, 1.05, 0.35, 0.9, 0.18, 0.7)
    loader.box("Hazard", 0.85, 0.85, 0.1, 0.16, 1.1, 0.16)
    specs["CargoLoader"] = loader

    bar = PropMesh()
    bar.box("Ochre", 0, 0.52, 0, 3.2, 1.04, 0.72)
    bar.box("Trim", 0, 1.08, 0, 3.35, 0.1, 0.84)
    bar.box("Hazard", 0, 0.08, 0, 3.2, 0.16, 0.78)
    bar.box("LightAmber", 0, 1.16, -0.28, 2.6, 0.06, 0.08)
    for x in (-1.05, 0.0, 1.05):
        bar.box("Trim", x, 0.28, 0.72, 0.12, 0.56, 0.12)
        bar.box("Ceramic", x, 0.6, 0.72, 0.42, 0.1, 0.42)
    specs["BarCounter"] = bar

    sign = PropMesh()
    sign.box("Trim", 0, 0.08, 0, 0.22, 0.16, 0.22)
    sign.box("Trim", 0, 1.2, 0, 0.12, 2.2, 0.12)
    sign.box("Bulkhead", 0, 2.55, 0.05, 3.6, 1.15, 0.1)
    sign.box("SignFace", 0, 2.55, 0.11, 3.35, 0.95, 0.04)
    specs["Sign"] = sign

    for name, mesh in specs.items():
        write_prop(PROPS / f"{name}.obj", mesh)


def stage_compile_textures(dest: Path):
    manifest = json.loads((TEXTURES / "materials.json").read_text())
    dest.mkdir(parents=True, exist_ok=True)
    for role, filename in manifest.items():
        if not isinstance(filename, str) or not filename.endswith(".jpg"):
            continue
        if role.endswith("-emit"):
            continue
        target = dest / f"{role}.jpg"
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(TEXTURES / filename, target)
        emit = manifest.get(role + "-emit")
        if isinstance(emit, str):
            shutil.copyfile(TEXTURES / emit, dest / f"{role}-emit.jpg")


def find_q3map2(explicit: Path | None) -> Path:
    candidates = []
    if explicit:
        candidates.append(explicit)
    env = os.environ.get("Q3MAP2")
    if env:
        candidates.append(Path(env))
    candidates.extend([
        Path("/tmp/q3map2-dl/squashfs-root/usr/bin/q3map2"),
        Path("/usr/bin/q3map2"),
        Path("/usr/lib/x86_64-linux-gnu/nrcradiant/q3map2"),
    ])
    which = shutil.which("q3map2")
    if which:
        candidates.append(Path(which))
    for path in candidates:
        if path.is_file() and os.access(path, os.X_OK):
            return path
    raise FileNotFoundError("q3map2 not found; pass --q3map2")


def emit_map(world: World, q3map2: Path, textures: Path):
    MAPS.mkdir(parents=True, exist_ok=True)
    (MAPS / f"{world.name}.world.json").write_text(json.dumps(world.world_json(), indent=2) + "\n")
    (MAPS / f"{world.name}.json").write_text(json.dumps(world.gameplay(), indent=2) + "\n")
    bsp = MAPS / f"{world.name}.bsp"
    with tempfile.TemporaryDirectory() as work:
        data = compile_world(world.world_json(), q3map2, textures, Path(work), lightmap_density=0.5)
    bsp.write_bytes(data)
    print(f"Compiled {bsp.name} ({len(data)} bytes, {len(world.solids)} brushes)")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--q3map2", type=Path)
    parser.add_argument("--skip-compile", action="store_true")
    args = parser.parse_args()
    build_signs()
    build_props()
    worlds = [
        build_drift(),
        outpost("sluice", "andromeda-floor/loading-lane", "industrial/ceramic"),
        outpost("cinder", "industrial/grate", "industrial/ochre"),
        outpost("helix", "andromeda-floor/pressure", "industrial/ceramic"),
        outpost("freeport", "andromeda-floor/loading-lane", "industrial/oxide"),
        build_ship(),
    ]
    if args.skip_compile:
        for world in worlds:
            MAPS.mkdir(parents=True, exist_ok=True)
            (MAPS / f"{world.name}.world.json").write_text(json.dumps(world.world_json(), indent=2) + "\n")
            (MAPS / f"{world.name}.json").write_text(json.dumps(world.gameplay(), indent=2) + "\n")
        return
    q3map2 = find_q3map2(args.q3map2)
    textures = GAME / "build-textures"
    if textures.exists():
        shutil.rmtree(textures)
    stage_compile_textures(textures)
    for world in worlds:
        emit_map(world, q3map2, textures)
    shutil.rmtree(textures)


if __name__ == "__main__":
    main()
