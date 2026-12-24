#!/usr/bin/env python3
"""Public work visits never create a new worker path or stop in freight access."""
from pathlib import Path
import sys
import unittest
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.industrial_yards import Yard
from city.traffic.industrial_work import work_goals,annotate

class IndustrialWorkTests(unittest.TestCase):
    def fixture(self):
        xs=[-55,-44,-32,-22,-12,-10,-7,0,7,10,12,22,32,44,55]
        nodes=[(x,1) for x in xs]
        edges=[(i,i+1,-1,3) for i in range(len(xs)-1)]
        g=dict(nodes=nodes,edges=edges,places=[(1,0),(13,1)],dwell=[(1,0,-45,1)])
        lane=geo.LineString([(0,-.5),(0,8)])
        yard=Yard('actual','workshop','West Port',geo.box(-20,5,20,25),lane,np.array([0,5]),np.array([1,0]),np.array([0,1]),40.,20.,geo.Point(0,14).buffer(10))
        return g,yard,geo.box(-70,0,70,2),geo.box(-70,-5,70,0)

    def test_ordinary_gate_visit_no_route_change(self):
        g,y,w,r=self.fixture()
        visits,denied=work_goals(g,[],set(),[y],w,r,geo.STRtree([]))
        self.assertEqual(len(visits),1);self.assertEqual(denied,[])
        result=visits[0];self.assertEqual(abs(result['point'][0]),7)
        self.assertGreater(result['drivewayClearance'],2.35+.38)
        self.assertGreater(result['arrivalProof']['pathCost'],24)
        self.assertGreater(result['reachableHomeSources'],0)
        q=annotate(g,visits)
        self.assertEqual(q['nodes'],g['nodes']);self.assertEqual(q['edges'],g['edges']);self.assertEqual(q['dwell'],g['dwell'])
        self.assertEqual(q['places'][:-1],g['places']);self.assertEqual(q['places'][-1],(result['node'],2))
        self.assertEqual(annotate(q,visits),q)

    def test_blocked_shoulders_defer(self):
        g,y,w,r=self.fixture()
        blocked=geo.STRtree([geo.box(-11,0,-5.7,2),geo.box(5.7,0,11,2)])
        visits,denied=work_goals(g,[],set(),[y],w,r,blocked)
        self.assertEqual(visits,[]);self.assertEqual(len(denied),1)
        self.assertIn('solid clearance',denied[0]['reason'])

    def test_no_public_pavement_no_visit(self):
        g,y,w,r=self.fixture()
        visits,_=work_goals(g,[],set(),[y],geo.Polygon(),r,geo.STRtree([]))
        self.assertEqual(visits,[])

    def test_no_real_typed_arrival_no_visit(self):
        g,y,w,r=self.fixture();g['places']=g['places'][:1]
        visits,_=work_goals(g,[],set(),[y],w,r,geo.STRtree([]))
        self.assertEqual(visits,[])

    def test_reserved_mission_walk_never_selected(self):
        g,y,w,r=self.fixture()
        walks=[[[-15,1],[15,1],[-15,1],[-15,1]]]
        visits,_=work_goals(g,walks,set(),[y],w,r,geo.STRtree([]),[0])
        self.assertEqual(visits,[])

if __name__=='__main__':unittest.main()
