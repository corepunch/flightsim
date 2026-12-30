"""Local FK for the named PS3 ANT humanoid rigs. All lengths stay in source units."""
import math

from source import banks
from stream import records
from tracks import vbr
from validate import Validation, _read_markers
from vbr import Decoder

IDENTITY = (0., 0., 0., 1.)
ZERO = (0., 0., 0.)
CALIBRATION = "fn5_clip_test_tpose"


def multiply(q, r):
    x, y, z, w = q
    a, b, c, d = r
    return (w*a + x*d + y*c - z*b, w*b + y*d + z*a - x*c,
            w*c + z*d + x*b - y*a, w*d - x*a - y*b - z*c)


def inverse(q):
    x, y, z, w = q
    return -x, -y, -z, w


def rotate(q, v):
    return multiply(multiply(q, (*v, 0.)), inverse(q))[:3]


def unit(q):
    norm = math.hypot(*q)
    if not .95 <= norm <= 1.05:
        raise ValueError("invalid joint rotation")
    return tuple(x / norm for x in q)


class Hierarchy:
    """Named local defaults and a parent-first hierarchy shared by the readers."""
    def chain(self, names):
        """Keep only requested joints and their ancestors in parent-first order."""
        keep = set()
        for name in names:
            while name and name not in keep:
                if name not in self.parents:
                    raise ValueError(f"unknown source joint {name}")
                if any(abs(s - 1) > 2**-23 for s in self.defaults[name + ".s"]):
                    raise ValueError(f"scaled source joint {name}")
                keep.add(name)
                name = self.parents[name]
        return tuple((name, parent) for name, parent in self.parents.items() if name in keep)

    def evaluate(self, chain, samples):
        pose = {None: (ZERO, IDENTITY)}
        for name, parent in chain:
            point, rotation = pose[parent]
            pos = samples.get(name + ".t", self.defaults[name + ".t"])
            q = samples.get(name + ".q", self.defaults[name + ".q"])
            delta = rotate(rotation, pos)
            pose[name] = (tuple(x+y for x, y in zip(point, delta)), multiply(rotation, q))
        return pose


class Rig(Hierarchy):
    def __init__(self, rig, skeleton):
        self.parents = {}
        self.defaults = {}
        joints = tuple(skeleton.joints())
        for name, parent in joints:
            if not name or name in self.parents:
                raise ValueError("missing or duplicate joint")
            self.parents[name] = joints[parent][0] if parent >= 0 else None
        for label, value in rig.rig_defaults():
            _, sep, slot = label.partition(".")
            name, _, kind = slot.rpartition(".")
            if not sep or name not in self.parents or slot in self.defaults:
                raise ValueError("invalid default joint binding")
            if (kind not in ("s", "q", "t") or len(value) != (4 if kind == "q" else 3)):
                raise ValueError("invalid default joint type")
            self.defaults[slot] = unit(value) if kind == "q" else value
        if len(self.defaults) != 3 * len(joints):
            raise ValueError("incomplete joint defaults")


def blend(a, b, weight):
    """Shortest-path normalized interpolation of overlapping hand rotations."""
    if a.keys() != b.keys() or not 0 <= weight <= 1:
        raise ValueError("invalid hand blend")
    result = {}
    for key, q in a.items():
        r = b[key]
        sign = -1 if sum(x*y for x, y in zip(q, r)) < 0 else 1
        mixed = tuple(x + weight*(sign*y-x) for x, y in zip(q, r))
        norm = math.hypot(*mixed)
        result[key] = tuple(x/norm for x in mixed)
    return result


class Hand:
    """Observed unwarped type-3 overlaps in event-tagged body sequences."""
    def __init__(self, catalog, entries):
        self.parts = []
        for item, controller, animation in entries:
            track = Clip(catalog, controller, animation, hand=True)
            start = item.scalar("StartTime")
            lo, hi = start + item.scalar("StartInTime"), start + item.scalar("EndInTime")
            scale = item.scalar("Scale")
            if (lo > hi or not math.isfinite(scale) or scale <= 0 or
                    (self.parts and not self.parts[-1][0] <= lo <= self.parts[-1][1] <= hi)):
                raise ValueError("unsupported hand timing")
            self.parts.append((lo, hi, start, scale, track))

    def sample(self, time):
        current = None
        for lo, hi, start, scale, track in self.parts:
            if time < lo:
                break
            tick = (min(time, hi) - start)*scale
            if not -.001 <= tick <= track.end+.001:
                raise ValueError("invalid hand sample time")
            pose = track.sample(min(track.end, max(0., tick)))
            if current is not None and time < previous_end:
                pose = blend(current, pose, (time-lo)/(previous_end-lo))
            current, previous_end = pose, hi
        return current or {}


