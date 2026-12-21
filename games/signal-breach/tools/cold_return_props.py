"""Static equipment made with the character loft/UV tools and lit at its vertices."""
from base64 import b64encode
from collections import defaultdict
from functools import lru_cache
import math
import random
import struct

from PIL import Image, ImageDraw

from enemy_mesh import EnemyMesh, UP, cross, dot, loft, rigid, section, sub, transform, unit
from prop_freight import console, freight, winch
from prop_plant import dewar, turbine
from prop_salvage import cradle, tug
from prop_terminal import terminal, workstation
from prop_valve import valve
from prop_landmarks import accelerator, siphon
from prop_wreck import wreck

MODELS={f.__name__:f for f in (console, freight, winch, dewar, turbine, cradle, tug,
                               terminal, workstation, valve, accelerator, siphon, wreck)}
PAINT={
    "rubber":0x303036, "iron":0x49505A, "steel":0x87959A, "silver":0xD6E4E2,
    "ivory":0xF5E8CC, "ochre":0xF2A832, "orange":0xEB6229, "red":0xBA3020,
    "petrol":0x315466, "teal":0x379F9C, "glass":0x133543, "black":0x141C26,
    "cyan":0x50F9FF, "amber":0xFF9414, "white":0xFFF9E5, "stripe":0xFFC34C, "vent":0x849098,
    "scope":0x67FFDF, "oxblood":0x961935, "scarlet":0xF23443, "coral":0xFF7662,
}
LENSES={"cyan","amber","white","scope"}
VERTEX=struct.Struct("<11f")  # position, normal, UV, linear RGB
TRIANGLE=struct.Struct("<3H")


class PropMesh(EnemyMesh):
    def __init__(self, name):
        super().__init__(name,"Mount",(0,0,0))

    def part(self,name,material,rings,matrix):
        loft(self,name,rings,matrix,[rigid(0)]*len(rings),material,(material,material))

    def box(self,name,material,center,size,bevel=0,taper=1,yaw=0):
        w,h,d=(v*.5 for v in size)
        c,s=math.cos(yaw),math.sin(yaw)
        basis=transform(center,(c,0,-s),(-s,0,-c),UP)
        rings=[section(w*r,d*r,y,bevel,sides=8 if bevel else 4) for y,r in ((-h,1),(h,taper))]
        self.part(name,material,rings,basis)

    def bar(self,name,material,start,end,profile):
        axis=unit(sub(end,start))
        u=unit(cross(UP if abs(axis[1])<.98 else (0,0,1),axis))
        self.part(name,material,profile,transform(start,u,cross(axis,u),axis))

    def tube(self,name,material,start,end,radius,sides=8,tip=None):
        angles=[math.tau*i/sides for i in range(sides)]
        rings=[[(math.cos(a)*r,math.sin(a)*r,z) for a in angles]
               for z,r in ((0,radius),(math.dist(start,end),tip if tip is not None else radius))]
        self.bar(name,material,start,end,rings)

    def beam(self,name,material,start,end,width,depth):
        self.bar(name,material,start,end,[section(width/2,depth/2,z,sides=4)
                                         for z in (0,math.dist(start,end))])


