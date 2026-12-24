#!/usr/bin/env python3
"""Exact map-pack preservation and physically supported new public path plants.

Run against paired same-source cooked maps with/without publicPathGreens.
"""
import json,struct,zlib,sys
from pathlib import Path


def world(path):
    raw=path.read_bytes();m,n,k=struct.unpack_from('<4sII',raw);assert m==b'VIL8';j=12
    for _ in range(n):c,=struct.unpack_from('<H',raw,j);j+=9+c*29
    roads=raw[12:j];rows=[]
    for _ in range(k):
        kind,=struct.unpack_from('<I',raw,j);size=32 if kind==12 else 25
        rows.append(raw[j:j+size]);j+=size
    return roads,rows,raw[j:]


def terrain(path):
    raw=path.read_bytes();magic,x,z,n=struct.unpack_from('<4siiI',raw);assert magic==b'VTP4' and x==z
    cols=-x*2//100;sizes=struct.unpack_from(f'<{cols*cols}I',raw,16);j=16+4*len(sizes)
    relief=zlib.decompress(raw[j:j+n],-15);j+=n;packets=[]
    for size in sizes:packets.append(raw[j:j+size]);j+=size
    assert j==len(raw)
    return x,z,cols,relief,packets


def inside(p,ring):
    # Standard parity test, only strict interior samples are used.
    x,z=p;result=False
    for (a,b),(c,d) in zip(ring,ring[1:]+ring[:1]):
        if (b>z)!=(d>z) and x<(c-a)*(z-b)/(d-b)+a:result=not result
    return result


def grass_support(t,x,z):
    ox,oz,cols,relief,tiles=t;ix=int((x-ox)//5);iz=int((z-oz)//5)
    tile_x,tile_z=ix//20,iz//20;data=zlib.decompress(tiles[tile_z*cols+tile_x],-15)
    step,rings,_,_,_,_,ramps=struct.unpack_from('<B6H',data);assert step==5
    j=13+20*ramps;slot=data[j+(iz%20)*20+ix%20];j+=400
    if slot==255:
        origin_x,origin_z=ox+tile_x*100,oz+tile_z*100
        for _ in range(rings):
            k,c=struct.unpack_from('<BH',data,j);j+=3
            ring=[(a/256+origin_x,b/256+origin_z) for a,b in struct.iter_unpack('<HH',data[j:j+c*4])];j+=c*4
            if inside((x,z),ring):slot=k;break
    assert slot==71,('Expected actual lawn support',x,z,slot)
    i=iz*(cols*20+1)+ix;values=[struct.unpack_from('<h',relief,2*(i+k))[0] for k in (0,1,cols*20+1,cols*20+2)]
    assert len(set(values))==1,('Expected flat physical lawn',x,z,values)
    return values[0]*.01


def main(base,after):
    for name in ('routes.json','activity.json','traffic.bin','elevated-rail.json','radar.jpg','landcover.png','terrain.plan','buildings.bin','buildings.plan'):
        assert (base/name).read_bytes()==(after/name).read_bytes(),name
    a,b=(json.loads((root/'layout.json').read_text()) for root in (base,after));added=b.pop('publicPathGreens');assert a==b
    expected=[q for s in added for q in s['fixtures']];assert expected
    assert sum(s['clusters'] for s in added)==2 and len(expected)==6
    old,new=(world(root/'world.bin') for root in (base,after));assert old[0]==new[0] and old[2]==new[2]
    assert old[1]==new[1][:len(old[1])] and len(new[1])-len(old[1])==len(expected)
    t=terrain(after/'terrain.plan')
    for raw,row in zip(new[1][len(old[1]):],expected):
        kind,x,y,z,yaw,scale,variant=struct.unpack('<I5fB',raw)
        assert kind==27 and variant==row['variant'] and abs(yaw-row['yaw'])<1e-5 and abs(scale-row['scale'])<1e-5
        assert abs(x-row['point'][0])<1e-4 and abs(z-row['point'][1])<1e-4
        assert abs(y-grass_support(t,x,z))<1e-6
    print('PASS: 6 new low shrubs in 2 real public-path groups on flat actual lawn; every old fixture, wire, route, parking, terrain, collision and facade packet byte-identical.')


if __name__=='__main__':main(*map(Path,sys.argv[1:]))
