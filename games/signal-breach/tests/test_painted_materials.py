"""Asset-only checks; never build a map, app or preview."""
import contextlib
import importlib.util
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from PIL import Image

GAME = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("depot_materials", GAME / "art/generate_textures.py")
materials = importlib.util.module_from_spec(spec)
spec.loader.exec_module(materials)


class PaintedMaterials(unittest.TestCase):
    def test_repeat_and_source(self):
        for name in materials.PAINTED:
            with self.subTest(name=name), Image.open(materials.ART / name) as image:
                self.assertEqual((image.format, image.mode, image.size), ("PNG", "RGB", (256, 256)))
                self.assertEqual(image.crop((0, 0, 1, 256)).tobytes(),
                                 image.crop((255, 0, 256, 256)).tobytes())
                self.assertEqual(image.crop((0, 0, 256, 1)).tobytes(),
                                 image.crop((0, 255, 256, 256)).tobytes())

    def test_service_atlas_has_four_distinct_opaque_cells(self):
        with Image.open(materials.ART / materials.SERVICE_ATLAS) as image:
            self.assertEqual((image.format, image.mode, image.size), ("PNG", "RGB", (512, 512)))
            cells = [image.crop((x, y, x + 256, y + 256)).tobytes()
                     for y in (0, 256) for x in (0, 256)]
            self.assertEqual(len(set(cells)), 4)

    def test_cached_master_is_replaced_when_paint_changes(self):
        # Exercise the actual --if-needed publish path; only schedule the painted
        # set so the fixture never generates the rest of the texture library.
        with tempfile.TemporaryDirectory() as temp, contextlib.ExitStack() as stack:
            root = Path(temp)
            art, output = root / "art", root / "cache"
            groups = {"industrial": ("deck", "foundry", "oxide", "service-panels"), "masonry": ("canal",)}
            shutil.copytree(materials.ART, art)
            for k, v in (("ART", art), ("SETS", groups), ("PROCEDURAL", ())):
                stack.enter_context(patch.object(materials, k, v))
            for fn in ("edge_wear", "rail_wear", "emissive_fixtures", "bulkhead_strips"):
                stack.enter_context(patch.object(materials, fn))
            stack.enter_context(patch.object(sys, "argv", ["test", "--out", str(output), "--if-needed"]))
            materials.main()
            marker = output / ".generator-sha256"
            before = marker.read_text()
            t = marker.stat().st_mtime_ns
            materials.main()
            self.assertEqual(t, marker.stat().st_mtime_ns)
            for file in (materials.PAINTED[0], materials.SERVICE_ATLAS):
                with Image.open(art / file) as image:
                    image.putpixel((8, 8), (179, 72, 196))
                    image.save(art / file)
                materials.main()
                self.assertNotEqual(before, marker.read_text())
                before = marker.read_text()
            for name in (*materials.PAINTED, materials.SERVICE_ATLAS):
                self.assertEqual((art / name).read_bytes(), (output / name).read_bytes())
                self.assertFalse((output / name).with_suffix(".jpg").exists())


if __name__ == "__main__":
    unittest.main()
