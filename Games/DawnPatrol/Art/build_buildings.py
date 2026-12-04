#!/usr/bin/env python3
"""Bake IGN BD TOPO building footprints into the Dordogne terrain scene.

Requires Pillow and Shapely 2.1 or later. Input coordinates must match map.json.
"""
import argparse
from collections import defaultdict
from dataclasses import dataclass
import json
import math
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import urlopen
from zlib import crc32

from PIL import Image, ImageDraw
from shapely import constrained_delaunay_triangles, make_valid, orient_polygons
from shapely.geometry import LineString, Polygon, box, shape
from shapely.ops import split

MAP = Path(__file__).resolve().parents[1] / "Terrain/Map01"
STONE_COLORS = (
    (208, 192, 162), (188, 171, 146), (213, 203, 181), (184, 181, 169),
    (201, 170, 131), (173, 155, 132), (189, 164, 151), (177, 175, 150),
)
PLASTER_COLORS = (
    (226, 216, 193), (213, 193, 159), (215, 183, 124), (205, 159, 119),
    (199, 157, 145), (181, 144, 130), (185, 193, 167), (178, 188, 186),
)
FACADE_COLORS = STONE_COLORS + PLASTER_COLORS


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
        self.texcoords = {}
        self.normals = {}
        self.faces = defaultdict(list)

    def face(self, material, points, uv):
        a, b, c = corners = [tuple(round(v, 3) for v in point) for point in points]
        ux, uy, uz = (q - p for p, q in zip(a, b))
        vx, vy, vz = (q - p for p, q in zip(a, c))
        normal = (uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx)
        length = math.hypot(*normal)
        if not length:
            return
        # Use face normals to keep the gable ridge and wall corners sharp.
        key = tuple(round(v / length, 6) for v in normal)
        normal_index = self.normals.setdefault(key, len(self.normals) + 1)
        indices = (self.vertices.setdefault(point, len(self.vertices) + 1) for point in corners)
        texcoords = (self.texcoords.setdefault(tuple(round(v, 8) for v in point), len(self.texcoords) + 1) for point in uv)
        self.faces[material].append((tuple(zip(indices, texcoords)), normal_index))

    def write(self, directory):
        with (directory / "buildings.obj").open("w") as obj:
            obj.write("mtllib buildings.mtl\no Buildings\ns off\n")
            for point in self.vertices:
                obj.write("v %.3f %.3f %.3f\n" % point)
            for uv in self.texcoords:
                obj.write("vt %.8f %.8f\n" % uv)
            for normal in self.normals:
                obj.write("vn %.6f %.6f %.6f\n" % normal)
            for material, faces in sorted(self.faces.items()):
                obj.write(f"usemtl {material}\n")
                for face, normal in faces:
                    corners = (f"{index}/{uv}/{normal}" for index, uv in face)
                    obj.write("f " + " ".join(corners) + "\n")
        with (directory / "buildings.mtl").open("w") as mtl:
            for name in sorted(self.faces):
                mtl.write(f"newmtl {name}\nKd 1 1 1\nillum 1\n")


def polygons(geometry):
    if isinstance(geometry, Polygon):
        if not geometry.is_empty:
            yield geometry
    elif hasattr(geometry, "geoms"):
        for member in geometry.geoms:
            yield from polygons(member)


@dataclass(frozen=True)
class Gable:
    center: tuple[float, float]
    normal: tuple[float, float]
    half_span: float
    rise: float

    def offset(self, point):
        x, y = point[:2]
        return (x - self.center[0]) * self.normal[0] + (y - self.center[1]) * self.normal[1]

    def roof_height(self, point):
        return self.rise * max(0, 1 - abs(self.offset(point)) / self.half_span)

    def split_edge(self, start, end):
        a, b = self.offset(start), self.offset(end)
        if a * b < 0:
            t = a / (a - b)
            return (start, tuple(p + (q - p) * t for p, q in zip(start, end)), end)
        return (start, end)


