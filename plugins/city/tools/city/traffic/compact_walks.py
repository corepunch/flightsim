"""Optional surveyed 60cm passing lanes for otherwise single-file public footways.

The core PWN1 bytes are unchanged. Each 2-bit value belongs to the exact
ordered public edge in that packet; left/right availability is directional.
"""
import base64,struct
import numpy as np
import shapely as geo
from city.traffic.routes import continuous

def stamp(data):
    h=2166136261
    for b in data:h=((h^b)*16777619)&0xffffffff
    return h

def certify(graph,walk,road,solids):
    """The full swept strip, including both endpoint merges, must be legal."""
    rows=graph['edges'];n=len(rows)
    if not n:return np.zeros(0,'u1')
    xy=np.asarray(graph['nodes'],'f8');e=np.asarray([tuple(row) if len(row)==4 else (*row,0) for row in rows],'i4')
    a,b=xy[e[:,0]],xy[e[:,1]];d=b-a;length=np.linalg.norm(d,axis=1)
    side=.60*np.stack([-d[:,1],d[:,0]],axis=1)/np.maximum(.001,length)[:,None]
    safe=continuous(walk).buffer(-.38,quad_segs=2);geo.prepare(safe);road=continuous(road);geo.prepare(road)
    blockers=geo.STRtree(solids);flags=np.zeros(n,'u1')
    for bit,sign in ((1,1),(2,-1)):
        indices=np.flatnonzero((e[:,2]<0)&((e[:,3]&bit)==0)&(length>.12))
        if not len(indices):continue
        u,v,offset=a[indices],b[indices],sign*side[indices]
        strip=geo.polygons(np.stack([u,v,v+offset,u+offset],axis=1))
        ok=geo.covers(safe,strip)&~geo.intersects(road,strip)
        hit=blockers.query(strip,predicate='dwithin',distance=.38)
        ok[hit[0]]=False;flags[indices[ok]]|=bit
    return flags

def encode(flags,payload):
    # Queue leaves can be appended after the public survey. They must have a
    # zero mask and cannot add ordinary residents, shortcuts or wait points.
    _,n,e,_=struct.unpack_from('<4sIII',payload)
    flags=np.asarray(flags,'u1')
    if len(flags)>e or np.any(flags>3):raise ValueError('Invalid compact passing flags')
    if not np.any(flags):return None
    data=np.zeros((e+3)//4,'u1')
    for j in range(4):data[:len(flags[j::4])]|=flags[j::4]<<(2*j)
    return dict(version=1,edgeCount=e,sourceStamp=stamp(payload),bits=base64.b64encode(data).decode('ascii'))