def paint_atlas(path):
    """Four tileable-in-isolation detail finishes. Vertex paint supplies all hue."""
    rng=random.Random(741)
    sheet=Image.new("L",(256,256))
    for k in range(4):
        tile=Image.new("L",(128,128),242)
        pen=ImageDraw.Draw(tile)
        if k==1:
            for x in range(-128,192,42):
                pen.polygon([(x,0),(x+18,0),(x-58,128),(x-76,128)],38)
        elif k==2:
            for y in range(10,116,14):
                pen.rectangle((9,y,118,y+10),43)
                pen.line((10,y+11,117,y+11),255,2)
                pen.line((10,y+7,117,y+7),115,3)
        elif k==3:
            # Phosphor scope, sweep, contact blips and a bank of level bars.
            # Leave a neutral strip below the display for unpatterned glass.
            pen.rectangle((0,0,127,83),18)
            for x in range(6,123,8): pen.line((x,4,x,78),40)
            for y in range(5,79,8): pen.line((4,y,123,y),40)
            for r in (14,28):
                pen.ellipse((38-r,42-r,38+r,42+r),outline=154,width=2)
            pen.pieslice((10,14,66,70),275,322,90)
            pen.line((38,42,60,25),255,3)
            for x,y in ((28,32),(47,56),(53,30)):
                pen.rectangle((x-2,y-2,x+2,y+2),255)
            for i,w in enumerate((33,21,38,12,24)):
                y=15+i*8
                pen.rectangle((76,y,76+w,y+3),226)
            pen.line([(76,63),(86,63),(90,56),(96,70),(101,63),(115,63)],235,2)
        if k!=3:
            pen.rectangle((4,4,123,123),outline=149,width=2)
            pen.rectangle((6,6,121,121),outline=255,width=2)
            if k==0:
                for x in (11,116):
                    for y in (11,116):
                        pen.ellipse((x-2,y-2,x+2,y+2),94)
                        pen.point((x-1,y-1),255)
            for _ in range(150):
                x,y=rng.randrange(128),rng.randrange(128)
                if min(x,y,127-x,127-y)<13 or rng.random()<.14:
                    pen.line((x,y,x+rng.randrange(2,11),y-2),rng.randrange(84,230))
            tile.putdata([max(0,min(255,p+rng.randrange(-9,10))) for p in tile.getdata()])
        sheet.paste(tile,(k%2*128,k//2*128))
    sheet.convert("RGB").save(path)


def finish_uv(material,coords):
    # Reuse a complete detail tile on each facet, including tapered loft caps.
    smooth=LENSES|{"glass","black","scarlet","oxblood","coral"}
    tile=1 if material=="stripe" else 2 if material=="vent" else 3 if material in smooth else 0
    u,v=zip(*coords)
    du,dv=max(u)-min(u),max(v)-min(v)
    left,top=128*(tile%2)+3,128*(tile//2)+3
    height=122
    if material=="scope": height=76
    elif tile==3: top,height=224,28
    return [((left+122*(x-min(u))/du)/256,(top+height*(y-min(v))/dv)/256) for x,y in coords]


@lru_cache(maxsize=len(MODELS))
def model(name):
    mesh=PropMesh(name)
    MODELS[name](mesh)
    faces={}
    for chart in mesh.charts:
        for points,_,uv in chart.faces:
            # Drop coincident end caps where two turned parts meet.
            key=tuple(sorted(tuple(round(x,6) for x in p) for p in points))
            if key in faces:
                del faces[key]
            else:
                faces[key]=(chart.surface,points,finish_uv(chart.surface,uv))
    axes=list(zip(*(point for _,points,_ in faces.values() for point in points)))
    bounds=[(min(a),max(a)) for a in axes]
    return bounds, list(faces.values())


def footprint(level,prop):
    a,_,z,b,_,Z=level["solids"][prop["solid"]]
    if "mount" in prop:
        x,t,w,d=prop["mount"]
        x+=(a+b)*.5
        t+=(z+Z)*.5
        if not (a<=x-w/2<x+w/2<=b and z<=t-d/2<t+d/2<=Z):
            raise ValueError(f"Mount outside host: {prop}")
        return x-w/2,t-d/2,x+w/2,t+d/2
    return a,z,b,Z


def placed_faces(level,prop):
    a,z,b,Z=footprint(level,prop)
    bounds,faces=model(prop["model"])
    (l,r),(bottom,top),(f,n)=bounds
    turns=prop["turns"]%4
    dx,dz=b-a-.08,Z-z-.08
    if turns%2: dx,dz=dz,dx
    sx,sz=dx/(r-l),dz/(n-f)
    # Keep round parts round even on the long, narrow bridge stops.
    stretch=1 if prop["model"] in ("turbine","dewar","valve") else 1.22
    sx,sz=min(sx,sz*stretch),min(sz,sx*stretch)
    sy=(prop["top"]-prop["base"])/(top-bottom)

    def place(point):
        x,y,t=point
        u,v=(x-(l+r)*.5)*sx,(t-(f+n)*.5)*sz
        for _ in range(turns): u,v=v,-u
        return (a+b)*.5+u,prop["base"]+(y-bottom)*sy,(z+Z)*.5+v

    for material,points,uv in faces:
        if all(p[1]<=bottom+.00001 for p in points): continue
        vertices=[place(p) for p in points]
        p,q,r0=vertices[:3]
        normal=unit(cross(sub(q,p),sub(r0,p)))
        yield material,vertices,normal,uv


def occluders(level):
    # Inset coarse hulls cast contact shadows on the deck without allocating charts.
    for prop in level.get("props",()):
        a,z,b,Z=footprint(level,prop)
        x,t=.13*(b-a),.13*(Z-z)
        height=prop["top"]-prop["base"]
        yield ((a+x,prop["base"],z+t),(b-x,prop["base"]+.84*height,Z-t))


def bake_props(level,irradiance,srgb_linear):
    paints={name:tuple(srgb_linear(((rgb>>s)&255)/255) for s in (16,8,0)) for name,rgb in PAINT.items()}
    batches=defaultdict(lambda:(bytearray(),bytearray()))
    for prop in level["props"]:
        a,_,z,b,_,Z=level["solids"][prop["solid"]]
        # Batch by bay so distant switchbacks can be culled together.
        vertices,indices=batches[math.floor((a+b+30)/60),math.floor((z+Z)/32)]
        for material,points,normal,uv in placed_faces(level,prop):
            first=len(vertices)//VERTEX.size
            for point,st in zip(points,uv):
                paint=paints[material]
                if material in LENSES:
                    rgb=[c*1.6 for c in paint]
                else:
                    direct=irradiance(point,normal)
                    height=(point[1]-prop["base"])/(prop["top"]-prop["base"])
                    fill=(.33+.14*normal[1]+.07*normal[2])*(.55+.45*height)
                    rgb=[c*(fill+min(1.25,d)) for c,d in zip(paint,direct)]
                vertices.extend(VERTEX.pack(*point,*normal,*st,*rgb))
            for i in range(2,len(points)):
                indices.extend(TRIANGLE.pack(first,first+i-1,first+i))
    level["propMeshes"]=[{"vertices":b64encode(v).decode(),"indices":b64encode(i).decode()}
                         for v,i in batches.values()]
