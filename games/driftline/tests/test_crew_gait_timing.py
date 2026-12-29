"""Public scalar motion contract, verifying source metadata without private assets."""
import json
import math
from pathlib import Path
import unittest

GAME = Path(__file__).resolve().parents[1]


class CrewGaitTiming(unittest.TestCase):
    def test_pinned_stock_source_and_measured_contact_phases(self):
        timing = json.loads((GAME/"maps/crew-gait-timing.json").read_text())
        source = json.loads((GAME/"data/people/motions.json").read_text())
        self.assertEqual(timing["version"], 1)
        self.assertEqual(set(timing["families"]), set(source["families"]))
        for version in (1, 3):
            pack = json.loads((GAME/f"art/crew/runtime-pack-v{version}.json").read_text())
            for family, rows in timing["families"].items():
                self.assertEqual(set(rows), {"walk", "run"})
                for gait, row in rows.items():
                    ordinary = source["families"][family][gait]
                    self.assertEqual(row["take"], ordinary["take"])
                    self.assertEqual(row["declaredMetresPerSecond"], ordinary["metresPerSecond"])
                    self.assertEqual(row["clipSHA256"], pack["files"][f'people/{row["take"]}.usdz']["sha256"])
                    contacts = row["contacts"]
                    self.assertEqual(len(contacts), 2*row["strides"])
                    self.assertEqual(contacts, sorted(set(contacts)))
                    self.assertTrue(all(math.isfinite(x) and 0 <= x < 1 for x in contacts))
                    self.assertIn(row["leftStance"], contacts)
                    self.assertGreater(row["duration"], 0)
                    self.assertGreater(row["measuredMetresPerSecond"], 0)
                    # These are actual independent support-area data, close
                    # to the release pack's measured original cadence.
                    self.assertLess(abs(row["measuredMetresPerSecond"]/row["declaredMetresPerSecond"]-1), .08)
        self.assertEqual(timing["families"]["female"]["run"]["strides"], 3)


if __name__ == "__main__":
    unittest.main()
