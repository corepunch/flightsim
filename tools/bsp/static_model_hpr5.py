"""Convert the canonical City/Scener HPR5 near mesh to shared Q3 OBJ input.

HPR5 carries exact authored metres, normals, top-origin UV and grouped slots.
The old standalone AO byte is deliberately not reused: q3map2 computes the
actual room's incoming vertex light and contact occlusion. There is only one
runtime model, embedded in the compiled world.
"""
from pathlib import Path
from math import isfinite, dist
import struct


def levels(path):
    data=Path(path).read_bytes()
    if data[:4]!=b'HPR5':raise ValueError(f'{path}: HPR5 required')
    cursor=4;count=0
    while cursor<len(data):
        n,g=struct.unpack_from('<II',data,cursor);cursor+=8
        if not 0<n<=65536 or not 0<g<=256:raise ValueError(f'{path}: invalid geometry counts')
        groups=[struct.unpack_from('<II',data,cursor+i*8) for i in range(g)];cursor+=g*8
        if len({s for s,_ in groups})!=g or any(i<=0 or i%3 for _,i in groups):raise ValueError(f'{path}: invalid group')
        v=list(struct.iter_unpack('<8f',data[cursor:cursor+n*32]));cursor+=n*32
        if len(v)!=n or any(not all(isfinite(x)for x in p) or abs(dist(p[3:6],(0,0,0))-1)>.006 for p in v):raise ValueError(f'{path}: invalid vertex')
        faces={}
        for slot,size in groups:
            index=struct.unpack_from(f'<{size}H',data,cursor);cursor+=size*2
            if max(index)>=n:raise ValueError(f'{path}: index out of range')
            tris=list(zip(index[::3],index[1::3],index[2::3]))
            for i,j,k in tris:
                p,q,r=(v[x] for x in (i,j,k));a=[q[x]-p[x]for x in range(3)];b=[r[x]-p[x]for x in range(3)]
                normal=(a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
                average=[sum(v[x][3+y]for x in (i,j,k))for y in range(3)]
                if min(dist(p[:3],q[:3]),dist(q[:3],r[:3]),dist(r[:3],p[:3]))<1e-8 or sum(x*x for x in normal)<1e-20 or sum(x*y for x,y in zip(normal,average))<=0:
                    raise ValueError(f'{path}: degenerate/reversed authored triangle')
            faces[slot]=tris
        if cursor+n>len(data):raise ValueError(f'{path}: incomplete authored AO bytes')
        # Padding is relative to each block (the HPR5 magic is four bytes).
        cursor=(cursor+n+3)&~3;count+=1
        yield v,faces
    if cursor!=len(data) or count not in (1,2):raise ValueError(f'{path}: invalid HPR5 extent')


def near_obj(path,material):
    # Consume both tiers so invalid trailing source data is rejected.
    v,groups=list(levels(path))[0]
    rows=['# Exact near mesh from original Scener HPR5 (no old AO, Q3 rebakes)','o '+Path(path).stem]
    rows+=['v %.9g %.9g %.9g'%p[:3]for p in v]
    # Normal-preserving Wavefront expects bottom-origin V; Q3 restores this
    # to the original native HPR5 top-origin coordinate on import.
    rows+=['vt %.9g %.9g'%(p[6],1-p[7])for p in v]
    rows+=['vn %.9g %.9g %.9g'%p[3:6]for p in v]
    roles=set();triangles=0
    for slot,tri in groups.items():
        role=material(slot);roles.add(role);rows.append('usemtl '+role)
        rows+=['f '+' '.join(f'{i+1}/{i+1}/{i+1}'for i in f)for f in tri]
        triangles+=len(tri)
    bounds=[[fn(p[i] for p in v)for i in range(3)]for fn in (min,max)]
    return '\n'.join(rows)+'\n',sorted(roles),triangles,bounds
