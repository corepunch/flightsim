"""Focused SKL1 cooker and independent verifier checks."""
from pathlib import Path
import struct
import tempfile
import unittest

import cook_stock_tracks as cooker

ROOT = Path(__file__).resolve().parents[2]
PEOPLE = ROOT / "games/signal-breach/data/people"
STATIC = ROOT / "games/signal-breach/art/marines/Mantis.usdz"
RUN = PEOPLE / "tactics-soldier-move.usdz"


class StockTrackTests(unittest.TestCase):
    def test_strict_topology_scales_and_animation_subset(self):
        sparse = cooker.encode(
            RUN, ["world", "world/rig/arm"],
            [cooker.ROOT_PARENT, cooker.ROOT_PARENT], 30,
            [[(0, 0, 0), (0, 0, 0)]] * 2,
            [[(0, 0, 0, 1), (0, 0, 0, 1)]] * 2)
        with self.assertRaisesRegex(ValueError, "parent path is missing"):
            cooker.decode(sparse)
        with self.assertRaisesRegex(ValueError, "default animated scale"):
            cooker.validate_scales([(1, 1, 1), (1, 2, 1)], 2, "default animated")

        class Attr:
            def __init__(self, value=None, times=()):
                self.value = value
                self.times = times

            def Get(self):
                return self.value

            def GetTimeSamples(self):
                return self.times

        class Animation:
            def GetBlendShapesAttr(self):
                return Attr(["smile"])

            def GetBlendShapeWeightsAttr(self):
                return Attr()

        with self.assertRaisesRegex(ValueError, "blend shape"):
            cooker.validate_animation_channels(Animation())

    def test_round_trip_and_source_bit_equality(self):
        source = RUN
        with tempfile.TemporaryDirectory() as work:
            output = Path(work) / "run.skl"
            result = cooker.cook(source, output)
            decoded = cooker.decode(output.read_bytes())
            archive, joints, parents, fps, ts, qs = cooker.source_tracks(source)
            self.assertEqual((result["joints"], result["frames"], result["fps"]), (65, 23, 30))
            self.assertEqual(decoded["joints"], joints)
            self.assertEqual(decoded["parents"], parents)
            self.assertEqual(decoded["fps"], fps)
            for expected, actual in ((ts, decoded["translations"]), (qs, decoded["rotations"])):
                for ef, af in zip(expected, actual):
                    self.assertEqual([struct.pack("<" + str(len(v)) + "f", *v) for v in ef],
                                     [struct.pack("<" + str(len(v)) + "f", *v) for v in af])
            self.assertEqual(decoded["source_sha256"], result["source_sha256"])

    def test_rejects_corrupt_payload_and_non_usd_input(self):
        source = RUN
        _, joints, parents, fps, ts, qs = cooker.source_tracks(source)
        blob = bytearray(cooker.encode(source, joints, parents, fps, ts, qs))
        blob[4] ^= 0x80
        with self.assertRaisesRegex(ValueError, "header"):
            cooker.decode(bytes(blob))
        with tempfile.TemporaryDirectory() as work:
            invalid = Path(work) / "clip.bin"
            invalid.write_bytes(b"not USD")
            with self.assertRaisesRegex(ValueError, "self-contained USDZ"):
                cooker.source_tracks(invalid)

    def test_existing_output_survives_invalid_or_nonmotion_source(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            output = root / "clip.skl"
            output.write_bytes(b"previous result")
            invalid = root / "invalid.usdz"
            invalid.write_bytes(b"not USDZ")
            with self.assertRaises(ValueError):
                cooker.cook(invalid, output)
            self.assertEqual(output.read_bytes(), b"previous result")
            with self.assertRaises(cooker.NonMotionModel):
                cooker.cook(STATIC, output)
            self.assertEqual(output.read_bytes(), b"previous result")

    def test_rejects_external_usd_composition_references(self):
        class Layer:
            identifier = "/tmp/source.usdz"

            def GetExternalReferences(self):
                return ("outside.usda",)

        with self.assertRaisesRegex(ValueError, "external composition references"):
            cooker.validate_usdz_layers([Layer()], Path("/tmp/source.usdz"))

        class ContributingLayer:
            identifier = "/tmp/outside.usda"

            def GetExternalReferences(self):
                return ()

        with self.assertRaisesRegex(ValueError, "outside its package"):
            cooker.validate_usdz_layers([ContributingLayer()], Path("/tmp/source.usdz"))


if __name__ == "__main__":
    unittest.main()
