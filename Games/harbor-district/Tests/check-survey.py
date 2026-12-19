"""Check the prepared environment images and exercise build caching offline."""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import prepare_cities as survey


class SurveyChecks(unittest.TestCase):
    def test_environment_images(self):
        self.assertEqual(set(survey.CITIES), {"Smena"})
        images = [(f"Maps/{city}/{name}", 1024, 1024) for city in survey.CITIES
                  for name in ("radar.jpg", "landcover.png")]
        for name, width, height in images + [
                ("StreetBlock/fractures.png", 256, 256),
                ("StreetBlock/pavement.jpg", 256, 128),
                ("StreetBlock/paving-stones.jpg", 256, 256),
                ("Coast/trail.png", 64, 256),
                ("Coast/grass.jpg", 256, 256),
                ("Coast/sky.jpg", 2048, 512)]:
            with self.subTest(name=name):
                info = subprocess.check_output(
                    ["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(survey.DATA / name)], text=True)
                properties = {line.strip() for line in info.splitlines()}
                self.assertIn(f"pixelWidth: {width}", properties)
                self.assertIn(f"pixelHeight: {height}", properties)

    def test_district_dependencies(self):
        recipe = survey.inputs("Smena")
        for entry in ("Maps/Smena.json", "Tools/city/district.py", "Tools/city/traffic/routes.py",
                      "Tools/city/traffic/rail.py"):
            self.assertIn("Games/harbor-district/"+entry, recipe)
        self.assertIn("Plugins/Buildings/Textures/Architecture/panes.jpg", recipe)
        self.assertNotIn("Plugins/Buildings/Textures/Architecture/catalog.json", recipe)
        self.assertNotIn("Plugins/Buildings/Textures/Architecture/shop-signs.jpg", recipe)
        with patch.object(survey, "digest", return_value="changed"):
            self.assertNotEqual(recipe, survey.inputs("Smena"))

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

    @patch.object(survey, "cook_command", return_value=["cook"])
    def test_cache(self, command):
        def cook(command, check):
            stage = Path(command[-1])
            for name in survey.FILES:
                (stage / name).write_text(name)

        survey.BUILD.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=survey.BUILD) as folder:
            cache = Path(folder)
            district = cache / "Smena"
            chart = district / "radar.jpg"
            with patch.object(survey.subprocess, "run", side_effect=cook) as run:
                survey.prepare("Smena", district, cache)
                survey.prepare("Smena", district, cache)
                run.assert_called_once()
                command.assert_called_once_with(cache)
                chart.write_text("stale")
                survey.prepare("Smena", district, cache)
                self.assertEqual(chart.read_text(), "radar.jpg")
                self.assertEqual(run.call_count, 2)

            # A failed rebuild must never replace a usable local map.
            with patch.object(survey, "inputs", return_value={"recipe": "changed"}), \
                    patch.object(survey.subprocess, "run"):
                with self.assertRaisesRegex(ValueError, "Incomplete district"):
                    survey.prepare("Smena", district, cache)
                self.assertEqual(chart.read_text(), "radar.jpg")


if __name__ == "__main__":
    unittest.main()
