#!/usr/bin/env python3
"""Focused procedural freight-yard contracts; no full city cook required."""
from pathlib import Path
import sys
from types import SimpleNamespace
import unittest
import numpy as np
import shapely as geo

TOOLS=Path(__file__).resolve().parents[1]/'tools'
if TOOLS.is_dir():sys.path.insert(0,str(TOOLS))
from city.survey import Survey
from city.industrial_yards import prepare,furnish,attach_surfaces,container_door_access,ACCESS
from city.streets.driveways import driveway_ramps,service_lanes
from city.decorations import prop_outline,catalog

class YardTests(unittest.TestCase):
    def fixture(self):
        survey=Survey(200);survey.set_buildings([(geo.box(25,18,42,45),dict(building='industrial'))]);survey.public_parks=[]
        survey.transport=SimpleNamespace(ground_reserve=geo.Polygon())
        survey.private_driveways=[];survey.entrance_paths=[];survey.waterfront_props=[];survey.decorations=[]
        road=geo.box(-100,-7.5,100,7.5);walk=geo.box(-100,7.5,100,9.5)
        plan=dict(seed=37,roads=[dict(name='Wharf',profile='freight',points=[[-100,0],[100,0]])],profiles={'freight':dict(width=15)},
                  autoDistricts={'West Port':dict(bounds=[-90,10,90,90])},
                  industrialYards=[dict(id='warehouse',kind='container',district='West Port',street='Wharf',points=[[-26,14],[26,14],[26,76],[-26,76]],access=[[0,7],[0,19]])])
        # Put the shed beside but not inside the new compound.
        survey.set_buildings([(geo.box(30,18,48,45),dict(building='industrial'))])
        city=SimpleNamespace(elevation=lambda at:0.)
        return plan,survey,road,walk,city

    def test_legacy_noop(self):
        p,s,r,w,c=self.fixture();del p['industrialYards']
        self.assertEqual(prepare(p,s,r,w,[],c),[])
        self.assertEqual(s.cover,[]);self.assertEqual(s.ways,[])
        self.assertEqual(furnish(p,s,r,w,[],[],geo.Polygon(),c,[]),([],[],[],{}))

    def test_working_compound_actual_props_and_entrance(self):
        p,s,r,w,c=self.fixture();ys=prepare(p,s,r,w,[],c);self.assertEqual(len(ys),1);y=ys[0]
        self.assertEqual(s.cover,[]);self.assertEqual(s.private_driveways,[])
        slabs=attach_surfaces(s,r,w,geo.Polygon(),ys);self.assertAlmostEqual(slabs.area,12.8)
        self.assertEqual(s.cover,[(y.area,'yard')]);self.assertEqual(len(s.private_driveways),1)
        lanes=list(service_lanes(s));self.assertEqual(len(lanes),1);self.assertAlmostEqual(lanes[0][1]*2,ACCESS)
        ramps=driveway_ramps(r,w,s);self.assertEqual(len(ramps),2)
        self.assertTrue(all(abs(a[4]*2-ACCESS)<1e-6 for a in ramps))
        a,b,paint,stats=furnish(p,s,r,w,[],[],geo.Polygon(),c,ys)
        self.assertEqual(len(a),8);self.assertGreater(len(b),12);self.assertGreaterEqual(len(paint),2)
        self.assertEqual(stats['warehouse']['models']['upper'],2)
        ground=[q for q in a+b if 'deckLevel' not in q];hulls=[prop_outline(q,catalog()) for q in ground]
        self.assertTrue(all(y.area.covers(h) and h.disjoint(y.clear) and h.disjoint(y.lane.buffer(ACCESS/2)) for h in hulls))
        for i,h in enumerate(hulls):self.assertTrue(all(h.disjoint(other) for other in hulls[i+1:]))
        for q in a:
            if 'deckLevel' in q:
                self.assertAlmostEqual(q['deckLevel'],2.59)
                self.assertEqual(len([v for v in a if 'deckLevel' not in v and v['point']==q['point'] and v['variant']==q['variant'] and v['yaw']==q['yaw']]),1)
        self.assertTrue(all(y.area.covers(q) and q.disjoint(y.clear) for q,k in paint))
        self.assertEqual((a,b,stats),tuple(x for i,x in enumerate(furnish(p,s,r,w,[],[],geo.Polygon(),c,ys)) if i!=2))

    def test_perimeter_complete_storage_groups_preserve_old_layout(self):
        p,s,r,w,c=self.fixture();ys=prepare(p,s,r,w,[],c);y=ys[0]
        attach_surfaces(s,r,w,geo.Polygon(),ys)
        a,b,paint,stats=furnish(p,s,r,w,[],[],geo.Polygon(),c,ys)
        p['urbanDesign']={'industrialPerimeterStorage':True}
        aa,bb,new_paint,after=furnish(p,s,r,w,[],[],geo.Polygon(),c,ys)
        self.assertEqual(aa[:len(a)],a);self.assertEqual(bb[:len(b)],b)
        self.assertEqual(new_paint,paint)
        self.assertGreaterEqual(after[y.key]['perimeterGroups'],2)
        new=aa[len(a):]+bb[len(b):]
        self.assertEqual(len(new),3*after[y.key]['perimeterGroups'])
        self.assertEqual(sum(after[y.key]['perimeterModels'].values()),len(new))
        maneuver=y.clear.buffer(2.35).union(y.lane.buffer(ACCESS/2+2.35,cap_style='flat'))
        old=[prop_outline(q,catalog()) for q in a+b if 'deckLevel' not in q]
        access=[container_door_access(q) for q in a if q['kind']=='container' and 'deckLevel' not in q]
        for q in new:
            h=prop_outline(q,catalog());safe=h.buffer(.21,quad_segs=2)
            self.assertTrue(y.area.covers(safe) and safe.disjoint(maneuver) and safe.disjoint(r) and safe.disjoint(w))
            self.assertTrue(all(safe.disjoint(g) for g,_ in paint))
            self.assertTrue(all(safe.disjoint(g) for g in access))
            self.assertTrue(all(safe.disjoint(g) for g in old));old.append(h)
        for q in new:
            if q['kind']!='container':continue
            from math import cos,sin
            at=np.asarray(q['point']);yaw=q['yaw'];f=np.array([sin(yaw),cos(yaw)]);rr=np.array([cos(yaw),-sin(yaw)])
            door=geo.Polygon([at+f*z+rr*x for x,z in ((-1.25,3.04),(1.25,3.04),(1.25,5.25),(-1.25,5.25))])
            self.assertTrue(y.area.covers(door))
            self.assertTrue(all(door.disjoint(prop_outline(other,catalog())) for other in aa+bb if other is not q))
        self.assertEqual((aa,bb,new_paint,after),furnish(p,s,r,w,[],[],geo.Polygon(),c,ys))

    def test_invalid_access(self):
        p,s,r,w,c=self.fixture();p['industrialYards'][0]['access']=[[6,7],[6,19]]
        with self.assertRaisesRegex(ValueError,'driveway'):prepare(p,s,r,w,[],c)

    def test_heavy_yard_on_narrow_road(self):
        p,s,r,w,c=self.fixture();p['profiles']['freight']['width']=7
        with self.assertRaisesRegex(ValueError,'Road too narrow'):prepare(p,s,r,w,[],c)

    def test_existing_lawn_conflicts(self):
        p,s,r,w,c=self.fixture();ys=prepare(p,s,r,w,[],c)
        with self.assertRaisesRegex(ValueError,'conflicts with existing lawn'):attach_surfaces(s,r,w,geo.box(-7,16,7,30),ys)

    def test_authored_parked_anchor_conflict(self):
        p,s,r,w,c=self.fixture();p['missionAnchors']={'parked':{'fixed':{'position':[3,35]}}}
        with self.assertRaisesRegex(ValueError,'conflicts'):prepare(p,s,r,w,[],c)

    def test_existing_shed_conflict(self):
        p,s,r,w,c=self.fixture();s.set_buildings([(geo.box(8,18,42,45),dict(building='industrial'))])
        with self.assertRaisesRegex(ValueError,'conflicts'):prepare(p,s,r,w,[],c)

    def test_protected_park_conflict(self):
        p,s,r,w,c=self.fixture();s.public_parks=[geo.box(23,20,60,55)]
        with self.assertRaisesRegex(ValueError,'conflicts'):prepare(p,s,r,w,[],c)

    def test_steep_pad_rejected(self):
        p,s,r,w,c=self.fixture();c.elevation=lambda at:at[1]/10.
        with self.assertRaisesRegex(ValueError,'gradient'):prepare(p,s,r,w,[],c)

    def test_existing_fixture_on_access_fails(self):
        p,s,r,w,c=self.fixture();ys=prepare(p,s,r,w,[],c)
        s.decorations.append(dict(kind='decoration',model='dockForklift',point=[0,25],yaw=0,scale=1))
        with self.assertRaisesRegex(ValueError,'blocks.*access'):furnish(p,s,r,w,[],[],geo.Polygon(),c,ys)

if __name__=='__main__':unittest.main()
