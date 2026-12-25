#!/usr/bin/env python3
"""Original Grand Meridian public lobby. Bake through the shared Q3 pipeline.

Metre axes are those of every Q3 brush source (+Z up), and convert to runtime
(x,z,-y). Architecture stays editable here, not in runtime SceneKit code.
"""
from pathlib import Path
import argparse, json, math, random, sys, tempfile
from PIL import Image, ImageDraw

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
        for y in range(n):
            for x in range(n):
                u,v=x/n,y/n
                seam=0
                if name in ('marble','black-marble'):
                    phase=u+v*1.6+.055*math.sin(v*math.tau*3)+.025*math.sin(u*math.tau*7)
                    seam=-18*math.exp(-((math.sin(phase*math.tau*2))/.105)**2)
                    grain=3*math.sin((u+v)*math.tau*4)+r.gauss(0,1.3)
                elif name=='dark-walnut':
                    grain=6*math.sin((u+.014*math.sin(v*math.tau))*math.tau*29)+r.gauss(0,1.5)
                elif name=='red-carpet':
                    grain=r.gauss(0,2.4)+3*((x+y)%2)
                else:grain=r.gauss(0,1.6)
                p[x,y]=tuple(max(0,min(255,round(k+grain+seam))) for k in base)
        d=ImageDraw.Draw(image)
        if name=='pale-stone':
            for y in (0,n//2,n-1): d.line((0,y,n,y),fill=(160,151,134),width=1)
            for x,y0,y1 in ((0,0,n//2),(n//2,n//2,n),(n-1,0,n//2)):
                d.line((x,y0,x,y1),fill=(160,151,134),width=1)
        if name in ('marble','black-marble'):
            d.rectangle((0,0,n-1,n-1),outline=tuple(k-22 for k in base),width=1)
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


def box_faces(lo,hi,tile):
    for axis in range(3):
        for upper in (False,True):
            a=list(lo);a[axis]=hi[axis] if upper else lo[axis]
            j,k=(axis+1)%3,(axis+2)%3
            b,c,d=a.copy(),a.copy(),a.copy();b[j]=d[j]=hi[j];c[k]=d[k]=hi[k]
            face=(a,b,d,c) if upper else (a,c,d,b)
            u,v=((0,1) if axis==2 else (1,2) if axis==0 else (0,2))
            yield [p+[p[u]/tile,p[v]/tile] for p in face]


def world():
    solids=[];lights=[]
    def b(mat,x0,y0,z0,x1,y1,z1,*,detail=True,tile=1.):
        lo=[x0,y0,z0];hi=[x1,y1,z1]
        if min(hi[i]-lo[i] for i in range(3))<.035:raise ValueError((mat,lo,hi))
        solids.append({'material':'meridian/'+mat,'detail':detail,'faces':list(box_faces(lo,hi,tile))})
    def point(x,y,z,r,color,intensity):lights.append([x,y,z,r,*color,intensity])
    # True sealed shell, no exit into the compiler's surrounding sky box.
    b('marble',-10,-.5,-.4,10,26,0,detail=False);b('ivory',-10,-.5,6.1,10,26,6.6,detail=False)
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
    for y in (4.1,14.58):
        for x0,x1 in ((-9.42,-3.35),(3.35,9.42)):
            b('dark-walnut',x0,y,0,x1,y+.12,1.08);b('brass',x0,y,1.08,x1,y+.12,1.15)
    # Classical tall paired square pilasters and pronounced capitals.
    for x in (-7.15,7.15):
        for y in (5.4,10.05,13.4):
            b('black-marble',x-.49,y-.49,0,x+.49,y+.49,.28)
            b('ivory',x-.32,y-.32,.28,x+.32,y+.32,5.55)
            b('pale-stone',x-.44,y-.44,5.55,x+.44,y+.44,5.95)
    for x0,x1 in ((-9.55,-8.65),(8.65,9.55)):
        b('pale-stone',x0,4.05,5.75,x1,14.7,6.1)
    # Marble floor border and inset runner, slight real thickness only 4 cm.
    for x0,x1 in ((-9.42,-8.85),(8.85,9.42)):
        b('black-marble',x0,4.15,0,x1,14.55,.04)
    b('red-carpet',-1.55,4.05,0,1.55,12.6,.04,tile=.7)
    for x0,x1 in ((-1.60,-1.55),(1.55,1.60)):
        b('brass',x0,4.05,0,x1,12.6,.04)
    # Reception island along one side, actual knee wall, counters and ledges.
    b('dark-walnut',3.65,7.05,0,4.35,11.3,1.05);b('black-marble',3.5,6.95,1.05,4.5,11.4,1.17)
    for y in (7.4,8.35,9.3,10.25):
        b('brass',3.58,y,.16,3.65,y+.06,.93)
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
        b('brass',x-.11,y-.11,z+.25,x+.11,y+.11,z+.86)
        b('brass',x-.55,y-.55,z+.15,x+.55,y+.55,z+.25)
        b('glow',x-.44,y-.44,z-.02,x+.44,y+.44,z+.17)
        point(x,y,z-.3,9,(1,.83,.63),220)
    lamp(0,7.35,5.22);lamp(0,11.65,5.22)
    for x,y,z in [(0,2,2.86),(-5.4,16.4,3.12),(5.4,16.4,3.12),(-5.5,21.8,3.12)]:
        b('brass',x-.38,y-.28,z+.1,x+.38,y+.28,z+.34)
        b('glow',x-.3,y-.21,z,x+.3,y+.21,z+.12)
        point(x,y,z-.25,6.2,(1,.86,.69),102)
    # Lounge with actual furniture geometry and unobstructed central circulation.
    def sofa(x0,y0,x1,y1):
        b('dark-walnut',x0,y0,0,x1,y1,.15)
        b('velvet',x0,y0,.15,x1,y1,.49)
        b('velvet',x0,y1-.2,.49,x1,y1,.96)
        for z0,z1 in ((x0,x0+.20),(x1-.20,x1)):
            b('velvet',z0,y0,.49,z1,y1,.72)
    sofa(-8.8,24.1,-6.0,25.1);sofa(-4.55,24.1,-1.75,25.1)
    sofa(-8.85,19.1,-6.6,20.15);sofa(-3.9,19.1,-1.65,20.15)
    for x in (-7.4,-3.1):
        b('dark-walnut',x-.13,22.0,.03,x+.13,22.8,.65)
        b('black-marble',x-.68,21.85,.65,x+.68,22.94,.76)
        b('brass',x-.09,22.35,.76,x+.09,22.5,.9)
    return {'start':[0,1.15,.06], 'ambient':.09,'minlight':.06,'solids':solids,'lights':lights,
            'surface_lights':{'meridian/glow':85}}


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--q3map2',type=Path);ap.add_argument('--out',type=Path,required=True)
    ap.add_argument('--source-only',action='store_true');args=ap.parse_args()
    args.out.mkdir(parents=True,exist_ok=True)
    source=world();(args.out/'lobby.world.json').write_text(json.dumps(source,separators=(',',':'))+'\n')
    rasters(args.out/'textures')
    if not args.source_only:
        if not args.q3map2:ap.error('--q3map2 required to compile')
        with tempfile.TemporaryDirectory() as work:
            data=compile_world(source,args.q3map2,args.out/'textures',Path(work),lightmap_density=1,bounce=4)
        (args.out/'lobby.bsp').write_bytes(data)
    print(f'Grand Meridian: {len(source["solids"])} real Q3 brushes, {len(source["lights"])} point lights')

if __name__=='__main__':main()
