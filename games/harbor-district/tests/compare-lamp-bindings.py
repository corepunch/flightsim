"""Compare the native Harbor lamp material experiment on matched startup frames."""
import json
import plistlib
import statistics
import sys
from pathlib import Path


def material_allocations(folder, stage):
    rows = json.loads((folder / f"{stage}.json").read_bytes())
    material = [row for stack, row in rows.items() if "renderResourceForMaterial:" in stack]
    return {key: sum(row[key] for row in material) for key in
            ("buffers", "payloadBytes", "allocatedBytes", "survivedFirstFrame")}


def receipt(folder):
    return plistlib.loads((folder / "resident-stages.plist").read_bytes())


def compare_pixels(control, candidate):
    assert len(control) == len(candidate) == 1280 * 768 * 4
    changed = peak = total = 0
    for i in range(0, len(control), 4):
        before, after = control[i:i + 4], candidate[i:i + 4]
        if before == after:
            continue
        deltas = [abs(a - b) for a, b in zip(before, after)]
        changed += 1
        peak = max(peak, *deltas)
        total += sum(deltas)
    return dict(changedPixels=changed, peakChannelDelta=peak, meanAbsoluteChannelDelta=total / len(control))


def main(root):
    print("### Native Harbor lamp binding trial")
    print()
    metrics = ("physicalBytes", "mallocLiveBytes", "deviceAllocatedBytes")
    for arm in ("control", "candidate"):
        launches = [receipt(root / f"noon-{n}-{arm}") for n in range(1, 4)]
        for launch in launches:
            assert launch["scenario"] == dict(width=1280, height=768, cars=330, npcs=121), launch["scenario"]
        for stage in ("01-first-completed-frame", "02-twelfth-completed-frame"):
            print(arm, stage, {key: statistics.median(x[stage][key] for x in launches) for key in metrics})
        print(arm, "median completed frame milliseconds",
              statistics.median(t for x in launches for t in x["completedFrameMilliseconds"][1:]))
        folder = root / f"ledger-{arm}"
        for stage in ("GPU-first", "GPU-twelfth", "GPU-after-review-pool"):
            values = material_allocations(folder, stage)
            assert values["buffers"] > 0 or stage == "GPU-after-review-pool", values
            print(arm, stage, values)
        print(arm, "SceneKit mounted identities and aliases", (folder / "material-aliases.json").read_text())
        route = receipt(root / f"route-{arm}")
        for stage in ("08-returned-CPU-before-draw",):
            print(arm, stage, {key: route[stage][key] for key in metrics})
    for hour in (12, 0):
        displacements = [receipt(root / f"pixels-{hour}-{arm}")["playerDisplacementMeters"]
                         for arm in ("control", "candidate")]
        print("Player displacement in meters", hour, displacements)
        for frame in (0, 11):
            a, b = [(root / f"pixels-{hour}-{arm}" / f"frame-{frame}.bgra").read_bytes()
                    for arm in ("control", "candidate")]
            print("Pixel comparison", hour, frame, compare_pixels(a, b))


if __name__ == "__main__":
    main(Path(sys.argv[1]))
