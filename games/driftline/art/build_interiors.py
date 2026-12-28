#!/usr/bin/env python3
"""Build Driftline station and ship interiors as Quake III BSP brush maps.

Room shells, corridors, ramps, doorways and trim are convex brushes compiled
with tools/bsp/compile_q3_world.py, following the Signal Breach depot bake.
Editable static OBJ fittings are compiled into the BSP as vertex-lit models.
Only movable cargo retains an independent runtime model.

Gameplay JSON uses SceneKit metres (+Y up). Brush sources use the compiler's
+Z-up map metres.

  python3 games/driftline/art/build_interiors.py [--q3map2 PATH]
"""
from __future__ import annotations

import argparse
import hashlib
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
TEXTURES = REPO / "resources" / "industrial-surfaces"
from station_architecture import dock, outpost_berth, exchange_loop, bulkhead
import station_program as program
import station_lighting as lighting
from station_helix import build_helix_shells,dress_helix
sys.path.insert(0, str(REPO / "tools" / "bsp"))
from compile_q3_world import compile_world  # noqa: E402
from station_static_models import is_static,stage as stage_static_models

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


def face_uv(point, normal_axis, tile=TILE):
    x, y, z = point
    if normal_axis == 2:
        return (x / tile, y / tile)
    if normal_axis == 0:
        return (y / tile, z / tile)
    return (x / tile, z / tile)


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


def solid_from_map_box(material, lo, hi, detail=True, *, tile=TILE):
    faces = []
    for raw in box_quads(lo, hi):
        axis = next(i for i in range(3) if abs(raw[0][i] - raw[1][i]) < 1e-6 and abs(raw[0][i] - raw[2][i]) < 1e-6)
        # Materials with clamp sampling must be charted locally. A projected
        # world UV of e.g. -15.0 silently clamps a lamp to its dark border.
        variable=sorted((i for i in range(3) if i!=axis),key=lambda i:hi[i]-lo[i],reverse=True)
        a,b=variable
        fitted=material.startswith(("lights/","andromeda-lamp/")) or material=="andromeda-floor/lift"
        rail=material.startswith("andromeda-trim/") or material=="industrial/hazard"
        trim_aspect=8 if material.endswith("/joint") else 1 if material=="industrial/hazard" else 4
        face = []
        for p in raw:
            if fitted:
                u,v=(p[a]-lo[a])/(hi[a]-lo[a]),(p[b]-lo[b])/(hi[b]-lo[b])
            elif rail:
                u,v=p[a]/((hi[b]-lo[b])*trim_aspect),(p[b]-lo[b])/(hi[b]-lo[b])
            else:
                u,v=face_uv(p,axis,tile)
            face.append([p[0],p[1],p[2],u,v])
        faces.append(face)
    return {"material": material, "faces": faces, "detail": detail}


def solid_box(material, smin, smax, detail=True, *, tile=TILE):
    lo, hi = map_box(smin, smax)
    if any(hi[i] - lo[i] < 0.04 for i in range(3)):
        raise ValueError(f"thin brush {smin} {smax}")
    return solid_from_map_box(material, lo, hi, detail,tile=tile)


MOODS = {
    "drift": {
        "lamp": "lights/strip-amber",
        "strip": "lights/strip-cyan",
        "fill": (1.0, 0.74, 0.38),
        "cool": (0.62, 0.84, 1.0),
        "ambient": 22,
        "surface": {"lights/strip-amber": 1400, "lights/strip-cyan": 1100},
        "wall": "industrial/oxide",
        "trim": "industrial/zinc",
        "floor": "industrial/foundry",
    },
    "sluice": {
        "lamp": "lights/strip-cyan",
        "strip": "lights/strip-cyan",
        "fill": (0.32, 0.86, 0.92),
        "cool": (0.45, 0.95, 0.88),
        "ambient": 20,
        "surface": {"lights/strip-cyan": 1500, "lights/strip-amber": 700},
        "wall": "industrial/ceramic",
        "trim": "industrial/zinc",
        "floor": "andromeda-floor/loading-lane",
    },
    "cinder": {
        "lamp": "lights/strip-amber",
        "strip": "lights/strip-amber",
        "fill": (1.0, 0.46, 0.16),
        "cool": (1.0, 0.62, 0.22),
        "ambient": 16,
        "surface": {"lights/strip-amber": 1700, "lights/strip-cyan": 500},
        "wall": "industrial/ochre",
        "trim": "industrial/zinc",
        "floor": "industrial/grate",
    },
    "helix": {
        "lamp": "lights/strip-cyan",
        "strip": "lights/strip-cyan",
        "fill": (0.78, 0.9, 1.0),
        "cool": (0.92, 0.96, 1.0),
        "ambient": 26,
        "surface": {"lights/strip-cyan": 1600, "lights/strip-amber": 400},
        "wall": "industrial/ceramic",
        "trim": "industrial/zinc",
        "floor": "andromeda-floor/pressure",
    },
    "freeport": {
        "lamp": "lights/strip-magenta",
        "strip": "lights/strip-amber",
        "fill": (0.95, 0.28, 0.72),
        "cool": (1.0, 0.7, 0.28),
        "ambient": 14,
        "surface": {"lights/strip-magenta": 1500, "lights/strip-amber": 1100, "lights/strip-cyan": 400},
        "wall": "industrial/oxide",
        "trim": "industrial/hazard",
        "floor": "andromeda-floor/loading-lane",
    },
    "ship": {
        "lamp": "lights/strip-cyan",
        "strip": "lights/strip-amber",
        "fill": (0.82, 0.9, 1.0),
        "cool": (1.0, 0.78, 0.42),
        "ambient": 24,
        "surface": {"lights/strip-cyan": 900, "lights/strip-amber": 800},
        "wall": "industrial/oxide",
        "trim": "industrial/zinc",
        "floor": "industrial/foundry",
    },
}


