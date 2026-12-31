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


def binding(secondary=False, *, bare_hands=False):
    # Both targets have three spinal links and one neck. Match the top of
    # each chain so that shoulders and head inherit the full source turn.
    result = {n: (n, n) for n in ("Hips", "Spine", "Spine1", "Head")}
    result.update(Spine2=("Spine3", "Spine3"), Neck=("Neck1", "Neck1"))
    for side in SIDES:
        for part in ("UpLeg", "Leg", "Foot", "ToeBase", "Shoulder", "Arm", "ForeArm"):
            name = side + part
            result[name] = name, name
        hand = side + "Hand"
        if bare_hands:
            result[hand] = hand, hand
            for finger in ("Index", "Middle", "Ring", "Pinky", "Thumb"):
                for i in range(1, 4):
                    name = hand + finger + str(i)
                    result[name] = name, name
            continue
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


def leg_length(reference):
    return sum(math.dist(reference[s + part][0], reference[s + child][0])
               for s in SIDES for part, child in (("UpLeg", "Leg"), ("Leg", "Foot"))) / 2


def encode(rig, reference, clip, repeats, mapping, start=0, stop=None, plant=None, facing_channel=False):
    """Pack one take. `facing_channel` moves the trajectory's own turn out of the
    body into a named "Trajectory" rotation, so gameplay can own the heading."""
    stop = clip.end if stop is None else stop
    channels = list(dict.fromkeys(mapping.values()))
    chain = rig.chain(n for n, _ in channels)
    for name, _ in chain:
        if name != "Reference" and name + ".q" not in clip.keys:
            raise ValueError(f"{clip.name} has no {name} rotation")
    # Height change and planar movement are expressed in leg lengths so
    # each actor keeps its own bind lengths, heel height and proportions.
    leg = leg_length(reference)
    data = bytearray(label(clip.name))
    extra = int(facing_channel)
    data.extend(struct.pack("<HBBB", stop-start, repeats, len(mapping)+extra, len(channels)+extra))
    for name, channel in mapping.items():
        data.extend(label(name))
        data.append(channels.index(channel))
    if facing_channel:
        data.extend(label("Trajectory"))
        data.append(len(channels))
    if plant:
        fps = 60*clip.rate
        data.extend(plant.header(fps))
    frame = struct.Struct("<5f" + "4h" * (len(channels)+extra))
    for tick, samples in enumerate(clip.frames(start, stop)):
        if tick == 0:
            heading = facing(samples["AITrajectory.q"])
            origin = samples["AITrajectory.t"]
            entry = inverse(samples["AITrajectory.q"])
        pose = rig.evaluate(chain, samples)
        travel = rotate(heading, tuple(x-y for x, y in zip(samples["AITrajectory.t"], origin)))
        hips = rotate(heading, tuple(x-y for x, y in zip(pose["Hips"][0], samples["AITrajectory.t"])))
        body = heading
        if facing_channel:
            _, y, _, w = multiply(entry, samples["AITrajectory.q"])
            turn = unit((0., y, 0., w))
            body = multiply(inverse(turn), heading)
            hips = rotate(inverse(turn), hips)
        root = (travel[0], travel[2], hips[0], hips[1]+travel[1]-reference["Hips"][0][1], hips[2])
        rotations = []
        for source, neutral in channels:
            q = unit(multiply(body, multiply(pose[source][1], inverse(reference[neutral][1]))))
            rotations.extend(round(x * 32767) for x in q)
        if facing_channel:
            rotations.extend(round(x * 32767) for x in turn)
        data.extend(frame.pack(*(x / leg for x in root), *rotations))
        if plant:
            data.extend(plant.pack(samples, fps))
    return data


def _label_at(packet, pos):
    if pos >= len(packet):
        raise ValueError("truncated clip packet")
    length = packet[pos]
    end = pos + 1 + length
    if not length or end > len(packet):
        raise ValueError("truncated clip packet")
    return packet[pos + 1:end].decode("ascii"), end


def _neg16(value):
    # A unit quaternion never lands on the int16 extreme, so negation fits.
    negated = -value
    return 32767 if negated > 32767 else negated


