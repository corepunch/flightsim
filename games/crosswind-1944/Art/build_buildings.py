#!/usr/bin/env python3
"""Prepare IGN BD TOPO building footprints for runtime extrusion.

Requires Shapely 2.1 or later. Input coordinates must match map.json.
"""
import argparse
from dataclasses import dataclass
import json
import math
from pathlib import Path
from tempfile import NamedTemporaryFile
from urllib.parse import urlencode
from urllib.request import urlopen
from zlib import crc32

from shapely import STRtree, constrained_delaunay_triangles, force_2d, make_valid, orient_polygons
from shapely.affinity import affine_transform
from shapely.geometry import LineString, Point, Polygon, box, shape
from shapely.ops import nearest_points, split

MAP = Path(__file__).resolve().parents[1] / "Terrain/Dordogne"
STONE_COLORS = (
    (208, 192, 162), (188, 171, 146), (213, 203, 181), (184, 181, 169),
    (201, 170, 131), (173, 155, 132), (189, 164, 151), (177, 175, 150),
)
PLASTER_COLORS = (
    (226, 216, 193), (213, 193, 159), (215, 183, 124), (205, 159, 119),
    (199, 157, 145), (181, 144, 130), (185, 193, 167), (178, 188, 186),
)
FACADE_COLORS = STONE_COLORS + PLASTER_COLORS


def ign_features(metadata, source, layer, bounds):
    features = []
    crs = metadata["crs"]
    params = {
        "service": "WFS", "version": "2.0.0", "request": "GetFeature",
        "typeNames": f"BDTOPO_V3:{layer}", "srsName": crs,
        "bbox": ",".join([*map(str, bounds), crs]),
        "outputFormat": "application/json",
    }
    if source:
        data = json.loads(source.read_text())
        features = data["features"]
    else:
        # A town can have more features than a single WFS response can return.
        while True:
            query = urlencode(dict(params, count=1000, startIndex=len(features), sortBy="cleabs"))
            with urlopen(f"https://data.geopf.fr/wfs?{query}", timeout=60) as response:
                data = json.load(response)
            page = data["features"]
            features.extend(page)
            if not page or len(features) >= data["numberMatched"]:
                break
    keys = {feature["properties"]["cleabs"] for feature in features}
    if not features or len(keys) != len(features) or data.get("numberMatched", len(features)) != len(features):
        raise ValueError("BD TOPO returned an empty or incomplete feature collection")
    return sorted(features, key=lambda feature: feature["properties"]["cleabs"])


def polygons(geometry):
    if isinstance(geometry, Polygon):
        if not geometry.is_empty:
            yield geometry
    elif hasattr(geometry, "geoms"):
        for member in geometry.geoms:
            yield from polygons(member)


def street_front(footprint, roads):
    outline = footprint.exterior.coords
    edges = [(p, q) for p, q in zip(outline, outline[1:]) if math.dist(p, q) >= 3.4]
    if not edges:
        return None
    longest = max(edges, key=lambda edge: math.dist(*edge))
    threshold = 0.98 * math.dist(*longest)
    best = None
    for p, q in edges:
        length = math.dist(p, q)
        if length < threshold:
            continue
        dx, dz = q[0] - p[0], q[1] - p[1]
        midpoint = Point(p[0] + dx * 0.5, p[1] + dz * 0.5)
        index = roads.nearest(midpoint)
        if index is None:
            break
        road = nearest_points(midpoint, roads.geometries[index])[1]
        distance = midpoint.distance(road)
        # The exterior runs clockwise in XZ, so the road is outside on its left.
        facing = ((road.y - midpoint.y) * dx - (road.x - midpoint.x) * dz) / (max(distance, 0.01) * length)
        if distance > 65 or facing < 0.25:
            continue
        score = distance + 8 * (1 - facing) + 25 / length
        if best is None or score < best[0]:
            best = (score, (p, q))
    return best[1] if best else longest


@dataclass(frozen=True)
class Gable:
    center: tuple[float, float]
    normal: tuple[float, float]
    half_span: float
    rise: float

    def offset(self, point):
        x, y = point[:2]
        return (x - self.center[0]) * self.normal[0] + (y - self.center[1]) * self.normal[1]

    def split_edge(self, start, end):
        a, b = self.offset(start), self.offset(end)
        if a * b < 0:
            t = a / (a - b)
            return (start, tuple(p + (q - p) * t for p, q in zip(start, end)), end)
        return (start, end)


def gable_roof(footprint, properties):
    if properties.get("construction_legere") or properties.get("nature") != "Indifférenciée":
        return None
    usage = properties.get("usage_1")
    if usage not in ("Résidentiel", "Annexe", "Indifférencié"):
        return None
    rectangle = footprint.minimum_rotated_rectangle
    a, b, c = rectangle.exterior.coords[:3]
    ab, bc = math.dist(a, b), math.dist(b, c)
    start, end = (a, b) if ab >= bc else (b, c)
    span = min(ab, bc)
    if span < 2 or (usage != "Résidentiel" and span > 18):
        return None
    length = max(ab, bc)
    direction = tuple((q - p) / length for p, q in zip(start, end))
    center = tuple((p + q) * 0.5 for p, q in zip(a, c))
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
    return Gable(center, (-direction[1], direction[0]), span * 0.5, rise), facets


