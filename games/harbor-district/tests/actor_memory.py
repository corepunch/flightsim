"""Paired native Harbor display measurements. Run via Checks.mk actor-memory."""

import argparse
import json
import os
from pathlib import Path
import plistlib
from statistics import median
import subprocess
from tempfile import TemporaryDirectory


OMIT = {"none": "cars,people", "cars": "people", "people": "cars", "both": ""}
# A complete block balances both execution order and the preceding case.
ORDERS = (("none", "cars", "both", "people"), ("cars", "people", "none", "both"),
          ("people", "both", "cars", "none"), ("both", "none", "people", "cars"))
MEMORY = ("physicalBytes", "mallocLiveBytes", "deviceAllocatedBytes")
TIMES = ("tickMS", "drawGPUMS", "frameMS")
FIRST, WARM = "01-first-completed-frame", "02-twelfth-completed-frame"


def measure(args, case, reference=False):
    env = {k: v for k, v in os.environ.items() if not k.startswith(("HARBOR_", "CITY_"))}
    env.update(HARBOR_FIXED_HOUR="12", HARBOR_FIXED_WEATHER="clear", HARBOR_DISPLAY_REFERENCE=str(int(reference)),
               HARBOR_DISPLAY_LIBRARY=str(args.hud.resolve()), HARBOR_OMIT=OMIT.get(case, ""))
    library = case == "library"
    mode = "--character-library" if library else "--actor-cost"
    with TemporaryDirectory(dir=args.output) as folder:
        result = subprocess.run([args.review, args.map, folder, mode], env=env,
                                capture_output=True, text=True, timeout=180)
        if result.returncode:
            raise RuntimeError(f"{case} failed ({result.returncode})\n{result.stderr[-2000:]}")
        directory = Path(folder) if library else Path(folder) / "cycle-1"
        receipt = plistlib.loads((directory / "resident-stages.plist").read_bytes())
    return receipt


def summarize(case, receipt):
    actors = receipt["actors"]
    for group in ("cars", "people"):
        expected = case in (group, "both")
        for field in ("mounted", "views", "meshNodes"):
            if bool(actors[group][field]) != expected:
                raise ValueError(f"{case} has unexpected {group} {field}")
    rows = receipt["actorFrames"]
    if len(rows) != 120 or receipt["retainedOwners"] or any(
            len(row) != 6 or min(row[:3]) <= 0 or row[-1] <= 0 for row in rows):
        raise ValueError(f"Incomplete motion or teardown for {case}")
    if receipt["initialState"] == receipt["finalState"]:
        raise ValueError("Simulation did not advance")
    columns = list(zip(*rows))
    stats = {key: max(receipt[FIRST][key], receipt[WARM][key], max(column))
             for key, column in zip(MEMORY, columns)}
    stats.update({key: median(column) for key, column in zip(TIMES, columns[3:])})
    stats["p95FrameMS"] = sorted(columns[5])[113]  # 114th of 120, nearest rank
    stats.update(firstBytes=receipt[FIRST]["physicalBytes"], highWaterBytes=receipt["highWaterBytes"],
                 endBytes=receipt["turn-360"]["physicalBytes"], releasedBytes=receipt["unloaded"]["physicalBytes"])
    return stats


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("review", "map", "hud", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--compare", action="store_true", help="pair the linked SceneKit control with each Metal run")
    parser.add_argument("--rounds", type=int, default=4)
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("--rounds must be positive")
    args.output.mkdir(parents=True, exist_ok=True)
    arms = ("metal", "scene") if args.compare else ("metal",)
    results = {arm: [] for arm in arms}
    reference = None
    for index in range(args.rounds):
        library = measure(args, "library")
        for arm in arms:
            results[arm].append(dict(runs={}, library=library))
        for order, case in enumerate(ORDERS[index % len(ORDERS)]):
            for arm in (arms if (index + order) % 2 == 0 else arms[::-1]):
                receipt = measure(args, case, arm == "scene")
                if receipt["cityRenderer"] != arm or (arm == "metal") != ("cityMetal" in receipt):
                    raise ValueError(f"{case} did not use the requested {arm} city")
                for key in ("initialState", "finalState", "cameraPath"):
                    receipt[key] = receipt[key].hex()
                matched = {k: receipt[k] for k in ("device", "roster", "cityView", "scenario",
                                                   "initialState", "finalState", "cameraPath")}
                if reference is None:
                    reference = matched
                if matched != reference or receipt["roster"]["manifestSHA256"] != library["manifestSHA256"]:
                    raise ValueError(f"{case} changed the roster, display, camera or world state")
                stats = summarize(case, receipt)
                results[arm][-1]["runs"][case] = dict(stats=stats, receipt=receipt)
                print(f"Round {index+1} {arm} {case:6}  {stats['physicalBytes']/1e6:.2f} MB  "
                      f"{stats['frameMS']:.2f} ms", flush=True)
    for arm, rounds in results.items():
        name = "actors.json" if arm == "metal" else "scene.json"
        report(args.output / name, arm, reference, rounds)
    if args.compare:
        delta = {case: {key: median(m["runs"][case]["stats"][key] - s["runs"][case]["stats"][key]
                                    for m, s in zip(results["metal"], results["scene"]))
                        for key in stats} for case in OMIT}
        (args.output / "metal-minus-scene.json").write_text(json.dumps(delta, indent=2) + "\n")


def report(path, arm, reference, rounds):
    def paired(case, base=None):
        return {key: median(r["runs"][case]["stats"][key] -
                            (r["runs"][base]["stats"][key] if base else 0) for r in rounds)
                for key in rounds[0]["runs"][case]["stats"]}

    # Show each contribution in both contexts. Driver pages, heaps and shared
    # resources can overlap, so the two marginal effects need not add up.
    medians = {case: paired(case) for case in OMIT}
    deltas = {f"{case}-{base}": paired(case, base) for case, base in
              (("cars", "none"), ("people", "none"), ("both", "people"),
               ("both", "cars"), ("both", "none"))}
    common = {key: median(r["library"]["loaded"][key] - r["library"]["before"][key]
                          for r in rounds) for key in MEMORY}
    output = dict(renderer=arm, scenario=reference, medians=medians, pairedDeltas=deltas,
                  libraryLoad=common, columns=MEMORY + TIMES, rounds=rounds)
    path.write_text(json.dumps(output, separators=(",", ":")) + "\n")
    print(f"{arm} paired changes in decimal MB and milliseconds")
    print("case              physical   malloc    Metal    frame   draw GPU")
    for case, stats in deltas.items():
        print(f"{case:16} " + "".join(f"{stats[k]/1e6:9.2f}" for k in MEMORY) +
              f"{stats['frameMS']:9.2f}{stats['drawGPUMS']:9.2f}")
    print(f"Separate common cast load {common['physicalBytes']/1e6:.2f} MB physical")


if __name__ == "__main__":
    main()
