"""Optional full block and marker checks. Keep decoded poses out of the game."""
from collections import Counter, defaultdict
import math
from statistics import median

import dct
from stream import records, marker_tracks
from tracks import vbr
from vbr import Decoder


def _read_markers(actor, objects):
    collection = objects.get(actor.base().scalar("TagCollectionSet"))
    if not collection:
        return
    for group_id in collection.refs("TagCollectionKeys"):
        group = objects.get(group_id)
        if not group or group.kind != "DefaultTagCollectionAsset":
            continue
        for key in group.refs("TagKeys"):
            tag = objects.get(key)
            if tag and tag.kind == "BoneSeqMarkersTag":
                yield tag


def _samples(actor, tag, animation):
    trajectory = actor.child("TrajectoryState", "SequenceTrajectoryState")
    positions = [trajectory.values("Traj" + axis, 8) for axis in "XYZ"] if trajectory else []
    if any(len(values) != trajectory.scalar("TrajCount") or not values for values in positions):
        raise ValueError("invalid actor trajectory")
    start = animation.scalar("StartTime")
    first = animation.scalar("StartInTime")
    last = animation.scalar("EndInTime")
    scale = animation.scalar("Scale")
    if first > last or not (math.isfinite(scale) and scale > 0):
        raise ValueError("invalid sequence timing")
    for _, joint, times, points, rotations in marker_tracks(tag):
        if joint != "Hips":
            continue
        for t, point, q in zip(times, points, rotations):
            local = min(last, max(first, t + tag.scalar("Time") - start)) * scale
            observed = list(point[:3])
            # Compare before root translation. The marker is in sequence space.
            for axis, values in enumerate(positions):
                a = min(int(t), len(values)-1)
                b = min(a+1, len(values)-1)
                observed[axis] -= values[a] + (values[b]-values[a]) * (t-a)
            yield local, observed, q
        return


def _yaw(q):
    return 2 * math.atan2(q[1], q[3])


def _relative_hip(hip, point, angle):
    x, y, z, w = hip
    s, c = math.sin(angle/2), math.cos(angle/2)
    q = c*x+s*z, c*y+s*w, c*z-s*x, c*w-s*y
    x, y, z = point
    s, c = math.sin(angle), math.cos(angle)
    return q, (c*x+s*z, y, c*z-s*x)


