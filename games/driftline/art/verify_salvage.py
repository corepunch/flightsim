#!/usr/bin/env python3
"""Render the Cinder Drift asteroid belt and derelict wreck salvage field."""
from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

GAME = Path(__file__).resolve().parent.parent
KESTREL = GAME.parent / "kestrel-frontier"
OUT = Path("/opt/cursor/artifacts")
MODELS = KESTREL / "models" / "capital"


def load_obj(path, color):
    verts, faces = [], []
    tex = np.full((4, 4, 3), color, np.float32)
    for line in path.read_text(errors="ignore").splitlines():
        if line.startswith("v "):
            verts.append(np.array([float(x) for x in line.split()[1:4]], np.float32))
        elif line.startswith("f "):
            corners = [verts[int(token.split("/")[0]) - 1] for token in line.split()[1:]]
            if len(corners) >= 3:
                uvs = [np.array([0, 0], np.float32)] * len(corners)
                faces.append((corners, uvs, tex, path.stem))
    return faces


def place(faces, pos, scale=1.0):
    origin = np.array(pos, np.float32)
    placed = []
    for pts, uvs, tex, material in faces:
        placed.append(([p * scale + origin for p in pts], uvs, tex, material))
    return placed


def camera_basis(eye, target):
    forward = target - eye
    forward = forward / np.linalg.norm(forward)
    up = np.array([0, 1, 0], np.float32)
    right = np.cross(forward, up)
    right = right / np.linalg.norm(right)
    up = np.cross(right, forward)
    return right, up, forward


def clip_near(pts, uvs, eye, forward, near=0.4):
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


def render_view(faces, eye, target, size=(960, 540), fov=62):
    img = np.zeros((size[1], size[0], 3), np.float32)
    img[:] = (6, 8, 16)
    depth = np.full((size[1], size[0]), 1e9, np.float32)
    right, up, forward = camera_basis(eye, target)
    f = 1 / math.tan(math.radians(fov) / 2)
    aspect = size[0] / size[1]
    light = np.array([0.35, 0.8, 0.45], np.float32)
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
        proj = []
        skip = False
        for p in pts:
            rel = p - eye
            x, y, z = float(np.dot(rel, right)), float(np.dot(rel, up)), float(np.dot(rel, forward))
            if z < 0.4:
                skip = True
                break
            sx = (x * f / aspect / z * 0.5 + 0.5) * size[0]
            sy = (0.5 - y * f / z * 0.5) * size[1]
            proj.append((sx, sy, z))
        if skip:
            continue
        shade = 0.42 + 0.58 * max(0.0, float(np.dot(normal, light)))
        color = tex[0, 0] * shade
        for i in range(1, len(proj) - 1):
            tri = [proj[0], proj[i], proj[i + 1]]
            minx = max(0, int(min(p[0] for p in tri)))
            maxx = min(size[0] - 1, int(max(p[0] for p in tri)))
            miny = max(0, int(min(p[1] for p in tri)))
            maxy = min(size[1] - 1, int(max(p[1] for p in tri)))
            if minx > maxx or miny > maxy:
                continue
            ax, ay, az = tri[0]
            bx, by, bz = tri[1]
            cx, cy, cz = tri[2]
            denom = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
            if abs(denom) < 1e-5:
                continue
            for y in range(miny, maxy + 1):
                for x in range(minx, maxx + 1):
                    w1 = ((by - cy) * (x - cx) + (cx - bx) * (y - cy)) / denom
                    w2 = ((cy - ay) * (x - cx) + (ax - cx) * (y - cy)) / denom
                    w3 = 1 - w1 - w2
                    if w1 < 0 or w2 < 0 or w3 < 0:
                        continue
                    z = w1 * az + w2 * bz + w3 * cz
                    if z >= depth[y, x]:
                        continue
                    depth[y, x] = z
                    img[y, x] = color
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))


