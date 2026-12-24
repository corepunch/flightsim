#!/usr/bin/env python3
"""Verify actual authored working-class court addresses against the packed footway."""
import argparse,base64,collections,json,struct,sys,zlib
from pathlib import Path
import numpy as np
import shapely as geo
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city import district
from city.transport import Transport,TUNNEL

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--map',type=Path,default=ROOT/'games/harbor-district/data/maps/smena')
parser.add_argument('--plan',type=Path,default=ROOT/'games/harbor-district/maps/Smena.json')
a=parser.parse_args();plan=json.loads(a.plan.read_text())
names={'Ash Extension','Briar Extension'}
assert names<=set(plan['autoDistricts'])
survey=district.Survey(plan['sizeMeters']);city=district.plan_terrain(plan)
lines,road,walk,*_=district.streets(plan,survey);transport=Transport(plan,city)
reserve=geo.union_all([q for span in transport.spans if span.mode!=TUNNEL for q in span.quads()])
district.buildings(plan,survey,lines,road,walk,reserve)
routes=json.loads((a.map/'routes.json').read_text());raw=zlib.decompress(base64.b64decode(routes['pedestrians']['packed']),-15)
magic,n,edges,places=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1'
points=np.frombuffer(raw,dtype='<f4',count=2*n,offset=16).reshape((-1,2))
parent=list(range(n))
def root(i):
    while parent[i]!=i:parent[i]=parent[parent[i]];i=parent[i]
    return i
cursor=16+8*n
for _ in range(edges):
    u,v,*_=struct.unpack_from('<IIiB',raw,cursor);cursor+=13
    x,y=root(u),root(v)
    if x!=y:parent[x]=y
largest=collections.Counter(root(i) for i in range(n)).most_common(1)[0][0]
homes=[]
for _ in range(places):
    i,kind=struct.unpack_from('<IB',raw,cursor);cursor+=5
    if kind==0:homes.append(i)
assert cursor==len(raw)
home=np.array(homes);used=set();counts=collections.Counter();worst=0
for i,tag in enumerate(survey.tags):
    zone=tag.get('district')
    if zone not in names:continue
    entry=survey.addresses[i];assert entry is not None
    outside=np.array(entry.point.coords[0])-entry.inward*1.3
    distance=np.linalg.norm(points[home]-outside,axis=1);j=int(np.argmin(distance));node=int(home[j]);d=float(distance[j]);worst=max(worst,d)
    assert root(node)==largest and d<3 and node not in used,(zone,entry.point,d)
    used.add(node);counts[zone]+=1
assert counts=={'Ash Extension':19,'Briar Extension':19},counts
print(f'PASS: all {len(used)} genuine new court homes have distinct connected typed home nodes; maximum door approach {worst:.2f}m.')
