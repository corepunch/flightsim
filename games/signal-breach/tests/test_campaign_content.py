"""Small fixtures for campaign packing and floor connectivity."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from build_campaign import grid_for
from check_campaign import check_routes


class CampaignContent(unittest.TestCase):
    def test_isolated_exit_and_open_path(self):
        rows = ["Aa#E", "aa#.", "b.#."]
        with self.assertRaisesRegex(ValueError, "isolated tiles"):
            check_routes(grid_for(rows), "fixture")
        rows[-1] = "b..."
        check_routes(grid_for(rows), "fixture")

    def test_paired_door_and_blocked_approach(self):
        rows = ["#.E#", "#DD#", "#Aa#", "#aa#"]
        grid = grid_for(rows)
        check_routes(grid, "fixture")
        self.assertEqual(grid["doorEdges"], [[1, 0, 1, 1], [2, 0, 2, 1]])
        rows[0] = "#CE#"
        with self.assertRaisesRegex(ValueError, "Door needs"):
            grid_for(rows)

    def test_landmarks_only_replace_solid_tiles(self):
        from build_campaign import geometry, landmark_cells, plans
        from cold_return_props import placed_faces
        from enemy_mesh import cross, dot, sub, unit
        from copy import deepcopy

        landmarks = [m for m in plans() if m.get("landmark")]
        self.assertTrue(landmarks)
        for mission in landmarks:
            plan = geometry(mission)
            cells = landmark_cells(mission)
            prop = plan["props"][0]
            self.assertEqual(prop["model"], mission["landmark"]["model"])
            x, y, z, X, Y, Z = plan["solids"][prop["solid"]]
            seen = set()
            for _, points, normal, uv in placed_faces(plan, prop):
                self.assertTrue(all(x<=u<=X and y<=v<=Y+.00001 and z<=w<=Z for u,v,w in points))
                self.assertTrue(all(0<u<1 and 0<v<1 for u,v in uv))
                for i in range(2,len(points)):
                    a, b, c = points[0], points[i-1], points[i]
                    self.assertGreater(dot(unit(cross(sub(b,a),sub(c,a))), normal), .999)
                    key = tuple(sorted((a,b,c)))
                    self.assertNotIn(key, seen)
                    seen.add(key)
            self.assertTrue(seen)
            broken = deepcopy(mission)
            col, row = min(cells)
            line = broken["rows"][row]
            broken["rows"][row] = line[:col]+"."+line[col+1:]
            with self.assertRaisesRegex(ValueError, "solid wall footprint"):
                landmark_cells(broken)
