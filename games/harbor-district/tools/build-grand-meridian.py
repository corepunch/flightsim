#!/usr/bin/env python3
"""Original Grand Meridian public lobby. Bake through the shared Q3 pipeline.

Metre axes are those of every Q3 brush source (+Z up), and convert to runtime
(x,z,-y). Architecture stays editable here, not in runtime SceneKit code.
"""
from pathlib import Path
import argparse, hashlib, json, math, random, shutil, struct, sys, tempfile
from PIL import Image, ImageDraw, ImageFont

GAME=Path(__file__).resolve().parents[1]
REPO=GAME.parents[1]
sys.path.insert(0,str(REPO/'tools/bsp'))
from compile_q3_world import compile_world
from static_model_hpr5 import near_obj
from static_model_obj import export_obj
from meridian_architecture import build_joinery
from meridian_depth_proof import measure as measure_architecture
from meridian_wall_art import ROOT as RELIEF_ROOT, OUT as RELIEF_EXPORT, check as check_reliefs

FONT=REPO/"games/driftline/art/type/russo-one/RussoOne-Regular.ttf"
# Original shared Scener furniture; no parallel native mesh or novel asset.
FURNITURE={"clubSofa":((-7.4,24.6,0),(-3.15,24.6,0)),
           "clubChair":((-7.7,19.65,180),(-2.7,19.65,180)),
           "ovalTable":((-7.4,22.4,0),(-3.1,22.4,0))}
# Alternating sculpted reliefs, not identical pictures on every aisle.
# Map +Y inbound; side -1 mounts to the left wall, +1 to the right.
WALL_RELIEFS={"MeridianSunburst":((-1,6.2),(1,6.2),(-1,16.3),(-1,24.1)),
              "MeridianHarborRelief":((-1,12.3),(1,12.3),(-1,21.3))}
PROP_SLOT={0:"wood1",2:"wood_dark",4:"leather",10:"cream"}
PROP_SHARED={"wood1","cream"}

def prop_texture(role):
    area="data" if role in PROP_SHARED else "art"
    return GAME/area/"street-props"/(role+".jpg")

def furniture_sources():
    result={}
    for key in FURNITURE:
        path=GAME/"art/street-props"/(key+".hprop")
        editable=REPO/"plugins/city/tools/scener/prefabs/furniture"/(key+".blk")
        obj,roles,triangles,bounds=near_obj(path,lambda slot:PROP_SLOT[slot])
        result[key]={"obj":obj,"roles":roles,"triangles":triangles,"bounds":bounds,
                     "source":str(path.relative_to(REPO)),"sha256":hashlib.sha256(path.read_bytes()).hexdigest(),
                     "prefab":str(editable.relative_to(REPO)),"prefabSHA256":hashlib.sha256(editable.read_bytes()).hexdigest()}
    for key,receipt in check_reliefs().items():
        path=RELIEF_EXPORT/(key+".obj");editable=RELIEF_ROOT/(key+".blk")
        result[key]={"obj":path.read_text(),"roles":receipt["roles"],"triangles":receipt["triangles"],
                     "bounds":receipt["bounds"],"source":str(path.relative_to(REPO)),"sha256":receipt["exportSHA256"],
                     "prefab":str(editable.relative_to(REPO)),"prefabSHA256":receipt["sourceSHA256"]}
    return result

def furniture_stage(furniture,source,work,textures):
    modeldir=work/"baseq3/models";modeldir.mkdir(parents=True,exist_ok=True)
    staging=work/"source-models";staging.mkdir()
    for name,row in furniture.items():
        mesh=staging/(name+".obj");mesh.write_text(row["obj"])
        slug="meridian-"+name.lower()
        obj,mtl,roles,triangles=export_obj([(name,mesh,(0,0,0),0)],lambda m:"meridian-props/"+m,slug+".mtl")
        if triangles!=row["triangles"] or roles!=["meridian-props/"+m for m in row["roles"]]:raise ValueError(name)
        (modeldir/(slug+".obj")).write_text(obj);(modeldir/(slug+".mtl")).write_text(mtl)
    for role in PROP_SLOT.values():
        target=textures/"meridian-props"/(role+".jpg");target.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(prop_texture(role),target)
    # Distinct compiler shader role is vertex-lit; exact same existing brass
    # raster at runtime. Temporary alias never enters the shipped texture tree.
    shutil.copyfile(textures/"meridian/brass.jpg",textures/"meridian-props/brass.jpg")

