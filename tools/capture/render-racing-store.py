#!/usr/bin/env python3
"""Export localized Arcline storefront stills from the in-game race recorder."""

import argparse
import json
import platform
import time
import runpy
import shutil
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

from PIL import Image, ImageOps

from arcline_artwork import portrait_caption


CAPTURE = Path(__file__).resolve().parent
ROOT = CAPTURE.parents[1]
ARCLINE = CAPTURE / "arcline-store"
APP = ROOT / "games/arcline/build/ios/iphonesimulator-arm64/Racing.app"
TV_APP = ROOT / f"games/arcline/build/tvos/appletvsimulator-{platform.machine()}/Racing.app"
BUNDLE = "com.corepunch.arcline"
DEVICES = {
    "iPhone-6.3": ("iPhone-6.9", (2622, 1206)),
    "iPhone-6.9": ("iPhone-6.9", (2868, 1320)),
    "iPad-13": ("iPad-13", (2752, 2064)),
    "AppleTV": ("AppleTV", (1920, 1080)),
}


def capture_tv(simulator, output, shots, locales):
    """Capture UIKit and SceneKit together on the live tvOS display."""
    simctl = ["xcrun", "simctl"]
    subprocess.run([*simctl, "install", simulator, TV_APP], check=True)
    data = subprocess.check_output([*simctl, "get_app_container", simulator, BUNDLE, "data"], text=True)
    ready = Path(data.strip()) / "Library/Caches/arcline-still-ready"
    with TemporaryDirectory(dir=output) as scratch:
        gallery = Path(scratch)
        for index, (name, shot) in enumerate(shots.items(), 1):
            ready.unlink(missing_ok=True)
            subprocess.run([*simctl, "launch", "--terminate-running-process", simulator, BUNDLE,
                            "-autostart", "YES", "-driver", "filming", "-track", str(shot["track"]),
                            "-captureUseRecipe", "YES", "-captureAngle", "chase", "-captureCleanHUD", "NO",
                            "-captureStillAt", str(shot["time"])], check=True)
            try:
                deadline = time.monotonic() + 120
                while not ready.exists():
                    if time.monotonic() >= deadline:
                        raise TimeoutError(f"No live HUD for {name}. Build with ARC_LIVE_CAPTURE=1.")
                    time.sleep(.1)
                path = gallery / f"{index:02d}-{name}.jpg"
                subprocess.run([*simctl, "io", simulator, "screenshot", "--type=jpeg", path], check=True)
                with Image.open(path) as image:
                    if image.size != DEVICES["AppleTV"][1] or image.format != "JPEG":
                        raise ValueError(f"Expected a 1920 × 1080 Apple TV JPEG, got {image.size} {image.format}")
                    image.verify()
            finally:
                subprocess.run([*simctl, "terminate", simulator, BUNDLE], check=False)
                ready.unlink(missing_ok=True)
        for locale in locales:
            target = output / locale / "Screenshots" / "AppleTV"
            target.mkdir(parents=True, exist_ok=True)
            for image in gallery.iterdir():
                shutil.copyfile(image, target / image.name)


def capture_gallery(simulator, size, plates, shots, ffmpeg, app=APP):
    subprocess.run(["xcrun", "simctl", "install", simulator, app], check=True)
    width, height = DEVICES[size][1]
    target = plates / size
    target.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=target) as scratch:
        for shot in shots.values():
            path = target / shot["plate"]
            # Search a short bracket around the intended frame so a changed lap
            # or controller line doesn't select a contact frame.
            start = max(0.0, shot["time"] - .5)
            frame_count = 35
            command = [
                "xcrun", "simctl", "launch", "--console", "--terminate-running-process",
                simulator, "com.corepunch.arcline",
                "-recordVideos", scratch, "-recordRace", "YES", "-recordClip", "YES", "-recordClean", "YES",
                "-recordTracks", str(shot["track"]), "-recordCamera", shot["camera"],
                "-recordStart", str(start), "-recordSeconds", str(frame_count / 30),
                "-recordWidth", str(width), "-recordHeight", str(height),
            ]
            subprocess.run(command, check=True)
            movie = Path(scratch) / f'{shot["source"]}.mp4'
            states = json.loads(movie.with_suffix(".json").read_text())
            if len(states) != frame_count:
                raise ValueError(f"Shot {path.name} has an incomplete capture")
            clean = [i for i, state in enumerate(states) if len(state) == 4 and state[3]]
            if not clean:
                raise ValueError(f"No clean frame near {shot['time']} for {path.name}")
            nearest = min(clean, key=lambda i: abs((round(start * 30) + i + 1) / 30 - shot["time"]))
            pending = Path(scratch) / path.name
            subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-i", movie,
                            "-vf", f"select=eq(n\\,{nearest})", "-frames:v", "1", "-update", "1", pending],
                           check=True)
            pending.replace(path)


