"""One diffuse bounce and visibility lightmap for an already authored deck.

Works in metres and linear RGB. Emitters and first-hit patches are indexed
spatially, with bounded local transfer and independently sampled lightmap
texels. Boxes and drums receive separate face charts. Small fittings use
a centre light sample.
"""
from collections import defaultdict
from functools import lru_cache
from dataclasses import dataclass
import math

from PIL import Image, ImageStat
from cold_return_props import bake_props, shadow_meshes
from enemy_mesh import cross


def add(a,b): return tuple(x+y for x,y in zip(a,b))
def sub(a,b): return tuple(x-y for x,y in zip(a,b))
def scale(a,s): return tuple(x*s for x in a)
def dot(a,b): return sum(x*y for x,y in zip(a,b))
def mul(a,b): return tuple(x*y for x,y in zip(a,b))
def normalize(v): return scale(v,1/max(1e-8,math.hypot(*v)))
def axis(v,i): return tuple(x if j==i else 0 for j,x in enumerate(v))
ZERO=(0.,0.,0.)
CELL=5.
GUTTER=2
LIGHTMAP_RANGE=4.0
AMBIENT=.085
DRUM_SIDES=24  # DepotDrumSides in BreachDepotMesh.h


@dataclass(frozen=True)
class Face:
    centre: tuple
    u: tuple
    v: tuple
    normal: tuple

    def point(self,s,t):
        return add(add(self.centre,scale(self.u,2*s-1)),scale(self.v,1-2*t))

    @property
    def area(self): return 4*math.hypot(*self.u)*math.hypot(*self.v)


def box_faces(row):
    _,shape,*r=row
    if shape in ("box","fit","deckTrim"):
        lo,hi=r[:3],r[3:]
        c=scale(add(lo,hi),.5)
        half=scale(sub(hi,lo),.5)
        angle=0
    else:
        c=r[:3]
        half=scale(r[3:6],.5)
        angle=r[6]
    c=tuple(c)
    def rotate(v):
        x,y,z=v
        a,b=math.cos(angle),math.sin(angle)
        if shape=="yawFit": return (x*a+z*b,y,z*a-x*b)
        return (x*a-y*b,x*b+y*a,z)
    x,y,z=(rotate(axis(half,i)) for i in range(3))
    normal=(x,scale(x,-1),y,scale(y,-1),z,scale(z,-1))
    u=(scale(z,-1),z,x,x,x,scale(x,-1))
    v=(y,y,scale(z,-1),z,y,y)
    return [Face(add(c,n),u,v,normalize(n)) for n,u,v in zip(normal,u,v)]


def drum_faces(row):
    # Match the winding and emission order of DepotBatch drumAt:radius:height:.
    _,_,x,low,z,high,radius=row
    half=(high-low)*.5
    faces=[]
    for i in range(DRUM_SIDES):
        angle=math.tau*(i+.5)/DRUM_SIDES
        n=(math.cos(angle),0,-math.sin(angle))
        p=add((x,low+half,z),scale(n,radius*math.cos(math.pi/DRUM_SIDES)))
        faces.append(Face(p,ZERO,(0,half,0),n))
    # A single sample per cap also works for the triangle fan's interior.
    faces.append(Face((x,high,z),ZERO,ZERO,(0,1,0)))
    faces.append(Face((x,low,z),ZERO,ZERO,(0,-1,0)))
    return faces


class Buckets:
    def __init__(self): self.cells=defaultdict(list)
    @staticmethod
    def cell(p): return (math.floor(p[0]/CELL),math.floor(p[2]/CELL))
    def add(self,p,value): self.cells[self.cell(p)].append(value)
    def add_light(self,light):
        # Index the whole footprint once. Preserve source order per cell.
        (x,_,z),_,_,r,_=light
        for i in range(math.floor((x-r)/CELL),math.floor((x+r)/CELL)+1):
            for j in range(math.floor((z-r)/CELL),math.floor((z+r)/CELL)+1):
                self.cells[i,j].append(light)
    def vicinity(self,p):
        x,z=self.cell(p)
        for i in range(x-1,x+2):
            for j in range(z-1,z+2): yield from self.cells.get((i,j),())


