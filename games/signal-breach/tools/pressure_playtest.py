#!/usr/bin/env python3
"""Replay Pressure Lock with the native game rules, before any lighting bake."""
import argparse
import base64
import json
from pathlib import Path
import subprocess
import tempfile

import cold_return
from cold_return_tactics import CELL, compile_grid

TOOLS = Path(__file__).resolve().parent
GAME = TOOLS.parent
ROOT = GAME.parents[1]
ROUTES = ("none", "door", "service", "freight")
STYLES = ("rush", "balanced", "cautious")


def compile_bot(binary):
    subprocess.run(["clang", "-O2", "-Wall", "-Werror", "-fobjc-arc", "-framework", "Foundation",
                    TOOLS/"BreachPlaytest.m", GAME/"cgame/BreachBoard.m", GAME/"game/BreachTactics.m",
                    ROOT/"plugins/grid/game/Grid.m", "-o", binary], check=True)


def lanes(grid):
    """Identify passages by their continuous open edges, left to right on the first deck leg."""
    doors = grid["doorEdges"]
    row = doors[0][1]
    width = grid["width"]
    result = [0]*width
    for x, z, nx, nz in doors:
        if (z, nx, nz) != (row, x, row+1):
            raise ValueError("Expected a single transverse Pressure Lock door")
        result[x] = 1
    passage = 1
    for x in range(width):
        i = row*width+x
        if abs(grid["origin"][0]+CELL*x) > 12 or grid["edges"][i] & 4 or grid["edges"][i+width] & 1:
            continue
        if not result[x]:
            if not x or result[x-1] < 2:
                passage += 1
            if passage >= len(ROUTES):
                raise ValueError("Unclassified extra crossing in Pressure Lock")
            result[x] = passage
    return result


def zone_stats(records, grid):
    """Fixed world-space bands keep comparisons stable when cells change between builds."""
    areas = {"entry": set(), "center": set(), "freight": set(), "lock": set()}
    for index in range(len(grid["tiles"])):
        z, x = divmod(index, grid["width"])
        x, z = grid["origin"][0]+x*CELL, grid["origin"][1]+z*CELL
        if abs(x) > 12 or not -15 <= z <= 15:
            continue
        name = "entry" if z > 0 else "freight" if x >= 4.5 else "center" if z >= -6 else "lock"
        areas[name].add(index)
    return {name: dict(
        visited=sum(not cells.isdisjoint(r["steps"]) for r in records),
        **{key: sum(i in cells for r in records for i in r[key])
           for key in ("attacks", "incoming", "protected")}) for name, cells in areas.items()}


def summarize(records, grid=None):
    wins = [r for r in records if r["success"]]
    lost = sum(r["lost"] for r in records)
    n = len(records)
    result = dict(runs=n, success=len(wins), loss=lost, timeout=n-lost-len(wins),
                  turns=sum(r["turn"] for r in wins)/len(wins) if wins else None,
                  damage=sum(r["damage"] for r in records)/n,
                  opened=sum(r["opened"] for r in records),
                  routes={name: sum(r["route"] == i for r in records) for i, name in enumerate(ROUTES)})
    if grid:
        for key in ("visits", "attacks", "incoming", "protected"):
            counts = [0]*len(grid["tiles"])
            for r in records:
                for cell in (set(r["steps"]) if key == "visits" else r[key]):
                    counts[cell] += 1
            result[key] = counts
        result["styles"] = {name: summarize(records[i::3]) for i, name in enumerate(STYLES) if i < n}
        result["zones"] = zone_stats(records, grid)
    return result


