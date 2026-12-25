"""Curved observation pressure decks authored as Q3 shell geometry.

Each radial bay is a closed convex pressure-hull brush section. Sloped
transparent panes are real solid collision brushes. Smooth quadratic patches
are the inner hull finish, rolled sill/soffit and rail, backed by those brushes;
we do not ask the render-only patch mesh to serve as player/camera collision.
The shared renderer sees ordinary exterior space through the actual openings.
"""
from dataclasses import dataclass
from math import cos,sin,pi,sqrt

FRAME='industrial/zinc'
GASKET='industrial/oxide'
LOCK='andromeda-trim/edge'
SERVICE='andromeda-floor/service-lane'
PRESSURE='andromeda-floor/pressure'
EDGE='andromeda-floor/bridge'
GUIDE='andromeda-lamp/guide-blue'


def convex(w,role,faces,*,detail=True,collision=False):
    """One convex brush, fitted planar texture coordinates on every face."""
    from build_interiors import scene_to_map
    def sub(a,b):return tuple(x-y for x,y in zip(a,b))
    def dot(a,b):return sum(x*y for x,y in zip(a,b))
    def unit(v):
        n=sqrt(dot(v,v));assert n>1e-8
        return tuple(x/n for x in v)
    def cross(a,b):return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
    def chart(face):
        vertices=[scene_to_map(p) for p in face]
        if max(p[2] for p in vertices)-min(p[2] for p in vertices)<1e-8:
            return [[*p,p[0]/4,p[1]/4]for p in vertices]
        u=unit(sub(vertices[1],vertices[0]));normal=unit(cross(u,sub(vertices[2],vertices[0])));v=cross(normal,u)
        return [[*p,dot(p,u)/4,dot(p,v)/4]for p in vertices]
    solid={'material':role,'detail':detail,'faces':[chart(f) for f in faces]}
    if collision:solid['collisionOnly']=True
    w.solids.append(solid)


def extrude(w,role,bottom,top,*,detail=True,collision=False):
    assert len(bottom)==len(top) and len(bottom)>=3
    convex(w,role,[bottom,top,*[[bottom[i],bottom[(i+1)%len(bottom)],top[(i+1)%len(top)],top[i]]for i in range(len(bottom))]],detail=detail,collision=collision)