class TriangleTree:
    """Static prop triangles, split along the widest axis for finite shadow rays."""
    def __init__(self,triangles):
        axes=list(zip(*(point for tri in triangles for point in tri)))
        self.lo=tuple(min(axis)-1e-6 for axis in axes)
        self.hi=tuple(max(axis)+1e-6 for axis in axes)
        if len(triangles)<=6:
            self.children=()
            self.faces=[(a,sub(b,a),sub(c,a)) for a,b,c in triangles]
        else:
            axis=max(range(3),key=lambda k:self.hi[k]-self.lo[k])
            ordered=sorted(triangles,key=lambda tri:sum(p[axis] for p in tri))
            mid=len(ordered)//2
            self.children=(TriangleTree(ordered[:mid]),TriangleTree(ordered[mid:]))

    def hits(self,origin,direction,inv,near,far):
        for k in range(3):
            if not inv[k]:
                if not self.lo[k]<=origin[k]<=self.hi[k]: return False
                continue
            x=(self.lo[k]-origin[k])*inv[k]
            y=(self.hi[k]-origin[k])*inv[k]
            if x>y: x,y=y,x
            if x>near: near=x
            if y<far: far=y
            if near>far: return False
        if self.children:
            left,right=self.children
            return left.hits(origin,direction,inv,near,far) or right.hits(origin,direction,inv,near,far)
        # Two-sided Möller–Trumbore test. A ray through an open handwheel
        # must reach the deck even when it enters the model's bounding box.
        for a,u,v in self.faces:
            p=cross(direction,v)
            det=dot(u,p)
            if abs(det)<1e-10: continue
            t=sub(origin,a)
            x=dot(t,p)/det
            if x<0 or x>1: continue
            q=cross(t,u)
            y=dot(direction,q)/det
            if y>=0 and x+y<=1 and near<=dot(v,q)/det<=far: return True
        return False


class Visibility:
    def __init__(self,boxes,drums=(),meshes=()):
        self.by_cell=defaultdict(list)
        self.boxes=list(boxes)
        self.first_drum=len(self.boxes)
        self.drums=list(drums)
        for x,low,z,high,r in self.drums:
            self.boxes.append(((x-r,low,z-r),(x+r,high,z+r)))
        self.first_mesh=len(self.boxes)
        self.meshes=[TriangleTree(faces) for faces in meshes]
        self.boxes.extend((tree.lo,tree.hi) for tree in self.meshes)
        for i,(lo,hi) in enumerate(self.boxes):
            x,z=Buckets.cell(lo); X,Z=Buckets.cell(hi)
            for a in range(x,X+1):
                for b in range(z,Z+1): self.by_cell[(a,b)].append(i)

    def clear(self,a,b):
        x,z=Buckets.cell(a); X,Z=Buckets.cell(b)
        boxes=self.boxes
        dx=b[0]-a[0];dy=b[1]-a[1];dz=b[2]-a[2]
        dr=(dx,dy,dz)
        inv=tuple(1/t if abs(t)>1e-8 else 0 for t in dr)
        checked=set()
        for u in range(min(x,X),max(x,X)+1):
            for v in range(min(z,Z),max(z,Z)+1):
                for i in self.by_cell.get((u,v),()):
                    if i in checked: continue
                    checked.add(i)
                    if i>=self.first_mesh:
                        if self.meshes[i-self.first_mesh].hits(a,dr,inv,.0001,.9999): return False
                        continue
                    lo,hi=boxes[i]
                    t0,t1=.006,.994
                    for k in range(3):
                        if inv[k]==0:
                            if not lo[k]<a[k]<hi[k]: break
                        else:
                            g=(lo[k]-a[k])*inv[k];h=(hi[k]-a[k])*inv[k]
                            t0=max(t0,min(g,h));t1=min(t1,max(g,h))
                            if t0>=t1: break
                    else:
                        if i<self.first_drum: return False
                        # Closest point to the cylinder axis within the clipped ray.
                        cx,_,cz,_,r=self.drums[i-self.first_drum]
                        ox,oz=a[0]-cx,a[2]-cz
                        t=max(t0,min(t1,-(ox*dx+oz*dz)/max(dx*dx+dz*dz,1e-12)))
                        if (ox+t*dx)**2+(oz+t*dz)**2<r*r: return False
        return True


@lru_cache(maxsize=1024)
def ambient_directions(n):
    """Short cosine-weighted rays in a face's outward hemisphere."""
    u=normalize(cross(n,(1,0,0) if abs(n[1])>.9 else (0,1,0)))
    v=cross(n,u)
    rays=[]
    for i in range(6):
        angle=i*math.pi/3
        r=.58 if i%2 else .82
        d=add(scale(n,math.sqrt(1-r*r)),add(scale(u,r*math.cos(angle)),scale(v,r*math.sin(angle))))
        rays.append(scale(d,.48))
    return rays


