#!/usr/bin/env python3
"""Generate a satellite-style ground map as reusable tiles. Requires NumPy and Pillow.

    generate-satellite-map.py generate build/SatelliteMap --seed 4
    generate-satellite-map.py compare reference.png build/SatelliteMap/hero.png sheet.png
"""

import argparse
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)

    make = commands.add_parser("generate", help="write tiles.png, layout.png, heightmap.png and previews")
    make.add_argument("output", type=Path)
    make.add_argument("--seed", type=int, default=4)
    make.add_argument("--supersample", type=int, choices=(1, 2, 3), default=2,
                      help="samples per texel while painting; 1 is a quick draft")
    make.add_argument("--relief", type=float, default=60, help="height of the base patch's highest hill, metres")

    sheet = commands.add_parser("compare", help="put a reference image and a generated one side by side")
    sheet.add_argument("reference", type=Path)
    sheet.add_argument("generated", type=Path)
    sheet.add_argument("output", type=Path)
    sheet.add_argument("--crop", type=int, nargs=4, metavar=("LEFT", "TOP", "WIDTH", "HEIGHT"))
    sheet.add_argument("--zoom", type=int, default=1, help="enlarge each texel this many times")

    args = parser.parse_args()
    # Comparing needs only Pillow, so NumPy is loaded for generating alone.
    if args.command == "generate":
        from satmap.generate import generate
        generate(args.output, args.seed, args.supersample, args.relief)
    else:
        from satmap.compare import side_by_side
        side_by_side(args.reference, args.generated, args.output, args.crop, args.zoom)


if __name__ == "__main__":
    main()
