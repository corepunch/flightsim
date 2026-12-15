#!/usr/bin/env python3
"""Bake Falaise from the public IGN raster and vector services used for Dordogne."""

import argparse
import json
from math import floor
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from urllib.parse import urlencode
from urllib.request import urlopen

import numpy as np
from PIL import Image, ImageEnhance

GAME = Path(__file__).resolve().parents[1]
ROOT = GAME.parents[1]
CRS = "EPSG:2154"
CENTER = (-0.1948, 48.8947)
WIDTH = 8192
SURROUND = 24576
CELLS = 256
RINGS = 128
RELIEF_SCALE = 1.6
CREDIT = "IGN — BD ORTHO®, RGE ALTI®, BD Forêt® v2 and BD TOPO® — Licence Ouverte Etalab 2.0"


def bounds(center, width):
    east, north = center
    radius = width / 2
    return east - radius, north - radius, east + radius, north + radius


def request(center, width, size, elevation):
    # WMS samples at pixel centres. The elevation grids include both mesh edges.
    extent = width * size / (size - 1) if elevation else width
    layer = "ELEVATION.ELEVATIONGRIDCOVERAGE.HIGHRES" if elevation else "ORTHOIMAGERY.ORTHOPHOTOS"
    kind = "image/geotiff" if elevation else "image/jpeg"
    query = urlencode({
        "service": "WMS", "version": "1.3.0", "request": "GetMap", "styles": "",
        "format": kind, "layers": layer, "crs": CRS,
        "bbox": ",".join(map(str, bounds(center, extent))), "width": size, "height": size,
    })
    return f"https://data.geopf.fr/wms-r?{query}", kind


def raster(directory, name, center, width, size, elevation):
    url, kind = request(center, width, size, elevation)
    return read_raster(directory, name, url, kind, size), url


def read_raster(directory, name, url, kind, size):
    with urlopen(url, timeout=90) as response:
        if response.headers.get_content_type() != kind:
            raise ValueError(f"IGN returned {response.headers.get_content_type()} for {name}")
        data = response.read()
    path = directory / name
    path.write_bytes(data)
    with Image.open(path) as image:
        if image.size != (size, size):
            raise ValueError(f"Unexpected raster size in {path}")
        if kind == "image/geotiff":
            values = np.asarray(image, dtype=np.float64)
            if values.ndim != 2 or not np.isfinite(values).all() or values.min() < 0:
                raise ValueError(f"Missing RGE ALTI coverage in {path}")
            return values
        return image.convert("RGB")


def perimeter_heights(outer, width=WIDTH, surround=SURROUND, rings=RINGS, cells=CELLS):
    t = np.arange(cells) / cells
    zero, one = np.zeros_like(t), np.ones_like(t)
    u = np.concatenate((t, one, 1 - t, zero)) - 0.5
    v = np.concatenate((zero, t, one, 1 - t)) - 0.5
    radius = np.linspace(width, surround, rings + 1)[1:, None] / surround
    edge = outer.shape[0] - 1
    x, y = (u * radius + 0.5) * edge, (v * radius + 0.5) * edge
    col, row = np.minimum(x.astype(int), edge - 1), np.minimum(y.astype(int), edge - 1)
    s, t = x - col, y - row
    north = outer[row, col] * (1 - s) + outer[row, col + 1] * s
    south = outer[row + 1, col] * (1 - s) + outer[row + 1, col + 1] * s
    return north * (1 - t) + south * t


def save_elevations(directory, name, values, offset, unit):
    samples = np.rint((values - offset) / unit)
    if samples.min() < 0 or samples.max() > 65535:
        raise ValueError(f"Height samples exceed the 16-bit range in {name}")
    Image.fromarray(samples.astype(np.uint16)).save(directory / name, optimize=True)


def heightmaps(metadata, output):
    """Rebuild the two IGN grids without changing the map's authored vertical scale."""
    data = json.loads(metadata.read_text())
    center_url, outer_url = data["elevationSources"]
    width = data["sideMetres"]
    cells = round(width / data["elevationSampleSpacingMetres"])
    unit = data["heightUnit"] / data.get("reliefScale", 1)
    output.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=output) as temp:
        center = read_raster(Path(temp), "central.tif", center_url, "image/geotiff", data["heightmapSize"][0])
        outer = read_raster(Path(temp), "surround.tif", outer_url, "image/geotiff", 1025)
        rings = perimeter_heights(outer, width, data["surroundWidthMetres"], data.get("surroundRings", RINGS), cells)
        save_elevations(output, data["heightmap"], center, data["heightOffsetMetres"], unit)
        save_elevations(output, data["surroundHeightmap"], rings, data.get("surroundHeightOffsetMetres", 0), unit)


