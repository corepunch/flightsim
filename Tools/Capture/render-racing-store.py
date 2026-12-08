#!/usr/bin/env python3
"""Export localized Arcline storefront stills from the in-game race recorder."""

import argparse
import json
import runpy
import shutil
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

from PIL import Image, ImageOps

from arcline_artwork import portrait_caption


CAPTURE = Path(__file__).resolve().parent
ROOT = CAPTURE.parents[1]
ARCLINE = CAPTURE / "ArclineStore"
APP = ROOT / "Games/Racing/build/ios/iphonesimulator-arm64/Racing.app"
DEVICES = {
    "iPhone-6.3": ("iPhone-6.9", (2622, 1206)),
    "iPhone-6.9": ("iPhone-6.9", (2868, 1320)),
    "iPad-13": ("iPad-13", (2752, 2064)),
}


def capture_gallery(simulator, size, plates, shots, ffmpeg):
    subprocess.run(["xcrun", "simctl", "install", simulator, APP], check=True)
    width, height = DEVICES[size][1]
    target = plates / size
    target.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=target) as scratch:
        for shot in shots.values():
            path = target / shot["plate"]
            command = [
                "xcrun", "simctl", "launch", "--console", "--terminate-running-process",
                simulator, "com.corepunch.arcline",
                "-recordVideos", scratch, "-recordRace", "YES", "-recordClip", "YES", "-recordClean", "YES",
                "-recordTracks", str(shot["track"]), "-recordCamera", shot["camera"],
                "-recordStart", str(shot["time"]), "-recordSeconds", "0.033333333333",
                "-recordWidth", str(width), "-recordHeight", str(height),
            ]
            subprocess.run(command, check=True)
            movie = Path(scratch) / f'{shot["source"]}.mp4'
            states = json.loads(movie.with_suffix(".json").read_text())
            if len(states) != 1 or len(states[0]) != 4 or not states[0][3]:
                raise ValueError(f"Shot {path.name} captured a collision, scrape or unstable car")
            pending = Path(scratch) / path.name
            subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-i", movie,
                            "-frames:v", "1", "-update", "1", pending], check=True)
            pending.replace(path)


def export_gallery(output, plates, locale, shots, copy, compositor, renderer):
    for device, (capture_size, dimensions) in DEVICES.items():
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
    if args.iphone_simulator or args.ipad_simulator:
        ffmpeg = shutil.which(args.ffmpeg)
        if not ffmpeg:
            parser.error("FFmpeg is required when capturing fresh plates")
        for size, simulator in [("iPhone-6.9", args.iphone_simulator), ("iPad-13", args.ipad_simulator)]:
            if simulator:
                capture_gallery(simulator, size, plates, shots, ffmpeg)
    compositor = runpy.run_path(str(CAPTURE / "render-combat-store.py"))
    with TemporaryDirectory(dir=output) as scratch:
        renderer = compositor["compile_headline_renderer"](locales, Path(scratch))
        for locale in locales:
            export_gallery(output, plates, locale, shots, copy, compositor, renderer)
            print(f"Exported {locale} screenshots", flush=True)


if __name__ == "__main__":
    main()
