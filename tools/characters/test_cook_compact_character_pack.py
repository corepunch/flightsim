import json
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest

from cook_compact_character_pack import cook, RECEIPT
from stage_local_character_pack import stage
import test_stage_local_character_pack as fixture
from verify_pack import verify


@unittest.skipUnless(sys.platform == "darwin", "Native rigid sampler requires macOS")
class CompactCookTests(unittest.TestCase):
    def test_native_qualified_cook_preserves_source_and_roster(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            plan, _, _ = fixture.StageTests().make_inputs(root)
            source, out = root / "authored", root / "compact"
            source_manifest = stage(plan, source)
            exact = verify(source)
            with self.assertRaisesRegex(ValueError, "checksum"):
                cook(source, root / "wrong-source", "0" * 64)
            self.assertFalse((root / "wrong-source").exists())
            with self.assertRaisesRegex(ValueError, "separate"):
                cook(source, source / "cooked")
            checkout = root / "checkout"
            checkout.mkdir()
            (checkout / ".git").mkdir()
            with self.assertRaisesRegex(ValueError, "outside every Git checkout"):
                cook(source, checkout / "private-pack")
            self.assertFalse((checkout / "private-pack").exists())
            result = cook(source, out, exact["manifestSHA256"])
            self.assertEqual(verify(out), result)
            self.assertEqual(verify(source), exact)
            manifest = json.loads((out / "manifest.json").read_bytes())
            self.assertEqual(manifest["schema"], 3)
            self.assertEqual(manifest["authoredSourceManifestSHA256"], exact["manifestSHA256"])
            self.assertEqual(manifest["profiles"], source_manifest["profiles"])
            self.assertEqual(manifest["appearances"], source_manifest["appearances"])
            profile = manifest["profiles"]["one"]["file"]
            self.assertEqual((source / profile).read_bytes(), (out / profile).read_bytes())
            self.assertEqual((source / "source-receipt.json").read_bytes(),
                             (out / "source-receipt.json").read_bytes())
            pin = manifest["rigs"]["one"]
            self.assertEqual(pin["sourceRigSHA256"], source_manifest["rigs"]["one"]["sha256"])
            rig = plistlib.loads((out / pin["file"]).read_bytes())
            for clip in rig["clips"].values():
                self.assertNotIn("frames", clip)
                self.assertTrue(clip["compactPoseBytes"].startswith(b"CPK1"))
            receipt = json.loads((out / RECEIPT).read_bytes())
            self.assertEqual(receipt["allProfileBoundBudgetMm"], .5)
            self.assertTrue(receipt["allSkinProfiles"])
            self.assertEqual(sum(r["exactRuntimeSamples"] for r in receipt["rigs"][0]["clips"]), 51)
            with self.assertRaisesRegex(ValueError, "new directory"):
                cook(source, out)
            with self.assertRaisesRegex(ValueError, "authored schema-2"):
                cook(out, root / "recooked")
            self.assertFalse((root / "recooked").exists())
            self.assertEqual(verify(out), result)


if __name__ == "__main__":
    unittest.main()