class Clip:
    """One absolute authored clip with optional separate hand tracks."""
    def __init__(self, catalog, controller, animation, *, hand=False):
        base = animation.base()
        self.name = controller.name
        if animation.kind not in ("VbrAnimationAsset", "Vbr2AnimationAsset") or base.scalar("Additive"):
            raise ValueError(f"{self.name} requires a different codec or additive base")
        self.decoder = Decoder(animation, vbr(animation))
        self.keys = catalog.bind(controller, base, self.decoder.totals)
        self.hands = []
        if hand and (not self.keys or any(k[0] != 0 for k in self.keys.values())):
            raise ValueError("unsupported hand layer")
        if not hand and not {"Hips.t", "Hips.q", "AITrajectory.q", "AITrajectory.t"} <= self.keys.keys():
            raise ValueError(f"{self.name} is missing the body or trajectory")
        if controller.scalar("FPS") != 60 or controller.scalar("FPSScale") != 1:
            raise ValueError(f"{self.name} requires a different sampling clock")
        self.end = self.decoder.layout.ticks[-1]
        if not 1 <= self.end <= 3600:
            raise ValueError("preview requires 1–3600 ticks")

    def sample(self, tick):
        raw = dict(zip(self.keys, self.decoder.sample(tick, self.keys.values())))
        for hand in self.hands:
            raw.update(hand.sample(tick))
        return raw

    def frames(self, start, stop):
        for tick in range(start, stop+1):
            yield self.sample(tick)


def _sequences(objects, selected):
    """Resolve self-contained single-body sequences with independent hand overlaps."""
    for actor in objects.values():
        if actor.kind != "ActorControllerAsset" or actor.scalar("NumTracks") != 3:
            continue
        tracks = tuple(actor.children("Tracks", "SequenceAnimTrack"))
        if len(tracks) != 3:
            raise ValueError("invalid actor track count")
        body, *hands = tracks
        if body.scalar("NumAnims") != 1:
            continue
        item, = body.children("Anims", "SequenceAnimation")
        key = item.scalar("Asset")
        if key not in selected or not next(_read_markers(actor, objects), None):
            continue
        if (body.scalar("NumWarpers") or item.scalar("StartTime") or item.scalar("StartInTime")
                or item.scalar("Scale") != 1 or item.scalar("EndInTime") != actor.scalar("Length")):
            continue
        layers = []
        for track in hands:
            entries = []
            for entry in track.children("Anims", "SequenceAnimation"):
                clip = objects[entry.scalar("Asset")]
                if (track.scalar("NumWarpers") or clip.scalar("Target") != track.scalar("Target")
                        or objects[entry.scalar("BlendAsset")].scalar("CurveType") != 3
                        or entry.scalar("StartHoldTime") or entry.scalar("EndHoldTime")):
                    raise ValueError("unsupported sequence blend or timing")
                entries.append((entry, clip, objects[clip.scalar("Anim")]))
            if not entries or len(entries) != track.scalar("NumAnims"):
                raise ValueError("invalid hand track count")
            layers.append(entries)
        yield key, (item.scalar("EndInTime"), layers)


def _timing(sequence):
    end, layers = sequence
    fields = ("Asset", "StartTime", "StartInTime", "EndInTime", "Scale")
    return end, tuple(tuple(tuple(item.scalar(f) for f in fields) for item, _, _ in layer) for layer in layers)


def load(path, requested):
    """Keep the original banks local. Resolve shared layouts and repeated GUIDs once."""
    names = set(requested) | {CALIBRATION}
    catalog = Validation()
    rigs, found, layers = {}, {}, {}
    for _, data in banks(path):
        objects = {o.guid: o for o in records(data)}
        catalog.index(objects, markers=False)
        selected = set()
        for obj in objects.values():
            if obj.kind == "RigAsset" and obj.name in ("rig_boxer", "rig_cornerman"):
                rigs[obj.name] = Rig(obj, objects[obj.scalar("Skeleton")])
            if obj.kind == "ClipControllerAsset" and obj.name in names:
                if obj.name in found and obj.guid != found[obj.name][0].guid:
                    raise ValueError(f"ambiguous clip {obj.name}")
                found[obj.name] = obj, objects[obj.scalar("Anim")]
                selected.add(obj.guid)
        if selected:
            for key, sequence in _sequences(objects, selected):
                if key in layers and _timing(layers[key]) != _timing(sequence):
                    raise ValueError("ambiguous body sequence timing or hand layers")
                layers[key] = sequence
    if names - found.keys() or "rig_boxer" not in rigs:
        raise ValueError(f"missing animation bank or rig, unresolved {sorted(names - found.keys())}")
    clips = {}
    for name, (controller, animation) in found.items():
        clip = clips[name] = Clip(catalog, controller, animation)
        if controller.guid in layers:
            end, tracks = layers[controller.guid]
            if not 0 < end <= clip.end or animation.base().scalar("TrimOffset"):
                raise ValueError("unsupported body trim")
            clip.end = end
            for entries in tracks:
                hand = Hand(catalog, entries)
                for *_, part in hand.parts:
                    if not part.keys.keys() <= clip.keys.keys() or any("Hand" not in k for k in part.keys):
                        raise ValueError("invalid hand mask")
                clip.hands.append(hand)
    return rigs, clips
