#!/usr/bin/env python3
"""Capture and edit Arcline's landscape App Store previews."""

import argparse
import hashlib
import json
import runpy
import shutil
import subprocess
import wave
from array import array
from pathlib import Path
from tempfile import TemporaryDirectory

from arcline_artwork import portrait_caption


CAPTURE = Path(__file__).resolve().parent
ROOT = CAPTURE.parents[1]
ARCLINE = CAPTURE / "arcline-store"
APP = ROOT / "games/arcline/build/ios/iphonesimulator-arm64/Racing.app"
TV_APP = ROOT / "games/arcline/build/tvos/appletvsimulator-arm64/Racing.app"
AUDIO = ROOT / "games/arcline/audio"
PROFILES = {"iPhone": (1920, 886), "iPad": (1600, 1200), "AppleTV": (1920, 1080)}
FPS = 30
AUDIO_RATE = 48000


def source_file(plates, profile, clip):
    return plates / profile / clip["name"] / f"{clip['source']}.mp4"


def record(plates, profile, clips, simulator, reuse, app, weather=None):
    width, height = PROFILES[profile]
    build = hashlib.sha256((app / "Racing").read_bytes()).hexdigest()
    subprocess.run(["xcrun", "simctl", "install", simulator, app], check=True)
    for clip in clips:
        source = source_file(plates, profile, clip)
        telemetry = source.with_suffix(".json")
        metadata = source.with_suffix(".capture.json")
        expected = {"clip": clip, "build": build, "weather": weather}
        if reuse and source.is_file() and telemetry.is_file():
            previous = json.loads(metadata.read_text()) if metadata.is_file() else {}
            if previous == expected and source.stat().st_size and len(json.loads(telemetry.read_text())) == clip["frames"]:
                print(f"Reusing {profile} {clip['name']}", flush=True)
                continue
        source.parent.mkdir(parents=True, exist_ok=True)
        # A failed recorder launch must never certify footage from an older build.
        # Keep the existing take until its replacement has been fully validated.
        with TemporaryDirectory(dir=source.parent) as scratch:
            pending = Path(scratch) / source.name
            pending_telemetry = pending.with_suffix(".json")
            command = [
                "xcrun", "simctl", "launch", "--console", "--terminate-running-process",
                simulator, "com.corepunch.arcline",
                "-recordVideos", scratch, "-recordRace", "YES", "-recordClip", "YES", "-recordClean", "YES",
                "-recordTracks", str(clip["track"]), "-recordStart", str(clip["start"]),
                "-recordSeconds", str(clip["frames"] / FPS), "-recordCamera", clip["camera"],
                "-recordWidth", str(width), "-recordHeight", str(height),
            ]
            if weather:
                command += ["-raceWeather", weather]
            log_path = source.parent / "capture.log"
            with log_path.open("w") as log:
                result = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT)
            if result.returncode or not pending.is_file() or not pending_telemetry.is_file() or not pending.stat().st_size:
                raise RuntimeError(f"Capture failed for {profile} {clip['name']}. See {log_path}")
            if len(json.loads(pending_telemetry.read_text())) != clip["frames"]:
                raise RuntimeError(f"Capture frame count mismatch for {pending}")
            pending.replace(source)
            pending_telemetry.replace(telemetry)
            metadata.write_text(json.dumps(expected))
        print(f"Captured {profile} {clip['name']}", flush=True)


def read_loop(ffmpeg, asset):
    pcm = array("f")
    pcm.frombytes(subprocess.check_output([
        ffmpeg, "-v", "error", "-i", AUDIO / asset, "-ac", "1",
        "-ar", str(AUDIO_RATE), "-f", "f32le", "pipe:1",
    ]))
    if not pcm:
        raise ValueError(f"No audio decoded from {asset}")
    return pcm


