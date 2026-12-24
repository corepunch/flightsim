"""Small offline geometry checks for authored districts."""
from pathlib import Path
import json
import random
import struct
import sys
import zlib
import tempfile
import unittest
from types import SimpleNamespace

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import numpy as np
import shapely as geo
from city.buildings.compiler import NearbyRoofs
from city.buildings.garages import Bay, garage_bays, open_walls
from city.buildings.parcels import parcels
from city.buildings.premises import HOTEL_FRONTS, Premises, lodging_identity, premises, storefront
from city.buildings.facades import DistrictBuildings
from city.district import buildings, frontages, furnish_paths, path_sidewalks, plant_lawns, streets, terrain
from city.output import chart, world_props, write_props
from city.play import Streets, start_car
from city.traffic.parking import occupied_parking, parking
from city.traffic.rail import elevated_line, portals
from city.streets.fixtures import alley_bins, bench_variant, inventory, shelters
from city.streets.surfaces import finishes, paths
from city.streets.driveways import driveway_ramps
from city.streets.pavement import CORNER_RADIUS, round_corners
from city.streets.wear import StreetSections
from city.survey import Survey
from city.terrain.lighting import ground_visibility
from city.terrain.finishes import WALK_ASPHALT, WALK_PAVERS, WALK_SLAB
from city.terrain.mesh import GROUND_CONCRETE, LAWN, SAND, WATER, RAMP_WING, WALK, pavement, ramp_rise
from city.traffic.routes import Lane, directions, walks, through_flows
from city.traffic.signals import signals


def sample(*,roads=(),walks=(),crossings=(),parking=()):
    return Streets(Survey(),[],geo.union_all([g for g,_ in roads]),
                   geo.union_all([g for g,_ in walks]),crossings,parking)


class GroundVisibility(unittest.TestCase):
    low = np.array([-50,-50])
    def sample(self,field,x,z):
        x,z = np.asarray([x,z])-self.low
        i,j = int(x),int(z)
        u,v = x-i,z-j
        return float(np.sum(field[j:j+2,i:i+2]*np.outer([1-v,v],[1-u,u]))/255)

    def test_wall_corner_and_opposing_wall(self):
        west,south=geo.box(-28,-28,0,28),geo.box(-28,-28,28,0)
        east=geo.box(4,-28,28,28)
        def field(*items):
            return ground_visibility(self.low,[(p,10,0) for p in items])
        wall,corner,alley=field(west),field(geo.union_all([west,south])),field(west,east)
        self.assertAlmostEqual(self.sample(wall,0,0),.5,delta=.035)
        self.assertAlmostEqual(self.sample(corner,0,0),.25,delta=.035)
        self.assertLess(self.sample(alley,2,3),self.sample(wall,2,3)-.2)
        profile=[self.sample(corner,d,d) for d in (0,1,3,7,10,16)]
        self.assertTrue(all(b>=a for a,b in zip(profile,profile[1:])),profile)
        self.assertEqual(profile[-1],1.)
        np.testing.assert_array_equal(field(west,west),wall) # no overlap double count

    def test_rotation_courtyard_and_suspended_roof(self):
        from shapely.affinity import rotate
        wall=geo.box(-25,-25,0,25)
        corner=geo.union_all([wall,geo.box(-25,-25,25,0)])
        for angle in (0,27,45):
            field=ground_visibility(self.low,[(rotate(corner,angle,origin=(0,0)),12,0)])
            self.assertAlmostEqual(self.sample(field,0,0),.25,delta=.065)
        court=geo.box(-22,-22,22,22).difference(geo.box(-8,-8,8,8))
        field=ground_visibility(self.low,[(court,8,0)])
        self.assertGreater(self.sample(field,0,0),self.sample(field,7,7)+.15)
        roof=geo.box(-20,-20,20,20)
        covered=ground_visibility(self.low,[(roof,5,4)])
        self.assertLess(self.sample(covered,0,0),.15)
        np.testing.assert_array_equal(ground_visibility(self.low,[(roof,25,20)]),255)


