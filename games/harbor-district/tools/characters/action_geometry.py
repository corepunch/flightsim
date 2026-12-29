"""Conservative triangle contact audit for rigged action authoring.

Input geometry is already in one physical coordinate frame. Broad-phase
cells only select candidate pairs; the separating-axis test remains exact
for nondegenerate triangles, including coplanar overlap. No materials, asset
names, model IDs or animation data are built into this module.
"""
from collections import defaultdict
from itertools import product
import numpy as np


def _triangles(value):
    value=np.asarray(value,dtype=float)
    if value.ndim!=3 or value.shape[1:]!=(3,3) or not np.isfinite(value).all():
        raise ValueError('Expected finite Nx3x3 triangles')
    return value


def _nondegenerate(value):
    return np.linalg.norm(np.cross(value[:,1]-value[:,0],value[:,2]-value[:,0]),axis=1)>1e-10


class TriangleGrid:
    def __init__(self,triangles,cell=.20):
        self.triangles=_triangles(triangles)
        if not np.isfinite(cell) or cell<=0:
            raise ValueError('Invalid spatial cell width')
        self.cell=float(cell)
        self.buckets=defaultdict(list)
        valid=_nondegenerate(self.triangles)
        for i in np.where(valid)[0]:
            lo=np.floor(self.triangles[i].min(0)/cell).astype(int)
            hi=np.floor(self.triangles[i].max(0)/cell).astype(int)
            for k in product(*(range(a,b+1) for a,b in zip(lo,hi))):
                self.buckets[k].append(int(i))

    def candidates(self,other,tolerance=0.):
        other=_triangles(other);pairs=[]
        if not np.isfinite(tolerance) or tolerance<0:
            raise ValueError("Invalid candidate tolerance")
        valid=_nondegenerate(other)
        low=np.floor((other.min(1)-tolerance)/self.cell).astype(int)
        high=np.floor((other.max(1)+tolerance)/self.cell).astype(int)
        for i in np.where(valid)[0]:
            lo,hi=low[i],high[i]
            hits=set()
            for k in product(*(range(a,b+1) for a,b in zip(lo,hi))):
                hits.update(self.buckets.get(k,()))
            pairs.extend((j,int(i))for j in sorted(hits))
        return np.asarray(pairs,dtype=np.int64).reshape(-1,2)

    def contacts(self,other,tolerance=1e-7):
        other=_triangles(other)
        if not np.isfinite(tolerance) or tolerance<0:
            raise ValueError('Invalid contact tolerance')
        # Modest paired arrays fit a small vectorized exact AABB broad phase,
        # avoiding Python cell iteration for extensive repeated pose fits.
        if not len(other) or not len(self.triangles):
            return np.empty((0,2),dtype=np.int64)
        a,b=self.triangles,other
        lo,hi=a.min(1),a.max(1);ol,oh=b.min(1),b.max(1)
        # Crop against the complete opposite triangle packet first; for a
        # head against a whole vehicle only nearby actual faces can matter.
        ai=np.where(np.all(lo<=oh.max(0)+tolerance,axis=1)&np.all(hi>=ol.min(0)-tolerance,axis=1))[0]
        bi=np.where(np.all(ol<=hi.max(0)+tolerance,axis=1)&np.all(oh>=lo.min(0)-tolerance,axis=1))[0]
        if len(ai)*len(bi)<=4_000_000:
            if not len(ai) or not len(bi):return np.empty((0,2),dtype=np.int64)
            overlap=np.ones((len(ai),len(bi)),dtype=bool)
            for k in range(3):
                overlap&=(lo[ai,None,k]<=oh[None,bi,k]+tolerance)&(ol[None,bi,k]<=hi[ai,None,k]+tolerance)
            overlap&=_nondegenerate(a[ai])[:,None]&_nondegenerate(b[bi])[None,:]
            local=np.argwhere(overlap)
            pairs=np.column_stack((ai[local[:,0]],bi[local[:,1]]))
        else:
            pairs=self.candidates(other,tolerance)
        if not len(pairs):return pairs
        a=self.triangles[pairs[:,0]];b=other[pairs[:,1]]
        bounds=np.all(a.min(1)<=b.max(1)+tolerance,axis=1)&np.all(b.min(1)<=a.max(1)+tolerance,axis=1)
        pairs=pairs[bounds]
        if not len(pairs):return pairs
        return pairs[triangle_overlaps(self.triangles[pairs[:,0]],other[pairs[:,1]],tolerance)]