@dataclass(frozen=True)
class ObservationDeck:
    west:float
    cx:float
    cz:float
    radius:float
    floor:float
    ceiling:float
    sill:float
    head:float
    bays:int=12
    taper:float=.48
    thickness:float=.36

    @property
    def south(self):return self.cz-self.radius
    @property
    def north(self):return self.cz+self.radius
    @property
    def outer_edge(self):return self.cx+self.radius+self.thickness
    @property
    def angles(self):return tuple(-pi/2+i*pi/self.bays for i in range(self.bays+1))

    def radius_at(self,y):return self.radius-self.taper*(y-self.floor)/(self.ceiling-self.floor)
    def point(self,a,y,r):return (self.cx+r*cos(a),y,self.cz+r*sin(a))

    def section(self,w,role,a,b,y0,y1,inside=0.,outside=None,*,detail=True,collision=False):
        outside=self.thickness if outside is None else outside
        def ring(y):
            r=self.radius_at(y)
            return [self.point(a,y,r+inside),self.point(a,y,r+outside),self.point(b,y,r+outside),self.point(b,y,r+inside)]
        extrude(w,role,ring(y0),ring(y1),detail=detail,collision=collision)

    def flat_sector(self,w,role,a,b,y0,y1,inner,outer):
        def ring(y):
            return [(self.cx,y,self.cz),self.point(a,y,outer),self.point(b,y,outer)] if inner==0 else [self.point(a,y,inner),self.point(a,y,outer),self.point(b,y,outer),self.point(b,y,inner)]
        extrude(w,role,ring(y0),ring(y1),detail=False)

    def flat_half_disk(self,w,role,y0,y1,radius):
        def arc(y):return [self.point(a,y,radius) for a in self.angles]
        # The whole semicircle with its closing chord is convex. Use a single
        # floor/ceiling brush, not twelve hidden internal radial subdivisions.
        extrude(w,role,arc(y0),arc(y1),detail=False)

    def curved_skin(self,w,role,profile):
        """Smooth quadratic patchDef2 along the rounded actual hull.

        The middle control point is at the tangent intersection, not simply
        on the circle. Endpoints share their tangents with the next segment.
        Profiles are specified from low to high; rows are reversed so the
        interior-facing patch normals point into the occupied room. Every
        curve lies just inside its supporting faceted pressure brush.
        """
        from build_interiors import scene_to_map
        controls=[]
        angles=self.angles
        for y,offset in reversed(profile):
            r=self.radius_at(y)+offset
            row=[]
            for i,a in enumerate(angles):
                if i:
                    prev=angles[i-1];mid=(a+prev)/2
                    m=scene_to_map(self.point(mid,y,r/cos((a-prev)/2)))
                    row.append([*m,self.radius*(mid+pi/2)/4,y/4])
                p=scene_to_map(self.point(a,y,r));row.append([*p,self.radius*(a+pi/2)/4,y/4])
            controls.append(row)
        w.patches.append({'material':role,'points':controls})

    def build(self,w,wall,ceiling,*,doors,floor_role=PRESSURE,dress_access=False):
        assert self.bays%2==0 and self.bays>=8 and self.bays<=14
        assert self.floor+.6<self.sill<self.head<self.ceiling-.5
        assert self.radius>=4 and self.taper<self.radius*.2
        # Rectangular access vestibule: same door, same level, same walls
        # where it actually meets the neighbouring station interiors.
        split=min(self.west+2.7,self.cx-.4)
        w.box(SERVICE,(self.west,self.floor-.4,self.south),(split,self.floor,self.north),detail=False)
        w.box(floor_role,(split,self.floor-.4,self.south),(self.cx,self.floor,self.north),detail=False)
        w.box(ceiling,(self.west,self.ceiling,self.south),(self.cx,self.ceiling+.4,self.north),detail=False)
        if set(doors)-{"west","south","north"}:
            raise ValueError(f"Personnel openings must be on the connected straight pressure walls: {doors}")
        w.wall_x(self.west,self.south,self.north,self.floor,self.ceiling,wall,doors.get("west",()))
        w.wall_z(self.south,self.west,self.cx,self.floor,self.ceiling,wall,doors.get("south",()))
        w.wall_z(self.north,self.west,self.cx,self.floor,self.ceiling,wall,doors.get("north",()))
        if dress_access:
            # Keep the existing rectangular access area's functional ceiling
            # fixtures/ribs. Never extend its individual corner posts or
            # straight beams into the curved exterior hull or the glass.
            w.dress_room((self.west,self.floor,self.south),(self.cx,self.ceiling,self.north),corner_posts="west")
        # True convex wedge floor sectors, with a continuous radial walkway
        # band and a flush, narrow seam trim. No duplicate floor layer.
        angles=self.angles;R=self.radius;thick=self.thickness
        self.flat_half_disk(w,floor_role,self.floor-.4,self.floor,R-1.10)
        self.flat_half_disk(w,ceiling,self.ceiling,self.ceiling+.4,self.radius_at(self.ceiling)+thick)
        for i,(a,b) in enumerate(zip(angles,angles[1:])):
            self.flat_sector(w,EDGE,a,b,self.floor-.4,self.floor,R-1.10,R-.98)
            self.flat_sector(w,SERVICE,a,b,self.floor-.4,self.floor,R-.98,R+thick)
            # Terminal cheek panels close the junction between arc and its
            # ordinary station walls. All other bays have real clear panes.
            if i in (0,self.bays-1):
                self.section(w,wall,a,b,self.floor,self.ceiling,detail=False)
            else:
                self.section(w,wall,a,b,self.floor,self.sill,detail=False)
                self.section(w,wall,a,b,self.head,self.ceiling,detail=False)
                # Solid no-draw pancake, following the same sloped chord as
                # its retaining bulkhead. It is not a player-only clip or
                # an unsealed render hole. The ends meet the solid ribs.
                self.section(w,wall,a,b,self.sill-.018,self.head+.018,.11,.25,detail=False,collision=True)
                self.section(w,FRAME,a,b,self.sill-.13,self.sill+.07,-.15,.42)
                self.section(w,FRAME,a,b,self.head-.09,self.head+.08,-.13,.42)
                self.section(w,GASKET,a,b,self.sill+.045,self.sill+.13,-.04,.21)
                self.section(w,GASKET,a,b,self.head-.145,self.head-.07,-.04,.21)
            # The structural bay posts and removable window-mullion caps
            # are real swept sections; angular width measured in metres.
            inset=.105/R
            for u,v in ((a,a+inset),(b-inset,b)):
                self.section(w,FRAME,u,v,self.sill-.12,self.head+.10,-.13,.41)
            # Small recessed practical on alternate headers, lit by the
            # existing station's emissive-material settings.
            if 0<i<self.bays-1 and i%2:
                mid=(a+b)/2
                self.section(w,GUIDE,mid-.032,mid+.032,self.head+.46,self.head+.56,-.11,-.04)
        # Visible smooth finish. The loader already evaluates every quadratic
        # span into an 8x8 indexed surface with its real baked lightmap.
        # The true circle lies slightly outside a straight chord, so apply
        # a small inward cover past the chord sag of this angular division.
        cover=R*(1-cos(pi/(2*self.bays)))+.022
        self.curved_skin(w,wall,((self.floor,-cover),(self.floor+.36,-cover),(self.sill-.15,-cover)))
        self.curved_skin(w,wall,((self.head+.10,-cover),(self.head+.5,-cover),(self.ceiling,-cover)))
        self.curved_skin(w,FRAME,((self.sill-.15,-.13),(self.sill-.04,-.30),(self.sill+.065,-.145)))
        self.curved_skin(w,FRAME,((self.head-.075,-.12),(self.head+.03,-.28),(self.head+.115,-.13)))
        self.curved_skin(w,FRAME,((self.ceiling-.34,-.085),(self.ceiling-.05,-.28),(self.ceiling,-.48)))


