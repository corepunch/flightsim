#!/usr/bin/env python3
"""Edit genuine landscape Kestrel Frontier screen recordings into an App Preview."""

import argparse
import json
import runpy
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path
from tempfile import TemporaryDirectory

from PIL import Image, ImageOps

ROOT = Path(__file__).resolve().parents[2]
CAPTURE = ROOT / "tools/capture"
NATIVE = ROOT / "build/NativePreviews"
STYLES = runpy.run_path(str(CAPTURE / "render-combat-store.py"))
SCENES = CAPTURE / "combat-store"
FPS = 30
# Sustained runs with no load screens or mission clear animations.
@dataclass(frozen=True)
class Cut:
    name: str
    start: float
    length: float
    caption: str = ""

SIZES = {"iPhone": (1920, 886), "iPad": (1600, 1200), "Mac": (1920, 1080)}
CUTS = {
    "iPhone": [
        Cut("Pass2", 9.0, 5.4, "campaign"),
        Cut("Story", 8.6, 3.0),
        Cut("Bomb", 16.0, 4.5),
        Cut("Dread2", 12.6, 5.0),
        Cut("Kite", 16.1, 5.4, "lan"),
    ],
    "iPad": [
        Cut("Pass2", 9.0, 5.4, "campaign"),
        Cut("Story", 8.6, 3.0),
        Cut("Bomb", 12.0, 4.5),
        Cut("Dread2", 12.6, 5.0),
        Cut("Kite", 16.1, 5.4, "lan"),
    ],
    "Mac": [
        Cut("Pass2", 9.0, 5.4, "campaign"),
        Cut("Story2", 8.6, 3.0),
        Cut("Osprey", 16.0, 4.5),
        Cut("Dread2", 12.6, 5.0),
        Cut("Kite", 16.1, 5.4, "lan"),
    ],
}
POSTER = "00:00:02:15"


