#!/usr/bin/env python3
"""Regressions for physical lane signal grouping, independent of the cooker."""
from pathlib import Path
import sys
import unittest
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.traffic.signals import incoming_groups,signals
from city.traffic.walk_supports import fit_walk_supports
from city.play import Streets
from city.survey import Survey


class SignalGroups(unittest.TestCase):
    def test_shared_lane_turns_receive_one_safe_stop(self):
        lanes=[geo.LineString([(-50,0),(0,0),(50,0)]),
               geo.LineString([(-50,.06),(-5,.06),(0,-5),(0,-50)]),
               geo.LineString([(-50,-.05),(-5,-.05),(0,5),(0,50)])]
        result=incoming_groups(lanes,[(0,42),(1,39),(2,30)])
        self.assertEqual(len(result),1)
        p,u,stops=result[0]
        np.testing.assert_allclose(p,[-20,-.05],atol=.07)
        self.assertTrue(all(d<=[42,39,30][i] for i,d in stops))
        self.assertTrue(all(abs(d-30)<.2 for i,d in stops))

    def test_adjacent_lanes_opposing_approaches_and_crossing_are_distinct(self):
        lanes=[geo.LineString([(-50,0),(50,0)]),
               geo.LineString([(-50,3),(50,3)]),
               geo.LineString([(50,0),(-50,0)]),
               geo.LineString([(0,-50),(0,50)])]
        self.assertEqual(len(incoming_groups(lanes,[(i,40) for i in range(4)])),4)

    def test_transitive_near_neighbours_cannot_merge_adjacent_channels(self):
        lanes=[geo.LineString([(-50,z),(50,z)]) for z in (0,.8,1.6)]
        self.assertEqual(len(incoming_groups(lanes,[(i,40) for i in range(3)])),2)

    def test_parallel_after_turn_only_is_not_shared_incoming_lane(self):
        lanes=[geo.LineString([(-50,0),(50,0)]),
               geo.LineString([(-30,-20),(-15,-20),(-10,0),(50,0)])]
        second=lanes[1].project(geo.Point(4,0))
        result=incoming_groups(lanes,[(0,31),(1,second)])
        self.assertEqual(len(result),2)

    def test_group_conflicts_are_union_not_first_itinerary_only(self):
        road=geo.union_all([geo.box(-40,-5,40,5),geo.box(-5,-40,5,40)])
        survey=Survey()
        cross=[(geo.box(-10,-5,-7,5),{}),(geo.box(-5,-10,5,-7),{})]
        survey.controls=[(i,g.centroid,dict(highway='crossing',crossing='traffic_signals'))
                         for i,(g,_) in enumerate(cross)]
        square=Streets(survey,[],road,geo.box(-40,-40,40,40).difference(road),cross,[])
        routes=[dict(points=[(-40,1.8),(40,1.8)]),
                dict(points=[(-40,1.83),(-4,1.83),(1.8,7),(1.8,40)]),
                dict(points=[(-1.8,-40),(-1.8,40)])]
        control,=signals(square,routes,[],[])
        stops={s['flow']:s for s in control['stops']}
        self.assertEqual(len(stops),3)
        self.assertEqual(stops[0]['stage'],stops[1]['stage'])
        self.assertNotEqual(stops[0]['stage'],stops[2]['stage'])
        self.assertAlmostEqual(stops[0]['at'],stops[1]['at'],delta=.05)
        self.assertEqual(len(control['heads']),2)

    def test_walk_posts_leave_both_lanes_clear_on_their_own_bank(self):
        road=geo.box(-40,-5,40,5)
        survey=Survey();square=Streets(survey,[],road,road.buffer(6).difference(road),
                                      [(geo.box(-2,-5,2,5),{})],[])
        survey.controls=[(0,geo.Point(0,0),dict(highway='crossing',crossing='traffic_signals'))]
        route=[dict(points=[(-40,1.8),(40,1.8)])]
        path=[(0,-9),(0,-5),(0,-1),(0,3),(0,6),(0,9)]
        control,=signals(square,route,[path+path[-2:0:-1]],[])
        # A nearby real sidewalk lane/merge is not merely another zebra.
        # New posts must not newly obstruct any of its legal profiles.
        old=[h['point'][:] for h in control['heads'] if h['stage']==-1]
        nodes=[];edges=[]
        for x,z in old:
            sign=-1 if x<0 else 1;j=len(nodes)
            nodes.extend([(x+.40*sign,z-1.6),(x+.40*sign,z+1.6)])
            edges.append([j,j+1,-1,3])
        fit_walk_supports(square,[path+path[-2:0:-1]],[],[control],dict(nodes=nodes,edges=edges))
        self.assertEqual(control['walks'],[0])
        self.assertEqual([x['flow'] for x in control['stops']],[0])
        heads=[h for h in control['heads'] if h['stage']==-1]
        self.assertEqual(len(heads),2)
        for h,looking in zip(heads,(-1,1)):
            x,z=h['point']
            self.assertGreater(z*looking,0)
            np.testing.assert_allclose(h['travel'],[0,looking],atol=.001)
            post=geo.box(x-.06,z-.06,x+.06,z+.06)
            for (a,b,_,_) in edges:
                ordinary=geo.LineString([nodes[a],nodes[b]])
                if all(ordinary.distance(geo.box(xx-.06,zz-.06,xx+.06,zz+.06))>.24 for xx,zz in old):
                    self.assertGreater(ordinary.distance(post),.24)
            self.assertTrue(square.walk.contains(post))
            self.assertGreaterEqual(road.distance(post),.23)
            for lane in (-.68,.68):
                self.assertGreater(geo.LineString([(lane,-9),(lane,9)]).distance(post),.24)

    def test_projected_overpass_has_no_ground_signal(self):
        road=geo.box(-40,-5,40,5)
        survey=Survey();square=Streets(survey,[],road,road.buffer(6).difference(road),
                                      [(geo.box(-3,-5,3,5),{})],[])
        survey.controls=[(0,geo.Point(0,0),dict(highway='crossing',crossing='traffic_signals'))]
        routes=[dict(points=[(-40,1.8),(40,1.8)]),
                dict(points=[(-40,1.8),(40,1.8)],heights=[9,9]),
                dict(points=[(-40,1.8),(40,1.8)],heights=[-8,-8])]
        control,=signals(square,routes,[],[],elevation=lambda p:0)
        self.assertEqual([x['flow'] for x in control['stops']],[0])
        self.assertEqual(len(control['heads']),1)


if __name__=='__main__':unittest.main()
