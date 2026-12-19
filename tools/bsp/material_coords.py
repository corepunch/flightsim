"""Preserve material charts across brush CSG and lightmap subdivision.

The optional BSPX MATERIALVERTS lump holds one triangle range per BSP face.
Corners use Quake XYZ followed by two independent pairs of material coordinates.
The standard BSP face supplies the normal, light styles and light projection.
"""
import math
import struct


def subtract(a,b):
    return tuple(x-y for x,y in zip(a,b))


def dot(a,b):
    return sum(x*y for x,y in zip(a,b))


def cross(a,b):
    return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])


def clip(poly, origin, inward):
    if not poly:
        return []
    out=[]
    prev=poly[-1]
    d0=dot(subtract(prev,origin),inward)
    for curr in poly:
        d1=dot(subtract(curr,origin),inward)
        if (d0<0)!=(d1<0):
            t=d0/(d0-d1)
            out.append(tuple(a+t*(b-a) for a,b in zip(prev,curr)))
        if d1>=0:
            out.append(curr)
        prev,d0=curr,d1
    return out


def chart(poly, src, split):
    a=src[0][:3]
    u=subtract(src[1][:3],a)
    v=subtract(src[-1][:3],a)
    n=cross(u,v)
    if split:
        # Only partition inside the brush face. One planar face can have several
        # material charts, e.g. the four worn rims of a rectangular cap.
        for i,p in enumerate(src):
            q=src[(i+1)%len(src)]
            poly=clip(poly,p[:3],cross(n,subtract(q[:3],p[:3])))
    if len(poly)<3:
        return []
    uu,uv,vv=dot(u,u),dot(u,v),dot(v,v)
    det=uu*vv-uv*uv
    axis_u=tuple((vv*x-uv*y)/det for x,y in zip(u,v))
    axis_v=tuple((uu*y-uv*x)/det for x,y in zip(u,v))
    corners=[]
    for p in poly:
        delta=subtract(p,a)
        s,t=dot(delta,axis_u),dot(delta,axis_v)
        coords=[x+s*(y-x)+t*(z-x) for x,y,z in zip(src[0][3:],src[1][3:],src[-1][3:])]
        corners.append((*p,*coords))
    return [c for i in range(1,len(corners)-1) for c in (corners[0],corners[i+1],corners[i])]


def add_material_vertices(bsp, groups, units):
    lumps=[struct.unpack_from('<ii',bsp,8+i*8) for i in range(19)]
    def read(fmt,lump,offset):
        return struct.unpack_from(fmt,bsp,lumps[lump][0]+offset)
    count=lumps[6][1]//20
    ranges=bytearray()
    vertices=bytearray()
    for i in range(count):
        _,_,first,n,tex,*rest=read('<Hhihh4Bi',6,i*20)
        flags,source=read('<ii',5,tex*76+32)
        start=len(vertices)//28
        if not flags & (4|128):
            if not 0<source<len(groups):
                raise ValueError(f'No authoring surface for BSP face {i}')
            polygon=[]
            for j in range(n):
                e,=read('<i',12,(first+j)*4)
                idx,=read('<H',11,abs(e)*4+2*(e<0))
                polygon.append(tuple(v/units for v in read('<3f',2,idx*12)))
            charts=groups[source]
            for region in charts:
                for x,y,z,*uv in chart(polygon,region,len(charts)>1):
                    vertices.extend(struct.pack('<7f',x*units,y*units,z*units,*uv))
            # BSP snap rounding can leave a narrow sliver beyond a cap's edges.
            # Continue the nearest chart across that sliver.
            if len(vertices)//28==start:
                p=polygon[0]
                region=min(charts,key=lambda r:min(sum((a-b)**2 for a,b in zip(p,c[:3])) for c in r))
                for x,y,z,*uv in chart(polygon,region,False):
                    vertices.extend(struct.pack('<7f',x*units,y*units,z*units,*uv))
        ranges.extend(struct.pack('<II',start,len(vertices)//28-start))
    data=struct.pack('<II',1,count)+ranges+vertices
    padded=bsp+b'\0'*(-len(bsp)%4)
    header=struct.pack('<4si24sii',b'BSPX',1,b'MATERIALVERTS',len(padded)+40,len(data))
    return padded+header+data