def validate_cooked_furniture(data,source,furniture):
    def lump(i):
        a,n=struct.unpack_from("<ii",data,8+8*i);return data[a:a+n]
    roles=[r[0].split(b"\0")[0].decode("ascii")for r in struct.iter_unpack("<64sii",lump(1))]
    verts=list(struct.iter_unpack("<10f4B",lump(10)));count=0;light=set();seen=set();curved=0;title=0;titleFront=0;outward=[]
    reliefs={(side,y):[] for placements in WALL_RELIEFS.values()for side,y in placements}
    for f in struct.iter_unpack("<26i",lump(13)):
        role=roles[f[0]]
        rows=verts[f[3]:f[3]+f[4]]
        if f[2]==2:
            if f[7]<0:raise ValueError("Column patches must receive real BSP lightmaps")
            curved+=1
            for v in rows:
                x,y,z=(p/32 for p in v[:3]);cx,cy=min(((a,c)for a in (-7.15,7.15)for c in (5.4,10.05,13.4)),key=lambda p:math.hypot(x-p[0],y-p[1]))
                radius=math.hypot(x-cx,y-cy)
                if .31<z<5.43 and radius>.01:outward.append(((x-cx)*v[7]+(y-cy)*v[8])/radius)
        if role=="textures/meridian/lobby-title":
            if f[7]<0:raise ValueError("Painted lettering must receive the wall's actual lightmap")
            title+=1
            if max(v[3] for v in rows)>.95:
                if any(v[8]>-.99 or abs(v[1]/32-14.7)>.003 for v in rows):raise ValueError("Title is not on its actual wall front")
                low=min(rows,key=lambda v:v[2]);high=max(rows,key=lambda v:v[2]);left=min(rows,key=lambda v:v[0]);right=max(rows,key=lambda v:v[0])
                if not (low[4]>.95 and high[4]<.05 and left[3]<.05 and right[3]>.95):raise ValueError("Mirrored or inverted title diffuse UV")
                titleFront+=1
            elif max(v[3]for v in rows)>.04:raise ValueError("A second face contains visible lettering")
        if role=="textures/meridian/art":raise ValueError("Obsolete flat picture surface survived the bake")
        if role=="textures/meridian-props/brass":
            # This shader is exclusive to carved wall reliefs. Verify actual
            # Q3 imported geometry at every physical wall, not just model count.
            for v in rows:
                x,y,z=(p/32 for p in v[:3]);side=1 if x>0 else -1
                chosen=min((p for p in reliefs if p[0]==side),key=lambda p:abs(y-p[1]))
                forward=side*(side*9.36-x)
                if abs(y-chosen[1])>.60 or not 1.50<z<2.42 or not -.025<forward<.14:
                    raise ValueError(f"Relief angle, scale or mount drift: {chosen}/{x,y,z}")
                reliefs[chosen].append((forward,(-side)*v[7],v[10:13]))
        if not role.startswith("textures/meridian-props/"):continue
        if f[2]!=3 or f[7]!=-3 or f[6]%3:raise ValueError(f"non-vertex-lit furniture surface: {role}/{f[2]}/{f[7]}")
        count+=f[6]//3;seen.add(role.removeprefix("textures/"));light.update(v[10:13]for v in verts[f[3]:f[3]+f[4]])
    for mount,rows in reliefs.items():
        if len(rows)<100 or max(r[0]for r in rows)<.095 or sum(r[1]>.95 for r in rows)<30 or len({r[2]for r in rows})<8:
            raise ValueError(f"Flat, reversed or unlit wall relief at {mount}: {len(rows)} vertices")
    expected=sum(len((FURNITURE|WALL_RELIEFS)[name])*row["triangles"]for name,row in furniture.items())
    if count!=expected or seen!=set(source["vertexModelNames"]) or len(light)<4 or not any(max(c)>0 for c in light) or curved!=len(source["patches"]) or titleFront!=1 or len(outward)<200 or min(outward)<.985:
        raise ValueError(f"compiled hotel mismatch: {count}/{expected} tris, {seen}, {len(light)} RGBs, {curved} patches, {title} painted faces, {titleFront} front lettering faces; normal min {min(outward,default=-1)}")
    return {"vertexTriangles":count,"vertexRGBs":len(light),"curvedPatches":curved,"paintedTitleFaces":title,"paintedFrontFaces":titleFront,"outwardShaftNormals":len(outward),"minimumOutwardNormalDot":min(outward),"materialRoles":sorted(seen),"wallReliefInstances":sum(map(len,WALL_RELIEFS.values())),"wallReliefMounts":[{"side":side,"y":y,"frontExtent":max(r[0]for r in rows),"brassVertexRGBs":len({r[2]for r in rows})}for (side,y),rows in reliefs.items()],"wallReliefTriangles":sum(len(WALL_RELIEFS[name])*furniture[name]["triangles"]for name in WALL_RELIEFS)}

