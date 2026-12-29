#!/usr/bin/env python3
"""Compare --textures audits from the same Metal pack with occlusion off and on."""

import argparse
import hashlib
import json
from pathlib import Path
from statistics import mean

from PIL import Image, ImageChops


def load(folder):
    rows = json.loads((folder / "texture-frames.json").read_text())
    if [r["frame"] for r in rows] != list(range(121)):
        raise ValueError(f"{folder} needs the complete route including launch")
    return rows


def pixels(folder, row):
    data = (folder / f"native-{row['frame']}.bgra").read_bytes()
    if hashlib.sha256(data).hexdigest() != row["sha256"]:
        raise ValueError(f"Stale pixels in {folder} at frame {row['frame']}")
    return Image.frombytes("RGBA", (1280, 768), data, "raw", "BGRA")


def check_stream(trial, streamed):
    # A missing hidden mesh can no longer force a higher resolution on a
    # shared map. Check the actual output and visible bindings independently.
    changed = 0
    for a, b in zip(trial, streamed):
        x, y = a["visibility"], b["visibility"]
        same = ("objects", "hidden", "queries", "depthDraws", "depthTriangles", "shadows",
                "shadowTriangles", "rangeQueries", "rangeTriangles", "probeTriangles", "submitted")
        if (any(x[k] != y[k] for k in same)
                or x["draws"] - x["skipped"] != y["draws"] - y["skipped"]
                or x["triangles"] - x["removed"] != y["triangles"] - y["removed"]
                or any(a[k] != b[k] for k in ("color", "cutout", "sha256"))):
            raise ValueError(f"Early visibility changed frame {a['frame']}")
        for key in map(str, b["color"]):
            if a["baseMips"].get(key, 0) != b["baseMips"].get(key, 0):
                changed += 1
    jobs = [sum(r["visibility"]["generated"] for r in run[1:]) for run in (trial, streamed)]
    if jobs[1] >= jobs[0]:
        raise ValueError("No generation jobs saved on the Smena route")
    return dict(generated=jobs, changedMipBindings=changed, exactFrames=len(streamed))


def compare(before, after, stream=None):
    reference, trial = load(before), load(after)
    differences = []
    for a, b in zip(reference, trial):
        x, y = a["visibility"], b["visibility"]
        frame = a["frame"]
        if x["queries"] or x["skipped"] or x["depthDraws"] or not y["queries"]:
            raise ValueError(f"Expected off and buildings in that order at frame {frame}")
        if any(x[k] != y[k] for k in ("objects", "draws", "triangles", "shadows", "shadowTriangles")):
            raise ValueError(f"Route geometry changed at frame {frame}")
        if a["cutout"] != b["cutout"] or not set(b["color"]).issubset(a["color"]):
            raise ValueError(f"Unexpected texture bindings at frame {frame}")
        for key in map(str, b["color"] + b["cutout"]):
            if a["baseMips"].get(key, 0) != b["baseMips"].get(key, 0):
                raise ValueError(f"Visible mip changed at frame {frame}, texture {key}")
        if a["sha256"] == b["sha256"]:
            continue
        d = ImageChops.difference(pixels(before, a), pixels(after, b))
        r, g, blue, alpha = d.split()
        error = ImageChops.lighter(ImageChops.lighter(r, g), ImageChops.lighter(blue, alpha))
        hist = error.histogram()
        differences.append(dict(frame=frame, pixels=sum(hist[1:]), above8=sum(hist[9:]),
                                maximum=error.getextrema()[1]))

    # Exclude launch and warmup. Include the sky, shadows and every visibility draw.
    counts = [row["visibility"] for row in trial[1:]]
    average = {k: mean(row[k] for row in counts) for k in counts[0]}
    total = average["draws"] + average["shadows"] + 1
    net = (average["submitted"] + average["shadows"] + 1 + average["queries"] +
           average["rangeQueries"] + average["depthDraws"])
    if not average["hidden"] or net >= total:
        raise ValueError("No net reduction in draw calls")
    early = check_stream(trial, load(stream)) if stream else None
    return dict(average=average, before=total, after=net, changes=differences, stream=early,
                changedPixels=sum(row["pixels"] for row in differences),
                above8=sum(row["above8"] for row in differences),
                maximum=max((row["maximum"] for row in differences), default=0))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--stream", type=Path, help="Optional early generation audit")
    args = parser.parse_args()
    report = compare(args.before, args.after, args.stream)
    print(json.dumps(report, indent=2))
    if report["above8"]:
        raise SystemExit("Channel error exceeds the route image tolerance of 8/255")
