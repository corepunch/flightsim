#!/usr/bin/env python3
"""Compare live Harbor SceneKit and Metal route renders and timings."""
import argparse
import json
import math
import re
import os
import statistics
import subprocess
import sys
from pathlib import Path

W, H = 1280, 768
CAPTURE_SIZE = W * H * 4
METRICS = ("first_bytes", "warm_bytes", "finish_bytes", "first_gpu_bytes", "gpu_bytes",
           "finish_gpu_bytes", "peak_bytes", "submit_ms", "first_ms", "cpu_ms", "gpu_ms", "frame_ms", "p95_ms", "max_ms")
ROOT = Path(__file__).resolve().parents[4]
COMMAND = ["games/harbor-district/data/maps/smena", "build/CityRoute"]
DIRECT_RUN = "build/CityRoute/MemoryRun"
PACK_FILES = ("world.bin", "geometry.bin", "materials.bin", "City.metallib", "textures.bin", "plans.plist")
INVENTORY_CHECKPOINTS = (-2, 0, -1, 40, 70, 120)


def fail(message):
    print(f"compare: {message}", file=sys.stderr)
    raise SystemExit(1)


def env():
    result = os.environ.copy()
    result.update(HARBOR_FIXED_HOUR="12", HARBOR_FIXED_WEATHER="clear", CITY_VIEW_METRES="525")
    return result


def run(backend, capture=False, residency=False, inventory=False, output_dir=None):
    run_output = output_dir or DIRECT_RUN
    cmd = ["build/CityRoute/" + backend, COMMAND[0], run_output]
    if capture:
        cmd.append("--capture")
    if residency:
        cmd.append("--residency")
    if inventory:
        cmd.append("--inventory")
    p = subprocess.run(cmd, cwd=ROOT, env=env(), text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=150)
    if p.returncode:
        fail(f"{backend} exited {p.returncode}: {p.stderr.strip()[-500:]}")
    events = [list(map(int, row)) for row in re.findall(
        r"route_frame=(\d+) terrain_cells=(\d+) fixture_roots=(\d+) entered=(\d+) exited=(\d+) ready=1",
        p.stderr)]
    if [row[0] for row in events] != [0] + [70, 120] * (3 if residency else 1):
        fail(f"{backend} did not reach all streaming checkpoints")
    if capture:
        (ROOT / run_output / f"{backend}-stream.log").write_text(p.stderr)
    return p.stdout, events, p.stderr


def pack_mtimes():
    pack = ROOT / "build/CityRoute/Pack"
    files = {name: pack / name for name in PACK_FILES}
    files.update({name: ROOT / COMMAND[0] / name for name in ("buildings.plan", "terrain.plan")})
    for path in files.values():
        if not path.is_file():
            fail(f"missing city data {path}")
    return {name: path.stat().st_mtime_ns for name, path in files.items()}


def inventory_rows(stderr, backend):
    rows = {}
    for line in stderr.splitlines():
        match = re.match(r"inventory_frame=(-?\d+)\s+(.*)$", line)
        if not match:
            continue
        frame = int(match.group(1))
        row = {}
        for token in match.group(2).split():
            if "=" not in token:
                continue
            key, value = token.split("=", 1)
            try:
                number = int(value)
            except ValueError:
                try:
                    number = float(value)
                except ValueError:
                    continue
            row[key] = number
        if frame in rows:
            fail(f"{backend} repeated inventory checkpoint {frame}")
        rows[frame] = row
    if set(rows) != set(INVENTORY_CHECKPOINTS):
        fail(f"{backend} inventory checkpoints are incomplete: {sorted(rows)}")
    return rows


def inventory_events(events):
    return {frame: {"terrain_cells": terrain, "fixture_roots": fixtures,
                    "entered": entered, "exited": exited}
            for frame, terrain, fixtures, entered, exited in events}


