#!/usr/bin/env python3
"""Render Driftline interior floorplans and textured views of brushes plus props.

Reads the same brush sources, gameplay JSON and OBJ props the runtime uses.
Writes annotated floorplans and perspective views for visual review.
"""
from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

GAME = Path(__file__).resolve().parent.parent
MAPS = GAME / "maps"
TEXTURES = GAME / "textures"
PROPS = GAME / "models" / "props"
OUT = Path("/opt/cursor/artifacts")

ROLE_FILE = {
    "industrial/foundry": "floors_u_floor_trimmed2.jpg",
    "industrial/oxide": "walls_u_pan1_55.jpg",
    "industrial/grate": "floors_u_floor_gr8_1b.jpg",
    "industrial/hazard": "trim_u_trm16_1.jpg",
    "industrial/ceramic": "walls_ubase6.jpg",
    "industrial/ochre": "walls_ubase_xpanorange.jpg",
    "industrial/zinc": "trim_ubase_trim7.jpg",
    "andromeda-floor/loading-lane": "floors_u_floor_des_mark.jpg",
    "andromeda-floor/lift": "floors_u_floor_pad1.jpg",
    "andromeda-floor/pressure": "floors_u_floor_pan1.jpg",
    "lights/strip-cyan": "lights_u_lamplong1_blue.jpg",
    "lights/strip-amber": "lights_u_lamplong1_or.jpg",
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
}

_TEX = {}


def map_to_scene(p):
    x, y, z = p[:3]
    return np.array([x, z, -y], dtype=np.float32)


def load_tex(role):
    if role in _TEX:
        return _TEX[role]
    name = ROLE_FILE.get(role)
    path = TEXTURES / name if name else None
    if path and path.is_file():
        tex = np.asarray(Image.open(path).convert("RGB"), dtype=np.float32)
    else:
        tex = np.full((8, 8, 3), 90, dtype=np.float32)
    _TEX[role] = tex
    return tex


def faces_of(world):
    faces = []
    for solid in world["solids"]:
        tex = load_tex(solid["material"])
        for face in solid["faces"]:
            pts = [map_to_scene(v) for v in face]
            uvs = [np.array(v[3:5], dtype=np.float32) if len(v) >= 5 else np.array([0, 0], np.float32) for v in face]
            faces.append((pts, uvs, tex, solid["material"]))
    return faces


def sign_texture(label):
    slug = "signs_" + label.lower().replace(" ", "_") + ".jpg"
    path = TEXTURES / slug
    if path.is_file():
        return np.asarray(Image.open(path).convert("RGB"), dtype=np.float32)
    return load_tex("Light")


def load_obj(path: Path):
    verts, uvs, faces, material = [], [], [], "Trim"
    for line in path.read_text().splitlines():
        if line.startswith("v "):
            verts.append(np.array([float(x) for x in line.split()[1:4]], np.float32))
        elif line.startswith("vt "):
            uvs.append(np.array([float(x) for x in line.split()[1:3]], np.float32))
        elif line.startswith("usemtl "):
            material = line.split()[1]
        elif line.startswith("f "):
            corners = []
            for token in line.split()[1:]:
                bits = token.split("/")
                vi = int(bits[0]) - 1
                ti = int(bits[1]) - 1 if len(bits) > 1 and bits[1] else vi
                corners.append((verts[vi], uvs[ti] if ti < len(uvs) else np.array([0, 0], np.float32)))
            if len(corners) >= 3:
                faces.append((
                    [c[0] for c in corners],
                    [c[1] for c in corners],
                    load_tex(material),
                    material,
                ))
    return faces


def place_prop(faces, pos, yaw):
    c, s = math.cos(yaw), math.sin(yaw)
    rot = np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]], np.float32)
    origin = np.array(pos, np.float32)
    placed = []
    for pts, uvs, tex, material in faces:
        placed.append(([rot @ p + origin for p in pts], uvs, tex, material))
    return placed


