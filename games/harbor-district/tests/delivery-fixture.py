"""Derive delivery-world review walkers from the current real PWN pack.
No fixed graph indexes or inserted paths. The review uses actual native HWorld.
"""
import argparse, base64, collections, json, math, struct, zlib
from pathlib import Path

def cross(a,b):return a[0]*b[1]-a[1]*b[0]
def sub(a,b):return a[0]-b[0],a[1]-b[1]
def inside(p,ring):
    return sum((a[1]>p[1])!=(b[1]>p[1]) and p[0]<(b[0]-a[0])*(p[1]-a[1])/(b[1]-a[1])+a[0] for a,b in zip(ring,ring[1:]+ring[:1]))%2!=0
def crossing_length(a,b,ring):
    v=sub(b,a);at=[0.,1.]
    for c,d in zip(ring,ring[1:]+ring[:1]):
        w=sub(d,c);den=cross(v,w)
        if abs(den)<1e-10:continue
        t,u=cross(sub(c,a),w)/den,cross(sub(c,a),v)/den
        if 0<t<1 and 0<=u<=1:at.append(t)
    at=sorted(set(at));length=0
    for s,t in zip(at,at[1:]):
        q=(a[0]+v[0]*(s+t)/2,a[1]+v[1]*(s+t)/2)
        if inside(q,ring):length+=(t-s)*math.hypot(*v)
    return length

def fixture(routes):
    data=json.loads(routes.read_text());row=data['yardService'];rings=row['crossingRings'];assert len(rings)==1
    ring=rings[0];b=zlib.decompress(base64.b64decode(data['pedestrians']['packed']),-15)
    magic,n,e,p=struct.unpack_from('<4sIII',b);assert magic==b'PWN1' and len(b)==16+8*n+13*e+5*p
    nodes=list(struct.iter_unpack('<ff',b[16:16+8*n]));edges=list(struct.iter_unpack('<IIiB',b[16+8*n:16+8*n+13*e]));adj=collections.defaultdict(list)
    lo=(min(q[0] for q in ring)-4,min(q[1] for q in ring)-4);hi=(max(q[0] for q in ring)+4,max(q[1] for q in ring)+4)
    for a,c,w,flags in edges:
        if w<0 and all(lo[i]<=nodes[k][i]<=hi[i] for k in (a,c) for i in (0,1)):
            adj[a].append(c);adj[c].append(a)
    # Choose the shortest existing path spanning the crossing from its two
    # actual nearby public shoulders; avoid fake nodes or paths through yard.
    candidates=[]
    for start in adj:
        if inside(nodes[start],ring):continue
        queue=collections.deque([(start,[start],0.,0.)]);seen={start}
        while queue:
            a,path,length,span=queue.popleft()
            if span>5 and not inside(nodes[a],ring):
                if len(path)>3:candidates.append((length,path,span))
                continue
            for c in adj[a]:
                if c in seen:continue
                distance=math.dist(nodes[a],nodes[c]);total=length+distance
                if total>20:continue
                seen.add(c);queue.append((c,path+[c],total,span+crossing_length(nodes[a],nodes[c],ring)))
    assert candidates,'No real walking fixture spanning private public-sidewalk crossing'
    # Stable path, choose shortest then longest true in-ring crossing.
    length,path,span=min(candidates,key=lambda x:(x[0],-x[2],x[1]));points=[nodes[k] for k in path]
    if points[0]>points[-1]:points.reverse();path.reverse()
    return dict(walkerRoute=points,walkerNodes=path,crossingLength=span,pathLength=length)

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('map',type=Path);p.add_argument('out',type=Path);a=p.parse_args();d=fixture(a.map/'routes.json');a.out.write_text(json.dumps(d)+'\n');print('Actual PWN walker fixture:',d)
