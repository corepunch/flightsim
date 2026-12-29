"""Small original loft/cylinder authoring tool for separate station OBJ meshes.

Signal Breach's Cold Return props established authored sections, explicit UV
charts, a compact detail atlas and bounded collision proxies. Here OBJ normals
carry the shape (smooth spun parts, hard panel edges), rather than voxel boxes.
The existing ObjLoader/BakeModels compiler consumes these exact OBJ corners.
"""
from collections import defaultdict
from math import cos,sin,pi,tau,sqrt
from pathlib import Path
import json
import subprocess,struct,random
from PIL import Image,ImageDraw,ImageFilter,ImageFont,ImageChops

ATLAS='prop-detail.png'
SCREENS=('NAV','PWR','CARGO','CONTRACT','MED','SCAN','HOLO','AUX')
LABELS=('O2','PWR','MED','CARGO','SCAN','AUX','FILTER','NAV','TOOLS','VALVE','SYS','LOCK','FOOD','DATA','TEMP','01')
MESS_CHARTS=('TABLETOP','CUSHION','SEAT-ID','NOTICE-HEADER','NOTICE-SCHEDULE','NOTICE-RETURN','NOTICE-INFO','RECYCLE')
CLINIC_CHARTS=('MATTRESS','PILLOW','BED-ID','BEDSIDE','CABINET-L','CABINET-R','PREP-TOP','ANALYZER')
GALLEY_CHARTS=('WASH-L','WASH-R','OVEN-DOOR','COOKER-CONTROL','CHILLER-DOOR','CHILLER-ID','MEAL-ID','TRAY-RETURN')
BODY_CHARTS=('FREIGHT-L','FREIGHT-R','CARGO-CHASSIS','AVIONICS-BASE','VALVE-FACE','URN-STAND','ACCESS-PANEL','CRATE-DOOR')
SHELLS={'PropShellSteel':'propsilver.jpg'}
DETAILS=('PRESSURE','CONTROL','SERVICE','SERIAL','CAUTION','VENT','THERMAL','LOCKS','MEDICAL','DATA','FREIGHT','MOTOR','POWER','PIPE','SUPPLY','DIAGNOSTIC')
PAINT={
 'PropSteel':(0.55,0.57,0.55),'PropIron':(.29,.31,.30),'PropTeal':(.28,.39,.39),
 'PropIvory':(.68,.68,.59),'PropOchre':(.65,.49,.25),'PropOrange':(.67,.37,.20),
 'PropRed':(.51,.21,.17),'PropRubber':(.15,.16,.15),'PropVent':(.56,.60,.63),
 'PropHazard':(.94,.74,.22),'PropScreen':(.38,.94,.78),'PropGlass':(.26,.43,.48),
 'PropBlue':(.29,.36,.43),'PropGreen':(.34,.45,.36),'PropSilver':(.69,.70,.65),
}
# Harbor's authored fixture density for continuous RGB paint and metal.
TILES=set(PAINT)-{'PropVent','PropHazard','PropScreen','PropGlass','PropOrange'}
TILE_METRES=128/160
# Canonical shared WIP/CC0 surface roles for modular station fixtures.
# Same semantic material and pixel file as DBakedPropMaterial and q3map2.
# Tuple: release registry filename (WIP resolves same role), metres per tile.
SHARED_STATION_SURFACES={'Bulkhead':('bay-oxide.jpg',1.8),'Trim':('bay-zinc.jpg',.8),
                         'Ceramic':('bay-ceramic.jpg',1.8),'Vent':('bay-grate.jpg',.75),
                         'Ochre':('bay-ochre.jpg',.8),'Light':('fixture-strip-cyan.jpg',.5)}

def tile_name(material):return material.lower()+'.jpg'
def metric_uv(p,u,v):return dot(p,u)/TILE_METRES,dot(p,v)/TILE_METRES

def add(a,b):return tuple(x+y for x,y in zip(a,b))
def sub(a,b):return tuple(x-y for x,y in zip(a,b))
def scale(a,s):return tuple(x*s for x in a)
def dot(a,b):return sum(x*y for x,y in zip(a,b))
def cross(a,b):return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
def norm(a):return sqrt(dot(a,a))
def unit(a):
    n=norm(a)
    if n<1e-8:raise ValueError('degenerate vector')
    return scale(a,1/n)