def gable_roof(footprint, properties, world):
    if properties.get("construction_legere") or properties.get("nature") != "Indifférenciée":
        return None
    usage = properties.get("usage_1")
    if usage not in ("Résidentiel", "Annexe", "Indifférencié"):
        return None
    rectangle = footprint.minimum_rotated_rectangle
    a, b, c = rectangle.exterior.coords[:3]
    ab, bc = math.dist(a, b), math.dist(b, c)
    start, end = (a, b) if ab >= bc else (b, c)
    span = min(math.dist(world(*a), world(*b)), math.dist(world(*b), world(*c)))
    if span < 2 or (usage != "Résidentiel" and span > 18):
        return None
    length = max(ab, bc)
    direction = tuple((q - p) / length for p, q in zip(start, end))
    center = tuple((p + q) * 0.5 for p, q in zip(a, c))
    half_span = min(ab, bc) * 0.5
    # Where IGN records a roof top above the measured gutter, use that rise.
    # Otherwise infer a 35-degree pitch from the cross-section of the house.
    top = properties.get("altitude_maximale_toit")
    ground = properties.get("altitude_minimale_sol")
    gutter = properties.get("hauteur")
    measured_rise = top - ground - gutter if None not in (top, ground, gutter) else 0
    rise = measured_rise if 0.20 * span <= measured_rise <= 0.60 * span else 0.35 * span
    ridge = LineString([
        tuple(value + side * along * length for value, along in zip(center, direction))
        for side in (-1, 1)
    ])
    facets = list(polygons(split(footprint, ridge)))
    if len(facets) < 2:
        return None
    return Gable(center, (-direction[1], direction[0]), half_span, rise), facets


def add_building(mesh, ground, footprint, properties, world):
    # Favor measured gutter height. Ground samples keep walls seated on the
    # rendered terrain even when the terrain grid smooths a steep village.
    measured = properties.get("hauteur")
    height = measured if measured and measured > 0 else (properties.get("nombre_d_etages") or 2) * 2.7
    ground_points = [ground.height(*world(*point[:2])) for point in footprint.exterior.coords]
    roof_y = max(min(ground_points) + height, max(ground_points) + 1.5)
    plaster = properties.get("materiaux_des_murs") in ("30", "40")
    palette = PLASTER_COLORS if plaster else STONE_COLORS
    color = crc32(properties["cleabs"].encode()) % len(palette)
    wall = f"wall_{color + (len(STONE_COLORS) if plaster else 0):02}"
    footprint = orient_polygons(footprint)
    roof = gable_roof(footprint, properties, world)
    gable, facets = roof if roof else (None, [footprint])

    def roof_point(point):
        u, v = world(*point[:2])
        return u, roof_y + (gable.roof_height(point) if gable else 0), v

    def foot(point):
        x, _, z = point
        return x, ground.height(x, z) - 0.5, z

    for facet in facets:
        for triangle in constrained_delaunay_triangles(facet).geoms:
            ring = orient_polygons(triangle).exterior.coords
            points = [roof_point(point) for point in ring[:-1]]
            # OBJ addresses V from the bottom of the image.
            mesh.face("terrain_roof", points, [(x / ground.width + 0.5, 0.5 - z / ground.width) for x, _, z in points])
    wall_datum = min(ground_points)
    for boundary in (footprint.exterior, *footprint.interiors):
        for p, q in zip(boundary.coords, boundary.coords[1:]):
            edge = gable.split_edge(p, q) if gable else (p, q)
            start_xz = world(*p[:2])
            wall_length = math.dist(start_xz, world(*q[:2]))
            # Keep window spacing in metres and the same UV phase across a split gable wall.
            def wall_uv(point):
                x, y, z = point
                u = (math.dist(start_xz, (x, z)) - wall_length * 0.5) / 6.0 + 0.5
                return u, (y - wall_datum) / 2.8
            for start, end in zip(edge, edge[1:]):
                a, b = roof_point(start), roof_point(end)
                c, d = foot(a), foot(b)
                for face in ((a, c, b), (b, c, d)):
                    mesh.face(wall, face, [wall_uv(point) for point in face])
    return gable is not None


def facade_texture(index, base):
    image = Image.new("RGB", (16, 16), base)
    draw = ImageDraw.Draw(image)
    if index < len(STONE_COLORS):
        joint = tuple(channel - 12 for channel in base)
        for row in range(0, 16, 4):
            draw.line((0, row, 15, row), fill=joint)
            for x in range(row % 8, 16, 8):
                draw.line((x, row, x, row + 3), fill=joint)
    frame = tuple(round(channel * 0.71) for channel in base)
    glass = tuple(round(channel * 0.48 + 14) for channel in base)
    draw.rectangle((6, 4, 9, 10), fill=frame)
    draw.rectangle((6, 5, 9, 9), fill=glass)
    return image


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
    gables = 0
    for feature in buildings(metadata, args.geojson):
        properties = feature["properties"]
        footprint = make_valid(shape(feature["geometry"]))
        for polygon in polygons(footprint.intersection(extent)):
            if polygon.area < 1:
                continue
            gables += add_building(mesh, ground, polygon, properties, world)
            count += 1
    if not count:
        raise ValueError("No building footprints intersect the map")
    mesh.write(MAP)
    for index, color in enumerate(FACADE_COLORS):
        facade_texture(index, color).save(MAP / f"wall_{index:02}.png", optimize=True)
    print(f"{count} building footprints, {gables} gable roofs, {sum(map(len, mesh.faces.values()))} triangles")


if __name__ == "__main__":
    main()
