#!/usr/bin/env python3
"""Export localized Kestrel Frontier storefront media from clean battle footage."""

import argparse
import json
import shutil
import subprocess
from dataclasses import dataclass
from functools import lru_cache
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
from typing import Optional

from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps


ROOT = Path(__file__).resolve().parents[2]
CAPTURE = ROOT / "tools/capture"
SCENES = CAPTURE / "combat-store"
APP = ROOT / "build/KestrelFrontier.app/Contents/MacOS/KestrelFrontier"
GAME = ROOT / "games/kestrel-frontier"
FONT = "/System/Library/Fonts/Avenir Next.ttc"
SYSTEM_HEADLINE_FONTS = {
    "ar-SA": "GeezaPro-Bold",
    "bn-BD": "KohinoorBangla-Bold",
    "hi": "KohinoorDevanagari-Bold",
    "ja": "HiraginoSans-W7",
    "ko": "AppleSDGothicNeo-Heavy",
    "th": "Thonburi-Bold",
    "vi": "Arial-BoldItalicMT",
    "zh-Hans": "PingFangSC-Semibold",
    "zh-Hant": "PingFangTC-Semibold",
}
FPS = 30
HEADER = (3840, 1646)
DEVICES = {
    "iPhone-6.3": (2622, 1206),
    "iPhone-6.9": (2868, 1320),
    "iPad-13": (2752, 2064),
    "Mac": (2880, 1800),
}
SHOTS = {
    "crossfire": (20, 65),
    "lancer": (20, 83),
    "sen": (18, 84),
    "detonation": (24, 94),
}
STILLS = {"lancer": 57, "dreadnought": 45, "sen": 45, "asteroid-field": 45}
EFFECTS = {
    "secondary": [(80, .48), (2300, .54), (4950, .48), (7790, .55)],
    "explosion": [(433, .63), (3130, .53), (3540, .62), (5553, .64), (8873, .63), (9273, .80)],
}


@dataclass(frozen=True)
class Portrait:
    asset: str
    left: bool
    height: Optional[float] = None
    narrow_inset: float = -.095
    mirror: bool = False


VIDEO_PORTRAITS = {
    "lancer": Portrait("Lancer2", left=True),
    "sen": Portrait("MiraCaptain", left=False),
}
STILL_PORTRAITS = {
    "lancer": VIDEO_PORTRAITS["lancer"],
    "dreadnought": Portrait("Korr", left=True, height=.68, narrow_inset=-.035),
    "sen": Portrait("Varn", left=False, narrow_inset=-.035, mirror=True),
    "asteroid-field": Portrait("Lancer5", left=False, height=.70, narrow_inset=-.035),
}


def run_ffmpeg(ffmpeg, arguments, **options):
    subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y", *arguments],
                   cwd=ROOT, check=True, **options)


def capture_frames(ffmpeg, scene, size, first, count, encoding):
    width, height = size
    with subprocess.Popen([APP, "--render-frames", scene, str(width), str(height),
                           str(first), str(count)], cwd=ROOT, stdout=subprocess.PIPE) as renderer:
        try:
            run_ffmpeg(ffmpeg, [
                "-f", "rawvideo", "-pixel_format", "bgra", "-video_size", f"{width}x{height}",
                "-framerate", str(FPS), "-i", "pipe:0", *encoding,
            ], stdin=renderer.stdout)
        finally:
            renderer.stdout.close()
        if renderer.wait():
            raise RuntimeError(f"Scene renderer failed for {scene.name}")


def capture_video(ffmpeg, directory):
    videos = directory / "video"
    videos.mkdir(parents=True, exist_ok=True)
    for name, (first, count) in SHOTS.items():
        capture_frames(ffmpeg, SCENES / f"{name}.json", HEADER, first, count, [
            "-an", "-c:v", "h264_videotoolbox", "-b:v", "22M", "-bf", "0",
            "-colorspace", "bt709", "-color_trc", "bt709", "-color_primaries", "bt709",
            "-movflags", "+faststart", videos / f"{name}.mp4",
        ])


def capture_stills(ffmpeg, directory):
    for name, size in DEVICES.items():
        stills = directory / "stills" / name
        stills.mkdir(parents=True, exist_ok=True)
        for shot, frame in STILLS.items():
            capture_frames(ffmpeg, SCENES / f"{shot}-still.json", size, frame, 1, [
                "-frames:v", "1", "-q:v", "2", "-update", "1", stills / f"{shot}.jpg",
            ])


def wrap(text, font, max_width):
    lines = []
    current = ""
    for word in text.split():
        trial = f"{current} {word}".strip()
        if current and font.getlength(trial) > max_width:
            lines.append(current)
            current = word
        else:
            current = trial
    return lines + [current]


