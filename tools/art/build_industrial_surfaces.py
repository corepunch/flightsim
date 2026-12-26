#!/usr/bin/env python3
"""Make release-sized station material tiles from two CC0 ambientCG 1K JPG packages
and the already-credited Poly Haven scans in Buildings. No private art is used.
The panel layouts, light fixtures, alpha grilles, painted and milled regions are
original to FlightSim. Run with --sources a directory containing the two zips.
"""
import argparse, io, json, hashlib, zipfile, sys
from pathlib import Path
from station_surface_roles import add_clean_roles
import numpy as np
from PIL import Image,ImageOps,ImageDraw

ROOT=Path(__file__).resolve().parents[2]
N=256
yy,xx=np.mgrid[0:N,0:N]
def sha(b):return hashlib.sha256(b).hexdigest()
def write_json(path,o):path.write_text(json.dumps(o,indent=2,sort_keys=True)+'\n')
def author(out,archives,building):
    files={};sources={};photo={};reg={};samplers={}
    def donor(key,data,license,author,url):
        sources[key]=dict(license=license,author=author,url=url,sha256=sha(data))
        photo[key]=np.asarray(Image.open(io.BytesIO(data)).convert('RGB').resize((N,N),Image.Resampling.LANCZOS)).astype(float)
    for k in ('DiamondPlate008A','MetalPlates001'):
        with zipfile.ZipFile(archives/(k+'.zip')) as z:
            p=k+'_1K-JPG_Color.jpg'
            donor(k,z.read(p),'CC0-1.0','ambientCG / Lennart Demes','https://ambientcg.com/view?id='+k)
    for k,credit in [('metal_plate_02','Rob Tuytel'),('concrete_wall_006','Charlotte Baglioni / Dario Barresi')]:
        donor(k,(building/(k+'.jpg')).read_bytes(),'CC0-1.0',credit,'https://polyhaven.com/a/'+k)
    def save(role,im,name,keys=(),sample=('repeat','repeat'),alpha=False):
        if not isinstance(im,Image.Image):im=Image.fromarray(np.uint8(np.clip(im,0,255)))
        path=out/name
        if name.endswith('.jpg'):im.convert('RGB').save(path,quality=89,optimize=True,subsampling=0)
        else:im.save(path,optimize=True)
        reg[role]=name;samplers[role]=list(sample)
        files[name]=dict(role=role,size=list(im.size),sha256=sha(path.read_bytes()),sources=list(keys),authorship='Original FlightSim layout; credited CC0 photographic substrates' if keys else 'Original FlightSim procedural fixture/atlas',alphaTest=alpha)
    def plate(key,c,scale=.65): 
        a=photo[key];l=a.mean(axis=2);v=(l-np.median(l))*scale
        return np.clip(np.array(c)+v[...,None]+(a-l[...,None])*.26,0,255)
    def paint(a,m,col,opacity=1):a[m]=a[m]*(1-opacity)+np.array(col)*opacity
    def seam(a,xs,ys,rx,ry):
        u=(xx-xs)%rx;v=(yy-ys)%ry
        paint(a,(u<2)|(v<2),(16,22,23),.86);paint(a,(u==2)|(v==2),(160,162,150),.48)
        bx=(u-8)**2;by=(v-8)**2
        paint(a,bx+by<13,(33,37,35),.86);paint(a,bx+by<4,(183,177,154),.74)
    def shutter(a,cap,spacing=15):
        for j in [0,1,2,3,4,5]:
            p=(yy%spacing)==j;paint(a,cap&p,((15,18,18),(14,18,19),(24,30,30),(143,149,141),(114,124,118),(80,88,84))[j],.92)
    def stripe(a,mask,col):paint(a,mask,col,.77)
    def oblong(x0,x1,y0,y1):return (xx>=x0)&(xx<x1)&(yy>=y0)&(yy<y1)
    def ring(cx,cy,h):return np.abs(np.hypot(xx-cx,yy-cy)-h)<1.9
    def vents(a,mask):
        paint(a,mask&((xx%12<7)&(yy%9<5)),(8,15,16),.95)
        paint(a,mask&((xx%12<7)&(yy%9==5)),(119,132,129),.68)
    d,p,w,g='DiamondPlate008A','MetalPlates001','metal_plate_02','concrete_wall_006'
    # Keep perforated MetalPlates001 off walking surfaces. Its dark clusters
    # repeat through every tint and read as markings on the tactical grid.
    for k,src,col in [('foundry',d,(107,115,117)),('oxide',w,(96,79,67)),('grate',d,(88,99,102)),('hazard',d,(85,78,58)),('zinc',w,(133,149,152)),('ochre',w,(144,105,66)),('skirting',p,(82,88,88)),('ceramic',g,(157,165,161)),('basalt',g,(73,80,83))]:
        a=plate(src,col,.45 if k=='ceramic' else 1)
        if k=='grate':vents(a,(xx%64>5)&(yy%128>8))
        if k in ('oxide','ochre'):seam(a,0,0,128,128)
        if k=='oxide':shutter(a,oblong(20,108,52,98)|oblong(148,236,180,226),11)
        if k=='ochre':stripe(a,(yy>180)&(yy<188),(166,128,66));vents(a,(xx%128>102)&(yy%128>23)&(yy%128<105))
        if k=='skirting':shutter(a,np.ones((N,N),bool),32)
        if k=='hazard':stripe(a,((xx+yy)//26)%2==0,(211,150,46))
        if k in ('foundry','basalt'):seam(a,-1,-1,256,256)
        save(('masonry/' if k=='basalt' else 'industrial/')+k,a,'bay-'+k+'.jpg',[src])
    for n,k in enumerate(('pressure','intake','warm-bypass','bridge','reactor','recovery','loading-lane','work-pad','service-lane','lift')):
        src=[d,d,w,d,w,g,d,d,w,d][n];tint=[(106,122,127),(111,112,103),(123,97,77),(100,115,118),(85,94,105),(120,118,107),(110,110,101),(117,128,128),(97,111,118),(114,107,93)][n]
        a=plate(src,tint,.95)
        seam(a,0,0,256 if n%3==0 else 128,128 if n%2==0 else 256)
        if k=='pressure':
            for r in (38,45,57):paint(a,ring(128,128,r),(51,61,64),.8)
        elif k in ('intake','bridge'):vents(a,((xx%64)>12)&((yy%128)>8))
        elif k=='warm-bypass':shutter(a,((xx%128)<38),12)
        elif k=='reactor':
            vents(a,(xx%128<18));stripe(a,(np.abs((xx%128)-25)<3),(194,142,54))
        elif k=='recovery':stripe(a,(yy>20)&(yy<27)&(xx%128<76),(181,184,158))
        elif k=='loading-lane':
            for dx in (35,114):stripe(a,(np.abs((xx+abs(yy%64-32))%256-dx)<4),(201,166,64))
        elif k=='work-pad':vents(a,((xx%128>20)&(xx%128<104)&(yy%128>34)&(yy%128<78)))
        elif k=='service-lane':stripe(a,(abs(xx-32)<7)|(abs(xx-51)<3),(45,118,146))
        else:
            for r in (63,69,101):paint(a,ring(128,128,r),(198,166,83),.73)
        save('andromeda-floor/'+k,a,'deck-'+k+'.jpg',[src])
    for n,k in enumerate(('edge','sill','rust','joint','trench','cargo')):
        src=w if k=='rust' else p;h=32 if k=='joint' else 64
        a=plate(src,[(110,118,117),(125,132,130),(124,91,67),(74,80,82),(65,82,84),(124,118,97)][n],.9)
        seam(a,0,0,64,h)
        if k=='trench':vents(a,(yy%h>12)&(yy%h<h-9))
        elif k=='sill':shutter(a,(yy%h>9)&(yy%h<h-9),10)
        elif k=='cargo':stripe(a,((xx+yy)%44<16)&(yy%h>14)&(yy%h<h-14),(186,147,51))
        else:
            for y in (5,9,h-7):paint(a,yy%h==y,(55,60,62),.82)
        save('andromeda-trim/'+k,a[:h],'rail-'+k+'.jpg',[src],('repeat','clamp'))
    for role,fixture,color in [(a,b,c) for a,b,c in (
        ('lights/strip-cyan','strip',(135,216,253)),('lights/strip-amber','strip',(255,178,77)),('lights/strip-magenta','strip',(245,98,195)),('lights/panel-cyan','array',(140,222,244)),
        ('andromeda-lamp/blue','shield',(116,196,243)),('andromeda-lamp/amber','shield',(255,172,78)),('andromeda-lamp/guide-blue','double',(121,210,249)),('andromeda-lamp/guide-amber','double',(254,186,87)),
        ('andromeda-lamp/gate','arcs',(152,207,249)),('andromeda-lamp/work','array',(243,237,204)),('andromeda-lamp/exit','exit',(133,239,164)))]:
        a=plate(p,(60,70,72),.6)
        H=64 if fixture=='strip' or fixture=='exit' else 128
        if fixture=='strip':mask=oblong(13,243,21,43)&(xx%36>3);seam(a,0,0,256,64)
        elif fixture=='array':mask=oblong(23,233,25,103)&(xx%22>6)&(yy%20>5)
        elif fixture=='shield':mask=oblong(52,204,33,96)&((xx+yy)%33>3)&((xx-yy)%66>3)
        elif fixture=='double':mask=(oblong(35,221,35,48)|oblong(35,221,79,92))&(xx%51>5)
        elif fixture=='arcs':mask=(np.abs(np.sqrt(((xx-128)*.64)**2+(yy-64)**2)-42)<5)&(abs(xx-128)>16)
        else:mask=oblong(27,229,19,45)&(np.abs(((xx+abs(yy-32))%40)-20)<7)
        a[mask]=np.minimum(250,np.array(color)*.69+57)
        lum=np.zeros_like(a);lum[mask]=np.array(color)
        name='fixture-'+role.split('/')[1]
        save(role,a[:H],name+'.jpg',[p],('clamp','clamp'))
        save(role+'-emit',lum[:H],name+'-emit.png',(),('clamp','clamp'))
    atlas=Image.new('RGBA',(512,512));cell=Image.fromarray(np.uint8(plate(p,(99,112,115),.9))).convert('RGBA')
    for n in range(4):
        b=cell.copy();draw=ImageDraw.Draw(b)
        if n<2:
            for y in range(6,250,15 if n==0 else 26):
                for x in range(6,244,23 if n==0 else 15):
                    draw.rounded_rectangle((x,y,x+(14 if n==0 else 7),y+(6 if n==0 else 17)),2,fill=(0,0,0,0))
        else:
            b=Image.open(out/('bay-oxide.jpg' if n==2 else 'bay-grate.jpg')).convert('RGBA')
        atlas.paste(b,((n%2)*256,(n//2)*256))
    save('industrial/service-panels',atlas,'service-panels.png',[p,w,d],('clamp','clamp'),True)
    sys.path.insert(0,str(ROOT/'games/signal-breach/tools'))
    from cold_return_props import paint_atlas
    path=out/'prop-detail.png';paint_atlas(path)
    with Image.open(path) as a:save('industrial/prop-detail',a.copy(),'prop-detail.png',(),('clamp','clamp'))
    hang=dict(Deck='industrial/foundry',Bulkhead='industrial/oxide',Vent='industrial/grate',Hazard='industrial/hazard',Marking='andromeda-floor/loading-lane',Pad='andromeda-floor/lift',Light='lights/strip-cyan',LightAmber='lights/strip-amber',Ceramic='industrial/ceramic',Ochre='industrial/ochre',Trim='industrial/zinc',Pressure='andromeda-floor/pressure')
    add_clean_roles(reg, samplers)
    reg.update(hangar=hang,texelsPerMeter=64,samplers=samplers)
    write_json(out/'materials.json',reg);write_json(out/'provenance.json',{'version':1,'sources':sources,'generator':'tools/art/build_industrial_surfaces.py','outputs':files})
if __name__=='__main__':
    a=argparse.ArgumentParser(description=__doc__);a.add_argument('--sources',type=Path,required=True);a.add_argument('--building',type=Path,default=ROOT/'plugins/buildings/textures');a.add_argument('--out',type=Path,default=ROOT/'resources/industrial-surfaces');opt=a.parse_args();opt.out.mkdir(parents=True,exist_ok=True);author(opt.out,opt.sources,opt.building)