def export_gallery(output, plates, locale, shots, copy, compositor, renderer, devices):
    for device in devices:
        capture_size, dimensions = DEVICES[device]
        target = output / locale / "Screenshots" / device
        target.mkdir(parents=True, exist_ok=True)
        with TemporaryDirectory(dir=target) as scratch:
            for index, (name, shot) in enumerate(shots.items(), 1):
                source = plates / capture_size / shot["plate"]
                title = copy[locale][name]
                with Image.open(source) as image:
                    frame = ImageOps.fit(image.convert("RGBA"), dimensions, Image.Resampling.LANCZOS)
                frame.alpha_composite(portrait_caption(dimensions, shot["character"], title,
                                                      shot["side"] == "left", shot.get("portraitHeight", 1.0),
                                                      locale, renderer, compositor))
                destination = target / f"{index:02d}-{name}.jpg"
                pending = Path(scratch) / destination.name
                frame.convert("RGB").save(pending, quality=94, subsampling=0, optimize=True)
                pending.replace(destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "build/ArclineBroadcastStore")
    parser.add_argument("--plates", type=Path, help="TrackVideoRecorder output grouped by device size")
    parser.add_argument("--locale", default="all")
    parser.add_argument("--iphone-simulator", help="Capture fresh 6.9-inch gameplay plates")
    parser.add_argument("--ipad-simulator", help="Capture fresh 13-inch iPad gameplay plates")
    parser.add_argument("--apple-tv-simulator", help="Capture live races with HUD on a booted Apple TV Simulator")
    parser.add_argument("--tv-layout-draft-simulator", help="Draft the 16:9 gallery using the shared iOS renderer")
    parser.add_argument("--device", choices=tuple(DEVICES), action="append")
    parser.add_argument("--ffmpeg", default="ffmpeg")
    args = parser.parse_args()
    config = json.loads((ARCLINE / "gallery.json").read_text())
    shots, copy = config["shots"], config["copy"]
    locales = sorted(copy) if args.locale == "all" else [args.locale]
    for locale in locales:
        if locale not in copy or copy[locale].keys() != shots.keys():
            parser.error(f"The gallery needs one line per shot for {locale}")
    output = args.output.resolve()
    plates = args.plates.resolve() if args.plates else output / "plates"
    output.mkdir(parents=True, exist_ok=True)
    if args.apple_tv_simulator and args.tv_layout_draft_simulator:
        parser.error("Choose native Apple TV capture or a shared-renderer layout draft, not both")
    if args.tv_layout_draft_simulator and not output.name.endswith("-draft"):
        parser.error("Use an output folder ending in -draft for iOS-rendered TV layouts")
    devices = args.device or ("iPhone-6.3", "iPhone-6.9", "iPad-13")
    if args.apple_tv_simulator:
        if args.device and "AppleTV" not in devices:
            parser.error("--apple-tv-simulator requires --device AppleTV")
        devices = [d for d in devices if d != "AppleTV"] if args.device else []
        capture_tv(args.apple_tv_simulator, output, shots, locales)
        if not devices:
            return
    elif "AppleTV" in devices and not args.tv_layout_draft_simulator:
        parser.error("Apple TV screenshots need --apple-tv-simulator and a live capture build")
    captures = [
        ("iPhone-6.9", args.iphone_simulator, APP), ("iPad-13", args.ipad_simulator, APP),
        ("AppleTV", args.tv_layout_draft_simulator, APP),
    ]
    if any(simulator for _, simulator, _ in captures):
        ffmpeg = shutil.which(args.ffmpeg)
        if not ffmpeg:
            parser.error("FFmpeg is required when capturing fresh plates")
        for size, simulator, app in captures:
            if simulator:
                capture_gallery(simulator, size, plates, shots, ffmpeg, app)
    compositor = runpy.run_path(str(CAPTURE / "render-combat-store.py"))
    with TemporaryDirectory(dir=output) as scratch:
        renderer = compositor["compile_headline_renderer"](locales, Path(scratch))
        for locale in locales:
            export_gallery(output, plates, locale, shots, copy, compositor, renderer, devices)
            print(f"Exported {locale} screenshots", flush=True)


if __name__ == "__main__":
    main()
