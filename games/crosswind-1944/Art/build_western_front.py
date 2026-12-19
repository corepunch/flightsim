#!/usr/bin/env python3
"""Bake the Western Front heightmaps and ground art from public raster data.

Requires NumPy, Pillow and Rasterio. Run with a scratch directory to cache the
cropped source samples, so art changes can be baked again offline.
"""

import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
import rasterio
from PIL import Image, ImageFilter
from rasterio.transform import from_origin
from rasterio.warp import Resampling, reproject, transform

GROUND_TEXELS = 2048
SURROUND_RINGS = 128


def read_tiles(urls, crs, x, y, side, cells, elevation):
    # Height samples sit on mesh vertices. Land-cover samples sit inside texels.
    spacing = side / cells
    half_pixel = spacing / 2 if elevation else 0
    origin = from_origin(x - side / 2 - half_pixel, y + side / 2 + half_pixel,
                         spacing, spacing)
    size = cells + int(elevation)
    nodata = np.nan if elevation else 0
    data = np.full((size, size), nodata, dtype=np.float32 if elevation else np.uint8)
    for url in urls:
        with rasterio.open(url) as source:
            reproject(rasterio.band(source, 1), data, dst_transform=origin, dst_crs=crs,
                      dst_nodata=nodata, init_dest_nodata=False,
                      resampling=Resampling.bilinear if elevation else Resampling.nearest)
    missing = np.isnan(data) if elevation else data == 0
    if missing.any():
        kind = "elevation" if elevation else "land cover"
        raise ValueError(f"Incomplete {kind} raster at {x}, {y}")
    return data


def perimeter_heights(outer, central_width, surround_width, cells):
    t = np.arange(cells) / cells
    u = np.concatenate((t, np.ones(cells), 1 - t, np.zeros(cells))) - 0.5
    v = np.concatenate((np.zeros(cells), t, np.ones(cells), 1 - t)) - 0.5
    widths = np.linspace(central_width, surround_width, SURROUND_RINGS + 1)[1:, None] / surround_width
    scale = outer.shape[0] - 1
    x = (u * widths + 0.5) * scale
    z = (v * widths + 0.5) * scale
    x0 = np.minimum(x.astype(int), scale - 1)
    z0 = np.minimum(z.astype(int), scale - 1)
    dx, dz = x - x0, z - z0
    north = outer[z0, x0] * (1 - dx) + outer[z0, x0 + 1] * dx
    south = outer[z0 + 1, x0] * (1 - dx) + outer[z0 + 1, x0 + 1] * dx
    return north * (1 - dz) + south * dz


def write_ground(directory, cover, width, suffix):
    # Recolour modern built-up areas as muted earth. Keep actual woods, wetlands
    # and waterways, and break up the cropland with repeating field-scale detail.
    palette = np.full((101, 3), (111, 106, 79), dtype=np.float32)
    palette[[10, 20, 30, 40, 50, 60, 70, 80, 90, 95, 100]] = [
        (62, 77, 52), (91, 94, 60), (111, 119, 73), (132, 123, 80),
        (118, 110, 89), (147, 131, 105), (188, 193, 184), (63, 81, 79),
        (89, 107, 78), (72, 98, 79), (111, 112, 82),
    ]
    y, x = np.indices(cover.shape, dtype=np.float32)
    x = (x + 0.5) * width / cover.shape[1] - width / 2
    y = (y + 0.5) * width / cover.shape[0] - width / 2
    broad = 4 * (np.sin(x / 419 + y / 613) + np.sin(y / 281 - x / 537))
    detail = 2 * (np.sin(x / 12 + y / 23) + np.cos(x / 31 - y / 17))
    field_x = np.floor((x + 0.21 * y + 34 * np.sin(y / 280)) / 123).astype(np.int32)
    field_y = np.floor((y - 0.21 * x + 23 * np.sin(x / 370)) / 213).astype(np.int32)
    field_tone = ((field_x * 45263 ^ field_y * 57803) % 29 - 14) * (cover == 40)
    rgb = palette[cover] + (broad + detail + field_tone)[:, :, None]
    image = Image.fromarray(rgb.clip(0, 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.55))
    image.resize((GROUND_TEXELS, GROUND_TEXELS), Image.Resampling.BICUBIC).save(directory / f"ground{suffix}.jpg", quality=87)


def write_trees(directory, cover, suffix):
    mask = Image.fromarray(np.where(cover == 10, 215, 0).astype(np.uint8))
    mask.resize((512, 512), Image.Resampling.BOX).save(directory / f"trees{suffix}.png", optimize=True)


def bake(map_file, cache, directory):
    layout = json.loads(map_file.read_text())
    crs = layout["crs"]
    lon, lat = layout["centerLongitudeLatitude"]
    central_width = layout["sideMetres"]
    surround_width = layout["surroundWidthMetres"]
    cells = layout["heightmapSize"][0] - 1
    source = cache / f"{map_file.parent.name}.npz"
    if not source.exists():
        (x,), (y,) = transform("EPSG:4326", crs, [lon], [lat])
        dem_urls = layout["elevationSources"]
        with rasterio.Env(GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", GDAL_HTTP_MAX_RETRY=2,
                          GDAL_HTTP_CONNECTTIMEOUT=15, GDAL_HTTP_TIMEOUT=60):
            print(f"Downloading {layout['map']}", flush=True)
            outer = read_tiles(dem_urls, crs, x, y, surround_width, 1024, True)
            central = read_tiles(dem_urls, crs, x, y, central_width, cells, True)
            # Sample the land-cover source densely enough to crop the central image.
            cover = read_tiles(layout["landCoverSources"], crs, x, y, surround_width, 2 * GROUND_TEXELS, False)
        with TemporaryDirectory(dir=cache) as staging:
            download = Path(staging) / source.name
            np.savez_compressed(download, outer=outer, central=central, cover=cover)
            download.replace(source)
    with np.load(source) as samples:
        outer, central, cover = (samples[name] for name in ("outer", "central", "cover"))
    directory.mkdir(parents=True, exist_ok=True)
    heights = (
        (layout["heightmap"], central, layout["heightOffsetMetres"]),
        (layout["surroundHeightmap"], perimeter_heights(outer, central_width, surround_width, cells),
         layout["surroundHeightOffsetMetres"]),
    )
    for filename, raster, offset in heights:
        encoded = np.rint((raster - offset) / layout["heightUnit"])
        if encoded.min() < 0 or encoded.max() > 65535:
            raise ValueError(f"{map_file}: elevation exceeds the 16-bit range")
        Image.fromarray(encoded.astype(np.uint16)).save(directory / filename, optimize=True)

    radius = cover.shape[0] * central_width // surround_width // 2
    middle = cover.shape[0] // 2
    center = cover[middle - radius:middle + radius, middle - radius:middle + radius]
    surround = cover[1::2, 1::2]
    write_trees(directory, center, "")
    write_trees(directory, surround, "-surround")
    if not layout.get("imagerySources"):
        write_ground(directory, center, central_width, "")
        write_ground(directory, surround, surround_width, "-surround")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    parser.add_argument("map", type=Path, help="Terrain map.json with elevation and land-cover sources")
    parser.add_argument("--output", type=Path, help="Output directory (defaults to the map directory)")
    args = parser.parse_args()
    args.cache.mkdir(parents=True, exist_ok=True)
    bake(args.map, args.cache, args.output or args.map.parent)


if __name__ == "__main__":
    main()