class World:
    def __init__(self, name, start):
        self.name = name
        self.mood = dict(MOODS[name], surface=dict(MOODS[name]["surface"]))
        self.solids = []
        self.patches = []
        self.clips = []
        self.lights = []
        self.spotlights = []
        self.actor_shadow_spot = None
        self.start = scene_to_map(start)
        self.props = []
        self.patrols = []
        self.terminals = []
        self.zones = []
        self.spawns = {}

    def box(self, material, smin, smax, detail=True, *, tile=TILE):
        self.solids.append(solid_box(material, smin, smax, detail,tile=tile))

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

    def light(self, pos, radius=18, color=None, intensity=None):
        m = scene_to_map(pos)
        color = color or self.mood["fill"]
        intensity = 900 if intensity is None else intensity
        self.lights.append([m[0], m[1], m[2], radius, color[0], color[1], color[2], intensity])

    def spot(self, origin, target, cone=70, strength=1800, color=None,
             *, cast_actor_shadow=False):
        if cast_actor_shadow:
            if self.actor_shadow_spot is not None:
                raise ValueError(f'{self.name}: one authored direct shadow fixture is supported')
            self.actor_shadow_spot = len(self.spotlights)
        self.spotlights.append({
            "origin": list(scene_to_map(origin)),
            "target": list(scene_to_map(target)),
            "cone": cone,
            "strength": strength,
            "color": list(color or self.mood["fill"]),
        })

    def direct_fixture(self, override=None):
        index = self.actor_shadow_spot if override is None else override
        if index is not None and (type(index) is not int or not 0 <= index < len(self.spotlights)):
            raise ValueError(f'{self.name}: unknown direct shadow spotlight {index}')
        return index

    def lamp(self, smin, smax, material=None, intensity=1100):
        material = material or self.mood["lamp"]
        self.box(material, smin, smax)
        cx = (smin[0] + smax[0]) / 2
        cy = (smin[1] + smax[1]) / 2
        cz = (smin[2] + smax[2]) / 2
        color = self.mood["cool"] if "cyan" in material else self.mood["fill"]
        if "magenta" in material:
            color = (0.95, 0.28, 0.72)
        # A visible, radiating lens is not also an invisible omnidirectional bulb.
        # Older filling duplicated the directly-over-floor source at each ceiling.
        if self.name == "helix": # its research deck has separately tuned photometry
            self.light((cx, cy - 0.55, cz), 16, color, intensity)

    def pillar(self, x, z, y0, y1, half=0.38, material=None):
        material = material or self.mood["trim"]
        self.box(material, (x - half, y0, z - half), (x + half, y1, z + half))
        self.box("industrial/hazard", (x - half - 0.04, y0, z - half - 0.04), (x + half + 0.04, y0 + 0.12, z + half + 0.04))

    def rib_x(self, z, x0, x1, y, material=None, thick=0.22, drop=0.48):
        material = material or self.mood["trim"]
        self.box(material, (x0, y - drop, z - thick), (x1, y, z + thick))

    def rib_z(self, x, z0, z1, y, material=None, thick=0.22, drop=0.48):
        material = material or self.mood["trim"]
        self.box(material, (x - thick, y - drop, z0), (x + thick, y, z1))

    def recess(self, smin, smax, material=None):
        material = material or self.mood["trim"]
        x0, y0, z0 = smin
        x1, y1, z1 = smax
        t = 0.08
        self.box(material, (x0, y1 - t, z0), (x1, y1, z1))
        self.box(material, (x0, y0, z0), (x0 + t, y1, z1))
        self.box(material, (x1 - t, y0, z0), (x1, y1, z1))
        self.box(material, (x0, y0, z0), (x1, y1, z0 + t))
        self.box(material, (x0, y0, z1 - t), (x1, y1, z1))

    def alcove(self, smin, smax, wall="west"):
        x0, y0, z0 = smin
        x1, y1, z1 = smax
        trim = self.mood["trim"]
        self.box(self.mood["wall"], (x0, y0, z0), (x1, y0 + 0.18, z1))
        if wall == "west":
            self.box(trim, (x0, y0, z0), (x0 + 0.16, y1, z1))
        elif wall == "east":
            self.box(trim, (x1 - 0.16, y0, z0), (x1, y1, z1))
        elif wall == "south":
            self.box(trim, (x0, y0, z0), (x1, y1, z0 + 0.16))
        else:
            self.box(trim, (x0, y0, z1 - 0.16), (x1, y1, z1))

    def dress_room(self, smin, smax, lamps=True, *, corner_posts="all", ceiling_rib_material=None):
        x0, y0, z0 = smin
        x1, y1, z1 = smax
        inset = 0.55
        if corner_posts not in ("all","west"):
            raise ValueError(f"Unknown room corner post layout {corner_posts}")
        if x1 - x0 > 5.4 and z1 - z0 > 5.4:
            corners=((x0 + inset, z0 + inset), (x1 - inset, z0 + inset), (x0 + inset, z1 - inset), (x1 - inset, z1 - inset))
            for x, z in corners:
                if corner_posts=="west" and x>x0+inset:continue
                self.pillar(x, z, y0, y1 - 0.08, half=0.22)
        step = 4.0 if (z1 - z0) > 10 else 3.2
        z = z0 + 1.6
        while z < z1 - 1.2:
            self.rib_x(z, x0 + 0.25, x1 - 0.25, y1 - 0.02,material=ceiling_rib_material)
            z += step
        x = x0 + 1.8
        while x < x1 - 1.4:
            self.rib_z(x, z0 + 0.25, z1 - 0.25, y1 - 0.02, material=ceiling_rib_material,drop=0.28)
            x += step
        if lamps:
            cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
            self.recess((cx - 1.6, y1 - 0.42, cz - 0.45), (cx + 1.6, y1 - 0.02, cz + 0.45))
            self.lamp((cx - 1.4, y1 - 0.38, cz - 0.28), (cx + 1.4, y1 - 0.12, cz + 0.28), intensity=1300)
            if self.name == "helix":
                self.spot((cx, y1 - 0.5, cz), (cx, y0 + 0.2, cz), cone=78, strength=1600)

    @staticmethod
    def wall_panels(start, end, floor, ceiling, openings):
        """Solid spans around doors and raised openings in one wall plane.

        The ordinary (center, width, height) door reaches the floor. An
        optional fourth coordinate gives the sill height above that floor;
        it is a real solid below the opening, not an invisible playerclip.
        Keeping legacy brush order preserves unmodified rooms' cook inputs.
        """
        cursor = start
        for opening in sorted(openings, key=lambda row: row[0]):
            if len(opening) not in (3, 4):
                raise ValueError(f"Invalid wall opening {opening}")
            center, width, height = opening[:3]
            left, right = center - width / 2, center + width / 2
            if width <= 0 or height <= 0 or left < cursor or right > end:
                raise ValueError(f"Wall opening {opening} overlaps or falls outside {start}..{end}")
            sill = opening[3] if len(opening) == 4 else 0
            if not 0 <= sill < min(ceiling - floor, height):
                raise ValueError(f"Invalid sill in wall opening {opening}")
            if left > cursor:
                yield cursor, left, floor, ceiling
            if floor + height < ceiling:
                yield left, right, floor + height, ceiling
            if sill:
                yield left, right, floor, floor + sill
            cursor = right
        if cursor < end:
            yield cursor, end, floor, ceiling

    def wall_x(self, x, z0, z1, y0, y1, material, doors=()):
        for a, b, low, high in self.wall_panels(z0, z1, y0, y1, doors):
            self.box(material, (x - 0.2, low, a), (x + 0.2, high, b))

    def wall_z(self, z, x0, x1, y0, y1, material, doors=()):
        for a, b, low, high in self.wall_panels(x0, x1, y0, y1, doors):
            self.box(material, (a, low, z - 0.2), (b, high, z + 0.2))

    def room(self, smin, smax, floor, wall, ceiling=None, doors=None, dress=True):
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
        if dress:
            self.dress_room(smin, smax)
        if self.name == "helix":
            self.light(((x0 + x1) / 2, y1 - 0.8, (z0 + z1) / 2),
                       radius=max(12,(x1-x0+z1-z0)*.35),intensity=1200)

    def place(self, mesh, pos, yaw=0.0, cargo=False, clip=None, sign=None):
        if sign:
            from station_signage import mount
            if mesh not in ('Sign','WallSign') or cargo or clip:
                raise ValueError('Wall lettering must not add collision or inventory')
            self.props.append(mount(self.name,sign,pos))
            return
        row = {"mesh": mesh, "pos": list(pos), "yaw": yaw}
        if cargo:
            row["cargo"] = True
        self.props.append(row)
        if clip:
            x, y, z = pos
            hx, hy, hz = clip
            self.clip((x - hx, y, z - hz), (x + hx, y + hy, z + hz))

    def world_json(self):
        return {
            "solids": self.solids,
            **({"patches": self.patches} if self.patches else {}),
            "clip_boxes": self.clips,
            "start": list(self.start),
            **lighting.baked(self),
        }

    def gameplay(self):
        return {
            "id": self.name,
            "bsp": self.name,
            "unitsPerMeter": UNITS_PER_METER,
            "spawn": self.spawns.get("start"),
            "spawns": self.spawns,
            "props": [dict(p,baked=True) if is_static(p) else p for p in self.props],
            "patrols": self.patrols,
            "terminals": self.terminals,
            "zones": self.zones,
            **({"dockingPortal": self.docking_portal} if hasattr(self, "docking_portal") else {}),
        }


