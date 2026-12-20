"""Verify service-bay anchors against the shipped BSP without building or rendering."""
import json
import re
import struct
import unittest
from pathlib import Path

GAME = Path(__file__).resolve().parents[1]


def east_facing_walls(data):
    assert struct.unpack_from("<4si", data) == (b"IBSP", 46)
    lumps = [data[offset:offset + size] for offset, size in struct.iter_unpack("<ii", data[8:144])]
    vertices = list(struct.iter_unpack("<10f4B", lumps[10]))
    for _, _, kind, first, count, *_ in struct.iter_unpack("<12i12f2i", lumps[13]):
        if kind not in (1, 3) or count < 3:
            continue
        face = vertices[first:first + count]
        if not all(row[7] > .99 for row in face):
            continue
        xs, zs, ys = zip(*(v[:3] for v in face))
        if max(xs) - min(xs) > .01:
            continue
        yield (xs[0] / 32, min(ys) / 32, max(ys) / 32, -max(zs) / 32, -min(zs) / 32)


class ServiceBays(unittest.TestCase):
    def test_mounts_have_support_and_stay_behind_playable_route(self):
        source = (GAME / "Native/BreachDepotServices.m").read_text()
        route = (GAME / "Game/BreachRoute.h").read_text()
        excursion = float(re.search(r"MaxProjection = ([.\d]+)f", source)[1])
        center_limit = int(re.search(r"BreachRouteHalfCells = (\d+)", route)[1])
        cell_width = float(re.search(r"BreachGridMeters ([.\d]+)f", route)[1])
        walls = list(east_facing_walls((GAME / "Environment/depot.bsp").read_bytes()))
        bays = json.loads((GAME / "Environment/service-bays.json").read_text())["bays"]
        self.assertEqual({row["warm"] for row in bays}, {False, True})
        self.assertTrue(any(-32 < row["face"][2] < -8 for row in bays))
        self.assertTrue(any(-51 < row["face"][2] < -32 for row in bays))
        for row in bays:
            x, y, z = row["face"]
            with self.subTest(face=row["face"]):
                self.assertLess(x + excursion, -center_limit * cell_width)
                # The entire envelope (cartridges, elbows and sockets) is mounted
                # to a planar face, not floating past a wall's edge/over a gap.
                self.assertTrue(any(abs(x - wall_x) < .02 and ylo <= y - .72 and y + .72 <= yhi
                                    and zlo <= z - 1.94 and z + 1.94 <= zhi
                                    for wall_x, ylo, yhi, zlo, zhi in walls))


if __name__ == "__main__":
    unittest.main()
