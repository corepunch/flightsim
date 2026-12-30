"""List assets on a local Dethkarz PC disc or write only the requested exports."""

import argparse
import csv
import hashlib
import re
import struct
import sys
import tempfile
import zipfile
from fnmatch import fnmatchcase
from pathlib import Path

from catalog import write_catalog
from disc import open_disc
from library import Library, TEXTURE_FIELDS
from models import MATERIAL_FIELDS, MODEL_FIELDS, car, track


def find_iso():
    matches = list(Path("/Volumes").glob("*/Dethkarz.iso"))
    if len(matches) != 1:
        raise ValueError("Specify --iso PATH to select a Dethkarz.iso")
    return matches[0]


def selection(library, kind, pattern):
    for group, assets in library.assets.items():
        if kind in (group, "all"):
            for name in sorted(assets):
                if fnmatchcase(name.lower(), pattern.lower()):
                    yield group, name, assets[name]


def table(path, fields, rows):
    with path.open("w", newline="", encoding="utf-8") as file:
        writer = csv.writer(file)
        writer.writerow(fields)
        writer.writerows(rows)


def routes(library, label, source, output):
    folder = output / "routes"
    folder.mkdir(exist_ok=True)
    prefix = label.lower()
    lines = library.read(source).decode("latin1").splitlines()
    grid = []
    active = False
    for line in lines:
        line = line.strip()
        if line.startswith("#"):
            active = line.lower() == "#gridpositions"
        elif active and line and not line.startswith("!"):
            row = re.split(r"[\s,]+", line)
            if len(row) != 3:
                raise ValueError(f"Bad grid position in {source}")
            grid.append(row)
    if not grid:
        raise ValueError(f"Missing starting grid in {source}")
    table(folder / f"{prefix}_grid.csv", ["source_x", "source_y", "source_z"], grid)
    fields = ["x", "y", "z"] + [f"f{i:02}" for i in range(3, 12)]
    for rail in ("dethkar1", "dethkar2"):
        data = library.read(Path(source).with_name(rail + ".rail"))
        size = len(data) - 4
        if size <= 0 or size % 48 or struct.unpack_from("<I", data)[0] != size:
            raise ValueError(f"Bad rail size in {label}/{rail}")
        rows = struct.iter_unpack("<12f", memoryview(data)[4:])
        table(folder / f"{prefix}_{rail}.csv", fields, rows)


def originals(library, output):
    with (output / "originals.sha256").open("w", encoding="utf-8") as ledger:
        for name in library.originals:
            data = library.read(name)
            target = output / "originals" / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            print(hashlib.sha256(data).hexdigest(), " originals/" + name, file=ledger)


def model(library, group, name, source):
    scene = (track if group == "tracks" else car)(library, name, source)
    for _, _, stem, _, _, status in scene.bindings:
        if status == "unresolved":
            print(f"{name} has no matching texture for {stem}", file=sys.stderr)
    return scene


def export(library, selected, output, complete, raw):
    textures, models, materials = [], [], []
    for group, name, source in selected:
        if group == "textures":
            textures.append(library.export_png(source, output))
            continue
        scene = model(library, group, name, source)
        path = f"{group}/{name}.glb"
        (output / group).mkdir(exist_ok=True)
        with (output / path).open("wb") as file:
            scene.write(file)
        models.append(scene.summary(path))
        materials.extend(scene.bindings)
        if group == "tracks":
            routes(library, name, source, output)
    if textures:
        table(output / "textures.csv", TEXTURE_FIELDS, textures)
    if models:
        table(output / "models.csv", MODEL_FIELDS, models)
        table(output / "materials.csv", MATERIAL_FIELDS, materials)
    if raw:
        originals(library, output)
    if complete:
        write_catalog(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", choices=("textures", "cars", "tracks", "all"))
    parser.add_argument("pattern", nargs="?", default="*", help="case-insensitive name or quoted glob")
    parser.add_argument("--iso", type=Path, help="default is the only /Volumes/*/Dethkarz.iso")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--out", type=Path, help="export into a new directory (default is list only)")
    mode.add_argument("--stdout", action="store_true", help="write one GLB or PNG to a pipe")
    parser.add_argument("--originals", action="store_true", help="also save raw sources with all --out")
    args = parser.parse_args()
    if args.kind == "all" and args.pattern != "*":
        parser.error("Choose textures, cars or tracks to select by name")
    if args.originals and not (args.out and args.kind == "all"):
        parser.error("--originals requires all --out")
    if args.stdout and sys.stdout.isatty():
        parser.error("Redirect binary --stdout to a file or pipe")
    if args.out and args.out.exists() and (not args.out.is_dir() or any(args.out.iterdir())):
        parser.error(f"Output must be new or empty to protect existing files in {args.out}")
    iso = args.iso or find_iso()
    with open_disc(iso) as archive:
        library = Library(iso, archive)
        items = list(selection(library, args.kind, args.pattern))
        if not items:
            parser.error(f"No match for {args.pattern!r}")
        if args.stdout:
            if len(items) != 1:
                parser.error(f"--stdout needs one match, got {len(items)}")
            group, name, source = items[0]
            if group == "textures":
                sys.stdout.buffer.write(library.png(source)[0])
            else:
                model(library, group, name, source).write(sys.stdout.buffer)
        elif args.out:
            args.out.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(dir=args.out.parent, prefix=".dethkarz-") as temp:
                export(library, items, Path(temp), args.kind == "all", args.originals)
                Path(temp).rename(args.out)
            print(f"Exported {len(items)} assets to {args.out}")
        else:
            for _, name, _ in items:
                print(name)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, zipfile.BadZipFile, ModuleNotFoundError) as error:
        sys.exit(f"dethkarz: {error}")