def headline_face(text):
    # Avenir's heavy italic face has no Cyrillic glyphs. Its bold italic face
    # keeps the same slant and lets both alphabets use the shared treatment.
    for face in (9, 1):
        test = ImageFont.truetype(FONT, 28, index=face)
        missing = bytes(test.getmask("\uffff"))
        if all(bytes(test.getmask(letter)) != missing for letter in set(text) if not letter.isspace()):
            return face
    raise ValueError(f"No storefront display font covers: {text}")


@lru_cache(maxsize=256)
def shaped_mask(renderer, locale, text, font_size):
    png = subprocess.check_output([renderer, SYSTEM_HEADLINE_FONTS[locale], str(font_size), text])
    with Image.open(BytesIO(png)) as image:
        mask = image.getchannel("A")
    bounds = mask.getbbox()
    if not bounds:
        raise ValueError(f"No visible glyphs for {locale}: {text}")
    return mask.crop(bounds)


def draw_shaped_headline(layer, text, left, wide, locale, renderer):
    width, height = layer.size
    preferred = round(height * (.115 if wide else .105))
    maximum_width = round(width * (.68 if wide else .76))
    mask = shaped_mask(renderer, locale, text, preferred)
    if mask.width > maximum_width:
        font_size = max(1, int(preferred * maximum_width / mask.width))
        mask = shaped_mask(renderer, locale, text, font_size)
    if mask.width > maximum_width:
        mask = ImageOps.contain(mask, (maximum_width, mask.height), Image.Resampling.LANCZOS)
    edge = round(width * .048)
    x = edge if left else width - edge - mask.width
    y = round(height * .927) - mask.height
    outline = max(2, round(height * .0045))
    depth = max(2, round(height * .006))
    ink = ImageOps.expand(mask, border=outline + depth * 3)
    stroke = ink.filter(ImageFilter.MaxFilter(2 * outline + 1))
    origin = (x - outline - depth * 3, y - outline - depth * 3)
    shade = Image.new("RGBA", ink.size, (16, 10, 22))
    shade.putalpha(stroke.filter(ImageFilter.GaussianBlur(radius=depth)))
    layer.alpha_composite(shade, (origin[0] + depth, origin[1] + 2 * depth))
    border = Image.new("RGBA", ink.size, (42, 24, 29))
    border.putalpha(stroke)
    layer.alpha_composite(border, origin)
    gradient = Image.linear_gradient("L").transpose(Image.Transpose.FLIP_TOP_BOTTOM)
    gold = ImageOps.colorize(gradient.resize(mask.size), (244, 170, 64), (255, 249, 214)).convert("RGBA")
    gold.putalpha(mask)
    layer.alpha_composite(gold, (x, y))