def cargo_slots(tonnage, capacity, slots):
    if tonnage <= 0 or slots <= 0:
        return 0
    cap = max(1, capacity)
    return min(slots, max(1, (tonnage * slots + cap - 1) // cap))


def prop_faces(spec, cargo_fill=1.0, capacity=4):
    faces = []
    cache = {}
    cargo_props = [prop for prop in spec.get("props", []) if prop.get("cargo")]
    visible = cargo_slots(int(round(cargo_fill * capacity)), capacity, len(cargo_props))
    shown = 0
    for prop in spec.get("props", []):
        if prop.get("cargo"):
            if shown >= visible:
                shown += 1
                continue
            shown += 1
        name = prop["mesh"]
        if name not in cache:
            cache[name] = load_obj(PROPS / f"{name}.obj")
        placed = place_prop(cache[name], prop["pos"], prop.get("yaw", 0))
        if prop.get("sign"):
            tex = sign_texture(prop["sign"])
            placed = [(pts, uvs, tex if material == "SignFace" else old, material)
                      for pts, uvs, old, material in placed]
        faces.extend(placed)
    return faces


def camera_basis(eye, target):
    forward = target - eye
    forward = forward / np.linalg.norm(forward)
    up = np.array([0, 1, 0], np.float32)
    right = np.cross(forward, up)
    if np.linalg.norm(right) < 1e-4:
        right = np.array([1, 0, 0], np.float32)
    right = right / np.linalg.norm(right)
    up = np.cross(right, forward)
    return right, up, forward


def clip_near(pts, uvs, eye, forward, near=0.18):
    depths = [float(np.dot(p - eye, forward)) for p in pts]
    out_p, out_uv = [], []
    count = len(pts)
    for i in range(count):
        j = (i + 1) % count
        di, dj = depths[i], depths[j]
        if di >= near:
            out_p.append(pts[i])
            out_uv.append(uvs[i])
        if (di >= near) != (dj >= near):
            t = (near - di) / (dj - di)
            out_p.append(pts[i] + (pts[j] - pts[i]) * t)
            out_uv.append(uvs[i] + (uvs[j] - uvs[i]) * t)
    return out_p, out_uv


def render_view(faces, eye, target, size=(960, 540), fov=68):
    img = np.zeros((size[1], size[0], 3), np.float32)
    img[:] = (18, 22, 28)
    depth = np.full((size[1], size[0]), 1e9, np.float32)
    right, up, forward = camera_basis(eye, target)
    f = 1 / math.tan(math.radians(fov) / 2)
    aspect = size[0] / size[1]
    light = np.array([0.25, 0.9, 0.3], np.float32)
    light = light / np.linalg.norm(light)

    for pts, uvs, tex, _ in faces:
        pts, uvs = clip_near(pts, uvs, eye, forward)
        if len(pts) < 3:
            continue
        normal = np.cross(pts[1] - pts[0], pts[2] - pts[0])
        nlen = np.linalg.norm(normal)
        if nlen < 1e-6:
            continue
        normal = normal / nlen
        if np.dot(normal, eye - np.mean(pts, axis=0)) < 0:
            normal = -normal
        proj = []
        skip = False
        for p, uv in zip(pts, uvs):
            rel = p - eye
            x, y, z = float(np.dot(rel, right)), float(np.dot(rel, up)), float(np.dot(rel, forward))
            if z < 0.12:
                skip = True
                break
            sx = (x * f / aspect / z * 0.5 + 0.5) * size[0]
            sy = (0.5 - y * f / z * 0.5) * size[1]
            proj.append((sx, sy, z, uv[0], uv[1]))
        if skip:
            continue
        shade = 0.58 + 0.42 * max(0.0, float(np.dot(normal, light)))
        th, tw = tex.shape[:2]
        for i in range(1, len(proj) - 1):
            tri = [proj[0], proj[i], proj[i + 1]]
            xs = [p[0] for p in tri]
            ys = [p[1] for p in tri]
            minx, maxx = max(0, int(min(xs))), min(size[0] - 1, int(max(xs)))
            miny, maxy = max(0, int(min(ys))), min(size[1] - 1, int(max(ys)))
            if minx >= maxx or miny >= maxy:
                continue
            a, b, c = [np.array(p[:2]) for p in tri]
            denom = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
            if abs(denom) < 1e-5:
                continue
            xs = np.arange(minx, maxx + 1)
            ys = np.arange(miny, maxy + 1)
            grid_x, grid_y = np.meshgrid(xs, ys)
            w1 = ((b[1] - c[1]) * (grid_x - c[0]) + (c[0] - b[0]) * (grid_y - c[1])) / denom
            w2 = ((c[1] - a[1]) * (grid_x - c[0]) + (a[0] - c[0]) * (grid_y - c[1])) / denom
            w3 = 1 - w1 - w2
            mask = (w1 >= 0) & (w2 >= 0) & (w3 >= 0)
            if not mask.any():
                continue
            z = w1 * tri[0][2] + w2 * tri[1][2] + w3 * tri[2][2]
            inv = w1 / tri[0][2] + w2 / tri[1][2] + w3 / tri[2][2]
            u = (w1 * tri[0][3] / tri[0][2] + w2 * tri[1][3] / tri[1][2] + w3 * tri[2][3] / tri[2][2]) / inv
            v = (w1 * tri[0][4] / tri[0][2] + w2 * tri[1][4] / tri[1][2] + w3 * tri[2][4] / tri[2][2]) / inv
            sub = depth[miny:maxy + 1, minx:maxx + 1]
            closer = mask & (z < sub)
            if not closer.any():
                continue
            ui = np.mod(u, 1.0)
            vi = np.mod(v, 1.0)
            tx = np.clip((ui * (tw - 1)).astype(np.int32), 0, tw - 1)
            ty = np.clip(((1 - vi) * (th - 1)).astype(np.int32), 0, th - 1)
            sampled = tex[ty, tx] * shade
            region = img[miny:maxy + 1, minx:maxx + 1]
            region[closer] = sampled[closer]
            sub[closer] = z[closer]
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))