def write_engines(ffmpeg, telemetry, destination):
    # Match the in-game speed, boost and skid response using the captured race state.
    engine = read_loop(ffmpeg, "engine.m4a")
    skid = read_loop(ffmpeg, "skid.m4a")
    frame_samples = AUDIO_RATE // FPS
    phase = skid_phase = 0
    rate = .75
    engine_gain = skid_gain = 0
    with wave.open(str(destination), "wb") as track:
        track.setparams((1, 2, AUDIO_RATE, 0, "NONE", "not compressed"))
        for speed, slide, boost, _clean in telemetry:
            desired_rate = .75 + .60 * speed + (.12 if boost else 0)
            desired_engine = .10 + .20 * speed + (.06 if boost else 0)
            desired_skid = .32 * slide
            samples = array("h")
            for _ in range(frame_samples):
                rate += .002 * (desired_rate - rate)
                engine_gain += .002 * (desired_engine - engine_gain)
                skid_gain += .002 * (desired_skid - skid_gain)
                head = int(phase)
                fraction = phase - head
                motor = engine[head] + fraction * (engine[(head + 1) % len(engine)] - engine[head])
                value = motor * engine_gain + skid[skid_phase] * skid_gain
                samples.append(round(32767 * max(-1, min(1, value))))
                phase = (phase + rate) % len(engine)
                skid_phase = (skid_phase + 1) % len(skid)
            track.writeframesraw(samples.tobytes())


