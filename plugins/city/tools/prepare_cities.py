"""Cook authored districts and install only their runtime files."""
import argparse
import fcntl
import hashlib
import json
import re
from pathlib import Path
import subprocess
import tempfile

from city import ARCHITECTURE, ROOT
from photo_blocks import photos

TOOLS = Path(__file__).resolve().parent
BUILD = ROOT / "build"
FILES = ("terrain.plan", "world.bin", "traffic.bin", "routes.json", "activity.json",
         "buildings.plan", "buildings.bin", "landcover.png",
         "radar.bin", "layout.json", "elevated-rail.json")
# Authored map-local runtime inputs are not produced or required by the cooker.
OPTIONAL_RUNTIME_FILES = ("missions.json", "shelter-posters.jpg")


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def plans(game):
    paths = sorted((game / "maps").glob("*.json"))
    if not paths:
        raise ValueError(f"No city plans in {game / 'maps'}")
    return paths


def bundle_filters(game):
    """Sender-only rsync allowlist for authored districts and their runtime files."""
    yield "S /data/maps/"
    for plan in plans(game):
        city = plan.stem.lower()
        if not re.fullmatch(r"[a-z][a-z0-9]*(?:-[a-z0-9]+)*", city):
            raise ValueError(f"Invalid city package name: {plan.stem}")
        prefix = f"/data/maps/{city}/"
        yield f"S {prefix}"
        for name in (*FILES, *OPTIONAL_RUNTIME_FILES):
            yield f"S {prefix}{name}"
    # Sender-only hiding means --delete also prunes obsolete files on receiver.
    yield "H /data/maps/***"


def inputs(plan):
    game = plan.parent.parent
    root = TOOLS / "city"
    paths = [TOOLS / "prepare_cities.py", TOOLS / "cook.py", root / "requirements.txt",
             game / "data/vehicles/lineup/fleet.json",
             game / "game.json", plan]
    paths.extend(root.rglob("*.py"))
    buses=game / "data/vehicles/lineup/buses.json"
    if json.loads(plan.read_text()).get("busServices"):
        paths.append(buses)
    decorations = game / "data/street-props/decorations.json"
    if decorations.is_file():
        paths.append(decorations)
    return {str(p.relative_to(ROOT)): digest(p) for p in paths}


def cook_command(build, script="cook.py"):
    command = ["uv", "run", "--no-project", "--python", "3.12", "--cache-dir",
               build / "TerrainCache/python", "--with-requirements", TOOLS / "city/requirements.txt"]
    if script == "photo_blocks.py":
        command.extend(["--with-requirements", TOOLS / "photo-requirements.txt"])
    # Probe the pinned environment before allowing index access. Never retry
    # a failed city compilation.
    cached = command + ["--offline"]
    probe = subprocess.run(cached + ["--", "python", "-c", "pass"], capture_output=True)
    return (cached if probe.returncode == 0 else command) + ["--", "python", "-B", TOOLS / script]


def prepare_photos(game, build=BUILD):
    # One cache for all maps. Photo edits must not invalidate the district.
    output = game / "data/city-photos.bin"
    build.mkdir(parents=True, exist_ok=True)
    marker = build / f"{game.name}-photos.json"

    def recipe():
        sources = [TOOLS / "photo_blocks.py", TOOLS / "city/requirements.txt",
                   TOOLS / "photo-requirements.txt",
                   ARCHITECTURE / "catalog.json", *photos()]
        return {str(p.relative_to(ROOT)): digest(p) for p in sources}

    with marker.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        inputs = recipe()
        if marker.is_file() and output.is_file():
            if json.loads(marker.read_text()) == dict(inputs=inputs, output=digest(output)):
                return
        with tempfile.TemporaryDirectory(dir=build) as temp:
            stage = Path(temp) / output.name
            subprocess.run(cook_command(build, "photo_blocks.py") + [stage], check=True)
            if inputs != recipe():
                raise ValueError("Photo sources changed during compression")
            record = Path(temp) / "photos.json"
            record.write_text(json.dumps(dict(inputs=inputs, output=digest(stage))))
            stage.replace(output)
            record.replace(marker)


def prepare(plan, directory, build=BUILD):
    city = plan.stem
    files = FILES
    build.mkdir(parents=True, exist_ok=True)
    marker = build / f"{city}-runtime.json"
    with (build / f"{city}-runtime.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        recipe = inputs(plan)
        if marker.is_file() and all((directory / name).is_file() for name in files):
            outputs = {n: digest(directory / n) for n in files}
            if json.loads(marker.read_text()) == dict(inputs=recipe, outputs=outputs):
                return
        with tempfile.TemporaryDirectory(dir=build) as temp:
            stage = Path(temp)
            subprocess.run(cook_command(build) + [plan, stage], check=True)
            if not all((stage / n).is_file() and (stage / n).stat().st_size for n in files):
                raise ValueError(f"Incomplete district for {city}")
            outputs = {n: digest(stage / n) for n in files}
            updated = inputs(plan)
            if updated != recipe:
                raise ValueError(f"Inputs changed while preparing {city}")
            directory.mkdir(parents=True, exist_ok=True)
            for name in files:
                (stage / name).replace(directory / name)
            record = stage / "runtime.json"
            record.write_text(json.dumps(dict(inputs=updated, outputs=outputs)))
            record.replace(marker)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    parser.add_argument("--bundle-filters", action="store_true",
                        help="print runtime map filters without cooking")
    args = parser.parse_args()
    game = args.game.resolve()
    if args.bundle_filters:
        print("\n".join(bundle_filters(game)))
    else:
        for plan in plans(game):
            prepare(plan, game / "data/maps" / plan.stem.lower())
        prepare_photos(game)
