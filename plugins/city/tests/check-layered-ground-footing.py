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

if __name__=='__main__':unittest.main()
