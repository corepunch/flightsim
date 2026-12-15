#!/usr/bin/env python3
"""Bake the Western Front heightmaps and ground art from public raster data.

Requires NumPy, Pillow and Rasterio. Run with a scratch directory to cache the
cropped source samples, so art changes can be baked again offline.
"""

import argparse
import json
from math import floor
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
import rasterio
from PIL import Image, ImageFilter
from rasterio.transform import from_origin
from rasterio.warp import Resampling, reproject, transform, transform_bounds

TERRAIN = Path(__file__).resolve().parents[1] / "Terrain"
CRS = "EPSG:32631"
CENTRAL = 12288
OUTER = 32768
CELLS = 256
RINGS = 128
ELEVATION_CREDIT = (
    "produced using Copernicus WorldDEM-30 © DLR e.V. 2010-2014 and © Airbus "
    "Defence and Space GmbH 2014-2018 provided under COPERNICUS by the European "
    "Union and ESA; all rights reserved"
)
COVER_CREDIT = (
    "© ESA WorldCover project 2021 / Contains modified Copernicus Sentinel data "
    "(2021) processed by ESA WorldCover consortium"
)

# WGS84 map centres, north-up in the same projected metre grid.
SECTORS = {
    "Arras": ("Arras and Vimy Ridge, France", 2.775, 50.344),
    "Ypres": ("Ypres Salient, Belgium", 2.950, 50.856),
    "Cambrai": ("Cambrai and Flesquières, France", 3.176, 50.151),
    "SaintQuentin": ("Saint-Quentin and the Riqueval canal cutting, France", 3.225, 49.895),
    "Somme": ("Somme and Ancre valleys near Albert, France", 2.722, 50.033),
    "Amiens": ("Hamel and Villers-Bretonneux, France", 2.576, 49.890),
    "SaintMihiel": ("Saint-Mihiel and the Meuse valley, France", 5.559, 48.919),
    "MeuseArgonne": ("Meuse–Argonne near Montfaucon, France", 5.043, 49.276),
}


def tile_urls(bounds, elevation):
    west, south, east, north = transform_bounds(CRS, "EPSG:4326", *bounds)
    span = 1 if elevation else 3
    for lat in range(floor(south / span) * span, floor(north / span) * span + 1, span):
        for lon in range(floor(west / span) * span, floor(east / span) * span + 1, span):
            ns = "N" if lat >= 0 else "S"
            ew = "E" if lon >= 0 else "W"
            if elevation:
                stem = f"Copernicus_DSM_COG_10_{ns}{abs(lat):02}_00_{ew}{abs(lon):03}_00_DEM"
                yield f"https://copernicus-dem-30m.s3.amazonaws.com/{stem}/{stem}.tif"
            else:
                stem = f"ESA_WorldCover_10m_2021_v200_{ns}{abs(lat):02}{ew}{abs(lon):03}_Map"
                yield f"https://esa-worldcover.s3.eu-central-1.amazonaws.com/v200/2021/map/{stem}.tif"


def bounds_at(x, y, side):
    half = side / 2
    return x - half, y - half, x + half, y + half


def read_tiles(urls, x, y, side, cells, elevation):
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
            reproject(rasterio.band(source, 1), data, dst_transform=origin, dst_crs=CRS,
                      dst_nodata=nodata, init_dest_nodata=False,
                      resampling=Resampling.bilinear if elevation else Resampling.nearest)
    missing = np.isnan(data) if elevation else data == 0
    if missing.any():
        kind = "elevation" if elevation else "land cover"
        raise ValueError(f"Incomplete {kind} raster at {x}, {y}")
    return data


def perimeter_heights(outer):
    t = np.arange(CELLS) / CELLS
    u = np.concatenate((t, np.ones(CELLS), 1 - t, np.zeros(CELLS))) - 0.5
    v = np.concatenate((np.zeros(CELLS), t, np.ones(CELLS), 1 - t)) - 0.5
    widths = np.linspace(CENTRAL, OUTER, RINGS + 1)[1:, None] / OUTER
    scale = outer.shape[0] - 1
    x = (u * widths + 0.5) * scale
    z = (v * widths + 0.5) * scale
    x0 = np.minimum(x.astype(int), scale - 1)
    z0 = np.minimum(z.astype(int), scale - 1)
    dx, dz = x - x0, z - z0
    north = outer[z0, x0] * (1 - dx) + outer[z0, x0 + 1] * dx
    south = outer[z0 + 1, x0] * (1 - dx) + outer[z0 + 1, x0 + 1] * dx
    return north * (1 - dz) + south * dz


def write_ground(directory, cover, suffix):
    # Recolour modern built-up areas as muted earth. Keep actual woods, wetlands
    # and waterways, and break up the cropland with repeating field-scale detail.
    palette = np.full((101, 3), (111, 106, 79), dtype=np.float32)
    palette[[10, 20, 30, 40, 50, 60, 70, 80, 90, 95, 100]] = [
        (62, 77, 52), (91, 94, 60), (111, 119, 73), (132, 123, 80),
        (118, 110, 89), (147, 131, 105), (188, 193, 184), (63, 81, 79),
        (89, 107, 78), (72, 98, 79), (111, 112, 82),
    ]
    y, x = np.indices(cover.shape, dtype=np.float32)
    size = CENTRAL if not suffix else OUTER
    x = (x + 0.5) * size / cover.shape[1] - size / 2
    y = (y + 0.5) * size / cover.shape[0] - size / 2
    broad = 4 * (np.sin(x / 419 + y / 613) + np.sin(y / 281 - x / 537))
    detail = 2 * (np.sin(x / 12 + y / 23) + np.cos(x / 31 - y / 17))
    field_x = np.floor((x + 0.21 * y + 34 * np.sin(y / 280)) / 123).astype(np.int32)
    field_y = np.floor((y - 0.21 * x + 23 * np.sin(x / 370)) / 213).astype(np.int32)
    field_tone = ((field_x * 45263 ^ field_y * 57803) % 29 - 14) * (cover == 40)
    rgb = palette[cover] + (broad + detail + field_tone)[:, :, None]
    image = Image.fromarray(rgb.clip(0, 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.55))
    image.resize((2048, 2048), Image.Resampling.BICUBIC).save(directory / f"ground{suffix}.jpg", quality=87)
    mask = Image.fromarray(np.where(cover == 10, 215, 0).astype(np.uint8))
    mask.resize((512, 512), Image.Resampling.BOX).save(directory / f"trees{suffix}.png", optimize=True)


