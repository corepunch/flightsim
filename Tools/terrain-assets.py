#!/usr/bin/env python3
"""Fill the ignored terrain files needed by a flight pack and its bases."""

import argparse
import fcntl
import importlib.metadata
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from urllib.request import urlopen

from packages import ROOT, game_chain


CACHE = ROOT / "build" / "TerrainCache"
MAP_IMAGES = ("ground.jpg", "ground-surround.jpg")
TREE_MASKS = ("trees.png", "trees-surround.png")
FOREST_IMPORTER = ROOT / "Tools/make-forest-masks.py"
WESTERN_IMPORTER = ROOT / "Games/DawnPatrol/Art/build_western_front.py"
IGN_IMPORTER = ROOT / "Games/Crosswind1944/Art/build_terrain.py"
BUILDING_IMPORTER = ROOT / "Games/DawnPatrol/Art/build_buildings.py"


def ready(path):
    return path.is_file() and path.stat().st_size > 0


def flight_packs(games):
    if not games:
        games = [p.name for p in sorted((ROOT / "Games").iterdir())
                 if (p / "game.json").is_file() or (p / "Game").is_dir()]
    return dict.fromkeys(base for game in games for base in game_chain(game))


def installed(package, minimum):
    try:
        version = importlib.metadata.version(package)
        return tuple(int(part) for part in version.split(".")[:2]) >= minimum
    except (importlib.metadata.PackageNotFoundError, ValueError):
        return False


def run_helper(requirements, *args):
    command = [sys.executable]
    if not all(installed(name, version) for name, version in requirements.items()):
        packages = [f"{name}>={major}.{minor}" for name, (major, minor) in requirements.items()]
        uv = shutil.which("uv")
        if not uv:
            raise RuntimeError(f"install {', '.join(packages)} in your build Python environment or install uv")
        command = [uv, "run", "--no-project", "--cache-dir", str(CACHE / "python"), "--python", "3.12"]
        for package in packages:
            command.extend(["--with", package])
        command.extend(["--", "python"])
    subprocess.run([*command, *map(str, args)], check=True)


def valid_raster(path):
    from PIL import Image

    if not ready(path):
        return False
    try:
        with Image.open(path) as image:
            if path.name in MAP_IMAGES:
                return image.format == "JPEG" and image.size == (2048, 2048)
            if path.name in TREE_MASKS:
                return image.format == "PNG" and image.mode == "L"
            return image.format == "PNG" and image.mode in ("I;16", "I")
    except (OSError, ValueError):
        return False


def download_jpeg(url, output, scratch, saturation):
    with urlopen(url, timeout=90) as response:
        data = response.read()
        if response.headers.get_content_type() != "image/jpeg" or not data.startswith(b"\xff\xd8") or not data.endswith(b"\xff\xd9"):
            raise ValueError(f"IGN did not return a complete JPEG for {output.name}")
    original = scratch / output.name
    original.write_bytes(data)
    if not valid_raster(original):
        raise ValueError(f"Expected a 2048 × 2048 JPEG for {output}")
    if saturation is not None:
        from PIL import Image, ImageEnhance

        graded = scratch / ("graded-" + output.name)
        with Image.open(original) as image:
            ImageEnhance.Color(image.convert("RGB")).enhance(saturation).save(graded, quality=91)
        original = graded
    original.replace(output)


def prepare_map(map_file):
    directory = map_file.parent
    data = json.loads(map_file.read_text())
    sources = data.get("imagerySources", ())
    if sources and len(sources) != len(MAP_IMAGES):
        raise ValueError(f"{map_file}: add imagery URLs for both the central map and its surround")
    raster_base = data.get("rasterBase")
    if raster_base:
        prepare_map((directory / raster_base / "map.json").resolve())
    heights = (data["heightmap"], data["surroundHeightmap"])
    missing = {name for name in (*MAP_IMAGES, *TREE_MASKS, *heights) if not valid_raster(directory / name)}
    building_file = data.get("buildings")
    build = data.get("buildingLayers") and building_file and not ready(directory / building_file)
    if not (missing or build):
        return

    print(f"Preparing terrain: {map_file.relative_to(ROOT)}", flush=True)
    with tempfile.TemporaryDirectory(dir=CACHE) as temporary:
        scratch = Path(temporary)
        for name, url in zip(MAP_IMAGES, sources):
            if name in missing:
                download_jpeg(url, directory / name, scratch, data.get("imagerySaturation"))
                missing.remove(name)
        if raster_base:
            for name in missing:
                shutil.copyfile(directory / raster_base / name, scratch / name)
        elif missing and data.get("landCoverSources"):
            run_helper({"rasterio": (1, 4), "Pillow": (9, 1), "numpy": (1, 23)},
                       WESTERN_IMPORTER, CACHE / "western", "--sector", directory.name, "--raster-output", scratch)
        else:
            if missing.intersection(heights):
                run_helper({"Pillow": (9, 1), "numpy": (1, 23)}, IGN_IMPORTER, scratch, "--heightmaps-from", map_file)
            if data.get("forestLayer") and missing.intersection(TREE_MASKS):
                subprocess.run([sys.executable, FOREST_IMPORTER, map_file, "--output", scratch], check=True)
        for name in missing:
            if not valid_raster(scratch / name):
                raise ValueError(f"Missing or invalid terrain raster: {name}")
        for name in missing:
            (scratch / name).replace(directory / name)
        if build:
            run_helper({"Shapely": (2, 1)}, BUILDING_IMPORTER, "--map", map_file, "--output", scratch)
            (scratch / building_file).replace(directory / building_file)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("games", metavar="GAME", nargs="*", help="Flight packs (defaults to all)")
    args = parser.parse_args()
    packs = flight_packs(args.games)
    # The default macOS bundle excludes development-only packs.
    if args.games and "HarborDistrict" in packs:
        tools = ROOT / "Games/HarborDistrict/Tools"
        CACHE.mkdir(parents=True, exist_ok=True)
        run_helper({"Pillow": (9, 1)}, "-B", tools / "prepare_sky.py")
    maps = [path for game in packs for path in sorted((ROOT / "Games" / game / "Terrain").glob("*/map.json"))]
    if not maps:
        return
    CACHE.mkdir(parents=True, exist_ok=True)
    if not installed("Pillow", (9, 1)):
        run_helper({"Pillow": (9, 1)}, *sys.argv)
        return
    with (CACHE / "prepare.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        for map_file in maps:
            try:
                prepare_map(map_file)
            except (OSError, RuntimeError, ValueError, subprocess.CalledProcessError) as error:
                sys.exit(f"Terrain assets: {map_file.relative_to(ROOT)}: {error}")


if __name__ == "__main__":
    main()
