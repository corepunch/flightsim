import json
import plistlib
import struct
from pathlib import Path
import tempfile
import unittest

from stage_local_character_pack import digest, stage
import test_stage_local_character_pack as fixture
from verify_pack import (game_pin, game_pin_path, game_uses_checkout_library,
                         verify)


class PortablePackTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.pack = self.root / "example-v1"
        plan, _, _ = fixture.StageTests().make_inputs(self.root)
        self.m = stage(plan, self.pack)
        self.sha = digest((self.pack / "manifest.json").read_bytes())

    def test_self_contained_after_move(self):
        restored = self.root / "restored"
        self.pack.rename(restored)
        for source in self.root.glob("*.plist"):
            source.unlink()
        (self.root / "plan.json").unlink()
        self.assertEqual(verify(restored, self.sha),
                         {"manifestSHA256": self.sha, "profiles": 1, "rigs": 1,
                          "appearances": 1, "uniqueEmbeddedTextures": 0})

    def test_other_version_or_missing_packet_rejected(self):
        with self.assertRaisesRegex(ValueError, "checksum"):
            verify(self.pack, "0" * 64)
        (self.pack / self.m["rigs"]["one"]["file"]).unlink()
        with self.assertRaisesRegex(ValueError, "Missing"):
            verify(self.pack)

    def test_tampered_model_rejected(self):
        path = self.pack / self.m["profiles"]["one"]["file"]
        path.write_bytes(path.read_bytes() + b"bad")
        with self.assertRaisesRegex(ValueError, "checksum"):
            verify(self.pack)

    def test_external_link_and_unlisted_texture_rejected(self):
        path = self.pack / self.m["profiles"]["one"]["file"]
        backup = self.root / "outside.plist"
        path.rename(backup)
        path.symlink_to(backup)
        with self.assertRaisesRegex(ValueError, "redirected"):
            verify(self.pack)
        path.unlink()
        backup.rename(path)
        (self.pack / "stray.png").write_bytes(b"not in manifest")
        with self.assertRaisesRegex(ValueError, "Unmanifested"):
            verify(self.pack)

    def test_compact_schema3_and_pinned_provenance(self):
        descriptor = self.m["rigs"]["one"]
        path = self.pack / descriptor["file"]
        source_rig_hash = descriptor["sha256"]
        doc = plistlib.loads(path.read_bytes())
        # Synthetic CPK1: one joint, two frames, constant identity rotation
        # and a varying X translation. No owner source data in the test.
        packed = (b"CPK1" + struct.pack("<HHB", 1, 2, 6)
                  + struct.pack("<4f", 0, 0, 0, .3)
                  + struct.pack("<4f", 0, 0, 0, 1)
                  + struct.pack("<HH", 0, 65535))
        for semantic, source in list(doc["clips"].items()):
            clip = dict(source)
            frames = clip.pop("frames")
            clip["authoredWorldSHA256"] = digest(b"".join(frames))
            clip["compactPoseBytes"] = packed
            doc["clips"][semantic] = clip
        doc["animationCodec"] = "offset-cpk1"
        doc["sourceRigSHA256"] = source_rig_hash
        self.m["schema"] = 3
        self.m["animationCodec"] = "offset-cpk1"
        self.m["authoredSourceManifestSHA256"] = self.sha
        descriptor["sourceRigSHA256"] = source_rig_hash

        def write():
            raw = plistlib.dumps(doc, fmt=plistlib.FMT_BINARY)
            path.write_bytes(raw)
            descriptor["sha256"] = digest(raw)
            (self.pack / "manifest.json").write_text(json.dumps(self.m))

        write()
        self.assertEqual(verify(self.pack)["profiles"], 1)
        self.m["schema"] = 2
        write()
        with self.assertRaisesRegex(ValueError, "Malformed sampled source clip"):
            verify(self.pack)
        self.m["schema"] = 3
        doc["clips"]["idle"]["compactPoseBytes"] += b"bad"
        write()  # The packet is correctly pinned, but structurally malformed.
        with self.assertRaisesRegex(ValueError, "trailing compact"):
            verify(self.pack)
        doc["clips"]["idle"]["compactPoseBytes"] = packed
        descriptor["sourceRigSHA256"] = "0" * 64
        write()
        with self.assertRaisesRegex(ValueError, "source rig provenance"):
            verify(self.pack)

    def test_broken_appearance_rejected(self):
        self.m["appearances"]["player"]["family"] = "missing"
        (self.pack / "manifest.json").write_text(json.dumps(self.m))
        with self.assertRaisesRegex(ValueError, "Wrong rig family"):
            verify(self.pack)

    def test_game_pin_path_preserves_legacy_and_checkout_pins(self):
        harbor = game_pin_path("harbor-district")
        self.assertEqual(harbor, Path(__file__).resolve().parents[2] /
                         "games/harbor-district/data/characters/cast.json")
        self.assertTrue(game_uses_checkout_library("harbor-district"))
        self.assertEqual(game_pin("harbor-district")["directory"],
                         "harbor-district-compact-v1")
        self.assertEqual(game_pin("harbor-district")["manifestSHA256"],
                         "92f608290352cb4a59ea124704291196581ba8472f2489e796b85ad25684c0fd")
        self.assertEqual(game_pin("harbor-district")["authoredSourceManifestSHA256"],
                         "e497087975878766207027bf207752e5e3634701176634cb266a648f659af71b")

        driftline = game_pin_path("driftline")
        self.assertEqual(driftline, Path(__file__).resolve().parents[2] /
                         "games/driftline/art/characters/basemesh-pack.json")
        self.assertFalse(game_uses_checkout_library("driftline"))
        self.assertEqual(game_pin("driftline")["directory"],
                         "driftline-roster-v7-atlas256-512")


if __name__ == "__main__":
    unittest.main()