def render(ffmpeg, plates, output, profile, clips, copy, locale, renderer, compositor):
    size = PROFILES[profile]
    frame_count = sum(clip["length"] for clip in clips)
    duration = frame_count / FPS
    destination = output / f"Arcline-Broadcast-Preview-{profile}.mp4"
    with TemporaryDirectory(dir=output) as temp:
        scratch = Path(temp)
        arguments, filters, shots, telemetry = [], [], [], []

        def input_file(path, *options):
            number = arguments.count("-i")
            arguments.extend([*options, "-i", path])
            return number

        for index, clip in enumerate(clips):
            source = source_file(plates, profile, clip)
            states = json.loads(source.with_suffix(".json").read_text())
            if len(states) != clip["frames"]:
                raise ValueError(f"{source} has {len(states)} telemetry frames, expected {clip['frames']}")
            first = clip.get("offset", 0)
            end_frame = first + clip["length"]
            selected = states[first:end_frame]
            failures = [first + i for i, state in enumerate(selected) if len(state) != 4 or not state[3]]
            if failures:
                raise ValueError(f"{source.name} edit includes contact or instability at frame {failures[0]}")
            telemetry.extend(selected)
            video = input_file(source)
            filters.append(f"[{video}:v]trim=start_frame={first}:end_frame={end_frame},setpts=N/({FPS}*TB),"
                           f"setsar=1,format=yuv420p[v{index}]")
            if "quote" not in clip:
                shots.append(f"[v{index}]")
                continue
            left = clip["portrait"] == "left"
            overlay = scratch / f"portrait-{index}.png"
            portrait_caption(size, clip["character"], copy[clip["quote"]], left,
                             clip.get("portraitHeight", 1.0), locale, renderer, compositor).save(overlay)
            art = input_file(overlay, "-loop", "1", "-framerate", str(FPS))
            start, end = clip.get("captionStart", .38), clip["length"] / FPS - .35
            fade = .17
            shift = -18 if left else 18
            filters.append(f"[{art}:v]format=rgba,fade=t=in:st={start}:d={fade}:alpha=1,"
                           f"fade=t=out:st={end - fade}:d={fade}:alpha=1[p{index}]")
            filters.append(f"[v{index}][p{index}]overlay="
                           f"x='{shift}*pow(1-clip((t-{start})/{fade},0,1),2)':"
                           f"enable='between(t,{start},{end})':shortest=1[c{index}]")
            shots.append(f"[c{index}]")
        filters.append(f"{''.join(shots)}concat=n={len(shots)}:v=1:a=0[v]")

        engines = scratch / "race-engines.wav"
        write_engines(ffmpeg, telemetry, engines)
        sound = input_file(engines)
        music = input_file(AUDIO / "music-race-apex.mp3", "-ss", "12")
        filters.extend([
            f"[{sound}:a]aformat=channel_layouts=stereo,volume=.72,afade=t=in:st=0:d=0.08[eng]",
            f"[{music}:a]atrim=duration={duration},asetpts=PTS-STARTPTS,volume=.48,"
            "afade=t=in:st=0:d=0.22[score]",
            f"[eng][score]amix=inputs=2:duration=first:normalize=0,alimiter=limit=.89:"
            f"level=0:latency=1,afade=t=out:st={duration - .42}:d=0.42[a]",
        ])
        result = scratch / "preview.mp4"
        subprocess.run([
            ffmpeg, "-hide_banner", "-loglevel", "error", "-y", *arguments,
            "-filter_complex", ";".join(filters), "-map", "[v]", "-map", "[a]",
            "-r", str(FPS), "-t", str(duration), "-pix_fmt", "yuv420p",
            "-c:v", "h264_videotoolbox", "-profile:v", "high", "-level:v", "4.0", "-bf", "0",
            "-b:v", "11M", "-color_range", "tv", "-colorspace", "bt709",
            "-color_trc", "bt709", "-color_primaries", "bt709",
            "-c:a", "aac", "-b:a", "256k", "-ar", str(AUDIO_RATE), "-ac", "2",
            "-movflags", "+faststart", result,
        ], check=True)
        result.replace(destination)
        subprocess.run([
            ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-ss", "3.6",
            "-i", destination, "-frames:v", "1", "-q:v", "2",
            output / f"Arcline-Poster-{profile}.jpg",
        ], check=True)
    print(destination, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "build/ArclineBroadcastStore/video")
    parser.add_argument("--recipe", type=Path, default=ARCLINE / "preview.json")
    parser.add_argument("--profile", choices=tuple(PROFILES), action="append")
    parser.add_argument("--locale", default="en-US")
    parser.add_argument("--weather", choices=("dry", "rain"))
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--iphone-simulator", help="Record fresh iPhone clips on this booted Simulator")
    parser.add_argument("--ipad-simulator", help="Record fresh iPad clips on this booted Simulator")
    parser.add_argument("--apple-tv-simulator", help="Capture native tvOS footage on this booted Simulator")
    parser.add_argument("--tv-layout-draft-simulator", help="Draft the 16:9 cut using the shared iOS renderer")
    parser.add_argument("--reuse-clips", action="store_true", help="Keep complete captures from this cut when recording")
    parser.add_argument("--capture-only", action="store_true", help="Record the configured clips without compositing")
    args = parser.parse_args()
    ffmpeg = shutil.which(args.ffmpeg)
    if not ffmpeg:
        parser.error("FFmpeg with VideoToolbox support is required")
    recipe = json.loads(args.recipe.read_text())
    if args.locale not in recipe["copy"]:
        parser.error(f"No preview copy for {args.locale}")
    output = args.output.resolve()
    localized = output / args.locale
    localized.mkdir(parents=True, exist_ok=True)
    recordings = {clip["name"]: clip for clip in recipe["clips"]}
    edit = []
    for piece in recipe["edit"]:
        recording = recordings[piece["name"]]
        clip = {**recording, "length": recording["frames"], **piece}
        if clip.get("offset", 0) < 0 or not 0 < clip["length"] <= clip["frames"] - clip.get("offset", 0):
            parser.error(f"Edit range for {clip['name']} exceeds the capture")
        edit.append(clip)
    chase = sum(clip["length"] for clip in edit if clip["camera"] == "chase")
    if chase * 2 != sum(clip["length"] for clip in edit):
        parser.error("Use equal durations for the game camera and the broadcast cameras")
    if not any(clip["camera"] == "drone" for clip in edit):
        parser.error("The broadcast cut needs a drone shot")
    compositor = runpy.run_path(str(CAPTURE / "render-combat-store.py"))
    if args.apple_tv_simulator and args.tv_layout_draft_simulator:
        parser.error("Choose native Apple TV capture or a shared-renderer layout draft, not both")
    if args.tv_layout_draft_simulator and not output.name.endswith("-draft"):
        parser.error("Use an output folder ending in -draft for iOS-rendered TV layouts")
    simulators = {"iPhone": (args.iphone_simulator, APP), "iPad": (args.ipad_simulator, APP),
                  "AppleTV": (args.apple_tv_simulator, TV_APP) if args.apple_tv_simulator
                  else (args.tv_layout_draft_simulator, APP)}
    with TemporaryDirectory(dir=output) as temp:
        renderer = compositor["compile_headline_renderer"]([args.locale], Path(temp))
        for profile in args.profile or ("iPhone", "iPad"):
            simulator, app = simulators[profile]
            if simulator:
                record(output / "plates", profile, recipe["clips"], simulator, args.reuse_clips, app, args.weather)
            if args.capture_only:
                continue
            render(ffmpeg, output / "plates", localized, profile, edit,
                   recipe["copy"][args.locale], args.locale, renderer, compositor)


if __name__ == "__main__":
    main()