def overhead_service_bank(w,x,z):
    """Suspended dual-bay inspection lighting, above every certified hull.

    Four ceiling-engaged steel drops and a shielded steel housing support a
    downward-facing work lens. The original overhead fixtures and all global
    light values are preserved. No additional point light in empty space.
    """
    work='andromeda-lamp/work'
    w.mood['surface'].setdefault(work,8900)
    # 12.38m minimum elevation, above the 9m transfer + tallest 2.0202m
    # actual hull. The central release/approach is a separate open volume.
    w.box('industrial/oxide',(x-1.65,12.50,z-1.8),(x+1.65,12.82,z+1.8))
    w.box('industrial/zinc',(x-1.65,12.43,z-1.8),(x-1.40,12.61,z+1.8))
    w.box('industrial/zinc',(x+1.40,12.43,z-1.8),(x+1.65,12.61,z+1.8))
    for sign in (-1,1):
        zv=z+sign*1.675
        w.box('industrial/zinc',(x-1.40,12.43,zv-.125),(x+1.40,12.61,zv+.125))
        for dx in (-1.36,1.36):
            w.box('industrial/zinc',(x+dx-.09,12.81,zv-.09),(x+dx+.09,16.05,zv+.09))
    w.box(work,(x-1.40,12.38,z-1.55),(x+1.40,12.52,z+1.55))
    # Full lens UV on the actual downward face; the material clamps to its
    # authored border, so a repeating world projection is not valid.
    for p in w.solids[-1]['faces'][4]:
        p[3]=(p[0]-(x-1.4))/2.8
        p[4]=(-p[1]-(z-1.55))/3.1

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
    world.docking_portal = dock(world, -48, 28, -24)
    for x, z in ((-22, -28), (22, -28), (-22, -4), (22, -4), (-22, 20), (22, 20)):
        world.box("andromeda-floor/lift", (x - 7, 0, z - 8), (x + 7, 0.08, z + 8))
        world.box("industrial/hazard", (x - 7.2, 0.08, z - 8.2), (x + 7.2, 0.14, z - 7.9))
        world.recess((x - 3.4, 15.15, z - 1.1), (x + 3.4, 15.92, z + 1.1))
        world.lamp((x - 3.1, 15.28, z - 0.7), (x + 3.1, 15.72, z + 0.7), "lights/strip-amber", intensity=2100)
        world.spot((x, 15.1, z), (x, 0.2, z), cone=64, strength=2400, color=(1.0, 0.7, 0.32))
        world.light((x, 8.4, z), 20, (1.0, 0.72, 0.36), 1400)
    # Four dim inspection pads: leave the two already-lit rear berths alone.
    for x in (-22,22):
        for z in (-28,-4):overhead_service_bank(world,x,z)
    for z in range(-40, 41, 8):
        world.rib_x(z, -35.4, 35.4, 15.95, thick=0.28, drop=0.7)
        world.rib_z(-18, z - 3.6, z + 3.6, 15.55, thick=0.18, drop=0.35)
        world.rib_z(18, z - 3.6, z + 3.6, 15.55, thick=0.18, drop=0.35)
    for z in (-36, -20, -4, 12, 28, 42):
        world.pillar(-33.6, z, 0, 15.9, half=0.48)
        world.pillar(33.6, z, 0, 15.9, half=0.48)
        world.box("industrial/zinc", (-35.6, 7.6, z - 0.18), (-32.8, 8.05, z + 0.18))
        world.box("industrial/zinc", (32.8, 7.6, z - 0.18), (35.6, 8.05, z + 0.18))
    for z in (-30, -10, 10, 30):
        world.recess((-11.2, 15.2, z - 0.7), (11.2, 15.95, z + 0.7))
        world.lamp((-10, 15.35, z - 0.4), (10, 15.82, z + 0.4), "lights/strip-cyan", intensity=2000)
        world.light((0, 13.6, z), 26, (0.7, 0.86, 1.0), 1800)
        world.spot((0, 15.1, z), (0, 0.15, z), cone=72, strength=2200, color=(0.68, 0.86, 1.0))
    world.lamp((-13.6, 1.2, -47.7), (-13.2, 11.4, -47.3), "lights/strip-cyan", intensity=900)
    world.lamp((13.2, 1.2, -47.7), (13.6, 11.4, -47.3), "lights/strip-cyan", intensity=900)
    world.alcove((-35.6, 0, 40.5), (-32.4, 4.4, 46.8), "west")
    world.alcove((32.4, 0, 40.5), (35.6, 4.4, 46.8), "east")
    world.light((0, 4.2, 36), 18, (1.0, 0.78, 0.42), 1100)


