"""Original Perihelion surface roles; no external/reference pixels required.

Each original panel is drawn from authored manufacturing features and a
pinned, already credited FlightSim/CC0 metal grain. Existing industrial
assets and their role/provenance values remain untouched. Re-run to reproduce
only these new role entries; the shared registry serves both Q3 and runtime.
"""
from pathlib import Path
import hashlib,json,math,random
from PIL import Image,ImageDraw,ImageFilter,ImageOps

ROOT=Path(__file__).resolve().parents[3]
LIB=ROOT/'resources/industrial-surfaces'
OUTPUT=ROOT/'games/signal-breach/environment/perihelion-relay/surfaces'
GENERATOR='games/signal-breach/tools/build_orbital_surfaces.py'
GRAIN='bay-foundry.jpg'
SOURCE_SHA='b50388a76a2ea88e477c603745bab1297f6d931ab0215349b06209de6c50c4af'


def digest(path): return hashlib.sha256(path.read_bytes()).hexdigest()


def tone(c,d):return tuple(max(0,min(255,i+d))for i in c)


def fastener(d,x,y,color):
    d.ellipse((x-3,y-3,x+3,y+3),fill=tone(color,-46))
    d.ellipse((x-2,y-2,x+2,y+2),fill=tone(color,-7))
    d.arc((x-2,y-2,x+2,y+2),187,340,fill=tone(color,40))
    d.line((x-1,y,x+1,y),fill=tone(color,-36))


def tread(d,x,y,slope,color):
    """Original common raised slip-resistance stamp: chamfered lozenge.

    This is generated geometry-like tooling, never a bitmap sample of a
    reference texture. Staggered placement follows this specific panel.
    """
    a,b=6,2.2;t=(math.cos(slope),math.sin(slope));n=(-t[1],t[0])
    def poly(du,dv):
        pts=[]
        for u,v in ((-a+b,-b),(a-b,-b),(a,0),(a-b,b),(-a+b,b),(-a,0)):
            pts.append((round(x+(u+du)*t[0]+(v+dv)*n[0]),round(y+(u+du)*t[1]+(v+dv)*n[1])))
        return pts
    d.polygon(poly(.5,1.3),fill=tone(color,-33))
    d.polygon(poly(0,0),fill=tone(color,9))
    d.line((round(x-a*.53*t[0]-b*.6*n[0]),round(y-a*.53*t[1]-b*.6*n[1]),round(x+a*.53*t[0]-b*.6*n[0]),round(y+a*.53*t[1]-b*.6*n[1])),fill=tone(color,36))


def plate(im,rect,color,*,ribbed=False,bolted=True,vents=False):
    """Recessed plates with bevel, gasket and genuine scale fasteners."""
    d=ImageDraw.Draw(im);x,y,X,Y=rect
    d.rectangle((x,y,X,Y),fill=tone(color,-31))
    d.rectangle((x+1,y+1,X-1,Y-1),fill=tone(color,-13))
    d.line((x+2,y+1,X-2,y+1),fill=tone(color,24),width=2)
    d.line((x+1,y+2,x+1,Y-2),fill=tone(color,16))
    d.line((x+2,Y-1,X-2,Y-1),fill=tone(color,-30),width=2)
    d.rectangle((x+4,y+4,X-2,Y-2),fill=tone(color,-16))
    chamfer=5 if X-x>60 and Y-y>60 else 3
    d.polygon(((x+5+chamfer,y+5),(X-5-chamfer,y+5),(X-5,y+5+chamfer),(X-5,Y-5-chamfer),(X-5-chamfer,Y-5),(x+5+chamfer,Y-5),(x+5,Y-5-chamfer),(x+5,y+5+chamfer)),fill=color)
    if ribbed:
        for n,yy in enumerate(range(y+17,Y-13,15)):
            for k,xx in enumerate(range(x+16+(n%2)*8,X-13,17)):
                tread(d,xx,yy,math.pi*(.26 if (n+k)%2 else -.26),color)
    if vents:
        # Bounded physical ventilation grille inset. Dark opening, stamped
        # lip, alternating row positions and occasional solid reinforcement.
        for n,yy in enumerate(range(y+15,Y-10,9)):
            if n>0 and n%7==0:
                d.line((x+12,yy,X-12,yy),fill=tone(color,15),width=2);continue
            for xx in range(x+14+(n%2)*4,X-10,9):
                d.ellipse((xx-2,yy-2,xx+2,yy+2),fill=tone(color,-54))
                d.arc((xx-2,yy-2,xx+2,yy+2),5,170,fill=tone(color,26))
    if bolted:
        for xx in (x+10,X-10):
            for yy in (y+10,Y-10):fastener(d,xx,yy,color)
    # Distinct keyed fastening slats on medium and large smooth plates.
    # Keep one working access recess, not decorative full-panel logo marks.
    if not ribbed and not vents and X-x>104 and Y-y>80:
        l,r=(x+X)//2-15,(x+X)//2+15
        d.rounded_rectangle((l,y+9,r,y+16),radius=2,fill=tone(color,-29))
        d.line((l+3,y+16,r-3,y+16),fill=tone(color,24))
        d.line((l+5,y+14,r-5,y+14),fill=tone(color,-8),width=2)