class DistrictChecks(unittest.TestCase):
    def test_hotels_separate_neighboring_leases_across_cell_boundary(self):
        points=[(99,0),(101,0),(90,12),(107,8),(700,400)]
        def assign():
            placed=[]
            for pt in points:
                placed.append((pt,lodging_identity(placed,pt,12345)))
            return [n for _,n in placed]
        result=assign()
        self.assertEqual(assign(),result)
        self.assertEqual(set(result[:4]),set(HOTEL_FRONTS))
        self.assertEqual(result[-1],result[0])

    def test_authored_extent(self):
        for size in (1000,2000):
            city = terrain([[0,10],[20,30]],size)
            survey = Survey(size)
            np.testing.assert_equal(survey.low,city.low)
            outer = size/2
            self.assertEqual(city.field.shape,(size//5+1,)*2)
            self.assertEqual(city.cell([-outer,-outer]),0)
            self.assertEqual(city.cell([outer-.01,outer-.01]),(size//100)**2-1)
            self.assertAlmostEqual(city.elevation(np.array([outer,outer])),30.)
            self.assertEqual(survey.frame.bounds,(-outer,-outer,outer,outer))
        np.testing.assert_equal(terrain([[0,1],[2,3]]).field,terrain([[0,1],[2,3]],1000).field)
        for size in (0,-100,1999,10100,True,2000.0):
            with self.assertRaises(ValueError):
                Survey(size)

    def test_outer_coastal_tiles_and_radar(self):
        from PIL import Image
        survey = Survey(2000)
        sea = geo.box(800,800,1000,1000)
        beach = geo.box(600,800,800,1000)
        line = geo.LineString([(650,-800),(850,-800)])
        with tempfile.TemporaryDirectory() as tmp:
            chart(Path(tmp),[],[],[(sea,'water'),(beach,'sand')],[],[line],frame=survey.frame)
            with Image.open(Path(tmp)/'radar.jpg') as image:
                # Read well within each polygon, away from JPEG edge bleed.
                for (x,z),color in [((900,900),(90,145,161)),((700,900),(231,209,158))]:
                    rgb=image.getpixel((int((x+1000)*1024/2000),int((z+1000)*1024/2000)))
                    self.assertLess(max(abs(v-w) for v,w in zip(rgb,color)),5)
        city = SimpleNamespace(low=np.array([900,900]),columns=1,rows=1,signs=[[]])
        patches=[(geo.box(900,900,930,1000),SAND),(sea,WATER),(geo.box(910,900,920,1000),WALK_SLAB)]
        packet, = pavement(city,patches,SimpleNamespace(index=geo.STRtree([])),
                           np.zeros((101,101),dtype='u1'),[],None)
        cells=np.frombuffer(zlib.decompress(packet,-15),dtype='u1',offset=13,count=400).reshape(20,20)
        self.assertEqual(list(cells[10,[0,3,7,19]]),[SAND,WALK_SLAB,WATER,WATER])

    def test_regional_flow_selection_reuses_feeders_without_exceeding_fleet_budget(self):
        from city.traffic.region import VEHICLE_LIMIT
        # The second street branches from, then rejoins, the same gates.
        axes=[((-1000,0),(-200,0)),((-200,0),(200,0)),((200,0),(1000,0)),
              ((-200,0),(-200,250)),((-200,250),(200,250)),((200,250),(200,0))]
        edges=[]
        for a,b in axes:
            line=geo.LineString([a,b])
            for sign,offset in directions(0,2,8):
                edges.append(Lane(line if sign>0 else geo.reverse(line),'Feeder',offset,9,0,True))
        asphalt=geo.union_all([e.line.buffer(6,cap_style='square') for e in edges])
        routes=through_flows(edges,asphalt,geo.Polygon(),frame=Survey(2000).frame)
        lanes=[geo.LineString(row['points']) for row in routes]
        self.assertTrue(any(l.intersects(geo.box(-100,245,100,255)) for l in lanes))
        self.assertTrue(any(l.intersects(geo.box(-100,-5,100,5)) for l in lanes))
        self.assertTrue(all(asphalt.buffer(-1).covers(l) and l.is_simple for l in lanes))
        self.assertLessEqual(sum(int(np.ceil(l.length/r['spacing'])) for r,l in zip(routes,lanes)),VEHICLE_LIMIT)
        self.assertTrue(all(abs(abs(l.coords[0][0])-1000)<10 and abs(abs(l.coords[-1][0])-1000)<10 for l in lanes))

    def test_outer_arterial_traffic_reaches_real_map_edges(self):
        road=geo.box(-1000,745,1000,755)
        edges=[Lane(geo.LineString([(-1000*d,750),(1000*d,750)]),'Outer',off,10,0,True)
               for d,off in directions(0,2,8)]
        flows=through_flows(edges,road,geo.Polygon(),frame=Survey(2000).frame)
        self.assertEqual(len(flows),2)
        for route in flows:
            xs=[p[0] for p in route['points']]
            self.assertLess(min(xs),-990)
            self.assertGreater(max(xs),990)

    def test_platted_streets(self):
        wing = [[0,0],[1,0],[1,.5],[.4,.5],[.4,1],[0,1]]
        row = dict(front=[[0,10],[60,10]],depth=20,lots=['wing','wing','wing'])
        district = dict(gap=0,floors=[3,5],use='retail',rows=[row])
        plan = dict(seed=5,forms={'wing':wing},districts={'hills':district})
        road = geo.box(-100,-5,100,5)
        walk = geo.box(-100,5,100,10)
        survey = Survey()
        volumes = buildings(plan,survey,[(geo.LineString([(-100,0),(100,0)]),{})],road,walk)
        self.assertEqual(len(volumes),3)
        self.assertTrue(all(z==10 for x,z in survey.main_doors))
        shapes = survey.footprints.geometries
        gaps = [a.distance(b) for a,b in zip(shapes,shapes[1:])]
        self.assertTrue(any(gap<.01 for gap in gaps))
        self.assertTrue(all(gap<.01 or abs(gap-1.4)<1e-6 for gap in gaps))
        for shape,(point,_) in zip(shapes,survey.uses):
            self.assertTrue(shape.contains(point) and point.y==10.25)
        row.update(front=[[0,10],[48,46]],gap=4)
        lots = [shape for shape,*_ in frontages(plan)]
        for a,b in zip(lots,lots[1:]):
            self.assertAlmostEqual(a.distance(b),4)
        row.update(front=[[0,10],[0,-50]])
        with self.assertRaisesRegex(ValueError,'public surface'):
            buildings(plan,Survey(),[],road,walk)

    def test_sloping_party_walls_share_the_wing_corner(self):
        forms = dict(bar=[[0,0],[1,0],[1,1],[0,1]],
                     wing=[[0,0],[1,0],[1,.54],[.48,.54],[.48,1],[0,1]])
        for end in ([83,17],[-31,74]):
            row = dict(front=[[0,0],end],depth=27,lots=['wing','bar','wing','bar'])
            district = dict(gap=0,floors=[2,4],use='apartments',rows=[row])
            plan = dict(seed=5,forms=forms,districts={'hills':district})
            lots = [shape for shape,*_ in frontages(plan)]
            self.assertEqual(len(parcels([(g,(12,0)) for g in lots])),len(lots))
            for wing,bar in zip(lots[::2],lots[1::2]):
                tip = wing.exterior.coords[2]
                self.assertIn(tip,bar.exterior.coords)
                self.assertTrue(wing.touches(bar))

    def test_roof_across_alley(self):
        a,b = np.array([0.,0.]),np.array([16.,0.])
        roofs = NearbyRoofs([(geo.box(0,-14,16,-2),10.),(geo.box(0,0,16,15),18.)])
        self.assertEqual(roofs.facing(a,b,0,18),10)
        self.assertIsNone(roofs.facing(b,a,0,18))
        self.assertIsNone(roofs.facing(a,b,0,12))
        for footprint in (geo.box(0,-20,16,-5),geo.box(0,-14,5,-2)):
            self.assertIsNone(NearbyRoofs([(footprint,10.)]).facing(a,b,0,18))
        across = NearbyRoofs([(geo.box(0,-16,10,0),8.)])
        self.assertEqual(across.facing(np.array([0.,-16.]),a,8,15),8)

    def test_retail_uses_the_door_wall(self):
        road = geo.box(-100,-5,100,5)
        walk = geo.box(-100,5,100,10)
        streets = [(geo.LineString([(-100,0),(100,0)]),{})]
        for width in (20,36):
            survey = Survey()
            plan = dict(seed=1,buildings=[dict(box=[0,10,width,30],floors=4,use='retail')])
            buildings(plan,survey,streets,road,walk)
            door, = survey.main_doors
            tenant, = survey.uses
            self.assertEqual(door,(width/2,10))
            self.assertAlmostEqual(tenant[0].distance(geo.Point(door)),.25)
            self.assertTrue(survey.footprints.geometries[0].contains(tenant[0]))

    def test_row_fits_the_walk_and_turns_the_corner(self):
        road = geo.union_all([geo.box(-60,-6,60,6),geo.box(-6,-60,6,60)])
        walk = road.buffer(4,join_style='mitre').difference(road)
        wing = [[0,0],[1,0],[1,1],[.5,1],[.5,.5],[0,.5]]
        row = dict(front=[[13,12],[33,12]],depth=20,lots=['wing'])
        district = dict(gap=0,floors=[3,3],use='retail',rows=[row])
        plan = dict(seed=5,forms={'wing':wing},districts={'market':district})
        survey = Survey()
        buildings(plan,survey,[],road,walk)
        lot, = survey.footprints.geometries
        self.assertTrue(lot.equals(geo.box(10,10,33,32)))
        self.assertEqual(survey.main_doors,{(21.5,10)})
        self.assertEqual(lot.intersection(walk).area,0)
        self.assertEqual(lot.intersection(road).area,0)
        # A detached row keeps its own setback and side yard.
        row['gap'] = 4
        detached, = [g for g,*_ in frontages(plan,road,walk)]
        self.assertEqual(detached.bounds,(13,12,33,32))
        self.assertFalse(detached.covers(geo.Point(14,30)))

    def test_sloping_walk_meets_adjacent_lots_without_an_inner_curb(self):
        axis = geo.LineString([(-50,-5),(20,2),(100,2)])
        road = axis.buffer(6,join_style='mitre')
        walk = axis.buffer(10,join_style='mitre').difference(road)
        row = dict(front=[[0,15],[40,15]],depth=20,lots=['bar','bar'])
        district = dict(gap=0,floors=[3,3],use='retail',rows=[row])
        plan = dict(seed=5,forms={'bar':[[0,0],[1,0],[1,1],[0,1]]},districts={'market':district})
        lots = [g for g,*_ in frontages(plan,road,walk)]
        self.assertTrue(lots[0].touches(lots[1]))
        strip = geo.box(0,6,40,35).difference(road)
        self.assertLess(strip.difference(geo.union_all([walk,*lots])).area,1e-5)
        for lot in lots:
            self.assertLess(lot.intersection(walk).area,1e-5)
            self.assertTrue(lot.disjoint(road))
        self.assertEqual(len(parcels([(g,(12,0)) for g in lots])),2)

    def test_row_preserves_rear_courts_and_distant_setbacks(self):
        road = geo.box(-500,-6,60,6)
        walk = geo.box(-500,6,60,10)
        court = [[0,0],[1,0],[1,1],[.75,1],[.75,.4],[.25,.4],[.25,1],[0,1]]
        row = dict(front=[[-500,13],[-480,13]],depth=20,lots=['court'])
        district = dict(gap=0,floors=[3,3],use='apartments',rows=[row])
        plan = dict(seed=1,forms={'court':court},districts={'row':district})
        lot, = [g for g,*_ in frontages(plan,road,walk)]
        self.assertEqual(lot.bounds,(-500,10,-480,33))
        self.assertFalse(lot.covers(geo.Point(-490,30)))
        row['front'] = [[0,20],[20,20]]
        far, = [g for g,*_ in frontages(plan,road,walk)]
        self.assertEqual(far.bounds,(0,20,20,40))

    def test_street_fit_keeps_parks_and_the_opposite_block_clear(self):
        road = geo.box(-60,-3,60,3)
        walk = geo.union_all([geo.box(-60,3,60,5),geo.box(-60,-5,60,-3)])
        rows = [dict(front=[[0,8],[20,8]],depth=20,lots=['bar']),
                dict(front=[[20,-8],[0,-8]],depth=20,lots=['bar'])]
        district = dict(gap=0,floors=[3,3],use='apartments',rows=rows)
        plan = dict(seed=1,forms={'bar':[[0,0],[1,0],[1,1],[0,1]]},
                    parks=[[0,5,20,7]],districts={'row':district})
        survey = Survey()
        buildings(plan,survey,[],road,walk)
        yard,shop = survey.footprints.geometries
        self.assertTrue(yard.equals(geo.box(0,8,20,28)))
        self.assertTrue(shop.equals(geo.box(0,-28,20,-5)))

    def test_service_slots_stay_rare_on_a_touching_row(self):
        bar = [[0,0],[1,0],[1,1],[0,1]]
        opened = total = 0
        street = geo.box(-10,-12,170,-6)
        walk = geo.box(-10,-6,170,-2)
        for seed in range(40):
            row = dict(front=[[0,0],[160,0]],depth=20,lots=['bar']*8)
            plan = dict(seed=seed,forms={'bar':bar},
                        districts={'row':dict(gap=0,floors=[2,4],use='retail',rows=[row])})
            shapes, slots = [], []
            for shape,*_,slot in frontages(plan,street,walk):
                self.assertEqual(shape.bounds[1],-2)
                shapes.append(shape)
                slots.append(slot)
            self.assertEqual(len(shapes),8)
            for left,right,slot in zip(shapes,shapes[1:],slots[1:]):
                gap = left.distance(right)
                total += 1
                if slot is None:
                    self.assertLess(gap,.01)
                    self.assertTrue(left.touches(right))
                else:
                    opened += 1
                    self.assertAlmostEqual(gap,1.4,places=5)
                    self.assertGreater(min(slot.distance(left),slot.distance(right)),.4)
        self.assertGreater(opened,0)
        self.assertLess(opened/total,.25)
        row = dict(front=[[0,0],[80,0]],depth=20,lots=['bar']*4,gap=4)
        plan = dict(seed=1,forms={'bar':bar},
                    districts={'row':dict(gap=4,floors=[2,4],use='apartments',rows=[row])})
        self.assertTrue(all(slot is None for *_,slot in frontages(plan)))

    def test_alley_bin_stands_clear_in_a_narrow_slot(self):
        left, right = geo.box(0,0,10,20), geo.box(11.4,0,22,20)
        slot = geo.LineString([(10.7,1.6),(10.7,6.6)])
        points = list(alley_bins([slot],[left,right],random.Random(0)))
        self.assertTrue(points)
        self.assertLess(points[0].distance(geo.Point(10.7,1.6)),.01)
        for point in points:
            self.assertGreater(point.distance(left),.45)
            self.assertGreater(point.distance(right),.45)
        wing = geo.box(10.2,1,11.2,4)
        blocked = list(alley_bins([slot],[left,right,wing],random.Random(0)))
        self.assertTrue(all(point.distance(wing)>.45 for point in blocked))
        self.assertFalse(any(point.distance(geo.Point(10.7,1.6))<.01 for point in blocked))

    def test_sloping_ground_and_raised_pavement(self):
        city = terrain([[0,10],[20,30]])
        self.assertEqual(city.field.shape,(201,201))
        self.assertEqual(city.elevation([0,0]),15)
        with tempfile.TemporaryDirectory() as tmp:
            props = [(6,-250,.13,250,0,1,1),(1,250,0,-250,0,1,0)]
            write_props(Path(tmp),props,[],geo.Polygon(),[],city)
            data = (Path(tmp)/'world.bin').read_bytes()
            for i,height in enumerate((17.63,12.5)):
                self.assertAlmostEqual(struct.unpack_from('<f',data,20+25*i)[0],height,places=5)

    def test_path_shoulders_leave_crossings_and_walls_clear(self):
        survey = Survey()
        survey.paths = [(geo.LineString([(0,0),(120,0)]),3)]
        crossing = geo.box(10,-10,14,10)
        trails = geo.box(0,-1.5,120,1.5).union(crossing)
        walk = geo.GeometryCollection([trails.union(geo.box(60,-8,120,8)),geo.Point(150,0)])
        wall = geo.box(37,-10,44,-6)
        survey.set_buildings([(wall,{})])
        trees = []
        pads = furnish_paths(survey,geo.box(-10,-10,-1,10),walk,trails,trees,[])
        fixtures = [p for _,p,_ in survey.controls]+[p for p,_ in survey.uses]
        self.assertTrue(trees and survey.controls and survey.uses and survey.cover)
        for p in fixtures+[geo.Point(xy) for xy in trees]:
            self.assertGreater(p.distance(trails),1)
            self.assertGreater(p.distance(wall),1)
        for bed,kind in survey.cover:
            self.assertEqual(kind,'grass')
            self.assertTrue(bed.disjoint(walk) and bed.disjoint(wall))
        self.assertTrue(all(pads.covers(p) for p in fixtures))
        self.assertTrue(all(walk.disjoint(geo.Point(xy)) and pads.disjoint(geo.Point(xy)) for xy in trees))
        self.assertEqual({y for _,_,y,*_ in world_props(walk,trees+[[80,0]],[])},{0,.13})

    def test_shop_walks_meet_the_path_between_lawn_panels(self):
        survey = Survey()
        line = geo.LineString([(0,0),(120,0)])
        survey.paths = [(line,3)]
        trail = line.buffer(1.5)
        shop = geo.box(10,12,110,30)
        survey.set_buildings([(shop,dict(building='retail'))])
        road = geo.box(-10,-500,0,500)
        park = geo.box(55,3,65,7)
        survey.cover = [(park,'grass')]
        slabs = path_sidewalks(survey,road,trail,[])
        self.assertTrue(slabs.covers(geo.box(10,9,110,12)))
        self.assertTrue(slabs.covers(geo.box(28.75,0,31.25,9)))
        self.assertTrue(slabs.disjoint(park))
        self.assertEqual(slabs.intersection(shop).area,0)
        grass = plant_lawns(survey,road,trail.union(slabs),[],[],7)
        self.assertTrue(grass.covers(geo.box(35,1.5,50,9)))
        self.assertAlmostEqual(0,grass.intersection(slabs).area)

    def test_terrain_stores_separate_lawn_and_walk_faces(self):
        city = SimpleNamespace(low=np.array([0,0]),columns=1,rows=1,signs=[[]])
        patches = [(geo.box(0,0,20,10),LAWN),(geo.box(0,10,20,15),WALK_SLAB)]
        packet, = pavement(city,patches,SimpleNamespace(index=geo.STRtree([])),
                           np.zeros((101,101),dtype='u1'),[],None,ground=GROUND_CONCRETE)
        grid = np.frombuffer(zlib.decompress(packet,-15),dtype='u1',offset=13,count=400).reshape(20,20)
        self.assertEqual(list(grid[:4,1]),[LAWN,LAWN,WALK_SLAB,GROUND_CONCRETE])

    def test_lawns_and_trees_respect_block_use_and_access(self):
        road = geo.box(-6,-500,6,500)
        walk = geo.box(-100,-2,-6,2)
        home,shop = geo.box(-90,20,-65,60),geo.box(-60,20,-35,60)
        factory = geo.box(35,20,60,60)
        bay = Bay(np.array([-35.,45.]),np.array([-1.,0.]),None)
        park = geo.box(75,10,150,90)
        def grow():
            survey = Survey()
            survey.set_buildings([(home,dict(building='apartments')),(shop,dict(building='retail')),
                                  (factory,dict(building='industrial'))])
            survey.doors = geo.STRtree([geo.Point(-35,30)])
            survey.cover = [(park,'grass')]
            trees = [[-18.,15.]]
            plant_lawns(survey,road,walk,trees,[bay],5)
            return survey.cover[0][0],trees
        lawn,trees = grow()
        self.assertTrue(lawn.contains(geo.Point(-20,15)))
        self.assertFalse(lawn.contains(geo.Point(20,15)))
        self.assertTrue(lawn.covers(park))
        for area in (home,shop,road,walk,bay.approach(road),geo.box(-35,29,-6,31)):
            self.assertAlmostEqual(lawn.intersection(area).area,0)
        points = geo.points(trees)
        self.assertTrue(any(geo.contains(park,points)))
        self.assertTrue(all(geo.contains(lawn,points[1:])))
        i,j = geo.STRtree(points).query(points,predicate='dwithin',distance=7.99)
        self.assertTrue(np.all(i==j))
        self.assertEqual(trees,grow()[1])

    def test_curbs_follow_circular_corners_without_moving_the_building_line(self):
        road = geo.union_all([geo.box(-50,-6,50,6),geo.box(-3,-50,3,50)])
        block = road.buffer(4,join_style='mitre')
        asphalt,walk = round_corners(road,block.difference(road),[])
        self.assertTrue(asphalt.covers(road))
        self.assertTrue(asphalt.union(walk).equals(block))
        self.assertEqual(asphalt.intersection(walk).area,0)
        for sx in (-1,1):
            for sz in (-1,1):
                corner = geo.box(3*sx,6*sz,(3+CORNER_RADIUS)*sx,(6+CORNER_RADIUS)*sz)
                points = geo.get_coordinates(asphalt.boundary.intersection(corner))
                self.assertGreater(len(points),4)
                center = np.array([3+CORNER_RADIUS,6+CORNER_RADIUS])*[sx,sz]
                np.testing.assert_allclose(np.linalg.norm(points-center,axis=1),CORNER_RADIUS)
        self.assertTrue(walk.covers(geo.box(10,6,40,10)))

    def test_rounded_corner_reserves_garage_and_crosswalk_flares(self):
        road = geo.union_all([geo.box(-40,-6,40,6),geo.box(-3,0,3,40)])
        walk = road.buffer(4,join_style='mitre').difference(road)
        survey = Survey()
        survey.ways.append((None,geo.LineString([(7,0),(7,10)]),dict(highway='service',width='4')))
        survey.kerbs.append((geo.Point(-6,6),dict(kerb='lowered')))
        ramps = driveway_ramps(road,walk,survey)
        self.assertEqual(len(ramps),2)
        asphalt,pavement = round_corners(road,walk,ramps)
        np.testing.assert_allclose(sorted(driveway_ramps(asphalt,pavement,survey)),sorted(ramps),atol=1e-7)
        for x,z,_,_,half in ramps:
            width = half+RAMP_WING
            self.assertTrue(pavement.covers(geo.box(x-width,z,x+width,z+2)))
            self.assertTrue(asphalt.contains(geo.Point(np.sign(x)*3.1,6.1)))
        bay = Bay(np.array([7,10]),np.array([0,1]),False)
        self.assertTrue(bay.approach(road).equals(bay.approach(asphalt)))

    def test_roads_paths_and_stations(self):
        profile = dict(width=12,speed=40,lanes=2,sidewalks=[4,6])
        metro = dict(road='A',height=7,headway=60,speed=9,
                     stations=[dict(name='West',at=50),dict(name='East',at=190)])
        plan = dict(profiles={'main':profile},metro=metro,
                    roads=[dict(name='A',profile='main',points=[[-120,0],[120,0]]),
                           dict(name='B',profile='main',points=[[0,-80],[0,80]])],
                    paths=[dict(width=3,points=[[50,0],[50,45]])])
        lines,road,walk,trails,_,_,rail = streets(plan,Survey())
        self.assertEqual(len(lines),4)
        wear = StreetSections(lines,road).wear()
        np.testing.assert_array_equal(wear.sidewalks,[[4,6]]*4)
        self.assertEqual(road.intersection(walk).area,0)
        self.assertTrue(walk.covers(geo.box(-90,-10,-20,-6)))
        self.assertTrue(walk.covers(geo.box(20,6,90,12)))
        self.assertFalse(walk.contains(geo.Point(20,-11)))
        self.assertTrue(walk.covers(trails) and trails.covers(geo.Point(50,40)))
        with tempfile.TemporaryDirectory() as tmp:
            tracks,feet,_ = elevated_line(Path(tmp),rail,road,walk,[],[])
            self.assertEqual(len(tracks),2)
            stations = json.loads((Path(tmp)/'elevated-rail.json').read_text())['stations']
            self.assertEqual(len(stations),2)
            for station in stations:
                self.assertNotIn('bridges',station)
                self.assertEqual(len(station['stairs']),4)
                self.assertEqual(len(station['platforms']),2)
                self.assertTrue(all(deck['shelter'] for deck in station['platforms']))
            self.assertTrue(len(feet)>8 and all(foot.disjoint(road) for foot in feet))
            # A stair may miss the shutter itself but obstruct the car at the curb.
            for x in (-76,-64):
                bay = Bay(np.array([x,12]),np.array([0,1]),False)
                with self.assertRaisesRegex(ValueError,'sidewalks'):
                    elevated_line(Path(tmp),rail,road,walk,[],[bay])
            metro['stations'][0]['at'] = 120
            with self.assertRaisesRegex(ValueError,'sidewalks'):
                elevated_line(Path(tmp),rail,road,walk,[],[])

    def test_through_traffic_requires_continuous_asphalt(self):
        road = geo.box(-500,-4,500,4)
        edges = [Lane(geo.LineString([(-500*d,0),(500*d,0)]),'Main',offset,10,0,True)
                 for d,offset in directions(0,2,7)]
        routes = through_flows(edges,road,geo.Polygon())
        self.assertEqual(len(routes),2)
        for route in routes:
            start,end = route['points'][0],route['points'][-1]
            self.assertGreater((end[0]-start[0])*start[1],0)
        self.assertFalse(through_flows(edges,road.difference(geo.box(-10,-5,10,5)),geo.Polygon()))

    def test_transit_shelter_needs_its_own_surveyed_footprint(self):
        stop = dict(highway='bus_stop',shelter='yes')
        survey = SimpleNamespace(controls=[(1,geo.Point(0,2),stop)],shelters=[])
        square = SimpleNamespace(road=geo.box(-10,-8,10,0),walk=geo.box(-10,0,10,4),survey=survey)
        self.assertFalse(list(shelters(square,geo.STRtree([]))))
        survey.shelters.append((geo.box(-2,1,2,3),{}))
        item, = shelters(square,geo.STRtree([]))
        self.assertEqual(item['size'],(4,2))
        np.testing.assert_allclose(item['point'],(0,2.94))
        self.assertFalse(list(shelters(square,geo.STRtree([geo.Point(1,1)]))))
        self.assertEqual(bench_variant(dict(material='stone',backrest='no')),5)

    def test_bollards_use_district_points_and_clear_the_road(self):
        road,walk = geo.box(-8,-20,0,20),geo.box(0,-20,4,20)
        square = sample(roads=[(road,{})],walks=[(walk,{})])
        square.streets = [(geo.LineString([(-4,-20),(-4,20)]),{})]
        square.survey.obstacles = [(geo.Point(x,5),{}) for x in (0,1,3)]
        props = list(inventory(square,[]))
        self.assertEqual([(p['kind'],p['point']) for p in props],
                         [('bollard',(1,5)),('bollard',(3,5))])

    def test_surveyed_kerb_and_pavement(self):
        road,walk = geo.box(-8,-20,0,20),geo.box(0,-20,4,20)
        line = geo.LineString([(2,0),(2,8)])
        survey = SimpleNamespace(ways=[(1,line,dict(highway='footway',surface='asphalt'))],
                                 kerbs=[(geo.Point(.1,2),dict(kerb='lowered')),
                                        (geo.Point(3,3),dict(kerb='flush'))])
        ramp, = driveway_ramps(road,walk,survey)
        self.assertEqual(tuple(ramp[:2]),(0,2))
        surfaces = list(finishes([(walk,{})],paths(survey),WALK))
        asphalt = geo.union_all([g for g,k in surfaces if k==WALK_ASPHALT])
        self.assertTrue(asphalt.equals(geo.box(0,0,4,8)))
        self.assertTrue(geo.union_all([g for g,k in surfaces if k==WALK]).equals(walk.difference(asphalt)))

    def test_local_finish_stops_at_untagged_frontage(self):
        walk = geo.box(0,0,30,40).difference(geo.box(4,4,26,36))
        sidewalk = dict(highway='footway',footway='sidewalk')
        survey = SimpleNamespace(ways=[
            (1,geo.LineString([(2,4),(2,36)]),dict(sidewalk,surface='paving_stones')),
            (2,geo.LineString([(2,36),(28,36)]),sidewalk),
            (3,geo.LineString([(28,36),(28,4)]),sidewalk),
            (4,geo.LineString([(8,2),(22,2)]),dict(sidewalk,surface='asphalt',width='2')),
        ])
        result = list(finishes([(walk,{})],paths(survey),WALK))
        def area(kind):
            return geo.union_all([g for g,k in result if k==kind])
        self.assertTrue(area(WALK_PAVERS).equals(geo.box(0,4,4,36)))
        self.assertTrue(area(WALK_ASPHALT).equals(geo.box(8,1,22,3)))
        self.assertTrue(area(WALK).covers(geo.box(26,0,30,40)))
        self.assertTrue(geo.union_all([g for g,_ in result]).equals(walk))
        self.assertAlmostEqual(sum(g.area for g,_ in result),walk.area)

    def test_conflicting_footways_only_cancel_the_overlap(self):
        walk = geo.box(0,0,20,4)
        lines = [(geo.LineString([(0,2),(12,2)]),dict(surface='paving_stones')),
                 (geo.LineString([(8,2),(20,2)]),dict(surface='asphalt'))]
        for order in (lines,lines[::-1]):
            patches = dict((k,g) for g,k in finishes([(walk,{})],order,WALK))
            self.assertTrue(patches[WALK].equals(geo.box(8,0,12,4)))
            self.assertTrue(patches[WALK_PAVERS].equals(geo.box(0,0,8,4)))
            self.assertTrue(patches[WALK_ASPHALT].equals(geo.box(12,0,20,4)))

    def test_openings_preserve_the_divider_and_upper_wall(self):
        road = geo.box(6,-10,15,10)
        walk = geo.box(0,-10,6,10)
        buildings = [(geo.box(-13,-10,0,10),24,0)]
        tags = dict(highway='service',oneway='yes')
        lanes = [(1,geo.LineString([(10,-2),(0,-2)]),tags),
                 (2,geo.LineString([(0,2),(10,2)]),tags),
                 (3,geo.LineString([(10,6),(0,6)]),tags)]
        nodes = [(geo.Point(0,z),dict(amenity='parking_entrance')) for z in (-2,2)]
        survey = SimpleNamespace(uses=nodes,ways=lanes)
        bays = garage_bays(survey,road,walk,buildings)
        self.assertFalse(garage_bays(survey,road,walk,[(geo.box(-4,-10,0,10),24,0)]))
        self.assertFalse(garage_bays(survey,road,walk,[]))
        self.assertEqual([bay.exit for bay in bays],[False,True])
        cut = geo.union_all([bay.footprint() for bay in bays])
        a,b = np.array([0,5]),np.array([0,-5])
        walls,upper = open_walls([(a,b,-1,True)],[],24,cut)
        self.assertEqual((len(walls),len(upper)),(5,0))
        self.assertTrue(all(p[1]>q[1] for p,q,_,_ in walls))
        self.assertEqual(sum(lo==Bay.lintel and exposed for _,_,lo,exposed in walls),2)
        self.assertAlmostEqual(sum(np.linalg.norm(p-q) for p,q,lo,_ in walls if lo<Bay.lintel),10-2*Bay.width,places=5)
        self.assertFalse(cut.covers(geo.Point(-2,0)))

    def test_parking_node_and_lane_are_both_required(self):
        road,walk = geo.box(-10,-5,0,5),geo.box(0,-5,5,5)
        wall = geo.box(5,-5,25,5)
        line = geo.LineString([(-5,0),(5,0)])
        tags = dict(highway='service')
        node = dict(amenity='parking_entrance')
        survey = SimpleNamespace(uses=[(geo.Point(5,0),node)],ways=[(92,line,tags)],
                                 footprints=geo.STRtree([wall]))
        def match(buildings):
            return garage_bays(survey,road,walk,buildings)
        bay, = match([(wall,15,0)])
        self.assertIsNone(bay.exit)
        np.testing.assert_allclose(bay.inward,[1,0])
        self.assertFalse(match([]))
        node['parking'] = 'underground'
        self.assertEqual(len(match([])),1)
        node.update(maxheight="6'10\"",access="private")
        restricted, = match([])
        self.assertAlmostEqual(restricted.max_height,2.0828)
        self.assertEqual(restricted.access,"private")
        ramp, = driveway_ramps(road,walk,survey)
        np.testing.assert_allclose(ramp,(0,0,1,0,1.5))
        node['parking'] = 'surface'
        np.testing.assert_allclose(driveway_ramps(road,walk,survey),[ramp])
        self.assertFalse(match([(wall,15,0)]))
        node.pop('parking')
        tags['tunnel'] = 'yes'
        self.assertFalse(match([(wall,15,0)]))

    def test_rail_footings_clear_the_garage_approach(self):
        rail = [geo.LineString([(0,z),(60,z)]) for z in (-2,2)]
        road = geo.box(0,-6,60,6)
        bay = Bay(np.array([25,11]),np.array([0,1]),False)
        supports = list(portals(rail,road,geo.STRtree([]),[bay]))
        self.assertEqual(len(supports),3)
        self.assertEqual([pair[0][0] for pair,_ in supports[::2]],[10,40])
        crossing = bay.footprint(front=-5)
        for pair,feet in supports:
            self.assertEqual(pair[0][0],pair[1][0])
            self.assertTrue(all(foot.disjoint(crossing) and foot.disjoint(road) for foot in feet))

    def test_paired_entrances_leave_the_walk_continuous(self):
        road = geo.box(-10,-50,0,50)
        path = geo.LineString([(2,-50),(2,50)])
        # The parking entrance lies 95 cm inside the estimated back of the walk.
        access = geo.LineString([(-5,-2),(3.05,-2)])
        exit = geo.LineString([(3.05,2),(-5,2)])
        service = dict(highway='service',oneway='yes')
        survey = SimpleNamespace(ways=[(1,path,dict(highway='footway',footway='sidewalk')),
                                       (2,access,service),(3,exit,service)],
                                 parking_areas=[],plazas=[],cover=[],landuse=[])
        walk = geo.box(0,-50,4,50)
        self.assertTrue(walk.covers(geo.box(0,-6,4,6)))
        ramp, = driveway_ramps(road,walk,survey)
        np.testing.assert_allclose(ramp,(0,0,1,0,3.5))
        for z in (-2,0,2):
            heights = [ramp_rise(np.array([x,z]),ramp) for x in (0,.39,.78,1.17,1.56,3.05,3.9)]
            np.testing.assert_allclose(heights,[0,.15625,.5,.84375,1,1,1])
        self.assertEqual(ramp_rise(np.array([0,5]),ramp),1)
        self.assertEqual(ramp_rise(np.array([0,3.875]),ramp),.5)
        for tag in ('bridge','tunnel','indoor'):
            survey.ways = [survey.ways[0],(2,access,{**service,tag:'yes'})]
            self.assertFalse(driveway_ramps(road,walk,survey))

    def test_wide_apron_reaches_the_next_terrain_tile(self):
        city = SimpleNamespace(low=np.array([-100,0]),columns=2,rows=1,signs=[[],[]])
        covered = SimpleNamespace(index=geo.STRtree([]))
        slope = (3.5,50,0,1,4)
        packets = pavement(city,[(geo.box(-10,50,10,54),WALK)],covered,
                           np.zeros((101,201),dtype='u1'),[slope],None)
        for packet in packets:
            data = zlib.decompress(packet,-15)
            self.assertEqual(struct.unpack_from('<H',data,11),(1,))
            self.assertEqual(struct.unpack_from('<5f',data,13),slope)

    def test_strip_widths_reach_the_outer_tile(self):
        city = SimpleNamespace(low=np.array([0,0]),columns=1,rows=1,signs=[[]])
        covered = SimpleNamespace(index=geo.STRtree([]))
        line = geo.LineString([(0,-18),(100,-18)])
        tags = dict(highway='residential',lanes='2',sidewalks=[2,12])
        wear = StreetSections([(line,tags)],geo.box(0,-26,100,-10)).wear()
        packet, = pavement(city,[],covered,np.zeros((101,101),dtype='u1'),[],wear)
        data = zlib.decompress(packet,-15)
        self.assertEqual(struct.unpack_from('<BHH',data),(5,0,1))
        # Header and 20 x 20 ground cells precede the road axis.
        self.assertEqual(struct.unpack_from('<6fB2f',data,13+400),(0,-18,100,-18,0,.125,2,2,12))

    def test_ground_floor_businesses(self):
        self.assertTrue(storefront({'shop':'bakery'}))
        self.assertTrue(storefront({'amenity':'restaurant','level':'0;1'}))
        for tags in ({'office':'lawyer'},{'shop':'vacant'},{'amenity':'bench'},
                     {'shop':'beauty','level':'2'},{'amenity':'cafe','addr:floor':'1'}):
            self.assertFalse(storefront(tags))

    def test_mixed_use_frontage_keeps_distinct_tenants(self):
        cafe = {'amenity':'restaurant','name':'Café'}
        bakery = {'shop':'bakery','name':'Boulangerie'}
        self.assertEqual(premises(cafe),Premises.DINING)
        self.assertEqual(premises(bakery),Premises.BAKERY)
        self.assertEqual(premises({'shop':'confectionery'}),Premises.BAKERY)
        self.assertEqual(premises({'shop':'chocolate'}),Premises.BAKERY)
        tags = dict(shops=[(geo.Point(2,1),cafe),(geo.Point(9,1),bakery)],hotel_sign='Hotel')
        plan = SimpleNamespace(secondary=False,shop=True,left=np.zeros(2),
                               along=np.array([1,0]),width=12,entrance=6)
        rows = DistrictBuildings.premises(plan,tags)
        cafe.update(name='Another cafe',short_name='Label',brand='Brand')
        self.assertEqual(DistrictBuildings.premises(plan,tags),rows)
        self.assertEqual([(kind,name) for _,kind,name in rows],
                         [(Premises.DINING,'Restaurant'),(Premises.HOTEL,'Hotel'),(Premises.BAKERY,'Bakery')])
        self.assertEqual(len({kind for _,kind,_ in rows}),3)
        np.testing.assert_allclose([r[0] for r in rows],[4/12,7.5/12,1])
        plan.secondary = True
        self.assertEqual(DistrictBuildings.premises(plan,tags),[])

    def test_driveway_divides_tenants_but_keeps_all_pedestrian_entries(self):
        plan = SimpleNamespace(side_tags={0:{2:{'entrance':'main'}},1:{4:{},8:{}}},
                               side_entrances={1:(4,8)})
        edges = [(np.array([a,0]),np.array([b,0]),-1,True) for a,b in [(0,6),(10,24)]]
        cafe = geo.Point(18,2),dict(amenity='cafe')
        tags = dict(shops=[cafe,(geo.Point(8,2),dict(shop='yes'))])
        groups = DistrictBuildings.street_businesses(plan,0,edges,tags)
        self.assertEqual(groups,{0:[],1:[cafe]})
        self.assertEqual(plan.side_entrances,{1:(4,8)})

    def test_parked_cars_obey_capacity_clearance_and_restrictions(self):
        road = geo.box(-5,0,5,50)
        bay = geo.box(2.8,1,4.6,19)
        rules = dict(capacity=3)
        crossing = geo.box(-5,8,5,12)
        square = sample(roads=[(road,{})],walks=[(geo.box(5,0,7,50),{})],
                        crossings=[(crossing,{})],parking=[(bay,rules)])
        square.streets = [(geo.LineString([(0,50),(0,0)]),{})]
        game = Path(__file__).resolve().parents[3]/'games/harbor-district'
        fleet = json.loads((game/'data/vehicles/lineup/fleet.json').read_text())
        cars = parking(square,[],fleet)
        self.assertEqual(len(cars),2)
        for pose,model,name,body in cars:
            self.assertTrue(bay.contains(body.centroid))
            self.assertTrue(road.covers(body) and crossing.disjoint(body))
        self.assertFalse(parking(square,[bay],fleet))
        square.streets[0][1]['parking'] = 'no'
        self.assertFalse(parking(square,[],fleet))

    def test_occupancy_includes_the_starting_car(self):
        square = SimpleNamespace(road=geo.box(-5,-100,5,100))
        cars = [([3,z,0],'pico',None,geo.box(2,z-2,4,z+2))
                for z in range(-80,80,8)]
        focus = geo.Point(0,0)
        start,index = start_car(cars,square.road,[],focus)
        self.assertAlmostEqual(geo.Point(start['position']).distance(cars[index][3]),1.2)
        with self.assertRaises(ValueError):
            start_car(cars,square.road,[square.road],focus)
        occupied = occupied_parking(cars,index)
        self.assertEqual(len(occupied),6)
        self.assertEqual(occupied,occupied_parking(cars,index))
        self.assertEqual(occupied[0],cars[index])
        self.assertNotIn(cars[index-1],occupied)
        self.assertEqual(occupied_parking([cars[index]],0),[cars[index]])

    def test_crossing_needs_both_sidewalks_and_mapped_paint(self):
        square = sample(walks=[(geo.box(-10,y,10,y+6),{}) for y in (-10,4)],
                        crossings=[(geo.box(-2,-4,2,4),{})])
        square.survey.ways = [(1,geo.LineString([(0,-5),(0,5)]),dict(highway='footway',footway='crossing'))]
        self.assertEqual(len(walks(square,[])),1)
        square.crossings = []
        self.assertFalse(walks(square,[]))

    def test_signal_requires_evidence_and_respects_direction(self):
        road = geo.box(-40,-4,40,4)
        square = sample(roads=[(road,{})],walks=[(geo.box(-40,y,40,y+6),{}) for y in (-10,4)],
                        crossings=[(geo.box(-2,-4,2,4),{})])
        square.streets = [(geo.LineString([(-40,0),(40,0)]),{})]
        lanes = [dict(points=[(-40,1.7),(40,1.7)]),dict(points=[(40,-1.7),(-40,-1.7)])]
        loop = [[(0,-6),(0,0),(0,6),(0,0)]]
        square.survey.controls = [(1,geo.Point(0,0),dict(highway='crossing',crossing='uncontrolled'))]
        self.assertFalse(signals(square,lanes,loop,[]))
        square.survey.controls = [(2,geo.Point(-5,0),dict(highway='traffic_signals',direction='forward'))]
        control, = signals(square,lanes,loop,[])
        self.assertEqual([x['flow'] for x in control['stops']],[0])
        self.assertFalse(control['walks'])
        square.survey.controls.append((3,geo.Point(0,0),dict(highway='crossing',crossing='traffic_signals')))
        control, = signals(square,lanes,loop,[])
        self.assertEqual(control['walks'],[0])
        self.assertEqual(len(control['stops']),2)
        self.assertEqual(sum(h['stage']==-1 for h in control['heads']),2)
        self.assertTrue(all(square.walk.contains(geo.Point(h['point'])) for h in control['heads']))

        square.walk = geo.Polygon()
        self.assertFalse(signals(square,lanes,loop,[]))

    def test_cross_traffic_stops_before_turn(self):
        streets = [geo.box(-40,-4,40,4),geo.box(-4,-40,4,40)]
        square = sample(roads=[(g,{}) for g in streets],
                        walks=[(geo.box(-40,-40,40,40).difference(geo.union_all(streets)),{})],
                        crossings=[(geo.box(6,-4,9,4),{}),(geo.box(-4,-9,4,-6),{})])
        square.survey.controls = [(i,geo.Point(p),dict(highway='crossing',crossing='traffic_signals'))
                                  for i,p in enumerate([(7,0),(0,-7)])]
        lanes = [dict(points=[(-40,0),(40,0)]),dict(points=[(0,-40),(0,40)])]
        control, = signals(square,lanes,[],[])
        first,second = control['stops']
        self.assertNotEqual(first['stage'],second['stage'])
        self.assertLess(max(first['at'],second['at']),40)

if __name__=='__main__':
    unittest.main()