def build_drift():
    w = World("drift", (0, 0.1, 38))
    hangar_shell(w)
    w.room((-4, 0, 48), (4, 4.2, 60), "industrial/foundry", "industrial/oxide", "industrial/oxide",
           doors={"south": ((0, 6.4, 3.6),), "north": ((0, 6.4, 3.6),),
                  "west": ((54, 3.2, 3.2),), "east": ((54, 3.2, 3.2),)})
    # Wrap this L-shaped freight wing around the exchange, never overlap
    # their hulls: the previous intersecting boxes formed a sealed chamber
    # around the security desk despite displaying it in the sidecar.
    w.room((-28, 0, 50), (-4, 5.6, 60), "industrial/grate", "industrial/oxide", "industrial/oxide",
           doors={"east": ((54, 3.2, 3.2),), "north": ((-23,5.2,4.0),)})
    w.room((-28, 0, 60), (-18, 5.6, 76), "industrial/grate", "industrial/oxide", "industrial/oxide",
           doors={"south": ((-23,5.2,4.0),), "east": ((70,3.8,3.2),)})
    w.room((4, 0, 50), (10, 4.2, 58), "industrial/foundry", "industrial/oxide", "industrial/oxide",
           doors={"west": ((54, 3.2, 3.2),), "east": ((54, 3.2, 3.2),)})
    w.ramp("industrial/foundry", (10, 0, 50.4), (16, 1.2, 57.6), axis="x", low=0.0, high=1.2)
    w.room((16,1.2,50),(32,6.4,60),"andromeda-floor/lift","industrial/ceramic","industrial/oxide",
           doors={"west":((54,3.2,3.2),),"north":((24,5.4,3.3),)})
    from station_observation import DRIFT_DECK,DRIFT_FINISH,dress_departure_arc,dress_departure_service
    DRIFT_DECK.build(w,"industrial/oxide","andromeda-ceiling/observation-cross",
                    doors={"south":((24,5.4,3.3),)},
                    floor_role="andromeda-floor/pressure",dress_access=True,finish=DRIFT_FINISH,exterior_geometry=True)
    dress_departure_arc(w,DRIFT_DECK)
    dress_departure_service(w,DRIFT_DECK)
    from station_departure_exterior import departure_exterior,place_departure_hardware,dress_departure_furniture,dress_viewing_bays,place_viewing_ink
    departure_exterior(w,DRIFT_DECK)
    dress_viewing_bays(w,DRIFT_DECK)
    w.room((-18, 0, 60), (18, 6.6, 86), "andromeda-floor/loading-lane", "industrial/oxide", "industrial/oxide",
           doors={"south": ((0, 6.4, 3.6),), "north": ((-10, 3.4, 3.1), (10, 3.4, 3.1)), "west": ((70,3.8,3.2),)})
    w.lamp((-2.4, 6.2, 72), (2.4, 6.45, 74.2), "lights/strip-amber", intensity=1400)
    w.alcove((-17.6, 0, 78.5), (-14.2, 3.6, 85.4), "west")
    w.alcove((14.2, 0, 78.5), (17.6, 3.6, 85.4), "east")
    # Leave the actual 3.2m lounge portal open at the uphill landing.
    for first, last in ((50.2,52.3),(55.7,59.7)):
        w.box("industrial/zinc", (16.1, 1.2, first), (16.35, 2.3, last))
        w.box("industrial/hazard", (16.05, 2.3, first), (16.4, 2.42, last))
    w.light((0, 3.4, 54), 12, (0.7, 0.86, 1.0), 1000)
    w.light((-16, 3.2, 63), 14, (1.0, 0.7, 0.34), 1200)
    w.light((24, 3.6, 63), 14, (1.0, 0.78, 0.4), 1200)
    w.light((0, 3.8, 73), 16, (1.0, 0.8, 0.46), 1400)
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
    w.place("Crane", (-24.0, 0, 72.8), clip=(0.4, 4.8, 0.4))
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
        {"name": "{#driftline.zone.cargo}", "min": [-28, 0, 50], "max": [-4, 5.6, 60]},
        {"name": "{#driftline.zone.cargo}", "min": [-28,0,60], "max": [-18,5.6,76]},
        {"name": "{#driftline.zone.lounge}", "min": [16, 1.2,50], "max": [32,6.4,60]},
        {"name": "{#driftline.zone.lounge}", "min": [DRIFT_DECK.west,DRIFT_DECK.floor,DRIFT_DECK.south],
         "max": [DRIFT_DECK.outer_edge,DRIFT_DECK.ceiling,DRIFT_DECK.north]},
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
        [[-23,0,57.2],[-12.5,0,57.2],[-12.5,0,54.8],[-23,0,54.8],[-23,0,61.0],[-23,0,66.8],[-23,0,61.0]],
        [[-8, 0, 66], [8, 0, 66], [8, 0, 80], [-8, 0, 80]],
    ]
    exchange_loop(w)
    program.customs(w)
    from station_freight import dress_receiving
    dress_receiving(w)
    lighting.doorway(w,0,60.0,0.,3.2,3.6)
    bulkhead(w,0,58.4,2.8,3.5)
    from station_service_bay import mount_services
    mount_services(w)
    from station_dressing import dress_props
    dress_props(w)
    dress_departure_furniture(w)
    place_departure_hardware(w)
    place_viewing_ink(w)
    return w


