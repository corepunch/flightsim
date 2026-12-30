import math
import os
from pathlib import Path
import struct
from types import SimpleNamespace
import unittest

from pose import Hand, IDENTITY, Rig, blend, load, rotate
from preview import REVIEW, binding, facing, stream
from source import banks
from stream import Record, Schema, marker_tracks, records
from test_stream import record
from validate import _read_markers, _yaw


class PoseTests(unittest.TestCase):
    def test_typed_default_entries_and_bounds(self):
        schemas = {7: Schema("RigAsset", 32, {"DefaultVector3Values": (0x8a00, 0),
                                             "DefaultVector4Values": (0x8a00, 16)})}
        for width, kind in ((3, 12), (4, 13)):
            schemas[kind] = Schema(f"DefaultDofVector{width}", 32,
                                   {"DofName": (0x8200, 0), "Value": (kind << 8, 16)})
        data = record()
        for i, (name, value) in enumerate([(b"rig.root.t\0", (1, 2, 3, 0)), (b"rig.root.q\0", IDENTITY)]):
            struct.pack_into(">IIQ", data, 80 + i*16, 1, 1, 112 + i*32)
            pos = 176 + i*16
            data[pos:pos+len(name)] = name
            struct.pack_into(">IIQ4f", data, 112 + i*32, len(name), len(name), pos, *value)
        obj = Record(data, schemas)
        self.assertEqual(dict(obj.rig_defaults()), {"rig.root.t": (1, 2, 3), "rig.root.q": IDENTITY})
        struct.pack_into(">Q", data, 120, len(data)-1)
        with self.assertRaises(ValueError):
            list(obj.rig_defaults())

    def test_hierarchy_rotates_offsets_without_changing_limb_lengths(self):
        defaults = {}
        for name, pos in (("root", (1, 2, 3)), ("child", (0, 0, 2)), ("tip", (0, 0, 1))):
            defaults.update({f"rig.{name}.t": pos, f"rig.{name}.q": IDENTITY, f"rig.{name}.s": (1, 1, 1)})
        rig = Rig(SimpleNamespace(rig_defaults=defaults.items),
                  SimpleNamespace(joints=lambda: [("root", -1), ("child", 0), ("tip", 1)]))
        chain = rig.chain(["tip"])
        self.assertEqual(rig.evaluate(chain, {})["tip"][0], (1, 2, 6))
        half = math.sqrt(.5)
        q = (0., half, 0., half)
        pose = rig.evaluate(chain, {"root.q": q})
        self.assertAlmostEqual(math.dist(pose["tip"][0], (4, 2, 3)), 0)
        self.assertAlmostEqual(math.dist(rotate(facing(q), (0, 0, -1)), (0, 0, 1)), 0)
        with self.assertRaises(ValueError):
            rig.chain(["missing"])

    def test_hands_share_only_glove_channels_and_use_shortest_arc(self):
        self.assertEqual(binding(False)["LeftHandIndex1"], binding(False)["LeftHandRing1"])
        self.assertNotEqual(binding(True)["LeftHandIndex1"], binding(True)["LeftHandRing1"])
        a, b = {"q": IDENTITY}, {"q": (0., 0., 0., -1.)}
        self.assertEqual(blend(a, b, .5), a)
        hand = Hand(None, [])
        hand.parts = [(0, 10, 0, 1., SimpleNamespace(end=10, sample=lambda t: a)),
                      (6, 12, 4, .5, SimpleNamespace(end=4, sample=lambda t: {"q": (1., 0., 0., 0.)}))]
        self.assertEqual(hand.sample(6), a)
        self.assertAlmostEqual(hand.sample(8)["q"][0], math.sqrt(.5))
        self.assertEqual(hand.sample(15)["q"][0], 1.)
        with self.assertRaises(ValueError):
            blend(a, {"x": IDENTITY}, .3)

    def test_stream_requires_bounded_selection(self):
        for selection in ([], REVIEW + REVIEW):
            with self.assertRaises(ValueError):
                next(stream(None, selection))

    @unittest.skipUnless(os.environ.get("FNC_BLUS30608"), "optional local Fight Night image")
    def test_authored_hand_overlaps_and_body_markers(self):
        path = Path(os.environ["FNC_BLUS30608"])
        rigs, clips = load(path, [name for name, _ in REVIEW])
        self.assertEqual(sum(clips[n].end * cycles for n, cycles in REVIEW), 938)
        rig = rigs["rig_boxer"]
        checked = 0
        for bank, data in banks(path):
            if bank != "package_main.cba":
                continue
            objects = {o.guid: o for o in records(data)}
            for actor in objects.values():
                if actor.kind != "ActorControllerAsset" or actor.scalar("NumTracks") != 3:
                    continue
                track = next(actor.children("Tracks", "SequenceAnimTrack"))
                body = next(track.children("Anims", "SequenceAnimation"))
                controller = objects.get(body.scalar("Asset"))
                if not controller or controller.name not in clips:
                    continue
                clip = clips[controller.name]
                self.assertEqual(len(clip.hands), 2)
                tag = next(_read_markers(actor, objects))
                markers = list(marker_tracks(tag))
                chain = rig.chain(name for _, name, *_ in markers)
                trajectory = actor.child("TrajectoryState", "SequenceTrajectoryState")
                xyz = [trajectory.values("Traj" + axis, 8) for axis in "XYZ"]
                angle = _yaw(clip.sample(0)["AITrajectory.q"])
                for j, t in enumerate(markers[0][2]):
                    raw = clip.sample(t)
                    half = (_yaw(raw["AITrajectory.q"]) - angle) / 2
                    raw["AITrajectory.q"] = (0, math.sin(half), 0, math.cos(half))
                    i, u = int(t), t - int(t)
                    raw["AITrajectory.t"] = tuple((1-u)*a[i] + u*a[min(i+1, len(a)-1)] for a in xyz)
                    pose = rig.evaluate(chain, raw)
                    for _, joint, times, points, rotations in markers:
                        self.assertEqual(times[j], t)
                        p, q = pose[joint]
                        dot = abs(sum(x*y for x, y in zip(q, rotations[j]))) / math.hypot(*rotations[j])
                        self.assertLess(math.dist(p, points[j][:3]), .015, joint)
                        self.assertGreater(dot, math.cos(math.radians(1.)/2), joint)
                        checked += 1
        self.assertEqual(checked, 104)