def run_inventory(builds, out):
    direct_out = out
    direct_out.mkdir(parents=True, exist_ok=True)
    raw = {}
    event_rows = {}
    for backend in builds:
        stdout, events, stderr = run(backend, inventory=True, output_dir=str(direct_out.relative_to(ROOT)))
        raw[backend] = stderr
        event_rows[backend] = inventory_events(events)
        (direct_out / f"{backend}-inventory.stderr.log").write_text(stderr)
        (direct_out / f"{backend}-inventory.stdout.log").write_text(stdout)
    rows = {backend: inventory_rows(stderr, backend) for backend, stderr in raw.items()}
    result = {"checkpoints": {str(frame): {backend: rows[backend][frame]
                for backend in builds} for frame in INVENTORY_CHECKPOINTS},
              "stream_counts": {backend: event_rows[backend] for backend in builds}}
    for frame in (0, 70, 120):
        if event_rows["game"].get(frame) != event_rows["native"].get(frame):
            fail(f"inventory streaming counts differ at frame {frame}")
    count_keys = ("terrain", "detail", "terrain_cells", "fixture_roots", "entered", "exited")
    for frame in INVENTORY_CHECKPOINTS:
        game, native = rows["game"][frame], rows["native"][frame]
        for key in count_keys:
            if key in game and key in native and game[key] != native[key]:
                fail(f"inventory {key} differs at checkpoint {frame}: {game[key]} vs {native[key]}")
    result["counts_match"] = True
    path = direct_out / "inventory.json"
    path.write_text(json.dumps(result, indent=2) + "\n")
    print(f"inventory: {path}")


