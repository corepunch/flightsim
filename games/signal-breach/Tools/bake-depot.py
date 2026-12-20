#!/usr/bin/env python3
"""Build a lighting model from the depot's live placement data."""
import argparse
import subprocess
import sys
import tempfile
from pathlib import Path

GAME = Path(__file__).resolve().parents[1]
ROOT = GAME.parents[1]
TEXTURES = ROOT/"build/TextureCache/SignalBreach/textures"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    toolchain = parser.add_mutually_exclusive_group(required=True)
    toolchain.add_argument("--tools", type=Path, help="directory with qbsp3, qvis3 and qrad3")
    toolchain.add_argument("--q3map2", type=Path, help="q3map2 executable for Quake III BSP v46")
    parser.add_argument("--export-dir", type=Path, help="retain editable Quake III map and staged assets")
    parser.add_argument("--output", type=Path, default=GAME/"Environment"/"depot.bsp")
    parser.add_argument("--lightmap-density", type=float, default=1.0,
                        help="linear density multiplier (default: 1 for 25 cm samples on the playable route)")
    parser.add_argument("--lightmap-format", choices=("jpeg", "raw"),
                        help="Quake II output only: JPEG (default) or standard RGB")
    args = parser.parse_args()
    if args.q3map2 and args.lightmap_format:
        parser.error("--lightmap-format applies to --tools; Quake III embeds standard RGB lightmaps")
    if args.export_dir and not args.q3map2:
        parser.error("--export-dir requires --q3map2")
    subprocess.run([sys.executable, GAME/"Art/generate_textures.py", "--out", TEXTURES, "--if-needed"], check=True)
    with tempfile.TemporaryDirectory() as work:
        folder = Path(work)
        exporter = folder/"export-depot"
        subprocess.run(["clang","-fobjc-arc","-O2","-include","sources/Prefix.h","-Isources/shared",
                        GAME/"Tools/export-depot-lighting.m", GAME/"Native/BreachDepot.m", GAME/"Native/BreachDepotMesh.m",
                        GAME/"Native/BreachDepotServices.m", GAME/"Native/BreachEffectLight.m",
                        GAME/"Game/BreachRoute.m", *sorted((ROOT/"sources/world").glob("*.m")),"-framework","Cocoa","-framework","SceneKit","-framework","SpriteKit",
                        "-framework","CoreText","-framework","CoreGraphics","-framework","ImageIO",
                        "-o",exporter],cwd=ROOT,check=True)
        source = folder/"depot.json"
        with source.open("wb") as stream:
            subprocess.run([exporter, TEXTURES, *(["--patches"] if args.q3map2 else [])],cwd=ROOT,stdout=stream,check=True)
        if args.q3map2:
            command = [sys.executable, ROOT/"tools/bsp/compile_q3_world.py", source, args.output,
                       "--textures", TEXTURES, "--q3map2", args.q3map2,
                       "--lightmap-density", str(args.lightmap_density)]
            if args.export_dir:
                command.extend(["--export-dir", args.export_dir])
        else:
            command = [sys.executable, ROOT/"tools/bsp/compile_world.py", source, args.output,
                       "--textures", TEXTURES, "--tools", args.tools,
                       "--lightmap-density", str(args.lightmap_density), "--lightmap-format", args.lightmap_format or "jpeg"]
        subprocess.run(command, check=True)


if __name__ == "__main__":
    main()