MATERIALS={
 'pale-stone':(203,193,171), 'ivory':(219,211,190), 'dark-walnut':(76,45,29),
 'brass':(151,118,63), 'marble':(201,193,177), 'black-marble':(53,49,47),
 'red-carpet':(110,36,39), 'velvet':(83,40,47), 'glow':(244,215,164),
 'green':(61,76,48), 'book':(134,93,61),
}

def rasters(root):
    out=root/'meridian';out.mkdir(parents=True,exist_ok=True)
    for i,(name,base) in enumerate(MATERIALS.items()):
        n=128 if name in ('brass','glow','green','velvet','book') else 256
        # Preserve the established raster seeds after removing obsolete picture art.
        r=random.Random(63289+i+(i>=9));image=Image.new('RGB',(n,n));p=image.load()
        # Periodic low-frequency fields, not uniformly repeated synthetic
        # stripes: every stone tile has its own diagonal, warped vein field.
        grids={k:[[r.random() for _ in range(k)] for _ in range(k)] for k in (3,7,17,37)}
        def noise(u,v,k):
            X,Y=u*k,v*k;i,j=math.floor(X),math.floor(Y);fx,fy=X-i,Y-j
            fx=fx*fx*(3-2*fx);fy=fy*fy*(3-2*fy);g=grids[k]
            return (g[j%k][i%k]*(1-fx)+g[j%k][(i+1)%k]*fx)*(1-fy)+(g[(j+1)%k][i%k]*(1-fx)+g[(j+1)%k][(i+1)%k]*fx)*fy
        for y in range(n):
            for x in range(n):
                u,v=x/n,y/n;seam=0
                if name in ('marble','black-marble'):
                    # Layered-vein field with irregular widths, branches and
                    # muted cloudy mineral variation rather than sine waves.
                    c= .68*u+.43*v+.7*noise(u,v,3)+.21*noise(u,v,7)+.035*noise(u,v,37)
                    ridge=abs(math.sin((c+.09*noise(u,v,17))*math.tau*1.35))
                    seam=-24*math.exp(-(ridge/.09)**2)-8*math.exp(-(ridge/.32)**2)
                    grain=9*(noise(u,v,7)-.5)+3*(noise(u,v,37)-.5)+r.gauss(0,.8)
                elif name=='dark-walnut':
                    warped=u+.022*noise(u,v,7)+.008*noise(u,v,17)
                    grain=17*(noise(warped,v*.13,37)-.5)+5*(noise(u,v,7)-.5)+r.gauss(0,.7)
                elif name=='red-carpet':
                    grain=r.gauss(0,2.1)+2*((x+y)%2)
                    U,V=abs(u-.5),abs(v-.5);diamond=U+V
                    if abs(diamond-.34)<.008 or (abs(diamond-.25)<.008 and U>.05 and V>.05):seam=12
                else:grain=r.gauss(0,1.3)+4*(noise(u,v,17)-.5)
                p[x,y]=tuple(max(0,min(255,round(k+grain+seam))) for k in base)
        d=ImageDraw.Draw(image)
        if name=='pale-stone':
            for y in (0,n//2,n-1): d.line((0,y,n,y),fill=(160,151,134),width=1)
            for x,y0,y1 in ((0,0,n//2),(n//2,n//2,n),(n-1,0,n//2)):
                d.line((x,y0,x,y1),fill=(160,151,134),width=1)
        if name in ('marble','black-marble'):
            d.rectangle((0,0,n-1,n-1),outline=tuple(k-17 for k in base),width=1)
        image.save(out/(name+'.jpg'),quality=92,optimize=True,subsampling=0)
        if name=='glow':image.save(out/'glow-emit.jpg',quality=92,optimize=True,subsampling=0)
    # Letterform is part of the structural plaster's diffuse albedo; no
    # extruded glyph, separate decal node, shadow caster or collision shape.
    title=Image.new('RGB',(512,256));grain=Image.open(out/'ivory.jpg').convert('RGB')
    title.paste(grain,(0,0));title.paste(grain,(256,0));d=ImageDraw.Draw(title)
    label='GRAND MERIDIAN';size=50
    while True:
        font=ImageFont.truetype(str(FONT),size);bounds=d.textbbox((0,0),label,font=font)
        if bounds[2]-bounds[0]<=462:break
        size-=1
    # Upper middle of the actual tall plaster bay, warm brown/gold paint.
    d.text(((512-(bounds[2]-bounds[0]))*.5-bounds[0],110-bounds[1]),label,font=font,fill=(113,84,38))
    title.save(out/'lobby-title.jpg',quality=95,optimize=True,subsampling=0)
    # Only genuinely new run-time roles live in the room. Already-shipped
    # wood1/cream remain one shared game resource, not duplicated per world.
    props=root/'meridian-props';props.mkdir(parents=True,exist_ok=True)
    for role in PROP_SLOT.values():
        if role not in PROP_SHARED:shutil.copyfile(prop_texture(role),props/(role+'.jpg'))



def box_faces(lo,hi,tile,fitted=False,top_origin=False):
    for axis in range(3):
        for upper in (False,True):
            a=list(lo);a[axis]=hi[axis] if upper else lo[axis]
            j,k=(axis+1)%3,(axis+2)%3
            b,c,d=a.copy(),a.copy(),a.copy();b[j]=d[j]=hi[j];c[k]=d[k]=hi[k]
            face=(a,b,d,c) if upper else (a,c,d,b)
            u,v=((0,1) if axis==2 else (1,2) if axis==0 else (0,2))
            yield [p+([(p[u]-lo[u])/(hi[u]-lo[u]),(1 if top_origin else 0)+(-1 if top_origin else 1)*(p[v]-lo[v])/(hi[v]-lo[v])] if fitted else [p[u]/tile,p[v]/tile]) for p in face]


def world(furniture):
    solids=[];lights=[];spots=[];patches=[];entities=[]
    def b(mat,x0,y0,z0,x1,y1,z1,*,detail=True,tile=1.):
        lo=[x0,y0,z0];hi=[x1,y1,z1]
        if min(hi[i]-lo[i] for i in range(3))<.035:raise ValueError((mat,lo,hi))
        faces=list(box_faces(lo,hi,tile,mat=='lobby-title',mat=='lobby-title'))
        if mat=='lobby-title':
            for face in faces:
                if all(abs(p[1]-lo[1])<1e-8 for p in face):continue
                # Non-public faces use the unlettered left edge of precisely
                # the same plaster raster; don't print a second title in gallery.
                for p in face:p[3]*=.025
        solids.append({'material':'meridian/'+mat,'detail':detail,'faces':faces})
    def point(x,y,z,r,color,intensity):lights.append([x,y,z,r,*color,intensity])
    # True sealed shell, no exit into the compiler's surrounding sky box.
    b('marble',-10,-.5,-.4,10,26,0,detail=False,tile=1.6);b('ivory',-10,-.5,6.1,10,26,6.6,detail=False)
    for x0,x1 in ((-10,-9.6),(9.6,10)):b('pale-stone',x0,-.5,0,x1,26,6.1,detail=False,tile=2.)
    for y0,y1 in ((-.5,0),(25.6,26)):b('pale-stone',-9.6,y0,0,9.6,y1,6.1,detail=False,tile=2.)
    # Vestibule / reception. Side spaces filled rather than teleportable void.
    for x0,x1 in ((-9.6,-3.3),(3.3,9.6)):b('pale-stone',x0,0,0,x1,4,6.1,detail=False)
    b('ivory',-3.3,0,3.2,3.3,4,6.1,detail=False)
    for x0,x1 in ((-3.3,-1.7),(1.7,3.3)):b('dark-walnut',x0,3.65,0,x1,4.0,3.2,detail=False)
    b('dark-walnut',-1.7,3.65,2.75,1.7,4.0,3.2,detail=False)
    # Real closed glazed-look timber portal, collision identical to shell.
    b('dark-walnut',-1.65,.03,0,1.65,.23,2.82);b('brass',-1.76,.04,0,-1.65,.27,2.94);b('brass',1.65,.04,0,1.76,.27,2.94)
    b('brass',-1.76,.04,2.82,1.76,.27,2.94);b('brass',-.04,.24,1.1,.04,.32,1.5)
    for x0,x1 in ((-1.57,-.09),(.09,1.57)):
        for z0,z1 in ((.22,1.17),(1.38,2.59)):
            for x in (x0,x1-.09):b('brass',x,.232,z0,x+.07,.272,z1)
            for z in (z0,z1-.07):b('brass',x0,.232,z,x1,.272,z+.07)
            b('ivory',x0+.12,.235,z0+.12,x1-.12,.275,z1-.12)
        for x in (x0+.20,x1-.27):b('dark-walnut',x,.277,1.48,x+.07,.32,2.45)
    # Low gallery and a modest connected lounge. Rear wall has two real openings.
    b('ivory',-9.6,15,3.5,9.6,25.6,6.1,detail=False)
    for x0,x1 in ((-9.6,-6.5),(-4.3,-3.61),(3.61,4.3),(6.5,9.6)):
        b('pale-stone',x0,14.7,0,x1,15.1,3.5,detail=False)
    for x0,x1 in ((-6.5,-4.3),(4.3,6.5)):
        b('pale-stone',x0,14.7,2.8,x1,15.1,3.5,detail=False)
    b('pale-stone',-3.61,14.7,0,3.61,15.1,1.46,detail=False)
    # This is the actual front of the rear structural wall itself. The
    # title comes from the same lightmapped opaque wall polygon, not a sign
    # or thin lettering collision brush. Above the gallery door the wall
    # extends to the original high hall; there is no coplanar overlap.
    b('lobby-title',-3.61,14.7,1.46,3.61,15.1,4.90,detail=False)
    b('pale-stone',-3.61,14.7,4.90,3.61,15.1,6.1,detail=False)
    b('pale-stone',-9.6,17.8,0,-7.0,18.2,3.5,detail=False)
    b('pale-stone',-4.6,17.8,0,9.6,18.2,3.5,detail=False)
    b('pale-stone',-7.,17.8,2.8,-4.6,18.2,3.5,detail=False)
    b('pale-stone',-.6,18.2,0,9.6,25.6,3.5,detail=False)
    # Public room wainscot / skirting: thin actual relief, never blocking portals.
    for y0,y1 in ((4.1,14.65),(15.1,17.75),(18.2,25.55)):
        for x0,x1 in ((-9.58,-9.43),(9.43,9.58)):
            b('dark-walnut',x0,y0,.0,x1,y1,1.08);b('brass',x0,y0,1.08,x1,y1,1.15)
    gallery_doors=((-6.50,-4.30),(4.30,6.50)); jamb_width=.28
    # The rear dado butts against the outer jambs. Ending the timber at
    # the clear opening instead would also give it a face on the reveal.
    rear_dado=((-9.42,gallery_doors[0][0]-jamb_width),
               (gallery_doors[0][1]+jamb_width,gallery_doors[1][0]-jamb_width),
               (gallery_doors[1][1]+jamb_width,9.42))
    for y,spans in ((4.10,((-9.42,-3.35),(3.35,9.42))),(14.58,rear_dado)):
        for x0,x1 in spans:
            b('dark-walnut',x0,y,0,x1,y+.12,1.08);b('brass',x0,y,1.08,x1,y+.12,1.15)
    # Door surround, projecting jambs and moulded lintels. Their inner edges
    # are OUTSIDE the certified 2.2 m clear opening, never across it.
    for x0,x1 in gallery_doors:
        for a,z in ((x0-jamb_width,x0),(x1,x1+jamb_width)):
            # The marble plinth owns the bottom 20 cm, including its
            # opening-facing reveal. Stacking the jamb above it preserves
            # the exact solid union without two different coplanar finishes.
            b('black-marble',a-.045 if z==x0 else a,14.38,0,z if z==x0 else z+.045,14.70,.20)
            b('ivory',a,14.43,.20,z,14.70,2.80)
        b('ivory',x0-.32,14.4,2.8,x1+.32,14.70,3.10)
        b('brass',x0-.36,14.36,3.10,x1+.36,14.70,3.17)
    # Gallery rear has a genuine single open arch to the lounge. Side trim
    # follows its distinct width; no projective backdrop or fake doorway.
    for a,z in ((-7.28,-7.0),(-4.6,-4.32)):
        b('ivory',a,17.63,0,z,17.80,2.8)
    b('ivory',-7.28,17.61,2.8,-4.32,17.80,3.1)
    # Framed panel rails and skirting along the two high side walls.
    for x in (-9.34,9.34):
        lo,hi=(x-.08,x) if x<0 else (x,x+.08)
        for y in (5.0,8.0,10.95,13.50):
            b('ivory',lo,y-.05,1.25,hi,y+.05,4.70)
        b('ivory',lo,4.12,4.68,hi,14.54,4.81)
        b('pale-stone',lo-.05,4.12,5.48,hi+.05,14.54,5.65)
    # True quadratic Q3 curved masonry, with continuous angular/vertical
    # UV and convex invisible collision; no square column hiding the patch.
    def moulding(mat,x,y,profile,tile=.8):
        # Eight 45° quadratic Bezier spans, tangent-control intersection;
        # repeated geometric seam, continuous physical-length UV.
        if len(profile)<3 or len(profile)%2!=1:raise ValueError(profile)
        points=[];reference=max(r for r,z in profile)
        for r,z in profile:
            # Q3Map2 computes the authored patch normal from increasing
            # angular U and the increasing height V, the outward normal.
            row=[]
            for i in range(17):
                theta=i*math.pi/8;control=r/(math.cos(math.pi/8) if i%2 else 1.)
                if i==16:cx,cy=r,0.
                else:cx,cy=control*math.cos(theta),control*math.sin(theta)
                row.append([x+cx,y+cy,z,theta*reference/tile,-z/tile])
            points.append(row)
        patches.append({'material':'meridian/'+mat,'points':points})
    def cylinder_clip(x,y,r,z0,z1):
        # 16-sided circumscribed hull: no visible/walk-through mismatch;
        # overbound is <11 mm at the widest moulding, unlike square hulls.
        ring=[(x+r/math.cos(math.pi/16)*math.cos((i+.5)*math.tau/16),
               y+r/math.cos(math.pi/16)*math.sin((i+.5)*math.tau/16))for i in range(16)]
        lo=[[a,c,z0,a,c]for a,c in ring];hi=[[a,c,z1,a,c]for a,c in ring]
        faces=[lo[::-1],hi]
        for i in range(16):
            j=(i+1)%16;a,c=ring[i];d,e=ring[j];w=math.hypot(d-a,e-c)
            faces.append([[a,c,z0,0,z0],[d,e,z0,w,z0],[d,e,z1,w,z1],[a,c,z1,0,z1]])
        solids.append({'material':'meridian/ivory','detail':True,'collisionOnly':True,'faces':faces})
    for x in (-7.15,7.15):
        for y in (5.4,10.05,13.4):
            # Marble circular socle, layered torus/plinth, subtly tapered
            # entasis shaft, necking and stepped echinus/capital. The profile
            # control rows are physical revolved curves, not textured cubes.
            moulding('black-marble',x,y,[(.49,0),(.49,.07),(.49,.14),(.49,.18),(.43,.18)])
            moulding('pale-stone',x,y,[(.43,.18),(.43,.22),(.40,.23),(.37,.23),(.37,.27),(.37,.30),(.34,.30)])
            moulding('ivory',x,y,[(.34,.30),(.36,1.75),(.34,3.02),(.32,4.48),(.31,5.46)])
            moulding('pale-stone',x,y,[(.31,5.46),(.31,5.50),(.37,5.50),(.39,5.50),(.39,5.57)])
            moulding('ivory',x,y,[(.39,5.57),(.39,5.67),(.48,5.73),(.49,5.74),(.49,5.80)])
            moulding('pale-stone',x,y,[(.49,5.80),(.53,5.80),(.53,5.85),(.53,5.975),(.53,6.10)])
            cylinder_clip(x,y,.49,0,.30);cylinder_clip(x,y,.35,.30,5.46);cylinder_clip(x,y,.53,5.46,6.10)
    for x0,x1 in ((-9.55,-8.65),(8.65,9.55)):
        b('pale-stone',x0,4.05,5.75,x1,14.7,6.1)
    for x in (-3.35,3.35):
        b('ivory',x-.18,4.05,5.89,x+.18,14.7,6.10)
        b('pale-stone',x-.24,4.05,5.83,x+.24,14.7,5.89)
    for y in (4.3,9.45,14.47):
        b('ivory',-9.42,y-.18,5.89,9.42,y+.18,6.10)
        b('pale-stone',-9.42,y-.24,5.83,9.42,y+.24,5.89)
    # Large framed plaster panel above the rear wainscot, decor reads as
    # architecture, not a floating HUD panel.
    for x in (-3.7,3.7): b('ivory',x-.09,14.48,1.38,x+.09,14.58,4.98)
    for z in (1.38,4.90): b('ivory',-3.79,14.48,z,3.79,14.58,z+.08)
    # Marble floor border and inset runner, slight real thickness only 4 cm.
    for x0,x1 in ((-9.42,-8.85),(8.85,9.42)):
        b('black-marble',x0,4.15,0,x1,14.55,.04)
    b('red-carpet',-1.55,4.05,0,1.55,12.6,.04,tile=.7)
    for x0,x1 in ((-1.60,-1.55),(1.55,1.60)):
        b('brass',x0,4.05,0,x1,12.6,.04)
    # Reception island along one side, actual knee wall, counters and ledges.
    # The marble plinth owns the entire lower cross section in each recessed
    # cabinet bay. Do not retain a hidden walnut face behind the marble end.
    b('dark-walnut',3.65,7.05,.13,4.35,11.3,1.05)
    b('black-marble',3.5,6.95,1.05,4.5,11.4,1.17)
    last=7.05
    for y in (7.35,8.32,9.29,10.26):
        b('dark-walnut',3.65,last,0,4.35,y,.13)
        b('black-marble',3.52,y,0,4.35,y+.73,.13)
        last=y+.73
        for z in (.18,.82): b('brass',3.55,y,z,3.65,y+.73,z+.05)
        for t in (y,y+.68): b('brass',3.55,t,.18,3.65,t+.05,.87)
    b('dark-walnut',3.65,last,0,4.35,11.3,.13)
    for y in (7.6,9.1,10.6):
        b('brass',4.05,y,.0,4.2,y+.12,.83)
        b('book',3.87,y-.16,1.17,4.33,y+.14,1.22)
    # Cast reliefs are actual original Scener models compiled entirely into
    # the BSP, with shallow solid hulls matched to their wall projection.
    # Source +Z faces the room: rotate +90 on west and -90 on east.
    for name,placements in WALL_RELIEFS.items():
        row=furniture[name];lo,hi=row['bounds']
        for side,y in placements:
            wall=side*9.36;z=1.96;angle=-90*side
            X=sorted((wall-side*lo[2],wall-side*hi[2]));Y=sorted((y-side*lo[0],y-side*hi[0]))
            box=[X[0],Y[0],z+lo[1]],[X[1],Y[1],z+hi[1]]
            solids.append({'material':'meridian/ivory','collisionOnly':True,'detail':True,'faces':list(box_faces(*box,1.))})
            entities.append({'model':'models/meridian-'+name.lower()+'.obj','origin':[wall,y,z],'angle':angle})
    def lamp(x,y,z):
        # Original symmetrical art-deco chandelier, with eight discrete
        # suspended opal fixtures and two crossed bronze arms.
        b('brass',x-.10,y-.10,z+.08,x+.10,y+.10,z+.86)
        b('brass',x-.68,y-.08,z+.02,x+.68,y+.08,z+.12)
        b('brass',x-.08,y-.68,z+.02,x+.08,y+.68,z+.12)
        b('glow',x-.22,y-.22,z-.09,x+.22,y+.22,z+.04)
        for dx,dy in ((-.62,0),(.62,0),(0,-.62),(0,.62),(-.43,-.43),(.43,-.43),(-.43,.43),(.43,.43)):
            b('brass',x+dx-.09,y+dy-.09,z+.12,x+dx+.09,y+dy+.09,z+.36)
            b('glow',x+dx-.12,y+dy-.12,z-.04,x+dx+.12,y+dy+.12,z+.14)
        if y<9:
            spots.append({'origin':[x,y,z-.27],'target':[x,y,0.2],'cone':105,'strength':620,'color':[1,.88,.72]})
        else:point(x,y,z-.3,9,(1,.83,.63),220)
    lamp(0,7.35,5.22);lamp(0,11.65,5.22)
    for x,y,z in [(0,2,2.86),(-5.4,16.4,3.12),(5.4,16.4,3.12),(-5.5,21.8,3.12)]:
        b('brass',x-.38,y-.28,z+.1,x+.38,y+.28,z+.34)
        b('glow',x-.3,y-.21,z,x+.3,y+.21,z+.12)
        point(x,y,z-.25,6.2,(1,.86,.69),102)
    # Reuse canonical original Scener HPR5 near meshes. Each placement is
    # an ordinary Q3 misc_model. Collision only is a closed certified hull
    # derived from exact oriented extrema, never a second rendered object.
    for name,placements in FURNITURE.items():
        row=furniture[name];lo,hi=row['bounds']
        for x,y,angle in placements:
            # map +Y corresponds to scene -Z; angle180 reverses both axes.
            sign=1 if angle==0 else -1
            X=sorted((x+sign*lo[0],x+sign*hi[0]));Y=sorted((y-sign*lo[2],y-sign*hi[2]))
            box=[X[0],Y[0],0],[X[1],Y[1],hi[1]]
            solids.append({'material':'meridian/ivory','collisionOnly':True,'detail':True,'faces':list(box_faces(*box,1.))})
            entities.append({'model':'models/meridian-'+name.lower()+'.obj','origin':[x,y,-lo[1]],'angle':angle})
    joinery=build_joinery(b,solids,point)
    return {'architecturalKit':joinery,'start':[0,1.15,.06], 'ambient':.09,'minlight':.06,'solids':solids,'lights':lights,
            'surface_lights':{'meridian/glow':85},'spotlights':spots,'brightness':1.0,
            'patches':patches,'patchShadows':True,'vertexModelEntities':entities,
            'vertexModelNames':sorted({'meridian-props/'+r for row in furniture.values()for r in row['roles']}),
            'furnitureSource':{name:{k:v for k,v in row.items()if k!='obj'}for name,row in furniture.items()},
            'furnitureMaterials':{role:{'source':str(prop_texture(role).relative_to(REPO)),
                         'sha256':hashlib.sha256(prop_texture(role).read_bytes()).hexdigest()}for role in PROP_SLOT.values()},
            'reliefMaterials':{'brass':{'source':'meridian/brass.jpg','runtimeAlias':'meridian/brass.jpg'}},
            'titleFontSHA256':hashlib.sha256(FONT.read_bytes()).hexdigest()}


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--q3map2',type=Path);ap.add_argument('--out',type=Path,required=True)
    ap.add_argument('--source-only',action='store_true');ap.add_argument('--direct-shadow',action='store_true',help='optional strict direct-only fixture channel');args=ap.parse_args()
    if args.direct_shadow:
        ap.error('Grand Meridian currently ships only the certified baked world; direct fixture extraction requires the same patch-shadow compiler contract')
    args.out.mkdir(parents=True,exist_ok=True)
    furniture=furniture_sources();source=world(furniture);world_bytes=(json.dumps(source,separators=(',',':'))+'\n').encode();(args.out/'lobby.world.json').write_bytes(world_bytes)
    rasters(args.out/'textures')
    if not args.source_only:
        if not args.q3map2:ap.error('--q3map2 required to compile')
        with tempfile.TemporaryDirectory() as work:
            folder=Path(work);textures=folder/'texture-source';shutil.copytree(args.out/'textures',textures)
            furniture_stage(furniture,source,folder,textures)
            data=compile_world(source,args.q3map2,textures,folder,lightmap_density=1,bounce=4)
            proof=validate_cooked_furniture(data,source,furniture)
            proof.update(measure_architecture(data))
            (args.out/'art-receipt.json').write_text(json.dumps(proof,indent=2)+'\n');print(proof,flush=True)
            # Standard four-bounce world; no stale rejected fixture channel
            # or unverified shadow layer accompanies the baked art.
            (args.out/'lobby.direct.json').unlink(missing_ok=True)
        (args.out/'lobby.bsp').write_bytes(data)
    print(f'Grand Meridian: {len(source["solids"])} real Q3 brushes, {len(source["lights"])} point lights')

if __name__=='__main__':main()
