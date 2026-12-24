#!/usr/bin/env python3
"""Late-fit greens protect the actual turning bulb and every old path."""
from pathlib import Path
import sys
import unittest
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.survey import Survey
from city.terrain.mesh import City,WALK,GROUND_CONCRETE
from city.court_greens import furnish
from city.decorations import prop_outline,catalog
from city.landscape import foliage_outline,TREE_RADIUS

class CourtGreens(unittest.TestCase):
    def fixture(self,kind='pocket'):
        survey=Survey(100)
        head=geo.Point(0,0);line=geo.LineString([(-35,0),(0,0)])
        road=line.buffer(3.5,cap_style='flat').union(head.buffer(10,quad_segs=12))
        walk=line.buffer(5.5,cap_style='flat').union(head.buffer(12,quad_segs=12)).difference(road)
        survey.cover=[(survey.frame.difference(road.union(walk)),'grass')]
        city=City(np.array([-50,-50]),np.zeros((21,21),dtype='<i2'))
        site=dict(street='Test Court',kind=kind,center=[16.9,0] if kind=='pocket' else [16.7,3],
                  half=[2.65,2.55] if kind=='pocket' else [1.75,2.55],
                  planting=[dict(kind='tree',at=[22,-9],count=1,radius=.5),
                            dict(kind='bush',at=[22,9],count=3,radius=2)])
        plan=dict(seed=42,roads=[dict(name='Test Court',points=[[-35,0],[0,0]],culdesac=10)],courtGreens=[site])
        return plan,survey,road,walk,city,[],[],[],None,[],[]

    def test_pocket_real_contiguous_pad(self):
        args=self.fixture();props,patches,walk,stats=furnish(*args)
        self.assertEqual(stats[0]['models']['bench'],2)
        self.assertGreaterEqual(stats[0]['planted'],4)
        self.assertEqual(patches[0][1],WALK)
        self.assertFalse(walk.intersects(args[2]))
        self.assertAlmostEqual(walk.distance(args[3]),0)
        self.assertGreater(walk.area,20)
        self.assertEqual(len(args[6]),0)
        records=catalog()
        for row in props:
            if row['kind']=='tree':q=geo.Point(row['point']).buffer(TREE_RADIUS[row['variant']]*row['scale'])
            elif row['kind']=='bush':q=foliage_outline(row)
            else:q=prop_outline(row,records)
            self.assertTrue(q.disjoint(args[2]) and q.disjoint(args[3]))
        again=furnish(*self.fixture())
        self.assertEqual(props,again[0]);self.assertEqual(stats,again[3])

    def test_open_service_screen(self):
        args=self.fixture('service');props,patches,walk,stats=furnish(*args)
        self.assertEqual(stats[0]['models']['utility'],2);self.assertEqual(stats[0]['models']['dockFence'],2)
        self.assertTrue(walk.is_empty);self.assertEqual(patches[0][1],GROUND_CONCRETE)
        fence=[prop_outline(q,catalog()) for q in props if q.get('model')=='dockFence']
        self.assertAlmostEqual(fence[0].distance(fence[1]),.08,places=5)
        self.assertFalse(any(q.intersects(args[2]) or q.intersects(args[3]) for q in fence))

    def test_old_solid_not_removed(self):
        args=list(self.fixture());args[7].append(geo.box(16,-1,18,1))
        with self.assertRaisesRegex(ValueError,'sitting spur'):furnish(*args)
        self.assertEqual(len(args[7]),1)

    def test_old_path_not_moved(self):
        args=list(self.fixture());args[8]=dict(nodes=[(14,0),(21,0)],edges=[(0,1,-1,3)],dwell=[])
        with self.assertRaisesRegex(ValueError,'sitting spur'):furnish(*args)
        self.assertEqual(args[8]['nodes'],[(14,0),(21,0)])

    def test_requires_existing_bulb(self):
        args=list(self.fixture());del args[0]['roads'][0]['culdesac']
        with self.assertRaisesRegex(ValueError,'requires an actual turning head'):furnish(*args)

    def test_legacy_noop(self):
        args=list(self.fixture());del args[0]['courtGreens'];rows,patches,walk,stats=furnish(*args)
        self.assertEqual((rows,patches,stats),([],[],[]));self.assertTrue(walk.is_empty)

if __name__=='__main__':unittest.main()
