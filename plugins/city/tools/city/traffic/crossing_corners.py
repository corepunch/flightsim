"""Legal direct transitions between independently surveyed crossing and sidewalk strips.

The old public graph and signal stages are untouched. At a signed curb,
two certified strips sometimes meet without needing to turn through the
nominal center vertex. A real direct connector is allowed only if its
entire swept body lies on walk/crossing paving, does not step into the
active carriageway before the gate, and avoids final fixtures.
"""
from collections import defaultdict
import base64,struct,zlib
import numpy as np
import shapely as geo
from city.traffic.compact_walks import stamp
from city.traffic.routes import continuous

def fit(graph,walk,road,crossings,solids,public_count=None):
    nodes=np.asarray(graph['nodes'],'f4').astype('f8')
    n=len(nodes) if public_count is None else public_count
    edges=graph['edges'];compact=np.asarray(graph.get('compactWalks',[]),'u1')
    if len(compact)>len(edges):raise ValueError('Invalid compact passing table')
    near=defaultdict(list)
    for i,(a,b,w,flags) in enumerate(edges):
        if a>=n or b>=n:continue
        flag=int(flags)|(int(compact[i])<<2 if i<len(compact) else 0)
        back=((flag&5)<<1)|((flag&10)>>1)
        near[a].append((b,w,flag,back))
        near[b].append((a,w,back,flag))
    paving=walk.union(geo.union_all([g for g,t in crossings])) if crossings else walk
    safe=continuous(paving).buffer(-.38,quad_segs=3);geo.prepare(safe)
    road_inside=continuous(road).buffer(-.12,quad_segs=3);geo.prepare(road_inside)
    obstacles=geo.STRtree(solids)
    def offset(a,b,flag,w):
        d=nodes[b]-nodes[a];d/=np.linalg.norm(d)
        width=.68 if flag&1 else .60 if w<0 and flag&4 else 0.
        return width*np.array([-d[1],d[0]])
    result=[]
    for node,links in near.items():
        if not any(w>=0 for _,w,_,_ in links):continue
        center=nodes[node]
        for a,w0,_,incoming in links:
            for b,w1,outgoing,_ in links:
                if a==b or (w0<0)==(w1<0):continue
                x=center+offset(a,node,incoming,w0)
                y=center+offset(node,b,outgoing,w1)
                if np.linalg.norm(x-y)<.025:continue
                line=geo.LineString([x,y])
                # If an endpoint is the center, the original center waypoint
                # is already exact. Only a genuine corner changes geometry.
                if line.distance(geo.Point(center))<.10:continue
                if not safe.covers(line) or road_inside.intersects(line) or obstacles.query(line,predicate='dwithin',distance=.38).size:continue
                result.append((a,node,b))
    return sorted(set(result))

def encode(rows,packet):
    if not rows:return None
    data=b''.join(struct.pack('<III',*q)for q in rows)
    raw=zlib.decompress(base64.b64decode(packet['packed']),-15)
    compact=base64.b64decode(packet.get('compactWalks',{}).get('bits',''))
    return dict(version=1,sourceStamp=stamp(raw),compactStamp=stamp(compact),count=len(rows),packed=base64.b64encode(data).decode('ascii'))