def contact_light(p,n,visibility):
    # Direct and bounced light already have their own visibility rays. Only
    # reduce the remaining ambient term at tight joints and ground contacts.
    start=add(p,scale(n,.014))
    rays=ambient_directions(n)
    open_count=sum(visibility.clear(start,add(start,d)) for d in rays)
    return AMBIENT*(.22+.78*open_count/len(rays))


def toward(p,q):
    d=sub(q,p)
    square=dot(d,d)
    return scale(d,1/math.sqrt(max(square,1e-8))),square


def point_irradiance(pos,normal,lights,visibility):
    """Incident RGB from oriented finite-range emitter proxies."""
    result=ZERO
    origin=add(pos,scale(normal,.043))
    for loc,heading,power,radius,cone in lights:
        d,d2=toward(pos,loc)
        if d2>=radius*radius: continue
        nd=dot(d,normal); outgoing=-dot(d,heading)
        if nd<=0 or outgoing<=cone: continue
        if not visibility.clear(origin,loc): continue
        angle=min(1,(outgoing-cone)/max(.001,1-cone))
        taper=(1-d2/(radius*radius))**2
        result=add(result,scale(power,nd*angle*taper/(2.1+d2)))
    return result


def bounce_irradiance(pos,normal,patches,visibility):
    """One finite diffuse transfer from outgoing patch radiosity."""
    origin=add(pos,scale(normal,.041))
    candidates=[]
    for loc,n,response,area in patches:
        d,d2=toward(pos,loc)
        if not .40<d2<34: continue
        cos1=dot(d,normal);cos2=-dot(d,n)
        if cos1<=.02 or cos2<=.02: continue
        ff=min(.30,area*cos1*cos2/(math.pi*(d2+.25)))
        candidates.append((ff*max(response),loc,n,response,ff))
    result=ZERO
    # Cap local transfer and enforce a per-receiver form-factor energy bound.
    used=0
    for _,loc,n,response,ff in sorted(candidates,reverse=True)[:12]:
        if not visibility.clear(origin,add(loc,scale(n,.041))): continue
        ff=min(ff,.90-used)
        result=add(result,scale(response,ff))
        used+=ff
        if used>=.90: break
    return result


def srgb_linear(x):
    return x/12.92 if x<=.04045 else ((x+.055)/1.055)**2.4


def rgb_profile(path,emission=False):
    with Image.open(path) as im:
        rgb=im.convert("RGB")
        if emission:
            colors=sorted(rgb.resize((32,32)).getdata(),key=max)[-45:]
            profile=[sum(srgb_linear(p[i]/255) for p in colors)/len(colors) for i in range(3)]
            return normalize(profile)
        return tuple(max(.035,min(.58,srgb_linear(v/255))) for v in ImageStat.Stat(rgb).mean[:3])


def chart_size(face):
    # Resolve shadows on horizontal receivers without enlarging hidden undersides.
    density=3.5 if face.normal[1]>.95 else 1.35
    return tuple(min(94,max(2,math.ceil(2*density*math.hypot(*v)))) if any(v) else 1
                 for v in (face.u,face.v))


def major(row):
    if row[1] not in ("box","fit","deckTrim"): return False
    r=row[2:]
    sides=sorted(r[k+3]-r[k] for k in range(3))
    return sides[0]>.18 and sides[2]>.9


def pack_charts(work,width=1024):
    x=y=shelf=0
    for job in sorted(work,key=lambda j:(-j[3],-j[2],j[0],j[1])):
        _,_,w,h=job[:4]
        if x+w+GUTTER*2>width: x=0;y+=shelf;shelf=0
        job.extend((x+GUTTER,y+GUTTER))
        x+=w+GUTTER*2
        shelf=max(shelf,h+GUTTER*2)
    return width,y+shelf


