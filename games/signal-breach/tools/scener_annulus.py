"""Explicit editable indexed Scener annulus from an original radial profile.

Scener's open-profile lathe closes both ends toward radius zero; that is
correct for a solid cylinder, wrong for an orbital pressure ring or hollow
maintenance walk. Revolve a genuinely closed positive-radius cross-section
instead. Every quad joins neighboring angular/profile vertices, no center
vertex, no giant radial fan and no runtime visibility mask.
"""
import math


def indexed_annulus(profile,segments):
    p=[tuple(map(float,v))for v in profile];n=len(p)
    if n<3 or type(segments)is not int or not 8<=segments<=64 or len(set(p))!=n:
        raise ValueError('Invalid annular profile/segments')
    if any(len(v)!=2 or not all(math.isfinite(x)for x in v)or v[0]<=0 for v in p):
        raise ValueError('Annular radii must be finite and strictly positive')
    area=sum(a[0]*b[1]-b[0]*a[1]for a,b in zip(p,p[1:]+p[:1]))
    if abs(area)<1e-8:raise ValueError('Zero-area annular profile')
    if area<0:p.reverse()
    v=[(radius*math.sin(math.tau*i/segments),height,radius*math.cos(math.tau*i/segments))
       for i in range(segments)for radius,height in p]
    f=[(i*n+j,((i+1)%segments)*n+j,((i+1)%segments)*n+(j+1)%n,i*n+(j+1)%n)
       for i in range(segments)for j in range(n)]
    return v,f


def scener_mesh_attributes(profile,segments):
    v,f=indexed_annulus(profile,segments)
    fmt=lambda x:f'{x:.4f}'.rstrip('0').rstrip('.') if abs(x)>.00005 else '0'
    return {'v':' '.join(fmt(x)for p in v for x in p),'f':', '.join(' '.join(map(str,row))for row in f)}
