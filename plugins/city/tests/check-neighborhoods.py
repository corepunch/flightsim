#!/usr/bin/env python3
"""Neighborhood infill, shoreline and residential driveway invariants."""
from pathlib import Path
import sys
import unittest
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.district import plan_terrain,terrain,streets
from city.neighborhoods import site_candidates,home_driveways,Site
from city.survey import Survey
from city.streets.driveways import driveway_ramps
from city.waterfront import populate,prop_outline

class NeighborhoodTests(unittest.TestCase):
    def test_infill_has_distinct_scales_and_no_overlap(self):
        frame=geo.box(-1000,-1000,1000,1000)
        axis=geo.LineString([(-450,-700),(450,-700)])
        tags=dict(name='Local',width='8',sidewalks=[2,2])
        road=axis.buffer(4,cap_style='flat'); walk=axis.buffer(6,cap_style='flat').difference(road)
        reserve=geo.box(-50,-698,50,-655)
        plan=dict(seed=42,autoDistricts={
            'rich':dict(bounds=[-500,-696,0,-580],mix={'villa':1},streets=['Local']),
            'poor':dict(bounds=[0,-696,500,-580],mix={'shack':1},streets=['Local'])})
        rows,counts=site_candidates(plan,[(axis,tags)],road,walk,reserve,frame)
        self.assertGreater(counts['rich']['villa'],3); self.assertGreater(counts['poor']['shack'],5)
        self.assertGreater(np.mean([s.shape.area for s in rows if s.use=='villa']),3*np.mean([s.shape.area for s in rows if s.use=='shack']))
        polys=[s.shape for s in rows]; tree=geo.STRtree(polys)
        a,b=tree.query(polys,predicate='intersects');self.assertFalse(any(i!=j for i,j in zip(a,b)))
        self.assertTrue(all(road.disjoint(s.shape) and walk.disjoint(s.shape) and reserve.disjoint(s.shape) and s.shape.exterior.is_ccw for s in rows))
        repeat,_=site_candidates(plan,[(axis,tags)],road,walk,reserve,frame)
        self.assertEqual([s.shape.wkb for s in rows],[s.shape.wkb for s in repeat])

    def test_legacy_height_patch_is_bit_identical(self):
        legacy=[[0,1.3,3],[2,2,6],[1,0,3]]
        actual=plan_terrain(dict(sizeMeters=2000,heights=[[0,0],[0,0]],heightPatches=[dict(center=[0,0],sizeMeters=1000,heights=legacy)]))
        self.assertEqual(actual.field.shape,(401,401))
        np.testing.assert_array_equal(actual.field[100:301,100:301],terrain(legacy).field)
        self.assertEqual(actual.field[0,0],0)

    def test_culdesac_contains_turning_head_and_sidewalk(self):
        s=Survey(2000);p=dict(profiles={'lane':dict(width=6,lanes=2,speed=20,sidewalks=[2,2])},roads=[dict(name='Court',profile='lane',points=[[550,0],[650,0]],culdesac=9)],metro=dict(road='Court'))
        _,road,walk,*_=streets(p,s)
        self.assertTrue(road.covers(geo.Point(650,0).buffer(8.9)))
        self.assertTrue(walk.covers(geo.Point(650,0).buffer(10.8).difference(geo.Point(650,0).buffer(9.1)).intersection(geo.box(650,-20,670,20))))

    def test_private_driveway_cuts_curb_and_avoids_entry(self):
        s=Survey(2000);road=geo.box(500,-5,650,5); walk=geo.box(500,5,650,8)
        house=geo.Polygon([(545,18),(565,18),(565,33),(545,33)])
        s.set_buildings([(house,dict(building='villa'))]);s.infill_sites=[Site(house,'villa',1,'hipped',3.3,'Rich',house.buffer(4))]
        s.entrance_paths=[geo.box(554,8,556,18)]
        for seed in range(5):
            s.ways=[];pads=home_driveways(s,road,walk,[],seed)
            if pads:break
        self.assertEqual(len(pads),1);self.assertFalse(pads[0].intersects(s.entrance_paths[0]))
        self.assertTrue(driveway_ramps(road,walk,s));self.assertGreater(pads[0].difference(walk).area,17)

    def test_beach_groups_and_piers_match_land_water(self):
        s=Survey(2000);s.cover=[(geo.box(865,-100,927,100),'sand'),(geo.box(927,-100,1000,100),'water')]
        road=geo.box(820,-100,833,100);walk=geo.box(840,-100,865,100).union(geo.box(865,-2,921,2))
        plan=dict(seed=123,waterfront=dict(beachGroups=[[890,30]],picnicGroups=[[877,-30]],lifeguardPoints=[[918,60]],piers=[dict(kind='launchPier',point=[932,0],yaw=np.pi/2,scale=1,deckLevel=.13)]))
        props,stats=populate(plan,s,road,walk,[],[]);self.assertEqual(stats['parasol'],1);self.assertEqual(stats['launchPier'],1)
        self.assertGreaterEqual(len(props),5)
        for p in props:
            if p['kind']!='launchPier':self.assertTrue(s.cover[0][0].covers(prop_outline(p)))

    def test_working_port_contains_physical_container_bays(self):
        s=Survey(2000);yard=geo.box(850,600,950,740); s.cover=[(yard,'yard')]
        plan=dict(seed=388,waterfront=dict(cargoYards=[[850,600,950,740]]))
        props,stats=populate(plan,s,geo.box(825,595,840,745),geo.box(840,595,845,745),[],[])
        self.assertEqual(stats['gantry'],1);self.assertGreater(stats['container'],20)
        bases={tuple(p['point']):p for p in props if p['kind']=='container' and 'deckLevel' not in p}
        tiers=[p for p in props if p['kind']=='container' and 'deckLevel' in p]
        self.assertTrue(tiers)
        for p in tiers:
            self.assertIn(tuple(p['point']),bases);self.assertEqual(p['variant'],bases[tuple(p['point'])]['variant'])
            self.assertIn(p['deckLevel'],(2.59,5.18))
        ground=[prop_outline(p) for p in props if 'deckLevel' not in p]
        self.assertTrue(all(yard.covers(p) for p in ground))
        tree=geo.STRtree(ground);a,b=tree.query(ground,predicate='intersects')
        self.assertTrue(all(i==j for i,j in zip(a,b)))

    def test_radar_ring_does_not_erase_park_inside_block(self):
        from tempfile import TemporaryDirectory
        from PIL import Image
        from city.output import chart
        grass=geo.box(-100,-100,100,100)
        road=geo.box(-130,-130,130,130).difference(geo.box(-110,-110,110,110))
        with TemporaryDirectory() as d:
            chart(Path(d),[road],[],[(grass,'grass')],[],green=[grass],frame=geo.box(-1000,-1000,1000,1000))
            with Image.open(Path(d)/'radar.jpg') as img:
                a=img.getpixel((512,512));self.assertGreater(a[1],a[0]+15)

    def test_fixture_audit_reads_real_variant_and_shelter_records(self):
        import struct
        from tempfile import TemporaryDirectory
        from audit_fixtures import audit
        with TemporaryDirectory() as d:
            path=Path(d)/'world.bin'
            headers=struct.pack('<4sII',b'VIL6',0,3)
            decoration=struct.pack('<I5fB',26,740,0,-720,.4,1,7)
            shelter=struct.pack('<I7f',12,740,.13,-721,0,1,4,2)
            hydrant=struct.pack('<I5fB',3,740,.13,-722,0,1,0)
            path.write_bytes(headers+decoration+shelter+hydrant+struct.pack('<IH',0,0))
            plan=dict(autoDistricts={'Hills':dict(bounds=[600,-900,800,-600])})
            result=audit(path,plan,dict(models=[dict(id=7,name='estateGate')]))
            self.assertEqual(result['byDistrict']['Hills'],{'estateGate':1,'hydrant':1,'shelter':1})
            self.assertAlmostEqual(result['placements'][0]['yaw'],.4,places=4)

if __name__=='__main__':unittest.main()
