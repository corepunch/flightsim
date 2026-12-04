#!/usr/bin/env python3
"""Bake terrain tree masks from IGN BD Forêt v2 woodland polygons."""
import argparse
import json
import math
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import urlopen

from PIL import Image, ImageDraw

SIZE = 1024
LAYER = "LANDCOVER.FORESTINVENTORY.V2:formation_vegetale"


def forest_data(path, bounds, crs):
    if path:
        return json.loads(path.read_text())
    query = urlencode({
        "service": "WFS", "version": "2.0.0", "request": "GetFeature",
        "typeNames": LAYER, "srsName": crs, "outputFormat": "application/json",
        "bbox": ",".join([*map(str, bounds), crs]),
    })
    with urlopen(f"https://data.geopf.fr/wfs?{query}", timeout=60) as response:
        return json.load(response)


def forest_polygons(data):
    features = data["features"]
    if not features or data.get("numberMatched", len(features)) != len(features):
        raise ValueError("BD Forêt returned an empty or incomplete feature collection")
    for feature in features:
        # Keep closed and open forest formations with tree cover.
        if not feature["properties"]["code_tfv"].startswith(("FF1", "FF2", "FF3", "FO")):
            continue
        geometry = feature["geometry"]
        if geometry["type"] == "Polygon":
            yield geometry["coordinates"]
        elif geometry["type"] == "MultiPolygon":
            yield from geometry["coordinates"]
        else:
            raise ValueError(f"Unexpected geometry: {geometry['type']}")


def rasterize(polygons, bounds):
    west, south, east, north = bounds
    edge = 2 * SIZE
    scale_x, scale_y = edge / (east - west), edge / (north - south)
    mask = Image.new("L", (edge, edge))
    for polygon in polygons:
        rings = [[((x - west) * scale_x, (north - y) * scale_y) for x, y, *_ in ring]
                 for ring in polygon]
        shell = rings[0]
        left = max(0, math.floor(min(x for x, _ in shell)))
        top = max(0, math.floor(min(y for _, y in shell)))
        right = min(edge, math.ceil(max(x for x, _ in shell)) + 1)
        bottom = min(edge, math.ceil(max(y for _, y in shell)) + 1)
        if right <= left or bottom <= top:
            continue
        # Apply holes to this polygon before unioning it with overlapping forest.
        piece = Image.new("L", (right - left, bottom - top))
        pen = ImageDraw.Draw(piece)
        for index, ring in enumerate(rings):
            pen.polygon([(x - left, y - top) for x, y in ring], fill=0 if index else 255)
        mask.paste(255, (left, top, right, bottom), piece)
    return mask.resize((SIZE, SIZE), Image.Resampling.BOX)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("map", type=Path, help="Terrain map.json")
    parser.add_argument("--geojson", type=Path, help="Use a saved WFS response in the map CRS")
    parser.add_argument("--output", type=Path, help="Output directory (defaults to the map directory)")
    args = parser.parse_args()
    metadata = json.loads(args.map.read_text())
    west, south, east, north = inner = metadata["bounds"]
    ratio = metadata["surroundWidthMetres"] / metadata["sideMetres"]
    x_margin = (east - west) * (ratio - 1) / 2
    y_margin = (north - south) * (ratio - 1) / 2
    outer = [west - x_margin, south - y_margin, east + x_margin, north + y_margin]
    polygons = list(forest_polygons(forest_data(args.geojson, outer, metadata["crs"])))
    if not polygons:
        raise ValueError("No woodland polygons were found")
    output = args.output or args.map.parent
    output.mkdir(parents=True, exist_ok=True)
    for name, bounds in [("trees.png", inner), ("trees-surround.png", outer)]:
        rasterize(polygons, bounds).save(output / name, optimize=True)


if __name__ == "__main__":
    main()
