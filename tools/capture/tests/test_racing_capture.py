"""Verify failed Arcline captures cannot replace valid earlier recordings."""

import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch

CAPTURE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(CAPTURE))
spec = importlib.util.spec_from_file_location("racing_preview", CAPTURE / "render-racing-preview.py")
preview = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preview)


class CaptureReplacementTests(unittest.TestCase):
    def test_failed_launch_preserves_take_and_success_replaces_it(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            app = root / "app"
            app.mkdir()
            (app / "Racing").write_bytes(b"new build")
            clip = {"name": "rain", "source": "circuit", "track": 0,
                    "start": 0, "frames": 2, "camera": "chase"}
            movie = preview.source_file(root, "iPhone", clip)
            movie.parent.mkdir(parents=True)
            movie.write_bytes(b"previous recording")
            telemetry = movie.with_suffix(".json")
            telemetry.write_text("[[0, 0, 0, true]]")

            def fail(command, **kwargs):
                return SimpleNamespace(returncode=0 if "install" in command else 1)

            with patch.object(preview.subprocess, "run", side_effect=fail):
                with self.assertRaises(RuntimeError):
                    preview.record(root, "iPhone", [clip], "sim", False, app, "rain")
            self.assertEqual(movie.read_bytes(), b"previous recording")
            self.assertEqual(len(json.loads(telemetry.read_text())), 1)

            def succeed(command, **kwargs):
                if "-recordVideos" in command:
                    dest = Path(command[command.index("-recordVideos") + 1]) / "circuit.mp4"
                    dest.write_bytes(b"new recording")
                    dest.with_suffix(".json").write_text("[[0, 0, 0, true], [0, 0, 0, true]]")
                return SimpleNamespace(returncode=0)

            with patch.object(preview.subprocess, "run", side_effect=succeed):
                preview.record(root, "iPhone", [clip], "sim", False, app, "rain")
            self.assertEqual(movie.read_bytes(), b"new recording")
            self.assertEqual(len(json.loads(telemetry.read_text())), 2)
            self.assertEqual(json.loads(movie.with_suffix(".capture.json").read_text())["weather"], "rain")


if __name__ == "__main__":
    unittest.main()
