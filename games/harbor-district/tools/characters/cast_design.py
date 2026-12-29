"""Harbor civilian wardrobe recipes: shared rig, individual authored proportions.

All shape controls operate in the fitting-room's centimetre, Z-up frame.
A single continuous deformation is applied before UV splitting, so neighboring
skin and garment edges move together and retain their original bind weights.
"""
from dataclasses import dataclass
from pathlib import Path
from math import copysign

FACE_ART = Path(__file__).with_name('women-face-atlas.jpg')
TOP_ART = Path(__file__).with_name('women-top-atlas.jpg')

@dataclass(frozen=True)
class Woman:
    cell: int
    skin: int
    # Body profile: chest, waist and hip girth displacements (cm per side),
    # lower trunk depth, jaw taper, crown volume. Individually measured
    # around the same 188 cm garment cage; rig pivot positions stay shared.
    chest: float
    waist: float
    hip: float
    belly: float
    jaw: float
    hair: float
    features: tuple[float,float,float]

# Feature registration measured in the original generated 1774×887 atlas.
# Pupil center, nostril base, lip center within each 887×443.5px cell.
WOMEN = {
    'woman': Woman(0, 7, 2.4, -1.7, 2.5, -.8, .09, 1.2, (.438,.645,.794)),
    'vera': Woman(1, 13, 2.9, -1.8, 2.7, .2, .07, .45, (.433,.637,.799)),
    'ruth': Woman(2, 15, 2.2, -.8, 2.2, 1.5, .08, .9, (.410,.616,.794)),
    'mara': Woman(3, 10, 3.0, -1.8, 3.0, -.2, .09, .6, (.420,.628,.782)),
}

# Appearance keys retain all existing story/save roles and extend the ambient cast.
# Number is our original wardrobe texture/design reference. Female head art
# is sampled from FACE_ART, not from the masculine design in that slot.
CAST = dict(player=9, street=3, local=8, woman=12, hoodie=6,
            cruz=4, drew=7, hank=14, vera=10, rico=16, mara=5, ruth=11)
BASE_LOOKS = {'otis': 'hoodie', 'inez': 'woman'}
for look, base in BASE_LOOKS.items():
    CAST[look] = CAST[base]
HEIGHTS=dict(player=1.79,street=1.83,local=1.74,woman=1.67,hoodie=1.82,
             cruz=1.82,drew=1.82,hank=1.84,vera=1.74,rico=1.79,mara=1.70,ruth=1.60,otis=1.79,inez=1.71)

def manifest():
    return [dict(key=key,height=HEIGHTS[key],motion='female' if BASE_LOOKS.get(key,key) in WOMEN else 'male') for key in CAST]
# The player and named mission people stay on their original proportions
# to preserve the cleared door/seat/punch contact measurements.
PROFILES = {
    'player':('standard',0), 'street':('standard',0), 'local':('standard',0),
    'hoodie':('heavy',.3), 'cruz':('athletic',.6), 'drew':('skinny',-.8),
    'hank':('stocky',.3), 'rico':('lean',.2),
    'woman':('lean',-1.1), 'vera':('standard',-1.0),
    'mara':('lean',-1.25), 'ruth':('round',-1.15),
}
# Different age/face shapes, original outfit and selected ImageGen cloth
# cells, and a crown suited to each texture. Shoe style follows top type.
FEMALE_LOOKS = {
    'woman':('tee',1,2,3,'skull'),          # fitted orange/casual top
    'vera':('shirt',1,6,7,'skull'),         # tailored light office outfit
    'mara':('short-shirt',1,10,5,'skull'), # summer shirt and shorts
    'ruth':('crew',1,9,4,'skull'),         # older comfortable knit + trousers
}


def smooth(x,a,b):
    t=min(1.,max(0.,(x-a)/(b-a)))
    return t*t*(3-2*t)


def band(x,a,b,c,d):
    return smooth(x,a,b)*(1-smooth(x,c,d))