def draw_headline(layer, text, left, wide, locale, renderer):
    if not text.strip():
        raise ValueError("Missing storefront headline")
    if locale in SYSTEM_HEADLINE_FONTS:
        draw_shaped_headline(layer, text, left, wide, locale, renderer)
        return
    width, height = layer.size
    max_width = width * (.68 if wide else .76)
    preferred = round(height * (.115 if wide else .105))
    minimum = round(height * .063)
    face = headline_face(text)
    font = ImageFont.truetype(FONT, preferred, index=face)
    font_size = min(preferred, int(preferred * max_width / max(1, font.getlength(text))))
    if font_size >= minimum:
        font = ImageFont.truetype(FONT, font_size, index=face)
        lines = [text]
    else:
        font_size = preferred
        while font_size >= minimum:
            font = ImageFont.truetype(FONT, font_size, index=face)
            lines = wrap(text, font, max_width)
            if len(lines) <= 2 and max(map(font.getlength, lines)) <= max_width:
                break
            font_size -= max(1, round(height * .002))
        else:
            raise ValueError(f"Shorten the storefront headline to fit: {text}")

    x = round(width * (.048 if left else .952))
    line_height = round(font_size * 1.03)
    y = round(height * .927) - line_height * (len(lines) - 1)
    anchor = "lb" if left else "rb"
    outline = max(2, round(height * .0045))
    depth = max(2, round(height * .006))
    ink = Image.new("L", layer.size)
    shadow = Image.new("L", layer.size)
    ink_draw, shadow_draw = ImageDraw.Draw(ink), ImageDraw.Draw(shadow)
    for line in lines:
        ink_draw.text((x, y), line, font=font, anchor=anchor, fill=255)
        shadow_draw.text((x + depth, y + depth * 2), line, font=font, anchor=anchor,
                         fill=210, stroke_width=outline * 2)
        y += line_height

    shade = Image.new("RGBA", layer.size, (16, 10, 22))
    shade.putalpha(shadow.filter(ImageFilter.GaussianBlur(radius=depth)))
    layer.alpha_composite(shade)
    draw = ImageDraw.Draw(layer)
    y -= line_height * len(lines)
    for line in lines:
        draw.text((x + depth // 2, y + depth), line, font=font, anchor=anchor,
                  fill=(128, 57, 25), stroke_width=outline, stroke_fill=(33, 17, 26))
        draw.text((x, y), line, font=font, anchor=anchor, fill=(249, 183, 80),
                  stroke_width=outline, stroke_fill=(42, 24, 29))
        y += line_height
    bounds = ink.getbbox()
    gradient = Image.linear_gradient("L").transpose(Image.Transpose.FLIP_TOP_BOTTOM)
    gradient = gradient.resize((bounds[2] - bounds[0], bounds[3] - bounds[1]))
    gold = ImageOps.colorize(gradient, (244, 170, 64), (255, 249, 214)).convert("RGBA")
    layer.paste(gold, bounds[:2], ink.crop(bounds))


def portrait_overlay(size, layout, text, locale="en-US", renderer=None, portrait_path=None):
    width, height = size
    wide = width / height >= 1.9
    layer = Image.new("RGBA", size)
    source = portrait_path or GAME / "Briefing" / f"{layout.asset}.webp"
    with Image.open(source) as art:
        portrait = art.convert("RGBA")
    portrait = portrait.crop(portrait.getchannel("A").getbbox())
    if layout.mirror:
        portrait = ImageOps.mirror(portrait)
    tall = round(height * (layout.height or (.78 if wide else .75)))
    portrait = portrait.resize((round(portrait.width * tall / portrait.height), tall),
                               Image.Resampling.LANCZOS)
    inset = round(width * (.018 if wide else layout.narrow_inset))
    x = inset if layout.left else width - portrait.width - inset
    layer.alpha_composite(portrait, (x, height - tall))

    draw_headline(layer, text, layout.left, wide, locale, renderer)
    return layer


def export_stills(backgrounds, output, copy, locale="en-US", renderer=None):
    missing = STILLS.keys() - copy.keys()
    if missing:
        raise ValueError(f"Missing screenshot dialogue for {', '.join(sorted(missing))}")
    for device, size in DEVICES.items():
        directory = output / "Screenshots" / device
        directory.mkdir(parents=True, exist_ok=True)
        with TemporaryDirectory(dir=directory) as scratch:
            for index, name in enumerate(STILLS, 1):
                source = backgrounds / "stills" / device / f"{name}.jpg"
                target = directory / f"{index:02d}-{name}.jpg"
                with Image.open(source) as image:
                    frame = image.convert("RGBA")
                line = copy[name]
                frame.alpha_composite(portrait_overlay(
                    size, STILL_PORTRAITS[name], line.get("stillText", line["text"]), locale, renderer
                ))
                pending = Path(scratch) / target.name
                frame.convert("RGB").save(pending, quality=94, subsampling=0, optimize=True)
                pending.replace(target)


def export_video(ffmpeg, backgrounds, output, copy, scratch):
    arguments, filters, shots, sounds, voices = [], [], [], [], []

    def input_file(path, *options):
        index = arguments.count("-i")
        arguments.extend([*options, "-i", path])
        return index

    duration = sum(count for _, count in SHOTS.values()) / FPS
    start = 0
    for name, (_, count) in SHOTS.items():
        index = input_file(backgrounds / "video" / f"{name}.mp4")
        filters.append(f"[{index}:v]setpts=PTS-STARTPTS,setsar=1,format=yuv420p[{name}]")
        if name in VIDEO_PORTRAITS:
            line = copy[name]
            voice = line.get("voice")
            delay = .30
            hold = voice["duration"] if voice else 1.55
            overlay_file = scratch / f"{name}.png"
            portrait_overlay(HEADER, VIDEO_PORTRAITS[name], line["text"]).save(overlay_file)
            overlay = input_file(overlay_file, "-framerate", str(FPS))
            filters.append(
                f"[{overlay}:v]format=yuva420p,loop=loop={round((hold + .12) * FPS)}:size=1:start=0,"
                f"setpts=N/({FPS}*TB),fade=t=in:st=0:d=0.07:alpha=1,"
                f"fade=t=out:st={hold}:d=0.11:alpha=1,setpts=PTS+{delay}/TB[portrait_{name}]"
            )
            filters.append(
                f"[{name}][portrait_{name}]overlay=eof_action=pass:repeatlast=0[captioned_{name}]"
            )
            shots.append(f"[captioned_{name}]")
            if voice:
                voices.append((voice, round((start + delay) * 1000)))
        else:
            shots.append(f"[{name}]")
        start += count / FPS
    filters.append(f"{''.join(shots)}concat=n={len(shots)}:v=1:a=0,fps={FPS}[picture]")

    library = ROOT / "resources/audio"
    music = input_file(library / "lancer-flight.mp3")
    filters.append(f"[{music}:a]atrim=start=36.5:duration={duration},asetpts=PTS-STARTPTS,"
                   f"volume=0.40,afade=t=in:st=0:d=0.1,afade=t=out:st={duration - .55}:d=0.55[music]")
    sounds.append("[music]")
    for index, (voice, delay) in enumerate(voices):
        source = input_file(GAME / "Art/Radio/Trials/Processed" / f"{voice['clip']}.wav")
        filters.append(f"[{source}:a]atrim=start={voice['start']}:duration={voice['duration']},"
                       f"asetpts=PTS-STARTPTS,afade=t=in:st=0:d=0.035,"
                       f"afade=t=out:st={voice['duration'] - .045}:d=0.045,"
                       f"volume=1.45,adelay={delay}:all=1[voice{index}]")
        sounds.append(f"[voice{index}]")
    for effect, cues in EFFECTS.items():
        source = input_file(library / f"{effect}.mp3")
        inputs = "".join(f"[{effect}{index}]" for index in range(len(cues)))
        filters.append(f"[{source}:a]asplit={len(cues)}{inputs}")
        for index, (delay, level) in enumerate(cues):
            filters.append(f"[{effect}{index}]volume={level},adelay={delay}:all=1[{effect}cue{index}]")
            sounds.append(f"[{effect}cue{index}]")
    filters.append(f"{''.join(sounds)}amix=inputs={len(sounds)}:duration=first:normalize=0,"
                   "alimiter=limit=0.92:level=0:latency=1[sound]")
    result = scratch / "header.mp4"
    run_ffmpeg(ffmpeg, [*arguments, "-filter_complex", ";".join(filters),
                       "-map", "[picture]", "-map", "[sound]", "-c:v", "h264_videotoolbox",
                       "-b:v", "28M", "-profile:v", "high", "-bf", "0", "-r", str(FPS),
                       "-fps_mode", "cfr", "-colorspace", "bt709", "-color_trc", "bt709",
                       "-color_primaries", "bt709", "-c:a", "aac", "-b:a", "256k",
                       "-ar", "48000", "-ac", "2", "-movflags", "+faststart", result])
    result.replace(output / "KestrelFrontier-Combat-Header.mp4")


def compile_headline_renderer(locales, scratch):
    if not SYSTEM_HEADLINE_FONTS.keys() & set(locales):
        return None
    renderer = scratch / "render-headline"
    modules = scratch / "modules"
    subprocess.run(["swiftc", "-module-cache-path", str(modules),
                    SCENES / "render-headline.swift", "-o", renderer], check=True)
    if modules.exists():
        shutil.rmtree(modules)
    return renderer


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "build/StoreCombatGallery")
    parser.add_argument("--locale", default="en-US",
                        help="Storefront locale, a comma-separated list, or all with --screenshots-only")
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--capture", action="store_true", help="Render fresh, reusable backgrounds")
    parser.add_argument("--screenshots-only", action="store_true", help="Skip trailer capture and export")
    args = parser.parse_args()
    ffmpeg = None
    if args.capture or not args.screenshots_only:
        executable = shutil.which(args.ffmpeg)
        if not executable:
            parser.error("FFmpeg with h264_videotoolbox is required")
        ffmpeg = str(Path(executable).resolve())
    video_copy = json.loads((SCENES / "copy.json").read_text())
    still_copy = json.loads((SCENES / "screenshots.json").read_text())
    for locale, lines in video_copy.items():
        still_copy[locale] = {shot: line.get("stillText", line["text"]) for shot, line in lines.items()}
    selected = sorted(still_copy) if args.locale == "all" else args.locale.split(",")
    unknown = set(selected) - still_copy.keys()
    if unknown:
        parser.error(f"Unknown storefront locales: {', '.join(sorted(unknown))}")
    if args.locale == "all":
        supported = {path.stem for path in (ROOT / "fastlane/storefront/ios").glob("*.json")}
        if supported != still_copy.keys():
            parser.error("Screenshot translations must match the supported App Store locales")
    if not args.screenshots_only and args.locale not in video_copy:
        parser.error("Use --screenshots-only for locales without a video edit")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    backgrounds = output / "backgrounds"
    if args.capture:
        capture_stills(ffmpeg, backgrounds)
        if not args.screenshots_only:
            capture_video(ffmpeg, backgrounds)
    with TemporaryDirectory(dir=output) as temp:
        renderer = compile_headline_renderer(selected, Path(temp))
        for locale in selected:
            copy = {shot: {"text": text} for shot, text in still_copy[locale].items()}
            export_stills(backgrounds, output / locale, copy, locale, renderer)
            print(f"Exported {locale} screenshots", flush=True)
    if not args.screenshots_only:
        with TemporaryDirectory(dir=output) as temp:
            export_video(ffmpeg, backgrounds, output / args.locale, video_copy[args.locale], Path(temp))


if __name__ == "__main__":
    main()