def mirror_packet(packet, name):
    """Reflect one encoded clip across X and give the reflected packet `name`.

    Travel and hip X flip sign. Each rotation becomes (-x, y, z, -w), then
    left and right channels trade places so the reflected limbs stay on the
    reflected joints. Foot markers follow the same swap. Scalar plant limits
    are unchanged.
    """
    packet = bytes(packet)
    _, pos = _label_at(packet, 0)
    if pos + 5 > len(packet):
        raise ValueError("truncated clip packet")
    ticks, _repeats, joints, channels = struct.unpack_from("<HBBB", packet, pos)
    pos += 5
    slots = {}
    for _ in range(joints):
        joint, pos = _label_at(packet, pos)
        if pos >= len(packet):
            raise ValueError("truncated clip packet")
        slot = packet[pos]
        pos += 1
        if slot >= channels or joint in slots:
            raise ValueError("invalid clip channel map")
        slots[joint] = slot
    pairs = []
    seen = set()
    for joint, slot in slots.items():
        if not joint.startswith("Left"):
            continue
        partner = "Right" + joint[4:]
        if partner not in slots:
            raise ValueError(f"{joint} has no mirrored partner")
        other = slots[partner]
        if slot == other or slot in seen or other in seen:
            raise ValueError(f"{joint} channel cannot be mirrored")
        seen.add(slot)
        seen.add(other)
        pairs.append((slot, other))
    for joint in slots:
        if joint.startswith("Right") and "Left" + joint[5:] not in slots:
            raise ValueError(f"{joint} has no mirrored partner")
    stride = 20 + 8 * channels
    framed = (ticks + 1) * stride
    rest = len(packet) - pos
    if rest == framed + 12 + (ticks + 1) * 16:
        pos += 12
        markers = 16
    elif rest == framed:
        markers = 0
    else:
        raise ValueError("unexpected clip packet size")
    frames = bytearray(packet[pos:])
    for tick in range(ticks + 1):
        base = tick * (stride + markers)
        root = list(struct.unpack_from("<5f", frames, base))
        root[0] = -root[0]
        root[2] = -root[2]
        struct.pack_into("<5f", frames, base, *root)
        for slot in range(channels):
            at = base + 20 + slot * 8
            x, y, z, w = struct.unpack_from("<4h", frames, at)
            struct.pack_into("<4h", frames, at, _neg16(x), y, z, _neg16(w))
        for left, right in pairs:
            a = base + 20 + left * 8
            b = base + 20 + right * 8
            frames[a:a + 8], frames[b:b + 8] = frames[b:b + 8], frames[a:a + 8]
        if markers:
            mark = base + stride
            block = bytes(frames[mark:mark + 16])
            frames[mark:mark + 16] = block[8:16] + block[0:8]
    return bytes(label(name)) + packet[packet[0] + 1:pos] + bytes(frames)


def stream(path, selection):
    if not 1 <= len(selection) <= 9:
        raise ValueError("select one to nine clips")
    rigs, clips = load(path, [name for name, _ in selection])
    rig = rigs["rig_boxer"]
    reference = rig.evaluate(rig.chain(n for n, _ in binding(False).values()), clips[CALIBRATION].sample(0))
    yield b"LCP1" + bytes([len(selection)])
    for name, count in selection:
        clip = clips[name]
        secondary = "secondary_LeftHand.q" in clip.keys
        actor = rigs["rig_cornerman" if secondary else "rig_boxer"]
        yield encode(actor, reference, clip, count, binding(secondary))


# Name, repetitions and inclusive 60 Hz review bounds. The stop is a
# continuous excerpt of the entrance, including its turn and weight shift.
NBA_REVIEW = (
    ("mg_referee0walk", 3, 0, None),
    ("cp_walkon_01", 1, 256, 480),
    ("mg_defuprightpivot90l", 1, 0, None),
    ("mg_defuprightpivot180r", 1, 0, None),
    ("mg_defupright0walkslow", 2, 0, None),
    ("mg_defupright0walkfast", 2, 0, None),
    ("mg_defupright270walkslow", 2, 0, None),
    ("cp_walkoff_01", 1, 0, 128),
    ("mg_refstandidle", 1, 0, 120),
)

# Directional defensive walk. Index order is the contract with HClipRunView
# and the steer tests: travel angle after the entry heading is removed, then
# idle, then the 90° and 180° pivots. A fifth field mirrors that source clip
# across X. The authored names 225/270/315 travel at +135°/+90°/+45°, so the
# negative angles are mirrors rather than missing takes. 45° pivots stay out
# so a small stick change keeps the gait.
NBA_PLAY = (
    ("mg_defupright0walkfast", 1, 0, None),
    ("mg_defupright315walkfast", 1, 0, None),
    ("mg_defupright270walkfast", 1, 0, None),
    ("mg_defupright225walkfast", 1, 0, None),
    ("mg_defupright180walkfast", 1, 0, None),
    ("mg_defupright225walkfast", 1, 0, None, "mg_defuprightm135walkfast"),
    ("mg_defupright270walkfast", 1, 0, None, "mg_defuprightm90walkfast"),
    ("mg_defupright315walkfast", 1, 0, None, "mg_defuprightm45walkfast"),
    ("mg_defuprightidle", 1, 0, 120),
    ("mg_defuprightpivot90l", 1, 0, None),
    ("mg_defuprightpivot90r", 1, 0, None),
    ("mg_defuprightpivot180l", 1, 0, None),
    ("mg_defuprightpivot180r", 1, 0, None),
)

