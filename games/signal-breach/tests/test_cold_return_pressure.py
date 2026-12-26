"""Check the Pressure Lock finishes through the assembled deck."""

import json
from pathlib import Path
import sys
import unittest

GAME = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(GAME / "tools"))
import cold_return


class PressureLockFinishes(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.plan = json.loads(cold_return.PLAN.read_text())
        cls.world = cold_return.expand(cls.plan)

    def test_painted_bays_close_the_hull_with_fitted_faces(self):
        painted = self.plan["materials"]["pressureWall"]
        for left, far, right, near in self.plan["deck"][:3]:
            for outer, inner in ((left - .41, left), (right, right + .39)):
                bays = sorted((r for r in self.world["art"] if r[:2] == [painted, "fit"]
                               and r[2] == outer and r[5] == inner and far <= r[4] < r[7] <= near),
                              key=lambda r: r[4])
                self.assertAlmostEqual(bays[0][4], far)
                self.assertAlmostEqual(bays[-1][7], near)
                for previous, following in zip(bays, bays[1:]):
                    self.assertAlmostEqual(previous[7], following[4])

    def test_pressure_plate_extends_into_the_throat(self):
        painted = self.plan["materials"]["pressureFloor"]
        left, far, right, near = self.plan["deck"][2]
        plates = [r for r in self.world["art"] if r[:2] == [painted, "box"] and r[6] == 0
                  and left <= r[2] < r[5] <= right and far <= r[4] < r[7] <= near]
        self.assertGreater(sum((r[5] - r[2]) * (r[7] - r[4]) for r in plates), 10)

    def test_door_and_side_crossings_use_separate_flush_plates(self):
        sector = self.plan["sectors"][0]
        gate = sector["gate"][2]
        a, b = sector["door"]["span"]
        bypass_left = sector["door"]["bypassLeft"]
        divider_left, _, divider_right, _ = sector["door"]["freightDivider"]
        _, _, freight_right, _ = self.plan["deck"][2]
        for x, role in (((a + b) / 2, "sillTrim"),
                        ((bypass_left + divider_left) / 2, "cargoTrim"),
                        ((divider_right + freight_right) / 2, "cargoTrim")):
            plates = [r for r in self.world["art"] if r[1] == "deckTrim"
                      and r[2] < x < r[5] and r[4] < gate < r[7]]
            self.assertEqual(len(plates), 1)
            self.assertEqual(plates[0][0], cold_return.floor_key(role))
            self.assertEqual(plates[0][6], 0)