def bake(output, relief_scale):
    from pyproj import Transformer

    output.mkdir(parents=True, exist_ok=True)
    center = Transformer.from_crs("EPSG:4326", CRS, always_xy=True).transform(*CENTER)
    with TemporaryDirectory(prefix="falaise-ign-") as temp:
        raw = Path(temp)
        images = []
        for suffix, width in (("", WIDTH), ("-surround", SURROUND)):
            name = f"ground{suffix}.jpg"
            image, source = raster(raw, name, center, width, 2048, False)
            ImageEnhance.Color(image).enhance(0.82).save(output / name, quality=91)
            images.append(source)
        elevation, dem = raster(raw, "central.tif", center, WIDTH, CELLS + 1, True)
        surround, outer_dem = raster(raw, "surround.tif", center, SURROUND, 1025, True)
        offset = floor(min(elevation.min(), surround.min()))
        unit = 0.01
        save_elevations(output, "heightmap.png", elevation, offset, unit)
        save_elevations(output, "heightmap-surround.png", perimeter_heights(surround), offset, unit)
    source_range = [round(float(elevation.min()), 2), round(float(elevation.max()), 2)]
    data = {
        "map": "Falaise, Normandy, France",
        "centerLongitudeLatitude": CENTER,
        "crs": CRS,
        "bounds": bounds(center, WIDTH),
        "sideMetres": WIDTH,
        # Exaggerate the relief above the lowest surveyed elevation without changing the source samples.
        "heightUnit": round(unit * relief_scale, 9),
        "heightOffsetMetres": offset,
        "reliefScale": relief_scale,
        "sourceElevationRangeMetres": source_range,
        "elevationRangeMetres": [round(offset + (height - offset) * relief_scale, 2) for height in source_range],
        "elevationSampleSpacingMetres": WIDTH / CELLS,
        "elevationDatum": "IGN RGE ALTI, mainland France",
        "heightmap": "heightmap.png",
        "heightmapSize": [CELLS + 1, CELLS + 1],
        "surroundHeightmap": "heightmap-surround.png",
        "surroundWidthMetres": SURROUND,
        "surroundHeightOffsetMetres": offset,
        "treeSprite": "../../../DawnPatrol/Textures/Terrain/dordogne-trees.png",
        "treeSpriteRows": 4,
        "treeSpacingMetres": 14,
        "surroundTreeSpacingMetres": 36,
        "buildings": "buildings.json",
        "imagerySources": images,
        "imagerySaturation": 0.82,
        "elevationSources": [dem, outer_dem],
        "forestLayer": "LANDCOVER.FORESTINVENTORY.V2:formation_vegetale",
        "buildingLayers": ["BDTOPO_V3:batiment", "BDTOPO_V3:troncon_de_route"],
        "credit": CREDIT,
    }
    metadata = output / "map.json"
    metadata.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
    print(f"Falaise elevation: {source_range} m measured, {data['elevationRangeMetres']} m in game", flush=True)
    subprocess.run([sys.executable, str(ROOT / "Tools/make-forest-masks.py"), str(metadata)], check=True)
    subprocess.run([sys.executable, str(ROOT / "Games/DawnPatrol/Art/build_buildings.py"), "--map", str(metadata)], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", nargs="?", type=Path, default=GAME / "Terrain/Falaise")
    parser.add_argument("--heightmaps-from", type=Path, help="Rebuild only the grids in an existing IGN map")
    parser.add_argument("--relief-scale", type=float, default=RELIEF_SCALE,
                        help="Height multiplier above the local elevation datum")
    args = parser.parse_args()
    if not 0 < args.relief_scale < float("inf"):
        parser.error("--relief-scale must be positive and finite")
    if args.heightmaps_from:
        heightmaps(args.heightmaps_from, args.output)
    else:
        bake(args.output, args.relief_scale)