# The live ground set. Forward gaits share left contact at phase zero, so one
# phase drives them all. The runtime reads speed and turn from the takes.
NBA_GROUND = (
    ("mg_refstandidle", 1, 0, None),
    ("mg_referee0walk", 1, 0, None),
    ("mg_referee0jog", 1, 0, None),
    ("mg_referee0run", 1, 0, None),
    ("mg_obfc0run", 1, 0, None),
    *((f"mg_obfcpivot{angle}{side}", 1, 0, None) for angle in (45, 90, 135, 180) for side in "LR"),
)


def nba_stream(path, selection, *, foot_ik=False, facing_channel=False):
    import ebo
    if not 1 <= len(selection) <= 16:
        raise ValueError("select one to sixteen clips")
    common = ebo.Bank(path, "common")
    rig = ebo.PlayerRig(common)
    mapping = binding(bare_hands=True)
    chain = rig.chain(n for n, _ in mapping.values())
    reference = rig.evaluate(chain, {})
    joints = {n for n, _ in chain}
    plant = None
    if foot_ik:
        plant = ebo.PlantCurves(ebo.plant_settings(common), reference, leg_length(reference))
    del common
    banks = [ebo.Bank(path, "newlocomotion")]
    if any(n not in banks[0].assets for n, *_ in selection):
        banks.append(ebo.Bank(path, "createplayer"))
    if any(not any(n in b.assets for b in banks) for n, *_ in selection):
        banks.append(ebo.Bank(path, "dunkcontest"))
    yield (b"LCP2" if plant else b"LCP1") + bytes([len(selection)])
    for item in selection:
        name, repeats, start, stop = item[:4]
        alias = item[4] if len(item) > 4 else None
        bank = next((b for b in banks if name in b.assets), None)
        if bank is None:
            raise ValueError(f"unknown NBA body clip {name}")
        clip = ebo.Clip(bank, rig, name, joints=joints, extra=ebo.PLANT_CURVES if plant else ())
        packet = encode(rig, reference, clip, repeats, mapping, start, stop, plant, facing_channel)
        yield mirror_packet(packet, alias) if alias else packet


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Local PS3 ISO or complete gameplay BIG")
    parser.add_argument("--nba", action="store_true", help="Use NBA Live 08 EBO body clips from a local PS3 ISO")
    height = parser.add_mutually_exclusive_group()
    height.add_argument("--foot-ik", action="store_true", help="Drive the shared foot solver from NBA marker curves")
    height.add_argument("--source-height", action="store_true", help="Keep scaled source height without sole alignment")
    parser.add_argument("--play", action="store_true", help="Walk on the interactive course with NBA clips")
    parser.add_argument("--clip", action="append", help="Exact absolute clip name, repeat for multiple takes")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--check", action="store_true", help="Evaluate both skinned officers without a window")
    action.add_argument("--play-check", action="store_true", help="Check both officers on stairs and ramps")
    action.add_argument("--movie", type=Path, help="Silent 60 fps MP4 output")
    parser.add_argument("--view", choices=("front", "three-quarter", "side", "rear"), default="three-quarter")
    args = parser.parse_args()
    if args.foot_ik and not args.nba:
        parser.error("--foot-ik needs an NBA bank with foot marker curves")
    if (args.play or args.play_check) and (not args.nba or not args.foot_ik or args.clip or args.check or args.movie or (args.play and args.play_check)):
        parser.error("--play and --play-check require --nba --foot-ik and the default set of takes")
    if args.nba:
        selection = [(n, 1, 0, None) for n in args.clip] if args.clip else (NBA_PLAY if args.play or args.play_check else NBA_REVIEW)
        packets = nba_stream(args.source, selection, foot_ik=args.foot_ik)
    else:
        selection = [(n, 1) for n in args.clip] if args.clip else REVIEW
        packets = stream(args.source, selection)
    command = [str(PLAYER), args.view]
    if args.play:
        command.append("--play")
    if args.play_check:
        command.append("--play-check")
    if args.check:
        command.append("--check")
    if args.movie:
        if args.movie.exists():
            parser.error("output already exists")
        command.extend(["--movie", str(args.movie.resolve())])
    if args.source_height:
        command.append("--source-height")
    subprocess.run(["make", "-j3", "-f", "games/harbor-district/tests/LocomotionReview.mk",
                    "locomotion-clips"], cwd=ROOT, check=True)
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
