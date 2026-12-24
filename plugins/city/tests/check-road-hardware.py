#!/usr/bin/env python3
import sys
import unittest
from pathlib import Path

import numpy as np
import shapely as geo
from shapely import affinity

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.streets.network import StreetNetwork, Road
from city.streets.wear import RoadWear
from city.terrain.mesh import STRIPE, YELLOW
from city.transport import TUNNEL, VIADUCT
from city.streets.hardware import DRAIN,MANHOLE_A,MANHOLE_B,CLEARANCE,place_hardware,road_hardware_exclusions


def fixture(rotate=0,walks=True):
    lines=[geo.LineString([(0,0),(220,0)]),geo.LineString([(0,-35),(0,35)]),
           geo.LineString([(110,-35),(110,35)]),geo.LineString([(220,-35),(220,35)])]
    tags=dict(highway='residential',name='Test',lanes='2',sidewalk='both')
    road_shapes=[g.buffer(4,cap_style='flat') for g in lines]
    road=geo.union_all(road_shapes);walk=road.buffer(2).difference(road) if walks else geo.Polygon()
    crossing=geo.box(116.5,-4,118.5,4)
    center_paint=geo.box(7,-.11,213,.11)
    # Flat road and one real curb cut by a driveway at the west approach.
    ramp=[(14,-4,0,-1,2.2)]
    if rotate:
        transform=lambda g:affinity.rotate(g,rotate,origin=(0,0))
        road,walk,crossing,center_paint=map(transform,[road,walk,crossing,center_paint])
        lines=list(map(transform,lines))
        p=transform(geo.Point(ramp[0][:2]));q=transform(geo.Point(0,-1));ramp=[(*p.coords[0],*q.coords[0],2.2)]
    roads=[Road(g,'residential',tags.copy(),100+i,8,surveyed=8) for i,g in enumerate(lines)]
    street=StreetNetwork(roads)
    forbidden=road_hardware_exclusions([(center_paint,YELLOW)],[crossing],ramp,[],[],None,road)
    return street,road,walk,forbidden


def bake(rotate=0,walks=True,grade=lambda p:np.zeros(len(p))):
    street,road,walk,forbidden=fixture(rotate,walks)
    wear=RoadWear(street.driving);n=len(wear.stamps)
    old=[(a.wkb,k,c.tobytes(),uv.tobytes()) for a,k,c,uv in wear.stamps]
    records=place_hardware(wear,street,road,walk,grade,forbidden,43)
    assert old==[(a.wkb,k,c.tobytes(),uv.tobytes()) for a,k,c,uv in wear.stamps[:n]]
    assert len(wear.index.geometries)==len(wear.stamps)
    return records,wear.stamps[n:],road,walk,forbidden


class RoadHardware(unittest.TestCase):
    def test_actual_surfaces_and_constraints(self):
        rows,stamps,road,walk,blocked=bake()
        self.assertTrue(any(row[0]==DRAIN for row in rows))
        self.assertTrue(any(row[0] in (MANHOLE_A,MANHOLE_B) for row in rows))
        for (kind,c,n,u,w,h,_,_),(outline,*_) in zip(rows,stamps):
            env=outline.buffer(CLEARANCE,join_style='mitre')
            self.assertTrue(road.covers(env));self.assertFalse(walk.intersects(outline))
            self.assertFalse(blocked.query(env,predicate='intersects').size)
            if kind==DRAIN:
                self.assertLess(road.boundary.distance(geo.Point(c+n*(w+.11))),1e-6)
                self.assertTrue(walk.covers(geo.Point(c+n*(w+.29))))

    def test_deterministic(self):
        def signature():return [(g.wkb,k,c.tobytes(),uv.tobytes()) for g,k,c,uv in bake()[1]]
        self.assertEqual(signature(),signature())

    def test_rotated_geometry(self):
        original=bake()[0];rotated=bake(31)[0]
        self.assertEqual(len(original),len(rotated))
        theta=np.radians(31);R=np.array([[np.cos(theta),-np.sin(theta)],[np.sin(theta),np.cos(theta)]])
        for a,b in zip(original,rotated):
            self.assertEqual(a[0],b[0]);self.assertTrue(np.allclose(R@a[1],b[1]))
            if a[0]==DRAIN:self.assertTrue(np.allclose(R@a[2],b[2]))

    def test_no_invented_curb(self):
        rows=bake(walks=False)[0]
        self.assertFalse(any(row[0]==DRAIN for row in rows))
        self.assertTrue(any(row[0] in (MANHOLE_A,MANHOLE_B) for row in rows))

    def test_ground_grade_and_driveway_exclusions(self):
        from types import SimpleNamespace
        from collections import namedtuple
        road=geo.box(0,0,50,12)
        overhead=geo.box(4,4,8,7);below=geo.box(20,4,24,7)
        Span=namedtuple('Span','mode quads')
        transport=SimpleNamespace(spans=[Span(VIADUCT,lambda:[overhead]),Span(TUNNEL,lambda:[below])])
        # Ground asphalt beneath a tunnel is still ground asphalt; the
        # projected elevated road's footprint cannot get a false deck stamp.
        blocked=road_hardware_exclusions([],[],[(32,0,0,-1,1.8)],[],[],transport,road)
        self.assertTrue(blocked.query(geo.Point(6,5),predicate='intersects').size)
        self.assertFalse(blocked.query(geo.Point(22,5),predicate='intersects').size)
        self.assertTrue(blocked.query(geo.Point(32,.3),predicate='intersects').size)
        self.assertFalse(blocked.query(geo.Point(32,2),predicate='intersects').size)

    def test_downhill_approach(self):
        # Crossfall of 2.5% sends water into the south-side gutter on the
        # horizontal street; only that curb gets an inlet at its junctions.
        rows=bake(grade=lambda p:np.asarray(p)[:,1]*.025)[0]
        corner=[r for r in rows if r[0]==DRAIN and abs(r[1][1])<4 and abs(r[2][1])>.99
                and min(abs(r[1][0]-x) for x in (0,110,220))<20]
        self.assertTrue(corner)
        self.assertTrue(all(r[1][1]<0 for r in corner))


if __name__=='__main__':unittest.main()
