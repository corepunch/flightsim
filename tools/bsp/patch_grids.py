#!/usr/bin/env python3
"""Certify a compact Q3 curve grid against the actual 8x8 rendered reference.

Offline only; NumPy is used by existing art tools. No game code fits curves.
Per-span limits: 3 mm in object space, half a 512 texel, 0.35 baked luxel,
0.025 interpolated normal length and one encoded RGBA level. Only the surface
grid changes. Original control vertices, collision, lightmaps and PVS stay put.
"""
import argparse
import hashlib
import json
import struct
from collections import Counter
from pathlib import Path
import numpy as np

MAX = 8
LEVELS = (1, 2, 4, 8)
TOLS = np.array([.003, .5/512, .35, .025, 1.])
HEAD = struct.Struct('<4sHHfI32s32s')
FIELDS = (slice(0, 3), slice(3, 5), slice(5, 7), slice(7, 10), slice(10, 14))


def indices(x, y, nu, nv):
    """Match the two indexed triangles (a,c,b) and (b,c,d) in BSPQuake3."""
    u, v = min(nu-1, int(x*nu+1e-10)), min(nv-1, int(y*nv+1e-10))
    s, t = x*nu-u, y*nv-v
    ij = ((u,v,1-s-t),(u+1,v,s),(u,v+1,t)) if s+t <= 1 else (
         (u+1,v,1-t),(u,v+1,1-s),(u+1,v+1,s+t-1))
    return [(9*j*(MAX//nv)+i*(MAX//nu), a) for i,j,a in ij]


def overlay(nu, nv):
    """Vertices of the common refinement, including crossing diagonals.

    The difference of two piecewise-linear vertex fields is affine on each
    overlay triangle, so its maximum norm is attained at one of these points.
    Fine-grid-vertex samples alone do NOT prove anisotropic levels.
    """
    pts = {(i/MAX, j/MAX) for i in range(9) for j in range(9)}
    for j in range(nv):
        for i in range(nu):
            x0,y0,dx,dy = i/nu,(j+1)/nv,1/nu,-1/nv
            for k in range(9):
                for t in ((k/MAX-x0)/dx, (k/MAX-y0)/dy):
                    if 0<t<1: pts.add((x0+t*dx,y0+t*dy))
            if dx != -dy:
                for k in range(17):
                    t=(k/MAX-x0-y0)/(dx+dy)
                    if 0<t<1: pts.add((x0+t*dx,y0+t*dy))
    # Compact sparse six-vertex stencil; no scipy or dense 81x81 matrices.
    ids, ws = [], []
    for x,y in sorted(pts):
        ref, test = indices(x,y,MAX,MAX), indices(x,y,nu,nv)
        ids.append([i for i,_ in ref+test])
        ws.append([w for _,w in ref]+[-w for _,w in test])
    return np.array(ids), np.array(ws)


def read_spans(data, units):
    if data[:8] != b'IBSP'+struct.pack('<i',46) or not np.isfinite(units) or units<=0:
        raise ValueError('A Quake III BSP v46 and positive metres scale are required')
    def lump(i,stride):
        o,n=struct.unpack_from('<ii',data,8+8*i)
        if o<0 or n<0 or o+n>len(data) or n%stride: raise ValueError(f'Bad lump {i}')
        return memoryview(data)[o:o+n]
    models=lump(7,40); faces=lump(13,104); raw=lump(10,44)
    if not len(models): raise ValueError('No world model')
    first,count=struct.unpack_from('<ii',models,24)
    if min(first,count)<0 or first+count>len(faces)//104: raise ValueError('Bad world-model face range')
    verts=np.frombuffer(raw,dtype=np.dtype([('floats','<f4',(10,)),('rgba','u1',(4,))]))
    patches=[]; other=0
    for face in range(first,first+count):
        f=struct.unpack_from('<26i',faces,face*104)
        if f[2]!=2:
            if f[2] in (1,3): other+=f[6]//3
            continue
        w,h=f[24:26]
        if min(w,h)<3 or not (w&h&1) or w*h!=f[4] or f[3]<0 or f[3]+f[4]>len(verts):
            raise ValueError(f'Bad patch face {face}')
        part=verts[f[3]:f[3]+f[4]]
        a=np.concatenate((part['floats'].astype(float),part['rgba']),axis=1).reshape(h,w,14)
        if not np.all(np.isfinite(a)) or np.max(abs(a[:,:,:3]))>1e7:raise ValueError('Nonfinite or out-of-range Q3 controls')
        for y in range(0,h-2,2):
            for x in range(0,w-2,2):patches.append((a[y:y+3,x:x+3],f[7]>=0))
    return patches,other


def edge_key(pts):
    key=tuple(pts.ravel()); back=tuple(pts[::-1].ravel())
    return min(key,back)


def edge_halves(p):
    p,q,r=p
    l=(p+q)*.5;h=(q+r)*.5;m=(l+h)*.5
    return np.array((p,l,m)),np.array((m,h,r))


def plan(data, units=32.):
    spans,other=read_spans(data,units)
    if not spans:return b'',{'spans':0,'otherTriangles':other}
    interp={(u,v):overlay(u,v) for u in LEVELS for v in LEVELS if (u,v)!=(8,8)}
    t=np.arange(9)/8; blend=np.array(((1-t)**2,2*t*(1-t),t**2)).T
    roots=list(range(2*len(spans))); exact={}; ends={}; edges=[]; blocked=set()
    def root(a):
        while a!=roots[a]:roots[a]=roots[roots[a]];a=roots[a]
        return a
    def add_edge(owner,p):
        p=p[:,:3].copy();k=edge_key(p);prior=exact.setdefault(k,owner)
        roots[root(owner)]=root(prior)
        # Different curves with identical end points cannot be stitched by a
        # shared grid count. Fail closed, retaining the already-shipped shape.
        end=edge_key(p[[0,2]]); old=ends.setdefault(end,(k,owner))
        if old[0]!=k:blocked.update((old[1],owner))
        edges.append((owner,p))
    errors=[]
    for i,(g,lit) in enumerate(spans):
        for ed in (g[0],g[-1]):add_edge(2*i,ed)
        for ed in (g[:,0],g[:,-1]):add_edge(2*i+1,ed)
        a=g.copy();a[:,:,:3]/=units;a[:,:,5:7]*=128 if lit else 0
        if lit:a[:,:,10:]=255
        nd=a[:,:,7:10];nd/=np.maximum(np.linalg.norm(nd,axis=2,keepdims=True),1e-20)
        mesh=np.einsum('ai,bj,ijd->abd',blend,blend,a).reshape(81,14)
        nd=mesh[:,7:10];nd/=np.maximum(np.linalg.norm(nd,axis=1,keepdims=True),1e-20)
        e={(8,8):np.zeros(len(TOLS))}
        for level,(ids,w) in interp.items():
            delta=np.einsum('ab,abc->ac',w,mesh[ids])
            e[level]=np.array([np.linalg.norm(delta[:,f],axis=1).max() for f in FIELDS])
        errors.append(e)
    # Different source faces can round a common seam slightly differently.
    # Near endpoints use a spatial grid only during authoring; compare both
    # actual endpoints and the control point before treating a pair as equal.
    # Do not weld positions/UVs or normals across material boundaries.
    eps=max(units*.0005,1e-8)  # 0.5 mm in author space
    near={}
    def bucket(q):return tuple(np.floor(q/eps).astype(np.int64))
    def near_edges(q):
        a,b,c=q
        off=bucket(a)
        for dx in (-1,0,1):
            for dy in (-1,0,1):
                for dz in (-1,0,1):
                    for owner,ed in near.get((off[0]+dx,off[1]+dy,off[2]+dz),()):
                        if np.max(abs(a-ed[0]))<=eps and np.max(abs(c-ed[2]))<=eps:
                            yield owner,ed
    for owner,p in edges:
        for neighbor,ed in near_edges(p):
            if np.max(abs(p[1]-ed[1]))<=eps: roots[root(owner)]=root(neighbor)
            else:blocked.update((owner,neighbor))
        near.setdefault(bucket(p[0]),[]).append((owner,p))
        near.setdefault(bucket(p[2]),[]).append((owner,p[::-1]))
    # A full edge next to two/four/eight independently authored subedges is
    # not a simple pair. Do not worsen a pre-existing T junction.
    for owner,p in edges:
        divided=[p]
        for _ in range(3):
            divided=[q for segment in divided for q in edge_halves(segment)]
            for q in divided:
                for neighbor,_ed in near_edges(q):
                    if owner!=neighbor:blocked.update((owner,neighbor))
    choice=[min((u*v,max(err/TOLS),u,v) for (u,v),err in e.items() if np.all(err<=TOLS))[2:] for e in errors]
    axis=[n for levels in choice for n in levels]
    while True:
        shared={}
        for i,n in enumerate(axis):
            k=root(i); shared[k]=max(shared.get(k,1),8 if i in blocked else n)
        final=[(shared[root(2*i)],shared[root(2*i+1)]) for i in range(len(spans))]
        # Matched anisotropic refinements can cross old triangle diagonals at
        # different points. Prove the final pair, not just its seed proposal.
        bad=[i for i,lev in enumerate(final) if np.any(errors[i][lev]>TOLS)]
        if not bad:break
        for i in bad:axis[2*i]=axis[2*i+1]=8
    encoded=bytes((u.bit_length()-1)|((v.bit_length()-1)<<2) for u,v in final)
    report={'spans':len(final),'originalCurveTriangles':128*len(final),'curveTriangles':sum(2*u*v for u,v in final),
            'otherTriangles':other,'gridCounts':{f'{u}x{v}':n for (u,v),n in sorted(Counter(final).items())},
            'maximumDeviation':[float(x) for x in np.max([errors[i][v]for i,v in enumerate(final)],axis=0)],
            'ambiguousEdgeOwnersKeptAtEight':len(blocked),'bspSHA256':hashlib.sha256(data).hexdigest()}
    return HEAD.pack(b'Q3PG',1,HEAD.size,units,len(final),hashlib.sha256(data).digest(),hashlib.sha256(encoded).digest())+encoded,report


if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('bsp',type=Path);ap.add_argument('-o','--out',type=Path)
    ap.add_argument('--units-per-metre',type=float,default=32.);opt=ap.parse_args()
    buf,receipt=plan(opt.bsp.read_bytes(),opt.units_per_metre)
    if opt.out:
        if not buf:raise SystemExit('No curves; do not install a grid for this world')
        opt.out.write_bytes(buf)
    print(json.dumps(receipt,indent=2))
