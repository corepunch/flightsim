#!/usr/bin/env python3
"""Check the half-box experiment headlessly. Optionally write meshes and paint maps."""
import argparse
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
import json
from pathlib import Path
import runpy

from panel_car.box import car, edges, triangles
from panel_car.box_detail import Selection
from panel_car.box_paint import PAINTS, Paint, SIZE
from panel_car.layout import BodyStyle
from panel_car.vectors import cross, dot


def material(name):
    if name.startswith("trim."):
        return "windowTrim"
    if name.startswith("glass."):
        return "glass"
    if name == "floor" or name.startswith(("frontWell", "rearWell")):
        return "liner"
    return "body"


def export(vertices, faces, paint):
    """Keep polygon names and per-corner UVs. Reflect the same diagonals on both sides."""
    polygons = []
    for (name, side), indices in faces.items():
        if side < 0:
            continue
        points = [vertices[i] for i in indices]
        cuts = list(triangles(points))
        for sign in (1, -1):
            loop = faces[name, sign]
            n = len(loop)
            tris = cuts if sign > 0 else [(n-1-k, n-1-j, n-1-i) for i, j, k in cuts]
            face = dict(name=name, side=sign, material=material(name), vertices=loop, triangles=tris)
            if face["material"] == "body":
                face["uv"] = [paint.uv(name, vertices[i]) for i in loop]
            polygons.append(face)
    # Each material can be drawn separately while the topology stays welded.
    meshes = {}
    for i, face in enumerate(polygons):
        meshes.setdefault(face["material"], []).append(i)
    return dict(positions=vertices, polygons=polygons, meshes=meshes)


def check(mesh):
    points = mesh["positions"]
    counts = Counter()
    volume = 0
    assert set(mesh["meshes"]) == {"body", "glass", "windowTrim", "liner"}
    for face in mesh["polygons"]:
        loop = face["vertices"]
        assert len(face["triangles"]) == len(loop)-2
        assert ("uv" in face) == (face["material"] == "body")
        if "uv" in face:
            assert all(0 < u < 1 and 0 < v < 1 for u, v in face["uv"])
        for tri in face["triangles"]:
            if "uv" in face:
                (u, v), (x, y), (s, t) = (face["uv"][i] for i in tri)
                assert abs((x-u)*(t-v) - (y-v)*(s-u)) > 1e-12
            ids = [loop[i] for i in tri]
            counts.update(edges(ids))
            a, b, c = (points[i] for i in ids)
            volume += dot(a, cross(b, c))
    assert volume > 0 and len(points) == len(set(points))
    assert all(a != b and count == counts[b, a] == 1 for (a, b), count in counts.items())
    assert len(points) - len(counts)//2 + len(counts)//3 == 2

    # Glass borders only the trim or its mirrored half across the centre.
    neighbors = {edge: face["material"] for face in mesh["polygons"]
                 for edge in edges(face["vertices"])}
    for index in mesh["meshes"]["glass"]:
        for a, b in edges(mesh["polygons"][index]["vertices"]):
            center = points[a][0] == points[b][0] == 0
            assert neighbors[b, a] == ("glass" if center else "windowTrim")

    for face in mesh["polygons"]:
        name = face["name"]
        if face["side"] < 0 or len(face["vertices"]) != 4:
            continue
        a, b, c, d = (points[i] for i in face["vertices"])
        if name.startswith("trim.windshield.rim1."):
            assert 0 < a[1]-d[1] < .027
        if name.startswith("trim.windshield.rim3."):
            assert 0 < d[1]-a[1] < .016
        if name.startswith(("frontDoor.rim1.", "rearDoor.rim1.")):
            i, j, k, l = face["vertices"]
            assert neighbors[j, i] == "body" and neighbors[l, k] == "windowTrim"
            assert all(.006 < outer[1]-inner[1] < .05 for outer, inner in ((a, d), (b, c)))

    for end, sign in (("front", -1), ("rear", 1)):
        def reach(panel):
            return max(sign*points[i][2] for face in mesh["polygons"]
                       if face["name"].startswith(panel+".") for i in face["vertices"])
        assert reach(end+"Bumper") - reach(end) > .08

    # Check each crown against its own chord, including very short van decks.
    for panel in ("hood", "roof", "deck"):
        rows, shoulders = {}, {}
        for face in mesh["polygons"]:
            if face["name"].startswith(panel+".") and face["side"] == 1:
                row = int(face["name"].split(".")[1])
                indices = face["vertices"]
                if face["name"].endswith(".0"):
                    shoulders[row] = points[indices[0]][1]
                    shoulders[row+1] = points[indices[3]][1]
                for j, i in ((row, indices[1]), (row+1, indices[2])):
                    x, y, z = points[i]
                    if x == 0:
                        rows[j] = (z, y)
        assert len(rows) >= 3 and rows.keys() == shoulders.keys()
        assert all(y > shoulders[i] for i, (_, y) in rows.items())
        start, end = rows[0], rows[len(rows)-1]
        for j in range(1, len(rows)-1):
            z, y = rows[j]
            t = (z-start[0])/(end[0]-start[0])
            assert y > (1-t)*start[1] + t*end[1]
    return len(counts)//3


def prove(name, style, output):
    near = car(style)
    paint = Paint(style, *near)
    meshes = [export(*level, paint) for level in (near, car(style, distant=True))]
    counts = [check(mesh) for mesh in meshes]
    assert counts[1] < counts[0] <= 1500
    if output:
        folder = output/name
        folder.mkdir(parents=True, exist_ok=True)
    paint.bake_shading(meshes[0])
    assert paint.occlusion.getextrema()[0] < 255
    finishes, textures = {"procedural": []}, set()
    for rgb in PAINTS:
        image = paint.bake(rgb)
        assert image.size == (SIZE, SIZE)
        textures.add(image.tobytes())
        filename = f"procedural-{rgb}.png"
        finishes["procedural"].append(filename)
        if output:
            image.save(folder/filename)
    assert len(textures) == 16
    if output:
        data = dict(near=meshes[0], far=meshes[1], paints=finishes)
        (folder/"body.json").write_text(json.dumps(data, separators=(",", ":"))+"\n")
    return name, *counts, len(textures)


def check_modifiers():
    # A two-quad selection has no trim down its shared edge.
    a, b = (1, 0), (1, 1)
    pair = Selection([[(0, 0), a, b, (0, 1)], [a, (2, 0), (2, 1), b]])
    outline = pair.outer()
    assert len(outline.lines) == 6 and (a, b) not in outline.lines
    raised = list(outline.trim(.04).emboss(.01, .005))
    assert len(raised) == 30
    assert {z for face in raised for _, _, z in face} == {0, .01}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, help="Optional directory for experimental JSON and PNG files")
    args = parser.parse_args()
    lineup = runpy.run_path(str(Path(__file__).with_name("cook-panel-sedan.py")))["lineup"]
    check_modifiers()
    print("Body near far procedural")
    profiles = [("harbor-panel-sedan", BodyStyle()), *lineup()]
    with ProcessPoolExecutor(max_workers=3) as pool:
        jobs = [pool.submit(prove, name, style, args.output) for name, style in profiles]
        for job in jobs:
            print(*job.result())
