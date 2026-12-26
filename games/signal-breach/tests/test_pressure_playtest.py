"""Small deterministic checks for the native Pressure Lock player and report."""
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"tools"))
import pressure_playtest as play


class PressurePlaytest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.work.cleanup)
        cls.binary = Path(cls.work.name)/"play"
        play.compile_bot(cls.binary)
        cls.grid = play.load_grid(None)

    def test_seeded_choices_and_probe_isolation(self):
        def replay():
            return play.assess(self.binary, self.grid, "test", 9, 1729, 16)

        report = replay()
        self.assertEqual(report, replay())
        self.assertEqual(set(report["probes"]), {"door", "service", "freight", "split"})
        self.assertFalse(report["failures"])
        for name, result in report["probes"].items():
            if name == "split":
                self.assertEqual(result["routes"]["service"], 0)
                self.assertLessEqual(result["both"], result["success"])
                continue
            self.assertEqual(result["routes"][name]+result["routes"]["none"], 9)
            if name == "door":
                self.assertGreaterEqual(result["opened"], result["success"])
            else:
                self.assertEqual(result["opened"], 0)
        free = report["stats"]
        self.assertEqual(sum(free["routes"].values()), 9)
        self.assertEqual(free["success"]+free["loss"]+free["timeout"], 9)
        self.assertEqual(max(free["visits"]), 9)
        self.assertGreater(sum(free["incoming"]), 0)
        self.assertTrue(all(a <= b for a,b in zip(free["protected"],free["incoming"])))

    def test_turn_limit_reports_failure_without_inventing_a_route(self):
        report = play.assess(self.binary, self.grid, "short", 3, 5, 1)
        self.assertTrue(report["failures"])
        self.assertIsNone(report["stats"]["turns"])
        self.assertEqual(report["stats"]["timeout"], 3)
        self.assertEqual(report["stats"]["routes"]["none"], 3)