class Validation:
    """The first pass gathers small cross-bank references, the second checks blocks."""

    def __init__(self):
        self.layouts, self.slots, self.maps = {}, {}, {}
        self.samples = defaultdict(list)
        self.counts = Counter()
        self.angle_errors, self.position_errors = [], []
        self.norms = {}

    def index(self, objects, *, markers=True):
        for r in objects.values():
            if r.kind == "LayoutHierarchyAsset":
                self.layouts[r.guid] = r.refs("LayoutAssets")
            elif r.kind == "LayoutAsset":
                self.slots[r.guid] = tuple(r.slots())
            elif r.kind == "DeltaTrajLayoutAsset":
                # Six reserved indices in PS3 layouts, before the trajectory.
                self.slots[r.guid] = ((None, 0, 0),) * 6
            elif r.kind == "CameraDofMappingFeatureAsset":
                native = defaultdict(list)
                for key, slot in r.camera_slots():
                    native[key].append(slot)
                for key, slots in native.items():
                    self.slots.setdefault(key, tuple(slots))
            elif r.kind == "ChannelToDofAsset":
                if r.scalar("StorageType") != 1:
                    raise ValueError("unsupported channel map width")
                self.maps[r.guid] = bytes(r.array("IndexData", 3))
            elif markers and r.kind == "ActorControllerAsset":
                for tag in _read_markers(r, objects):
                    # The body track precedes separately layered hands.
                    track = next(r.children("Tracks", "SequenceAnimTrack"), None)
                    items = list(track.children("Anims", "SequenceAnimation")) if track else []
                    if len(items) != 1:
                        raise ValueError("unsupported body track")
                    entry = items[0]
                    self.samples[entry.scalar("Asset")].extend(_samples(r, tag, entry))

    def bind(self, clip, base, shape):
        layers = self.layouts.get(clip.scalar("Target"))
        mapping = self.maps.get(base.scalar("ChannelToDofAsset"))
        if layers is None or mapping is None or any(key not in self.slots for key in layers):
            self.counts["unbound layouts"] += 1
            return {}
        slots = [slot for key in layers for slot in self.slots[key]]
        if len(mapping) != sum(shape):
            raise ValueError("channel count mismatch")
        result = {}
        for pos, index in enumerate(mapping):
            kind = 0 if pos < shape[0] else 1 if pos < shape[0] + shape[1] else 2
            if index >= len(slots) or slots[index][1] != (13, 12, 8)[kind]:
                raise ValueError("channel type mismatch")
            result[slots[index][0]] = (kind, pos - sum(shape[:kind]))
        self.counts["mapped clips"] += 1
        return result

    def _compare(self, clip, base, decoder, names):
        if clip.guid not in self.samples or not names:
            return
        keys = [names.get(name) for name in ("Hips.q", "Hips.t", "AITrajectory.q")]
        if None in keys:
            raise ValueError("missing hip or trajectory channel")
        reference = _yaw(next(decoder.sample(0, [keys[2]])))
        for local, target, rotation in self.samples.pop(clip.guid):
            tick = local + base.scalar("TrimOffset")
            hip, point, root = decoder.sample(tick, keys)
            q, p = _relative_hip(hip, point, _yaw(root) - reference)
            dot = abs(sum(x*y for x, y in zip(q, rotation))) / math.hypot(*rotation)
            self.angle_errors.append(math.degrees(2 * math.acos(min(1, dot))))
            self.position_errors.append(math.dist(p, target))

    def _rotation(self, codec, value):
        norm = math.hypot(*value)
        if not .95 <= norm <= 1.05:
            raise ValueError(f"{codec} non-unit rotation before normalization")
        bounds = self.norms.setdefault(codec, [norm, norm])
        bounds[0] = min(bounds[0], norm)
        bounds[1] = max(bounds[1], norm)
        self.counts[codec + " decoded rotations"] += 1

    def decode(self, bank):
        objects = {r.guid: r for r in records(bank)}
        for clip in objects.values():
            if clip.kind != "ClipControllerAsset":
                continue
            record = objects[clip.scalar("Anim")]
            base = record.base()
            if record.kind.startswith("Vbr"):
                layout = vbr(record)
                decoder = Decoder(record, layout)
                names = self.bind(clip, base, decoder.totals)
                self._compare(clip, base, decoder, names)
                for index in range(len(layout.blocks)):
                    for (kind, _), columns in decoder.block(index).items():
                        if kind == 0:
                            for q in zip(*columns):
                                self._rotation("VBR", q)
                        elif not all(math.isfinite(x) for col in columns for x in col):
                            raise ValueError("invalid VBR value")
                    self.counts["decoded VBR blocks"] += 1
            elif record.kind == "DctAnimationAsset":
                decoder = dct.Decoder(record)
                shape = tuple(record.scalar(field) for field in ("NumQuats", "NumVec3", "NumFloat"))
                self.bind(clip, base, shape)
                for index in range(decoder.blocks):
                    for channel, values in enumerate(decoder.block(index)):
                        if channel < decoder.rotations:
                            for q in values:
                                self._rotation("DCT", q)
                        elif not all(math.isfinite(x) for vec in values for x in vec):
                            raise ValueError("invalid DCT value")
                    self.counts["decoded DCT blocks"] += 1
            else:
                shape = tuple(record.scalar(field) for field in ("QuatCount", "Vec3Count", "FloatCount"))
                self.bind(clip, base, shape)

    def report(self):
        self.counts["hip marker comparisons"] = len(self.angle_errors)
        self.counts["unresolved hip markers"] = sum(len(v) for v in self.samples.values())
        for codec, (low, high) in sorted(self.norms.items()):
            print(f"{codec} quaternion length before normalization  {low:.6f}–{high:.6f}")
        for label, series in (("angle (degrees)", self.angle_errors), ("position (source units)", self.position_errors)):
            if series:
                series.sort()
                print(f"Hip {label}  median {median(series):.6f}  "
                      f"p95 {series[math.ceil(.95 * len(series))-1]:.6f}  max {series[-1]:.6f}")
        return self.counts