def belt_rocks(sector):
    field = sector["asteroids"]
    center = np.array(field["center"], np.float32)
    radius = float(field["radius"])
    seed = int(field["seed"])
    rocks = []
    for i in range(int(field["count"])):
        seed = (seed * 1664525 + 1013904223) & 0xFFFFFFFF
        u = (seed & 0xFFFF) / 65535.0
        seed = (seed * 1664525 + 1013904223) & 0xFFFFFFFF
        v = (seed & 0xFFFF) / 65535.0
        seed = (seed * 1664525 + 1013904223) & 0xFFFFFFFF
        w = (seed & 0xFFFF) / 65535.0
        pos = center + np.array([(u * 2 - 1) * radius, (v * 2 - 1) * radius * 0.35, (w * 2 - 1) * radius], np.float32)
        rocks.append((f"Asteroid{'ABC'[i % 3]}", pos, 0.55 + (i % 5) * 0.08))
    return rocks


def main():
    sector = json.loads((GAME / "data/sector.json").read_text())
    cache = {
        "AsteroidA": load_obj(MODELS / "AsteroidA.obj", (118, 104, 88)),
        "AsteroidB": load_obj(MODELS / "AsteroidB.obj", (132, 112, 90)),
        "AsteroidC": load_obj(MODELS / "AsteroidC.obj", (108, 98, 86)),
        "Freighter": load_obj(MODELS / "Freighter.obj", (92, 86, 78)),
    }
    faces = []
    for name, pos, scale in belt_rocks(sector):
        faces.extend(place(cache[name], pos, scale))
    wreck = next(row for row in sector["landmarks"] if row["id"] == "wreck")
    faces.extend(place(cache["Freighter"], wreck["pos"], 1.0))
    beacon = np.array(wreck["pos"], np.float32) + np.array([0, 10, 0], np.float32)
    canister_tex = np.full((4, 4, 3), (70, 220, 200), np.float32)
    for row in sector["salvage"]["canisters"]:
        pos = np.array(wreck["pos"], np.float32) + np.array(row["offset"], np.float32)
        box = [
            pos + np.array([-3.2, -2.4, -3.2], np.float32),
            pos + np.array([3.2, -2.4, -3.2], np.float32),
            pos + np.array([3.2, 2.4, -3.2], np.float32),
            pos + np.array([-3.2, 2.4, -3.2], np.float32),
            pos + np.array([-3.2, -2.4, 3.2], np.float32),
            pos + np.array([3.2, -2.4, 3.2], np.float32),
            pos + np.array([3.2, 2.4, 3.2], np.float32),
            pos + np.array([-3.2, 2.4, 3.2], np.float32),
        ]
        quads = [(0, 1, 2, 3), (5, 4, 7, 6), (4, 0, 3, 7), (1, 5, 6, 2), (3, 2, 6, 7), (4, 5, 1, 0)]
        for a, b, c, d in quads:
            faces.append(([box[a], box[b], box[c], box[d]], [np.zeros(2, np.float32)] * 4, canister_tex, "can"))
    eye = np.array(wreck["pos"], np.float32) + np.array([90, 38, 120], np.float32)
    target = np.array(wreck["pos"], np.float32)
    image = render_view(faces, eye, target)
    draw = ImageDraw.Draw(image)
    # Distress beacon marker in screen space.
    right, up, forward = camera_basis(eye, target)
    rel = beacon - eye
    z = float(np.dot(rel, forward))
    if z > 0.4:
        f = 1 / math.tan(math.radians(62) / 2)
        sx = (float(np.dot(rel, right)) * f / (960 / 540) / z * 0.5 + 0.5) * 960
        sy = (0.5 - float(np.dot(rel, up)) * f / z * 0.5) * 540
        draw.ellipse((sx - 7, sy - 7, sx + 7, sy + 7), fill=(255, 168, 48))
    draw.rectangle((16, 16, 430, 58), fill=(8, 10, 18))
    draw.text((24, 24), "Cinder Drift  /  Derelict Wreck", fill=(235, 220, 190))
    OUT.mkdir(parents=True, exist_ok=True)
    path = OUT / "driftline_cinder_drift_wreck.jpg"
    image.save(path, quality=90)
    print(path)


if __name__ == "__main__":
    main()