def floorplan(name, world, spec, size=(900, 900)):
    faces = faces_of(world)
    pts = [p for face, _, _, _ in faces for p in face]
    xs = [p[0] for p in pts]
    zs = [p[2] for p in pts]
    pad = 4
    minx, maxx = min(xs) - pad, max(xs) + pad
    minz, maxz = min(zs) - pad, max(zs) + pad
    img = Image.new("RGB", size, (16, 18, 22))
    draw = ImageDraw.Draw(img)

    def xy(p):
        x = (p[0] - minx) / (maxx - minx) * (size[0] - 40) + 20
        y = (maxz - p[2]) / (maxz - minz) * (size[1] - 40) + 20
        return x, y

    for face, _, _, material in faces:
        poly = [xy(p) for p in face]
        floor = "floor" in material or material.startswith("andromeda-floor") or material.endswith("foundry") or material.endswith("grate")
        draw.polygon(poly, fill=(42, 48, 54) if floor else None, outline=(120, 130, 140))
    for clip in world.get("clip_boxes", []):
        lo = map_to_scene(clip["min"])
        hi = map_to_scene(clip["max"])
        corners = [xy((x, 0, z)) for x in (lo[0], hi[0]) for z in (lo[2], hi[2])]
        xs = [p[0] for p in corners]
        ys = [p[1] for p in corners]
        draw.rectangle([min(xs), min(ys), max(xs), max(ys)], outline=(220, 70, 90))
    spawn = spec["spawn"]
    sx, sy = xy((spawn[0], spawn[1], spawn[2]))
    draw.ellipse((sx - 6, sy - 6, sx + 6, sy + 6), fill=(80, 220, 120))
    for terminal in spec.get("terminals", []):
        tx, ty = xy((terminal["pos"][0], 0, terminal["pos"][2]))
        draw.rectangle((tx - 5, ty - 5, tx + 5, ty + 5), fill=(240, 180, 60))
    for prop in spec.get("props", []):
        px, py = xy((prop["pos"][0], 0, prop["pos"][2]))
        draw.ellipse((px - 3, py - 3, px + 3, py + 3), fill=(90, 170, 230))
    try:
        font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 16)
    except Exception:
        font = ImageFont.load_default()
    draw.text((16, 12), f"{name} floorplan  green spawn  amber terminal  blue prop  red clip", fill=(230, 230, 230), font=font)
    return img


