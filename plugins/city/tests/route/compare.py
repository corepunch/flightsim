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


def fail(message):
    print(f"compare: {message}", file=sys.stderr)
    raise SystemExit(1)


def env():
    result = os.environ.copy()
    result.update(HARBOR_FIXED_HOUR="12", HARBOR_FIXED_WEATHER="clear", CITY_VIEW_METRES="525")
    return result


def run(backend, capture=False, residency=False):
    cmd = ["build/CityRoute/" + backend, *COMMAND]
    if capture:
        cmd.append("--capture")
    if residency:
        cmd.append("--residency")
    p = subprocess.run(cmd, cwd=ROOT, env=env(), text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=150)
    if p.returncode:
        fail(f"{backend} exited {p.returncode}: {p.stderr.strip()[-500:]}")
    events = [list(map(int, row)) for row in re.findall(
        r"route_frame=(\d+) terrain_cells=(\d+) fixture_roots=(\d+) entered=(\d+) exited=(\d+) ready=1",
        p.stderr)]
    if [row[0] for row in events] != [0] + [70, 120] * (3 if residency else 1):
        fail(f"{backend} did not reach all streaming checkpoints")
    if capture:
        (ROOT / COMMAND[1] / f"{backend}-stream.log").write_text(p.stderr)
    return p.stdout, events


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
    ap.add_argument("--pairs", type=int, default=5)
    args = ap.parse_args()
    if args.pairs < 1:
        fail("--pairs must be at least one")
    builds = {b: ROOT / "build/CityRoute/" / b for b in ("game", "native")}
    if any(not p.is_file() or not os.access(p, os.X_OK) for p in builds.values()):
        fail("expected executable build/CityRoute/game and native")
    out = ROOT / "build/CityRoute"
    out.mkdir(exist_ok=True)
    if args.residency:
        results, checkpoints = {}, {}
        for backend in builds:
            output, checkpoints[backend] = run(backend, residency=True)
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
            _, streamed[backend] = run(backend, True)
        if streamed["game"] != streamed["native"]:
            fail(f"streaming checkpoints differ {streamed}")
        summary = measure_views(out)
        summary["stream"] = streamed["game"]
        summary["binary_mtime"] = {b:p.stat().st_mtime_ns for b,p in builds.items()}
        (out/"compare-views.json").write_text(json.dumps(summary,indent=2)+"\n")
    else:
        if not (out / "compare-views.json").is_file():
            fail("timing-only requires prior views")
        summary = json.loads((out / "compare-views.json").read_text())
        for b, p in builds.items():
            stamp = summary.get("binary_mtime", {}).get(b)
            if stamp is None or stamp != p.stat().st_mtime_ns:
                fail(f"prior timing summary is stale for {b}")
    if args.views_only:
        print(f"view parity: {summary['parity']}; details: {out/'compare-views.json'}")
        raise SystemExit(0 if summary["parity"] == "passed" else 2)
    raw = []
    for pair in range(args.pairs):
        order = ("game", "native") if pair % 2 == 0 else ("native", "game")
        for backend in order:
            output, events = run(backend)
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
