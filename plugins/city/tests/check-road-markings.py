"""Exercise the survey cooker's lane and direction templates."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import numpy as np
import shapely as geo
from shapely.geometry import LineString, box
from city.streets.markings import CrossingPlan, divider_path, lane_joins, split_offset
from city.streets.network import Road, StreetNetwork
from city.streets.wear import RoadWear, StreetSections
from city.terrain.mesh import STRIPE, YELLOW


class RoadMarkings(unittest.TestCase):
    def setUp(self):
        self.network = StreetNetwork([])

    def road(self, tags, width=8, center=0):
        return Road(LineString([(0, 0), (100, 0)]), 'minor', tags, 1, width,
                    surveyed=width, pavement_center=center)

    def test_untagged_two_way_follows_surveyed_pavement(self):
        paint = list(self.network.stripes(self.road({}, center=2)))
        yellow = [shape for shape, slot in paint if slot == YELLOW]
        self.assertEqual(len(yellow), 2)
        self.assertAlmostEqual(sum(shape.centroid.y for shape in yellow)/2, 2)

    def test_odd_lane_count_separates_opposing_traffic(self):
        paint = list(self.network.stripes(self.road({'lanes': '3'}, width=9)))
        self.assertEqual(sum(slot == YELLOW for _, slot in paint), 2)
        self.assertTrue(any(slot == STRIPE for _, slot in paint))

    def test_surveyed_asphalt_can_override_axis_surface_tag(self):
        paint = list(self.network.stripes(self.road({'surface': 'paving_stones'})))
        self.assertEqual(sum(slot == YELLOW for _, slot in paint), 2)

    def test_urban_trunk_with_sidewalks_omits_rural_shoulder_paint(self):
        road = self.road({'sidewalk:right':'separate','lanes':'2'})
        road.kind = 'trunk'
        self.assertFalse(any(slot==STRIPE for _,slot in self.network.stripes(road)))
        del road.tags['sidewalk:right']
        self.assertEqual(sum(slot==STRIPE for _,slot in self.network.stripes(road)),2)

    def test_authored_court_marking_policy_preserves_physical_lanes(self):
        from city.district import streets
        from city.survey import Survey
        from copy import deepcopy
        plan=dict(profiles={'lane':dict(width=7,lanes=2,speed=25,sidewalks=[2,2],laneMarkings=False)},
                  roads=[dict(name='Court',profile='lane',points=[[-60,0],[60,0]],culdesac=10)],metro={'road':'Court'})
        segments,road,walk,*_=streets(plan,Survey(2000))
        self.assertEqual(segments[0][1]['lane_markings'],'no')
        self.assertEqual(segments[0][1]['lanes'],'2')
        self.assertFalse(list(StreetSections(segments,road).patches(road,[])))
        marked=deepcopy(plan);marked['roads'][0]['laneMarkings']=True
        other,r,w,*_=streets(marked,Survey(2000))
        self.assertTrue(road.equals(r) and walk.equals(w))
        self.assertTrue(any(slot==YELLOW for _,slot in StreetSections(other,r).patches(r,[])))
        self.assertEqual(other[0][1]['maxspeed'],segments[0][1]['maxspeed'])
        marked['roads'][0]['laneMarkings']='no'
        with self.assertRaises(ValueError):streets(marked,Survey(2000))

    def test_explicit_narrow_two_lane_road_keeps_its_markings(self):
        paint = list(self.network.stripes(self.road({'lanes': '2'}, width=4.5)))
        self.assertEqual(sum(slot == YELLOW for _, slot in paint), 2)

    def test_divider_crosses_survey_seam_but_stops_before_curb(self):
        road = self.road({'lanes':'2'})
        slabs = [box(0,-2.25,40,2.25),box(40,-2.25,60,2.25),box(60,-.4,100,4)]
        network = StreetNetwork([road])
        paint = geo.union_all([p for p,k in network.patches(geo.union_all(slabs),[]) if k==YELLOW])
        for side in (-.13,.13):
            self.assertTrue(paint.covers(LineString([(5,side),(55,side)])))
        self.assertFalse(paint.intersects(box(61,-1,99,1)))

    def test_one_way_arrows_only_on_signed_inbound_lanes(self):
        road = self.road({'oneway':'-1','lanes':'2','turn:lanes':'left|through'})
        self.network.crossing_index = geo.STRtree([])
        self.network.driving = [road]
        self.network.centerlines = geo.STRtree([road.line])
        self.assertFalse(any(slot==YELLOW for _,slot in self.network.lane_paint(road)))
        self.assertEqual(self.network.counts['arrows'],0)
        cross = Road(LineString([(0,-15),(0,15)]),'minor',{},2,6)
        self.network.driving.append(cross)
        self.network.centerlines = geo.STRtree([road.line,cross.line])
        paint = list(self.network.lane_paint(road))
        arrows = [shape for shape,_ in paint if abs(shape.centroid.y)>1]
        self.assertEqual(len(arrows),2)
        self.assertLess(arrows[0].centroid.y*arrows[1].centroid.y,0)
        self.assertTrue(all(6<shape.centroid.x<13 for shape in arrows))
        self.assertEqual(self.network.counts['arrows'],2)
        del road.tags['turn:lanes']
        self.assertFalse(any(abs(p.centroid.y)>1 for p,_ in self.network.lane_paint(road)))

    def test_split_avenue_has_one_clear_junction_and_one_crosswalk_per_side(self):
        plan = CrossingPlan([(box(-20,-20,20,20),{})])
        west = Road(LineString([(-6,-30),(-6,30)]),'primary',dict(name='Main',oneway='yes'),1,10)
        east = Road(LineString([(6,30),(6,-30)]),'primary',west.tags,2,10)
        for z in (-9,9):
            # The axes bend towards the intersection, but each crossing
            # has two surveyed nodes at exactly the same street station.
            plan.crossing(np.array([-6,z]),np.array([.6,.8]),west,'signals')
            plan.crossing(np.array([6,z]),np.array([.6,-.8]),east,'signals')
        zones = list(plan.finish())
        self.assertEqual(len(zones),1)
        self.assertEqual(len(plan.paint),4)
        for stripe in plan.paint:
            self.assertAlmostEqual(stripe.bounds[2]-stripe.bounds[0],22)
            self.assertAlmostEqual(stripe.bounds[3]-stripe.bounds[1],.22)
        across = Road(LineString([(-40,0),(40,0)]),'primary',{'lanes':'3'},3,12)
        self.network.driving = [west,east,across]
        self.network.centerlines = geo.STRtree([r.line for r in self.network.driving])
        self.network.crossing_index = geo.STRtree(zones)
        paint = geo.union_all([g for g,_ in self.network.lane_paint(across)])
        self.assertFalse(paint.intersects(box(-11,-6,11,6)))
        for x in (-25,25):
            self.assertTrue(paint.intersects(LineString([(x,-6),(x,6)])))

    def test_divider_meets_across_lane_changes_and_reversed_surveys(self):
        a = self.road({'lanes':'3','lanes:forward':'2'},width=9,center=-.3)
        for coords in [[(100,0),(180,0)],[(180,0),(100,0)]]:
            b = Road(LineString(coords),'minor',{'lanes':'2'},2,8,pavement_center=.4)
            joins = lane_joins([a,b],set())
            for side in (-.13,.13):
                def lane(r,s):
                    return divider_path(r.line,r.pavement_center+split_offset(r),joins[id(r)],s)
                first = lane(a,side)
                reverse = coords[0][0]!=100
                second = lane(b,-side if reverse else side)
                self.assertAlmostEqual(first.coords[-1][1],second.coords[-1 if reverse else 0][1])
                self.assertAlmostEqual(first.coords[0][1],-1.8+side)

    def test_turn_arrows_clear_the_stop_bar(self):
        road = self.road({'oneway':'yes','lanes':'2','turn:lanes':'left|through'})
        cross = Road(LineString([(100,-15),(100,15)]),'minor',{},2,6)
        self.network.centerlines = geo.STRtree([road.line,cross.line])
        self.network.driving = [road,cross]
        stop = box(89,-5,104,5)
        self.network.crossing_index = geo.STRtree([stop])
        paint = list(self.network.lane_paint(road))
        self.assertEqual(self.network.counts['arrows'],2)
        self.assertTrue(all(g.disjoint(stop) for g,_ in paint))

    def test_playable_sections_align_wear_and_stop_paint_at_crossings(self):
        tags = {'highway':'primary','lanes':'2'}
        street = LineString([(0,0),(50,0),(100,0)])
        side = LineString([(50,-30),(50,0),(50,30)])
        surface = box(0,-2,100,6).union(box(46,-30,54,30))
        sections = StreetSections([(street,tags),(side,{'highway':'secondary'})],surface)
        wear = sections.wear()
        self.assertAlmostEqual(wear.origin[0,1],2)
        self.assertTrue(wear.stamps)
        crossing = box(20,-2,23,6)
        paint = list(sections.patches(surface,[(crossing,{})]))
        self.assertTrue(paint)
        for g,k in paint:
            self.assertEqual(k,YELLOW)
            self.assertTrue(g.disjoint(crossing) and g.disjoint(box(46,-30,54,30)))
        empty = StreetSections([(street,tags)],box(0,20,100,25)).wear()
        self.assertEqual(len(empty.streets),0)
        self.assertFalse(empty.stamps)

    def test_lane_wear_uses_the_surveyed_carriageway_center(self):
        road = self.road({}, center=2)
        wear = RoadWear([road])
        self.assertAlmostEqual(wear.origin[0,1], 2)
        self.assertAlmostEqual(wear.end[0,1], 2)
        self.assertAlmostEqual(wear.across[0,1], 0.25)

        wear = RoadWear([road],bus_lanes={road.identity})
        self.assertEqual(wear.lanes[0], 3)
        self.assertAlmostEqual(wear.across[0,1], 0.375)


if __name__=='__main__':
    unittest.main()
