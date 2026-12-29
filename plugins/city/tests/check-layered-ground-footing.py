#!/usr/bin/env python3
"""Synthetic invariants for the actual layered footing reconciliation."""
import copy,sys,unittest
from pathlib import Path
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.traffic.layered_footing import repair,RADIUS,verify_turning_heads

class Footing(unittest.TestCase):
    def fix(self,g,mask,patrols=(),controls=(),reserved=(),walk=None):
        return repair(g,list(patrols),list(controls),list(reserved),mask,
            walk if walk is not None else geo.box(-12,-12,12,12),geo.Polygon(),[])
    def test_existing_real_alternative_and_stable_slots(self):
        g=dict(nodes=[[-4,0],[0,0],[4,0],[-4,-3],[4,-3]],edges=[[0,1,-1,0],[1,2,-1,0],[0,3,-1,0],[3,4,-1,0],[2,4,-1,0]],places=[[0,0],[2,2]],dwell=[])
        old=copy.deepcopy(g);g,patrol,receipt=self.fix(g,geo.box(-1,-1,1,1))
        self.assertEqual(g['nodes'],old['nodes']);self.assertEqual(g['places'],old['places']);self.assertEqual(g['edges'],old['edges'][2:])
        self.assertEqual(receipt['removedEdges'],2);self.assertEqual(receipt['retiredGraphNodes'],[1]);self.assertEqual(receipt['safeBoundaryGroups'][0]['repairedDistance'],14.)
    def test_only_actual_unsafe_passing_side_changes(self):
        g=dict(nodes=[[0,0],[4,0]],edges=[[0,1,-1,3]],places=[],dwell=[])
        g,_,r=self.fix(g,geo.box(1,.95,3,1.5))
        self.assertEqual(g['edges'],[[0,1,-1,2]]);self.assertEqual(r['removedStripFlags'],1)
    def test_physical_detour_not_invented_crossing(self):
        g=dict(nodes=[[-5,0],[5,0],[-7,0],[7,0]],edges=[[0,1,-1,0],[0,2,-1,0],[1,3,-1,0]],places=[[2,0],[3,2]],dwell=[])
        mask=geo.box(-1,-1,1,1);g,_,r=self.fix(g,mask)
        self.assertEqual(g['nodes'][:4],[[-5,0],[5,0],[-7,0],[7,0]])
        self.assertEqual(g['edges'][:2],[[0,2,-1,0],[1,3,-1,0]])
        self.assertEqual(len(r['detours']),1);self.assertGreater(r['detours'][0]['length'],10.)
        self.assertTrue(all(geo.LineString([g['nodes'][a],g['nodes'][b]]).distance(mask)>RADIUS for a,b,*_ in g['edges']))
    def test_no_physical_continuation_fails(self):
        g=dict(nodes=[[-5,0],[5,0],[-7,0],[7,0]],edges=[[0,1,-1,0],[0,2,-1,0],[1,3,-1,0]],places=[[2,0],[3,2]],dwell=[])
        walk=geo.union_all([geo.box(-9,-2,-2,2),geo.box(2,-2,9,2)])
        with self.assertRaisesRegex(ValueError,'requires physical continuation'):self.fix(g,geo.box(-1,-1,1,1),walk=walk)
    def test_protected_legacy_crossing_fails_closed(self):
        path=[[-10,0],[0,0],[10,0],[0,0]]
        with self.assertRaisesRegex(ValueError,'protected legacy route'):self.fix(None,geo.box(-1,-1,1,1),[path],[{'walks':[0]}])
    def test_invalid_legacy_slot_clipped_without_renumbering(self):
        a=[[-12,0],[-6,0],[0,0],[6,0],[12,0],[6,0],[0,0],[-6,0]]
        b=[[-9,-5],[-3,-5],[3,-5],[9,-5],[3,-5],[-3,-5]]
        mask=geo.box(-1,-1,1,1);g,f,r=self.fix(None,mask,[a,b])
        self.assertEqual(r['repairedWalks'],[0]);self.assertEqual(len(f),2);self.assertEqual(f[1],b)
        self.assertTrue(geo.LineString(f[0]).distance(mask)>RADIUS)
    def test_actual_ground_transport_cannot_slice_real_turning_head(self):
        plan=dict(profiles={'s':dict(sidewalks=[2,2])},roads=[dict(name='Court',profile='s',points=[[0,0],[0,20]],culdesac=8)])
        with self.assertRaisesRegex(ValueError,'Obsolete terminal turning head'):verify_turning_heads(plan,geo.box(-3,15,3,25))
        verify_turning_heads(plan,geo.Polygon())
        verify_turning_heads(plan,geo.box(12,15,20,25))
        # Genuine sidewalk ring contact must still be repaired by the
        # foot graph, but isn't a second physical turning carriageway.
        verify_turning_heads(plan,geo.box(8.5,18,11,22))
    def test_clear_elevated_underpass_unmodified(self):
        g=dict(nodes=[[0,0],[4,0]],edges=[[0,1,-1,3]],places=[],dwell=[])
        original=copy.deepcopy(g);g,f,r=self.fix(g,geo.Polygon())
        self.assertEqual(g,original);self.assertEqual(r['removedEdges'],0)

