#!/usr/bin/env python3
"""Private edge hedges must remain late, parcel-fitted and address safe."""
import argparse
from copy import deepcopy
import base64
import json
from pathlib import Path
import struct
import sys
from types import SimpleNamespace
import unittest
import zlib

import numpy as np
import shapely as geo
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'plugins/city/tools'))
from city.survey import Survey
from city.neighborhoods import Site
from city.landscape import foliage_outline, BUSH_HEIGHT
from city.private_hedges import furnish,fixture_envelope
from city.decorations import catalog
from audit_fixtures import world_fixtures


class PrivateHedges(unittest.TestCase):
    def fixture(self):
        survey=Survey(200);survey.public_parks=[];survey.private_driveways=[];survey.entrance_paths=[]
        sites=[];doors=[]
        for x in (-40.,15.):
            shape=geo.Polygon([(x,0),(x+22,0),(x+22,14),(x,14)])
            site=Site(shape,'villa',2,'flat',3.25,'Beverly Ridge',shape.buffer(5,join_style='mitre'))
            sites.append(site);doors.append(geo.Point(x+11,0))
            survey.entrance_paths.append(geo.box(x+10,-8,x+12,0))
            survey.private_driveways.append(geo.box(x+.7,-8,x+5.4,0))
        survey.infill_sites=sites;survey.set_buildings([(s.shape,{'building':s.use}) for s in sites]);survey.doors=geo.STRtree(doors)
        road=geo.box(-95,-17,95,-10);walk=geo.box(-95,-10,95,-8)
        grass=geo.union_all([s.parcel for s in sites]).difference(road.union(walk));survey.cover=[(grass,'grass')]
        plan=dict(seed=3871,urbanDesign={'privateEdgeHedges':{'Beverly Ridge':8}},autoDistricts={'Beverly Ridge':{}})
        city=SimpleNamespace(elevation=lambda at:np.zeros(np.shape(at)[:-1]))
        return [plan,survey,road,walk,city,[],[],[],[],None,[]]

    def test_complete_row_and_stable_parcel_order(self):
        args=self.fixture();props,meta,counts=furnish(*args)
        self.assertTrue(props and meta,(counts,props));self.assertEqual(sum(len(q['centers']) for q in meta),len(props))
        self.assertTrue(all(3<=len(q['centers'])<=5 and q['height']<.9 and q['length']<=7.2 for q in meta))
        for row in props:
            h=foliage_outline(row)
            self.assertTrue(any(s.parcel.covers(h.buffer(.25,quad_segs=3)) for s in args[1].infill_sites))
            self.assertGreater(h.distance(args[3]),.72)
            self.assertFalse(any(h.dwithin(g,.60) for g in args[1].private_driveways))
            self.assertFalse(any(h.intersects(g) for g in args[1].entrance_paths))
        args[1].infill_sites.reverse()
        self.assertEqual((props,meta,counts),furnish(*args))
        self.assertEqual(args[6:9],[[],[],[]])

    def test_existing_clear_graph_and_obstacles_win(self):
        args=self.fixture();args[9]=dict(nodes=[[-90,-4.2],[90,-4.2]],edges=[[0,1,-1,3]],dwell=[])
        self.assertEqual(furnish(*args)[0],[])
        args=self.fixture();args[7]=[geo.box(-95,-6,95,-2)]
        self.assertEqual(furnish(*args)[0],[])
        args=self.fixture();args[4]=SimpleNamespace(elevation=lambda at:np.asarray(at)[...,0])
        self.assertEqual(furnish(*args)[0],[])

    def test_whole_city_cap(self):
        survey=Survey(2000);survey.public_parks=[];survey.private_driveways=[];survey.entrance_paths=[]
        sites=[];doors=[]
        for i in range(36):
            x=-720.+i*40
            # Keep the generated frontage's first edge and orientation.
            shape=geo.Polygon([(x,0),(x+22,0),(x+22,14),(x,14)])
            district='Beverly Ridge' if i<18 else 'North Vista'
            sites.append(Site(shape,'villa',2,'flat',3.25,district,shape.buffer(5,join_style='mitre')))
            doors.append(geo.Point(x+11,0));survey.entrance_paths.append(geo.box(x+10,-8,x+12,0))
        survey.infill_sites=sites;survey.set_buildings([(s.shape,{'building':s.use}) for s in sites]);survey.doors=geo.STRtree(doors)
        road=geo.box(-900,-17,900,-10);walk=geo.box(-900,-10,900,-8)
        survey.cover=[(geo.union_all([s.parcel for s in sites]),'grass')]
        plan=dict(seed=3871,urbanDesign={'privateEdgeHedges':{'Beverly Ridge':20,'North Vista':20}},
                  autoDistricts={'Beverly Ridge':{},'North Vista':{}})
        city=SimpleNamespace(elevation=lambda at:np.zeros(np.shape(at)[:-1]))
        props,meta,counts=furnish(plan,survey,road,walk,city,[],[],[],[],None,[])
        self.assertEqual(len(meta),13);self.assertLessEqual(len(props),65)
        self.assertGreater(counts['counts'].get('city cap',0),0)

    def test_disabled_and_invalid_config(self):
        args=self.fixture();args[0]['urbanDesign']={};self.assertEqual(furnish(*args),([],[],{}))
        args=self.fixture();args[0]['urbanDesign']['privateEdgeHedges']['Beverly Ridge']=21
        with self.assertRaises(ValueError):furnish(*args)


