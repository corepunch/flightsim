"""Pipe local source motion into the offline Harbor patrol test floor."""
import argparse
import math
from pathlib import Path
import struct
import subprocess
import sys

from pose import CALIBRATION, inverse, load, multiply, rotate, unit

ROOT = Path(__file__).resolve().parents[3]
PLAYER = ROOT / "build/HarborChecks/locomotion-clips"
# Name, number of complete cycles. Clips cut directly to the next take.
REVIEW = (
    ("fn5_ref_Loco_Idle", 2),
    ("fn5_ref_Loco_Slow_D1", 3),
    ("fn4_loco_balance_near_idle", 1),
    ("fn4_loco_balance_near_slow_000", 3),
    ("fn4_loco_balance_near_slow_090", 2),
    ("fn5_loco_turn_lowgloved_090", 1),
    ("fn4_weave_l_static_V2", 1),
    ("fn5_fspc_finesse_l_straight_step_head_light", 1),
    ("fn5_fspc_finesse_r_hook_step_head_light", 1),
)
SIDES = ("Left", "Right")


def binding(secondary):
    # Both targets have three spinal links and one neck. Match the top of
    # each chain so that shoulders and head inherit the full source turn.
    result = {n: (n, n) for n in ("Hips", "Spine", "Spine1", "Head")}
    result.update(Spine2=("Spine3", "Spine3"), Neck=("Neck1", "Neck1"))
    for side in SIDES:
        for part in ("UpLeg", "Leg", "Foot", "ToeBase", "Shoulder", "Arm", "ForeArm"):
            name = side + part
            result[name] = name, name
        hand = side + "Hand"
        prefix = "secondary_" if secondary else ""
        result[hand] = prefix + hand, hand
        # The glove supplies one common knuckle chain. The referee supplies
        # separate fingers. Both express flexion relative to an open palm.
        for finger in ("Index", "Middle", "Ring", "Pinky"):
            for i, glove in enumerate(("InHandMiddle", "HandMiddle1", "HandMiddle2"), 1):
                name = hand + finger + str(i)
                result[name] = (prefix + name if secondary else side + glove, hand)
        for i in range(1, 4 if secondary else 3):
            name = hand + "Thumb" + str(i)
            result[name] = prefix + name, hand + "Thumb" + str(min(2, i))
    return result


def facing(q):
    # The body faces +X in trajectory space. Normalize the entry heading
    # once, leaving the full root turn and the original travel intact.
    half = -math.pi / 4 - math.atan2(q[1], q[3])
    return 0., math.sin(half), 0., math.cos(half)


def label(text):
    raw = text.encode("ascii")
    if not 0 < len(raw) <= 127 or b"\0" in raw:
        raise ValueError("invalid preview label")
    return bytes([len(raw)]) + raw


def encode(rigs, reference, clip, repeats):
    secondary = "secondary_LeftHand.q" in clip.keys
    rig = rigs["rig_cornerman" if secondary else "rig_boxer"]
    mapping = binding(secondary)
    channels = list(dict.fromkeys(mapping.values()))
    chain = rig.chain(n for n, _ in channels)
    for name, _ in chain:
        if name != "Reference" and name + ".q" not in clip.keys:
            raise ValueError(f"{clip.name} has no {name} rotation")
    # Height change and planar movement are expressed in leg lengths so
    # each actor keeps its own bind lengths, heel height and proportions.
    leg = sum(math.dist(reference[s + part][0], reference[s + child][0])
              for s in SIDES for part, child in (("UpLeg", "Leg"), ("Leg", "Foot"))) / 2
    start = clip.sample(0)
    heading = facing(start["AITrajectory.q"])
    origin = start["AITrajectory.t"]
    data = bytearray(label(clip.name))
    data.extend(struct.pack("<HBBB", clip.end, repeats, len(mapping), len(channels)))
    for name, channel in mapping.items():
        data.extend(label(name))
        data.append(channels.index(channel))
    frame = struct.Struct("<5f" + "4h" * len(channels))
    for tick in range(clip.end + 1):
        samples = clip.sample(tick) if tick else start
        pose = rig.evaluate(chain, samples)
        travel = rotate(heading, tuple(x-y for x, y in zip(samples["AITrajectory.t"], origin)))
        hips = rotate(heading, tuple(x-y for x, y in zip(pose["Hips"][0], samples["AITrajectory.t"])))
        root = (travel[0], travel[2], hips[0], hips[1]+travel[1]-reference["Hips"][0][1], hips[2])
        rotations = []
        for source, neutral in channels:
            q = unit(multiply(heading, multiply(pose[source][1], inverse(reference[neutral][1]))))
            rotations.extend(round(x * 32767) for x in q)
        data.extend(frame.pack(*(x / leg for x in root), *rotations))
    return data


def stream(path, selection):
    if not 1 <= len(selection) <= 9:
        raise ValueError("select one to nine clips")
    rigs, clips = load(path, [name for name, _ in selection])
    rig = rigs["rig_boxer"]
    reference = rig.evaluate(rig.chain(n for n, _ in binding(False).values()), clips[CALIBRATION].sample(0))
    yield b"LCP1" + bytes([len(selection)])
    for name, count in selection:
        yield encode(rigs, reference, clips[name], count)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Local PS3 ISO or complete gameplay BIG")
    parser.add_argument("--clip", action="append", help="Exact absolute clip name, repeat for multiple takes")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--check", action="store_true", help="Evaluate both skinned officers without a window")
    action.add_argument("--movie", type=Path, help="Silent 60 fps MP4 output")
    parser.add_argument("--view", choices=("front", "three-quarter", "side", "rear"), default="three-quarter")
    args = parser.parse_args()
    selection = [(n, 1) for n in args.clip] if args.clip else REVIEW
    command = [str(PLAYER), args.view]
    if args.check:
        command.append("--check")
    if args.movie:
        if args.movie.exists():
            parser.error("output already exists")
        command.extend(["--movie", str(args.movie.resolve())])
    subprocess.run(["make", "-j3", "-f", "games/harbor-district/tests/LocomotionReview.mk",
                    "locomotion-clips"], cwd=ROOT, check=True)
    packets = stream(args.source, selection)
    header = next(packets)
    with subprocess.Popen(command, cwd=ROOT, stdin=subprocess.PIPE) as player:
        with player.stdin as pipe:
            pipe.write(header)
            for packet in packets:
                pipe.write(packet)
        return player.wait()


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Could not preview motion: {error}")
