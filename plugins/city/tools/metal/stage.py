#!/usr/bin/env python3
"""Cook and stage city packs for games using the Metal world pass."""

import fcntl
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[4]
TOOL = ROOT / "plugins/city/tools/metal"
SHADERS = ROOT / "plugins/city/metal"
SHADER_SCRIPT = ROOT / "tools/build-city-shader.sh"
PACK = ("geometry.bin", "materials.bin", "textures.bin", "world.bin",
        "motion.bin", "signals.bin", "plans.plist")
GENERATED = "CityLibrary.metal"
LIBRARY = "City.metallib"


def digest(paths, *settings):
    fingerprint = hashlib.sha256()
    for setting in settings:
        fingerprint.update(str(setting).encode() + b"\0")
    for path in sorted(set(paths)):
        fingerprint.update(os.fsencode(path) + b"\0")
        with path.open("rb") as source:
            while block := source.read(1024 * 1024):
                fingerprint.update(block)
    return fingerprint.hexdigest()


def files_below(directory):
    for root, dirs, names in os.walk(directory):
        dirs[:] = [name for name in dirs if not name.startswith(".")]
        for name in names:
            if not name.startswith("."):
                path = Path(root) / name
                if path.is_file():
                    yield path


def complete(directory, names):
    return all((directory / name).is_file() and (directory / name).stat().st_size
               for name in names)


def sync_file(source, destination):
    if destination.exists():
        old, new = destination.stat(), source.stat()
        if (old.st_mtime_ns, old.st_size) == (new.st_mtime_ns, new.st_size):
            return
    with tempfile.TemporaryDirectory(prefix=".city-stage-", dir=destination.parent) as scratch:
        copy = Path(scratch) / destination.name
        subprocess.run(["cp", "-pc", source, copy], check=True)
        copy.replace(destination)


def build_cooker(cache):
    objects = cache / "Objects"
    out = cache / "Cooker"
    env = {key: value for key, value in os.environ.items()
           if not key.startswith(("CITY_", "HARBOR_"))
           and key not in {"MAKEFLAGS", "MFLAGS", "IPHONEOS_DEPLOYMENT_TARGET",
                           "TVOS_DEPLOYMENT_TARGET", "XROS_DEPLOYMENT_TARGET"}}
    env["SDKROOT"] = subprocess.check_output(
        ["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
    cooker = out / "cook"
    subprocess.run(["make", "-j3", "-f", TOOL / "Makefile", f"root={objects}",
                    f"out={out}", "empty_models=1", cooker], cwd=ROOT, env=env, check=True)
    return cooker, env


def cook(map_path, assets, directory, cooker, env):
    shader_sources = [*SHADERS.glob("*.metal"), *SHADERS.glob("*.metalh")]
    inputs = [cooker, Path(__file__), *shader_sources, *assets]
    stamp = directory / "cook.key"
    key = digest(inputs, map_path)
    if stamp.is_file() and stamp.read_text() == key and complete(directory, (*PACK, GENERATED)):
        return key
    print(f"Cooking Metal city {map_path.name}", flush=True)
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".cook-", dir=directory) as scratch:
        scratch = Path(scratch)
        settings = env | {"HARBOR_FIXED_HOUR": "12", "HARBOR_FIXED_WEATHER": "clear",
                          "CITY_VIEW_METRES": "525"}
        subprocess.run([cooker, map_path, scratch], cwd=ROOT, env=settings, check=True)
        if not complete(scratch, (*PACK, GENERATED)):
            raise ValueError(f"{map_path}: cooker did not produce the complete city pack")
        if digest(inputs, map_path) != key:
            raise ValueError(f"{map_path}: city inputs changed during cooking")
        for name in (*PACK, GENERATED):
            (scratch / name).replace(directory / name)
        (scratch / "cook.key").write_text(key)
        (scratch / "cook.key").replace(stamp)
    return key


def compile_library(directory, sdk, pack_key):
    sdk_path = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True).strip()
    compiler = Path(subprocess.check_output(["xcrun", "--sdk", sdk, "--find", "metal"], text=True).strip())
    sources = [SHADER_SCRIPT, directory / GENERATED, ROOT / "plugins/mesh/shaders/MeshShadow.metal",
               ROOT / "plugins/sky/shaders/HorizonTileSky.metal"]
    compiler_info = compiler.stat()
    key = digest(sources, pack_key, sdk_path, compiler, compiler_info.st_mtime_ns)
    output = directory / sdk / LIBRARY
    stamp = output.with_suffix(".key")
    if stamp.is_file() and stamp.read_text() == key and complete(output.parent, (LIBRARY,)):
        return output
    subprocess.run(["zsh", SHADER_SCRIPT, sdk, directory / GENERATED, output], cwd=ROOT, check=True)
    if not complete(output.parent, (LIBRARY,)):
        raise ValueError(f"Missing Metal city library at {output}")
    stamp.write_text(key)
    return output


def prune_packs(destination, maps):
    # Incremental Xcode builds reuse the bundle directory. Only retire
    # files belonging to a staged pack, never follow a development symlink.
    root = destination / "city"
    if not root.is_dir() or root.is_symlink():
        return
    for folder in root.iterdir():
        if folder.name in maps or folder.is_symlink() or not folder.is_dir():
            continue
        if not complete(folder, (*PACK, LIBRARY)):
            continue
        for name in (*PACK, LIBRARY):
            (folder / name).unlink()
        if not any(folder.iterdir()):
            folder.rmdir()


def stage(destination, cache, sdk, games):
    maps = {}
    for game in games:
        manifest = game / "game.json"
        if json.loads(manifest.read_text()).get("presentation", {}).get("metalCity") is not True:
            continue
        layouts = sorted((game / "data/maps").glob("*/layout.json"))
        if not layouts:
            raise ValueError(f"{game}: Metal city requires a cooked map")
        for layout in layouts:
            name = layout.parent.name
            if name in maps:
                raise ValueError(f"Multiple Metal city maps named {name}")
            maps[name] = (game, layout.parent)
    if not maps:
        prune_packs(destination, maps)
        return
    cache.mkdir(parents=True, exist_ok=True)
    with (cache / ".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        cooker, env = build_cooker(cache)
        for name, (game, map_path) in maps.items():
            # The cooker resolves facade sheets, decals and the sky from
            # the Buildings library, independently of the survey folder.
            assets = [game / "game.json", *files_below(game / "data"),
                      *files_below(ROOT / "plugins/buildings/textures"),
                      ROOT / "resources/texture-sets/registry.json", ROOT / "plugins/city/package.json"]
            directory = cache / "Packs" / game.name / name
            key = cook(map_path, assets, directory, cooker, env)
            library = compile_library(directory, sdk, key)
            output = destination / "city" / name
            output.mkdir(parents=True, exist_ok=True)
            for file in PACK:
                sync_file(directory / file, output / file)
            sync_file(library, output / LIBRARY)
        prune_packs(destination, maps)


if __name__ == "__main__":
    destination, cache, sdk, *games = sys.argv[1:]
    try:
        stage(Path(destination).resolve(), Path(cache).resolve(), sdk,
              [Path(game).resolve() for game in games])
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Metal city resources: {error}")
