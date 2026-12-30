"""Native Harbor actor measurements on the production Metal path."""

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


def measure(args, case):
    env = {k: v for k, v in os.environ.items() if not k.startswith(("HARBOR_", "CITY_"))}
    env.update(HARBOR_FIXED_HOUR="12", HARBOR_FIXED_WEATHER="clear",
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
        fields = ("mounted", "views") if "meshNodes" not in actors[group] else ("mounted", "views", "meshNodes")
        for field in fields:
            if bool(actors[group][field]) != expected:
                raise ValueError(f"{case} has unexpected {group} {field}")
    metal = receipt.get("cityMetal", {})
    if "actorRenderer" in metal:
        if metal["actorRenderer"] != "metal" or not metal.get("actorDraws", 0) or not metal.get("actorTriangles", 0):
            raise ValueError(f"{case} did not submit native actors through Metal")
        daylight = receipt.get("cityView", {}).get("castsShadow", False)
        if bool(metal.get("vehicleCasters", 0)) != (daylight and case in ("cars", "both")):
            raise ValueError(f"{case} has unexpected native vehicle casters")
        if bool(metal.get("personCasters", 0)) != daylight:
            raise ValueError(f"{case} has unexpected native person casters")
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
    parser.add_argument("--rounds", type=int, default=4)
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("--rounds must be positive")
    args.output.mkdir(parents=True, exist_ok=True)
    rounds = []
    scenario = None
    for index in range(args.rounds):
        library = measure(args, "library")
        rounds.append(dict(runs={}, library=library))
        for case in ORDERS[index % len(ORDERS)]:
            receipt = measure(args, case)
            if receipt["cityRenderer"] != "metal" or "cityMetal" not in receipt:
                raise ValueError(f"{case} did not use the production Metal city")
            for key in ("initialState", "finalState", "cameraPath"):
                receipt[key] = receipt[key].hex()
            matched = {k: receipt[k] for k in ("device", "roster", "cityView", "scenario",
                                               "initialState", "finalState", "cameraPath")}
            if scenario is None:
                scenario = matched
            if matched != scenario or receipt["roster"]["manifestSHA256"] != library["manifestSHA256"]:
                raise ValueError(f"{case} changed the roster, display, camera or world state")
            stats = summarize(case, receipt)
            rounds[-1]["runs"][case] = dict(stats=stats, receipt=receipt)
            print(f"Round {index+1} metal {case:6}  {stats['physicalBytes']/1e6:.2f} MB  "
                  f"{stats['frameMS']:.2f} ms", flush=True)
    report(args.output / "actors.json", "metal", scenario, rounds)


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
