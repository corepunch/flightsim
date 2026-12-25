#!/usr/bin/env python3
"""Original Grand Meridian public lobby. Bake through the shared Q3 pipeline.

Metre axes are those of every Q3 brush source (+Z up), and convert to runtime
(x,z,-y). Architecture stays editable here, not in runtime SceneKit code.
"""
from pathlib import Path
import argparse, json, math, random, sys, tempfile
from PIL import Image, ImageDraw, ImageFilter

GAME=Path(__file__).resolve().parents[1]
REPO=GAME.parents[1]
sys.path.insert(0,str(REPO/'tools/bsp'))
from compile_q3_world import compile_world

MATERIALS={
 'pale-stone':(203,193,171), 'ivory':(219,211,190), 'dark-walnut':(76,45,29),
 'brass':(151,118,63), 'marble':(201,193,177), 'black-marble':(53,49,47),
 'red-carpet':(110,36,39), 'velvet':(83,40,47), 'glow':(244,215,164),
 'art':(80,94,83), 'green':(61,76,48), 'book':(134,93,61),
}

def rasters(root):
    out=root/'meridian';out.mkdir(parents=True,exist_ok=True)
    for i,(name,base) in enumerate(MATERIALS.items()):
        n=128 if name in ('brass','glow','green','velvet','book') else 256
        r=random.Random(63289+i);image=Image.new('RGB',(n,n));p=image.load()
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
        if name=='art':
            # Original abstract coastal view, no external artwork or photograph.
            for y in range(n):
                c=(88+y//7,111+y//8,118+y//11) if y<140 else (55+y//12,71+y//13,64+y//12)
                d.line((0,y,n,y),fill=c)
            d.polygon([(0,157),(55,78),(105,123),(160,67),(255,145),(255,182),(0,182)],fill=(64,85,79))
            d.polygon([(0,180),(76,146),(112,175),(190,133),(255,180),(255,255),(0,255)],fill=(107,112,87))
            d.ellipse((186,27,222,63),fill=(212,179,128))
        image.save(out/(name+'.jpg'),quality=92,optimize=True,subsampling=0)
        if name=='glow':image.save(out/'glow-emit.jpg',quality=92,optimize=True,subsampling=0)


def box_faces(lo,hi,tile,fitted=False):
    for axis in range(3):
        for upper in (False,True):
            a=list(lo);a[axis]=hi[axis] if upper else lo[axis]
            j,k=(axis+1)%3,(axis+2)%3
            b,c,d=a.copy(),a.copy(),a.copy();b[j]=d[j]=hi[j];c[k]=d[k]=hi[k]
            face=(a,b,d,c) if upper else (a,c,d,b)
            u,v=((0,1) if axis==2 else (1,2) if axis==0 else (0,2))
            yield [p+([(p[u]-lo[u])/(hi[u]-lo[u]),(p[v]-lo[v])/(hi[v]-lo[v])] if fitted else [p[u]/tile,p[v]/tile]) for p in face]


def world():
    solids=[];lights=[];spots=[]
    def b(mat,x0,y0,z0,x1,y1,z1,*,detail=True,tile=1.):
        lo=[x0,y0,z0];hi=[x1,y1,z1]
        if min(hi[i]-lo[i] for i in range(3))<.035:raise ValueError((mat,lo,hi))
        solids.append({'material':'meridian/'+mat,'detail':detail,'faces':list(box_faces(lo,hi,tile,mat=='art'))})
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
    for x0,x1 in ((-9.6,-6.5),(-4.3,4.3),(6.5,9.6)):
        b('pale-stone',x0,14.7,0,x1,15.1,3.5,detail=False)
    b('pale-stone',-9.6,14.7,2.8,9.6,15.1,3.5,detail=False)
    b('pale-stone',-9.6,17.8,0,-7.0,18.2,3.5,detail=False)
    b('pale-stone',-4.6,17.8,0,9.6,18.2,3.5,detail=False)
    b('pale-stone',-7.,17.8,2.8,-4.6,18.2,3.5,detail=False)
    b('pale-stone',-.6,18.2,0,9.6,25.6,3.5,detail=False)
    # Public room wainscot / skirting: thin actual relief, never blocking portals.
    for y0,y1 in ((4.1,14.65),(15.1,17.75),(18.2,25.55)):
        for x0,x1 in ((-9.58,-9.43),(9.43,9.58)):
            b('dark-walnut',x0,y0,.0,x1,y1,1.08);b('brass',x0,y0,1.08,x1,y1,1.15)
    for y,spans in ((4.10,((-9.42,-3.35),(3.35,9.42))),
                    (14.58,((-9.42,-6.50),(-4.30,4.30),(6.50,9.42)))):
        for x0,x1 in spans:
            b('dark-walnut',x0,y,0,x1,y+.12,1.08);b('brass',x0,y,1.08,x1,y+.12,1.15)
    # Door surround, projecting jambs and moulded lintels. Their inner edges
    # are OUTSIDE the certified 2.2 m clear opening, never across it.
    for x0,x1 in ((-6.5,-4.3),(4.3,6.5)):
        for a,z in ((x0-.28,x0),(x1,x1+.28)):
            b('ivory',a,14.43,0,z,14.70,2.86);b('black-marble',a-.045 if z==x0 else a,14.38,0,z if z==x0 else z+.045,14.70,.20)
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
    # Classical tall paired square pilasters and pronounced capitals.
    for x in (-7.15,7.15):
        for y in (5.4,10.05,13.4):
            b('black-marble',x-.49,y-.49,0,x+.49,y+.49,.19)
            b('pale-stone',x-.41,y-.41,.19,x+.41,y+.41,.29)
            b('ivory',x-.32,y-.32,.29,x+.32,y+.32,5.50)
            for k in (-.20,0,.20):
                b('pale-stone',x+k-.024,y-.358,.38,x+k+.024,y-.32,5.44)
                b('pale-stone',x+k-.024,y+.32,.38,x+k+.024,y+.358,5.44)
                b('pale-stone',x-.358,y+k-.024,.38,x-.32,y+k+.024,5.44)
                b('pale-stone',x+.32,y+k-.024,.38,x+.358,y+k+.024,5.44)
            b('pale-stone',x-.39,y-.39,5.50,x+.39,y+.39,5.63)
            b('ivory',x-.47,y-.47,5.63,x+.47,y+.47,5.79)
            b('pale-stone',x-.53,y-.53,5.79,x+.53,y+.53,5.95)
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
    # Individual original bronze capitals mounted DIRECTLY on the real rear
    # wall. Each is a thin closed convex brush stroke, not a floating sign.
    glyphs={
      'G':[(1,.85),(.82,1),(.18,1),(0,.80),(0,.20),(.18,0),(.82,0),(1,.20),(1,.50),(.56,.50)],
      'R':[[(0,0),(0,1),(.80,1),(1,.82),(1,.62),(.80,.52),(0,.52)],[(.46,.52),(1,0)]],
      'A':[[(0,0),(.50,1),(1,0)],[(.22,.42),(.78,.42)]],
      'N':[(0,0),(0,1),(1,0),(1,1)],'D':[(0,0),(0,1),(.72,1),(1,.78),(1,.22),(.72,0),(0,0)],
      'M':[(0,0),(0,1),(.5,.46),(1,1),(1,0)],'E':[[(1,0),(0,0),(0,1),(1,1)],[(0,.50),(.80,.50)]],
      'I':[[(0,1),(1,1)],[(.5,1),(.5,0)],[(0,0),(1,0)]]}
    def letter_stroke(a,c):
        dx,dz=c[0]-a[0],c[1]-a[1];m=math.hypot(dx,dz);nx,nz=-dz/m*.024,dx/m*.024
        points=[(a[0]+nx,a[1]+nz),(c[0]+nx,c[1]+nz),(c[0]-nx,c[1]-nz),(a[0]-nx,a[1]-nz)]
        front=[[x,14.40,z,x,z] for x,z in points];back=[[x,14.47,z,x,z] for x,z in points]
        faces=[front,back[::-1]]
        for i in range(4):
            j=(i+1)%4;faces.append([front[i],front[j],back[j],back[i]])
        # UVs on depth edges use a correct local y coordinate, not a
        # degenerate planar projection. Material is the same bronze raster.
        for f in faces[2:]:
            for v in f:v[3]=v[0]+v[2];v[4]=v[1]
        solids.append({'material':'meridian/brass','detail':True,'faces':faces})
    label='GRAND MERIDIAN';advance=.42;start=-len(label)*advance*.5
    for i,letter in enumerate(label):
        if letter==' ':continue
        paths=glyphs[letter];paths=[paths] if isinstance(paths[0],tuple) else paths
        for path in paths:
            verts=[(start+i*advance+x*.34,3.16+z*.55) for x,z in path]
            for a,c in zip(verts,verts[1:]):letter_stroke(a,c)
    # Marble floor border and inset runner, slight real thickness only 4 cm.
    for x0,x1 in ((-9.42,-8.85),(8.85,9.42)):
        b('black-marble',x0,4.15,0,x1,14.55,.04)
    b('red-carpet',-1.55,4.05,0,1.55,12.6,.04,tile=.7)
    for x0,x1 in ((-1.60,-1.55),(1.55,1.60)):
        b('brass',x0,4.05,0,x1,12.6,.04)
    # Reception island along one side, actual knee wall, counters and ledges.
    b('dark-walnut',3.65,7.05,0,4.35,11.3,1.05);b('black-marble',3.5,6.95,1.05,4.5,11.4,1.17)
    for y in (7.35,8.32,9.29,10.26):
        b('black-marble',3.52,y,0,3.65,y+.73,.13)
        for z in (.18,.82): b('brass',3.55,y,z,3.65,y+.73,z+.05)
        for t in (y,y+.68): b('brass',3.55,t,.18,3.65,t+.05,.87)
    for y in (7.6,9.1,10.6):
        b('brass',4.05,y,.0,4.2,y+.12,.83)
        b('book',3.87,y-.16,1.17,4.33,y+.14,1.22)
    # Clock, paintings, frames and sconces give eye-level visual rhythm.
    for y in (6.2,9.1,12.3,16.3,21.3,24.1):
        for side in (-1,1) if y<18 else (-1,):
            near=side*9.36;lo=min(near,near-side*.08);hi=max(near,near-side*.08)
            b('dark-walnut',lo,y-.6,1.5,hi,y+.6,2.42)
            lo2=min(near-side*.09,near-side*.13);hi2=max(near-side*.09,near-side*.13)
            b('art',lo2,y-.49,1.6,hi2,y+.49,2.32,tile=1.1)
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
    # Lounge with actual furniture geometry and unobstructed central circulation.
    def sofa(x0,y0,x1,y1):
        b('dark-walnut',x0,y0,0,x1,y1,.15)
        b('velvet',x0,y0,.15,x1,y1,.49)
        b('velvet',x0,y1-.25,.49,x1,y1,.96)
        for z0,z1 in ((x0,x0+.22),(x1-.22,x1)):
            b('dark-walnut',z0,y0,.15,z1,y1,.58)
            b('velvet',z0,y0+.05,.58,z1,y1-.05,.76)
        mid=(x0+x1)*.5
        for z0,z1 in ((x0+.26,mid-.035),(mid+.035,x1-.26)):
            b('velvet',z0,y0+.06,.49,z1,y1-.29,.54)
            b('velvet',z0,y1-.31,.54,z1,y1-.25,.91)
    sofa(-8.8,24.1,-6.0,25.1);sofa(-4.55,24.1,-1.75,25.1)
    sofa(-8.85,19.1,-6.6,20.15);sofa(-3.9,19.1,-1.65,20.15)
    for x in (-7.4,-3.1):
        b('dark-walnut',x-.13,22.0,.03,x+.13,22.8,.65)
        b('black-marble',x-.68,21.85,.65,x+.68,22.94,.76)
        b('brass',x-.09,22.35,.76,x+.09,22.5,.9)
    return {'start':[0,1.15,.06], 'ambient':.09,'minlight':.06,'solids':solids,'lights':lights,
            'surface_lights':{'meridian/glow':85},'spotlights':spots,'brightness':1.0}


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--q3map2',type=Path);ap.add_argument('--out',type=Path,required=True)
    ap.add_argument('--source-only',action='store_true');ap.add_argument('--direct-shadow',action='store_true',help='optional strict direct-only fixture channel');args=ap.parse_args()
    args.out.mkdir(parents=True,exist_ok=True)
    source=world();world_bytes=(json.dumps(source,separators=(',',':'))+'\n').encode();(args.out/'lobby.world.json').write_bytes(world_bytes)
    rasters(args.out/'textures')
    if not args.source_only:
        if not args.q3map2:ap.error('--q3map2 required to compile')
        with tempfile.TemporaryDirectory() as work:
            data=compile_world(source,args.q3map2,args.out/'textures',Path(work),lightmap_density=1,bounce=4)
            if args.direct_shadow:
                from extract_direct_spot import direct_cook
                direct=direct_cook(Path(work),world_bytes,0,args.q3map2)
                import hashlib
                if direct['bspSHA256']!=hashlib.sha256(data).hexdigest() or direct['sourceWorldSHA256']!=hashlib.sha256(world_bytes).hexdigest():
                    raise ValueError('Direct shadow channel must match exact cooked Q3 world')
                (args.out/'lobby.direct.json').write_text(json.dumps(direct,separators=(',',':'))+'\n')
            else:
                # Standard four-bounce world; never retain a stale rejected
                # fixture channel or substitute an unverified shadow layer.
                (args.out/'lobby.direct.json').unlink(missing_ok=True)
        (args.out/'lobby.bsp').write_bytes(data)
    print(f'Grand Meridian: {len(source["solids"])} real Q3 brushes, {len(source["lights"])} point lights')

if __name__=='__main__':main()