def triangle_overlaps(a,b,tolerance=1e-7):
    """Paired same-size arrays. True for actual overlapping/contacting surfaces."""
    a,b=_triangles(a),_triangles(b)
    if a.shape!=b.shape or not np.isfinite(tolerance) or tolerance<0:
        raise ValueError('Mismatched paired triangles/tolerance')
    if not len(a):return np.empty(0,dtype=bool)
    # Translate each triangle pair near zero to preserve the tolerance at
    # large world coordinates. Normalized axes make tolerance metric.
    b=b-a[:,:1];a=a-a[:,:1]
    e=np.roll(a,-1,axis=1)-a;f=np.roll(b,-1,axis=1)-b
    n=np.cross(e[:,0],e[:,1]);m=np.cross(f[:,0],f[:,1]);valid=_nondegenerate(a)&_nondegenerate(b)
    axes=[n,m]
    axes.extend(np.cross(e[:,i],f[:,j])for i in range(3)for j in range(3))
    # The in-plane edge normals are essential when faces are coplanar.
    axes.extend(np.cross(n,e[:,i])for i in range(3))
    axes.extend(np.cross(m,f[:,i])for i in range(3))
    for axis in axes:
        L=np.linalg.norm(axis,axis=1);legal=L>1e-12
        axis=axis/np.where(legal,L,1)[:,None]
        p=np.einsum('nva,na->nv',a,axis);q=np.einsum('nva,na->nv',b,axis)
        valid &= (~legal)|((p.min(1)<=q.max(1)+tolerance)&(q.min(1)<=p.max(1)+tolerance))
        if not valid.any():break
    return valid


def projected_support_clearance(actor, support, tolerance=1e-8):
    """Minimum vertical distance of actor surfaces above actual support faces.

    Support triangles must be nonvertical; actor faces may be vertical. The
    extremum of the linear clearance over a projected overlapping triangle
    is at an actor vertex, a support vertex, or a projected edge crossing.
    Return +inf when no actor face projects onto the physical surface.
    """
    actor,support=_triangles(actor),_triangles(support)
    if not np.isfinite(tolerance) or tolerance<0:
        raise ValueError('Invalid projection tolerance')
    if not len(actor) or not len(support):return np.inf
    A=actor[:,:,[0,2]];B=support[:,:,[0,2]]
    amin,amax=A.min(1),A.max(1);bmin,bmax=B.min(1),B.max(1)
    pairs=np.argwhere(np.all(amin[:,None]<=bmax[None]+tolerance,axis=2)&np.all(bmin[None]<=amax[:,None]+tolerance,axis=2))
    if not len(pairs):return np.inf
    i,j=pairs.T;a=A[i];b=B[j];ay=actor[i,:,1];by=support[j,:,1]
    cross=lambda p,q:p[...,0]*q[...,1]-p[...,1]*q[...,0]
    av=a[:,1]-a[:,0];aw=a[:,2]-a[:,0];bv=b[:,1]-b[:,0];bw=b[:,2]-b[:,0]
    da=cross(av,aw);db=cross(bv,bw)
    legalB=abs(db)>1e-12;legalA=abs(da)>1e-12
    result=np.full(len(pairs),np.inf)
    def barycentric(points,base,v,w,d):
        q=points-base;safe=np.where(abs(d)>1e-12,d,1)
        u=cross(q,w)/safe;t=cross(v,q)/safe
        inside=(u>=-tolerance)&(t>=-tolerance)&(u+t<=1+tolerance)
        return u,t,inside
    for k in range(3):
        u,t,ok=barycentric(a[:,k],b[:,0],bv,bw,db)
        z=by[:,0]+u*(by[:,1]-by[:,0])+t*(by[:,2]-by[:,0])
        result=np.minimum(result,np.where(ok&legalB,ay[:,k]-z,np.inf))
        u,t,ok=barycentric(b[:,k],a[:,0],av,aw,da)
        z=ay[:,0]+u*(ay[:,1]-ay[:,0])+t*(ay[:,2]-ay[:,0])
        result=np.minimum(result,np.where(ok&legalA&legalB,z-by[:,k],np.inf))
    for k,l in product(range(3),repeat=2):
        ka,lb=(k+1)%3,(l+1)%3
        r=a[:,ka]-a[:,k];s=b[:,lb]-b[:,l];q=b[:,l]-a[:,k];den=cross(r,s)
        safe=np.where(abs(den)>1e-12,den,1)
        u=cross(q,s)/safe;t=cross(q,r)/safe
        ok=(abs(den)>1e-12)&legalB&(u>=-tolerance)&(u<=1+tolerance)&(t>=-tolerance)&(t<=1+tolerance)
        d=ay[:,k]+u*(ay[:,ka]-ay[:,k])-by[:,l]-t*(by[:,lb]-by[:,l])
        result=np.minimum(result,np.where(ok,d,np.inf))
    return float(result.min())
