#!/usr/bin/env python3
"""Material-only industrial hardstands and existing photograph detail stamps."""
import sys,unittest
from pathlib import Path
from types import SimpleNamespace
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.survey import Survey
from city.industrial_yards import prepare,furnish,attach_surfaces,ACCESS,container_door_access
from city.decorations import prop_outline,catalog
from city.terrain.mesh import City,ROAD,WALK,STRIPE,GROUND_CONCRETE
from city.terrain.finishes import LOT_ASPHALT
from city.yard_finishes import ground_policy,append_marks,YARD_WHITE,YARD_YELLOW,YARD_DUST,YARD_REPAIR,planar
from city.streets.network import Road
from city.streets.wear import RoadWear

class YardFinishes(unittest.TestCase):
    def fixture(self):
        survey=Survey(200);survey.set_buildings([(geo.box(30,18,48,45),dict(building='industrial'))]);survey.public_parks=[]
        survey.transport=SimpleNamespace(ground_reserve=geo.Polygon())
        survey.private_driveways=[];survey.entrance_paths=[];survey.waterfront_props=[];survey.decorations=[]
        road=geo.box(-100,-7.5,100,7.5);walk=geo.box(-100,7.5,100,9.5)
        plan=dict(seed=37,roads=[dict(name='Wharf',profile='freight',points=[[-100,0],[100,0]])],profiles={'freight':dict(width=15)},
                  autoDistricts={'West Port':dict(bounds=[-90,10,90,90])},
                  industrialYards=[dict(id='warehouse',kind='container',district='West Port',street='Wharf',points=[[-26,14],[26,14],[26,76],[-26,76]],access=[[0,7],[0,19]])],
                  urbanDesign={'industrialPerimeterStorage':True})
        city=City(np.array([-100,-100]),np.zeros((41,41),dtype=np.int16))
        yards=prepare(plan,survey,road,walk,[],city)
        attach_surfaces(survey,road,walk,geo.Polygon(),yards)
        cargo,decor,paint,_=furnish(plan,survey,road,walk,[],[],geo.Polygon(),city,yards)
        other=geo.box(60,14,80,40)
        patches=[(road,ROAD),(walk,WALK),(yards[0].area,LOT_ASPHALT),(other,LOT_ASPHALT),*paint]
        return plan,yards,cargo,decor,paint,patches,road,walk,city

    def test_partition_and_real_markings(self):
        p,ys,c,d,old,patch,r,w,city=self.fixture();y=ys[0]
        before=list(patch);after,marks,report,_=ground_policy(p,ys,c,d,old,patch,r,w,city)
        self.assertEqual(patch,before);self.assertEqual(after[:2],patch[:2])
        self.assertTrue(any(g.equals(patch[3][0]) and k==LOT_ASPHALT for g,k in after))
        existing=geo.union_all([g for g,k in patch if k==LOT_ASPHALT])
        asphalt=geo.union_all([g for g,k in after if k==LOT_ASPHALT])
        slab=geo.union_all([g for g,k in after if k==GROUND_CONCRETE])
        self.assertTrue(existing.equals(asphalt.union(slab)))
        self.assertLess(asphalt.intersection(slab).area,1e-8)
        self.assertTrue(y.area.covers(slab));self.assertTrue(slab.disjoint(r.union(w)))
        self.assertGreater(report[y.key]['concreteArea'],100)
        self.assertGreater(report[y.key]['yellowMarks'],0);self.assertGreater(report[y.key]['whiteMarks'],0)
        self.assertEqual([g.wkb for g,k in patch if k==STRIPE],[g.wkb for g,k in after if k==STRIPE])
        hulls=[prop_outline(q,catalog()) for q in c+d if 'deckLevel' not in q]
        doors=[container_door_access(q) for q in c if q['kind']=='container' and 'deckLevel' not in q]
        reserve=y.clear.buffer(.8).union(y.lane.buffer(ACCESS/2,cap_style='flat').buffer(.8))
        previous=[]
        for kind,center,normal,direction,hwidth,hlength in marks:
            shape=geo.Polygon(center+np.array([[-1,-1],[1,-1],[1,1],[-1,1]])@np.stack([normal*hwidth,direction*hlength]))
            self.assertTrue(y.area.covers(shape) and shape.disjoint(reserve) and shape.disjoint(r.union(w)))
            self.assertTrue(all(shape.disjoint(h) for h in doors))
            self.assertTrue(all(shape.disjoint(h) for h,_ in old))
            if kind!=YARD_DUST:self.assertTrue(all(shape.disjoint(h) for h in hulls))
            if kind==YARD_REPAIR:self.assertTrue(asphalt.covers(shape))
            self.assertTrue(all(shape.disjoint(h) for h in previous));previous.append(shape)
        self.assertGreater(len(marks),20)

    def test_nonplanar_cells_keep_original_support(self):
        p,ys,c,d,old,patch,r,w,city=self.fixture()
        z,x=np.indices(city.field.shape);city.field=((x*z)%2).astype(np.int16)
        self.assertFalse(planar(city,ys[0].area))
        after,marks,report,_=ground_policy(p,ys,c,d,old,patch,r,w,city)
        self.assertEqual(after,patch)
        self.assertEqual(report['warehouse']['concreteArea'],0)
        self.assertGreater(report['warehouse']['nonPlanarHardstandsDeferred'],0)
        self.assertGreater(report['warehouse']['yellowMarks'],0) # optical decals use old mesh

    def test_append_scoped_marks_preserve_road_detail(self):
        p,ys,c,d,old,patch,r,w,city=self.fixture()
        _,marks,_,_=ground_policy(p,ys,c,d,old,patch,r,w,city)
        road=Road(geo.LineString([[-100,0],[100,0]]),'residential',dict(highway='residential',name='Wharf'),12,8,surveyed=8)
        wear=RoadWear([road]);n=len(wear.stamps)
        originals=[(a.wkb,k,c.tobytes(),uv.tobytes()) for a,k,c,uv in wear.stamps]
        append_marks(wear,marks)
        self.assertEqual(originals,[(a.wkb,k,c.tobytes(),uv.tobytes()) for a,k,c,uv in wear.stamps[:n]])
        self.assertEqual(len(wear.index.geometries),len(wear.stamps))
        self.assertTrue(all(k in (YARD_REPAIR,YARD_DUST,YARD_WHITE,YARD_YELLOW) for _,k,*_ in wear.stamps[n:]))
    def test_repeat_deterministic(self):
        p,ys,c,d,old,patch,r,w,city=self.fixture()
        def signature():
            pp,marks,report,_=ground_policy(p,ys,c,d,old,patch,r,w,city)
            return [(g.wkb,k) for g,k in pp],[(k,c.tobytes(),n.tobytes(),a.tobytes(),w,h) for k,c,n,a,w,h in marks],report
        self.assertEqual(signature(),signature())

if __name__=='__main__':unittest.main()
