"""Wavefront interchange for original indexed, explicit-normal static game models.

The q3 compiler's ordinary misc_model keeps the actual authorial corner UVs
and normal discontinuities. No generated physics hull, no mesh simplification,
no redistribution of runtime vertex indices is needed.
"""
from collections import defaultdict
from math import cos,sin,isfinite,sqrt
from pathlib import Path
import re

def read_obj(path):
    position=[];normal=[];uv=[];groups=defaultdict(list);material=None
    for line in Path(path).read_text().splitlines():
        p=line.split()
        if not p:continue
        if p[0]=='v':position.append(tuple(map(float,p[1:4])))
        elif p[0]=='vn':normal.append(tuple(map(float,p[1:4])))
        elif p[0]=='vt':uv.append(tuple(map(float,p[1:3])))
        elif p[0]=='usemtl':material=p[1]
        elif p[0]=='f':
            if not material or len(p)!=4:raise ValueError(f'{path}: authored triangle/material required')
            corner=[tuple(int(i)-1 for i in v.split('/'))for v in p[1:]]
            if any(len(v)!=3 or not (0<=v[0]<len(position) and 0<=v[1]<len(uv) and 0<=v[2]<len(normal))for v in corner):
                raise ValueError(f'{path}: explicit positive xyz/uv/normal corners required')
            groups[material].append(corner)
    if not groups or not all(isfinite(x)for p in (*position,*normal,*uv)for x in p):raise ValueError(path)
    return position,uv,normal,groups

def map_xyz(p,yaw=0,translation=(0,0,0),scale=32):
    c,s=cos(yaw),sin(yaw);x,y,z=p
    return ((c*x+s*z+translation[0])*scale,
            -(c*z-s*x+translation[2])*scale,(y+translation[1])*scale)
def map_normal(p,yaw):
    n=map_xyz(p,yaw,scale=1)
    l=sqrt(sum(v*v for v in n))
    if l<1e-8:raise ValueError('zero authored normal')
    return tuple(x/l for x in n)
def export_obj(instances,alias,mtl_name="station-props.mtl"):
    """World-space Q3 model input for NetRadiant's normal-preserving OBJ loader.

    It rotates its Wavefront (+Y-up) input into Q3 (+Z-up). Keep scene axes
    here, scale metres to Q3 units, and keep original Wavefront V. Q3’s OBJ
    loader converts it to the same top-origin V used by the native ObjLoader; normals
    remain original authored corners. misc_model flag 64 preserves them.
    """
    parsed={};names=set();triangles=0
    if not re.fullmatch(r'[A-Za-z0-9_-]+\.mtl',mtl_name):raise ValueError(mtl_name)
    rows=['# Original authored static model interchange','mtllib '+mtl_name]
    pv=pt=pn=0
    for key,path,xyz,yaw in instances:
        if not re.fullmatch(r'[A-Za-z0-9_-]+',key) or not all(isfinite(v)for v in (*xyz,yaw)):raise ValueError(key)
        path=Path(path)
        if path not in parsed:parsed[path]=read_obj(path)
        pos,uv,norm,groups=parsed[path]
        def scene(p,translation,scale):
            x,z,y=map_xyz(p,yaw,translation,scale)
            return x,y,-z
        rows+=['o '+key]
        rows+=['v %.7f %.7f %.7f'%scene(v,xyz,32)for v in pos]
        rows+=['vt %.7f %.7f'%(u,v)for u,v in uv]
        rows+=['vn %.7f %.7f %.7f'%scene(v,(0,0,0),1)for v in norm]
        for material,faces in sorted(groups.items()):
            role=alias(material)
            if not re.fullmatch(r'[A-Za-z0-9_-]+/[A-Za-z0-9_-]+',role):raise ValueError(role)
            names.add(role);rows+=['usemtl textures/'+role]
            for f in faces:
                if len({v[0]for v in f})!=3:raise ValueError(f'{key}: degenerate face')
                rows+=['f '+' '.join(f'{p+pv+1}/{t+pt+1}/{n+pn+1}'for p,t,n in f)]
            triangles+=len(faces)
        pv+=len(pos);pt+=len(uv);pn+=len(norm)
    mtl='\n'.join('newmtl textures/'+m+'\nKd 1 1 1\nmap_Kd textures/'+m+'.tga'for m in sorted(names))+'\n'
    return '\n'.join(rows)+'\n',mtl,sorted(names),triangles
