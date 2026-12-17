#!/usr/bin/env python3
"""Check the half-box experiment headlessly. Optionally write meshes and paint maps."""
import argparse
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
import json
from pathlib import Path
import runpy

from PIL import ImageChops

from panel_car.box import car, edges, triangles
from panel_car.box_cabin import Cabin
from panel_car.box_detail import Selection
from panel_car.box_paint import PAINTS, Paint, SIZE, TILES
from panel_car.layout import BodyStyle
from panel_car.vectors import cross, dot


def mesh_group(name):
    if name.startswith("molding."):
        return "molding"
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
    meshes = {}
    for (name, side), indices in faces.items():
        if side < 0:
            continue
        points = [vertices[i] for i in indices]
        cuts = list(triangles(points))
        group = mesh_group(name)
        # Keep the seals independently selectable while sharing the rub strip material.
        material = "molding" if group == "windowTrim" else group
        for sign in (1, -1):
            loop = faces[name, sign]
            n = len(loop)
            tris = cuts if sign > 0 else [(n-1-k, n-1-j, n-1-i) for i, j, k in cuts]
            face = dict(name=name, side=sign, material=material, vertices=loop, triangles=tris)
            if face["material"] == "body":
                face["uv"] = [paint.uv(name, vertices[i]) for i in loop]
            meshes.setdefault(group, []).append(len(polygons))
            polygons.append(face)
    return dict(positions=vertices, polygons=polygons, meshes=meshes)


def check(mesh, distant):
    points = mesh["positions"]
    counts = Counter()
    volume = 0
    assert set(mesh["meshes"]) == {"body", "glass", "windowTrim", "liner", "molding"}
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

    for group in ("windowTrim", "molding"):
        assert all(mesh["polygons"][i]["material"] == "molding" for i in mesh["meshes"][group])
    # Interior edges of a curved pane join its own cells. Only the seal
    # may border the outside of a pane.
    neighbors = {edge: group for group, indices in mesh["meshes"].items() for i in indices
                 for edge in edges(mesh["polygons"][i]["vertices"])}
    for index in mesh["meshes"]["glass"]:
        for a, b in edges(mesh["polygons"][index]["vertices"]):
            if points[a][0] == points[b][0] == 0:
                assert neighbors[b, a] == "glass"
            else:
                assert neighbors[b, a] in ("glass", "windowTrim")

    posts = [f for f in mesh["polygons"] if f["name"] in ("aPillar", "rearPillar")]
    assert Counter(f["name"] for f in posts) == {"aPillar": 2, "rearPillar": 2}
    for post in posts:
        assert post["material"] == "body"
        a, b, c, d = post["vertices"]
        assert "windowTrim" in (neighbors[b, a], neighbors[d, c])
        assert min(abs(points[i][0]-points[j][0]) for i, j in ((a, d), (b, c))) > .075

    # Check the painted side of the rear post at both sill and roof height.
    side = {f["name"]: f["vertices"] for f in mesh["polygons"] if f["side"] == 1}
    for i, minimum in enumerate((.20, .14)):
        assert points[side["rearPillar"][i]][2] - points[side["pillar"][i]][2] > minimum

    # The centre of each pane projects beyond both the jambs and the
    # straight chord from its sill to its header.
    for pane, sign in (("windshield", -1), ("backlight", 1)):
        cells = [f for f in mesh["polygons"] if f["name"].startswith("glass."+pane+".")]
        vertices = {points[i] for face in cells for i in face["vertices"]}
        bottom, mid, top = sorted((y, z) for x, y, z in vertices if x == 0)
        t = (mid[0]-bottom[0])/(top[0]-bottom[0])
        assert sign*(mid[1] - ((1-t)*bottom[1] + t*top[1])) > .025
        middle = {points[i] for f in cells if f["name"].split(".")[2] == "0"
                  for i in f["vertices"][2:]}
        assert sign*mid[1] - min(sign*z for _, _, z in middle) > .05

    strips = [mesh["polygons"][i] for i in mesh["meshes"]["molding"]]
    heights = [(min(points[i][1] for i in f["vertices"]),
                max(points[i][1] for i in f["vertices"])) for f in strips]
    assert len(set(heights)) == 1
    assert sum(f["name"].startswith("molding.side.") for f in strips) == 6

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
    # Ignore extra pillar cuts. The near rear post uses a crown station.
    inner = side["aPillar"][:2]
    if distant:
        inner += side["rearPillar"][2:]
    for panel in ("hood", "roof", "deck"):
        rows, shoulders = {}, {}
        for face in mesh["polygons"]:
            if face["name"].startswith(panel+".") and face["side"] == 1:
                row = int(face["name"].split(".")[1])
                indices = [i for i in face["vertices"] if i not in inner]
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
    if style.body == "jeep":
        floor = paint.bounds["side"][2]
        assert floor > .27 and paint.belt-floor > .88
    # Amber lenses belong on the side. The grille and beams stay cool or neutral.
    red, green, _ = paint.lamps[0].split()
    assert ImageChops.subtract(red, green).getextrema()[1] < 16
    meshes = [export(*level, paint) for level in (near, car(style, distant=True))]
    counts = [check(mesh, distant) for distant, mesh in zip((False, True), meshes)]
    cabin_counts = []
    for distant, mesh in zip((False, True), meshes):
        front = [mesh["positions"][i][0] for face in mesh["polygons"]
                 if face["name"].startswith("front.") for i in face["vertices"]]
        assert max(front)-min(front) > .99*style.width
        parts = list(Cabin(style, distant).parts.values())
        assert {p["material"] for p in parts} == {"rubber", "interior"}
        for part in parts:
            assert len(part["normals"]) == len(part["positions"])
            assert 3*len(part["uvs"]) == 2*len(part["positions"])
            assert 0 <= min(part["indices"]) <= max(part["indices"]) < len(part["positions"])//3
        mesh["cabin"] = parts
        cabin_counts.append(sum(len(p["indices"])//3 for p in parts))
    assert 0 < cabin_counts[1] < cabin_counts[0]
    assert counts[1] < counts[0] <= 1500
    if output:
        folder = output/name
        folder.mkdir(parents=True, exist_ok=True)
    paint.bake_shading(meshes[0])
    assert paint.occlusion.getextrema()[0] < 255
    for tile in ("side", "top"):
        shadow, highlight = paint.panel_shading.crop(TILES[tile]).getextrema()
        assert 96 <= shadow < 128 < highlight <= 160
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
        data = dict(near=meshes[0], far=meshes[1], paints=finishes, materials={
            "glass": dict(color="#4A7290", opacity=.32, doubleSided=True),
            "molding": dict(color="#242429"),
            "interior": dict(texture="Shared/upholstery.jpg", doubleSided=True),
            "rubber": dict(color="#27282D", doubleSided=True),
        })
        (folder/"body.json").write_text(json.dumps(data, separators=(",", ":"))+"\n")
    return name, *counts, *cabin_counts, len(textures)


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
    print("Profile body-near body-far cabin-near cabin-far procedural")
    profiles = [("harbor-panel-sedan", BodyStyle()), *lineup()]
    with ProcessPoolExecutor(max_workers=3) as pool:
        jobs = [pool.submit(prove, name, style, args.output) for name, style in profiles]
        for job in jobs:
            print(*job.result())