HELIX_DECK=ObservationDeck(8,17.2,18,6,0,4.6,.94,3.38)

CINDER_DECK=ObservationDeck(8,15.3,16,6,0,4.8,1.12,3.25,bays=10,taper=.38)

# Drift's elevated departure hall occupies the outer side of the original
# crew lounge. The straight south entry shares the old raised floor and
# its exact clear door, while the west cargo/exchange wall stays opaque.
# The arc starts beyond the attached southern hall: actual optical rays
# must clear the prior hall's outer hull, not look into the adjoining room.
DRIFT_DECK=ObservationDeck(18,30.3,68,8,1.2,6.4,2.22,4.85,bays=14,taper=.48)

def dress_departure_arc(w,deck):
    """Three compact shielded passenger roof lenses, mounted on the arc roof.

    Only the real local luminous faces are added; the original direct/fill
    parameters and other rooms remain unchanged. The arc's new radial
    circulation has actual light pools rather than an unlit black silhouette.
    """
    # The fixtures are wholly inside the actual convex roof, including the
    # two outer corners of their steel enclosure. No independent light
    # entity and no rail/circulation clearance change.
    for dx,dz in ((3.05,-3.9),(5.15,0),(3.05,3.9)):
        cx,cz=deck.cx+dx,deck.cz+dz
        y=deck.ceiling
        w.recess((cx-1.10,y-.34,cz-.40),(cx+1.10,y,cz+.40),material=FRAME)
        w.lamp((cx-.93,y-.31,cz-.25),(cx+.93,y-.10,cz+.25),
               "andromeda-lamp/work")