def detail(im,source):
    # Verified original CC0 grain + deterministic manufactured wear (no external
    # pixels). Multi-scale variation follows the material across the bevel,
    # with a broad directional scuff field and fine paint pitting.
    g=ImageOps.grayscale(source).resize(im.size,Image.Resampling.BICUBIC)
    texture=list(g.getdata());mean=sum(texture)/len(texture)
    rng=random.Random(9261+im.width*313+im.height*17)
    coarse=Image.new('L',(16,16));coarse.putdata([rng.randrange(70,187)for _ in range(256)])
    coarse=coarse.resize(im.size,Image.Resampling.BICUBIC).filter(ImageFilter.GaussianBlur(2))
    scuff=Image.new('L',im.size,128);d=ImageDraw.Draw(scuff)
    for _ in range(im.width//2):
        x,y=rng.randrange(im.width),rng.randrange(im.height);l=rng.randrange(5,27)
        d.line((x,y,x+l,y+rng.randrange(-3,4)),fill=rng.randrange(106,151),width=1)
    broad=list(coarse.getdata());wear=list(scuff.getdata());pixels=[]
    for native,scratch,field,rgb in zip(texture,wear,broad,im.getdata()):
        shift=round((native-mean)*1.24+(field-128)*.15+(scratch-128)*.33+rng.randrange(-3,4))
        pixels.append(tuple(max(0,min(255,c+shift))for c in rgb))
    im.putdata(pixels);return im


def floor(source,kind):
    # At the engine's existing 64 texels/metre, this chart is four metres
    # square. The main panel footprint is ~2m rather than a 4m logo stamp.
    palette={'pressure':(121,132,137),'loading':(103,108,109),
             'intake':(99,113,117),'work':(100,115,117),
             'service':(101,119,124),'thermal':(128,111,91),
             'bridge':(90,106,112),'reactor':(109,120,124),
             'recovery':(133,138,130),'lock':(130,131,117)}
    base=palette[kind];im=Image.new('RGB',(256,256),tone(base,-32));d=ImageDraw.Draw(im)
    if kind=='pressure':
        # Offset longitudinal panel joints instead of circular decorations.
        for x,y,X,Y,k in ((2,2,125,126,0),(130,2,253,126,-4),(2,131,62,253,5),(67,131,193,253,-2),(198,131,253,253,5)):
            plate(im,(x,y,X,Y),tone(base,k))
    elif kind=='loading':
        for y in (2,130):
            plate(im,(2,y,253,y+123),tone(base,2 if y==2 else -3),ribbed=True)
        # Recessed narrow seam, not a repeatedly painted yellow warning.
        d.line((0,127,255,127),fill=tone(base,-36),width=3)
    elif kind in ('intake','work','service'):
        # Keep most walking deck solid; inspection access and ventilation
        # are paired dedicated strips/panels, not a wall of perforations.
        if kind=='intake':
            plate(im,(2,2,93,253),tone(base,-13),vents=True)
            plate(im,(99,2,253,125),tone(base,6));plate(im,(99,130,253,253),base)
        elif kind=='work':
            for x in (2,130):
                plate(im,(x,2,x+123,189),tone(base,4 if x==2 else -4))
                plate(im,(x,195,x+123,253),tone(base,-14),vents=True)
        else:
            plate(im,(2,2,48,253),tone(base,-14),vents=True)
            plate(im,(54,2,253,125),tone(base,4));plate(im,(54,130,253,253),base)
    elif kind=='thermal':
        for x in (2,130):
            for y in (2,130):plate(im,(x,y,x+123,y+123),tone(base,3 if x==y else -5),ribbed=True)
    elif kind=='bridge':
        for x in (2,130):
            for y in (2,130):
                plate(im,(x,y,x+123,y+123),tone(base,3 if x==y else -2),ribbed=True)
    elif kind=='reactor':
        for x in (2,130):
            plate(im,(x,2,x+123,253),tone(base,3 if x==2 else -2));
            d.line((x+17,18,x+17,237),fill=tone(base,-18),width=2)
            d.line((x+19,18,x+19,237),fill=tone(base,11))
    elif kind=='recovery':
        plate(im,(2,2,253,93),tone(base,4));plate(im,(2,99,125,253),base);plate(im,(130,99,253,253),tone(base,-5))
    elif kind=='lock':
        # Only the single physically designated recovery lock uses this
        # fitted two-metre pad. No motif tiled across the entire level.
        plate(im,(2,2,253,253),base)
        d.rectangle((18,18,237,237),outline=(169,159,99),width=4)
        for x,y,s,t in ((24,24,1,1),(231,24,-1,1),(24,231,1,-1),(231,231,-1,-1)):
            d.line((x,y,x+s*34,y),fill=(191,180,118),width=5)
            d.line((x,y,x,y+t*34),fill=(191,180,118),width=5)
        for y in range(74,187,19):d.line((71,y,184,y),fill=tone(base,-13),width=2)
    else:raise ValueError(kind)
    return detail(im,source)


def trim(source,kind):
    # Original fixed-aspect channels use longitudinal X. Texture shape
    # and end seals read along actual strip tangent in Q3's baked UVs.
    size=(256,32 if kind=='joint' else 64)
    colors={'edge':(130,143,148),'sill':(111,124,130),'joint':(78,94,103),
            'rust':(138,118,92),'trench':(81,103,109),'cargo':(145,135,90)}
    base=colors[kind];W,H=size
    im=Image.new('RGB',size,tone(base,-36));d=ImageDraw.Draw(im)
    for y,k in ((1,30),(3,7),(5,-24),(H-7,-31),(H-5,-16),(H-2,14)):
        d.line((0,y,W-1,y),fill=tone(base,k),width=2)
    d.rectangle((0,7,W-1,H-9),fill=base)
    d.line((0,7,W-1,7),fill=tone(base,27));d.line((0,H-9,W-1,H-9),fill=tone(base,-32))
    if kind in ('trench','sill'):
        for y in range(11,H-10,11):
            if kind=='sill':d.line((0,y,255,y),fill=tone(base,-31),width=3);d.line((0,y+3,255,y+3),fill=tone(base,20))
            else:
                for x in range(5,255,17):
                    d.rounded_rectangle((x,y,x+11,y+4),1,fill=tone(base,-49));d.line((x+1,y+5,x+10,y+5),fill=tone(base,22))
    elif kind=='cargo':
        # A true hazard insert only where meaningful; no full-floor zigzags.
        for x in range(-48,288,48):d.polygon(((x,8),(x+18,8),(x-22,H-9),(x-40,H-9)),fill=(203,176,77))
    else:
        for x in (32,96,160,224):
            half=13 if kind=='edge'else 9
            y=H//2;d.rounded_rectangle((x-half,y-7,x+half,y+7),radius=3,fill=tone(base,-18))
            d.line((x-half+3,y-6,x+half-3,y-6),fill=tone(base,23))
            d.line((x-half+3,y+7,x+half-3,y+7),fill=tone(base,-25))
            fastener(d,x,y,base)
        for x in (0,128,255):d.line((x,7,x,H-9),fill=tone(base,-39),width=2)
        if kind=='edge':d.line((0,H//2,255,H//2),fill=tone(base,-14),width=2)
        if kind=='rust':d.line((0,H//2,255,H//2),fill=tone(base,24),width=2)
    return detail(im,source)


FLOORS=('pressure','loading','intake','work','service','thermal','bridge','reactor','recovery','lock')
TRIMS=('edge','sill','joint','rust','trench','cargo')


def build(lib=LIB,out=OUTPUT):
    path=lib/GRAIN
    registry=json.loads((lib/'materials.json').read_text());provenance=json.loads((lib/'provenance.json').read_text())
    input_sha=digest(path);original=provenance['outputs'][GRAIN];source=provenance['sources']['DiamondPlate008A']
    if original['role']!='industrial/foundry' or original['sha256']!=input_sha or original['sources']!=['DiamondPlate008A'] or source['license']!='CC0-1.0' or source['sha256']!=SOURCE_SHA:
        raise ValueError('Original credited CC0 metal grain digest/provenance changed')
    out.mkdir(parents=True,exist_ok=True)
    local={'schema':1,'baseProfile':'cc0','samplers':{}};record={'version':1,'generator':GENERATOR,'outputs':{},'sources':{'DiamondPlate008A':source}}
    with Image.open(path)as source:
        for namespace,roles,make in (('floor',FLOORS,floor),('trim',TRIMS,trim)):
            for name in roles:
                role=f'{namespace}/orbital-{name}';filename=f'orbital-{namespace}-{name}.jpg';destination=out/filename
                if role in registry:raise ValueError('Original level overlay may not replace a shared role')
                im=make(source,name);im.save(destination,quality=88,subsampling=0,optimize=True)
                local[role]=filename
                local['samplers'][role]=['repeat','repeat'if namespace=='floor'else'clamp']
                record['outputs'][filename]={'alphaTest':False,'authorship':'Original Perihelion manufactured layout from pinned credited FlightSim CC0 substrate','generator':GENERATOR,'role':role,'sha256':digest(destination),'size':list(im.size),'sources':['DiamondPlate008A'],'sourceAssets':{GRAIN:input_sha}}
    (out/'materials.json').write_text(json.dumps(local,indent=2,sort_keys=True)+'\n')
    (out/'provenance.json').write_text(json.dumps(record,indent=2,sort_keys=True)+'\n')


if __name__=='__main__':build()