class LocalCrossing(unittest.TestCase):
    def fixture(self,*,speed=8,lanes=1,level=0,actual_speed=8,obstacles=()):
        import numpy as np
        from types import SimpleNamespace
        from city.transport import Transport
        city=SimpleNamespace(low=np.array([-100.,-100.]),elevation=lambda p:np.zeros(np.asarray(p).shape[:-1]))
        width=5.8 if lanes==1 else 9.
        spec=dict(name='Local onramp',width=width,lanes=lanes,speed=speed,trafficDirection='forward',joins={'start':{'street':'Local avenue'}},sections=[dict(kind='cut',stations=[[0,-30,level],[0,30,level]])])
        t=Transport(dict(transportWays=[spec]),city)
        g=dict(nodes=[[-8,-15],[8,-15],[-12,-15],[12,-15]],edges=[[0,1,-1,0],[0,2,-1,0],[1,3,-1,0]],places=[[2,0],[3,2]],dwell=[])
        walk=geo.box(-13,-17,13,-13)
        flows=[dict(points=[[0,-60],[0,-30],[0,-15],[0,0],[0,30],[0,60]],speed=actual_speed)]
        return repair(g,[],[],[],t.render_cut,walk,geo.Polygon(),list(obstacles),transport=t,flows=flows)
    def test_real_local_ramp_crossing_has_curb_and_deck_paint(self):
        g,patrols,r=self.fixture()
        self.assertEqual(len(r['layeredCrossings']),1)
        c=r['layeredCrossings'][0];self.assertEqual(c['walk'],0);self.assertEqual(c['way'],'Local onramp')
        self.assertEqual(g['nodes'][:4],[[-8,-15],[8,-15],[-12,-15],[12,-15]])
        self.assertIn([c['curbNodes'][0],c['curbNodes'][1],0,0],g['edges'])
        self.assertGreater(len(c['vertices']),0);self.assertGreater(c['actualApproaches'][0]['brakingSight'],10)
        self.assertEqual(len(c['curbApproaches']),2)
        for side,path in enumerate(c['curbApproaches']):
            self.assertEqual(path[-1],g['nodes'][c['curbNodes'][side]])
        self.assertAlmostEqual(c['paintHalfWidth'],1.2)
        for lane in c['actualApproaches']:
            self.assertAlmostEqual(lane['centerAt']-lane['stopAt'],1.2,places=3)
            self.assertAlmostEqual(lane['exitAt']-lane['centerAt'],1.2,places=3)
        self.assertTrue(all(abs(p[1]-.021)<1e-6 for p in c['vertices']))
        from city.terrain.mesh import RAMP_LENGTH,ramp_rise
        import numpy as np
        self.assertEqual(len(c['curbRamps']),2)
        for slope in c['curbRamps']:
            edge=np.asarray(slope[:2]);outward=np.asarray(slope[2:4])
            self.assertAlmostEqual(slope[-1],RAMP_LENGTH/2);self.assertAlmostEqual(float(np.linalg.norm(outward)),1.)
            self.assertAlmostEqual(ramp_rise(edge,slope),0.)
            self.assertAlmostEqual(ramp_rise(edge+outward*RAMP_LENGTH,slope),1.)
        self.assertEqual(patrols[0][0],g['nodes'][c['curbNodes'][0]])
    def test_lowered_curb_needs_full_real_walk_run(self):
        from types import SimpleNamespace
        from city.traffic.layered_crossings import _curb_ramps
        profile=SimpleNamespace(cover=geo.box(-2.9,-20,2.9,20),way={'width':5.8})
        line=geo.LineString([[-3.5,0],[3.5,0]])
        good=geo.union_all([geo.box(-6,-2,-2.9,2),geo.box(2.9,-2,6,2)])
        thin=geo.union_all([geo.box(-3.9,-2,-2.9,2),geo.box(2.9,-2,3.9,2)])
        self.assertEqual(len(_curb_ramps(profile,line,good,geo.Polygon(),geo.STRtree([]))),2)
        self.assertIsNone(_curb_ramps(profile,line,thin,geo.Polygon(),geo.STRtree([])))
        self.assertIsNone(_curb_ramps(profile,line,good,geo.box(3.8,-1,5,1),geo.STRtree([])))
        self.assertIsNone(_curb_ramps(profile,line,good,geo.Polygon(),geo.STRtree([geo.box(3.9,-.3,4.2,.3)])))
    def test_never_cross_faster_or_multilane_transport(self):
        for kw in (dict(speed=18),dict(lanes=2),dict(level=1),dict(actual_speed=18)):
            with self.subTest(kw=kw),self.assertRaisesRegex(ValueError,'requires physical continuation'):
                self.fixture(**kw)
    def test_real_obstacle_blocks_crossing(self):
        with self.assertRaisesRegex(ValueError,'requires physical continuation'):
            self.fixture(obstacles=[geo.box(-5,-19,5,-11)])

if __name__=='__main__':unittest.main()