# OBJ V bottom up, the native loader flips V; the existing shared atlas is
# upper-left paint, upper-right warning, lower-left grille, lower-right scope.
def screen_uv(role,u,v):
    k=SCREENS.index(role);x,y=(k%2)*256,(k//2)*128
    return (x+4+248*u)/512,1-(y+4+120*(1-v))/512

def atlas_uv(material,u,v):
    if material in ('PropScreen','PropScreenHolo'):return screen_uv('HOLO' if material=='PropScreenHolo' else 'NAV',u,v)
    if material in ('Light','LightAmber','LightMagenta','PropScanStatus'):return u,v
    if material in ('PropGlass','PropRubber'):x,y,w,h=136,224,112,25
    elif material=='PropVent':x,y,w,h=4,132,120,120
    elif material=='PropHazard':x,y,w,h=132,4,120,120
    else:x,y,w,h=6,6,116,116
    return (x+w*u)/256,1-(y+h*(1-v))/256

def label_uv(label,u,v):
    k=LABELS.index(label);x,y=(k%4)*64,(k//4)*64
    return (x+3+58*u)/256,1-(y+3+58*(1-v))/256
def body_uv(body,u,v):
    k=BODY_CHARTS.index(body);x,y=(k%4)*256,(k//4)*256
    return (x+3+250*u)/1024,1-(y+3+250*(1-v))/512
def galley_uv(role,u,v):
    k=GALLEY_CHARTS.index(role);x,y=(k%4)*256,(k//4)*256
    return (x+3+250*u)/1024,1-(y+3+250*(1-v))/512
def mess_uv(role,u,v):
    k=MESS_CHARTS.index(role);x,y=(k%4)*256,(k//4)*256
    return (x+3+250*u)/1024,1-(y+3+250*(1-v))/512
def clinic_uv(role,u,v):
    k=CLINIC_CHARTS.index(role);x,y=(k%4)*256,(k//4)*256
    return (x+3+250*u)/1024,1-(y+3+250*(1-v))/512
def detail_uv(detail,u,v):
    k=DETAILS.index(detail);x,y=(k%4)*128,(k//4)*128
    return (x+3+122*u)/512,1-(y+3+122*(1-v))/512

class Mesh:
    def __init__(self,name):
        self.name=name;self.groups=defaultdict(list)
    def face(self,material,points,normals=None,uv=None):
        n=unit(cross(sub(points[1],points[0]),sub(points[2],points[0])))
        normals=normals or [n]*len(points)
        if uv is None:
            # Project local face into a stable plane; each facet takes a named
            # detail tile, never a stretched arbitrary whole atlas.
            u=unit(sub(points[1],points[0]));v=cross(n,u)
            x=[dot(p,u) for p in points];y=[dot(p,v) for p in points]
            uv=[metric_uv(p,u,v) for p in points] if material in TILES else [atlas_uv(material,(a-min(x))/max(1e-8,max(x)-min(x)),(b-min(y))/max(1e-8,max(y)-min(y))) for a,b in zip(x,y)]
        for i in range(1,len(points)-1):
            ids=(0,i,i+1)
            self.groups[material].append(tuple((points[j],normals[j],uv[j]) for j in ids))
    def box(self,material,center,size,bevel=0,taper=1):
        cx,cy,cz=center;w,h,d=(v*.5 for v in size)
        r=min(bevel,w*.45,d*.45)
        shape=[(-w,-d),(w,-d),(w,d),(-w,d)] if r<=0 else [(-w+r,-d),(w-r,-d),(w,-d+r),(w,d-r),(w-r,d),(-w+r,d),(-w,d-r),(-w,-d+r)]
        lower=[(cx+x,cy-h,cz+z) for x,z in shape];upper=[(cx+x*taper,cy+h,cz+z*taper) for x,z in shape]
        self.face(material,lower);self.face(material,list(reversed(upper)))
        for i in range(len(shape)):
            j=(i+1)%len(shape);self.face(material,[lower[i],upper[i],upper[j],lower[j]])
    def tube(self,material,start,end,radius,sides=10,tip=None,smooth=True,closed=True):
        axis=unit(sub(end,start));length=norm(sub(end,start));tip=radius if tip is None else tip
        u=unit(cross((0,1,0) if abs(axis[1])<.95 else (0,0,1),axis));v=cross(axis,u)
        radial=[add(scale(u,cos(tau*i/sides)),scale(v,sin(tau*i/sides))) for i in range(sides)]
        a=[add(start,scale(n,radius)) for n in radial];b=[add(end,scale(n,tip)) for n in radial]
        ns=[unit(sub(n,scale(axis,(tip-radius)/length))) for n in radial]
        if closed:
            self.face(material,list(reversed(a)));self.face(material,b)
        for i in range(sides):
            j=(i+1)%sides
            # Continuous U around the sleeve, separate hard end caps. The
            # low-sided circular silhouette keeps its explicit smooth normals.
            if material in TILES:
                a0,a1=tau*radius/sides/TILE_METRES,tau*tip/sides/TILE_METRES
                dv=norm((length,tip-radius))/TILE_METRES
                uv=[(i*a0,0),((i+1)*a0,0),((i+1)*a1,dv),(i*a1,dv)]
            else: uv=[atlas_uv(material,k,l) for k,l in ((i/sides,0),((i+1)/sides,0),((i+1)/sides,1),(i/sides,1))]
            self.face(material,[a[i],a[j],b[j],b[i]],[ns[i],ns[j],ns[j],ns[i]] if smooth else None,uv)
    def lathe(self,material,origin,axis,profile,sides=16):
        """Harbor hydrant-style named radius/height profile with metric
        circumferential UV; continuous profile normals, hard flat end caps."""
        axis=unit(axis);u=unit(cross((0,1,0) if abs(axis[1])<.95 else (0,0,1),axis));v=cross(axis,u)
        radial=[add(scale(u,cos(tau*i/sides)),scale(v,sin(tau*i/sides))) for i in range(sides)]
        rings=[[add(add(origin,scale(axis,z)),scale(n,r)) for n in radial] for z,r in profile]
        uvheight=[0.]
        for a,b in zip(profile,profile[1:]):uvheight.append(uvheight[-1]+norm(sub(a,b))/TILE_METRES)
        normals=[]
        for k,(z,r) in enumerate(profile):
            a=profile[max(0,k-1)];b=profile[min(len(profile)-1,k+1)]
            dz,dr=unit(sub(b,a))
            normals.append([unit(sub(scale(n,dz),scale(axis,dr))) for n in radial])
        self.face(material,list(reversed(rings[0])));self.face(material,rings[-1])
        for k in range(len(rings)-1):
            a0=tau*profile[k][1]/sides/TILE_METRES;a1=tau*profile[k+1][1]/sides/TILE_METRES
            for i in range(sides):
                j=(i+1)%sides
                uv=[(i*a0,uvheight[k]),((i+1)*a0,uvheight[k]),((i+1)*a1,uvheight[k+1]),(i*a1,uvheight[k+1])]
                if material in SHELLS:uv=[(t,uvheight[k if s==0 else k+1]/uvheight[-1]) for t,s in ((i/sides,0),((i+1)/sides,0),((i+1)/sides,1),(i/sides,1))]
                elif material not in TILES:uv=[atlas_uv(material,t,s) for t,s in ((i/sides,k/(len(rings)-1)),((i+1)/sides,k/(len(rings)-1)),((i+1)/sides,(k+1)/(len(rings)-1)),(i/sides,(k+1)/(len(rings)-1)))]
                self.face(material,[rings[k][i],rings[k][j],rings[k+1][j],rings[k+1][i]],
                          [normals[k][i],normals[k][j],normals[k+1][j],normals[k+1][i]],uv)
    def beam(self,material,a,b,width,depth=None):
        # Hard-edged square/rectangular beam along an arbitrary segment.
        depth=width if depth is None else depth
        axis=unit(sub(b,a));u=unit(cross((0,1,0) if abs(axis[1])<.95 else (0,0,1),axis));v=cross(axis,u)
        ring=[add(scale(u,x*width*.5),scale(v,y*depth*.5)) for x,y in ((-1,-1),(1,-1),(1,1),(-1,1))]
        lo=[add(a,p) for p in ring];hi=[add(b,p) for p in ring]
        self.face(material,list(reversed(lo)));self.face(material,hi)
        for i in range(4):j=(i+1)%4;self.face(material,[lo[i],lo[j],hi[j],hi[i]])
    def panel(self,material,center,w,h,tilt=0,label=None,detail=None,body=None,yaw=0,screen=None,galley=None):
        # +Z front, tilted upward about X towards a standing operator.
        cx,cy,cz=center;right=(w*.5*cos(yaw),0,-w*.5*sin(yaw));up=(-h*.5*sin(tilt)*sin(yaw),h*.5*cos(tilt),-h*.5*sin(tilt)*cos(yaw))
        p=[add(add(center,scale(right,x)),scale(up,y)) for x,y in ((-1,-1),(1,-1),(1,1),(-1,1))]
        uv=[label_uv(label,u,v) if label else detail_uv(detail,u,v) if detail else body_uv(body,u,v) if body else galley_uv(galley,u,v) if galley else screen_uv(screen,u,v) if screen else atlas_uv(material,u,v) for u,v in ((0,0),(1,0),(1,1),(0,1))]
        self.face('PropLabel' if label else 'PropDetail' if detail else 'PropPanel' if body else 'PropGalley' if galley else material,p,uv=uv)
    def fit_geometry(self,factors):
        # Authored local dimensions, never a runtime correction or collision
        # expansion. Inverse-transpose normal transform preserves the actual
        # smooth rings and hard faces; deliberate UV charts remain intact.
        for mat,rows in self.groups.items():
            self.groups[mat]=[tuple((tuple(p[i]*factors[i] for i in range(3)),
                                     unit(tuple(n[i]/factors[i] for i in range(3))),uv)
                                    for p,n,uv in t) for t in rows]
    def triangles(self):
        return [t for rows in self.groups.values() for t in rows]
    def bounds(self):
        p=[v[0] for t in self.triangles() for v in t]
        return [min(x) for x in zip(*p)],[max(x) for x in zip(*p)]
    def visibility(self,baker):
        # The exact Harbor baker consumes the original assembly's geometric
        # triangles and each distinct position/normal probe. Smoothing seams
        # share visibility, while a hard edge samples each physical side.
        probes=list(dict.fromkeys((p,n) for tri in self.triangles() for p,n,_ in tri))
        payload=struct.pack('<2I',len(probes),len(self.triangles()))
        payload+=b''.join(struct.pack('<9f',*(x for p,_,_ in tri for x in p)) for tri in self.triangles())
        payload+=b''.join(struct.pack('<6f',*p,*n) for p,n in probes)
        shade=subprocess.check_output([str(baker),'--visibility'],input=payload)
        assert len(shade)==len(probes)
        self.ao_raw=dict(zip(probes,shade))
        return self.ao_raw
    def write(self,out,baker):
        ao=self.visibility(baker)
        positions={};normals={};uvs={};rows={}
        def idx(d,v):
            v=tuple(round(x,6) for x in v)
            if v not in d:d[v]=len(d)+1
            return d[v]
        for mat,ts in self.groups.items():
            # Geometric AO separate from room illumination. Leave a
            # restrained floor-bounce value and never dim emissive lenses.
            glow=mat.startswith('PropScreen') or mat in ('Light','LightAmber','LightMagenta','PropScanStatus')
            def colored(p,n):
                c=1.0 if glow else .42+.58*ao[(p,n)]/255
                return (*p,c,c,c)
            rows[mat]=[[f'{idx(positions,colored(p,n))}/{idx(uvs,u)}/{idx(normals,n)}' for p,n,u in t] for t in ts]
        obj=[f'# Original Driftline authorial station prop: {self.name}','# vertex-colors linear-rgb',f'mtllib {self.name}.mtl',f'o {self.name}']
        for k,d in (('v',positions),('vt',uvs),('vn',normals)):obj.extend(k+' '+' '.join(f'{x:.6f}' for x in p) for p in d)
        mtl=[]
        for mat,fs in rows.items():
            obj.append('usemtl '+mat);obj.extend('f '+' '.join(t) for t in fs)
            rgb=(1,1,1) if mat in TILES or mat.startswith('PropScreen') else PAINT.get(mat,(1,1,1))
            source=('../../textures/prop-screen-foundry.png' if mat=='PropScreenFoundry' else '../../textures/prop-screens.png' if mat.startswith('PropScreen') else '../../textures/prop-clinic.jpg' if mat=='PropClinic' else '../../textures/prop-mess.jpg' if mat=='PropMess' else '../../textures/prop-galley.jpg' if mat=='PropGalley' else '../../textures/prop-panels.jpg' if mat=='PropPanel' else '../../textures/'+mat.lower()+'.jpg' if mat in SHELLS or mat.startswith('PropHero') else '../../textures/prop-details.png' if mat=='PropDetail' else '../../textures/prop-labels.png' if mat=='PropLabel' else '../../textures/'+tile_name(mat) if mat in TILES else '../../../../resources/industrial-surfaces/'+({'Light':'fixture-strip-cyan.jpg','LightAmber':'fixture-strip-amber.jpg','LightMagenta':'fixture-strip-magenta.jpg','PropScanStatus':'fixture-strip-amber.jpg',**{k:v[0] for k,v in SHARED_STATION_SURFACES.items()}}.get(mat,ATLAS)))
            mtl += [f'newmtl {mat}','Kd '+' '.join(f'{c:.3f}' for c in rgb),f'map_Kd {source}','']
        (out/(self.name+'.obj')).write_text('\n'.join(obj)+'\n')
        (out/(self.name+'.mtl')).write_text('\n'.join(mtl).rstrip()+'\n')

def make_tiles(directory,baker):
    # The real Harbor --tile generator, including periodic colour wear.
    # Palette is our authorial sci-fi enamel; no new photo/license.
    for name in sorted(TILES):
        rgb=tuple(c**2.2 for c in PAINT[name]);kind=4 if name=='PropRubber' else 5
        raw=subprocess.check_output([str(baker),'--tile'],input=struct.pack('<II3f',kind,128,*rgb))
        assert len(raw)==128*128*3
        Image.frombytes('RGB',(128,128),raw).save(directory/tile_name(name),quality=91,subsampling=0,optimize=True)
def make_labels(path,font_path):
    sheet=Image.new('RGB',(256,256),(24,30,31));pen=ImageDraw.Draw(sheet)
    for k,label in enumerate(LABELS):
        x,y=k%4*64,k//4*64
        pen.rectangle((x+3,y+3,x+60,y+60),fill=(34,42,44),outline=(143,148,140),width=1)
        pen.rectangle((x+5,y+5,x+58,y+10),fill=(191,145,59))
        pen.rectangle((x+7,y+49,x+56,y+53),fill=(54,63,61))
        for j in range(7):pen.line((x+9+j*6,y+49,x+9+j*6,y+52),fill=(170,181,165))
        font=ImageFont.truetype(str(font_path),18)
        while pen.textlength(label,font=font)>48:font=ImageFont.truetype(str(font_path),font.size-1)
        pen.text((x+32,y+30),label,font=font,fill=(227,222,199),anchor='mm')
    sheet.save(path,optimize=True)

def make_foundry_screen(path,font_path):
    # Original decorative equipment display, not live industrial telemetry.
    # Authored specifically for the Cinder service-panel's physical face.
    im=Image.new('RGB',(256,128),(6,15,16));d=ImageDraw.Draw(im)
    small=ImageFont.truetype(str(font_path),12);tiny=ImageFont.truetype(str(font_path),9);title=ImageFont.truetype(str(font_path),16)
    amber=(222,185,101);dim=(96,83,48);green=(126,186,157);dark=(21,32,28)
    d.rectangle((4,4,251,123),fill=(6,15,16),outline=dim,width=2)
    d.rectangle((8,8,247,26),fill=dark);d.text((12,8),'CINDER / HEARTH STATUS',font=title,fill=amber)
    # Stylized thermal stack diagram and clearly separate service channels.
    d.rounded_rectangle((14,38,83,112),radius=6,outline=green,width=2)
    d.rectangle((27,32,70,42),outline=green,width=2);d.rectangle((34,29,63,33),fill=green)
    for y in (54,72,90):
        d.line((23,y,74,y),fill=dim,width=3);d.line((29,y+2,68,y+2),fill=amber,width=2)
    for i,(tag,n) in enumerate((('LINER',.68),('JACKET',.48),('EXHAUST',.73))):
        y=36+i*27;d.text((94,y),tag,font=small,fill=amber)
        d.rectangle((94,y+14,232,y+21),fill=dark,outline=dim);d.rectangle((97,y+16,97+round(131*n),y+19),fill=green)
    d.text((178,110),'LOCAL / 02',font=tiny,fill=dim);im.save(path,optimize=True)

def make_screens(path,font_path):
    """Original, function-specific monochrome/colour terminal artwork.
    Static in-world face graphics; the live DTrade/HUD values remain game UI.
    """
    image=Image.new('RGB',(512,512),(5,13,16));d=ImageDraw.Draw(image)
    small=ImageFont.truetype(str(font_path),10);tiny=ImageFont.truetype(str(font_path),8);title=ImageFont.truetype(str(font_path),15)
    for k,role in enumerate(SCREENS):
        x,y=k%2*256,k//2*128
        accent={'NAV':(105,230,202),'PWR':(226,177,71),'CARGO':(231,191,102),'CONTRACT':(174,217,174),
                'MED':(120,226,240),'SCAN':(110,208,225),'HOLO':(110,227,213),'AUX':(212,154,90)}[role]
        dim=tuple(int(c*.32)for c in accent);faint=tuple(int(c*.16)for c in accent)
        def rec(a,fill=None,outline=None,w=1):
            d.rectangle(tuple(v+(x if j%2==0 else y)for j,v in enumerate(a)),fill,outline,width=w)
        def line(a,c=accent,w=1):d.line([(x+i,y+j)for i,j in a],c,width=w)
        def label(a,t,c=accent,f=tiny):d.text((x+a[0],y+a[1]),t,font=f,fill=c)
        def ellipse(a,c=accent,w=1):d.ellipse((x+a[0],y+a[1],x+a[2],y+a[3]),outline=c,width=w)
        rec((4,4,251,123),(4,12,15),dim,1);rec((8,8,247,26),faint)
        names={'NAV':'NAV / SECTOR MAP','PWR':'POWER / BUS LOAD','CARGO':'FREIGHT / MANIFEST','CONTRACT':'DISPATCH / ORDERS','MED':'MED / DIAGNOSTIC','SCAN':'RECEIVING / SCAN','HOLO':'DECK / ACCESS PLAN','AUX':'SYSTEMS / MAINTENANCE'}
        label((12,8),names[role],accent,title);label((226,11),'04',dim,small)
        for t in (40,60,80,100):line(((10,t),(244,t)),faint)
        for t in (40,80,120,160,200):line(((t,29),(t,115)),faint)
        if role=='NAV':
            for r in (13,24,36):ellipse((68-r,72-r,68+r,72+r),dim)
            line(((68,34),(68,111)),dim);line(((30,72),(106,72)),dim)
            line(((39,90),(63,80),(80,65),(91,43)),accent,2)
            for a,b in ((39,90),(63,80),(80,65),(91,43)):rec((a-2,b-2,a+2,b+2),accent)
            label((111,35),'COURSE  074',accent,small);label((111,53),'GATE  04',accent,small)
            label((111,74),'DIST  3.2 KM',dim,small);label((111,92),'VECTOR LOCK',accent,small)
        elif role=='PWR':
            for i,(tag,n) in enumerate((('LIFT',.71),('DRIVE',.47),('AUX',.88),('COOL',.38))):
                yy=36+19*i;label((15,yy),tag,accent,small);rec((64,yy+3,215,yy+12),None,dim);rec((67,yy+5,67+int(145*n),yy+10),accent)
            label((219,49),'48V',accent,tiny)
        elif role=='CARGO':
            label((15,31),'LOT',accent,small);label((78,31),'CARGO',accent,small);label((190,31),'MASS',accent,small);line(((12,46),(241,46)),accent)
            for i,(tag,n) in enumerate((('ALLOY','016'),('MEDICAL','004'),('FOOD','008'),('FUEL','012'))):
                yy=50+15*i;label((19,yy),f'A{i+1:02}');label((78,yy),tag);label((197,yy),n);line(((16,yy+13),(239,yy+13)),dim)
        elif role=='CONTRACT':
            line(((20,77),(64,56),(107,92),(146,58),(196,72),(232,44)),accent,2)
            for a,b in ((20,77),(64,56),(107,92),(146,58),(196,72),(232,44)):rec((a-3,b-3,a+3,b+3),None,accent,1)
            label((16,33),'ORDER D-42',accent,small);label((145,97),'NEXT: BERTH 04',accent,small)
        elif role=='MED':
            line(((13,66),(32,66),(43,49),(54,82),(65,66),(91,66),(103,43),(114,91),(126,66),(159,66)),accent,2)
            label((15,35),'VITALS  /  04',accent,small);label((168,37),'PULSE',dim,small);label((183,52),'072',accent,title);label((168,77),'TEMP',dim,small);label((179,90),'36.8',accent,title)
        elif role=='SCAN':
            rec((20,35,135,105),None,accent,2)
            rec((32,44,124,96),None,dim)
            for yy in (48,56,64,72,80,88):line(((33,yy),(124,yy)),accent if yy==72 else dim)
            for a,b in ((40,51),(106,87)):rec((a-3,b-3,a+3,b+3),accent)
            label((148,35),'INTAKE 04',accent,small);label((150,54),'PALLET ID',dim,small);label((150,66),'A-014',accent,title);label((150,92),'SEAL CHECK',accent,small)
        elif role=='HOLO':
            for a,b,c,e in ((15,35,81,76),(15,80,81,111),(94,35,170,111),(185,36,240,64),(185,70,240,111)):rec((a,b,c,e),None,dim,2)
            line(((47,93),(47,58),(116,58),(116,88),(208,88)),accent,2)
            for a,b in ((47,93),(47,58),(116,58),(116,88),(208,88)):rec((a-2,b-2,a+2,b+2),accent)
            label((99,39),'CARGO');label((187,79),'BRIDGE')
        else:
            for i,tag in enumerate(('FILTER','HYDRAULIC','VALVE','SERVICE')):
                yy=36+19*i;rec((13,yy+2,21,yy+10),accent if i<3 else dim);label((29,yy),tag,accent,small);label((195,yy),'OK' if i<3 else 'WAIT',accent if i<3 else dim,small)
    image.save(path,optimize=True)

def make_details(path,font_path):
    """Object-specific UV charts: printed instrument dial, inspection plate,
    control schematic and service inscriptions. Separate from repeating wear."""
    image=Image.new('RGB',(512,512));d=ImageDraw.Draw(image)
    tiny=ImageFont.truetype(str(font_path),9);small=ImageFont.truetype(str(font_path),13)
    for k,name in enumerate(DETAILS):
        x,y=k%4*128,k//4*128
        def rec(a,fill,outline=None,w=1):
            d.rectangle(tuple(v+(x if j%2==0 else y) for j,v in enumerate(a)),fill,outline,width=w)
        def line(a,fill,w=1):
            d.line([(x+i,y+j) for i,j in a],fill,width=w)
        def word(a,t,c=(195,201,187),f=tiny):
            d.text((x+a[0],y+a[1]),t,font=f,fill=c)
        rec((0,0,127,127),(54,62,64));rec((3,3,124,124),(37,46,48),(125,134,132),2)
        for a,b in ((10,10),(117,10),(10,117),(117,117)):
            d.ellipse((x+a-3,y+b-3,x+a+3,y+b+3),fill=(156,164,162),outline=(24,29,30));line(((a-2,b),(a+2,b)),(40,44,43))
        if name in ('PRESSURE','THERMAL','PIPE'):
            rec((17,17,110,110),(103,119,122),(23,34,36),3)
            d.ellipse((x+22,y+22,x+105,y+105),fill=(25,35,38),outline=(173,188,183),width=2)
            for i in range(13):
                a=(215-i*250/12)*pi/180
                line(((64+31*cos(a),64-31*sin(a)),(64+39*cos(a),64-39*sin(a))),(214,203,177) if i<9 else (211,93,54),2)
            a=1.2;line(((64,64),(64+29*cos(a),64-29*sin(a))),(233,176,75),3)
            word((42,83),'BAR');word((43,92),'A-04')
        elif name in ('VENT','MOTOR'):
            rec((15,18,112,101),(17,26,29),(137,147,146),2)
            for j in range(10):
                rec((21,23+j*7,106,26+j*7),(95,107,106));line(((21,27+j*7),(106,27+j*7)),(5,15,19),2)
            word((25,108),name)
        else:
            rec((14,16,113,35),(105,126,126));word((20,19),name,(13,29,31),small)
            rec((15,43,112,93),(12,26,29),(99,113,110))
            if name in ('CONTROL','DATA','DIAGNOSTIC','POWER'):
                for j in range(4):
                    line(((22,50+j*10),(65,50+j*10)),(76,154,136),2);rec((73,47+j*10,104,53+j*10),(164,178,132) if j==2 else (44,92,77))
                line(((21,88),(32,76),(43,81),(54,62),(68,72)),(221,177,73),2)
            else:
                line(((22,84),(22,53),(51,53),(51,68),(88,68),(88,84),(105,84)),(183,199,186),2)
                for i in range(4):rec((27+i*22,48,35+i*22,55),(188,141,54))
            rec((17,100,110,110),(120,139,134))
            for j in range(12):line(((20+j*7,102),(20+j*7,108)),(15,24,27),1+(j%3==0))
            word((17,113),'D-17 / UNIT 04')
    image.save(path,optimize=True)

def make_body_charts(directory,font_path):
    """Tailored large object UV charts, not merely repeating wall finish.

    Original Harbor tile is the base substrate, with object-local recessed
    seals, service holes, scuffed edges around fasteners and authored stencils.
    The body charts all use deterministic industrial wear at small scale.
    """
    font=ImageFont.truetype(str(font_path),12)
    tiny=ImageFont.truetype(str(font_path),8)
    def base(file,size):
        return Image.open(directory/file).convert('RGB').resize(size,Image.Resampling.LANCZOS)
    def wear(im,seed,edges,y0=0,y1=None):
        d=ImageDraw.Draw(im);rng=random.Random(seed);w,h=im.size;y1=h-1 if y1 is None else y1
        for _ in range(220):
            x=rng.randint(3,w-4);y=rng.randint(y0+3,y1-2)
            dist=min(x,w-1-x,y-y0,y1-y)
            if edges and rng.random()>.23+ .77*max(0,1-dist/22):continue
            c=im.getpixel((x,y));n=rng.choice((-42,-32,-20,22,32))
            d.line((x,y,min(w-2,x+rng.choice((1,1,2,3,4))),max(y0,y-1)),fill=tuple(max(0,min(255,q+n)) for q in c))
    atlas=Image.new('RGB',(1024,512))
    for k,name in enumerate(BODY_CHARTS):
        file={'FREIGHT-L':'propochre.jpg','FREIGHT-R':'propochre.jpg','CARGO-CHASSIS':'propiron.jpg','AVIONICS-BASE':'propblue.jpg','VALVE-FACE':'propteal.jpg','URN-STAND':'propiron.jpg','ACCESS-PANEL':'propsteel.jpg','CRATE-DOOR':'propteal.jpg'}[name]
        im=base(file,(256,256));d=ImageDraw.Draw(im);rng=random.Random(610+k)
        c0=im.getpixel((110,90));dark=tuple(int(c*.32) for c in c0);light=tuple(min(255,int(c*1.35+12)) for c in c0)
        # Fine panel-line channels with inset highlights; no giant black frame.
        d.rectangle((5,5,250,250),outline=dark,width=2);d.rectangle((8,8,247,247),outline=light,width=1)
        if name.startswith('FREIGHT'):
            d.rounded_rectangle((14,17,242,186),radius=8,outline=dark,width=3)
            d.line((17,20,238,20),fill=light,width=1)
            for x in (37,193):
                d.rounded_rectangle((x,33,x+22,168),radius=5,outline=dark,width=2)
                for j in range(9):d.line((x+3,45+j*13,x+19,45+j*13),fill=dark,width=2)
            d.rounded_rectangle((70,58,179,161),radius=4,outline=dark,width=2)
            d.rectangle((87,63,164,72),fill=dark)
            d.text((75,138),'SERVICE / 48V',font=tiny,fill=light)
            for i in range(52):
                x=rng.randrange(9,246);y=rng.randrange(198,248)
                d.line((x,y,min(246,x+rng.randrange(2,7)),max(195,y-1)),fill=tuple(max(0,c-rng.randrange(20,65)) for c in c0))
            d.text((24,218),'F-17   /   1.4 t',font=font,fill=dark)
        elif name=='AVIONICS-BASE':
            for j in range(10):d.line((28,32+j*13,88,32+j*13),fill=dark,width=3)
            d.rounded_rectangle((104,22,224,182),radius=5,outline=dark,width=3)
            d.line((108,26,220,26),fill=light)
            d.rectangle((120,45,210,61),fill=dark)
            for j in range(3):d.rectangle((121,77+j*27,204,82+j*27),fill=(43,67,65))
            d.text((108,150),'DATA BUS A2',font=tiny,fill=light)
        elif name=='VALVE-FACE':
            d.rounded_rectangle((14,14,242,242),radius=7,outline=dark,width=2)
            d.line((25,218,25,84,66,84,66,30,190,30,190,84,230,84,230,218),fill=light,width=2)
            for j in range(5):d.line((33,195+j*6,65,195+j*6),fill=dark,width=1)
            d.text((80,221),'PNEUMATIC / 7B',font=tiny,fill=light)
        else:
            d.rounded_rectangle((17,16,239,180),radius=5,outline=dark,width=2)
            for j in range(8):d.line((31,30+j*16,94,30+j*16),fill=dark,width=2)
            d.rectangle((122,38,220,106),outline=dark,width=2)
            d.text((130,65),'UNIT  04',font=tiny,fill=light)
        for x,y in ((15,15),(240,15),(15,240),(240,240),(111,18),(111,238)):
            d.ellipse((x-5,y-5,x+5,y+5),fill=light,outline=dark,width=2);d.line((x-3,y,x+3,y),fill=dark,width=1)
        wear(im,420+k,True)
        atlas.paste(im,(k%4*256,k//4*256))
    atlas.save(directory/'prop-panels.jpg',quality=92,optimize=True,subsampling=0)
    for k,(name,file) in enumerate(SHELLS.items()):
        im=base(file,(512,256));d=ImageDraw.Draw(im)
        c=im.getpixel((200,120));dark=tuple(int(q*.44) for q in c);light=tuple(min(255,int(q*1.37+10)) for q in c)
        for x in (62,318):
            d.line((x,17,x,240),fill=dark,width=2);d.line((x+3,17,x+3,240),fill=light,width=1)
        # Fabricated seam lines, dirt at lower shell and restrained stencil.
        for y in (16,239):d.line((0,y,511,y),fill=dark,width=2)
        for y in range(220,256):
            for x in range(512):
                q=im.getpixel((x,y));f=1-.30*(y-220)/36;im.putpixel((x,y),tuple(int(a*f) for a in q))
        for x in (112,368):
            d.rounded_rectangle((x,84,x+92,138),radius=3,outline=dark,width=1)
            d.text((x+11,91),'HOT WATER',font=font,fill=dark)
            d.text((x+11,109),'INSPECT 04 - 18',font=tiny,fill=dark)
            for j in range(8):d.line((x+11+j*8,124,x+11+j*8,130),fill=dark,width=1+(j%3==0))
        wear(im,530+k,True)
        # Do not let the periodic shell seam be visibly different.
        for y in range(256):im.putpixel((0,y),im.getpixel((511,y)))
        im.save(directory/(name.lower()+'.jpg'),quality=92,optimize=True,subsampling=0)


def model_catalog(meshes):
    return {name:{'bounds':m.bounds(),'triangles':len(m.triangles()),'materials':sorted(m.groups),
                  'aoRange':[min(m.ao_raw.values()),max(m.ao_raw.values())]} for name,m in meshes.items()}


def make_shadows(meshes,path,*,baked_only=frozenset()):
    """Contact occlusion from projected *actual triangles*, not hand-painted discs.
    Five overhead directions approximate blocked ambient hemispherical light.
    Limit projection to low geometry so an overhead crane does not darken an
    entire room. This is a soft contact receiver, not a directional lightmap."""
    # Fixed process machinery receives/casts only Q3 lighting and never has
    # an independent runtime contact card. Adding one must not repack the
    # existing atlas, changing every unrelated movable object's UV rectangle.
    project=[(name,m) for name,m in meshes.items() if name not in baked_only]
    catalog=model_catalog(meshes)
    cell=64;cols=8;rows=max(1,(len(project)+cols-1)//cols)
    image=Image.new('RGBA',(cols*cell,rows*cell))
    for k,(name,m) in enumerate(project):
        lo,hi=m.bounds();pad=.20
        x0,z0=lo[0]-pad,lo[2]-pad;x1,z1=hi[0]+pad,hi[2]+pad
        masks=[]
        for dx,dz in ((0,0),(.16,0),(-.16,0),(0,.16),(0,-.16)):
            mask=Image.new('L',(cell,cell));draw=ImageDraw.Draw(mask)
            for tri in m.triangles():
                pts=[row[0] for row in tri]
                if min(p[1] for p in pts)>1.05:continue
                draw.polygon([((p[0]+min(1.05,max(0,p[1]))*dx-x0)/(x1-x0)*58+3,(p[2]+min(1.05,max(0,p[1]))*dz-z0)/(z1-z0)*58+3) for p in pts],fill=255)
            masks.append(mask)
        occlusion=Image.new('L',(cell,cell))
        pixels=zip(*(m.getdata() for m in masks))
        occlusion.putdata([round((.40*v[0]+.15*sum(v[1:]))*.42) for v in pixels])
        occlusion=occlusion.filter(ImageFilter.GaussianBlur(radius=.8))
        # Non-overlapping atlas tiles have transparent gutters.
        pen=ImageDraw.Draw(occlusion);pen.rectangle((0,0,63,63),outline=0,width=2)
        tile=Image.new('RGBA',(cell,cell),(0,0,0,0));tile.putalpha(occlusion);col,row=k%cols,k//cols;image.paste(tile,(col*cell,row*cell))
        catalog[name]['shadow']={'rect':[x0,z0,x1,z1],'uv':[(col*cell+3)/image.width,(row*cell+3)/image.height,(col*cell+61)/image.width,(row*cell+61)/image.height]}
    image.save(path,optimize=True)
    return catalog

def make_galley_charts(directory,font_path):
    """Eight purpose-designed washable enamel/brushed-metal appliance charts.
    Physical face aspect ratios govern text so it remains properly proportioned
    on long operation strips and the tall cold-storage door.
    """
    atlas=Image.new('RGB',(1024,512))
    def mark(im,pos,caption,size,aspect,ink):
        font=ImageFont.truetype(str(font_path),size)
        b=font.getbbox(caption);w,h=b[2]-b[0]+4,b[3]-b[1]+4
        m=Image.new('L',(w,h));ImageDraw.Draw(m).text((2-b[0],2-b[1]),caption,font=font,fill=255)
        m=m.resize((max(1,round(w/aspect)),h),Image.Resampling.LANCZOS)
        im.paste(ink,pos,m)
    for k,name in enumerate(GALLEY_CHARTS):
        filename=('propiron.jpg' if name in ('OVEN-DOOR','COOKER-CONTROL','TRAY-RETURN') else 'propivory.jpg' if name in ('CHILLER-DOOR','CHILLER-ID') else 'propteal.jpg' if name=='MEAL-ID' else 'propsteel.jpg')
        im=Image.open(directory/filename).convert('RGB').resize((256,256),Image.Resampling.LANCZOS)
        d=ImageDraw.Draw(im);rng=random.Random(2861+k);rgb=im.getpixel((110,90));dark=tuple(int(x*.37)for x in rgb);light=tuple(min(255,int(x*1.35+15))for x in rgb)
        # Uniformly smooth, horizontal fine brush, with grime local to gaskets
        # and thumb-high touch surfaces. Never use a wall-like repeat here.
        for y in range(10,250):
            for _ in range(3):
                x=rng.randint(10,240);q=im.getpixel((x,y));v=rng.choice((-17,-11,11,17));c=tuple(max(0,min(255,a+v))for a in q)
                d.line((x,y,min(247,x+rng.randint(2,12)),y),fill=c,width=1)
        d.rounded_rectangle((7,7,248,248),radius=8,outline=dark,width=3)
        d.rounded_rectangle((10,10,245,245),radius=6,outline=light,width=1)
        if name.startswith('WASH'):
            d.rounded_rectangle((23,26,232,224),radius=6,outline=dark,width=2)
            d.line((27,29,229,29),fill=light,width=2)
            d.rounded_rectangle((31,44,114,80),radius=3,fill=dark,outline=light)
            mark(im,(37,49),'WASH / 01' if name=='WASH-L' else 'RINSE / 02',13,1.15,light)
            mark(im,(37,65),'GREY WATER' if name=='WASH-L' else 'CLEAN SUPPLY',9,1.15,light)
            for x in (36,198):
                d.rounded_rectangle((x,179,x+17,205),radius=2,outline=dark,width=2)
            for i in range(4):d.line((74,184+i*7,180,184+i*7),fill=dark,width=2)
        elif name=='OVEN-DOOR':
            d.rounded_rectangle((20,23,236,230),radius=8,fill=(32,34,32),outline=light,width=2)
            d.rounded_rectangle((32,36,224,208),radius=5,fill=(29,32,31),outline=(63,65,56),width=3)
            for y in range(41,210):
                strength=max(0,1-abs(y-93)/60)*7
                d.line((40,y,216,y),fill=(int(27+strength),int(29+strength),int(28+strength*.7)))
            for y in (105,140,175):
                d.line((47,y,209,y),fill=(62,65,59),width=2)
                d.line((47,y+2,209,y+2),fill=(35,39,35))
            for x in range(53,208,19):d.line((x,105,x,175),fill=(41,44,41),width=1)
            mark(im,(38,216),'HEAT / SEALED',11,1.9,light)
        elif name=='COOKER-CONTROL':
            d.rounded_rectangle((17,23,237,233),radius=8,fill=(26,33,31),outline=light,width=2)
            mark(im,(27,34),'HEAT',34,16/9,(180,192,167))
            mark(im,(27,96),'165 C',42,16/9,(230,176,77))
            for i in range(5):d.rectangle((28+i*40,185,54+i*40,211),fill=(182,132,59) if i<3 else (48,56,48))
        elif name=='CHILLER-DOOR':
            d.rounded_rectangle((22,20,233,238),radius=11,outline=dark,width=3)
            d.line((26,23,229,23),fill=light,width=2)
            d.rectangle((37,35,219,64),fill=(93,107,99))
            mark(im,(41,40),'COLD STORAGE',10,.53,(209,220,201))
            mark(im,(48,54),'CREW FOOD / 04',7,.53,(196,210,196))
            for y in (206,214,222):d.line((34,y,218,y),fill=dark,width=1)
            for _ in range(85):
                x=rng.randrange(178,224);y=rng.randrange(77,169);q=im.getpixel((x,y));d.line((x,y,min(236,x+rng.randrange(2,9)),y),fill=tuple(max(0,a-rng.randrange(12,38))for a in q))
        elif name=='CHILLER-ID':
            d.rounded_rectangle((15,18,240,238),radius=9,fill=(26,37,35),outline=light,width=2)
            mark(im,(25,33),'COLD STORE / 04',38,38/12,(185,218,191))
            mark(im,(25,118),'3.5 C',54,38/12,(126,200,163))
            mark(im,(25,195),'SEALED',27,38/12,(152,193,166))
        elif name=='MEAL-ID':
            d.rectangle((16,18,239,237),fill=(46,72,65),outline=light,width=2)
            mark(im,(28,43),'MESS SERVICE / 04',89,5,(220,227,201))
            mark(im,(28,165),'CREW RATION',46,5,(187,209,187))
        elif name=='TRAY-RETURN':
            d.rounded_rectangle((14,17,241,239),radius=8,fill=(36,50,46),outline=light,width=2)
            mark(im,(26,47),'RETURN TRAYS',78,.91/.19,(226,222,193))
            mark(im,(26,156),'USED SERVICE WARE',47,.91/.19,(150,181,160))
            d.polygon([(200,168),(231,168),(215,205)],fill=(232,175,72))
        for x,y in ((14,14),(241,14),(14,241),(241,241)):
            d.ellipse((x-3,y-3,x+3,y+3),fill=dark,outline=light)
            d.line((x-1,y,x+1,y),fill=dark)
        atlas.paste(im,((k%4)*256,(k//4)*256))
    atlas.save(directory/'prop-galley.jpg',quality=93,optimize=True,subsampling=0)

def make_mess_charts(directory,font_path):
    """Original matte laminate, textile pads and original crew notice graphics.

    Pixel density is tuned for the actual authored physical surfaces, not the
    broad repeated station bulkhead texture. Avoid fictional live data: these
    are stationary housekeeping notices only.
    """
    atlas=Image.new('RGB',(1024,512))
    def label(im,pos,caption,size,aspect,ink):
        font=ImageFont.truetype(str(font_path),size)
        b=font.getbbox(caption);w,h=b[2]-b[0]+4,b[3]-b[1]+4
        m=Image.new('L',(w,h));ImageDraw.Draw(m).text((2-b[0],2-b[1]),caption,font=font,fill=255)
        m=m.resize((max(1,round(w/aspect)),h),Image.Resampling.LANCZOS)
        im.paste(ink,pos,m)
    for k,name in enumerate(MESS_CHARTS):
        rng=random.Random(74187+k)
        if name=='TABLETOP':
            im=Image.new('RGB',(256,256));pixels=[]
            for y in range(256):
                for x in range(256):
                    # Warm hygienic laminate: very fine diffuse grain with
                    # restrained mottling, no industrial ventilation motif.
                    n=rng.randrange(-8,9)
                    edge=min(x,255-x,y,255-y);v=-max(0,8-edge)*.9+n
                    pixels.append(tuple(max(0,min(255,round(a+v)))for a in (105,101,87)))
            im.putdata(pixels);d=ImageDraw.Draw(im)
            d.rounded_rectangle((7,7,248,248),radius=10,outline=(75,85,77),width=2)
            d.rounded_rectangle((10,10,245,245),radius=8,outline=(139,134,115),width=1)
            for x0,y0 in ((32,34),(224,220), (32,220),(224,34)):
                for _ in range(23):
                    x=max(12,min(244,x0+rng.randint(-12,12)));y=max(12,min(244,y0+rng.randint(-12,12)));n=rng.randint(9,22)
                    q=im.getpixel((x,y));d.line((x,y,min(246,x+rng.randint(1,4)),y),fill=tuple(max(0,v-n)for v in q))
        elif name=='CUSHION':
            im=Image.new('RGB',(256,256));pixels=[]
            for y in range(256):
                for x in range(256):
                    warp=(5 if x%3==0 else -2)+(4 if (x+y)%4==0 else -2)
                    wear=max(0,1-((x-127)/116)**2-((y-127)/124)**2)*7
                    v=warp+rng.randint(-3,4)+wear
                    pixels.append(tuple(max(0,min(255,round(a+v)))for a in (53,74,72)))
            im.putdata(pixels);d=ImageDraw.Draw(im)
            d.rounded_rectangle((8,8,247,247),radius=16,outline=(28,42,42),width=3)
            d.rounded_rectangle((15,15,240,240),radius=12,outline=(83,106,100),width=1)
            for x in range(27,232,7):
                d.line((x,21,x+3,21),fill=(114,126,107))
                d.line((x,234,x+3,234),fill=(114,126,107))
            for y in range(29,230,7):
                d.line((21,y,21,y+3),fill=(114,126,107))
                d.line((234,y,234,y+3),fill=(114,126,107))
        elif name=='SEAT-ID':
            im=Image.new('RGB',(256,256),(33,46,43));d=ImageDraw.Draw(im);d.rounded_rectangle((9,13,246,242),radius=8,outline=(136,157,139),width=4)
            label(im,(25,48),'CREW MESS',78,3.6,(223,222,194));label(im,(25,151),'SEAT / 04',56,3.6,(167,185,158))
        elif name=='NOTICE-HEADER':
            im=Image.new('RGB',(256,256),(40,62,57));d=ImageDraw.Draw(im);d.rectangle((7,16,248,239),outline=(125,151,131),width=3)
            label(im,(24,56),'CREW MESS  /  NOTICE BOARD',120,17,(229,224,193))
        elif name.startswith('NOTICE-'):
            im=Image.new('RGB',(256,256),(191,194,163));d=ImageDraw.Draw(im);d.rectangle((7,8,248,247),outline=(115,124,101),width=2)
            d.rectangle((15,18,240,51),fill=(43,67,61))
            title,items,footer={
                'NOTICE-SCHEDULE':('MEAL SERVICE',('06:00  BREAKFAST','12:00  MID SHIFT','18:00  EVENING'),'GALLEY / SERVICE HOURS'),
                'NOTICE-RETURN':('RETURN TRAYS',('FOOD WASTE  /  LEFT','PACKAGING  /  RIGHT','WASH USED CUPS'),'THANK YOU, CREW'),
                'NOTICE-INFO':('OFF SHIFT',('KEEP WALKWAYS CLEAR','REPORT WATER LEAKS','SUPPLY DESK / EXCHANGE'),'CREW NOTICE / 04')
            }[name]
            label(im,(20,24),title,21,56/48.5,(229,228,198))
            for i,line in enumerate(items):
                y=74+i*39;d.rectangle((18,y+4,26,y+12),fill=(83,108,90));label(im,(34,y),line,15,56/48.5,(42,59,50));d.line((17,y+27,238,y+27),fill=(151,160,128),width=1)
            label(im,(19,213),footer,13,56/48.5,(57,79,63))
        else:
            im=Image.new('RGB',(256,256),(40,53,48));d=ImageDraw.Draw(im)
            d.rounded_rectangle((8,13,125,243),radius=8,fill=(44,86,78),outline=(126,155,126),width=3)
            d.rounded_rectangle((131,13,248,243),radius=8,fill=(104,81,39),outline=(163,151,100),width=3)
            label(im,(19,45),'FOOD WASTE',90,8.3,(227,225,182))
            label(im,(142,45),'PACKAGING',90,8.3,(236,223,178))
            label(im,(26,164),'01',55,8.3,(201,221,192));label(im,(148,164),'02',55,8.3,(224,210,165))
        atlas.paste(im,((k%4)*256,(k//4)*256))
    atlas.save(directory/'prop-mess.jpg',quality=93,optimize=True,subsampling=0)


def make_clinic_charts(directory,font_path):
    """Eight original fitted charts for practical medical furniture/surfaces.

    Washable textile and resin use fine physical grain and restrained seams,
    not generic station bulkhead noise. No inherited commercial-game artwork.
    """
    atlas=Image.new('RGB',(1024,512))
    def text_fit(im,caption,rect,size,aspect=1.0,ink=(205,218,191)):
        font=ImageFont.truetype(str(font_path),size)
        b=font.getbbox(caption);w,h=b[2]-b[0]+4,b[3]-b[1]+4
        m=Image.new('L',(w,h));ImageDraw.Draw(m).text((2-b[0],2-b[1]),caption,font=font,fill=255)
        w=max(1,round(w/aspect));x0,y0,x1,y1=rect
        scale=min((x1-x0)/w,(y1-y0)/h,1.0)
        m=m.resize((max(1,round(w*scale)),max(1,round(h*scale))),Image.Resampling.LANCZOS)
        im.paste(ink,(x0+(x1-x0-m.width)//2,y0+(y1-y0-m.height)//2),m)
    for k,name in enumerate(CLINIC_CHARTS):
        rng=random.Random(40827+k)
        if name in ('MATTRESS','PILLOW','PREP-TOP'):
            bases={'MATTRESS':(81,108,102),'PILLOW':(126,143,134),'PREP-TOP':(117,131,119)}
            im=Image.new('RGB',(256,256));pixels=[]
            for y in range(256):
                for x in range(256):
                    edge=min(x,255-x,y,255-y)
                    if name=='PREP-TOP':
                        n=rng.randrange(-7,8)
                    else:
                        n=(2 if (x+y)%3==0 else -1)+rng.randrange(-5,6)
                    v=n-max(0,8-edge)*.65
                    pixels.append(tuple(max(0,min(255,round(a+v)))for a in bases[name]))
            im.putdata(pixels);d=ImageDraw.Draw(im)
            border={'MATTRESS':(40,66,65),'PILLOW':(73,98,90),'PREP-TOP':(64,84,76)}[name]
            glint={'MATTRESS':(121,143,129),'PILLOW':(162,177,154),'PREP-TOP':(151,168,146)}[name]
            d.rounded_rectangle((7,7,248,248),radius=15,outline=border,width=3)
            d.rounded_rectangle((12,12,243,243),radius=11,outline=glint,width=1)
            if name!='PREP-TOP':
                # Sealed textile weld + short stitches, confined to the actual edge.
                for x in range(24,235,8):
                    d.line((x,19,x+3,19),fill=border,width=1);d.line((x,236,x+3,236),fill=border,width=1)
                for y in range(24,235,8):
                    d.line((19,y,19,y+3),fill=border,width=1);d.line((236,y,236,y+3),fill=border,width=1)
                if name=='PILLOW':
                    d.rounded_rectangle((30,29,225,226),radius=18,outline=(114,135,125),width=1)
            else:
                # Fine resin wear at the service corners, not a dirty greasy table.
                for _ in range(130):
                    x=rng.choice((rng.randrange(12,44),rng.randrange(212,244)))
                    y=rng.choice((rng.randrange(12,44),rng.randrange(212,244)))
                    q=im.getpixel((x,y));d.line((x,y,min(246,x+rng.randrange(1,4)),y),fill=tuple(max(0,a-9) for a in q))
        else:
            im=Image.new('RGB',(256,256),(41,61,57));d=ImageDraw.Draw(im)
            d.rounded_rectangle((8,13,247,242),radius=9,outline=(124,155,134),width=3)
            d.rectangle((15,18,240,73),fill=(59,87,74))
            # Paired narrow pale medical mark; not a repeated game logo.
            d.rectangle((22,34,41,57),fill=(174,205,172));d.rectangle((29,27,34,64),fill=(174,205,172))
            labels={
                'BED-ID':('HELIX INFIRMARY','RECOVERY UNIT','LOCK / CARE'),
                'BEDSIDE':('CARE SYSTEMS','GAS / MONITORING','SERVICE PANEL'),
                'CABINET-L':('STERILE STOCK','DRESSING / LINEN','CLEAN ONLY'),
                'CABINET-R':('SPECIMEN KIT','SEALED SAMPLE','BIO CONTROL'),
                'ANALYZER':('HELIX CARE','PATIENT MONITOR','DIAGNOSTIC UNIT')}
            a,b,c=labels[name]
            aspect={'BED-ID':67/13.5,'BEDSIDE':88/10,'CABINET-L':74/16.4,'CABINET-R':74/16.4,'ANALYZER':42.4/7}[name]
            text_fit(im,a,(49,20,236,70),75,aspect)
            text_fit(im,b,(16,89,240,163),80,aspect,ink=(218,222,193))
            d.line((17,175,238,175),fill=(102,139,112),width=2)
            text_fit(im,c,(17,185,239,235),50,aspect,ink=(169,194,163))
        atlas.paste(im,((k%4)*256,(k//4)*256))
    atlas.save(directory/'prop-clinic.jpg',quality=93,optimize=True,subsampling=0)
