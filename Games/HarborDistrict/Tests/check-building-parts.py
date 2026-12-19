"""Small synthetic surveys for use, street orientation and stacked roof parts."""
from pathlib import Path
import struct
import sys
from types import SimpleNamespace
import unittest

import numpy as np
import shapely as geo

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Tools'))
from city.buildings.architecture import Style
from city.buildings.compiler import BuildingCompiler, is_hotel
from city.buildings.recess import Recess
from city.buildings.storefronts import Layout
from city.terrain.lighting import Skyline
from city.terrain.mesh import City


class SurveyDimensions(unittest.TestCase):
    def test_rectangular_grid_edges(self):
        low = np.array([-100,-50])
        city = City(low,np.arange(21*41).reshape(21,41))
        self.assertEqual(city.cell(low),0)
        self.assertEqual(city.cell(-low),1)
        self.assertAlmostEqual(city.elevation(-low),8.6)
        self.assertAlmostEqual(city.elevation([97.5,47.5]),8.39)
        sky = Skyline(low,[])
        self.assertEqual(sky.ground_light().shape,(101,201))
        self.assertEqual(sky.samples(np.array([[100,10,50,0,1,0]]),city)[0,0],1)


class BuildingParts(unittest.TestCase):
    def setUp(self):
        self.base = geo.box(1,1,29,21)
        self.survey = SimpleNamespace(uses=[],ways=[],doors=geo.STRtree([]),main_doors=set(),open_roof=lambda t:False,
            building=lambda p:{'building':'yes'})
        self.compiler = self.make_compiler()

    def make_compiler(self,poi=()):
        city = City(np.zeros(2),np.arange(64).reshape(8,8))
        roads = [(geo.LineString([(0,0),(30,0)]),'minor')]
        return BuildingCompiler(city,dict(landuse=[],poi=poi,water=[]),roads,self.survey,[])

    def test_wide_frontages_form_complete_lots(self):
        for width,platted,count in ((28,False,1),(46,False,2),(68,False,3),(46,True,1),(68,True,1)):
            city = City(np.zeros(2),np.zeros((20,20)))
            road = geo.LineString([(0,0),(90,0)])
            block = geo.box(1,1,width+1,21)
            door = geo.Point(1+width//2,1)
            self.survey.doors = geo.STRtree([door])
            self.survey.building = lambda p:{'tourism':'hotel','platted':platted}
            compiler = BuildingCompiler(city,dict(landuse=[],poi=[],water=[]),[(road,'minor')],self.survey,[])
            compiler.register(0,block,31,0)
            lots = []
            def capture(poly,bottom,top,plan):
                lots.append(plan)
                self.assertEqual(poly,plan.footprint)
                self.assertEqual(top,plan.top)
            compiler.collision = capture
            compiler.build(0,block,31,0)
            self.assertEqual(len(lots),count)
            self.assertTrue(geo.union_all([p.footprint for p in lots]).equals(block))
            self.assertAlmostEqual(sum(p.footprint.area for p in lots),block.area)
            self.assertEqual(len({p.seed for p in lots}),count)
            self.assertTrue(all(p.width>=15 for p in lots))
            self.assertEqual(sorted(p.floors for p in lots),list(range(9,9+count)))
            self.assertEqual(sorted(p.top for p in lots),[31+j*compiler.storey for j in range(count)])
            self.assertEqual(sum(len(p.entrances) for p in lots),1)
            for p in lots:
                for x in p.entrances:
                    self.assertGreaterEqual(min(x,p.width-x),2.5)
                    self.assertLess(door.distance(geo.Point(p.point(x,0))),.001)

    def test_split_setback_and_overhead_clearance(self):
        block = geo.box(1,1,47,21)
        road = geo.LineString([(0,0),(60,0)])
        for overhead in ([],[block]):
            city = City(np.zeros(2),np.zeros((20,20)))
            compiler = BuildingCompiler(city,dict(landuse=[],poi=[],water=[]),[(road,'minor')],self.survey,[])
            compiler.register(0,block,31,0)
            compiler.overhead = geo.STRtree(overhead)
            compiler.build(0,block,31,0)
            self.assertEqual(sorted(h for _,h,_ in compiler.skyline),
                             [31,31 if overhead else 31+compiler.storey])
            self.assertEqual([p.recess for p in compiler.arcades],[] if overhead else [Recess.INSET])

    def test_split_clears_doors_on_both_sides_of_recessed_block(self):
        block = geo.Polygon([(0,0),(23,0),(46,0),(46,20),(26,20),(26,12),
                             (18,12),(12,12),(12,20),(0,20)])
        self.survey.doors = geo.STRtree([geo.Point(23,0),geo.Point(18,12)])
        compiler = self.make_compiler()
        compiler.register(0,block,28,0)
        _,_,loops = compiler.structures[0]
        walls = list(compiler.wall_neighbors(loops,0))
        lots = compiler.lots(block,walls,{},-1,28,28,1)
        self.assertEqual(len(lots),2)
        self.assertTrue(geo.union_all([p for p,_ in lots]).equals(block))
        for poly,sides in lots:
            self.assertGreater(poly.bounds[2]-poly.bounds[0],15)
            for a,b,_ in sides:
                self.assertTrue(block.boundary.covers(geo.LineString([a,b])))

    def test_hotel_point_inside_generic_outline(self):
        self.survey.uses = [(geo.Point(6,7),{'tourism':'hotel'})]
        compiler = self.make_compiler()
        def hotel():
            tags,_,_ = BuildingCompiler.volume(compiler,0,self.base,18,0,np.zeros(4))
            return is_hotel(tags)
        self.assertTrue(hotel())
        self.survey.building = lambda p:{'building':'yes','building:use':'office'}
        self.assertFalse(hotel())

    def test_apartment_use(self):
        for tags,expected in [({'building':'apartments'},8),
                              ({'building':'yes','building:use':'residential'},8),
                              ({'building':'apartments','building:part':'office'},0),
                              ({'building':'apartments','tourism':'hotel'},6)]:
            self.survey.building = lambda p:tags
            compiler = self.make_compiler()
            compiler.register(0,self.base,18,0)
            compiler.build(0,self.base,18,0)
            data, = compiler.cells.values()
            self.assertEqual(data[19],expected,tags)

    def test_hotel_and_ground_floor_tenant(self):
        self.survey.doors = geo.STRtree([geo.Point(15,1)])
        restaurant = {'amenity':'restaurant'}
        self.survey.building = lambda p:{'building':'yes','tourism':'hotel'}
        for tenant in (False,True):
            self.survey.uses = [(geo.Point(6,7),restaurant)] if tenant else []
            compiler = self.make_compiler()
            compiler.register(0,self.base,18,0)
            compiler.build(0,self.base,18,0)
            data, = compiler.cells.values()
            self.assertEqual(data[16],Style.MODERN)
            self.assertEqual(data[19],6)  # RegionalBuilding.Use.hotel
            if not tenant:
                plan = compiler.frontage(self.base,[(np.array([1.,1.]),np.array([29.,1.]),0,True)],
                                         {},1,-1,18,Style.MODERN,False,18)[1]
                entrance = compiler.entrance(plan,compiler.tags[0])
                header = struct.Struct('<fffBBfH')
                core_l,core_r,_,_,canopy,projection,count = header.unpack_from(entrance)
                self.assertTrue(core_r>core_l and canopy and projection>1)
                layouts = [bay[3] for bay in struct.iter_unpack('<fffBBBB',entrance[header.size:])]
                self.assertEqual(len(layouts),count)
                self.assertEqual(layouts.count(Layout.DOUBLE),1)
                self.assertIn(Layout.PLATE,layouts)

    def test_roof_and_facade_records_are_independent(self):
        from city.buildings.facades import DistrictBuildings
        for roof in (False,True):
            for facade in (False,True):
                tags = {'building':'apartments'}
                if roof:
                    tags['roof:material'] = 'zinc'
                if facade:
                    tags['building:colour'] = '#234567'
                self.survey.building = lambda p:tags
                compiler = DistrictBuildings(self.compiler.city,dict(landuse=[],poi=[]),
                    [(geo.LineString([(0,0),(30,0)]),'minor')],self.survey,[])
                compiler.register(0,self.base,18,0)
                compiler.build(0,self.base,18,0)
                data, = compiler.cells.values()
                self.assertEqual(data[19],8 | (32 if roof else 0) | (64 if facade else 0))
                records = bytes([1,0,0,0])*roof + bytes.fromhex('032345670000')*facade
                self.assertEqual(data[24:24+len(records)],records)
                self.assertEqual(struct.unpack_from('<H',data,24+len(records))[0],4)

    def test_building_types_do_not_generate_labels(self):
        from city.buildings.facades import DistrictBuildings
        args = (self.compiler.city,dict(landuse=[],poi=[],water=[]),
                [(geo.LineString([(0,0),(30,0)]),'minor')],self.survey,[])
        plan = SimpleNamespace(secondary=False,shop=False)
        compiler = DistrictBuildings(*args)
        for kind in ('university','college','school'):
            tags = dict(building=kind,shops=[])
            self.assertEqual(compiler.facade(tags,plan),b'')
            tags['building:colour'] = '#234567'
            packet = compiler.facade(tags,plan)
            self.assertEqual(packet[1:],bytes.fromhex('2345670000'))

    def test_retail_outline_without_a_tenant_point(self):
        from city.buildings.facades import DistrictBuildings
        from city.buildings.premises import Premises
        compiler = DistrictBuildings(self.compiler.city,dict(landuse=[],poi=[],water=[]),
                                    [(geo.LineString([(0,0),(30,0)]),'minor')],self.survey,[])
        edges = [(np.array([1.,1.]),np.array([29.,1.]),0,True)]
        for source in ({'building':'retail'},{'building':'shop'},{'building:use':'shop'},
                       {'building':'office','building:part':'retail'}):
            tags = dict(source,shops=[])
            style,shop = compiler.style(self.base,tags,1)
            plan = compiler.frontage(self.base,edges,tags,1,-1,12,style,shop,12)[1]
            self.assertEqual(compiler.premises(plan,tags),[(1.,Premises.SHOP,'Shop')])
            data = compiler.entrance(plan,tags)
            layouts = [row[3] for row in struct.iter_unpack('<fffBBBB',data[struct.calcsize('<fffBBfH'):])]
            self.assertIn(Layout.SIDELIGHTS,layouts)
            self.assertEqual(layouts.count(Layout.DOUBLE),1)
        for source in ({'building':'commercial'},{'building':'retail','level':'1'},
                       {'building':'retail','building:part':'office'},{'building':'shop','shop':'vacant'}):
            self.assertFalse(compiler.style(self.base,dict(source,shops=[]),1)[1])

    def test_shop_entrances_belong_to_their_own_wall(self):
        from city.buildings.facades import DistrictBuildings
        edges = [(np.array([a,1]),np.array([b,1]),-1,True) for a,b in [(1,11),(14,29)]]
        plan = SimpleNamespace(side_tags={0:{4:{'entrance':'main'}},
                                          1:{3:{'entrance':'shop'},8:{'entrance':'shop'}}},
                               side_entrances={1:(3,8)})
        def businesses(shops):
            return DistrictBuildings.street_businesses(plan,0,edges,dict(shops=shops))
        self.assertEqual(list(businesses([])),[1])
        self.assertEqual(len(businesses([])[1]),1)
        cafe = geo.Point(17,2),dict(amenity='cafe')
        self.assertEqual(businesses([cafe]),{0:[],1:[cafe]})
        for entry in plan.side_tags[1].values():
            entry['level'] = '2'
        self.assertEqual(businesses([]),{})

    def test_missing_shop_entries(self):
        from city.buildings.architecture import street_plan
        from city.buildings.storefronts import BAKERY, BOUTIQUE, CAFE, SHOWROOM
        edges = [(np.array([1.,1.]),np.array([29.,1.]),0,True)]
        self.survey.doors = geo.STRtree([geo.Point(10,1)])
        plan = self.compiler.frontage(self.base,edges,{},4,-1,18,Style.STUCCO,True,18)[1]
        plan.recess = Recess.FLUSH
        def build():
            data = street_plan(plan,self.compiler.ground,self.compiler.atlas,
                               joinery=(CAFE,BOUTIQUE,SHOWROOM,BAKERY))
            rows = list(struct.iter_unpack('<fffBBBB',data[struct.calcsize('<fffBBfH'):]))
            self.assertTrue(all(a[1]<=b[0] for a,b in zip(rows,rows[1:])))
            return [(round((a+b)/2,3),layout) for a,b,_,layout,*_ in rows if 12<=layout<32]
        doors = build()
        self.assertEqual([x for x,_ in doors],[3.5,9,17.5,24.5])
        self.assertEqual(doors[0][1],Layout.DOUBLE)
        self.assertEqual(doors[-1][1],Layout.SIDE_DOOR)
        self.assertEqual(plan.entrances,(9,))
        self.assertEqual(build(),doors)

    def test_coincident_shops_keep_room_for_a_door(self):
        from city.buildings.premises import SurveyBuildings
        tags = dict(shops=[(geo.Point(0,1),dict(shop='bakery'))]*3)
        plan = SimpleNamespace(secondary=False,shop=True,left=np.zeros(2),
                               along=np.array([1,0]),width=9,entrance=None)
        ends = [plan.width*f for f,_,_ in SurveyBuildings.premises(plan,tags)]
        self.assertEqual(len(ends),3)
        self.assertTrue(all(b-a>=2.5 for a,b in zip([0]+ends,ends)))

    def test_shop_doors_clear_arcade_piers_and_reserved_openings(self):
        from city.buildings.architecture import shop_entries
        from city.buildings.storefronts import CAFE
        plan = SimpleNamespace(width=10,columns=[5],column_half=.27)
        doors = list(shop_entries(plan,[CAFE],[1],[(0,8)],[]))
        self.assertEqual(len(doors),1)
        a,b,_ = doors[0]
        self.assertTrue(0<a<b<4.73 or 5.27<a<b<8)
        self.assertFalse(list(shop_entries(plan,[CAFE],[1],[(4.6,5.4)],[])))

    def test_doors_stay_on_their_own_wall(self):
        edges = [(np.array([1.,1.]),np.array([29.,1.]),0,True)]
        def frontage():
            return self.compiler.frontage(self.base,edges,{},4,-1,18,Style.STUCCO,False,18)[1]
        def doors(plan):
            data = self.compiler.entrance(plan,{})
            rows = struct.iter_unpack('<fffBBBB',data[struct.calcsize('<fffBBfH'):])
            return [(a+b)/2 for a,b,_,layout,*_ in rows if 12<=layout<=32]
        self.survey.doors = geo.STRtree([geo.Point(9,.3)])
        self.assertFalse(doors(frontage()))
        self.survey.doors = geo.STRtree([geo.Point(2,1),geo.Point(11,1),geo.Point(13,.3)])
        self.survey.main_doors.add((11,1))
        plan = frontage()
        self.assertEqual(plan.entrance,10)
        np.testing.assert_allclose(doors(plan),[1,10])
        self.survey.doors = geo.STRtree([geo.Point(2,1)])
        split = [(np.array([2.,1.]),np.array([29.,1.]),0,True),
                 (np.array([1.,1.]),np.array([2.,1.]),0,True)]
        self.assertEqual(len(self.compiler.frontage_edges(split)),1)
        np.testing.assert_allclose(doors(frontage()),[1])
        self.assertFalse(self.make_compiler([(geo.Point(15,.3),'shop')]).style(self.base,{},1)[1])

    def test_shop_fronts_keep_surveyed_doors_and_complete_only_the_mesh(self):
        from city.buildings.facades import DistrictBuildings
        edges = [(np.array([1.,1.]),np.array([29.,1.]),0,True)]
        tags = dict(shops=[(geo.Point(x,3),dict(shop='bakery')) for x in (4,10,20)])
        args = (self.compiler.city,dict(landuse=[],poi=[],water=[]),
                [(geo.LineString([(0,0),(30,0)]),'minor')],self.survey,[])
        compiler = DistrictBuildings(*args)
        for entries in ([],[10],[10,23]):
            self.survey.doors = geo.STRtree([geo.Point(x,1) for x in entries])
            plan = compiler.frontage(self.base,edges,tags,4,-1,18,Style.STUCCO,True,18)[1]
            data = compiler.entrance(plan,tags)
            rows = list(struct.iter_unpack('<fffBBBB',data[struct.calcsize('<fffBBfH'):]))
            self.assertTrue(any(layout<12 for _,_,_,layout,*_ in rows))
            doors = [(a+b)/2 for a,b,_,layout,*_ in rows if layout>=12]
            np.testing.assert_allclose(sorted(plan.entrances),[x-1 for x in entries])
            self.assertEqual(len(doors),3)
            self.assertTrue(all(layout<=Layout.SIDE_DOOR for _,_,_,layout,*_ in rows))
            for x in entries:
                self.assertAlmostEqual(min(abs(d-(x-1)) for d in doors),0,places=5)
            ends = [plan.width*f for f,_,_ in compiler.premises(plan,tags)]
            for left,right in zip([0]+ends,ends):
                self.assertEqual(sum(left<=d<right for d in doors),1)

    def test_parking_deck_keeps_separate_pedestrian_openings(self):
        self.survey.building = lambda p:dict(building='parking')
        self.survey.doors = geo.STRtree([geo.Point(6,1)])
        self.survey.door_tags = [dict(entrance='yes',door='no')]
        self.compiler.register(0,self.base,18,0)
        self.compiler.build(0,self.base,18,0)
        data, = self.compiler.cells.values()
        self.assertEqual(data[19],4)
        self.assertIn(bytes([35,0,0,0]),data)
        self.assertFalse(self.compiler.openings.area)

    def test_side_entrances_survive_the_main_frontage_choice(self):
        edges = [(np.array([1.,1.]),np.array([29.,1.]),0,True),
                 (np.array([29.,1.]),np.array([29.,21.]),0,True)]
        self.survey.doors = geo.STRtree([geo.Point(6,1),geo.Point(29,13),geo.Point(29,17)])
        self.survey.main_doors.add((6,1))
        index,plan = self.compiler.frontage(self.base,edges,{},1,-1,18,Style.STUCCO,False,18)
        self.assertEqual((index,plan.entrances,plan.side_entrances),(0,(5,),{1:(12,16)}))

    def test_storefront_recess_matches_collision(self):
        edges = [(np.array([1.,1.]),np.array([29.,1.]),0,True)]
        for cover,kind in (('no',Recess.FLUSH),('arcade',Recess.ARCADE),('yes',Recess.INSET)):
            self.survey.ways = [(1,geo.LineString([(1,2),(29,2)]),dict(highway='footway',covered=cover))]
            self.survey.ways.append((2,geo.LineString([(1,.5),(29,.5)]),dict(highway='footway',covered='yes')))
            compiler = self.make_compiler()
            plan = compiler.frontage(self.base,edges,{},4,-1,18,Style.STUCCO,True,18)[1]
            self.assertEqual(plan.recess,kind)
            self.assertEqual(compiler.entrance(plan,{})[12],kind)
            solids = []
            compiler.solid = lambda poly,low,high: solids.append((poly,low,high))
            compiler.collision(self.base,-1,18,plan)
            body = geo.union_all([poly for poly,low,high in solids if low<1<high])
            self.assertAlmostEqual(body.intersection(geo.LineString([(16,1),(16,20)])).length,19-kind.depth)
            self.assertEqual(bool(plan.columns),kind==Recess.ARCADE)
            plan.depth = 0
            self.assertEqual(Recess.covered_walk(plan,compiler.covered),Recess.FLUSH)

    def test_upper_floor_has_windows_but_no_street_entrance(self):
        shape = geo.box(3,3,14,15)
        self.survey.building = lambda p:{'building':'house','building:levels':'2','building:min_level':'1'}
        self.compiler.register(0,shape,7,3.5)
        self.compiler.build(0,shape,7,3.5)
        self.assertEqual(self.compiler.counts['frontage'],0)
        self.assertGreater(self.compiler.counts['secondary elevations'],0)
        self.assertEqual(self.compiler.solids,1)

    def test_long_and_parallel_walls_have_windows(self):
        plan = SimpleNamespace(style=Style.STUCCO,secondary=False,along=np.array([0,1]),width=20,shop=False,floors=3)
        windows = self.compiler.side_windows
        # A second road alone used to glaze the entire 16 m apartment end.
        for secondary in (False,True):
            plan.secondary = secondary
            self.assertFalse(windows(plan,{},np.array([1,1]),np.array([17,1]),16))
            self.assertTrue(windows(plan,{},np.array([1,1]),np.array([1,21]),20))
        plan.secondary = False
        plan.floors = 5
        for width in (12,16):
            self.assertTrue(windows(plan,{},np.array([1,1]),np.array([1+width,1]),width))
        self.assertFalse(windows(plan,{},np.array([1,1]),np.array([11,1]),10))
        plan.floors = 3
        self.assertTrue(windows(plan,{},np.array([1,1]),np.array([29,1]),28))
        self.assertTrue(windows(plan,{},np.array([29,21]),np.array([1,21]),28))


if __name__=='__main__':
    unittest.main()
