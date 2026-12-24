"""The optional signed-curb disk never authorizes a road, narrow edge or obstacle."""
import unittest
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import shapely as geo
from city.traffic.landing_discs import certify

class LandingDiscTest(unittest.TestCase):
    def fixture(self):
        graph=dict(nodes=[(0,0),(0,12),(10,0),(10,12),(20,0),(20,12),(30,0),(30,12)],
            edges=[(0,1,7,3),(2,3,8,3),(4,5,9,3),(6,7,10,1)],reservedWalks=[9])
        walk=geo.union_all([geo.box(-3,-3,3,3),geo.box(-3,9,3,15),
            geo.box(9.2,-2,13,3),geo.box(7,9,13,15),
            geo.box(17,-3,23,3),geo.box(17,9,23,15),
            geo.box(27,-3,33,3),geo.box(27,9,33,15)])
        road=geo.box(-5,4,35,8)
        controls=[dict(walks=[7,8,9,10])]
        solids=[geo.Point(0,12).buffer(.2),geo.Point(10,12.9).buffer(.12)]
        return graph,walk,road,solids,controls
    def test_exact_clear_wide_only(self):
        g,w,r,s,c=self.fixture();original=list(g['edges'])
        rows=certify(g,w,r,s,c)
        self.assertEqual(rows,[[0,2.35]])
        self.assertEqual(g['edges'],original)
        disk=geo.Point(g['nodes'][0]).buffer(rows[0][1],quad_segs=64)
        self.assertTrue(w.buffer(-.38).covers(disk))
        self.assertGreater(r.distance(disk),.38)
        self.assertTrue(all(o.distance(disk)>.38 for o in s))
    def test_actual_road_encroachment(self):
        g,w,r,s,c=self.fixture();r=r.union(geo.box(-3,1.30,3,3))
        self.assertEqual(certify(g,w,r,s,c),[])
    def test_actual_solid_and_unsigned(self):
        g,w,r,s,c=self.fixture();s.append(geo.Point(1.0,0).buffer(.1))
        self.assertEqual(certify(g,w,r,s,c),[])
        g,w,r,s,c=self.fixture();self.assertEqual(certify(g,w,r,s,[]),[])

if __name__=='__main__':unittest.main()
