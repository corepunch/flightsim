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
BUILDING_IMPORTER = ROOT / "Games/DawnPatrol/Art/build_buildings.py"


def ready(path):
    return path.is_file() and path.stat().st_size > 0


def flight_packs(games):
    if not games:
        games = [p.name for p in sorted((ROOT / "Games").iterdir())
                 if (p / "game.json").is_file() or (p / "Game").is_dir()]
    return dict.fromkeys(base for game in games for base in game_chain(game))


def run_helper(package, minimum, *args):
    try:
        version = importlib.metadata.version(package)
        installed = tuple(int(part) for part in version.split(".")[:2]) >= minimum
    except (importlib.metadata.PackageNotFoundError, ValueError):
        installed = False
    command = [sys.executable]
    if not installed:
        requirement = f"{package}>={minimum[0]}.{minimum[1]}"
        uv = shutil.which("uv")
        if not uv:
            raise RuntimeError(f"install {requirement} in your build Python environment or install uv")
        command = [uv, "run", "--no-project", "--cache-dir", str(CACHE / "python"),
                   "--python", "3.12", "--with", requirement, "--", "python"]
    subprocess.run([*command, *map(str, args)], check=True)


def download_jpeg(url, output, scratch, saturation):
    with urlopen(url, timeout=90) as response:
        data = response.read()
        if response.headers.get_content_type() != "image/jpeg" or not data.startswith(b"\xff\xd8") or not data.endswith(b"\xff\xd9"):
            raise ValueError(f"IGN did not return a complete JPEG for {output.name}")
    original = scratch / output.name
    original.write_bytes(data)
    if saturation is None:
        original.replace(output)
    else:
        graded = scratch / ("graded-" + output.name)
        run_helper("Pillow", (9, 1), "-c",
                   "from PIL import Image, ImageEnhance; import sys\n"
                   "with Image.open(sys.argv[1]) as image:\n"
                   "    ImageEnhance.Color(image.convert('RGB')).enhance(float(sys.argv[3])).save(sys.argv[2], quality=91)\n",
                   original, graded, saturation)
        graded.replace(output)


def prepare_map(map_file):
    directory = map_file.parent
    data = json.loads(map_file.read_text())
    sources = data.get("imagerySources", ())
    if sources and len(sources) != len(MAP_IMAGES):
        raise ValueError(f"{map_file}: add imagery URLs for both the central map and its surround")
    missing_images = [(name, url) for name, url in zip(MAP_IMAGES, sources) if not ready(directory / name)]
    building_file = data.get("buildings")
    build = data.get("buildingLayers") and building_file and not ready(directory / building_file)
    forest = data.get("forestLayer") and any(not ready(directory / name) for name in TREE_MASKS)
    raster_base = data.get("rasterBase")
    inherited = [name for name in (*TREE_MASKS, data.get("heightmap"), data.get("surroundHeightmap"))
                 if raster_base and name and not ready(directory / name)]
    if not (missing_images or build or forest or inherited):
        return

    print(f"Preparing terrain: {map_file.relative_to(ROOT)}", flush=True)
    with tempfile.TemporaryDirectory(dir=CACHE) as temporary:
        scratch = Path(temporary)
        for name in inherited:
            shutil.copyfile(directory / raster_base / name, scratch / name)
            (scratch / name).replace(directory / name)
        for name, url in missing_images:
            download_jpeg(url, directory / name, scratch, data.get("imagerySaturation"))
        if forest:
            run_helper("Pillow", (9, 1), FOREST_IMPORTER, map_file, "--output", scratch)
            for name in TREE_MASKS:
                if not ready(directory / name):
                    (scratch / name).replace(directory / name)
        if build:
            run_helper("Shapely", (2, 1), BUILDING_IMPORTER, "--map", map_file, "--output", scratch)
            (scratch / building_file).replace(directory / building_file)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("games", metavar="GAME", nargs="*", help="Flight packs (defaults to all)")
    args = parser.parse_args()
    maps = [path for game in flight_packs(args.games) for path in sorted((ROOT / "Games" / game / "Terrain").glob("*/map.json"))]
    if not maps:
        return
    CACHE.mkdir(parents=True, exist_ok=True)
    with (CACHE / "prepare.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        for map_file in maps:
            try:
                prepare_map(map_file)
            except (OSError, RuntimeError, ValueError, subprocess.CalledProcessError) as error:
                sys.exit(f"Terrain assets: {map_file.relative_to(ROOT)}: {error}")


if __name__ == "__main__":
    main()
