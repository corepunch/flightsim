import json
from pathlib import Path
import tempfile
import unittest

from stage_local_character_pack import digest, stage
import test_stage_local_character_pack as fixture
from verify_pack import verify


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

    def test_broken_appearance_rejected(self):
        self.m["appearances"]["player"]["family"] = "missing"
        (self.pack / "manifest.json").write_text(json.dumps(self.m))
        with self.assertRaisesRegex(ValueError, "Wrong rig family"):
            verify(self.pack)


if __name__ == "__main__":
    unittest.main()