def assess(binary, grid, label, runs, seed, limit):
    routes = lanes(grid)
    probes = [0]+sorted(set(routes)-{0})
    if 1 in probes and 3 in probes:
        probes.append(4)
    request = dict(grid=grid, lanes=routes, probes=probes, seed=seed, runs=runs, limit=limit)
    proc = subprocess.run([binary], input=json.dumps(request), text=True, stdout=subprocess.PIPE,
                          check=True, timeout=max(30, runs))
    rows = [json.loads(line) for line in proc.stdout.splitlines()]
    if len(rows) != len(probes)*runs:
        raise ValueError("Incomplete simulation batch")
    board = dict(label=label, grid=grid, stats=summarize(rows[:runs], grid), probes={},
                 seed=seed, limit=limit, warnings=[], failures=[])
    for j, probe in enumerate(probes[1:], 1):
        batch = rows[j*runs:(j+1)*runs]
        if probe == 4:
            if any(r["crossed"] & ~((1 << 1) | (1 << 3)) for r in batch):
                raise ValueError("Split squad used an unassigned crossing")
            board["probes"]["split"] = summarize(batch, grid)
            board["probes"]["split"]["both"] = sum(
                r["success"] and r["crossed"] == (1 << 1 | 1 << 3) for r in batch)
            continue
        name = ROUTES[probe]
        if any(r["route"] not in (0, probe) or (r["success"] and r["route"] != probe) for r in batch):
            raise ValueError("Invalid probe crossing: "+name)
        board["probes"][name] = summarize(batch, grid)
        if not board["probes"][name]["success"]:
            board["failures"].append("No successful probe: "+name)
        if not board["stats"]["routes"][name]:
            board["warnings"].append("Never first in free play: "+name)
    if not board["stats"]["success"]:
        board["failures"].append("Squad never reached checkpoint")
    if board["stats"]["timeout"]:
        board["warnings"].append("Turn limit reached in free play")
    if not sum(board["stats"]["protected"]):
        board["warnings"].append("No hits mitigated by low cover in free play")
    return board


def load_grid(path):
    if path:
        deck = json.loads(path.read_text())
        return deck["tactics"] if "tactics" in deck else deck
    return compile_grid(cold_return.load())


def overview(path):
    """Embed a reduced copy of the square game capture in the offline report."""
    with tempfile.TemporaryDirectory() as work:
        image = Path(work)/"map.jpg"
        subprocess.run(["sips", "-Z", "1440", "-s", "format", "jpeg", "-s", "formatOptions",
                        "90", path, "--out", image], check=True, stdout=subprocess.DEVNULL)
        from PIL import Image
        with Image.open(image) as frame:
            if frame.width != frame.height:
                raise ValueError("Use a square --breach-pressure-overview capture")
        return "data:image/jpeg;base64,"+base64.b64encode(image.read_bytes()).decode("ascii")


def publish(out, boards, images):
    out.mkdir(parents=True, exist_ok=True)
    data = json.dumps(boards, ensure_ascii=False, separators=(",", ":"))
    template = (TOOLS/"pressure_report.html").read_text()
    display = [dict(board, frame=overview(image) if image else None)
               for board, image in zip(boards, images)]
    payload = json.dumps(display, ensure_ascii=False, separators=(",", ":"))
    (out/"report.html").write_text(template.replace("__BOARDS__", payload.replace("<", r"\u003c")))
    (out/"report.json").write_text(data)
    for i, board in enumerate(boards):
        name = "current" if i == len(boards)-1 else "baseline"
        (out/(name+".json")).write_text(json.dumps(board["grid"]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--before", type=Path, help="prior board snapshot or staged cold-return.json")
    parser.add_argument("--deck", type=Path, help="current snapshot or staged deck (default: compile live plan)")
    parser.add_argument("--overview", type=Path, help="matching square --breach-pressure-overview frame")
    parser.add_argument("--before-overview", type=Path, help="matching frame for --before")
    parser.add_argument("--runs", type=int, default=60, help="runs per scenario, rotating three policies")
    parser.add_argument("--seed", type=int, default=1729)
    parser.add_argument("--limit", type=int, default=16)
    parser.add_argument("--out", type=Path, default=ROOT/"build/SignalBreach/Private/Playtest")
    args = parser.parse_args()
    if not (1 <= args.runs <= 10000 and 1 <= args.limit <= 100 and 0 <= args.seed < 2**32):
        parser.error("Expected 1..10000 runs, 1..100 turns and an unsigned 32-bit seed")
    boards = []
    with tempfile.TemporaryDirectory() as work:
        binary = Path(work)/"play"
        compile_bot(binary)
        scenarios = [("До", args.before)] if args.before else []
        scenarios.append(("После" if args.before else "Pressure Lock", args.deck))
        for label, path in scenarios:
            board = assess(binary, load_grid(path), label, args.runs, args.seed, args.limit)
            boards.append(board)
            for name, result in {"free": board["stats"], **board["probes"]}.items():
                print(label, name, result["success"], "/", args.runs, "turns", result["turns"],
                      "hp lost", round(result["damage"], 2), result["routes"])
            for item in board["warnings"]+board["failures"]:
                print(label, item)
    publish(args.out, boards, [args.before_overview, args.overview][-len(boards):])
    return int(bool(boards[-1]["failures"]))


if __name__ == "__main__":
    raise SystemExit(main())
