"""Small-house architectural vocabulary shared by authored district rows."""
from dataclasses import dataclass
import struct

from city.buildings.architecture import Style
from city.buildings.doors import Door

# Numeric codes are LCBuildingUse; old survey uses and old VBP6 records are unchanged.
@dataclass(frozen=True)
class House:
    code: int
    style: Style
    doors: tuple
    roof: str
    porch_width: float
    porch_depth: float
    post: float  # square half-width; zero is a cantilevered door hood

HOUSES = {
    'villa': House(9, Style.VILLA, (Door.IRONWORK,Door.LATTICE,Door.OCHRE), 'tile', 12.6, 2.8, .23),
    'bungalow': House(10, Style.STUCCO, (Door.BLUE,Door.PANEL,Door.TEAL), 'slate', 5.2, 1.90, .10),
    'cottage': House(11, Style.HISTORIC, (Door.WHITE,Door.PAINTED,Door.OAK), 'slate', 3.2, 1.35, .08),
    'shack': House(12, Style.WEATHERED, (Door.Z_BRACE,Door.PANEL,Door.PATINA), 'metal', 2.4, .85, 0),
}

def house(tags):
    # A generic survey tagged 'bungalow' needn't define residential porch records;
    # only authored addresses opt in. Never infer social status from an OSM tag.
    return HOUSES.get(tags.get('building')) if tags.get('authored_address') else None

@dataclass(frozen=True)
class Porch:
    left: float
    right: float
    depth: float
    soffit: float
    post: float
    rise: float
    supports: tuple

    def pack(self):
        return (struct.pack('<6fB',self.left,self.right,self.depth,self.soffit,self.post,self.rise,len(self.supports))
                +b''.join(struct.pack('<ff',*p) for p in self.supports))

def sheltered_door(plan,home,ground,footprints,add_solid):
    """Fit the porch to *this door*, outside the hull, clear of other lots and the road."""
    if len(plan.entrances)!=1 or plan.recess or plan.door_tags.get(plan.entrance,{}).get('entrance')!='main':
        return None
    x = plan.entrance
    width = min(plan.width-.30,home.porch_width*(.84+(plan.seed%27)/100))
    if home.code==9:
        width=min(width,plan.width*.83)
    if width<(1.9 if home.post==0 else 2.1):
        return None
    left = max(.15,min(x-width/2,plan.width-.15-width))
    right = left+width
    if not left+.48<=x<=right-.48:
        return None  # A hood that misses the actual threshold is not an entrance.
    possible_post = home.post if min(x-left,right-x)>=1.06+2*home.post else 0
    for depth in dict.fromkeys((home.porch_depth,home.porch_depth*.64,min(home.porch_depth,1.05))):
        post = possible_post
        yard = plan.rectangle(left,right,-depth,-.12)
        if ground.roads.query(yard,predicate='intersects').size or footprints.query(yard,predicate='intersects').size:
            continue
        z=-depth+.14+post
        outer=(left+.14+post,right-.14-post)
        supports=[]
        if post:
            # Villas have a deep three-bay loggia; omit optional interior piers
            # that intersect a door approach. Never silently block a sidewalk.
            span=outer[1]-outer[0]
            divisions=3 if home.code==9 and span>=5.8 else 1
            for i in range(divisions+1):
                cx=outer[0]+span*i/divisions
                pillar=plan.rectangle(cx-post,cx+post,z-post,z+post)
                blocked=bool(ground.walks.query(pillar,predicate='intersects').size)
                if i not in (0,divisions):
                    if blocked or abs(cx-x)<1.02+post:
                        continue
                elif blocked:
                    supports=[];post=0;break
                supports.append((cx,ground.height(plan.point(cx,z),False)))
        if not post and depth>1.06:
            continue
        ground_top=max(ground.height(plan.point(cx,z),False) for cx in (*outer,x))
        grand=home.code==9 and post and depth>1.06
        soffit=max(plan.street+(2.91 if grand else 2.52),ground_top+(2.88 if grand else 2.36))
        if soffit+.14>plan.street+plan.storey:
            continue
        rise=min(.47 if home.code in (10,11) else .28,plan.street+plan.storey-soffit-.10)
        for cx,height in supports:
            pillar=plan.rectangle(cx-post,cx+post,z-post,z+post)
            add_solid(pillar,height-.18,soffit)
        add_solid(plan.rectangle(left,right,-depth,0),soffit,soffit+.10)
        return Porch(left,right,depth,soffit,post,rise,tuple(supports))
    return None

def house_roof_height(use,shape):
    """Domestic ridges depend on the *short* footprint span rather than story count."""
    if use not in HOUSES:
        return 2.4
    from math import dist
    coords=list(shape.minimum_rotated_rectangle.exterior.coords)
    width=min(dist(a,b) for a,b in zip(coords,coords[1:]))
    pitch={'villa':.34,'bungalow':.42,'cottage':.57,'shack':.23}[use]
    return round(min(3.2,max(.65,width*pitch/2)),2)
