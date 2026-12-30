#!/usr/bin/env python3
"""Compare matched native display captures without timing image readback."""

import argparse
import json
from pathlib import Path
import plistlib
from statistics import mean

from PIL import Image, ImageChops, ImageStat


def compare(scene, metal):
    folders = [arm / "cycle-1" for arm in (scene, metal)]
    receipts = [plistlib.loads((f / "resident-stages.plist").read_bytes()) for f in folders]
    if [r["cityRenderer"] for r in receipts] != ["scene", "metal"]:
        raise ValueError("Expected the SceneKit reference and the Metal game")
    for key in ("device", "roster", "cityView", "scenario", "actors", "cameraPath",
                "initialState", "finalState", "presentation"):
        if receipts[0][key] != receipts[1][key]:
            raise ValueError(f"Unmatched display captures for {key}")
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
    for name in ("scene", "metal", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    result = compare(args.scene, args.metal)
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(f"{len(result['frames'])} matched frames, mean absolute channel error "
          f"{result['averages']['meanAbsoluteRGB']:.3f}/255, "
          f"{result['averages']['pixelsOver12']:.2%} of pixels exceed 12 in any channel")
