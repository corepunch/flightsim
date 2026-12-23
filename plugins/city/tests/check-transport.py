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
