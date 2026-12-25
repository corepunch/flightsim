#!/usr/bin/env python3
"""Build the original St Elian public nave in metres using the ordinary Q3 compiler.
Axes here are X across the nave, +Y in from its surveyed south entrance, Z up.
All geometry, including the pew mesh, is original and editable; no source art download.
"""
import argparse, json, math, shutil, struct, sys, tempfile
from pathlib import Path
from PIL import Image, ImageDraw
import numpy as np
REPO=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(REPO/'tools/bsp'))
from compile_q3_world import compile_world
from static_model_obj import export_obj
ROLES=('ashlar','limestone','flagstone','slate','glass','rose','oak','gilt')
COLS=(-4.65,4.65)
STATIONS=(4.5,10.5,16.5,22.5,28.5)
def textures(out):
    directory=out/'elian';directory.mkdir(parents=True,exist_ok=True)
    # Procedural stone, oak and glass, distinct at the player camera's texel density.
    rng=np.random.default_rng(12847)
    for role,base in [('ashlar',(164,155,140)),('limestone',(204,195,170)),('flagstone',(146,145,137)),('slate',(66,72,76)),('oak',(98,66,42)),('gilt',(159,122,67))]:
        n=128 if role in ('oak','gilt') else 256
        y,x=np.mgrid[:n,:n]; noise=rng.normal(0,2.4,(n,n))
        if role=='oak':noise+=8*np.sin(2*np.pi*(x/n*10+.13*np.sin(2*np.pi*y/n)))+4*np.sin(2*np.pi*x/n*25)
        if role in ('flagstone','limestone'):noise+=3*np.sin(2*np.pi*(x/n+np.sin(2*np.pi*y/n)))-5*np.exp(-((np.sin(np.pi*(2*x/n+y/n+.13*np.sin(2*np.pi*y/n))))/.075)**2)
        if role in ('ashlar','flagstone','slate'):
            block=n//(4 if role=='ashlar' else 2);row=y//block
            joint=((y%block)<2)|(((x+(row%2)*n//4)%(n//2))<2)
            noise+=np.where(joint,-20,0)
        img=Image.fromarray(np.uint8(np.clip(np.array(base)+noise[:,:,None],0,255)));img.save(directory/(role+'.jpg'),quality=87,subsampling=0,optimize=True)
    def wheels(d,cx,cy,r,hues):
        pts=lambda t,rr:(cx+math.sin(t)*rr,cy+math.cos(t)*rr)
        for j in range(12):
            a=math.tau*j/12;b=math.tau*(j+1)/12
            d.polygon([pts(a,r*.51),pts(a,r*.85),pts((a+b)*.5,r),pts(b,r*.85),pts(b,r*.51),pts((a+b)*.5,r*.64)],fill=hues[j%len(hues)],outline=(23,30,44),width=2)
            d.polygon([pts(a,r*.18),pts(a,r*.51),pts((a+b)/2,r*.61),pts(b,r*.51),pts(b,r*.18)],fill=hues[(j+2)%len(hues)],outline=(23,30,44),width=2)
        d.ellipse((cx-r*.18,cy-r*.18,cx+r*.18,cy+r*.18),fill=(234,182,91),outline=(24,31,43),width=3)
    hues=[(49,116,172),(92,68,143),(61,144,148),(174,79,71),(179,139,70)]
    for name in ('glass','rose'):
        n=256;im=Image.new('RGB',(n,n),(30,47,71));d=ImageDraw.Draw(im)
        for j in range(-1,13):
            for i in range(-1,12):
                x=i*27+(j%2)*13;y=j*22
                d.polygon([(x,y-18),(x+13,y),(x,y+18),(x-13,y)],fill=hues[(i*3+j*2)%len(hues)],outline=(24,38,53),width=2)
        if name=='rose':
            d.rectangle((0,0,255,255),fill=(34,55,83))
            for r in (119,114,103):d.ellipse((128-r,128-r,128+r,128+r),outline=(186,145,67) if r!=114 else (40,86,117),width=3)
            wheels(d,128,128,102,[(48,103,145),(45,126,139),(76,100,154),(84,65,112),(63,105,143),(161,124,62)])
            for j in range(12):
                a=j*math.tau/12+math.pi/12;cx=128+math.sin(a)*74;cy=128+math.cos(a)*74
                d.ellipse((cx-7,cy-7,cx+7,cy+7),fill=(146,103,67) if j%3==0 else (73,145,155),outline=(32,42,58),width=2)
        else:
            for x in (43,128,212):
                d.line((x-30,0,x-30,256),fill=(30,31,37),width=4)
                for y in (46,127,209):wheels(d,x,y,27,hues)
        im.save(directory/(name+'.jpg'),quality=90,subsampling=0,optimize=True)
    return directory

def face_xyz(points,tile):
    a,b,c=np.array(points[0]),np.array(points[1]),np.array(points[-1]); n=np.cross(b-a,c-a);axis=np.argmax(abs(n))
    if abs(n[axis])<1e-8:raise ValueError(('degenerate',points))
    axes=((1,2),(0,2),(0,1))[axis]
    return [[*map(float,p),p[axes[0]]/tile,-p[axes[1]]/tile] for p in points]

def solid(profile,delta,role,tile=1.5,detail=True,uv=None):
    a=[np.array(p,dtype=float) for p in profile];b=[v+delta for v in a];fs=[a,b[::-1]]
    for i in range(len(a)):j=(i+1)%len(a);fs.append([a[i],b[i],b[j],a[j]])
    faces=[face_xyz(f,tile)for f in fs]
    if uv:
        for i in (0,1):
            for p in faces[i]:p[3:]=uv(p)
    return dict(material='elian/'+role,detail=detail,faces=faces)

def box(x0,y0,z0,x1,y1,z1,role='ashlar',tile=1.5,detail=True):
    assert x1>x0 and y1>y0 and z1>z0,(x0,y0,z0,x1,y1,z1)
    return solid([(x0,y0,z0),(x1,y0,z0),(x1,y1,z0),(x0,y1,z0)],(0,0,z1-z0),role,tile,detail)

def make_world():
    solids=[];lights=[];spots=[];patches=[];clips=[];pews=[]
    def B(*a,**kw):solids.append(box(*a,**kw))
    def P(*a,**kw):solids.append(solid(*a,**kw))
    def cross_section(axis,across,along,depth,coords,mat,**kw):
        point=(lambda u,z:(across+u,along,z)) if axis=='x' else (lambda u,z:(along,across+u,z))
        P([point(u,z) for u,z in coords],(0,depth,0) if axis=='x' else (depth,0,0),mat,**kw)
    def curve(w,h,t):
        # Two circular arcs meet at a point; not a fake semicircle or a decal.
        k=(h*h-w*w)/(2*w);theta=math.atan2(h,k);return ((w+k)*math.cos(t*theta)-k,(w+k)*math.sin(t*theta))
    def arch(axis,across,along,depth,z,w,h,band,mat,n=5):
        for side in (-1,1):
            for i in range(n):
                poly=[]
                for b,t in [(0,i/n),(0,(i+1)/n),(band,(i+1)/n),(band,i/n)]:
                    a,c=curve(w+b,h+b,t);poly.append((side*a,z+c))
                cross_section(axis,across,along,depth,poly,mat)
    def prism(cx,cy,z,r,h,role,n=8):
        P([(cx+r*math.cos(math.tau*i/n),cy+r*math.sin(math.tau*i/n),z)for i in range(n)],(0,0,h),role)
    def lamp(x,y,z,color,strength):
        lights.append([x,y,z,14,*color,strength])
    B(-9.2,-.55,-.4,9.2,38.9,0,'flagstone',2.4,False)
    B(-9.2,-.55,14.4,9.2,38.9,14.8,'ashlar',3,False)
    # Transept arms fit the two wider wings of the surveyed cruciform building.
    for side in (-1,1):
        a,b=sorted((side*8.8,side*9.2))
        B(a,-.55,0,b,24.5,14.4,'ashlar',3,False);B(a,32.5,0,b,38.9,14.4,'ashlar',3,False)
        B(a,24.5,6.45,b,32.5,14.4,'ashlar',3,False)
        a,b=sorted((side*8.8,side*11.4))
        for ya,yb in [(24.1,24.5),(32.5,32.9)]:B(a,ya,0,b,yb,6.8,'ashlar',2.1,False)
        B(a,24.1,-.4,b,32.9,0,'flagstone',2.4,False);B(a,24.1,6.45,b,32.9,6.8,'ashlar',2.3,False)
        a,b=sorted((side*11,side*11.4));B(a,24.1,0,b,32.9,6.45,'ashlar',2.1,False)
        a,b=sorted((side*10.4,side*10.77))
        B(a,27.1,0,b,29.9,.26,'slate',1.8);B(a,27.4,.26,b,29.6,.98,'limestone')
        a,b=sorted((side*10.16,side*10.94));B(a,27.24,.98,b,29.76,1.14,'limestone')
        # Tall three-lancet choir screen behind the votive side altar.
        for cy in (27.55,28.5,29.45):
            arch('y',cy,side*10.72,side*.19,2.1,.42,.90,.09,'limestone',4)
            for uy in (cy-.42,cy+.42):
                a,b=sorted((side*10.72,side*10.93));B(a,uy-.05,1.2,b,uy+.05,2.12,'limestone')
        lamp(side*9.86,28.5,3.8,(1,.68,.39),750)
    B(-8.8,-.55,0,8.8,0,14.4,'ashlar',3,False);B(-8.8,38.5,0,8.8,38.9,14.4,'ashlar',3,False)
    # The outer boundary stays sealed. A real narrow narthex physically reveals
    # a taller nave; it is not an animated camera trick.
    for a,b in [(-8.8,-2.05),(2.05,8.8)]:B(a,0,0,b,3.8,4.65,'ashlar',2.3,False)
    B(-8.8,0,3.65,8.8,3.8,4.65,'limestone',2.3,False)
    B(-1.6,.01,0,1.6,.18,2.98,'oak',1.9);B(-.035,.18,.1,.035,.23,2.9,'gilt')
    arch('x',0,3.73,.34,2.55,1.88,.97,.20,'limestone',4)
    for x in COLS:
        # Galleries have lower ceilings than the nave; handrails, triforium
        # and ribs cast real baked shadows. Native collision stays in the BSP.
        a,b=(-8.8,x+.13)if x<0 else (x-.13,8.8)
        B(a,3.8,7.35,b,35.6,7.65,'limestone',3,False)
        B(x-.2,4.4,7.31,x+.2,28.67,10.64,'ashlar',2.1,False)
        B(x-.27,4.3,7.18,x+.27,28.7,7.43,'limestone')
        for y in STATIONS:
            prism(x,y,0,.66,.26,'slate');prism(x,y,.26,.56,.27,'limestone')
            prism(x,y,.53,.42,3.32,'ashlar');prism(x,y,3.85,.56,.24,'limestone')
            for dx,dy in [(0,.36),(0,-.36),(.36,0),(-.36,0)]:prism(x+dx,y+dy,.38,.16,3.57,'limestone',6)
        for y in STATIONS[:-1]:
            arch('y',y+3,x-.23,.46,4,2.78,3.02,.29,'limestone',5)
            for n in range(3):
                c=y+1.25+n*1.72;B(x-.28,c-.055,7.64,x+.28,c+.055,8.61,'limestone')
                arch('y',c+.79,x-.26,.52,8.27,.64,.76,.10,'limestone',3)
    # Continuous quadratic Q3 vaults. Span along the nave only to the next
    # bay so the baked shadows and longitudinal lightmaps retain local detail.
    # Tangent intersections interpolate the circle instead of leaving facets.
    for side in (-1,1):
        for ya,yb in zip((3.8,*STATIONS[1:],34.4),(10.5,16.5,22.5,28.5,34.4,36.0)):
            w,h=4.64,3.65;k=(h*h-w*w)/(2*w);theta=math.atan2(h,k);rad=w+k
            rows=[]
            for y in (ya,(ya+yb)/2,yb):
                row=[]
                for idx in range(5):
                    a=theta*idx/4;rr=rad/(math.cos(theta/4) if idx%2 else 1)
                    x=(rr*math.cos(a)-k)*side;z=10.60+rr*math.sin(a)
                    row.append([x,y,z,rad*a/2.5,y/2.5])
                # Increasing U cross increasing +Y must face downward.
                rows.append(row if side==1 else row[::-1])
            patches.append(dict(material='elian/ashlar',points=rows))
    # Two groin ribs converge at a sculpted boss over each vaulted bay.
    for ya,yb in zip(STATIONS[:-1],STATIONS[1:]):
        for flank in (-1,1):
            for corner in (ya,yb):
                for i in range(5):
                    t0,t1=i/5,(i+1)/5;w0,z0=curve(4.62,3.66,t0);w1,z1=curve(4.62,3.66,t1)
                    x0,x1=flank*w0,flank*w1;y0=corner+((ya+yb)/2-corner)*t0;y1=corner+((ya+yb)/2-corner)*t1
                    P([(x0,y0-.09,10.44+z0),(x1,y1-.09,10.44+z1),(x1,y1+.09,10.44+z1),(x0,y0+.09,10.44+z0)],(0,0,.18),'limestone')
        prism(0,(ya+yb)/2,14.00,.24,.21,'gilt')
    for y in (*STATIONS,34.4):
        arch('x',0,y-.12,.24,10.32,4.63,3.69,.2,'limestone',7)
        for x in COLS:prism(x,y,7.21,.22,3.23,'limestone')
    # Recessed aisle windows: a structural wall *behind* glass, separate
    # projected sill and layered lancet surrounds. No standalone light cards.
    for side in (-1,1):
        x=side*8.74
        for y in (8,14,20,28.5,35):
            x=side*(10.94 if 24.5<y<32.5 else 8.74)
            for shift in (-.81,.81):
                c=y+shift;w=.66;z=4.45;h=1.30
                coords=[(-w,1.67),(w,1.67),(w,z)]
                coords += [(curve(w,h,t/5)[0],z+curve(w,h,t/5)[1])for t in range(1,6)]
                coords += [(-curve(w,h,t/5)[0],z+curve(w,h,t/5)[1])for t in range(4,-1,-1)]
                cross_section('y',c,x,.04*side,coords,'glass',uv=lambda p,c=c:((p[1]-c+w)/(2*w),(z+h-p[2])/(z+h-1.67)))
                for a in (-1,1):
                    xx=(x-side*.19,x+side*.035);B(min(xx),c+a*w-.083,1.58,max(xx),c+a*w+.083,z,'limestone')
                arch('y',c,x-side*.19,side*.18,z,w,h,.12,'limestone',5)
            xx=(x-side*.37,x+side*.03);B(min(xx),y-1.65,1.47,max(xx),y+1.65,1.67,'limestone')
            # The glass has no transparent collision/casting surface. Place the
            # light just inside the two actual sash openings, preserving real
            # pillar, arcade and pew occlusion. All sources bake into the BSP;
            # there are no live colored lights or floor overlay polygons.
            lamp(side*7.72,y,4.65,(.65,.78,1) if side<0 else (1,.84,.62),130 if side<0 else 95)
            wall=abs(x)
            if side>0:
                for off in (-.81,.81):
                    spots.append(dict(origin=[wall-.32,y+off,4.0],target=[wall-8.1,y+off+2.35,.04],
                                      color=[1,.77,.48],strength=4000,cone=20))
            else:
                spots.append(dict(origin=[-wall+.32,y,4.05],target=[-wall+5.,y+.8,.04],
                                  color=[.41,.63,1.],strength=700,cone=33))
    # The east end reads as a cut-stone apse from the moment the door opens.
    for side in (-1,1):
        P([(side*8.8,36.3,0),(side*8.8,38.5,0),(side*4.9,38.5,0)],(0,0,14.4),'ashlar',3,False)
    # Genuine circular glazing with open limestone tracery in front, not the
    # rectangle of a picture tacked onto the back wall.
    zc,rad=8.5,2.75
    circ=lambda t,r:(r*math.cos(t),zc+r*math.sin(t))
    cross_section('x',0,38.20,.1,[circ(math.tau*i/36,rad)for i in range(36)],'rose',uv=lambda p:((p[0]+rad)/(2*rad),(zc+rad-p[2])/(2*rad)))
    for r,width in [(rad,.21),(rad*.39,.105)]:
        for i in range(24):
            a=math.tau*i/24;b=math.tau*(i+1)/24
            cross_section('x',0,37.94,.27,[circ(a,r),circ(b,r),circ(b,r+width),circ(a,r+width)],'limestone')
    for i in range(12):
        t=math.tau*i/12
        cross_section('x',0,38.01,.22,[circ(t-.035,rad*.4),circ(t-.016,rad),circ(t+.016,rad),circ(t+.035,rad*.4)],'limestone')
    # Reredos, not a flat print: tiered dark oak panel fields under a real
    # carved five-bay limestone arcade. The central cusp stops below the rose.
    for a,b,lo,hi in [(-3.85,3.85,.26,.54),(-3.68,3.68,.54,.79),(-3.54,3.54,.79,1.26)]:
        B(a,37.42,lo,b,38.17,hi,'limestone',1.8)
    for k in range(5):
        cx=(k-2)*1.32;z=2.95 if k==2 else (2.65 if k in (1,3) else 2.40);peak=1.05 if k==2 else .83
        B(cx-.56,37.83,1.24,cx+.56,38.13,z,'oak',1.1)
        for end in (-1,1):
            prism(cx+end*.62,37.65,1.25,.134,z-1.25,'limestone',8)
            prism(cx+end*.62,37.65,z-.16,.165,.20,'gilt',8)
        arch('x',cx,37.55,.29,z,.59,peak,.14,'limestone',5)
        for rib in (-.31,0,.31):B(cx+rib-.025,37.76,1.34,cx+rib+.025,37.84,z-.1,'gilt')
    # A small original nautical star, inset in the central oak recess; the
    # silhouette is bevelled into an eight-point compass, not surface text.
    for i in range(8):
        t=i*math.tau/8;r=.52 if not i%2 else .34
        loc=lambda a,r:(r*math.sin(a),2.27+r*math.cos(a))
        cross_section('x',0,37.61,.12,[loc(t-.26,.14),loc(t,r),loc(t+.26,.14),(0,2.27)],'gilt')
    # Raised stone rails/balusters frame the two chancel steps while
    # preserving the full universally passable central processional route.
    for side in (-1,1):
        a,b=sorted((side*2.50,side*4.25));B(a,33.18,.13,b,33.38,.26,'limestone')
        B(a,33.16,.91,b,33.40,1.03,'limestone')
        for k in range(5):prism(a+.08+k*((b-a)-.16)/4,33.28,.26,.069,.67,'limestone',8)
    for y,z in [(32.6,.13),(34.0,.26)]:B(-4.42,y,0,4.42,37.7,z,'slate',2.15)
    for x in (-1.35,1.35):B(x-.26,35.3,.26,x+.26,36.18,1.2,'limestone')
    B(-2.0,35.05,1.19,2.0,36.43,1.38,'limestone',2.1)
    # Original oak pew instances are normal Q3 misc_model. Collision is an
    # ordinary tight player hull at their true physical base.
    for y in (8.3,10.75,13.2,15.65,18.1,20.55,23,25.45):
        for x in (-2.79,2.79):
            pews.append(dict(model='models/elian-pew.obj',origin=[x,y,0],angle=0))
            clips.append(dict(kind='solidclip',min=[x-1.15,y-.32,0],max=[x+1.15,y+.33,1.02]))
    # Geometric brass inlay at floor height. A surface raised by 8mm is
    # visibly distinct without introducing a second coplanar floor.
    for x in (-1.37,1.37):B(x-.055,3.82,-.06,x+.055,32.6,.012,'gilt')
    for y in (4.38,28.45,32.22):B(-1.32,y-.055,-.06,1.32,y+.055,.012,'gilt')
    for y in (5.3,12.6,20.2,27.7,34.9):
        lamp(0,y,9.65,(.95,.84,.68),350);lamp(0,y,3.25,(.94,.78,.6),90)
    for x in (-3.35,3.35):lamp(x,36.55,5.25,(1,.72,.47),460)
    for x in (-2.95,2.95):lamp(x,36.7,2.5,(1,.66,.32),145)
    lamp(0,37.2,8.5,(.63,.69,1),700);lamp(0,1.38,2.75,(1,.79,.51),370)
    return dict(solids=solids,lights=lights,spotlights=spots,patches=patches,patchShadows=True,clip_boxes=clips,start=[0,1.15,.06],ambient=.045,minlight=.032,
                vertexModelEntities=pews,vertexModelNames=['elian-pew/oak'],brightness=1.)
def pew_model(f):
    # Four shaped boards and a lower stretcher. Indexed groups preserve the
    # authored hard edge at the knees and the angled back, 100 triangles.
    shapes=[]
    def prof(yz,x0,x1):
        shapes.append(solid([(x0,y,z)for y,z in yz],(x1-x0,0,0),'oak',1.5))
    for a,b in [(-1.17,-1.07),(1.07,1.17)]:
        prof([(-.33,.07),(-.29,.0),(.32,0),(.34,.09),(.30,.47),(.20,.64),(-.13,.97),(-.27,1.01),(-.33,.95)],a,b)
    prof([(-.24,.42),(.29,.42),(.30,.50),(-.23,.52)],-1.08,1.08)
    prof([(-.28,.49),(-.19,.47),(-.10,.88),(-.19,.91)],-1.08,1.08)
    prof([(-.17,.18),(-.09,.18),(-.09,.29),(-.17,.29)],-1.08,1.08)
    rows=[];normals=[];uv=[];idx=[];count=0
    for s in shapes:
        vs=[np.array(p[:3])for face in s['faces']for p in face];center=np.mean(vs,axis=0)
        for face in s['faces']:
            p=np.array(face);a,b,c=p[:3,:3];n=np.cross(b-a,c-a);n/=np.linalg.norm(n)
            if np.dot(n,a-center)<0:p=p[::-1];n=-n
            start=len(rows)+1
            for x,y,z,u,v in p:rows.append('v %.7f %.7f %.7f'%(x,z,-y));uv.append('vt %.7f %.7f'%(u,v));normals.append('vn %.7f %.7f %.7f'%(n[0],n[2],-n[1]))
            for j in range(1,len(face)-1):idx.append('f '+' '.join(f'{i}/{i}/{i}'for i in (start,start+j,start+j+1)));count+=1
    original=f/'pew-source.obj';original.write_text('\n'.join(rows+uv+normals+['usemtl oak']+idx))
    obj,mtl,roles,tris=export_obj([('pew',original,(0,0,0),0)],lambda name:'elian-pew/'+name,'elian-pew.mtl')
    assert roles==['elian-pew/oak'] and count==tris
    model=f/'baseq3/models';model.mkdir(parents=True)
    (model/'elian-pew.obj').write_text(obj);(model/'elian-pew.mtl').write_text(mtl)
    return tris
def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--out',required=True,type=Path);parser.add_argument('--q3map2',required=True,type=Path);a=parser.parse_args()
    a.out.mkdir(parents=True,exist_ok=True);tex=textures(a.out/'textures');world=make_world()
    with tempfile.TemporaryDirectory() as t:
        t=Path(t);tris=pew_model(t);bake=t/'rasters';shutil.copytree(a.out/'textures',bake)
        (bake/'elian-pew').mkdir();shutil.copyfile(tex/'oak.jpg',bake/'elian-pew/oak.jpg')
        bsp=compile_world(world,a.q3map2,bake,t,lightmap_density=.75,bounce=4)
    (a.out/'nave.bsp').write_bytes(bsp)
    def lump(i):offset,n=struct.unpack_from('<ii',bsp,8+i*8);return bsp[offset:offset+n]
    shaders=[s.split(b'\0')[0].decode()for s,*_ in struct.iter_unpack('<64sii',lump(1))]
    actual=0;colors=set();vertices=list(struct.iter_unpack('<10f4B',lump(10)));ns=0
    for face in struct.iter_unpack('<26i',lump(13)):
        role=shaders[face[0]]
        if role=='textures/elian-pew/oak':
            assert face[2]==3 and face[7]==-3;actual+=face[6]//3;colors.update(v[10:13]for v in vertices[face[3]:face[3]+face[4]])
        if role=='textures/elian/rose' and face[7]>=0:ns+=1
    assert actual==16*tris and len(colors)>20 and ns>=1,(actual,tris,len(colors),ns)
    vault=[f for f in struct.iter_unpack('<26i',lump(13))if f[2]==2]
    assert len(vault)==len(world['patches']) and all(f[7]>=0 for f in vault),(len(vault),len(world['patches']))
    normals=[v[9]for f in vault for v in vertices[f[3]:f[3]+f[4]]]
    assert min(normals)<-.75 and max(normals)<.04,('inward vault normals',min(normals),max(normals))
    from patch_grids import plan
    grid,adaptive=plan(bsp,32.);(a.out/'nave.q3grid').write_bytes(grid)
    proof=dict(curvedVaultPatches=len(vault),adaptive=adaptive,brushes=len(world['solids']),pews=16,pewTriangles=actual,bakedPewColors=len(colors),roseSurfaces=ns,lightmapBytes=len(lump(14)),bspBytes=len(bsp),pvsClusters=struct.unpack_from('<i',lump(16))[0])
    (a.out/'cook-receipt.json').write_text(json.dumps(proof,indent=2)+'\n');print(proof)
if __name__=='__main__':main()
