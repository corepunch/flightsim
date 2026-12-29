#!/usr/bin/env python3
"""Verify physical WALK posts against every signed crossing in the cooked district."""
import argparse
import json
from pathlib import Path
import struct
import sys
import shapely as geo
from shapely import affinity
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.district import geometry


def physical_posts(path):
    data=(path/'world.bin').read_bytes()
    tag,spans,num=struct.unpack_from('<4sII',data)
    if tag not in (b'VIL8',b'VIL7',b'VIL6'):
        raise ValueError(f'Unsupported world format: {tag}')
    off=12
    for _ in range(spans):
        count=struct.unpack_from('<H',data,off)[0]
        off+=9+count*29 if tag==b'VIL8' else 8+count*25
    centers=[];bodies=[]
    for _ in range(num):
        kind,x,y,z,yaw,scale=struct.unpack_from('<I5f',data,off)
        off+=32 if kind==12 else 25
        if kind!=7:continue
        half=.06*scale
        centers.append(geo.Point(x,z))
        bodies.append(affinity.rotate(geo.box(x-half,z-half,x+half,z+half),-yaw,origin=(x,z),use_radians=True))
    return geo.STRtree(centers),bodies


def audit(plan,path,before=None):
    rows=json.loads((path/'routes.json').read_text())
    controls=rows['signals'];walks=rows['walks']
    ids={w for c in controls for w in c['walks']}
    signed=geo.STRtree([geo.LineString(walks[w][:len(walks[w])//2+1]) for w in sorted(ids)])
    physical,bodies=physical_posts(path)
    g=geometry(json.loads(plan.read_text()))
    old=json.loads((before/'routes.json').read_text())['signals'] if before else None
    if old is not None:assert len(old)==len(controls)
    seen=set();minimum=float('inf');roadgap=float('inf');moved=0;vehicle=0;ped=0
    for i,c in enumerate(controls):
        if old is not None:
            assert c['walks']==old[i]['walks'] and c['stops']==old[i]['stops']
            assert len(c['heads'])==len(old[i]['heads'])
        for j,h in enumerate(c['heads']):
            p=geo.Point(h['point']);ix=physical.query(p,'dwithin',.003)
            assert len(ix)==1 and int(ix[0]) not in seen,(i,j,'missing or shared physical signal',h)
            k=int(ix[0]);seen.add(k);post=bodies[k]
            if old is not None:
                prior=old[i]['heads'][j]
                assert (h['stage'],h['travel'])==(prior['stage'],prior['travel'])
                if h['stage']!=-1:assert h==prior
                else:moved+=h['point']!=prior['point']
            if h['stage']!=-1:vehicle+=1;continue
            ped+=1;line=signed.geometries[signed.nearest(post)];d=post.distance(line)
            gap=post.distance(g.road);minimum=min(minimum,d);roadgap=min(roadgap,gap)
            assert d>.68+.24+.019,(i,j,'signed through corridor blocked',h,d)
            assert g.walk.contains(post) and gap>.20,(i,j,'pole off pavement',h,gap)
    assert len(physical.geometries)==len(seen) and ped and vehicle and ids
    print(f'{len(controls)} controllers / {len(ids)} signed crossings; {ped} pedestrian + {vehicle} vehicle posts '
          f'accounted for. Worst pedestrian post surface: {minimum:.3f}m from signed axis, {roadgap:.3f}m from road.'
          +(f' {moved} pedestrian heads moved; all stages, connections, faces and vehicle heads identical.' if old else ''))


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('map',type=Path);parser.add_argument('plan',type=Path);parser.add_argument('--before',type=Path)
    a=parser.parse_args();audit(a.plan,a.map,a.before)
