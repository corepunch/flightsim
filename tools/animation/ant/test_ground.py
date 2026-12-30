"""X-mirror of an encoded ground clip, and the interactive clip order."""
import math
import os
from pathlib import Path
import struct
import unittest

from preview import NBA_PLAY, label, mirror_packet, nba_stream

ROOT = Path(__file__).resolve().parents[3]
PLAYER = ROOT / "games/harbor-district/tests/LocomotionClips.m"


def packet(name, joints, roots, quats, markers=None):
    data = bytearray(label(name))
    ticks = len(roots) - 1
    data.extend(struct.pack("<HBBB", ticks, 1, len(joints), len(joints)))
    for index, joint in enumerate(joints):
        data.extend(label(joint))
        data.append(index)
    if markers is not None:
        data.extend(struct.pack("<3f", 0.4, 0.2, 3.0))
    frame = struct.Struct("<5f" + "4h" * len(joints))
    for index, root in enumerate(roots):
        flat = [component for quat in quats[index] for component in quat]
        data.extend(frame.pack(*root, *flat))
        if markers is not None:
            data.extend(struct.pack("<8h", *markers[index]))
    return bytes(data)


def frames_of(blob):
    pos = 1 + blob[0]
    ticks, _, joints, channels = struct.unpack_from("<HBBB", blob, pos)
    pos += 5
    for _ in range(joints):
        pos += 1 + blob[pos] + 1
    stride = 20 + 8 * channels
    rest = len(blob) - pos
    if rest == (ticks + 1) * stride + 12 + (ticks + 1) * 16:
        pos += 12
        stride += 16
    return ticks, channels, stride, blob[pos:]


def direction(blob):
    ticks, _, stride, frames = frames_of(blob)
    x, z = struct.unpack_from("<2f", frames, ticks * stride)
    return math.degrees(math.atan2(x, z))


class MirrorTests(unittest.TestCase):
    def setUp(self):
        self.joints = ("Hips", "LeftFoot", "RightFoot")
        self.roots = ((1.0, 2.0, 3.0, 4.0, 5.0), (1.5, 2.5, 3.5, 4.5, 5.5))
        self.quats = (
            ((1000, 2000, 3000, 30000), (4000, 5000, 6000, 28000), (-7000, 8000, -9000, 27000)),
            ((1100, 2100, 3100, 29000), (4100, 5100, 6100, 26000), (-7100, 8100, -9100, 25000)),
        )
        self.markers = ((1, 2, 3, 4, 5, 6, 7, 8), (9, 10, 11, 12, 13, 14, 15, 16))

    def test_reflects_travel_limbs_and_markers(self):
        original = packet("ClipName", self.joints, self.roots, self.quats, self.markers)
        mirrored = mirror_packet(original, "FlipName")
        self.assertEqual(mirrored[1:1 + mirrored[0]], b"FlipName")
        _, channels, stride, frames = frames_of(mirrored)
        self.assertEqual(channels, 3)
        root = struct.unpack_from("<5f", frames)
        self.assertEqual(root, (-1.0, 2.0, -3.0, 4.0, 5.0))
        left = struct.unpack_from("<4h", frames, 20 + 8)
        right = struct.unpack_from("<4h", frames, 20 + 16)
        # Left receives the reflected right foot, and the sides trade places.
        self.assertEqual(left, (7000, 8000, -9000, -27000))
        self.assertEqual(right, (-4000, 5000, 6000, -28000))
        self.assertEqual(struct.unpack_from("<8h", frames, stride - 16), (5, 6, 7, 8, 1, 2, 3, 4))
        restored = mirror_packet(mirrored, "ClipName")
        self.assertEqual(restored, original)

    def test_plain_packet_and_rejected_sizes(self):
        original = packet("ClipName", self.joints, self.roots, self.quats)
        self.assertEqual(mirror_packet(mirror_packet(original, "FlipName"), "ClipName"), original)
        with self.assertRaises(ValueError):
            mirror_packet(original[:-1], "FlipName")
        unpaired = packet("ClipName", ("Hips", "RightFoot"), self.roots, tuple(q[:2] for q in self.quats))
        with self.assertRaises(ValueError):
            mirror_packet(unpaired, "FlipName")

    def test_play_order_matches_the_player(self):
        names = [item[4] if len(item) > 4 else item[0] for item in NBA_PLAY]
        text = PLAYER.read_text()
        declared = text.split("static const char *GroundNames[GroundCount] = {", 1)[1]
        declared = declared.split("};", 1)[0]
        player = [chunk for chunk in declared.replace('"', "\n").split("\n") if chunk.startswith("mg_")]
        self.assertEqual(player, names)
        self.assertEqual(len(names), 13)


@unittest.skipUnless(os.environ.get("NBALIVE08"), "optional local NBA Live 08 image")
class SourceMirrorTests(unittest.TestCase):
    def test_negative_walk_directions(self):
        selection = (
            ("mg_defupright315walkfast", 1, 0, None, "mg_defuprightm45walkfast"),
            ("mg_defupright270walkfast", 1, 0, None, "mg_defuprightm90walkfast"),
            ("mg_defupright225walkfast", 1, 0, None, "mg_defuprightm135walkfast"),
        )
        packets = list(nba_stream(os.environ["NBALIVE08"], selection, foot_ik=False))
        self.assertAlmostEqual(direction(packets[1]), -45, delta=1)
        self.assertAlmostEqual(direction(packets[2]), -90, delta=1)
        self.assertAlmostEqual(direction(packets[3]), -135, delta=1)


if __name__ == "__main__":
    unittest.main()