def outpost(name, floor, wall, spawn_z=2):
    w = World(name, (0, 0.1, spawn_z))
    if name == "sluice":
        from station_filtration import shared_wall_openings
        w.room((-12, 0, -8), (12, 5.4, 10), floor, wall, wall,
               doors={"north": ((0, 4.8, 3.2),), "south": ((0, 4.8, 3.2),)})
        w.room((-10, 0, 10), (10, 5.2, 26), "andromeda-floor/loading-lane", wall, wall,
               doors={"south": ((0, 4.8, 3.2),), "east": ((18, 3.4, 3.0),), "west": ((18, 3.4, 3.0),), "north":shared_wall_openings(0.)})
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
               doors={"east": ((15, 3.2, 3.0),), "north":((-18,3.2,3.35),)})
        from station_observation import CINDER_DECK
        CINDER_DECK.build(w,wall,wall,doors={"west":((15,3.2,3.0),)},floor_role=floor,dress_access=True)
        market, crates, seats = (0, 0, 18), [(-20, 0, 14), (-17, 0, 16), (-21, 0, 20), (-16, 0, 22)], [(13, 0, 18)]
        extra = [("Console", (15, 0, 13), -1.57), ("Crane", (-14, 0, 22), 0)]
        signs = [("CINDER YARD", (0, 1.1, 6.6), 3.1416), ("EXCHANGE", (0, 1.0, 17.2), 3.1416),
                 ("CARGO", (-8.6, 0.9, 15), 1.57), ("SHIPYARD", (16.6, 0.9, 13), -1.57),
                 ("CONTRACTS", (6.2, 1.0, 14.4), -1.57), ("SECURITY", (-6.2, 1.0, 14.4), 1.57)]
        jobs, desk = (5.0, 0, 14.4), (-5.0, 0, 14.4)
    elif name == "helix":
        build_helix_shells(w,floor,wall)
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
               doors={"south": ((0, 5.0, 3.2),), "east": ((17, 3.6, 3.0),), "west": ((17, 3.6, 3.0),), "north":((-5.7,3.3,3.2),(5.7,3.3,3.2))})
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
    if name=="cinder":
        w.zones[3].update(min=[CINDER_DECK.west,CINDER_DECK.floor,CINDER_DECK.south],
                          max=[CINDER_DECK.outer_edge,CINDER_DECK.ceiling,CINDER_DECK.north])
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
    if name != "helix":
        w.alcove((-11.6, 0, -7.4), (-8.8, 3.2, -3.2), "west")
        w.alcove((8.8, 0, -7.4), (11.6, 3.2, -3.2), "east")
        w.lamp((-1.8, 4.55, 1.2), (1.8, 4.9, 2.0), intensity=1200)
        w.light((0, 2.6, 0), 12, intensity=1100)
        w.light(market, 12, intensity=1200)
        # Only the actual Freeport docking lamp has a certified v1 direct
        # shadow receiver; its index follows the authored spotlight itself.
        w.spot((0, 4.6, 4), (0, 0.1, 4), cone=80, strength=1500,
               cast_actor_shadow=(name == "freeport"))
    personnel={"sluice":4.8,"cinder":4.4,"helix":4.2,"freeport":5.0}[name]
    if name != "helix":
        program.arrival(w)
        lighting.doorway(w,0,8.0 if name=="cinder" else 10.0,0.,personnel*.5,3.2)
    outpost_berth(w,personnel)
    if name=="helix":dress_helix(w)
    elif name=="sluice":program.filtration(w)
    elif name=="cinder":program.foundry(w)
    elif name=="freeport":program.galley(w)
    from station_dressing import dress_props
    dress_props(w)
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
    w.room((-3.6, 0.7, 22.2), (3.6, 3.6, 30.2), "andromeda-floor/pressure", "industrial/oxide", "industrial/oxide",
           doors={"south": ((0, 2.4, 2.5),)})
    # The hold runs on protected loading-bay work lights, not a second overhead flood.
    w.lamp((-1.0, 3.25, 26.4), (1.0, 3.5, 27.6), "lights/strip-amber", intensity=1000)
    w.rib_x(8.2, -4.6, 4.6, 3.72, drop=0.22)
    w.rib_x(12.4, -4.6, 4.6, 3.72, drop=0.22)
    w.rib_z(-1.55, 16.0, 21.6, 3.32, drop=0.18)
    w.rib_z(1.55, 16.0, 21.6, 3.32, drop=0.18)
    w.light((0, 2.2, 2), 8, intensity=800)
    w.light((0, 2.4, 18.6), 8, intensity=800)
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
    program.flightdeck(w)
    lighting.doorway(w,0,15.2,.7,1.20,2.50)
    lighting.doorway(w,0,22.2,.7,1.20,2.50)
    bulkhead(w,0,18.3,1.49,2.52,y=.7)
    from station_dressing import dress_props
    dress_props(w)
    return w


