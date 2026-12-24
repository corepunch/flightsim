#!/usr/bin/env python3
"""Check or render selected Crosswind ships with the macOS studio renderer."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parents[3]
GAME = Path("games/crosswind-1944")
CACHE = ROOT / "build/crosswind-review"


def main():
    definitions = {p.stem: json.loads(p.read_text()) for p in (ROOT / GAME / "data/ships").glob("*.json")}
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true", help="Validate baked normals and UVs")
    mode.add_argument("--out", type=Path, help="Write four studio views per aircraft")
    parser.add_argument("ships", nargs="+", choices=sorted(definitions))
    args = parser.parse_args()
    subprocess.run(["make", "-j4", "-f", "Makefile", "-f", GAME / "tests/aircraft-review.mk",
                    "GAME=crosswind-1944", "aircraft-review"], cwd=ROOT, check=True)

    # NSBundle resolves resources beside the executable. Only stage what ShipView needs.
    with TemporaryDirectory(dir=CACHE) as directory:
        bundle = Path(directory)
        tool = bundle / "Review"
        shutil.copy2(CACHE / "Review", tool)
        models = bundle / GAME / "models"
        models.mkdir(parents=True)
        for folder in ("fonts", "shaders", "particles", "strings", "ui"):
            (bundle / folder).symlink_to(ROOT / "resources" / folder)
        for path in (GAME / "game.json", GAME / "data", GAME / "strings", Path("games/kestrel-frontier"),
                     Path("plugins/space/shaders"), Path("plugins/terrain/shaders")):
            (bundle / path).parent.mkdir(parents=True, exist_ok=True)
            (bundle / path).symlink_to(ROOT / path)
        objects = []
        for ship in dict.fromkeys(args.ships):
            definition = definitions[ship]
            objects.append(ROOT / GAME / "models" / (definition["mesh"] + ".obj"))
            texture = ROOT / GAME / "models" / (definition["texture"] + ".png")
            if not texture.is_file():
                parser.error(f"{ship} has no skin at {texture}")
            (models / texture.name).symlink_to(texture)
        subprocess.run([ROOT / "build/tools/BakeModels", "--scenekit", models, *objects], check=True)
        subprocess.run([tool, "--check" if args.check else args.out.resolve(), *args.ships], check=True)


if __name__ == "__main__":
    main()
