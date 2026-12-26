"""Static equipment made with the character loft/UV tools and lit at its vertices."""
from base64 import b64encode
from collections import defaultdict
from functools import lru_cache
import math
import random
import struct

from PIL import Image, ImageDraw

from enemy_mesh import EnemyMesh, UP, cross, dot, loft, rigid, section, sub, transform, unit
from prop_campaign import CAMPAIGN_MODELS, curves
from prop_freight import console, freight, winch
from prop_pressure import ATLAS_SIZE, PAD, PANELS, pack_panels, toolBench, supplyRack, powerCabinet
from prop_plant import dewar, turbine
from prop_salvage import cradle, tug
from prop_terminal import terminal, workstation
from prop_valve import valve
from prop_landmarks import accelerator, press, substation

MODELS={f.__name__:f for f in (console, freight, winch, dewar, turbine, cradle, tug,
                               terminal, workstation, valve, accelerator, press, substation,
                               toolBench, supplyRack, powerCabinet)}
PAINT={
    "rubber":0x303036, "iron":0x49505A, "steel":0x87959A, "silver":0xD6E4E2,
    "ivory":0xF5E8CC, "ochre":0xF2A832, "orange":0xEB6229, "red":0xBA3020,
    "petrol":0x315466, "teal":0x379F9C, "glass":0x133543, "black":0x141C26,
    "cyan":0x50F9FF, "amber":0xFF9414, "white":0xFFF9E5, "stripe":0xFFC34C, "vent":0x849098,
    "scope":0x67FFDF, "slate":0x73868E, "oxide":0x98492F, "brass":0x977044,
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


def paint_atlas(path=None):
    """Keep the original finish tiles and fitted colour panels in one material."""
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
                # Grime at joints, shallow pressed seams and pitting. Keep
                # broad variation so some weathering survives mip filtering.
                grain=Image.new("L",(12,12))
                grain.putdata([rng.randrange(159,248) for _ in range(144)])
                tile.paste(grain.resize((112,112),Image.Resampling.BICUBIC),(8,8))
                for edge in (8,119):
                    pen.line((edge,8,edge,119),94,2)
                    pen.line((8,edge,119,edge),94,2)
                for _ in range(38):
                    x,y=rng.randint(10,117),rng.randint(10,117)
                    pen.line((x,y,min(119,x+rng.randint(1,9)),y-1),rng.choice((98,240)),1)
                for x in (13,114):
                    for y in (13,114):
                        pen.ellipse((x-2,y-2,x+2,y+2),94)
                        pen.point((x-1,y-1),255)
            for _ in range(150):
                x,y=rng.randrange(128),rng.randrange(128)
                if min(x,y,127-x,127-y)<13 or rng.random()<.14:
                    pen.line((x,y,x+rng.randrange(2,11),y-2),rng.randrange(84,230))
            tile.putdata([max(0,min(255,p+rng.randrange(-9,10))) for p in tile.getdata()])
        sheet.paste(tile,(k%2*128,k//2*128))
    atlas=Image.new("RGB",(ATLAS_SIZE,ATLAS_SIZE))
    atlas.paste(sheet.convert("RGB"),(0,0))
    pack_panels(atlas)
    if path is not None:
        atlas.save(path)
    return atlas


def finish_uv(material,coords):
    # Reuse a complete detail tile on each facet, including tapered loft caps.
    smooth=LENSES|{"glass","black"}
    tile=1 if material=="stripe" else 2 if material=="vent" else 3 if material in smooth else 0
    u,v=zip(*coords)
    du,dv=max(u)-min(u),max(v)-min(v)
    left,top=128*(tile%2)+3,128*(tile//2)+3
    height=122
    if material=="scope": height=76
    elif tile==3: top,height=224,28
    width=122
    if material in PANELS:
        left,top,right,bottom=PANELS[material][1]
        width,height=right-left-2*PAD,bottom-top-2*PAD
        left+=PAD
        top+=PAD
    return [((left+width*(x-min(u))/du)/ATLAS_SIZE,(top+height*(y-min(v))/dv)/ATLAS_SIZE) for x,y in coords]


@lru_cache(maxsize=len(MODELS)+len(CAMPAIGN_MODELS))
def model(name):
    mesh=PropMesh(name)
    (MODELS[name] if name in MODELS else CAMPAIGN_MODELS[name])(mesh)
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


def placement(level,prop):
    a,z,b,Z=footprint(level,prop)
    bounds,_=model(prop["model"])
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

    return place


def placed_faces(level,prop):
    for _,material,vertices,normal,uv in mesh_faces(prop["model"],placement(level,prop)):
        yield material,vertices,normal,uv


def mesh_faces(name,place):
    bounds,faces=model(name)
    for index,(material,points,uv) in enumerate(faces):
        if all(p[1]<=bounds[1][0]+.00001 for p in points): continue
        vertices=[place(p) for p in points]
        p,q,r0=vertices[:3]
        normal=unit(cross(sub(q,p),sub(r0,p)))
        yield index,material,vertices,normal,uv


def shadow_meshes(level):
    """Same triangle fan as the render stream, including gaps in each model."""
    for prop in level.get("props",()):
        yield [(points[0],points[i-1],points[i])
               for _,points,_,_ in placed_faces(level,prop) for i in range(2,len(points))]


def lighting_faces(points,uv):
    """Split broad faces for interpolated vertex light. Keep the original UVs."""
    spans=[max(axis)-min(axis) for axis in zip(*points)]
    k=spans.index(max(spans))
    if spans[k]<=.50:
        yield points,uv
        return
    cut=min(p[k] for p in points)+spans[k]*.5
    halves=[([],[]),([],[])]
    for i,b in enumerate(points):
        a=points[i-1]
        da,db=a[k]-cut,b[k]-cut
        if da*db<0 and min(abs(da),abs(db))>1e-7:
            t=da/(da-db)
            p=tuple(x+t*(y-x) for x,y in zip(a,b))
            st=tuple(x+t*(y-x) for x,y in zip(uv[i-1],uv[i]))
            for vertices,coords in halves:
                vertices.append(p)
                coords.append(st)
        for side in (-1,1):
            if side*db>=-1e-7:
                vertices,coords=halves[side>0]
                vertices.append(b)
                coords.append(uv[i])
    for vertices,coords in halves:
        yield from lighting_faces(vertices,coords)


def matte_color(paint,light):
    # Compress bright lamps before interpolation, preserving their hue.
    rgb=tuple(c*l for c,l in zip(paint,light))
    peak=max(rgb)
    if peak<=.32: return rgb
    shoulder=.42
    mapped=.32+shoulder*(1-math.exp(-((peak-.32)/shoulder)))
    return tuple(c*mapped/peak for c in rgb)


def patch_controls(prop,place,atlas,paints,irradiance):
    """Emit the same 3x3 control spans as a Q3 type-2 surface, without tessellating."""
    for index,(material,rows) in enumerate(curves(prop["model"])):
        key=(prop["model"],~index)
        grid=[[place(p) for p in row] for row in rows]
        w,h=len(grid[0]),len(grid)
        if min(w,h)<3 or not (w%2 and h%2) or any(len(row)!=w for row in grid):
            raise ValueError("Invalid patchDef2 grid")
        controls=[]
        for j,row in enumerate(grid):
            line=[]
            for i,point in enumerate(row):
                du=sub(row[min(w-1,i+1)],row[max(0,i-1)])
                dv=sub(grid[min(h-1,j+1)][i],grid[max(0,j-1)][i])
                normal=unit(cross(dv,du))
                uv=atlas.uv(key,i/(w-1),j/(h-1))
                rgb=lit_finish(paints[material],irradiance(point,normal),True)
                line.append(VERTEX.pack(*point,*normal,*uv,*rgb))
            controls.append(line)
        for y in range(0,h-2,2):
            for x in range(0,w-2,2):
                for row in controls[y:y+3]:
                    yield b"".join(row[x:x+3])


def lit_finish(paint,light,baked):
    rgb=matte_color(paint,light)
    # Atlas enamel already carries the albedo. Keep the same highlight
    # compression but let bare metal take the light without the paint tint.
    return tuple(c/p for c,p in zip(rgb,paint)) if baked else rgb


def bake_props(level,irradiance,srgb_linear,atlas=None):
    paints={name:tuple(srgb_linear(((rgb>>s)&255)/255) for s in (16,8,0)) for name,rgb in PAINT.items()}
    # Full-colour panels need irradiance without a second coat of vertex paint.
    paints.update(dict.fromkeys(PANELS,(1.,1.,1.)))
    batches=defaultdict(lambda:(bytearray(),bytearray(),bytearray()))
    for prop in level["props"]:
        a,_,z,b,_,Z=level["solids"][prop["solid"]]
        # Batch by bay so distant switchbacks can be culled together.
        vertices,indices,patches=batches[math.floor((a+b+30)/60),math.floor((z+Z)/32)]
        name=prop["model"]
        place=placement(level,prop)
        if atlas:
            patches.extend(b"".join(patch_controls(prop,place,atlas,paints,irradiance)))
        for index,material,points,normal,uv in mesh_faces(name,place):
            uv,baked=atlas.face(name,index,uv) if atlas else (uv,False)
            paint=paints[material]
            shared={}
            faces=[(points,uv)] if material in LENSES else lighting_faces(points,uv)
            for polygon,coords in faces:
                fan=[]
                for point,st in zip(polygon,coords):
                    if point not in shared:
                        if material in LENSES:
                            rgb=[c*1.6 for c in paint]
                        else:
                            rgb=lit_finish(paint,irradiance(point,normal),baked)
                        shared[point]=len(vertices)//VERTEX.size
                        vertices.extend(VERTEX.pack(*point,*normal,*st,*rgb))
                    fan.append(shared[point])
                for i in range(2,len(fan)):
                    indices.extend(TRIANGLE.pack(fan[0],fan[i-1],fan[i]))
    level["propMeshes"]=[]
    for v,i,patches in batches.values():
        mesh={"vertices":b64encode(v).decode(),"indices":b64encode(i).decode()}
        if patches:
            mesh["patchDef2"]=b64encode(patches).decode()
        level["propMeshes"].append(mesh)
