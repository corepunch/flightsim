#!/usr/bin/env python3
"""Surveyed leisure leaves: actual PWN places/dwell, physical promenade and normal choice eligibility."""
import argparse,base64,collections,heapq,json,math,struct,zlib
from pathlib import Path
import numpy as np
import shapely as geo
ROOT=Path(__file__).resolve().parents[3]
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--map',type=Path,default=ROOT/'games/harbor-district/data/maps/smena')
parser.add_argument('--plan',type=Path,default=ROOT/'games/harbor-district/maps/Smena.json')
args=parser.parse_args(); plan=json.loads(args.plan.read_text())
sites=plan.get('waterfront',{}).get('headlandAmenities',[])
if not sites:print('No authored headland leisure sites.');raise SystemExit(0)
g=json.loads((args.map/'routes.json').read_text())['pedestrians'];raw=zlib.decompress(base64.b64decode(g['packed']),-15)
magic,n,e,k=struct.unpack_from('<4sIII',raw)
assert magic==b'PWN1' and len(raw)==16+8*n+13*e+5*k
xy=np.frombuffer(raw,dtype='<f4',count=2*n,offset=16).reshape(-1,2).astype(float)
o=16+8*n
edges=[struct.unpack_from('<IIiB',raw,o+13*i) for i in range(e)];o+=13*e
places=[struct.unpack_from('<IB',raw,o+5*i) for i in range(k)]
place_set=set(places);adj=collections.defaultdict(list);degree=collections.Counter();parents=list(range(n))
def root(i):
    while parents[i]!=i:parents[i]=parents[parents[i]];i=parents[i]
    return i
for a,b,w,_ in edges:
    degree[a]+=1;degree[b]+=1;parents[root(a)]=root(b)
    if w<0:
        d=math.dist(xy[a],xy[b]);adj[a].append((b,d));adj[b].append((a,d))
raw_dwell=g['dwell']['anchors'];wait_nodes={a for a,*_ in raw_dwell}
# Only real public footway geometry counts. The candidate must not travel
# across sand; compare the leaf and its endpoint to the authored path inset.
paving=geo.union_all([geo.LineString(row['points']).buffer(row['width']/2,cap_style='round') for row in plan['paths']]).buffer(-.38,quad_segs=2).buffer(.005)
through=geo.STRtree([geo.LineString([xy[a],xy[b]]) for a,b,w,_ in edges if w<0 and a not in wait_nodes and b not in wait_nodes])
parks=[(i,xy[i]) for i,t in places if t==3]
def mix(x):
    x=(x^(x>>16))&0xffffffff;x=x*0x7feb352d&0xffffffff;x^=x>>15;x=x*0x846ca68b&0xffffffff;return (x^(x>>16))&0xffffffff

def choose(origin,seed):
    accepted=[]
    for i,point in parks:
        d=math.dist(xy[origin],point)
        if 24<=d<=155 and root(origin)==root(i):
            accepted.append(((mix(seed^i)%10000)/10000+abs(d-76)/105,i))
    # Python's stable min preserves the original packed place order on tie.
    return min(accepted,key=lambda row:row[0])[1] if accepted else -1

def route_length(origin,target):
    # A legitimate ordinary route; no gated crossing is needed for either
    # promenade walk. Native hosted check will actually advance an actor.
    queue=[(0.,origin)];best={origin:0.}
    while queue:
        d,i=heapq.heappop(queue)
        if d!=best[i] or d>135:continue
        if i==target:return d
        for j,cost in adj[i]:
            nd=d+cost
            if nd<best.get(j,math.inf) and nd<=135:best[j]=nd;heapq.heappush(queue,(nd,j))
    return math.inf

for site in sites:
    foci={tuple(p) for p in site.get('shadeSeats',[])}|{tuple(f['point']) for f in site.get('facilities',[]) if f['kind'] in {'parkPergola','picnicTable','beachShower','beachChanging'}}
    goals=[(i,(x,z)) for i,t,x,z in raw_dwell if t==3 and (x,z) in foci]
    assert len(goals)>=max(2,len(foci)//2) and len({f for _,f in goals})==len(goals),(site['name'],goals)
    for i,focus in goals:
        assert (i,3) in place_set and degree[i]==1 and len(adj[i])==1
        p=geo.Point(xy[i]);assert .25<p.distance(geo.Point(focus))<=15
        assert paving.covers(p) and paving.covers(geo.LineString([xy[i],xy[adj[i][0][0]]])),(site['name'],i,'unwalkable sand')
        assert not through.query(p,predicate='dwithin',distance=1.329).size,(site['name'],i,'unsafe through-strip dwell')
        assert any(t in (0,1,2,4) and root(j)==root(i) and 24<=math.dist(xy[j],xy[i])<=155 for j,t in places),(site['name'],i,'no normal origin')
    # Try the same origin/seed eligibility as the native regression. A true
    # destination merely listed in the binary is not proof of actual choice.
    witness=None
    for goal,focus in goals:
        origins=np.flatnonzero((np.linalg.norm(xy-xy[goal],axis=1)>=24)&(np.linalg.norm(xy-xy[goal],axis=1)<=95))
        for origin in origins:
            if degree[origin]<2:continue
            seed=next((s for s in range(128) if choose(int(origin),s)==goal),None)
            if seed is None:continue
            length=route_length(int(origin),goal)
            if 24<=length<=135:
                witness=(int(origin),goal,seed,round(length,2));break
        if witness:break
    assert witness,(site['name'],'no ordinary native-chooser candidate')
    print(site['name'],len(goals),'real safe recreation leaves of',len(foci),'actual amenities; choice/route witness',witness)
print('PASS: actual headland leisure leaves, paved approaches, safe dwell and normal local selection.')
