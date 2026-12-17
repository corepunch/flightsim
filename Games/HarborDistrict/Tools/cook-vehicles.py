#!/usr/bin/env python3
"""Build a fitted vehicle, the car lineup or the complete Harbor fleet."""
import argparse
from concurrent.futures import ProcessPoolExecutor
import json
from pathlib import Path

from panel_car.box_asset import cook, lineup
from panel_car.bus import buses
from panel_car.layout import BodyStyle
from panel_car.rail import rail_coach


def fleet(folder, cars):
    folder.mkdir(parents=True, exist_ok=True)
    with ProcessPoolExecutor(max_workers=3) as pool:
        jobs = [pool.submit(cook, folder, style, name) for name,style in cars]
        models = [job.result() for job in jobs]
    (folder/"fleet.json").write_text(json.dumps(models,indent=2)+"\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--profile", type=Path)
    mode.add_argument("--lineup", action="store_true")
    mode.add_argument("--rail", action="store_true",help="cook the rail coach to the output directory")
    args = parser.parse_args()
    if args.profile:
        cook(args.output, BodyStyle(**json.loads(args.profile.read_text())), args.profile.stem)
    elif args.rail:
        rail_coach(args.output)
    elif args.lineup:
        fleet(args.output, lineup())
        buses(args.output)
    else:
        cook(args.output)
        fleet(args.output/"Lineup", lineup())
        buses(args.output/"Lineup")
        rail_coach(args.output/"Rail")