def building_plan(footprint, properties, world, roads):
    footprint = orient_polygons(footprint)
    # Flipping north into -Z makes the exterior clockwise in the XZ plane,
    # which gives upward-facing roof triangles in SceneKit.
    outline = [world(*p) for p in footprint.exterior.coords]
    holes = [[world(*p) for p in ring.coords] for ring in footprint.interiors]
    footprint = Polygon(outline, holes)
    front = street_front(footprint, roads)
    roof = gable_roof(footprint, properties)
    gable, facets = roof if roof else (None, [footprint])
    ident = properties["cleabs"]
    measured = properties.get("hauteur")
    height = measured if measured and measured > 0 else (properties.get("nombre_d_etages") or 2) * 2.7
    plaster = properties.get("materiaux_des_murs") in ("30", "40")
    palette = PLASTER_COLORS if plaster else STONE_COLORS
    tint = crc32(ident.encode()) % len(palette) + (len(STONE_COLORS) if plaster else 0)

    points = {}
    walls = []
    outline_count = 0
    front_index = -1

    def index(point):
        position = tuple(round(v, 5) for v in point)
        return points.setdefault(position, len(points))

    for ring_index, ring in enumerate((footprint.exterior, *footprint.interiors)):
        for p, q in zip(ring.coords, ring.coords[1:]):
            a, b = index(p), index(q)
            if a == b:
                continue
            edge = gable.split_edge(p, q) if gable else (p, q)
            ridge = index(edge[1]) if len(edge) == 3 else a
            if (p, q) == front:
                front_index = len(walls)
            walls.append([a, b] if ridge in (a, b) else [a, b, ridge])
        if ring_index == 0:
            outline_count = len(walls)

    triangles = []
    for facet in facets:
        for triangle in constrained_delaunay_triangles(facet).geoms:
            ring = orient_polygons(triangle, exterior_cw=True).exterior.coords
            corners = [index(point) for point in ring[:-1]]
            if len(set(corners)) == 3:
                triangles.extend(corners)

    if outline_count < 3 or not triangles:
        return None
    plan = {
        "id": ident, "height": round(height, 4), "tint": tint,
        "points": list(points), "walls": walls, "outlineCount": outline_count,
        "front": front_index, "roofTriangles": triangles,
    }
    if gable:
        plan["gable"] = {
            "center": gable.center, "normal": gable.normal,
            "halfSpan": gable.half_span, "rise": gable.rise,
        }
    return plan


def write_plans(path, plans):
    # A building fits on one line so the data stays compact and inspectable.
    def encode(value):
        return json.dumps(value, separators=(",", ":"), allow_nan=False)

    with NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as output:
        temporary = Path(output.name)
        try:
            output.write('{"version":1,"palette":' + encode(FACADE_COLORS) + ',"buildings":[\n')
            output.write(",\n".join(map(encode, plans)))
            output.write("\n]}\n")
            output.close()
            temporary.chmod(0o644)
            temporary.replace(path)
        finally:
            temporary.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--map", type=Path, default=MAP / "map.json", help="Terrain map.json")
    parser.add_argument("--geojson", type=Path, help="Reuse a saved WFS response")
    parser.add_argument("--roads", type=Path, help="Reuse a saved BD TOPO road response")
    parser.add_argument("--output", type=Path, help="Output directory (defaults to the map directory)")
    args = parser.parse_args()
    directory = args.output or args.map.parent
    metadata = json.loads(args.map.read_text())
    west, south, east, north = metadata["bounds"]
    width = metadata["sideMetres"]
    extent = box(west, south, east, north)
    scale_x = width / (east - west)
    scale_z = width / (north - south)

    def world(x, y):
        return (x - west) * scale_x - width * 0.5, width * 0.5 - (y - south) * scale_z

    road_bounds = (west - 100, south - 100, east + 100, north + 100)
    road_features = ign_features(metadata, args.roads, "troncon_de_route", road_bounds)
    road_types = {"Route à 1 chaussée", "Route à 2 chaussées", "Route empierrée", "Chemin"}
    road_lines = [shape(feature["geometry"]) for feature in road_features
                  if feature["properties"].get("nature") in road_types]
    x, z = world(0, 0)
    roads = STRtree([affine_transform(force_2d(line), (scale_x, 0, 0, -scale_z, x, z)) for line in road_lines])

    plans = []
    for feature in ign_features(metadata, args.geojson, "batiment", metadata["bounds"]):
        footprint = make_valid(force_2d(shape(feature["geometry"])))
        for polygon in polygons(footprint.intersection(extent)):
            if polygon.area < 1:
                continue
            plan = building_plan(polygon, feature["properties"], world, roads)
            if plan:
                plans.append(plan)
    if not plans:
        raise ValueError("No building footprints intersect the map")
    directory.mkdir(parents=True, exist_ok=True)
    write_plans(directory / metadata.get("buildings", "buildings.json"), plans)
    print(f"{len(plans)} building footprints, {sum('gable' in plan for plan in plans)} gable roofs")


if __name__ == "__main__":
    main()
