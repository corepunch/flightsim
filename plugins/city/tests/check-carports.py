#!/usr/bin/env python3
"""Real driveway fit, old graph/fixture clearance and no-asset carport contract."""
from pathlib import Path
import sys
import unittest
from types import SimpleNamespace
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.survey import Survey
from city.neighborhoods import Site,HomeDriveway
from city.carports import fit,rectangle,POST_HALF
from city.buildings.compiler import building_seed

class Carports(unittest.TestCase):
    def fixture(self):
        survey=Survey(100)
        shape=geo.Polygon([(0,10),(15,10),(15,20),(0,20)])
        site=Site(shape,'villa',1,'flat',3.25,'Test',shape.buffer(5))
        road=geo.box(-45,-8,45,0);walk=geo.box(-45,0,45,2)
        lane=geo.LineString([(4,-.6),(4,9.35)])
        pad=lane.buffer(1.65,cap_style='flat').difference(road)
        survey.set_buildings([(shape,{'building':'villa'})])
        survey.home_parking=[HomeDriveway(site,lane,pad)]
        survey.private_driveways=[pad]
        survey.entrance_paths=[geo.LineString([(10,10),(10,2)]).buffer(.8)]
        plan={'seed':next(n for n in range(10) if (building_seed(shape)^n)%3!=0),'urbanDesign':{'homeCarports':True}}
        city=SimpleNamespace(elevation=lambda a:np.asarray(a)[...,1]*.015)
        fleet=[{'halfSize':[1.01,2.781],'height':1.968}]
        return plan,survey,road,walk,city,[],[],[shape],[],None,[],fleet

    def test_existing_lane_real_width_and_roof_clear(self):
        args=self.fixture();chosen,stats=fit(*args);self.assertEqual(stats['built'],1)
        c=chosen[0];drive=args[1].home_parking[0]
        self.assertEqual(len(c.posts),4)
        along=np.array(c.along);v=np.array([-along[1],along[0]])
        feet=[rectangle(np.array(p),along,v,POST_HALF,POST_HALF) for p in c.posts]
        self.assertTrue(all(c.roof.covers(f) and not f.dwithin(drive.pad,.03) for f in feet))
        self.assertTrue(c.roof.disjoint(args[3]) and c.roof.disjoint(args[1].entrance_paths[0]))
        self.assertGreaterEqual(c.soffit-max(args[4].elevation(np.asarray(c.roof.exterior.coords))),2.60-1e-8)
        self.assertEqual(c.volume[2]+.24,c.volume[1])
        self.assertEqual(len(args[1].home_parking),1)
        self.assertEqual(len(args[1].private_driveways),1)
        self.assertEqual((chosen,stats),fit(*args))

    def test_existing_ingress_obstacle_is_not_deleted(self):
        args=list(self.fixture());args[7].append(geo.box(3.75,4,4.25,4.5))
        chosen,stats=fit(*args);self.assertEqual(chosen,[]);self.assertEqual(stats['old ingress conflict'],1)
        self.assertEqual(len(args[7]),2)

    def test_live_walk_route_near_posts_rejects(self):
        args=list(self.fixture())
        # A previous actual footway centerline just outside the pad.
        args[9]={'nodes':[(5.95,2),(5.95,9.5)],'edges':[(0,1,-1,3)],'dwell':[]}
        chosen,stats=fit(*args);self.assertFalse(chosen);self.assertEqual(stats['walk/ingress post clearance'],1)

    def test_tree_crown_clearance_preserves_tree(self):
        args=list(self.fixture());args[5].append([7,6])
        chosen,stats=fit(*args);self.assertFalse(chosen);self.assertEqual(len(args[5]),1)

    def test_steep_terrace_rejected(self):
        args=list(self.fixture());args[4]=SimpleNamespace(elevation=lambda a:np.asarray(a)[...,1]*.12)
        chosen,stats=fit(*args);self.assertFalse(chosen);self.assertEqual(stats['slope'],1)

    def test_opt_in_only(self):
        args=list(self.fixture());args[0]['urbanDesign']={}
        self.assertEqual(fit(*args),([],{}))

if __name__=='__main__':unittest.main()
