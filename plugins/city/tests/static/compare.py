#!/usr/bin/env python3
"""Compare static city Metal and SceneKit binaries and benchmark them."""

import argparse
import json
import math
import os
import platform
import statistics
import subprocess
import sys
from pathlib import Path

WIDTH, HEIGHT, CHANNELS = 1280, 768, 4
CAPTURE_BYTES = WIDTH * HEIGHT * CHANNELS
FIELDS = ("meshes", "triangles", "draws", "textures", "first_bytes", "warm_bytes", "turn_bytes", "first_gpu_bytes",
          "gpu_bytes", "first_ms", "cpu_ms", "gpu_ms", "frame_ms", "p95_ms")


def fail(message):
    print(f"compare: {message}", file=sys.stderr)
    raise SystemExit(1)


def capture(binary, backend, directory):
    paths = [directory / f"{backend}-{view}.bgra" for view in range(4)]
    for path in paths:
        path.unlink(missing_ok=True)
    run = subprocess.run([str(binary), "--capture"], cwd=directory,
                         text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=90)
    if run.returncode:
        fail(f"{backend} capture failed ({run.returncode}): {run.stderr.strip()[-500:]}")
    for path in paths:
        if not path.is_file() or path.stat().st_size != CAPTURE_BYTES:
            fail(f"{backend} did not produce fresh {path.name} ({CAPTURE_BYTES} bytes required)")


def compare_images(directory):
    try:
        from PIL import Image, ImageChops, ImageStat
    except ImportError:
        fail("Pillow is required for capture comparison and contact sheet (python3 -m pip install Pillow)")
    results = []
    thumbs = []
    for view in range(4):
        scene = Image.frombytes("RGBA", (WIDTH, HEIGHT),
                                (directory / f"scenekit-{view}.bgra").read_bytes(), "raw", "BGRA")
        metal = Image.frombytes("RGBA", (WIDTH, HEIGHT),
                                (directory / f"metal-{view}.bgra").read_bytes(), "raw", "BGRA")
        diff = ImageChops.difference(scene.convert("RGB"), metal.convert("RGB"))
        channels = ImageStat.Stat(diff).mean
        mean = sum(channels) / 3
        for name, image in (("scenekit", scene), ("metal", metal)):
            # Exclude uniform sky, including a non-black clear.
            rgb = image.convert("RGB")
            flat = Image.new("RGB", image.size, rgb.getpixel((0, 0)))
            if sum(ImageStat.Stat(ImageChops.difference(rgb, flat)).mean) < 1:
                fail(f"blank or near-uniform {name} view {view}")
        r, g, b = diff.split()
        largest = ImageChops.lighter(r, ImageChops.lighter(g, b))
        max_abs = largest.getextrema()[1]
        over = sum(largest.histogram()[9:])
        results.append({"view": view, "max_abs_rgb": max_abs, "mean_abs_rgb": mean,
                        "pixels_over_8": over, "pixel_count": WIDTH * HEIGHT})
        thumbs.extend([scene, metal])
    thumb_w = 480
    thumb_h = round(thumb_w * HEIGHT / WIDTH)
    sheet = Image.new("RGB", (thumb_w * 2, thumb_h * 4))
    for i, image in enumerate(thumbs):
        sheet.paste(image.resize((thumb_w, thumb_h), Image.Resampling.LANCZOS),
                    ((i % 2) * thumb_w, (i // 2) * thumb_h))
    sheet.save(directory / "contact-sheet.png", optimize=True)
    return results


def run_one(binary, backend, directory):
    proc = subprocess.run([str(binary)], cwd=directory, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=90)
    if proc.returncode:
        fail(f"{backend} benchmark failed ({proc.returncode}): {proc.stderr.strip()[-500:]}")
    lines = [line for line in proc.stdout.splitlines() if line.strip()]
    try:
        item = json.loads(lines[-1])
    except (IndexError, json.JSONDecodeError) as exc:
        fail(f"{backend} emitted no valid JSON line: {exc}")
    if item.get("backend") != backend:
        fail(f"expected backend {backend}, got {item.get('backend')!r}")
    for field in FIELDS:
        if not isinstance(item.get(field), (int, float)) or not math.isfinite(item[field]):
            fail(f"{backend} JSON missing finite numeric {field}")
    if not isinstance(item.get("device"), str):
        fail(f"{backend} JSON missing device string")
    return item


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--pairs", type=int, default=5)
    args = parser.parse_args()
    directory = args.directory.resolve()
    if not 1 <= args.pairs <= 20:
        fail("--pairs must be between 1 and 20")
    binaries = {name: directory / name for name in ("metal", "scenekit")}
    for name, path in binaries.items():
        if not path.is_file() or not os.access(path, os.X_OK):
            fail(f"missing or non-executable binary: {path}")
    if not (directory / "city.bin").is_file() or not (directory / "StaticCity.metallib").is_file():
        fail("DIRECTORY must contain city.bin and StaticCity.metallib")

    for name, path in binaries.items():
        capture(path, name, directory)
    image_results = compare_images(directory)
    parity = all(result["pixels_over_8"] == 0 for result in image_results)
    for result in image_results:
        print("view {view}: max RGB diff {max_abs_rgb}, mean {mean_abs_rgb:.4f}, pixels >8 {pixels_over_8}".format(**result))
    if not parity:
        fail("pixel comparison failed, skipping timings. Inspect contact-sheet.png")
    orders = [("metal", "scenekit") if pair % 2 == 0 else ("scenekit", "metal")
              for pair in range(args.pairs)]
    raw = []
    for pair, order in enumerate(orders, 1):
        for backend in order:
            item = run_one(binaries[backend], backend, directory)
            if raw and any(item[key] != raw[0][key] for key in ("device", "meshes", "triangles", "draws", "textures")):
                fail("GPU or mounted geometry changed between runs")
            item["pair"] = pair
            raw.append(item)
    summary = {"pairs": args.pairs, "matched": parity, "macos": platform.mac_ver()[0],
               "resolution": [WIDTH, HEIGHT], "order": orders,
               "capture_comparison": image_results, "backends": {}}
    for backend in binaries:
        items = [item for item in raw if item["backend"] == backend]
        metrics = {}
        for field in FIELDS:
            values = [item[field] for item in items]
            metrics[field] = {"median": statistics.median(values), "min": min(values), "max": max(values)}
        summary["backends"][backend] = {"device": items[0]["device"], "metrics": metrics}
    (directory / "compare-raw.json").write_text(json.dumps(raw, indent=2) + "\n")
    (directory / "compare-summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    for backend, data in summary["backends"].items():
        print(f"{backend}: process first {data['metrics']['first_bytes']['median']/1e6:.2f} MB, "
              f"after turn {data['metrics']['turn_bytes']['median']/1e6:.2f} MB; frame median {data['metrics']['frame_ms']['median']:.3f} ms; "
              f"CPU {data['metrics']['cpu_ms']['median']:.3f} ms; GPU {data['metrics']['gpu_ms']['median']:.3f} ms")
    print(f"capture parity passed, contact sheet: {directory / 'contact-sheet.png'}")
    print(f"raw: {directory / 'compare-raw.json'}; summary: {directory / 'compare-summary.json'}")


if __name__ == "__main__":
    main()