def bake(level,directory,materials):
    art=level["art"]
    profiles={k:rgb_profile(directory/v) for k,v in materials.items() if not k.endswith("-emit")}
    lamps=level["emitters"]
    lights=Buckets()
    colors={}
    for e in lamps:
        k=e["material"]
        if k not in colors: colors[k]=rgb_profile(directory/materials[k+"-emit"],True)
        lights.add_light((e["at"],normalize(e["normal"]),scale(colors[k],e["watts"]),e["range"],e.get("cone",0)))
    for i,(x,y,z,tx,ty,tz,color,power,radius) in enumerate(level["spots"]):
        if i in level["liveOnly"]: continue
        rgb=tuple(srgb_linear(((color>>shift)&255)/255) for shift in (16,8,0))
        lights.add_light(((x,y,z),normalize(sub((tx,ty,tz),(x,y,z))),scale(rgb,power/35),radius,.48))
    boxes=[(r[2:5],r[5:8]) for r in art if major(r)]
    drums=[r[2:] for r in art if r[1]=="drum"]
    visibility=Visibility(boxes,drums,shadow_meshes(level))
    work=[]
    bats=[]
    patches=Buckets()
    for i,row in enumerate(art):
        material,shape,*r=row
        faces=box_faces(row) if shape in ("box","fit","slope","yawFit","deckTrim") else []
        if shape=="drum": faces=drum_faces(row)
        bats.append([None]*(len(faces) or 1))
        if not faces:
            sample=(r[0],r[1],r[2])
            if shape=="pipe": sample=scale(add(r[:3],r[3:6]),.5)
            if shape=="screen":
                normal=((0,0,1),(1,0,0),(0,0,-1),(-1,0,0))[r[5]]
            else: normal=(0,1,0)
            work.append([i,0,1,1,Face(tuple(sample),ZERO,ZERO,normal)])
        for k,f in enumerate(faces):
            w,h=chart_size(f)
            work.append([i,k,w,h,f])
            if f.area<1.6 or material.startswith(("lights/","andromeda-lamp/")): continue
            U=min(10,max(1,math.ceil(math.hypot(*f.u)*.72)))
            V=min(9,max(1,math.ceil(math.hypot(*f.v)*.72)))
            for u in range(U):
                for v in range(V):
                    p=f.point((u+.5)/U,(v+.5)/V)
                    d=point_irradiance(p,f.normal,lights.cells[Buckets.cell(p)],visibility)
                    response=mul(d,profiles[material])
                    if max(response)>.018:
                        patches.add(p,(p,f.normal,response,f.area/(U*V)))
    def incident(p,n):
        direct=point_irradiance(p,n,lights.cells[Buckets.cell(p)],visibility)
        bounce=bounce_irradiance(p,n,patches.vicinity(p),visibility)
        return direct,bounce

    def lighting(direct,bounce,ambient):
        return tuple(min(LIGHTMAP_RANGE,ambient+q) for q in add(direct,bounce))

    def vertex_light(p,n):
        return lighting(*incident(p,n),contact_light(p,n,visibility))

    if level.get("props"):
        bake_props(level,vertex_light,srgb_linear)
    width,height=pack_charts(work)
    if height>4096: raise ValueError(f"Radiosity atlas too high: {height}")
    atlas=Image.new("RGB",(width,height))
    dst=atlas.load()
    direct_energy=bounce_energy=texels=0
    for i,k,w,h,f,x,y in work:
        # Sample texel centers across the face. The 2 px extrusion keeps
        # bilinear filtering independent of neighboring charts.
        for j in range(h):
            t=(j+.5)/h
            for u in range(w):
                p=f.point((u+.5)/w,t)
                d,b=incident(p,f.normal)
                direct_energy+=sum(d); bounce_energy+=sum(b);texels+=1
                # Linear RGB, with headroom above unit intensity for overlapping
                # fixtures. Low ambient light keeps occluded deck seams visible.
                ambient=AMBIENT
                if f.normal[1]>.95 and any(tree.lo[0]-.5<p[0]<tree.hi[0]+.5 and
                        tree.lo[2]-.5<p[2]<tree.hi[2]+.5 and tree.lo[1]-.5<p[1]<tree.hi[1]
                        for tree in visibility.meshes):
                    ambient=contact_light(p,f.normal,visibility)
                rgb=tuple(round(255*q/LIGHTMAP_RANGE) for q in lighting(d,b,ambient))
                for dy in (range(-GUTTER,1) if j==0 else range(0,GUTTER+1) if j==h-1 else (0,)):
                    for dx in (range(-GUTTER,1) if u==0 else range(0,GUTTER+1) if u==w-1 else (0,)):
                        dst[x+u+dx,y+j+dy]=rgb
        # Samples sit at texel centres, so the face spans the outer edges.
        # Keep constant axes pinned to their sole sample, including drum caps.
        du=.5 if w==1 else 0
        dv=.5 if h==1 else 0
        bats[i][k]=[(x+du)/width,(y+dv)/height,(x+w-du)/width,(y+h-dv)/height]
    atlas.save(directory/"cold-return-lightmap.png")
    level["radiosity"]={"version":1,"range":LIGHTMAP_RANGE,"atlas":"cold-return-lightmap.png","charts":bats,"size":[width,height],
                        "directMean":direct_energy/(3*texels),"bounceMean":bounce_energy/(3*texels),
                        "patches":sum(map(len,patches.cells.values())),"texels":texels}
    return level["radiosity"]
