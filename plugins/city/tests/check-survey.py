"""Check the prepared environment images and exercise build caching offline."""
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import prepare_cities as survey

GAME = survey.ROOT / "games/harbor-district"
PLAN = GAME / "maps/Smena.json"


class SurveyChecks(unittest.TestCase):
    def test_photo_cache(self):
        data = (GAME / "data/city-photos.bin").read_bytes()
        magic, count = struct.unpack_from("<4sI", data)
        self.assertEqual(magic, b"BCP2")
        catalog = {photo.name for photo in survey.photos()}
        self.assertGreater(count, 0)
        self.assertLessEqual(count, len(catalog))
        record = struct.Struct("<64sHHIII")
        end = 8 + count * record.size
        codecs = set()
        for i in range(count):
            name, w, h, offset, length, codec = record.unpack_from(data, 8 + i * record.size)
            self.assertIn(codec, (1, 7))
            codecs.add(codec)
            catalog.remove(name.rstrip(b"\0").decode())
            self.assertTrue(0 < w <= 512 and 0 < h <= 512 and w % 4 == h % 4 == 0)
            self.assertGreaterEqual(offset, end)
            size = 0
            while True:
                size += ((w + 3) // 4) * ((h + 3) // 4) * (8 if codec == 1 else 16)
                if max(w, h) == 1:
                    break
                w, h = max(1, w // 2), max(1, h // 2)
            self.assertEqual(length, size)
            end = offset + length
        self.assertEqual(end, len(data))
        self.assertEqual(codecs, {1, 7})

    def test_environment_images(self):
        self.assertEqual(survey.plans(GAME), [PLAN])
        district = GAME / "data/maps" / PLAN.stem.lower()
        self.assertEqual((district / "radar.bin").read_bytes()[:4], b"HCP1")
        images = [(f"maps/{PLAN.stem.lower()}/landcover.png", 1024, 1024)]
        for name, width, height in images + [
                ("street-block/fractures.png", 256, 256),
                ("street-block/pavement.jpg", 256, 128),
                ("street-block/paving-stones.jpg", 256, 256),
                ("street-block/manhole-a.png", 128, 128),
                ("street-block/manhole-b.png", 128, 128),
                ("street-block/storm-drain.png", 64, 128),
                ("coast/trail.png", 64, 256),
                ("coast/grass.jpg", 256, 256)]:
            with self.subTest(name=name):
                info = subprocess.check_output(
                    ["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(GAME / "data" / name)], text=True)
                properties = {line.strip() for line in info.splitlines()}
                self.assertIn(f"pixelWidth: {width}", properties)
                self.assertIn(f"pixelHeight: {height}", properties)

    def test_district_dependencies(self):
        recipe = survey.inputs(PLAN)
        for entry in ("maps/Smena.json", "game.json", "data/vehicles/lineup/fleet.json"):
            self.assertIn("games/harbor-district/"+entry, recipe)
        for entry in ("district.py", "traffic/routes.py", "traffic/rail.py"):
            self.assertIn("plugins/city/tools/city/"+entry, recipe)
        self.assertNotIn("plugins/buildings/textures/panes.jpg", recipe)
        self.assertNotIn("plugins/buildings/textures/catalog.json", recipe)
        self.assertNotIn("plugins/buildings/textures/market.jpg", recipe)
        with patch.object(survey, "digest", return_value="changed"):
            self.assertNotEqual(recipe, survey.inputs(PLAN))

    def test_cook_environment(self):
        for status in (0, 1):
            with self.subTest(status=status), patch.object(survey.subprocess, "run") as probe:
                probe.return_value.returncode = status
                command = survey.cook_command(survey.BUILD)
                probe.assert_called_once()
                args = probe.call_args.args[0]
                self.assertIn("--offline", args)
                self.assertNotIn(survey.TOOLS / "cook.py", args)
                self.assertEqual("--offline" in command, status == 0)
                self.assertEqual(command[-1], survey.TOOLS / "cook.py")

    @patch.object(survey.subprocess, "run")
    def test_photo_dependencies(self, probe):
        probe.return_value.returncode = 0
        requirements = survey.TOOLS / "photo-requirements.txt"
        self.assertNotIn(requirements, survey.cook_command(survey.BUILD))
        self.assertIn(requirements, survey.cook_command(survey.BUILD, "photo_blocks.py"))
        self.assertIn(requirements, probe.call_args.args[0])

    @patch.object(survey, "cook_command", return_value=["cook"])
    def test_cache(self, command):
        def cook(command, check):
            stage = Path(command[-1])
            for name in survey.FILES:
                (stage / name).write_text(name)

        survey.BUILD.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=survey.BUILD) as folder:
            cache = Path(folder)
            district = cache / "smena"
            chart = district / "radar.bin"
            with patch.object(survey.subprocess, "run", side_effect=cook) as run:
                survey.prepare(PLAN, district, cache)
                survey.prepare(PLAN, district, cache)
                run.assert_called_once()
                command.assert_called_once_with(cache)
                campaign = district / "missions.json"
                campaign.write_text("authored")
                chart.write_text("stale")
                survey.prepare(PLAN, district, cache)
                self.assertEqual(campaign.read_text(), "authored")
                self.assertEqual(chart.read_text(), "radar.bin")
                self.assertEqual(run.call_count, 2)

            # A failed rebuild must never replace a usable local map.
            with patch.object(survey, "inputs", return_value={"recipe": "changed"}), \
                    patch.object(survey.subprocess, "run"):
                with self.assertRaisesRegex(ValueError, "Incomplete district"):
                    survey.prepare(PLAN, district, cache)
                self.assertEqual(chart.read_text(), "radar.bin")


if __name__ == "__main__":
    unittest.main()
