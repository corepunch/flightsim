import unittest
import numpy as np
import shapely as geo
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent.parent/'tools'))
from city.traffic.ground_crossings import fit

class Flat:
    def elevation(self,p):
        p=np.asarray(p);return np.zeros(p.shape[:-1])

ROAD=geo.box(-5,-50,5,50)
WALK=geo.union_all([geo.box(-9,-50,-5,50),geo.box(5,-50,9,50)])
PAINT=geo.box(-5,-1.45,5,1.45)
PATH=[[-7,0],[-4,0],[0,0],[4,0],[7,0],[4,0],[0,0],[-4,0]]
PEOPLE={'edges':[[0,1,0,3]],'reservedWalks':[]}
FLEET=[{'halfSize':[1.1,2.4]}]
def run(*,speed=9.72,hidden=geo.Polygon(),solids=(),controls=(),paint=PAINT,flow=None,people=PEOPLE,road=ROAD,city=None):
    flows=flow or [{'points':[[0,-42],[0,-25],[0,-10],[0,5],[0,40]],'speed':speed}]
    return fit([(paint,{})],people,[PATH],controls,flows,WALK,road,hidden,list(solids),city or Flat(),FLEET)
class Cross(unittest.TestCase):
    def test_exact_paint_planes_and_opposite_lanes(self):
        flows=[{'points':[[2,-42],[2,-25],[2,-10],[2,5],[2,40]],'speed':9.72},
               {'points':[[-2,42],[-2,25],[-2,10],[-2,-5],[-2,-40]],'speed':9.72}]
        rows,counts=run(flow=flows)
        self.assertEqual(len(rows),1,counts);r=rows[0];self.assertEqual(r['surface'],'ground')
        self.assertEqual(r['paintHalfWidth'],1.45)
        for q,z in zip(r['actualApproaches'],[-1.45,1.45]):
            self.assertAlmostEqual(q['stopPoint'][1],z,places=3);self.assertAlmostEqual(q['centerAt']-q['stopAt'],1.45,places=3)
    def test_no_fake_signal_or_mission(self):
        self.assertEqual(run(controls=[{'walks':[0]}])[0],[])
        self.assertEqual(run(people={'edges':[[0,1,0,3]],'reservedWalks':[0]})[0],[])
    def test_reject_speed(self):
        self.assertEqual(run(speed=12)[1].get('not low-speed posted lane'),1)
    def test_reject_faster_upstream_lane(self):
        flow=[{'points':[[0,-42],[0,-13],[0,-5],[0,5],[0,40]],'speed':12,
               'speedZones':[[0,12],[2,8.0]]}]
        # The crossing segment is low speed, but lawful faster preceding
        # lane still lies inside the measured stopping sight corridor.
        self.assertEqual(run(flow=flow)[1].get('not low-speed upstream lane'),1)
    def test_reject_hidden_real_ground(self):
        self.assertEqual(run(hidden=geo.box(-1,-.4,1,.4))[1].get('actual ground/curb or physical body obstruction'),1)
    def test_reject_real_endpoint_body_overlap(self):
        # Entirely beyond start of the directed centerline but inside the
        # same .38m native body at that endpoint. Flat caps miss this.
        obstacle=geo.Point(7.21,0).buffer(.04)
        self.assertEqual(run(solids=[obstacle])[1].get('actual ground/curb or physical body obstruction'),1)
    def test_actual_curb_raise_can_exceed_base_grade_limit(self):
        class Grade:
            def elevation(self,p):return (np.asarray(p)[...,0]+9)*.04
        # Base source corners span .40m, but the actual physical curb can
        # reach .53m. A center-only base-height test would falsely certify.
        self.assertEqual(run(city=Grade())[1].get('not one at-grade crossing (actual paint/curb bound)'),1)
    def test_genuine_below_sea_is_not_certified(self):
        class Negative:
            def elevation(self,p):return np.zeros(np.asarray(p).shape[:-1])-.02
        self.assertEqual(run(city=Negative())[1].get('not one at-grade crossing (actual paint/curb bound)'),1)
    def test_reject_real_obscured_approach(self):
        self.assertEqual(run(solids=[geo.box(-.25,-13,.25,-12)])[1].get('physical approach sight blocked'),1)
    def test_reject_missing_real_road(self):
        road=geo.difference(ROAD,geo.box(-2,-30,2,-20))
        self.assertEqual(run(road=road)[1].get('approach is not actual ground roadway'),1)
    def test_ignore_grade_separated_vehicle(self):
        flows=[{'points':[[0,-42],[0,-25],[0,-10],[0,5],[0,40]],'speed':9.72},
               {'points':[[2,42],[2,25],[2,10],[2,-5],[2,-40]],'speed':19.44,'heights':[8]*5}]
        rows,counts=run(flow=flows);self.assertEqual(len(rows),1,counts);self.assertEqual(len(rows[0]['actualApproaches']),1)
    def test_reject_discontinuous_paint(self):
        paint=geo.union_all([geo.box(-5,-1.45,-1,1.45),geo.box(1,-1.45,5,1.45)])
        self.assertEqual(run(paint=paint)[1].get('non-contiguous original paint'),1)
if __name__=='__main__':unittest.main()