def measure_views(out):
    from PIL import Image, ImageChops, ImageDraw, ImageStat
    results = []
    tw, th, header = 384, 230, 24
    sheet = Image.new("RGB", (tw*3, (th+header)*6), "white")
    draw = ImageDraw.Draw(sheet)
    for view in range(6):
        imgs = []
        for backend in ("game", "native"):
            path = out / f"{backend}-{view}.bgra"
            if not path.is_file() or path.stat().st_size != CAPTURE_SIZE:
                fail(f"missing fresh {path.name} or wrong size")
            im = Image.frombytes("RGBA", (W, H), path.read_bytes(), "raw", "BGRA").convert("RGB")
            if im.getbbox() is None:
                fail(f"blank image {path.name}")
            im.save(out / f"{backend}-{view}.png")
            path.unlink()
            imgs.append(im)
        diff = ImageChops.difference(*imgs)
        r,g,b=diff.split()
        hist=ImageChops.lighter(r,ImageChops.lighter(g,b)).histogram()
        cumulative=0
        for p95, n in enumerate(hist):
            cumulative+=n
            if cumulative>=W*H*.95: break
        maximum=max(i for i,n in enumerate(hist) if n)
        over=sum(hist[9:])
        row = {"view": view, "mean_absolute_channel_error": sum(ImageStat.Stat(diff).mean)/3,
               "p95": p95, "max": maximum,
               "pixels_over_8": over, "percent_pixels_over_8": over * 100 / (W * H)}
        results.append(row)
        diff3 = Image.merge("RGB", tuple(ch.point(lambda v: min(255, v * 3)) for ch in diff.split()))
        row = (*imgs, diff3)
        for col, (im, label) in enumerate(zip(row, ("Harbor SceneKit", "Metal", "ABS diff x3"))):
            y = view*(th+header)
            draw.text((col*tw+8, y+4), f"View {view}   /   {label}", fill="black")
            sheet.paste(im.resize((tw, th), Image.Resampling.LANCZOS), (col*tw, y+header))
    sheet.save(out / "contact-sheet.png")
    parity = all(r["pixels_over_8"] == 0 for r in results)
    summary = {"parity": "passed" if parity else "FAILED", "views": results}
    return summary


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--views-only", action="store_true")
    mode.add_argument("--timing-only", action="store_true")
    mode.add_argument("--residency", action="store_true")
    mode.add_argument("--inventory", action="store_true")
    ap.add_argument("--pairs", type=int, default=5)
    args = ap.parse_args()
    if args.pairs < 1:
        fail("--pairs must be at least one")
    builds = {b: ROOT / "build/CityRoute/" / b for b in ("game", "native")}
    if any(not p.is_file() or not os.access(p, os.X_OK) for p in builds.values()):
        fail("expected executable build/CityRoute/game and native")
    out = ROOT / DIRECT_RUN
    out.mkdir(exist_ok=True)
    if args.inventory:
        run_inventory(builds, out)
        return
    if args.residency:
        results, checkpoints = {}, {}
        for backend in builds:
            output, checkpoints[backend], _ = run(backend, residency=True)
            samples = [json.loads(line) for line in output.splitlines() if line.startswith("{")]
            if [r["lap"] for r in samples] != [1, 2, 3]:
                fail(f"incomplete three-lap measurements for {backend}")
            results[backend] = samples
            print(backend, "MB on return", [round(r["footprint"]/1e6, 1) for r in samples], flush=True)
        if checkpoints["game"] != checkpoints["native"]:
            fail(f"streaming checkpoints differ {checkpoints}")
        (out / "residency.json").write_text(json.dumps(results, indent=2)+"\n")
        return
    summary_path, raw_path = out / "compare-summary.json", out / "compare-raw.json"
    if not args.timing_only:
        streamed = {}
        for backend in builds:
            for view in range(6):
                (out / f"{backend}-{view}.bgra").unlink(missing_ok=True)
            _, streamed[backend], _ = run(backend, True)
        if streamed["game"] != streamed["native"]:
            fail(f"streaming checkpoints differ {streamed}")
        summary = measure_views(out)
        summary["stream"] = streamed["game"]
        summary["binary_mtime"] = {b:p.stat().st_mtime_ns for b,p in builds.items()}
        summary["pack_mtime"] = pack_mtimes()
        (out/"compare-views.json").write_text(json.dumps(summary,indent=2)+"\n")
    else:
        if not (out / "compare-views.json").is_file():
            fail("timing-only requires prior views")
        summary = json.loads((out / "compare-views.json").read_text())
        for b, p in builds.items():
            stamp = summary.get("binary_mtime", {}).get(b)
            if stamp is None or stamp != p.stat().st_mtime_ns:
                fail(f"prior timing summary is stale for {b}")
        current_pack = pack_mtimes()
        prior_pack = summary.get("pack_mtime", {})
        for name, stamp in current_pack.items():
            if prior_pack.get(name) != stamp:
                fail(f"prior timing summary is stale for Pack/{name}")
    if args.views_only:
        print(f"view parity: {summary['parity']}; details: {out/'compare-views.json'}")
        raise SystemExit(0 if summary["parity"] == "passed" else 2)
    raw = []
    for pair in range(args.pairs):
        order = ("game", "native") if pair % 2 == 0 else ("native", "game")
        for backend in order:
            output, events, _ = run(backend)
            if events != summary["stream"]:
                fail(f"{backend} pair {pair+1} streaming checkpoints changed {events}")
            lines = [x for x in output.splitlines() if x.strip()]
            try: item = json.loads(lines[-1])
            except (IndexError, ValueError) as e: fail(f"{backend} invalid JSON: {e}")
            if item.get("backend") != backend or not isinstance(item.get("device"), str): fail(f"invalid {backend} identity")
            for key in METRICS:
                if not isinstance(item.get(key), (int,float)) or not math.isfinite(item[key]): fail(f"{backend} missing numeric {key}")
            item["pair"] = pair+1
            raw.append(item)
    if len({item["device"] for item in raw}) != 1:
        fail("runs used different Metal devices")
    summary["device"] = raw[0]["device"]
    (out / "compare-raw.json").write_text(json.dumps(raw, indent=2)+"\n")
    summary["timing_status"] = "diagnostic: renders differ" if summary.get("parity") == "FAILED" else "matched renders"
    summary["pairs"] = args.pairs
    summary["binary_mtime"] = {b: p.stat().st_mtime_ns for b,p in builds.items()}
    summary["pack_mtime"] = pack_mtimes()
    summary["timings"] = {}
    for backend in builds:
        rows = [x for x in raw if x.get("backend") == backend]
        if not rows: fail(f"no prior timing rows for {backend}")
        summary["timings"][backend] = {k: {"median": statistics.median(x[k] for x in rows),
            "min": min(x[k] for x in rows), "max": max(x[k] for x in rows)} for k in METRICS}
    summary_path.write_text(json.dumps(summary, indent=2)+"\n")
    print(f"parity: {summary.get('parity', 'not rechecked')}; timing: {summary['timing_status']}")
    for b in builds: print(f"{b}: frame median {summary['timings'][b]['frame_ms']['median']:.3f} ms")
    if summary.get("parity") == "FAILED": raise SystemExit(2)


if __name__ == "__main__": main()
