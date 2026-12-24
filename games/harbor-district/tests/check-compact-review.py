#!/usr/bin/env python3
"""Portable packer contract tests; fixture pixels are not native evidence."""
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from PIL import Image

TOOL = Path(__file__).resolve().parents[1] / "tools/compact-review.py"
spec = importlib.util.spec_from_file_location("compact_review", TOOL)
packer = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = packer
spec.loader.exec_module(packer)


class CompactReviewTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.before = self.root / "before"
        self.after = self.root / "after"
        self.before.mkdir()
        self.after.mkdir()
        self.output = self.root / "evidence"
        self.output.mkdir()
        self.size = (48, 32)
        self.limit = 1024 * 1024

    def png(self, folder, name, size=None, contrast=100):
        size = size or self.size
        im = Image.new("RGB", size)
        # Uniform channels +/- contrast produce an exactly controlled
        # standard deviation on the even half-image sample.
        im.paste((128-contrast, 64, 128), (0, 0, size[0]//2, size[1]))
        im.paste((128+contrast, 64, 128), (size[0]//2, 0, *size))
        p = folder / (name + ".png")
        im.save(p)
        return p

    def pack(self, *groups, size=None, limit=None):
        return packer.compact(
            self.output, size or self.size, self.limit if limit is None else limit,
            [packer.Group.parse(group) for group in groups],
        )

    def assert_empty(self):
        self.assertEqual(list(self.output.iterdir()), [])
        self.assertFalse(list(self.root.glob(".compact-review-*")))

    def test_matched_suffixes_and_jpeg_bytes_preserved(self):
        a = self.png(self.before, "ridge")
        b = self.png(self.after, "ridge")
        original = a.read_bytes(), b.read_bytes()
        count, total = self.pack((str(self.before), "1", "yard-before"),
                                 (str(self.after), "ridge", "yard-after"))
        self.assertEqual(count, 2)
        names = {p.name for p in self.output.iterdir()}
        self.assertEqual(names, {"ridge-yard-before.jpg", "ridge-yard-after.jpg"})
        legacy = self.root / "legacy.jpg"
        with Image.open(a) as source:
            source.convert("RGB").save(legacy, quality=83, optimize=True)
        for p in self.output.iterdir():
            with Image.open(p) as result:
                self.assertEqual(result.format, "JPEG")
                self.assertEqual(result.mode, "RGB")
                self.assertEqual(result.size, self.size)
            self.assertEqual(p.read_bytes(), legacy.read_bytes())
        self.assertEqual(total, sum(p.stat().st_size for p in self.output.iterdir()))
        self.assertEqual(original, (a.read_bytes(), b.read_bytes()))

    def test_count_rejects_missing_and_extra(self):
        self.png(self.before, "first")
        for count in ("2",):
            with self.assertRaisesRegex(ValueError, "expected 2 PNGs, found 1"):
                self.pack((str(self.before), count))
            self.assert_empty()
        self.png(self.before, "second")
        with self.assertRaisesRegex(ValueError, "expected 1 PNGs, found 2"):
            self.pack((str(self.before), "1"))
        self.assert_empty()

    def test_exact_labels_reject_wrong_camera_even_when_count_matches(self):
        self.png(self.before, "north")
        self.png(self.before, "wrong")
        with self.assertRaisesRegex(ValueError, "expected labels"):
            self.pack((str(self.before), "north,south"))
        self.assert_empty()

    def test_dimensions_fail_without_partial_jpeg(self):
        self.png(self.before, "first")
        self.png(self.before, "wrong", size=(32, 48))
        with self.assertRaisesRegex(ValueError, "expected dimensions"):
            self.pack((str(self.before), "2"))
        self.assert_empty()

    def test_flat_and_threshold_strictly_greater_than_ten(self):
        for contrast in (0, 10):
            self.png(self.before, "flat", contrast=contrast)
            with self.assertRaisesRegex(ValueError, "insufficient image variation"):
                self.pack((str(self.before), "1"))
            self.assert_empty()
        self.png(self.before, "flat", contrast=11)
        self.assertEqual(self.pack((str(self.before), "1"))[0], 1)

    def test_total_budget_strictly_less_than_limit(self):
        self.png(self.before, "first")
        self.png(self.after, "second")
        groups=((str(self.before), "1"), (str(self.after), "1"))
        count, size = self.pack(*groups)
        self.assertEqual(count, 2)
        for p in self.output.iterdir():
            p.unlink()
        for limit in (size-1, size):
            with self.assertRaisesRegex(ValueError, "JPEG budget exceeded"):
                self.pack(*groups, limit=limit)
            self.assert_empty()
        self.assertEqual(self.pack(*groups, limit=size+1), (2, size))

    def test_duplicate_and_stale_labels_rejected(self):
        self.png(self.before, "same")
        self.png(self.after, "same")
        with self.assertRaisesRegex(ValueError, "duplicate output label"):
            self.pack((str(self.before), "1"), (str(self.after), "1"))
        self.assert_empty()
        stale=self.output/"stale.jpg"
        stale.write_bytes(b"old")
        with self.assertRaisesRegex(ValueError, "not an empty directory"):
            self.pack((str(self.before), "1"))
        self.assertEqual(list(self.output.iterdir()), [stale])
        self.assertEqual(stale.read_bytes(), b"old")

    def test_mislabeled_png_rejected(self):
        png=self.png(self.before, "wrong")
        with Image.open(png) as im:
            im.convert("RGB").save(self.root / "false.jpg")
        png.write_bytes((self.root / "false.jpg").read_bytes())
        with self.assertRaisesRegex(ValueError, "expected a PNG capture"):
            self.pack((str(self.before), "1"))
        self.assert_empty()

    def test_cli_matches_workflow_group_syntax(self):
        self.png(self.before, "north-headland")
        self.png(self.before, "south-headland")
        cmd=[sys.executable, "-B", str(TOOL), "--output", str(self.output),
             "--size", "48", "32", "--max-mib", "1.5",
             "--group", str(self.before), "north-headland,south-headland"]
        result=subprocess.run(cmd,capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertIn("Verified 2 native review images",result.stdout)
        self.assertEqual({p.name for p in self.output.iterdir()},
                         {"north-headland.jpg","south-headland.jpg"})


if __name__ == "__main__":
    unittest.main(verbosity=2)