def feminine(point, design):
    x,y,z = point
    w = abs(x)
    side = copysign(1.,x)
    # Subtle structural changes, not a rescaled male mesh: the pelvis is
    # fuller, shoulders/neck narrower, waist and front chest independently
    # fitted. Preserve ankle/sole/joint reach and the thin elbow/wrist seam.
    torso = 1-smooth(w,18+4*(1-smooth(z,105,145)),28)
    hips = band(z,77,91,99,116)
    waist = band(z,99,113,119,135)
    upper = band(z,115,134,141,157)
    delt = band(z,139,149,152,162)
    collar = band(z,144,154,158,165)*(1-smooth(w,6,12))
    thighs = band(z,45,68,77,92)
    medial = smooth(w,1,7)
    dx = (design.hip*hips + design.waist*waist - .8*upper - 1.1*delt)*min(1,w/16)*torso
    dx += thighs*.65*medial - .4*collar*min(1,w/5)
    # Smooth front depth through the shirt to preserve a continuous fit;
    # rear keeps a slightly fuller seat. No separate rigid spheres/panels.
    front = smooth(-y,0,9)
    rear = smooth(y,1,7)
    breast = band(z,121,133,140,151)*(1-smooth(w,11,20))
    dy = torso*(-design.chest*breast*front + design.hip*.38*hips*rear
                - design.belly*waist*front + design.waist*.38*waist*rear)
    # The face is fitted to the same original mirrored head topology. The
    # collar ring stays anchored. Narrow the mandibular angle and soften
    # the supraorbital ridge; crown follows the selected haircut silhouette.
    chin = band(z,161.5,165,169,174)
    headFront = smooth(-y,2,8)
    jaw = design.jaw*chin*(.4+.6*headFront)
    cheek = band(z,169,172,174,177)*headFront
    brow = band(z,175,177,179,181)*headFront
    nose = band(z,169.5,172,174,175.5)*(1-smooth(w,1.3,3.8))*headFront
    crown = smooth(z,175,185)*(1-smooth(z,187.5,190))
    # Keep the top cap and earlobes part of one surface. Extra crown width
    # is modest; avoid a detached hair helmet or transparent fringe.
    neck=band(z,151,157,160,167)*(1-smooth(w,5,10))
    ear=band(z,167,169,175,179)*smooth(w,7.2,9)*(1-smooth(abs(y+.1),2.5,5))
    dx += -w*jaw + .20*cheek*min(1,w/5) + design.hair*.46*crown*min(1,w/5) - .11*w*neck - .8*ear
    dy -= .07*y*neck
    mouth = band(z,166,167.25,169.6,171.1)*(1-smooth(w,2.2,4.3))*headFront
    dx += .34*mouth*min(1,w/2.5)
    dy += .46*brow + .34*nose + .35*chin*headFront + .92*mouth + design.hair*.28*crown*rear
    dz = design.hair*.55*crown
    return x+side*dx, y+dy, z+dz


def face_uv(charts, design):
    """Use canonical original slot-1 UV, retarget facial landmarks only."""
    from wardrobe_face import register
    row,col=divmod(design.cell,2)
    output=[]
    for chart in charts:
        face=[]
        for u,v in chart:
            u,v=4*u,4*v # the source chart occupies canonical slot 1
            if max(p[1] for p in chart)*4<.16:
                # Separate crown cap uses an actual hair-only patch, not
                # the central forehead texels (which are visible skin).
                u,v=.20+.38*(u-.5),.008+.40*v
            else:
                # Source lip corners at .405/.595; the generated female
                # lip corners lie near .43/.57. Match the horizontal
                # landmarks too, taper the correction to the cheeks.
                offset=u-.5
                lip=band(v,.63,.70,.79,.87)*(1-smooth(abs(offset),.096,.20))
                u=.5+offset*(1-.28*lip)
                u,v=register((u,v),design.features)
            face.append(((col+u)/2,(row+v)/2))
        output.append(face)
    return output


def body_uv(charts, design):
    row,col=divmod(design.skin-1,4)
    return [[(u+col/4,v+row/4) for u,v in chart] for chart in charts]


def top_uv(charts, design):
    # The same 4×4 canonical source slots, reduced to this 2×2 painted
    # pair atlas. Top rows: woman/Vera. Bottom: Mara/Ruth.
    cell={0:0,1:1,2:3,3:2}[design.cell]
    row,col=divmod(cell,2)
    return [[(2*u+col/2,2*v+row/2) for u,v in chart] for chart in charts]