def bake(key, cache, download_only, raster_output):
    name, lon, lat = SECTORS[key]
    (x,), (y,) = transform("EPSG:4326", CRS, [lon], [lat])
    bounds = bounds_at(x, y, OUTER)
    dem_urls = list(tile_urls(bounds, True))
    cover_urls = list(tile_urls(bounds, False))
    if raster_output:
        layout = json.loads((TERRAIN / key / "map.json").read_text())
        dem_urls = layout["elevationSources"]
        cover_urls = layout["landCoverSources"]
    source = cache / f"{key}.npz"
    if not source.exists():
        with rasterio.Env(GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", GDAL_HTTP_MAX_RETRY=2,
                          GDAL_HTTP_CONNECTTIMEOUT=15, GDAL_HTTP_TIMEOUT=60):
            print(f"Downloading {name}", flush=True)
            outer = read_tiles(dem_urls, x, y, OUTER, 1024, True)
            central = read_tiles(dem_urls, x, y, CENTRAL, CELLS, True)
            cover = read_tiles(cover_urls, x, y, OUTER, 4096, False)
        with TemporaryDirectory(dir=cache) as staging:
            download = Path(staging) / source.name
            np.savez_compressed(download, outer=outer, central=central, cover=cover)
            # Publish only complete samples so an interrupted download can be retried.
            download.replace(source)
    if download_only:
        return
    with np.load(source) as samples:
        outer, central, cover = (samples[name] for name in ("outer", "central", "cover"))
    directory = raster_output or TERRAIN / key
    directory.mkdir(exist_ok=True)
    offset = floor(min(central.min(), outer.min()))
    height_unit = 0.01
    if raster_output:
        offset = layout["heightOffsetMetres"]
        height_unit = layout["heightUnit"]
    for filename, raster in (("heightmap.png", central), ("heightmap-surround.png", perimeter_heights(outer))):
        encoded = np.rint((raster - offset) / height_unit)
        if encoded.min() < 0 or encoded.max() > 65535:
            raise ValueError(f"{key}: elevation exceeds the 16-bit range")
        Image.fromarray(encoded.astype(np.uint16)).save(directory / filename, optimize=True)
    # Crop the central texture from the same pixel grid used by the surround.
    radius = cover.shape[0] * CENTRAL // OUTER // 2
    middle = cover.shape[0] // 2
    write_ground(directory, cover[middle - radius:middle + radius, middle - radius:middle + radius], "")
    write_ground(directory, cover[1::2, 1::2], "-surround")
    if raster_output:
        return
    metadata = {
        "map": name,
        "centerLongitudeLatitude": [lon, lat],
        "sideMetres": CENTRAL,
        "crs": CRS,
        "bounds": [round(n, 2) for n in bounds_at(x, y, CENTRAL)],
        "heightUnit": height_unit,
        "heightOffsetMetres": offset,
        "elevationRangeMetres": [round(float(central.min()), 2), round(float(central.max()), 2)],
        "elevationSampleSpacingMetres": CENTRAL // CELLS,
        "elevationDatum": "EGM2008",
        "heightmap": "heightmap.png",
        "heightmapSize": [CELLS + 1, CELLS + 1],
        "surroundHeightmap": "heightmap-surround.png",
        "surroundWidthMetres": OUTER,
        "surroundHeightOffsetMetres": offset,
        "treeSprite": "../../Textures/Terrain/dordogne-trees.png",
        "treeSpriteRows": 4,
        "treeSpacingMetres": 18,
        "surroundTreeSpacingMetres": 42,
        "credit": ELEVATION_CREDIT,
        "landCoverCredit": COVER_CREDIT,
        "elevationSources": dem_urls,
        "landCoverSources": cover_urls,
    }
    (directory / "map.json").write_text(json.dumps(metadata, ensure_ascii=False, indent=2) + "\n")
    print(f"Baked {key}: {metadata['elevationRangeMetres']} m", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    parser.add_argument("--sector", action="append", choices=SECTORS,
                        help="Select a sector. Repeat to select more than one. Defaults to all eight.")
    parser.add_argument("--download-only", action="store_true", help="Cache the cropped source rasters")
    parser.add_argument("--raster-output", type=Path, help="Build one sector from its existing map into a staging directory")
    args = parser.parse_args()
    if args.raster_output and (len(args.sector or []) != 1 or args.download_only):
        parser.error("--raster-output needs one --sector and cannot be used with --download-only")
    args.cache.mkdir(parents=True, exist_ok=True)
    for key in args.sector or SECTORS:
        bake(key, args.cache, args.download_only, args.raster_output)


if __name__ == "__main__":
    main()