SIGN_LABELS = [
    "BAY 01", "BAY 02", "BAY 03", "BAY 04", "BAY 05", "BAY 06",
    "EXCHANGE", "CARGO", "LOUNGE", "SHIPYARD",
    "DRIFT STATION", "SLUICE", "CINDER YARD", "HELIX LAB", "FREE PORT",
    "CONTRACTS", "SECURITY", "CONTAINMENT", "INFIRMARY", "PLANT", *program.SIGN_LABELS,
]


def sign_filename(label):
    return "signs_" + label.lower().replace(" ", "_") + ".png"


def build_signs(force=False):
    from station_signage import sign
    (GAME / "textures").mkdir(parents=True,exist_ok=True)
    for label in SIGN_LABELS:
        path=GAME/"textures"/sign_filename(label)
        if force or not path.is_file():sign(label).save(path,optimize=True)


def build_props(scener):
    from station_props import build
    build(PROPS, GAME/"textures", GAME/"data", GAME/"art/type/russo-one/RussoOne-Regular.ttf",scener=scener)


def stage_compile_textures(dest: Path):
    manifest=json.loads((TEXTURES / "materials.json").read_text())
    for role,filename in manifest.items():
        if not isinstance(filename,str): continue
        file=Path(filename)
        if file.name!=filename or file.suffix not in ('.jpg','.png'): raise ValueError(filename)
        target=dest / (role+file.suffix)
        target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(TEXTURES / filename,target)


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


