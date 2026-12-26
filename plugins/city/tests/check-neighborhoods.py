#!/usr/bin/env python3
"""Neighborhood infill, shoreline and residential driveway invariants."""
from pathlib import Path
import sys
import math
import unittest
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.district import plan_terrain,terrain,streets
from city.neighborhoods import site_candidates,home_driveways,Site
from city.survey import Survey
from city.streets.driveways import driveway_ramps
from city.waterfront import populate,prop_outline

class UtilityLineTests(unittest.TestCase):
    def test_connections_match_ground_and_do_not_cross_streets(self):
        from city.utility_lines import cable_pair,connections,anchors
        from city.decorations import catalog
        model=catalog()['utilityPole']
        def pole(x,z,yaw=np.pi/2):
            return dict(point=[x,z],yaw=yaw,y=.13,scale=1)
        a,b,c=pole(-40,3.2),pole(-4,3.2),pole(32,3.2)
        road=geo.box(-60,-2,60,2)
        clear=dict(road=road,obstacles=geo.STRtree([]))
        self.assertTrue(cable_pair(a,b,model,**clear))
        self.assertFalse(cable_pair(a,pole(-4,3.2,math.pi),model,**clear))
        self.assertFalse(cable_pair(a,pole(-4,-3),model,**clear))
        self.assertFalse(cable_pair(a,pole(32,3.2),model,**clear))
        self.assertFalse(cable_pair(a,b,model,road=road.union(geo.box(-25,0,-18,8)),obstacles=clear['obstacles']))
        self.assertFalse(cable_pair(a,b,model,road=road,obstacles=geo.STRtree([geo.box(-30,3,-20,4)])))
        self.assertEqual(connections([(0,a),(1,b),(2,c)],model,**clear),[(0,1),(1,2)])
        from city.terrain.mesh import City
        city=City(np.array([-50,-50]),np.full((21,21),200))
        self.assertFalse(cable_pair(a,b,model,city=city,**clear))
        city.field[:]=0
        self.assertTrue(cable_pair(a,b,model,city=city,**clear))
        points=anchors([0,0,0],np.pi/2,model)
        self.assertAlmostEqual(points[0,2],.81)
        self.assertAlmostEqual(points[2,2],-.81)

    def test_world_span_uses_final_fixture_indices(self):
        import struct,tempfile
        from city.decorations import catalog
        from city.terrain.mesh import City
        from city.output import write_props
        model=catalog()['utilityPole']
        city=City(np.array([-50,-50]),np.zeros((21,21),dtype='i2'))
        props=[(1,0,0,0,0,1,0),(26,-40,.13,3.2,np.pi/2,1,model['id']),
               (26,-4,.13,3.2,np.pi/2,1,model['id'])]
        with tempfile.TemporaryDirectory() as tmp:
            write_props(Path(tmp),props,[],geo.Polygon(),[],city,cable_context=dict(
                records=catalog(),road=geo.box(-60,-2,60,2),buildings=[],rail=[]))
            raw=(Path(tmp)/'world.bin').read_bytes()
            self.assertEqual(struct.unpack_from('<4sII',raw),(b'VIL7',0,3))
            self.assertEqual(struct.unpack_from('<IHHII',raw,12+25*3),(0,0,1,1,2))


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

    def test_infill_reserves_actual_surface_transport(self):
        frame=geo.box(-1000,-1000,1000,1000)
        axis=geo.LineString([(-450,-700),(450,-700)])
        tags=dict(name='Local',width='8',sidewalks=[2,2])
        road=axis.buffer(4,cap_style='flat')
        walk=axis.buffer(6,cap_style='flat').difference(road)
        plan=dict(seed=42,autoDistricts={
            'rich':dict(bounds=[-500,-696,500,-580],mix={'villa':1},streets=['Local'])})
        args=(plan,[(axis,tags)],road,walk,geo.Polygon(),frame)
        before,_=site_candidates(*args)
        self.assertGreater(len(before),10)
        # A deck overhead, independent of the public street underneath.
        deck=before[3].shape.buffer(.1)
        after,counts=site_candidates(*args,transport_lots=deck)
        self.assertGreater(counts['rich']['transport'],0)
        self.assertTrue(all(deck.disjoint(site.shape) for site in after))
        # Lots before the blocked candidate retain geometry and identity.
        self.assertEqual([x.shape.wkb for x in before[:3]],
                         [x.shape.wkb for x in after[:3]])

    def test_public_pavilion_is_an_actual_path_address(self):
        from city.district import buildings
        from copy import deepcopy
        base=dict(seed=42,metro={'road':'Ocean'},urbanDesign={'addresses':True},
                  roads=[{'name':'Ocean','profile':'local','points':[[0,-100],[0,100]]}],
                  profiles={'local':{'width':8,'lanes':2,'speed':30,'sidewalks':[2,2]}},
                  paths=[{'width':4,'points':[[20,-100],[20,100]]}],
                  autoDistricts={'market':{'bounds':[8,-95,40,95],'mix':{'retail':1},'streets':[]}},
                  buildings=[{'box':[-18,-20,-7,0],'floors':1,'use':'retail'}])
        def bake(plan):
            survey=Survey();lines,road,walk,*_=streets(plan,survey)
            buildings(plan,survey,lines,road,walk)
            return survey
        original=bake(base)
        plan=deepcopy(base)
        plan['publicPavilions']=[{'box':[10,-9,17,7],'district':'market','business':'sports','roof':'flat'}]
        result=bake(plan)
        self.assertEqual(len(result.footprints.geometries),2)
        self.assertTrue(original.footprints.geometries[0].equals(result.footprints.geometries[0]))
        self.assertEqual(original.uses[0][1],result.uses[0][1])
        self.assertEqual(result.uses[-1][1],{'shop':'sports'})
        # The retail entrance addresses the real footway at X=18+, not the
        # road sidewalk near X=6, despite both being possible nearby surfaces.
        self.assertAlmostEqual(result.addresses[-1].point.x,17)
        rejected=deepcopy(plan);rejected['publicPavilions'][0]['box']=[28,-9,35,7]
        with self.assertRaises(ValueError):bake(rejected)
        rejected=deepcopy(plan);rejected['urbanDesign']={}
        with self.assertRaises(ValueError):bake(rejected)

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
            # Read the actual runtime stream independently of the JPEG reference.
            import struct
            data = (Path(d)/'radar.bin').read_bytes()
            self.assertEqual(data[:4], b'HCP1')
            cursor = 4
            layers = []
            while cursor < len(data):
                rgb, length = struct.unpack_from('<II', data, cursor)
                cursor += 8
                end = cursor + length
                rings = []
                while cursor < end:
                    count, = struct.unpack_from('<I', data, cursor)
                    cursor += 4
                    points = np.frombuffer(data, '<u2', 2*count, cursor).reshape(-1, 2)
                    rings.append(geo.LinearRing(points * (2000 / 65535) - 1000))
                    cursor += 4 * count
                self.assertEqual(cursor, end)
                layers.append((rgb, rings))
            self.assertEqual([rgb for rgb, _ in layers], [0xd7d4be, 0x88a68a, 0xffffff])
            outer, hole = layers[-1][1]
            self.assertNotEqual(outer.is_ccw, hole.is_ccw)
            painted = geo.Polygon(outer, [hole])
            self.assertLess(painted.hausdorff_distance(road), .025)
            self.assertFalse(painted.covers(geo.Point(0, 0)))
            self.assertTrue(painted.covers(geo.Point(120, 0)))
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
