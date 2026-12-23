#!/usr/bin/env python3
"""Deterministic urban design regressions, without renderer or screenshots."""
from pathlib import Path
import sys
import unittest
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.buildings.access import choose_entry
from city.buildings.parcels import street_corner
from city.buildings.roofs import roof
from city.buildings.architecture import Elevation, Style, street_plan
from types import SimpleNamespace
import struct
from city.district import buildings, streets, terrain, box
from city.buildings.garages import Bay, authored_service_lanes, garage_bays
from city.streets.driveways import driveway_ramps
from city.streets.pavement import park_plazas, terminal_walks
from city.survey import Survey
from city.traffic.population import patrol_slots, parking_required, parking_slots
from city.traffic.parking import occupied_parking
from city.terrain.mesh import ramp_rise

class UrbanDesign(unittest.TestCase):
    def test_address_cannot_face_a_party_wall(self):
        building=geo.box(0,10,12,24)
        neighbour=geo.box(0,5,12,10)
        road=geo.box(-30,-6,30,0)
        walk=geo.box(-30,0,30,5)
        entry=choose_entry(building,walk,neighbour,road)
        self.assertIsNotNone(entry)
        self.assertFalse(entry.point.y==10)
        self.assertLess(neighbour.intersection(entry.path).area,1e-6)
        self.assertLess(road.intersection(entry.path).area,1e-6)
        self.assertTrue(entry.path.intersects(walk))

    def test_setback_entrance_gets_direct_paved_connection(self):
        shape=geo.box(0,13,16,30)
        road=geo.box(-30,-6,30,0)
        walk=geo.box(-30,0,30,5)
        entry=choose_entry(shape,walk,geo.Polygon(),road)
        self.assertEqual(entry.point.y,13)
        self.assertAlmostEqual(entry.path.area,8*1.8)
        self.assertTrue(entry.path.intersects(walk))

    def test_corner_variants_are_stable_and_only_remove_land(self):
        road=geo.union_all([geo.box(-50,-6,50,6),geo.box(-6,-50,6,50)])
        walk=road.buffer(4,join_style='mitre').difference(road)
        shape=geo.box(10,10,34,32)
        variants=set()
        for seed in range(30):
            adapted,plaza,k=street_corner(shape,road,walk,seed)
            self.assertTrue(adapted.is_valid)
            self.assertTrue(shape.buffer(1e-8).covers(adapted))
            self.assertAlmostEqual(adapted.area+plaza.area,shape.area,places=6)
            self.assertAlmostEqual(adapted.intersection(walk).area,0)
            self.assertTrue(adapted.equals(street_corner(shape,road,walk,seed)[0]))
            variants.add(k[0] if k else 'square')
            self.assertTrue(adapted.covers(geo.Point(33,31)))
        self.assertEqual(variants,{'square','bevel','round'})
        inland=geo.box(16,16,34,32)
        self.assertTrue(street_corner(inland,road,walk,2)[0].equals(inland))

    def test_concave_hip_roof_keeps_attic(self):
        p=geo.Polygon([(0,0),(20,0),(20,5),(5,5),(5,20),(0,20)])
        mesh=roof(p,{'roof:shape':'hipped','roof:height':2.4},3.45)
        self.assertTrue(len(mesh))
        self.assertAlmostEqual(float(mesh[:,:,1].max()),2.4)
        area=sum(geo.Polygon(tri[:,[0,2]]).area for tri in mesh)
        self.assertAlmostEqual(area,p.area,places=5)

    def test_business_garage_has_real_curb_ramp(self):
        road=geo.box(-50,-6,50,6); walk=geo.box(-50,6,50,11)
        street=geo.LineString([(-50,0),(50,0)])
        shape=geo.box(0,11,26,38)
        survey=Survey(); survey.set_buildings([(shape,{'building':'office','height':14})])
        survey.doors=geo.STRtree([geo.Point(13,11)])
        city=terrain([[0,0],[0,0]])
        # Locate a seed whose independent per-property choice adds the door.
        for seed in range(100):
            bays=authored_service_lanes(survey,[(shape,14,0)],road,walk,street,city,seed)
            if bays: break
        self.assertEqual(len(bays),1)
        b=bays[0]; self.assertTrue(shape.buffer(.01).covers(b.footprint(front=.2)))
        self.assertGreater(geo.Point(b.center).distance(survey.doors.geometries[0]),4.5)
        ramps=driveway_ramps(road,walk,survey)
        self.assertEqual(len(ramps),1)
        self.assertGreaterEqual(ramps[0][-1],Bay.width/2)
        self.assertAlmostEqual(ramp_rise(np.array(ramps[0][:2]),ramps[0]),0)

    def test_incremental_business_garages_match_full_service_way_replay(self):
        road=geo.box(-995,590,995,600); walk=geo.box(-995,600,995,605)
        line=geo.LineString([(-995,595),(995,595)])
        shapes=[geo.box(x,605,x+30,631) for x in range(-950,951,95)]
        volumes=[(shape,14,0) for shape in shapes]
        def generate():
            survey=Survey(2000)
            survey.set_buildings([(shape,{'building':'office','height':14}) for shape in shapes])
            survey.doors=geo.STRtree([geo.Point(p.centroid.x,605) for p in shapes])
            # This reserved bay must retain its priority and access restriction.
            x=shapes[0].centroid.x+7
            survey.uses=[(geo.Point(x,605),{'amenity':'parking_entrance','access':'private'})]
            survey.ways=[(None,geo.LineString([(x,595),(x,605)]),{'highway':'service'})]
            bays=authored_service_lanes(survey,volumes,road,walk,line,terrain([[0,0],[0,0]],2000),3)
            full=garage_bays(survey,road,walk,volumes)
            self.assertGreater(len(bays),3)
            self.assertEqual(bays[0].access,'private')
            self.assertEqual([b.layout() for b in bays],[b.layout() for b in full])
            return [b.layout() for b in bays]
        self.assertEqual(generate(),generate())

    def test_garage_rejects_opposing_wall_inside_turning_envelope(self):
        road=geo.box(-50,-3.5,50,3.5); walk=geo.box(-50,3.5,50,5.5)
        street=geo.LineString([(-50,0),(50,0)])
        shape=geo.box(0,5.5,26,32)
        opposite=geo.box(-10,-32,36,-5.5)
        s=Survey(); s.set_buildings([(shape,{'building':'office','height':14}),
                                    (opposite,{'building':'apartments','height':14})])
        s.doors=geo.STRtree([geo.Point(13,5.5)])
        city=terrain([[0,0],[0,0]])
        for seed in range(10):
            self.assertFalse(authored_service_lanes(s,[(shape,14,0),(opposite,14,0)],road,walk,street,city,seed))

    def test_mission_car_is_reserved_before_random_occupancy(self):
        rows=[([float(i*10),0.,0.],'cayo' if i==9 else 'sedan','Main',geo.Point(i*10,0).buffer(.4)) for i in range(12)]
        anchors={'2':dict(position=[90,0],model='cayo')}
        required=parking_required(rows,anchors)
        self.assertEqual(required,{9})
        selected=parking_slots(occupied_parking(rows,0,required=required),anchors)
        self.assertEqual(selected[0],rows[0]); self.assertEqual(selected[2],rows[9])

    def test_address_use_controls_door_width(self):
        ground=SimpleNamespace(height=lambda point,recess:0.)
        plans=[]
        for seed in range(10):
            p=Elevation(np.array([0.,0.]),np.array([1.,0.]),16,-1,0,12,4,Style.TENEMENT,seed,False,(8.,),2,geo.box(0,0,16,20))
            p.door_tags={8.:dict(entrance='main',address_use='apartments')}
            data=street_plan(p,ground)
            l,r,sill,kind,*_=struct.unpack_from('<fffBBBB',data,20)
            self.assertGreaterEqual(r-l,1.05)
            self.assertLessEqual(r-l,1.7)
            plans.append((round(r-l,2),kind))
        self.assertGreater(len(set(plans)),3)

    def test_crosswalk_signals_only_at_major_intersections(self):
        s=Survey()
        plan=dict(urbanDesign=dict(roads=True),profiles={
            'major':dict(width=16,lanes=4,speed=40,sidewalks=[4,4]),
            'minor':dict(width=8,lanes=2,speed=25,sidewalks=[3,3])},
            roads=[dict(name='Major',profile='major',points=[[-120,0],[120,0]]),
                   dict(name='Minor',profile='minor',points=[[0,-120],[0,120]]),
                   dict(name='Side',profile='minor',points=[[-120,65],[120,65]])],
            metro=dict(road='Major'))
        _,road,walk,*_=streets(plan,s)
        controls=[(g,t['crossing']) for _,g,t in s.ways if t.get('footway')=='crossing']
        self.assertTrue(any(kind=='traffic_signals' for _,kind in controls))
        self.assertTrue(any(kind=='uncontrolled' for _,kind in controls))
        for g,_ in controls:
            self.assertTrue(all(walk.distance(geo.Point(p))<.06 for p in g.coords))

    def test_mission_patrol_slots_survive_new_generated_routes(self):
        rows=[[[0,0],[1,0],[2,0],[1,0]],[[20,0],[21,0],[22,0],[21,0]],[[2,20],[1,20],[0,20],[1,20]]]
        result=patrol_slots(rows,{'1':[[0,0],[2,0]],'0':[[0,20],[2,20]]})
        self.assertEqual(result[0][0],[0,20])
        self.assertEqual(result[1],rows[0]); self.assertEqual(result[2],rows[1])
        with self.assertRaisesRegex(ValueError,'No clear patrol'):
            patrol_slots(rows,{'0':[[80,80],[82,80]]})

    def test_blind_residential_end_connects_both_walks(self):
        line=geo.LineString([(-500,0),(20,0)])
        road=line.buffer(4,cap_style='flat')
        walk=line.buffer(7,cap_style='flat').difference(road)
        candidates=[(line,dict(width='8',sidewalks=[3,3]))]
        cap=terminal_walks(candidates,road,walk,[])
        self.assertTrue(cap.covers(geo.Point(21,0)))
        self.assertTrue(cap.intersects(walk))
        self.assertAlmostEqual(cap.intersection(road).area,0)
        self.assertTrue(terminal_walks(candidates,road,walk,[geo.box(20,-3,27,3)]).is_empty)

    def test_park_center_has_a_path_and_furniture(self):
        park=geo.box(-25,-20,25,20)
        path=geo.LineString([(-30,0),(30,0)])
        s=Survey(); s.paths=[(path,3)]
        walk=path.buffer(1.5)
        plaza=park_plazas(s,[park],geo.Polygon(),walk,[],[])
        self.assertFalse(plaza.is_empty)
        self.assertTrue(plaza.intersects(walk))
        self.assertTrue(park.covers(plaza))
        self.assertTrue(any(t.get('amenity')=='bench' for _,t in s.uses))
        self.assertTrue(all(walk.distance(p)>1.1 for p,t in s.uses if t.get('amenity')=='bench'))

if __name__=='__main__': unittest.main()