def emit_map(world: World, q3map2: Path, textures: Path, direct_fixture=None):
    selected = world.direct_fixture(direct_fixture)
    spec = world.world_json()
    world_data = (json.dumps(spec, indent=2) + "\n").encode()
    gameplay_data = (json.dumps(world.gameplay(), indent=2) + "\n").encode()
    direct_data = None
    with tempfile.TemporaryDirectory() as work:
        density = 0.7 if world.name in ("drift", "helix") else 1.0
        model = stage_static_models(world.props, PROPS, TEXTURES, textures, Path(work)/'baseq3/models')
        if model:
            spec.update({key:model[key] for key in ('vertexModelEntities', 'vertexModelNames')})
            print(f"{world.name}: {model['instances']} static props, {model['triangles']} authored triangles", flush=True)
        data = compile_world(spec, q3map2, textures, Path(work), lightmap_density=density, bounce=4)
        if selected is not None:
            from extract_direct_spot import direct_cook
            direct = direct_cook(Path(work), world_data, selected, q3map2)
            if (direct['bspSHA256'] != hashlib.sha256(data).hexdigest() or
                    direct['sourceWorldSHA256'] != hashlib.sha256(world_data).hexdigest()):
                raise ValueError('Direct shadow channel must match the final exact map and source')
            direct_data = (json.dumps(direct, separators=(',', ':')) + "\n").encode()
    # A failed compile/direct extraction cannot disturb the existing map or
    # any paired output. A later interruption also fails closed at runtime:
    # the BSP is written last, after its exact digest-pinned channel.
    MAPS.mkdir(parents=True, exist_ok=True)
    bsp = MAPS / f"{world.name}.bsp"
    sidecar = MAPS / f"{world.name}.direct.json"
    outputs = {MAPS / f"{world.name}.world.json": world_data,
               MAPS / f"{world.name}.json": gameplay_data}
    if direct_data is not None:
        outputs[sidecar] = direct_data
    outputs[bsp] = data
    with tempfile.TemporaryDirectory(prefix='.cook-', dir=MAPS) as staged:
        staging = Path(staged)
        for path, contents in outputs.items():
            (staging/path.name).write_bytes(contents)
        for path in outputs:
            (staging/path.name).replace(path)
        if direct_data is None:
            # An explicit experimental channel is a cooked output, not a durable
            # authoring choice: ordinary unmarked worlds don't keep stale channels.
            sidecar.unlink(missing_ok=True)
    print(f"Compiled {bsp.name} ({len(data)} bytes, {len(world.solids)} brushes)")


