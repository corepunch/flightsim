#!/usr/bin/env python3
"""Bake IGN BD TOPO building footprints into the Dordogne terrain scene.

Requires Pillow and Shapely 2.1 or later. Input coordinates must match map.json.
"""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import urlopen

from PIL import Image
from shapely import constrained_delaunay_triangles, make_valid, orient_polygons
from shapely.geometry import Polygon, box, shape

MAP = Path(__file__).resolve().parents[1] / "Terrain/Map01"
MATERIALS = {
    "stone": (0.53, 0.47, 0.37),
    "plaster": (0.65, 0.59, 0.47),
    "terrain_roof": (1.0, 1.0, 1.0),
}


def buildings(metadata, source):
    if source:
        data = json.loads(source.read_text())
    else:
        crs = metadata["crs"]
        query = urlencode({
            "service": "WFS", "version": "2.0.0", "request": "GetFeature",
            "typeNames": "BDTOPO_V3:batiment", "srsName": crs,
            "bbox": ",".join([*map(str, metadata["bounds"]), crs]),
            "outputFormat": "application/json",
        })
        with urlopen(f"https://data.geopf.fr/wfs?{query}", timeout=60) as response:
            data = json.load(response)
    features = data["features"]
    if not features or data.get("numberMatched", len(features)) != len(features):
        raise ValueError("BD TOPO returned an empty or incomplete feature collection")
    return sorted(features, key=lambda feature: feature["properties"]["cleabs"])


class Ground:
    def __init__(self, metadata):
        self.width = metadata["sideMetres"]
        self.cells = round(self.width / metadata["elevationSampleSpacingMetres"])
        self.unit = metadata["heightUnit"]
        self.offset = metadata["heightOffsetMetres"]
        with Image.open(MAP / metadata["heightmap"]) as image:
            self.samples = list(image.getdata())
            self.side = image.width
            self.step = (self.side - 1) // self.cells

    def height(self, x, z):
        # Match the grid and triangle diagonal used by CentralGround.
        u, v = [(coord / self.width + 0.5) * self.cells for coord in (x, z)]
        col, row = [max(0, min(self.cells - 1, math.floor(p))) for p in (u, v)]
        a = (row * self.side + col) * self.step
        b, c = a + self.step, a + self.side * self.step
        d = c + self.step
        s, t = u - col, v - row
        h = self.samples
        value = (h[a] * (1-s-t) + h[b]*s + h[c]*t if s+t <= 1
                 else h[d]*(s+t-1) + h[b]*(1-t) + h[c]*(1-s))
        return self.offset + self.unit * value


class Mesh:
    def __init__(self):
        self.vertices = {}
        self.faces = defaultdict(list)

    def face(self, material, points):
        indices = tuple(self.vertices.setdefault(tuple(round(v, 3) for v in point), len(self.vertices)+1)
                        for point in points)
        if len(set(indices)) == len(indices):
            self.faces[material].append(indices)

    def write(self, directory, width):
        roof_vertices = sorted({index for face in self.faces["terrain_roof"] for index in face})
        texcoords = {index: uv for uv, index in enumerate(roof_vertices, start=1)}
        with (directory / "buildings.obj").open("w") as obj:
            obj.write("mtllib buildings.mtl\no Buildings\ns off\n")
            for point in self.vertices:
                obj.write("v %.3f %.3f %.3f\n" % point)
            for (x, _, z), index in self.vertices.items():
                if index in texcoords:
                    # OBJ addresses V from the bottom of the image.
                    obj.write(f"vt {x / width + 0.5:.8f} {0.5 - z / width:.8f}\n")
            for material, faces in sorted(self.faces.items()):
                obj.write(f"usemtl {material}\n")
                for face in faces:
                    corners = (f"{index}/{texcoords[index]}" for index in face) if material == "terrain_roof" else map(str, face)
                    obj.write("f " + " ".join(corners) + "\n")
        with (directory / "buildings.mtl").open("w") as mtl:
            for name, rgb in MATERIALS.items():
                mtl.write(f"newmtl {name}\nKd %.3f %.3f %.3f\nillum 1\n" % rgb)


def polygons(geometry):
    if isinstance(geometry, Polygon):
        if not geometry.is_empty:
            yield geometry
    elif hasattr(geometry, "geoms"):
        for member in geometry.geoms:
            yield from polygons(member)


def add_building(mesh, ground, footprint, properties, world):
    # Favor measured gutter height. Ground samples keep walls seated on the
    # rendered terrain even when the terrain grid smooths a steep village.
    measured = properties.get("hauteur")
    height = measured if measured and measured > 0 else (properties.get("nombre_d_etages") or 2) * 2.7
    ground_points = [ground.height(*world(*point[:2])) for point in footprint.exterior.coords]
    roof_y = max(min(ground_points) + height, max(ground_points) + 1.5)
    wall = "plaster" if properties.get("materiaux_des_murs") in ("30", "40") else "stone"

    def roof_point(x, y, *_):
        u, v = world(x, y)
        return u, roof_y, v

    def foot(point):
        x, _, z = point
        return x, ground.height(x, z) - 0.5, z

    footprint = orient_polygons(footprint)
    for triangle in constrained_delaunay_triangles(footprint).geoms:
        ring = orient_polygons(triangle).exterior.coords
        mesh.face("terrain_roof", [roof_point(*point) for point in ring[:-1]])
    for boundary in (footprint.exterior, *footprint.interiors):
        for p, q in zip(boundary.coords, boundary.coords[1:]):
            a, b = roof_point(*p), roof_point(*q)
            c, d = foot(a), foot(b)
            mesh.face(wall, (a, c, b))
            mesh.face(wall, (b, c, d))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--geojson", type=Path, help="Reuse a saved WFS response")
    args = parser.parse_args()
    metadata = json.loads((MAP / "map.json").read_text())
    west, south, east, north = metadata["bounds"]
    ground = Ground(metadata)
    extent = box(west, south, east, north)

    def world(x, y):
        return ((x-west)/(east-west)-0.5)*ground.width, (0.5-(y-south)/(north-south))*ground.width

    mesh = Mesh()
    count = 0
    for feature in buildings(metadata, args.geojson):
        properties = feature["properties"]
        footprint = make_valid(shape(feature["geometry"]))
        for polygon in polygons(footprint.intersection(extent)):
            if polygon.area < 1:
                continue
            add_building(mesh, ground, polygon, properties, world)
            count += 1
    if not count:
        raise ValueError("No building footprints intersect the map")
    mesh.write(MAP, ground.width)
    print(f"{count} building footprints, {sum(map(len, mesh.faces.values()))} triangles")


if __name__ == "__main__":
    main()