def encode(ffmpeg, source, output, size, layout, cut_list, caption, args, scratch):
    width, height = size
    filters = []
    inputs = []
    clips = []
    duration = sum(c.length for c in cut_list)

    def media(path, opts):
        idx = inputs.count("-i")
        inputs.extend([*opts, "-i", str(path)])
        return idx

    for n, cut in enumerate(cut_list):
        file = args.lan_capture if cut.caption == "lan" and args.lan_capture else source / f"{args.device}-{cut.name}.mp4"
        pos = args.lan_start if cut.caption == "lan" and args.lan_capture else cut.start
        if not file.is_file():
            raise SystemExit(f"Missing native input: {file}")
        # A cropped sliver of the source frame preserves its proportions; no stretch or mock device.
        footage = media(file, ["-ss", str(pos), "-t", str(cut.length)])
        filters.append(
            f"[{footage}:v]fps={FPS},scale={width}:{height}:force_original_aspect_ratio=increase:"
            f"force_divisible_by=2:flags=lanczos,crop={width}:{height},setsar=1,format=yuv420p,"
            f"tpad=stop_mode=clone:stop_duration=0.1,trim=duration={cut.length},setpts=PTS-STARTPTS[base{n}]"
        )
        if cut.caption:
            overlay = scratch / f"{cut.caption}.png"
            layout_art = layout[cut.caption]
            # The gallery artwork uses characters from the same shipped game. Keep them
            # off the gameplay focal point and let the existing shots remain visible.
            caption_layer = STYLES["portrait_overlay"](size, layout_art, caption[cut.caption],
                                                      args.locale, args.shaper)
            caption_layer = ImageOps.expand(caption_layer.crop((0, 0, width, height)), border=0)
            caption_layer.save(overlay)
            over = media(overlay, ["-loop", "1", "-framerate", str(FPS), "-t", str(cut.length)])
            filters.append(f"[{over}:v]format=rgba,fade=t=in:st=0:d=.24:alpha=1,"
                           f"fade=t=out:st={cut.length-.3:.2f}:d=0.3:alpha=1[art{n}]")
            filters.append(f"[base{n}][art{n}]overlay=shortest=1,setpts=PTS-STARTPTS[cut{n}]")
        else:
            filters.append(f"[base{n}]null[cut{n}]")
        clips.append(f"[cut{n}]")
    filters.append(f"{''.join(clips)}concat=n={len(clips)}:v=1:a=0[v]")
    music = media(ROOT / "resources/audio/lancer-flight.mp3", ["-stream_loop", "-1", "-ss", "11"])
    filters.append(f"[{music}:a]atrim=duration={duration},asetpts=PTS-STARTPTS,volume=0.73,"
                   f"afade=t=in:st=0:d=0.28,afade=t=out:st={duration-0.65:.2f}:d=0.65[a]")
    tmp = scratch / "pending.mp4"
    subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y",
                    "-filter_complex_threads", "2", *inputs,
                    "-filter_complex", ";".join(filters), "-map", "[v]", "-map", "[a]",
                    "-t", str(duration), "-c:v", "libx264", "-threads", "4", "-preset", "veryfast",
                    "-profile:v", "high", "-level:v", "4.0", "-r", str(FPS),
                    "-g", str(FPS), "-keyint_min", str(FPS), "-sc_threshold", "0",
                    "-pix_fmt", "yuv420p", "-b:v", "7500k", "-maxrate", "10000k", "-bufsize", "14000k",
                    "-colorspace", "bt709", "-color_trc", "bt709", "-color_primaries", "bt709",
                    "-c:a", "aac", "-b:a", "192k", "-ar", "48000", "-ac", "2",
                    "-movflags", "+faststart", str(tmp)], check=True)
    poster = scratch / "poster.jpg"
    subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-ss", "2.5", "-i", str(tmp),
                    "-frames:v", "1", "-q:v", "2", str(poster)], check=True)
    poster.replace(output.with_suffix(".jpg"))
    tmp.replace(output)
    print(f"{output}  {duration:.1f}s  {width}x{height} @ {FPS}fps  poster {POSTER}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=NATIVE, help="Directory holding native capture masters.")
    parser.add_argument("--output", type=Path, required=True, help="Generated locale directories.")
    parser.add_argument("--locale", default="en-US", help="One App Store locale, comma-separated locales, or all.")
    parser.add_argument("--device", choices=SIZES, default="iPhone")
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--lan-capture", type=Path, help="Optional verified real local-network capture for the final feature callout.")
    parser.add_argument("--lan-start", type=float, default=0.0)
    args = parser.parse_args()
    ffmpeg = shutil.which(args.ffmpeg)
    if not ffmpeg:
        parser.error("Provide FFmpeg with libx264 support via --ffmpeg.")
    text = json.loads((SCENES / "screenshots.json").read_text())
    lan = json.loads((SCENES / "app-preview-lan.json").read_text())
    if set(text) != set(lan):
        parser.error("App Preview copy must cover exactly the current gallery locales.")
    locales = list(text) if args.locale == "all" else args.locale.split(",")
    portraits = STYLES["Portrait"]
    layout = {"campaign": portraits("Lancer2", True, height=.71, narrow_inset=.018),
              "lan": portraits("Lancer5", False, height=.65, narrow_inset=.018)}
    args.output.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="kestrel-preview-", dir=args.output) as directory:
        scratch = Path(directory)
        args.shaper = STYLES["compile_headline_renderer"](locales, scratch)
        for locale in locales:
            if locale not in text:
                parser.error(f"No exact caption translation for {locale}.")
            args.locale = locale
            out = args.output / locale
            out.mkdir(parents=True, exist_ok=True)
            encode(ffmpeg, args.source, out / f"KestrelFrontier-AppPreview-{args.device}.mp4",
                   SIZES[args.device], layout, CUTS[args.device],
                   {"campaign": text[locale]["sen"], "lan": lan[locale]}, args, scratch)


if __name__ == "__main__":
    main()
