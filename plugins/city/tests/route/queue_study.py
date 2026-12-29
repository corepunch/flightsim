#!/usr/bin/env python3
"""Measure the queue-lifetime OS charge independently of the Metal resource ledger."""
import argparse
import json
import os
from pathlib import Path
from statistics import mean

import memory

OWNED = "Owned physical footprint (unmapped)"
# Each tuple gives the retained triangle percentage and maximum slices per draw.
# Zero percent keeps a single triangle. No index stream is rewritten.
FULL = (100, 1)
CASES = (
    ("full", FULL, FULL),
    ("color-one", (0, 1), FULL),
    ("color-quarter", (25, 1), FULL),
    ("color-half", (50, 1), FULL),
    ("color-three-quarters", (75, 1), FULL),
    ("shadow-one", FULL, (0, 1)),
    ("both-one", (0, 1), (0, 1)),
    ("color-split", (100, 4), FULL),
    ("shadow-split", FULL, (100, 4)),
)


def check(reference, frames, color, shadow):
    # Compare every matching camera, including startup and warmup. A test
    # binary with the overrides compiled out must not produce a valid sweep.
    if len(reference) != len(frames):
        raise ValueError("Incomplete queue replay")
    for prefix, calls, (percent, slices) in (
            ("color", "draws", color), ("shadow", "shadow_draws", shadow)):
        field = prefix + "_triangles"
        for a, b in zip(reference, frames):
            if (a["step"], a["frame"], a["vertex_count"], a["index_count"]) != (
                    b["step"], b["frame"], b["vertex_count"], b["index_count"]):
                raise ValueError("Queue replay changed route or geometry")
            if a["step"] < 0:
                continue
            if (not a[calls] <= b[calls] <= slices * a[calls]
                    or not b[calls] <= b[field] <= a[field]
                    or (percent == 100 and b[field] != a[field])
                    or (percent == 0 and b[field] != a[calls])):
                raise ValueError(f"{prefix} workload mismatch at step {a['step']}")
        if percent < 100 and not any(b[field] < a[field] for a, b in zip(reference, frames)):
            raise ValueError(f"{prefix} triangle control had no effect")
        if slices > 1 and not any(b[calls] > a[calls] for a, b in zip(reference, frames)):
            raise ValueError(f"{prefix} draw split had no effect")


def summarize(result):
    os_rows = result["os"]
    charges = {step: row["categories"].get(OWNED, 0) for step, row in os_rows.items()}
    if not charges["-4"]:
        raise ValueError(f"Missing queue-lifetime OS charge ({OWNED})")
    motion = [row for row in result["frames"] if row["frame"] > 0]
    keys = ("draws", "color_triangles", "shadow_draws", "shadow_triangles")
    return dict(mean={k: mean(r[k] for r in motion) for k in keys},
                maximum={k: max(r[k] for r in motion) for k in keys},
                owned_bytes=charges, sampled_peak_bytes=max(charges.values()),
                retained_bytes=charges["-4"], released_bytes=charges["-4"] - charges["-5"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native", type=Path, default=Path("build/CityRoute/native-queue"))
    parser.add_argument("--output", type=Path, default=Path("build/CityRoute/QueueRun"))
    parser.add_argument("--occlusion", choices=("stream", "buildings", "off"), default="stream")
    args = parser.parse_args()
    output = memory.ROOT / args.output / args.occlusion
    env = os.environ.copy()
    env["CITY_OCCLUSION"] = args.occlusion
    if any(key in env for key in ("CITY_BUILDING_SHADOWS", "CITY_ROUTE_PIXELS")):
        parser.error("Use the standard sun map route without pixel capture")
    report = {}
    print("case                   color draws / triangles   shadow draws / triangles   owned MB at -4 / -5")
    for name, color, shadow in CASES:
        env["CITY_QUEUE_COLOR"] = "%d,%d" % color
        env["CITY_QUEUE_SHADOW"] = "%d,%d" % shadow
        result = memory.measure(args.native, output / name, env)
        if name == "full":
            reference = result["frames"]
        check(reference, result["frames"], color, shadow)
        row = report[name] = summarize(result)
        avg = row["mean"]
        print(f"{name:23}{avg['draws']:6.0f} / {avg['color_triangles']:9.0f}       "
              f"{avg['shadow_draws']:6.0f} / {avg['shadow_triangles']:9.0f}       "
              f"{row['retained_bytes']/1e6:6.2f} / {row['owned_bytes']['-5']/1e6:.2f}", flush=True)
    (output / "queue.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