def sector_overview():
    sector = json.loads((GAME / "data/sector.json").read_text())
    stations = json.loads((GAME / "data/trade/stations.json").read_text())["stations"]
    img = Image.new("RGB", (1100, 780), (8, 10, 16))
    draw = ImageDraw.Draw(img)
    pts = [tuple(s["pos"]) for s in stations]
    for row in sector["traffic"]:
        pts.extend(tuple(p) for p in row["path"])
    for row in sector["corridors"]:
        pts.append(tuple(row["entry"]))
        pts.append(tuple(row["gate"]))
    xs = [p[0] for p in pts]
    zs = [p[2] for p in pts]
    pad = 180
    minx, maxx = min(xs) - pad, max(xs) + pad
    minz, maxz = min(zs) - pad, max(zs) + pad

    def xy(p):
        x = (p[0] - minx) / (maxx - minx) * 1020 + 40
        y = (maxz - p[2]) / (maxz - minz) * 680 + 50
        return x, y

    colors = [(80, 200, 230), (230, 180, 70), (120, 210, 120), (220, 120, 180), (180, 160, 255), (240, 120, 90)]
    for i, row in enumerate(sector["traffic"]):
        line = [xy(p) for p in row["path"]]
        if len(line) >= 2:
            draw.line(line + [line[0]], fill=colors[i % len(colors)], width=2)
        sx, sy = xy(row["path"][0])
        draw.ellipse((sx - 4, sy - 4, sx + 4, sy + 4), fill=colors[i % len(colors)])
        draw.text((sx + 6, sy - 8), row.get("callsign", row["id"]), fill=(220, 220, 220))
    for row in sector["corridors"]:
        a, b = xy(row["entry"]), xy(row["gate"])
        draw.line((a, b), fill=(90, 240, 255), width=4)
        draw.ellipse((a[0] - 5, a[1] - 5, a[0] + 5, a[1] + 5), outline=(90, 240, 255))
        draw.ellipse((b[0] - 5, b[1] - 5, b[0] + 5, b[1] + 5), fill=(90, 240, 255))
    for station in stations:
        x, y = xy(station["pos"])
        draw.ellipse((x - 9, y - 9, x + 9, y + 9), fill=(240, 210, 90))
        draw.text((x + 12, y - 8), station["id"], fill=(250, 230, 160))
    try:
        font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 18)
    except Exception:
        font = ImageFont.load_default()
    draw.text((24, 16), "Driftline sector  gold stations  cyan docking corridors  coloured traffic lanes", fill=(230, 230, 230), font=font)
    return img


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    sector_overview().save(OUT / "driftline_sector_traffic_nav.png")
    print("wrote sector_traffic_nav")
    views = {
        "drift": [
            ("drift_hangar", np.array([8, 2.7, 32], np.float32), np.array([-12, 1.8, 46], np.float32)),
            ("drift_hangar_signs", np.array([-22, 2.8, -30], np.float32), np.array([-22, 4.2, -36.4], np.float32)),
            ("drift_concourse", np.array([0, 2.3, 70], np.float32), np.array([0, 1.5, 78], np.float32)),
            ("drift_concourse_signs", np.array([0, 2.4, 70], np.float32), np.array([0, 3.4, 77.2], np.float32)),
            ("drift_contracts", np.array([8.4, 2.2, 70.2], np.float32), np.array([12.2, 1.6, 72.4], np.float32)),
            ("drift_contracts_sign", np.array([10.2, 2.3, 70.0], np.float32), np.array([14.6, 3.2, 72.4], np.float32)),
            ("drift_cargo", np.array([-10, 2.6, 62], np.float32), np.array([-18, 2.2, 70], np.float32)),
            ("drift_lounge", np.array([23.5, 2.5, 63.5], np.float32), np.array([23.6, 1.7, 68.2], np.float32)),
            ("drift_airlock_scan", np.array([0, 1.7, 54.8], np.float32), np.array([0, 1.6, 51.2], np.float32)),
            ("drift_lounge_bar", np.array([30.4, 2.3, 68.6], np.float32), np.array([28.2, 1.5, 71.2], np.float32)),
            ("drift_holo", np.array([18.2, 2.4, 58.6], np.float32), np.array([20.4, 1.8, 61.6], np.float32)),
            ("drift_cargo_loader", np.array([-10.2, 1.9, 55.6], np.float32), np.array([-14.8, 0.8, 58.4], np.float32)),
        ],
        "ship": [
            ("ship_ramp", np.array([0, 1.7, 0.4], np.float32), np.array([0, 1.4, 8], np.float32)),
            ("ship_hold", np.array([0, 2.2, 7.0], np.float32), np.array([0, 1.6, 14.5], np.float32)),
            ("ship_helm", np.array([0, 2.2, 23.4], np.float32), np.array([0, 1.6, 28.4], np.float32)),
        ],
        "sluice": [
            ("sluice_dock", np.array([0, 2.3, -4], np.float32), np.array([0, 1.5, 18], np.float32)),
            ("sluice_dock_signs", np.array([0, 2.2, 14], np.float32), np.array([0, 3.2, 21.2], np.float32)),
            ("sluice_contracts", np.array([3.4, 2.1, 14.4], np.float32), np.array([6.2, 1.5, 16.2], np.float32)),
            ("sluice_scan", np.array([0, 1.7, -1.2], np.float32), np.array([0, 1.6, -4.4], np.float32)),
            ("sluice_lounge", np.array([12.6, 1.9, 16.8], np.float32), np.array([16.4, 1.1, 19.6], np.float32)),
        ],
        "cinder": [
            ("cinder_dock", np.array([0, 2.3, -4], np.float32), np.array([-4, 1.5, 16], np.float32)),
        ],
        "helix": [
            ("helix_dock", np.array([0, 2.3, -4], np.float32), np.array([2, 1.5, 18], np.float32)),
        ],
        "freeport": [
            ("freeport_dock", np.array([0, 2.3, -4], np.float32), np.array([0, 1.5, 18], np.float32)),
        ],
    }
    for name in ("drift", "sluice", "cinder", "helix", "freeport", "ship"):
        world = json.loads((MAPS / f"{name}.world.json").read_text())
        spec = json.loads((MAPS / f"{name}.json").read_text())
        floorplan(name, world, spec).save(OUT / f"driftline_{name}_floorplan.png")
        faces = faces_of(world) + prop_faces(spec, cargo_fill=1.0 if name == "ship" else 0.0)
        for label, eye, target in views.get(name, []):
            suffix = "_v3" if "sign" in label else ""
            render_view(faces, eye, target).save(OUT / f"driftline_{label}{suffix}.jpg", quality=88)
            print("wrote", label)
        if name == "ship":
            hold_eye = np.array([0, 2.5, 5.6], np.float32)
            hold_target = np.array([0, 1.5, 13.2], np.float32)
            door_eye = np.array([0, 1.9, 4.4], np.float32)
            door_target = np.array([0, 1.5, 10.4], np.float32)
            for fill, tag in ((0.0, "empty"), (0.5, "half"), (1.0, "full")):
                hold = faces_of(world) + prop_faces(spec, cargo_fill=fill, capacity=4)
                render_view(hold, hold_eye, hold_target).save(OUT / f"driftline_hold_{tag}_trade.jpg", quality=88)
                print("wrote", f"hold_{tag}_trade")
            full = faces_of(world) + prop_faces(spec, cargo_fill=1.0, capacity=4)
            render_view(full, door_eye, door_target).save(OUT / "driftline_hold_full_doorway.jpg", quality=88)
            print("wrote", "hold_full_doorway")


if __name__ == "__main__":
    main()
