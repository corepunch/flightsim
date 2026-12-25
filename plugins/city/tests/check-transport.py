#!/usr/bin/env python3
"""Authored metro road profiles; no runtime build or proprietary files needed."""
from pathlib import Path
import json
import struct
import unittest
import sys
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.district import plan_terrain
from city.transport import Transport,TUNNEL,SUSPENSION

ROOT=Path(__file__).resolve().parents[3]

class TransportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.plan=json.loads((ROOT/'games/harbor-district/maps/Smena.json').read_text())
        cls.city=plan_terrain(cls.plan);cls.transport=Transport(cls.plan,cls.city)
        cls.water=geo.union_all([geo.Polygon(r['points']) for r in cls.plan['surfaces'] if r['kind']=='water'])
        cls.road=geo.union_all([geo.LineString(r['points']).buffer(cls.plan['profiles'][r['profile']]['width']/2,cap_style='flat') for r in cls.plan['roads']])

    def test_port_fortune_relief_and_terraces(self):
        height=self.city.elevation
        # The Ocean Downtown bluff crests inland; the level rail and beach
        # are working surfaces, not places to add a cosmetic wave.
        core,bluff,promenade=height([(500,-240),(700,-240),(830,-240)])
        self.assertAlmostEqual(core,0)
        self.assertGreater(bluff-max(core,promenade),3.5)
        self.assertGreater(height((700,-300))-promenade,6.0)
        self.assertAlmostEqual(promenade,0)
        rail=[(x,z) for x in range(-490,491,10) for z in (-4,0,4)]
        self.assertLess(np.max(np.abs(height(rail))),.011)
        west,saddle,east=height([(-200,-800),(0,-800),(100,-800)])
        self.assertGreater(min(west,east)-saddle,2.0)
        # Actual district road polylines, not control-point finite differences.
        worst=0.
        for road in self.plan['roads']:
            line=geo.LineString(road['points'])
            d=np.linspace(0,line.length,int(np.ceil(line.length/2))+1)
            xy=geo.get_coordinates(geo.line_interpolate_point(line,d))
            worst=max(worst,np.max(abs(np.diff(height(xy)))/np.diff(d)))
        self.assertLessEqual(worst,.10)

    def test_grade_and_real_tunnel(self):
        for way,data in self.transport.ways:
            delta=np.diff(data[:,:2],axis=0)
            self.assertLessEqual(np.max(abs(np.diff(data[:,2]))/np.linalg.norm(delta,axis=1)),.13)
        tunnel,=[s for s in self.transport.spans if s.mode==TUNNEL]
        p=tunnel.samples
        sides=[p[:,:2]+sign*p[:,3:5]*tunnel.width/2 for sign in (-1,1)]
        for side in sides:
            self.assertGreaterEqual(np.min(self.city.elevation(side)-p[:,2]),5.9)
        summit=min(p,key=lambda q:abs(q[0]+120))
        self.assertGreater(self.city.elevation(summit[:2])-summit[2],12)
        self.assertLess(self.transport.deep_cut.intersection(self.road).area,1)

    def test_real_bridge_and_ramp_profiles(self):
        bridge,=[s for s in self.transport.spans if s.mode==SUSPENSION]
        cover=geo.union_all(bridge.quads())
        self.assertGreater(self.water.intersection(cover).area/cover.area,.7)
        self.assertAlmostEqual(np.linalg.norm(bridge.samples[-1,:2]-bridge.samples[0,:2]),230)
        self.assertEqual(bridge.width,18)
        main,*other=self.transport.ways
        p=main[1]
        # All named matched taper fixtures must have the same continuous
        # deck profile as the adjacent main road even where terrain differs.
        for way,s in other:
            if way['lanes']!=1:continue
            self.assertEqual(way['trafficDirection'],'forward')
            taper=s[s[:,5]<.999]
            want=np.interp(taper[:,0],p[:,0],p[:,2])
            self.assertLess(np.max(abs(taper[:,2]-want)),.01)
            self.assertGreater(geo.union_all([q for span in self.transport.spans if span.owner==way['name'] for q in span.quads()]).intersection(
                geo.union_all([q for span in self.transport.spans if span.owner==main[0]['name'] for q in span.quads()])).area,5)
        for span in self.transport.spans:
            data=span.packet(self.city)
            n,w,lanes,slot,mode=struct.unpack_from('<HfBBB',data)
            self.assertEqual(len(data),9+29*n)
            self.assertEqual((lanes,slot,mode),(span.lanes,1,span.mode))
            self.assertAlmostEqual(w,span.width,places=5)

    def test_no_old_northern_through_stubs(self):
        roads={r['name']:geo.LineString(r['points']) for r in self.plan['roads']}
        ways={w['name']:p for w,p in self.transport.ways}
        main=ways['North Ridge Expressway'];bridge=ways['Atlantic Suspension Crossing']
        centerline=geo.LineString(main[:,:2])
        self.assertEqual(centerline.intersection(roads['West Belt']),geo.Point(main[0,:2]))
        for name in ('East Local','Ocean Drive'):
            self.assertTrue(centerline.disjoint(roads[name]),name+' retained an uncontrolled crossing')
        self.assertEqual(geo.Point(ways['East Local Exit'][-1,:2]),geo.Point(roads['East Local'].coords[0]))
        road_end=geo.Point(roads['Ocean Drive'].coords[0])
        self.assertEqual(roads['West Ridge'].intersection(roads['Ocean Drive']),road_end)
        # Same center, grade and tangent at an adjoining four-lane span.
        # This welds both lane and shoulder cross-sections, rather than
        # depending on a ground road beneath them to hide a corner wedge.
        self.assertTrue(np.allclose(main[-1],bridge[0],atol=1.e-5))
        self.assertTrue(np.allclose(main[0,3:5],[1,0],atol=1.e-5))

    def test_near_grade_viaduct_landings(self):
        # The deck is continuous across the main/bridge connection, but
        # old north shoulder terrain rose 11cm above it and showed through.
        self.assertTrue(self.transport.render_cut.covers(geo.Point(832,-979)))
        self.assertFalse(self.transport.cut.covers(geo.Point(832,-979)))
        self.assertTrue(self.transport.render_cut.covers(geo.Point(830,-456)))
        self.assertTrue(self.transport.render_cut.disjoint(geo.Point(920,-700)))
        for span in self.transport.spans:
            if span.landings is not None:
                packet=span.packet(self.city)
                self.assertEqual([bool(packet[9+29*i+28]&8) for i in range(len(span.samples))],list(span.landings))

    def test_south_bridge_lands_before_ocean_drive(self):
        # The old low viaduct's guardrail crossed a real parallel lane, and
        # vehicles would have had barely 1m underneath the bridge. Merge at
        # ground grade *before* footprints overlap, not by ignoring rails.
        ordinary=next(r for r in self.plan['roads'] if r['name']=='Ocean Drive')
        road=geo.LineString(ordinary['points']).buffer(self.plan['profiles'][ordinary['profile']]['width']/2,cap_style='flat')
        approach=self.transport.spans[-1]
        overlap=0
        for i,q in enumerate(approach.quads()):
            if q.intersection(road).area<.05:continue
            overlap+=1
            stations=approach.samples[i:i+2]
            self.assertLess(float(np.max(abs(stations[:,2]-self.city.elevation(stations[:,:2])))),.2)
            self.assertTrue(approach.landings[i])
        self.assertGreater(overlap,4)
        # These are the two measured Ocean Heights T crossing strips in
        # the established district, not interchangeable with a highway merge.
        deck=geo.union_all(approach.quads())
        for z in (-509.183,-490.817):
            self.assertGreater(deck.distance(geo.LineString([(818,z),(842,z)])),1.3)

    def test_wayfinding_matches_real_routes(self):
        from city.wayfinding import compile_wayfinding
        from city.transport import posted_kph
        art,posts=compile_wayfinding(self.plan,self.transport)
        self.assertEqual(len(art['boards']),13)
        self.assertEqual(len(art['markings']),6)
        self.assertEqual(len(posts),17)
        self.assertLess(sum(len(r['vertices']) for r in art['markings']),900)
        limits={w['name']:posted_kph(w) for w,_ in self.transport.ways}
        authored=self.plan['transportWayfinding']['signs']
        for signs,record in zip(authored,art['boards']):
            if record['kind']=='speed':self.assertEqual(record['limit'],limits[signs['way']])
        # A fake cross-median arrow or a backwards one-way sign is a cook
        # error, rather than a misleading label visible in the game.
        import copy
        bad=copy.deepcopy(self.plan)
        next(s for s in bad['transportWayfinding']['signs'] if s['way']=='East Local Entrance')['direction']='backward'
        with self.assertRaises(ValueError):compile_wayfinding(bad,self.transport)
        bad=copy.deepcopy(self.plan)
        next(s for s in bad['transportWayfinding']['markings'] if s['kind']=='straight-exit')['exitWay']='East Local Entrance'
        with self.assertRaises(ValueError):compile_wayfinding(bad,self.transport)

    def test_transport_radar_draw(self):
        import tempfile
        from city.output import chart
        from PIL import Image
        with tempfile.TemporaryDirectory() as d:
            path=Path(d)
            chart(path,[self.road],[],[(self.water,'water')],[],
                  frame=geo.box(*self.city.low,*-self.city.low),transport=self.transport)
            with Image.open(path/'radar.jpg') as image:
                self.assertEqual(image.size,(1024,1024))
                # The actual expressway and bridge are drawn into the map,
                # including terrain-cut and elevated road segments.
                x,z=((np.array([500,-972])-self.city.low)/(-2*self.city.low)*1024).astype(int)
                a=np.array(image.getpixel((x,z)))
                self.assertGreater(a.min(),205)
                x,z=((np.array([920,-700])-self.city.low)/(-2*self.city.low)*1024).astype(int)
                b=np.array(image.getpixel((x,z)))
                self.assertGreater(b.min(),185)

if __name__=='__main__':unittest.main()