def main():
    global MAPS,TEXTURES
    sys.path.insert(0,str(REPO/'tools/art'))
    import industrial_profile as profile
    parser = argparse.ArgumentParser()
    parser.add_argument("--q3map2", type=Path)
    parser.add_argument("--skip-compile", action="store_true")
    parser.add_argument("--signs",action="store_true",help="explicitly regenerate existing authored lettering; ordinary lighting cooks preserve it")
    parser.add_argument("--scener",type=Path,help="optionally regenerate editable props from canonical Scener before the static BSP cook")
    parser.add_argument('--world',choices=profile.NAMES,help='optional single station or ship')
    parser.add_argument('--direct-fixture',type=int,help='override the authored direct-shadow spotlight for a controlled single-world bake')
    args = parser.parse_args()
    if args.direct_fixture is not None and (not args.world or args.direct_fixture<0 or args.skip_compile):
        parser.error('--direct-fixture requires a single compiled --world and a nonnegative authored index')
    wip=profile.profile()=='andromeda-wip'
    if wip:
        if args.signs:raise ValueError("private development cook cannot overwrite checked-in lettering")
        TEXTURES=profile.prepare()
        MAPS=profile.world_dir('driftline')
    else:
        build_signs(args.signs)
        if args.scener:build_props(args.scener)
    worlds = [
        build_drift(),
        outpost("sluice", "andromeda-floor/loading-lane", "industrial/ceramic"),
        outpost("cinder", "industrial/grate", "industrial/ochre"),
        outpost("helix", "andromeda-floor/pressure", "industrial/ceramic"),
        outpost("freeport", "andromeda-floor/loading-lane", "industrial/oxide"),
        build_ship(),
    ]
    if args.world:worlds=[w for w in worlds if w.name==args.world]
    # Generic BSP tools also support colour-only prototype brushes. Driftline
    # deliberately does not: a mistyped surface must never ship as flat gray.
    registry=json.loads((TEXTURES/'materials.json').read_text())
    roles={k for k,v in registry.items() if isinstance(v,str)}
    for w in worlds:
        missing={surface['material'] for surface in [*w.solids,*w.patches]}-roles
        if missing: raise ValueError(f'{w.name}: undeclared industrial surfaces: {sorted(missing)}')
    if args.skip_compile:
        for world in worlds:
            MAPS.mkdir(parents=True, exist_ok=True)
            (MAPS / f"{world.name}.world.json").write_text(json.dumps(world.world_json(), indent=2) + "\n")
            (MAPS / f"{world.name}.json").write_text(json.dumps(world.gameplay(), indent=2) + "\n")
        return
    q3map2 = find_q3map2(args.q3map2)
    # Concurrent profiles or single-world builds must never share compiler inputs.
    with tempfile.TemporaryDirectory() as temp:
        textures=Path(temp)/'textures'
        stage_compile_textures(textures)
        for world in worlds:
            emit_map(world,q3map2,textures,args.direct_fixture)
            if wip:
                profile.sign_world(MAPS/(world.name+'.bsp'),TEXTURES,profile.drift_inputs(world.name,MAPS))



if __name__ == "__main__":
    main()