def hair_geometry(appearance, design):
    """Closed, low-poly hair additions with a real painted UV patch.

    One short bob uses a swept open-face shell with thickness; one compact
    high nape knot uses rings. They are separate sculpted volume, not an
    alpha portrait or an oversized head. Both move rigidly with Head.
    """
    from math import radians,cos,sin,pi
    faces=[]; charts=[]
    row,col=divmod(design.cell,2)
    def uv(u,v):
        # Sample only real hair in the upper outer area of this head atlas.
        return ((col+.045+.255*u)/2,(row+.010+.215*v)/2)
    def add(vertices, coordinates, reverse=False):
        p=tuple(vertices);c=list(coordinates)
        if reverse:p=p[::-1];c=c[::-1]
        faces.append((p,(255,255,255))); charts.append([uv(*t) for t in c])
    if appearance=='vera':
        # Cambered 4-ring bob: above the ear to just below the jaw, with
        # a forehead/front gap. Upper ring nests into the original crown.
        # The lower edge is subtly longer at temples and rises at nape.
        stations=((185.7,4.9,5.6,50),(181.2,8.35,8.8,53),
                  (175.4,9.25,10.05,61),(166.2,8.25,8.8,73))
        cols=10;rows=len(stations);outer=[];inner=[]
        for r,(z,rx,ry,angle) in enumerate(stations):
            o=[];ins=[]
            for i in range(cols):
                t=radians(angle+(360-2*angle)*i/(cols-1))
                lift=(1.25*(1-cos(t)) if r==rows-1 else 0)
                x=rx*sin(t);y=-1.1-ry*cos(t)
                o.append((x,y,z+lift))
                ins.append((.90*x,-1.1+.90*(y+1.1),z+lift+(0.18 if r==rows-1 else -.18)))
            outer.append(o);inner.append(ins)
        for r in range(rows-1):
            for c in range(cols-1):
                ids=((r+1,c),(r+1,c+1),(r,c+1),(r,c))
                tex=[(b/(cols-1),a/(rows-1)) for a,b in ids]
                add([outer[a][b] for a,b in ids],tex)
                add([inner[a][b] for a,b in ids],tex,True)
        for r in (0,rows-1):
            for i in range(cols-1):
                t=i/(cols-1);s=(i+1)/(cols-1)
                add([outer[r][i],outer[r][i+1],inner[r][i+1],inner[r][i]],[(t,r/(rows-1)),(s,r/(rows-1)),(s,r/(rows-1)),(t,r/(rows-1))],r==rows-1)
        for c in (0,cols-1):
            for r in range(rows-1):
                t=r/(rows-1);s=(r+1)/(rows-1);u=c/(cols-1)
                add([outer[r][c],outer[r+1][c],inner[r+1][c],inner[r][c]],[(u,t),(u,s),(u,s),(u,t)],c==cols-1)
    elif appearance=='mara':
        # A compact curly knot slightly posterior to the crown, attached
        # into the scalp rather than floating. Use a shallow oval bun.
        cx,cy,cz=0,8.4,181.8
        rx,ry,rz=3.65,3.8,3.45
        cols=10; rows=3; bands=[]
        for r in range(rows):
            theta=pi*(r+1)/(rows+1)
            bands.append([(cx+rx*sin(theta)*cos(2*pi*c/cols),cy+ry*sin(theta)*sin(2*pi*c/cols),cz+rz*cos(theta)) for c in range(cols)])
        top=(cx,cy,cz+rz);bottom=(cx,cy,cz-rz)
        for c in range(cols):
            d=(c+1)%cols;u=c/cols;v=(c+1)/cols
            add([top,bands[0][c],bands[0][d]],[(.5*(u+v),0),(u,.25),(v,.25)])
            for r in range(rows-1):
                add([bands[r][c],bands[r+1][c],bands[r+1][d],bands[r][d]],[(u,(r+1)/4),(u,(r+2)/4),(v,(r+2)/4),(v,(r+1)/4)])
            add([bands[-1][c],bottom,bands[-1][d]],[(u,.75),(.5*(u+v),1),(v,.75)])
    return faces,charts