def world_records(data):
    magic,spans,count=struct.unpack_from('<4sII',data);offset=12
    assert magic in (b'VIL6',b'VIL7',b'VIL8')
    for _ in range(spans):
        n=struct.unpack_from('<H',data,offset)[0];offset+=9+n*29 if magic==b'VIL8' else 8+n*25
    prefix=data[12:offset];records=[]
    for _ in range(count):
        kind=struct.unpack_from('<I',data,offset)[0];size=32 if kind==12 else 25
        records.append(data[offset:offset+size]);offset+=size
    return magic,spans,prefix,records,data[offset:]


def packed_check(before,after,plan):
    # Compare native payload bytes, not just model totals. Old ordinal order,
    # transport and utility cable indices must be kept exactly intact.
    old=world_records((before/'world.bin').read_bytes());new=world_records((after/'world.bin').read_bytes())
    assert old[:3]==new[:3] and old[4]==new[4] and old[3]==new[3][:len(old[3])]
    appended=new[3][len(old[3]):];assert appended
    for name in ('terrain.plan','buildings.plan','buildings.bin','activity.json','routes.json','traffic.bin','elevated-rail.json','radar.jpg','landcover.png','missions.json'):
        assert (before/name).read_bytes()==(after/name).read_bytes(),name
    a=json.loads((before/'layout.json').read_text());b=json.loads((after/'layout.json').read_text())
    rows=b.pop('privateHedges');fit=b.pop('privateHedgeFit');assert a==b
    expected=[(p,scale,q['variant'],q['yaw']) for q in rows for p,scale in zip(q['centers'],q['scale'])]
    assert len(expected)==len(appended)==fit['counts']['new shrubs']
    assert len(rows)==fit['counts']['fitted homes'] and 0<len(rows)<=13 and all(3<=len(q['centers'])<=5 for q in rows)
    for record,(p,s,variant,yaw) in zip(appended,expected):
        kind,x,y,z,angle,size,model=struct.unpack('<I5fB',record)
        assert kind==27 and model==variant and np.allclose([x,z,angle,size],[*p,yaw,s],rtol=0,atol=.0002)
        assert BUSH_HEIGHT[model]*size<.9
    # Validate actual old cooked pedestrian network, passing corridors and
    # dwell links independently from the pre-pack fit's graph representation.
    routes=json.loads((before/'routes.json').read_text());graph=routes['pedestrians'];raw=zlib.decompress(base64.b64decode(graph['packed']),-15)
    magic,n,e,k=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1'
    points=np.frombuffer(raw,'<f4',count=2*n,offset=16).reshape(-1,2)
    links=np.frombuffer(raw,dtype=[('a','<u4'),('b','<u4'),('walk','<i4'),('lanes','u1')],count=e,offset=16+8*n)
    paths=list(geo.linestrings(points[np.column_stack((links['a'],links['b']))]))
    paths.extend(geo.LineString(q[:len(q)//2+1]) for q in routes['walks'] if len(q)>=2)
    paths.extend(geo.LineString([points[int(q[0])],q[2:4]]) for q in graph.get('dwell',{}).get('anchors',[]))
    paths.extend(geo.points(points))
    index=geo.STRtree(paths)
    hulls=[foliage_outline(dict(kind='bush',point=p,scale=s,variant=v,yaw=yaw)) for p,s,v,yaw in expected]
    assert not index.query(hulls,predicate='dwithin',distance=1.19).size
    # Independently reread actual earlier native shrub/decoration/tree fixtures.
    models=json.loads((ROOT/'games/harbor-district/data/street-props/decorations.json').read_text())
    records=catalog()
    originals=[fixture_envelope(r,records) for r in world_fixtures(before/'world.bin',models) if r['kind'] in ('bush','tree','palm','decoration')]
    assert not geo.STRtree(originals).query(hulls,predicate='dwithin',distance=.275).size
    pairs=geo.STRtree(hulls).query(hulls,predicate='intersects');assert not any(i!=j for i,j in zip(*pairs))
    # Exact reconstructed current generated parcels and accepted access, no
    # synthetic property map or moved gates/driveways.
    from city.district import geometry
    g=geometry(plan);sites={}
    for site in g.survey.infill_sites:
        if site.use=='villa':sites.setdefault(site.district,[]).append(site)
    cursor=0
    for row in rows:
        matches=[s for s in sites[row['district']] if np.linalg.norm(np.asarray(s.shape.centroid.coords[0])-row['home'])<.001]
        assert len(matches)==1;site=matches[0]
        for hull in hulls[cursor:cursor+len(row['centers'])]:
            assert site.parcel.covers(hull.buffer(.25,quad_segs=3)) and g.grass.covers(hull.buffer(.25,quad_segs=3))
            assert site.parcel.boundary.distance(hull)<=.65 and g.walk.distance(hull)>.72 and g.road.distance(hull)>.8
            assert not any(hull.dwithin(d,.60) for d in g.survey.private_driveways)
            assert not any(hull.dwithin(p,.50) for p in g.survey.entrance_paths)
        cursor+=len(row['centers'])
    print(f'PASS: {len(rows)} real homes / {len(appended)} appended native bush records, original world prefix and cable trailer exact, 10 original map files byte-identical; actual parcel and {len(paths)} pedestrian segments clear. {fit}')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--before',type=Path);parser.add_argument('--after',type=Path)
    parser.add_argument('--plan',type=Path,default=ROOT/'games/harbor-district/maps/Smena.json')
    args=parser.parse_args();result=unittest.TextTestRunner().run(unittest.defaultTestLoader.loadTestsFromTestCase(PrivateHedges));assert result.wasSuccessful()
    if args.before or args.after:
        assert args.before and args.after;packed_check(args.before,args.after,json.loads(args.plan.read_text()))
