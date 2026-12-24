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

ROOT = Path(__file__).resolve().parents[2]
CAPTURE = ROOT / "tools/capture"
NATIVE = ROOT / "build/NativePreviews"
STYLES = runpy.run_path(str(CAPTURE / "render-combat-store.py"))
SCENES = CAPTURE / "combat-store"
FPS = 30
POSTER = "00:00:02:15"
LAN = {
    "ar-SA": "وحتى 8 طيارين عبر شبكة Wi-Fi محلية",
    "bn-BD": "স্থানীয় Wi-Fi-তে সর্বোচ্চ ৮ পাইলট",
    "de-DE": "AUCH IM WLAN: BIS ZU 8 PILOTEN",
    "en-US": "ALSO ON LOCAL WI-FI: UP TO 8 PILOTS",
    "es-ES": "TAMBIÉN POR WI-FI LOCAL: HASTA 8 PILOTOS",
    "fr-FR": "AUSSI EN WI-FI LOCAL : JUSQU’À 8 PILOTES",
    "hi": "स्थानीय Wi-Fi पर भी: 8 पायलट तक",
    "id": "JUGA VIA WI-FI LOKAL: HINGGA 8 PILOT",
    "it": "ANCHE IN WI-FI LOCALE: FINO A 8 PILOTI",
    "ja": "ローカルWi-Fiで最大8人対戦",
    "ko": "로컬 Wi-Fi에서 최대 8인 대전",
    "pl": "TAKŻE W LOKALNYM WI-FI: DO 8 PILOTÓW",
    "pt-BR": "TAMBÉM NO WI-FI LOCAL: ATÉ 8 PILOTOS",
    "pt-PT": "TAMBÉM EM WI-FI LOCAL: ATÉ 8 PILOTOS",
    "ru": "ДО 8 ПИЛОТОВ В ЛОКАЛЬНОЙ СЕТИ",
    "th": "เล่นผ่าน Wi-Fi ในวงเดียวกันได้สูงสุด 8 คน",
    "tr": "YEREL WI-FI’DA DA: 8 PİLOTA KADAR",
    "uk": "ДО 8 ПІЛОТІВ У ЛОКАЛЬНІЙ МЕРЕЖІ",
    "vi": "CHƠI QUA WI-FI NỘI BỘ: TỐI ĐA 8 PHI CÔNG",
    "zh-Hans": "本地 Wi-Fi 最多支持 8 人对战",
    "zh-Hant": "本機 Wi-Fi 最多支援 8 人對戰",
}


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


def encode(ffmpeg, output, size, layout, cut_list, caption, args, locale, shaper, scratch):
    width, height = size
    filters, inputs, clips = [], [], []
    duration = sum(c.length for c in cut_list)

    def media(path, opts):
        idx = inputs.count("-i")
        inputs.extend([*opts, "-i", str(path)])
        return idx

    for n, cut in enumerate(cut_list):
        custom_lan = cut.caption == "lan" and args.lan_capture
        file = args.lan_capture if custom_lan else args.source / f"{args.device}-{cut.name}.mp4"
        pos = args.lan_start if custom_lan else cut.start
        if not file.is_file():
            raise SystemExit(f"Missing native input: {file}")
        # Preserve frame proportions; no stretch or mock device frames.
        footage = media(file, ["-ss", str(pos), "-t", str(cut.length)])
        filters.append(
            f"[{footage}:v]fps={FPS},scale={width}:{height}:force_original_aspect_ratio=increase:"
            f"force_divisible_by=2:flags=lanczos,crop={width}:{height},setsar=1,format=yuv420p,"
            f"tpad=stop_mode=clone:stop_duration=0.1,trim=duration={cut.length},setpts=PTS-STARTPTS[base{n}]"
        )
        if cut.caption:
            overlay = scratch / f"{cut.caption}.png"
            STYLES["portrait_overlay"](size, layout[cut.caption], caption[cut.caption],
                                       locale, shaper).save(overlay)
            over = media(overlay, ["-loop", "1", "-framerate", str(FPS), "-t", str(cut.length)])
            filters.append(f"[{over}:v]format=rgba,fade=t=in:st=0:d=0.24:alpha=1,"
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
    parser.add_argument("--source", type=Path, default=NATIVE, help="Native capture masters.")
    parser.add_argument("--output", type=Path, required=True, help="Generated locale directories.")
    parser.add_argument("--locale", default="en-US", help="One App Store locale, comma-separated locales, or all.")
    parser.add_argument("--device", choices=SIZES, default="iPhone")
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--lan-capture", type=Path, help="Optional verified real local network screen capture.")
    parser.add_argument("--lan-start", type=float, default=0.0)
    args = parser.parse_args()
    ffmpeg = shutil.which(args.ffmpeg)
    if not ffmpeg:
        parser.error("Provide FFmpeg with libx264 support via --ffmpeg.")
    text = json.loads((SCENES / "screenshots.json").read_text())
    for locale, edition in json.loads((SCENES / "copy.json").read_text()).items():
        if locale not in text and "stillText" in edition.get("sen", {}):
            text[locale] = {"sen": edition["sen"]["stillText"]}
    if set(text) != set(LAN):
        parser.error("App Preview copy must cover exactly the current gallery locales.")
    locales = list(text) if args.locale == "all" else args.locale.split(",")
    portraits = STYLES["Portrait"]
    layout = {"campaign": portraits("Lancer2", True, height=.71, narrow_inset=.018),
              "lan": portraits("Lancer5", False, height=.65, narrow_inset=.018)}
    args.output.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="kestrel-preview-", dir=args.output) as directory:
        scratch = Path(directory)
        shaper = STYLES["compile_headline_renderer"](locales, scratch)
        for locale in locales:
            if locale not in text:
                parser.error(f"No exact caption translation for {locale}.")
            out = args.output / locale
            out.mkdir(parents=True, exist_ok=True)
            encode(ffmpeg, out / f"KestrelFrontier-AppPreview-{args.device}.mp4",
                   SIZES[args.device], layout, CUTS[args.device],
                   {"campaign": text[locale]["sen"], "lan": LAN[locale]}, args, locale, shaper, scratch)


if __name__ == "__main__":
    main()
