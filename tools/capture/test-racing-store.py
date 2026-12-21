"""Check TV screenshot selection and failure handling without a running simulator."""

import contextlib
import importlib.util
import io
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("store", Path(__file__).with_name("render-racing-store.py"))
store = importlib.util.module_from_spec(spec)
spec.loader.exec_module(store)


class TVGallery(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.target = self.root / "en-US/Screenshots/AppleTV"
        self.ready = self.root / "Library/Caches/arcline-still-ready"
        self.ready.parent.mkdir(parents=True)
        self.ready.touch()  # A previous launch must not satisfy this run.
        self.launches = []

    def simctl(self, cmd, *, check):
        if cmd[2] == "launch":
            self.assertFalse(self.ready.exists())
            self.launches.append(cmd)
            self.ready.touch()
        elif cmd[2] == "io":
            self.assertTrue(self.ready.exists())
            self.assertEqual(cmd[4:6], ["screenshot", "--type=jpeg"])
            cmd[-1].write_bytes(b"simulator output")

    def export(self, *args):
        with patch.object(sys, "argv", ["store", "--device", "AppleTV", "--output", str(self.root), *args]), \
             patch.object(store.subprocess, "check_output", return_value=str(self.root)), \
             patch.object(store.subprocess, "run", side_effect=self.simctl), \
             patch.object(store, "portrait_caption", side_effect=AssertionError("TV used promo art")):
            store.main()

    def test_native_races_keep_the_ui_and_default_camera(self):
        with patch.object(store.Image, "open") as opened:
            image = opened.return_value.__enter__.return_value
            image.format, image.size = "JPEG", (1920, 1080)
            self.export("--apple-tv-simulator", "TV")
        shots = sorted(self.target.glob("*.jpg"))
        self.assertEqual(len(shots), 4)
        self.assertTrue(all(path.read_bytes() == b"simulator output" for path in shots))
        self.assertEqual(len({cmd[cmd.index("-track") + 1] for cmd in self.launches}), len(shots))
        for cmd in self.launches:
            self.assertEqual(cmd[cmd.index("-captureCleanHUD") + 1], "NO")
            self.assertEqual(cmd[cmd.index("-captureAngle") + 1], "chase")
            self.assertNotIn("-recordVideos", cmd)
        self.assertFalse(self.ready.exists())

    def test_wrong_size_preserves_existing_gallery(self):
        self.target.mkdir(parents=True)
        original = self.target / "01-bring-our-car-home.jpg"
        original.write_bytes(b"previous")
        with patch.object(store.Image, "open") as opened, self.assertRaises(ValueError):
            opened.return_value.__enter__.return_value.size = (1320, 2868)
            self.export("--apple-tv-simulator", "TV")
        self.assertEqual(original.read_bytes(), b"previous")
        self.assertFalse(self.ready.exists())

    def test_no_fallback_to_clean_plates_or_ios_draft(self):
        for args in [[], ["--tv-layout-draft-simulator", "iOS"]]:
            with self.subTest(args=args), contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
                self.export(*args)
        self.assertFalse(self.target.exists())


if __name__ == "__main__":
    unittest.main()
