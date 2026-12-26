"""Small physical edge and quadratic surface fixtures."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from campaign_wear import canopy, convex_edges, wear_mask
from cold_return_props import VERTEX, patch_controls
from prop_campaign import curves


class EquipmentFinish(unittest.TestCase):
    def test_only_convex_edges_cross_material_boundaries(self):
        a,b = (0,0,0),(1,0,0)
        face = ("iron", (a,b,(0,1,0)), ())
        for point, expected in (((0,0,-1),1), ((0,0,1),0), ((0,-1,0),0)):
            with self.subTest(point=point):
                neighbor = ("steel", (b,a,point), ())
                self.assertEqual(convex_edges([face,neighbor]), [[expected,0,0]]*2)

    def test_wear_is_repeatable_and_spares_seams_and_thin_parts(self):
        def mask(height):
            return wear_mask((128,height), [(0,0),(1,0),(1,1),(0,1)], (1,0,1,0), "rim", 80)
        paint = mask(64)
        self.assertEqual(paint.tobytes(), mask(64).tobytes())
        self.assertIsNone(paint.crop((0,8,128,56)).getbbox())
        self.assertGreater(len(paint.getcolors()), 5)
        self.assertLess(mask(5).getextrema()[1], paint.getextrema()[1]/2)

    def test_canopy_and_ring_close_without_a_longitude_seam(self):
        glass = canopy(64,32)
        self.assertEqual(glass.crop((0,0,1,32)).tobytes(), glass.crop((63,0,64,32)).tobytes())
        class UV:
            @staticmethod
            def uv(key,u,v):
                return u,v
        for model in ("reactor","cutter","maglev"):
            paints = {mat:(1.,1.,1.) for mat,_ in curves(model)}
            raw = b"".join(patch_controls({"model":model},lambda p:p,UV,paints,lambda p,n:(1.,1.,1.)))
            data = iter(VERTEX.iter_unpack(raw))
            for _,rows in curves(model):
                spans = [[next(data) for _ in range(9)] for _ in range(len(rows[0])//2)]
                for left,right in zip(spans,spans[1:]):
                    self.assertEqual(left[2::3],right[::3])
                if rows[0][0] == rows[0][-1]:
                    for a,b in zip(spans[0][::3],spans[-1][2::3]):
                        for x,y in zip(a[:6],b[:6]):
                            self.assertAlmostEqual(x,y,places=5)
            self.assertIsNone(next(data,None))
