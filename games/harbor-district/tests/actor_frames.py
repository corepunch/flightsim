#!/usr/bin/env python3
"""Compare matched native display captures without timing image readback."""

import argparse
import json
from pathlib import Path
import plistlib
from statistics import mean

from PIL import Image, ImageChops, ImageStat


def compare(before, after):
    folders = [arm / "cycle-1" for arm in (before, after)]
    receipts = [plistlib.loads((f / "resident-stages.plist").read_bytes()) for f in folders]
    if any(r["cityRenderer"] != "metal" or "cityMetal" not in r for r in receipts):
        raise ValueError("Both captures must use the production Metal city")
    for key in ("device", "roster", "scenario", "cameraPath", "initialState", "finalState", "presentation"):
        if receipts[0][key] != receipts[1][key]:
            raise ValueError(f"Unmatched display captures for {key}")
    for receipt in receipts:
        view = receipt["cityView"]
        if not all(key in view for key in ("metres", "shadowMetres")):
            raise ValueError("Capture is missing city view distance measurements")
    view_fields = ("metres", "shadowMetres", "castsShadow")
    if any(tuple(r["cityView"][key] for key in view_fields) !=
           tuple(receipts[0]["cityView"][key] for key in view_fields) for r in receipts[1:]):
        raise ValueError("Unmatched city view or shadow distance")

    # Geometry counters can change when a model's triangulation changes. Match
    # the actor population and LOD state that determine the captured frames.
    def actor_state(actors):
        stable = {key: actors[key] for key in ("traffic", "moving", "peakOccupants") if key in actors}
        for group in ("cars", "people", "occupants"):
            if group in actors:
                stable[group] = {key: actors[group][key] for key in ("views", "mounted", "near")
                                 if key in actors[group]}
        return stable

    if actor_state(receipts[0]["actors"]) != actor_state(receipts[1]["actors"]):
        raise ValueError("Unmatched actor population or LOD state")
    config = receipts[0]["scenario"]
    size = config["width"], config["height"]
    rows = []
    for step in range(0, 121, 10):
        pictures = []
        for folder in folders:
            path = folder / f"frame-{step:03d}.png"
            with Image.open(path) as image:
                if image.size != size:
                    raise ValueError(f"Unexpected size in {path}")
                pictures.append(image.convert("RGB"))
        diff = ImageChops.difference(*pictures)
        red, green, blue = diff.split()
        histogram = ImageChops.lighter(red, ImageChops.lighter(green, blue)).histogram()
        rows.append(dict(step=step, meanAbsoluteRGB=mean(ImageStat.Stat(diff).mean),
                         pixelsOver12=sum(histogram[13:]) / sum(histogram),
                         meanSignedRGB=mean(ImageStat.Stat(pictures[1]).mean) -
                                       mean(ImageStat.Stat(pictures[0]).mean)))
    averages = {k: mean(r[k] for r in rows) for k in ("meanAbsoluteRGB", "pixelsOver12", "meanSignedRGB")}
    return dict(size=size, frames=rows, averages=averages)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("before", "after", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    result = compare(args.before, args.after)
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(f"{len(result['frames'])} matched frames, mean absolute channel error "
          f"{result['averages']['meanAbsoluteRGB']:.3f}/255, "
          f"{result['averages']['pixelsOver12']:.2%} of pixels exceed 12 in any channel")
