"""Curved observation pressure decks authored as Q3 shell geometry.

Each radial bay is a closed convex pressure-hull brush section. Sloped
transparent panes are real solid collision brushes. Smooth quadratic patches
are the inner hull finish, rolled sill/soffit and rail, backed by those brushes;
we do not ask the render-only patch mesh to serve as player/camera collision.
The shared renderer sees ordinary exterior space through the actual openings.
"""
from dataclasses import dataclass
from math import cos,sin,pi,sqrt,atan2,hypot

FRAME='industrial/zinc'
GASKET='industrial/oxide'
LOCK='andromeda-trim/edge'
SERVICE='andromeda-floor/service-lane'
PRESSURE='andromeda-floor/pressure'
EDGE='andromeda-floor/bridge'
GUIDE='andromeda-lamp/guide-blue'


def convex(w,role,faces,*,detail=True,collision=False,tile=4,fit=False,horizontal_uv=None):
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
        if max(p[2] for p in vertices)-min(p[2] for p in vertices)<1e-8 and not fit:
            return [[*p,*(horizontal_uv(p) if horizontal_uv else (p[0]/tile,p[1]/tile))]for p in vertices]
        u=unit(sub(vertices[1],vertices[0]));normal=unit(cross(u,sub(vertices[2],vertices[0])));v=cross(normal,u)
        if fit:
            coords=[(dot(p,u),dot(p,v))for p in vertices]
            us,vs=zip(*coords);u0,v0=min(us),min(vs);du,dv=max(us)-u0,max(vs)-v0
            return [[*p,(x-u0)/du,(y-v0)/dv]for p,(x,y) in zip(vertices,coords)]
        return [[*p,dot(p,u)/tile,dot(p,v)/tile]for p in vertices]
    solid={'material':role,'detail':detail,'faces':[chart(f) for f in faces]}
    if collision:solid['collisionOnly']=True
    w.solids.append(solid)


def extrude(w,role,bottom,top,*,detail=True,collision=False,tile=4,fit=False,horizontal_uv=None):
    assert len(bottom)==len(top) and len(bottom)>=3
    convex(w,role,[bottom,top,*[[bottom[i],bottom[(i+1)%len(bottom)],top[(i+1)%len(top)],top[i]]for i in range(len(bottom))]],detail=detail,collision=collision,tile=tile,fit=fit,horizontal_uv=horizontal_uv)


@dataclass(frozen=True)
class ObservationFinish:
    """Semantic materials and actual metre-based UV charts on one deck.

    Defaults are the existing pressure-deck kit. A distinct terminal can
    select richer service panels/real fitted trims without rewriting any
    collision, crew routes, dimensions or underlying pressure geometry.
    """
    access_floor:str=SERVICE
    ring_floor:str=SERVICE
    edge_floor:str=EDGE
    upper_wall:str|None=None
    terminal_wall:str|None=None
    sill_trim:str=FRAME
    header_trim:str=FRAME
    roof_trim:str=FRAME
    rib_material:str|None=None
    floor_tile:float=4
    section_tile:float=4
    upper_repeat:float=4
    trim_repeat:float=4
    fit_upper:bool=False
    fit_trim:bool=False
    fit_guides:bool=False
    radial_edge:bool=False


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

    def section(self,w,role,a,b,y0,y1,inside=0.,outside=None,*,detail=True,collision=False,tile=4,fit=False):
        outside=self.thickness if outside is None else outside
        def ring(y):
            r=self.radius_at(y)
            return [self.point(a,y,r+inside),self.point(a,y,r+outside),self.point(b,y,r+outside),self.point(b,y,r+inside)]
        extrude(w,role,ring(y0),ring(y1),detail=detail,collision=collision,tile=tile,fit=fit)

    def flat_sector(self,w,role,a,b,y0,y1,inner,outer,*,tile=4,radial_uv=False):
        def ring(y):
            return [(self.cx,y,self.cz),self.point(a,y,outer),self.point(b,y,outer)] if inner==0 else [self.point(a,y,inner),self.point(a,y,outer),self.point(b,y,outer),self.point(b,y,inner)]
        # A narrow radial trim is a physical strip. Its full texture width
        # follows that actual radial section, not a cropped world-wall UV.
        def chart(p):
            x,z=p[0]-self.cx,-p[1]-self.cz
            angle=atan2(z,x);r=hypot(x,z)
            return ((angle+pi/2)*(inner+outer)*.5/max(.01,(outer-inner)*4),(r-inner)/(outer-inner))
        extrude(w,role,ring(y0),ring(y1),detail=False,tile=tile,horizontal_uv=chart if radial_uv else None)

    def flat_half_disk(self,w,role,y0,y1,radius,*,tile=4):
        def arc(y):return [self.point(a,y,radius) for a in self.angles]
        # The whole semicircle with its closing chord is convex. Use a single
        # floor/ceiling brush, not twelve hidden internal radial subdivisions.
        extrude(w,role,arc(y0),arc(y1),detail=False,tile=tile)

    def curved_skin(self,w,role,profile,*,repeat=4,fit_v=False):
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
                    row.append([*m,self.radius*(mid+pi/2)/repeat,(y-profile[0][0])/(profile[-1][0]-profile[0][0]) if fit_v else y/4])
                p=scene_to_map(self.point(a,y,r));row.append([*p,self.radius*(a+pi/2)/repeat,(y-profile[0][0])/(profile[-1][0]-profile[0][0]) if fit_v else y/4])
            controls.append(row)
        w.patches.append({'material':role,'points':controls})

    def build(self,w,wall,ceiling,*,doors,floor_role=PRESSURE,dress_access=False,finish=None,exterior_geometry=False):
        assert self.bays%2==0 and self.bays>=8 and self.bays<=14
        assert self.floor+.6<self.sill<self.head<self.ceiling-.5
        assert self.radius>=4 and self.taper<self.radius*.2
        style=finish or ObservationFinish()
        upper=style.upper_wall or wall
        cheek=style.terminal_wall or wall
        # Rectangular access vestibule: same door, same level, same walls
        # where it actually meets the neighbouring station interiors.
        split=min(self.west+2.7,self.cx-.4)
        w.box(style.access_floor,(self.west,self.floor-.4,self.south),(split,self.floor,self.north),detail=False,tile=style.floor_tile)
        w.box(floor_role,(split,self.floor-.4,self.south),(self.cx,self.floor,self.north),detail=False,tile=style.floor_tile)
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
            w.dress_room((self.west,self.floor,self.south),(self.cx,self.ceiling,self.north),corner_posts="west",ceiling_rib_material=style.rib_material)
        # True convex wedge floor sectors, with a continuous radial walkway
        # band and a flush, narrow seam trim. No duplicate floor layer.
        angles=self.angles;R=self.radius;thick=self.thickness
        self.flat_half_disk(w,floor_role,self.floor-.4,self.floor,R-1.10,tile=style.floor_tile)
        self.flat_half_disk(w,ceiling,self.ceiling,self.ceiling+.4,self.radius_at(self.ceiling)+thick)
        for i,(a,b) in enumerate(zip(angles,angles[1:])):
            self.flat_sector(w,style.edge_floor,a,b,self.floor-.4,self.floor,R-1.10,R-.98,tile=style.floor_tile,radial_uv=style.radial_edge)
            self.flat_sector(w,style.ring_floor,a,b,self.floor-.4,self.floor,R-.98,R+thick,tile=style.floor_tile)
            # Terminal cheek panels close the junction between arc and its
            # ordinary station walls. All other bays have real clear panes.
            if i in (0,self.bays-1):
                self.section(w,cheek,a,b,self.floor,self.ceiling,detail=False,tile=style.section_tile)
            else:
                self.section(w,wall,a,b,self.floor,self.sill,detail=False,tile=style.section_tile)
                self.section(w,upper,a,b,self.head,self.ceiling,detail=False,tile=style.section_tile)
                # Solid no-draw pancake, following the same sloped chord as
                # its retaining bulkhead. It is not a player-only clip or
                # an unsealed render hole. The ends meet the solid ribs.
                # DETAIL prevents a real exterior-view pane from acting as
                # a structural VIS partition, while the actual solid brush
                # collision and pressure geometry remain exactly identical.
                # All opaque pressure-wall sections remain structural.
                self.section(w,wall,a,b,self.sill-.018,self.head+.018,.11,.25,detail=exterior_geometry,collision=True)
                self.section(w,style.sill_trim,a,b,self.sill-.13,self.sill+.07,-.15,.42,tile=style.section_tile)
                self.section(w,style.header_trim,a,b,self.head-.09,self.head+.08,-.13,.42,tile=style.section_tile)
                self.section(w,GASKET,a,b,self.sill+.045,self.sill+.13,-.04,.21)
                self.section(w,GASKET,a,b,self.head-.145,self.head-.07,-.04,.21)
            # The structural bay posts and removable window-mullion caps
            # are real swept sections; angular width measured in metres.
            inset=.105/R
            for u,v in ((a,a+inset),(b-inset,b)):
                self.section(w,FRAME,u,v,self.sill-.12,self.head+.10,-.13,.41,tile=style.section_tile)
            # Small recessed practical on alternate headers, lit by the
            # existing station's emissive-material settings.
            if 0<i<self.bays-1 and i%2:
                mid=(a+b)/2
                self.section(w,GUIDE,mid-.032,mid+.032,self.head+.46,self.head+.56,-.11,-.04,fit=style.fit_guides)
        # Visible smooth finish. The loader already evaluates every quadratic
        # span into an 8x8 indexed surface with its real baked lightmap.
        # The true circle lies slightly outside a straight chord, so apply
        # a small inward cover past the chord sag of this angular division.
        cover=R*(1-cos(pi/(2*self.bays)))+.022
        self.curved_skin(w,wall,((self.floor,-cover),(self.floor+.36,-cover),(self.sill-.15,-cover)))
        self.curved_skin(w,upper,((self.head+.10,-cover),(self.head+.5,-cover),(self.ceiling,-cover)),repeat=style.upper_repeat,fit_v=style.fit_upper)
        self.curved_skin(w,style.sill_trim,((self.sill-.15,-.13),(self.sill-.04,-.30),(self.sill+.065,-.145)),repeat=style.trim_repeat,fit_v=style.fit_trim)
        self.curved_skin(w,style.header_trim,((self.head-.075,-.12),(self.head+.03,-.28),(self.head+.115,-.13)),repeat=style.trim_repeat,fit_v=style.fit_trim)
        self.curved_skin(w,style.roof_trim,((self.ceiling-.34,-.085),(self.ceiling-.05,-.28),(self.ceiling,-.48)),repeat=style.trim_repeat,fit_v=style.fit_trim)


HELIX_DECK=ObservationDeck(8,17.2,18,6,0,4.6,.94,3.38)

CINDER_DECK=ObservationDeck(8,15.3,16,6,0,4.8,1.12,3.25,bays=10,taper=.38)

# Drift's elevated departure hall occupies the outer side of the original
# crew lounge. The straight south entry shares the old raised floor and
# its exact clear door, while the west cargo/exchange wall stays opaque.
# The arc starts beyond the attached southern hall: actual optical rays
# must clear the prior hall's outer hull, not look into the adjoining room.
DRIFT_DECK=ObservationDeck(18,30.3,68,8,1.2,6.4,2.22,4.85,bays=14,taper=.48)

# Distinct passenger terminal finish: physical steel plates, grating ring,
# service header panels and pressure-window accent cheeks, authentic small
# fitted trim profiles instead of a single stretched gray wall tile.
DRIFT_FINISH=ObservationFinish(
    access_floor="andromeda-floor/intake",ring_floor="andromeda-floor/bridge",
    edge_floor="andromeda-trim/edge",upper_wall="andromeda-wall/observation-service",
    terminal_wall="andromeda-wall/observation-accent",sill_trim="andromeda-trim/sill",
    header_trim="andromeda-trim/rust",roof_trim="andromeda-trim/edge",
    rib_material="andromeda-trim/cargo",floor_tile=2,section_tile=2,
    upper_repeat=1.6,trim_repeat=1.2,fit_upper=True,fit_trim=True,fit_guides=True,
    radial_edge=True)
OBSERVATION_WORK="andromeda-lamp/observation-work"
OBSERVATION_WARM="andromeda-lamp/observation-warm"

def dress_departure_arc(w,deck):
    """Three compact shielded passenger roof lenses, mounted on the arc roof.

    Only the real local luminous faces are added; the original direct/fill
    parameters and other rooms remain unchanged. The arc's new radial
    circulation has actual light pools rather than an unlit black silhouette.
    """
    # The fixtures are wholly inside the actual convex roof, including the
    # two outer corners of their steel enclosure. No independent light
    # entity and no rail/circulation clearance change.
    # Local fixture power only. Exact same visible lens pixels as WORK,
    # separate semantic role so dark metal albedo remains readable without
    # globally changing hangar / other room fill, or invisible duplicate bulbs.
    w.mood['surface'][OBSERVATION_WORK]=14500
    for dx,dz in ((3.05,-3.9),(5.15,0),(3.05,3.9)):
        cx,cz=deck.cx+dx,deck.cz+dz
        y=deck.ceiling
        w.recess((cx-1.10,y-.34,cz-.40),(cx+1.10,y,cz+.40),material=FRAME)
        w.lamp((cx-.93,y-.31,cz-.25),(cx+.93,y-.10,cz+.25),
               OBSERVATION_WORK)

def dress_departure_service(w,deck):
    """Readable inhabited lounge, localized real lights over its old activity.

    No old pressure brush, floor, gameplay collision, prop or point/fill light
    is moved. Every new fixture is above the standing hull and attached to
    actual ceiling or an opaque pressure wall; no upper room-wide flood.
    """
    w.mood['surface'][OBSERVATION_WARM]=7600
    roof=deck.ceiling
    def suspended(cx,cz,low,width,depth):
        x0,x1=cx-width*.5,cx+width*.5
        z0,z1=cz-depth*.5,cz+depth*.5
        w.recess((x0,low-.055,z0),(x1,low+.26,z1),material=FRAME)
        w.box(GASKET,(x0+.025,low+.23,z0+.025),(x1-.025,low+.36,z1-.025))
        w.lamp((x0+.115,low,z0+.095),(x1-.115,low+.18,z1-.095),OBSERVATION_WORK)
        w.box("andromeda-trim/rust",(x0+.10,low+.16,z0-.045),(x1-.10,low+.24,z0+.01))
        for x in (cx-width*.34,cx+width*.34):
            for z in (cz-depth*.30,cz+depth*.30):
                # Four physical steel mounts touch both casing and original roof.
                w.box(FRAME,(x-.045,low+.30,z-.045),(x+.045,roof+.04,z+.045))
    # One narrow worklight over the existing bar/steward, and a broader
    # passenger fixture over the existing lounge seats and circulation.
    suspended(28.6,71.14,4.62,1.42,.66)
    suspended(24.2,66.8,4.95,1.64,.76)

    # Real indirect-looking wall wash housings engage the opaque north
    # and west access walls. Their visible warm light is a local emitting
    # face, not an unmounted point light hidden behind the camera.
    x=26.8;z=deck.north;y=5.81
    w.box(GASKET,(x-1.58,y,z-.89),(x+1.58,y+.24,z-.12))
    w.box(FRAME,(x-1.58,y-.06,z-.91),(x+1.58,y+.18,z-.77))
    w.box("andromeda-trim/rust",(x-1.42,y+.11,z-.94),(x+1.42,y+.19,z-.89))
    w.lamp((x-1.32,y-.065,z-.67),(x+1.32,y+.045,z-.38),OBSERVATION_WARM)
    x=deck.west;z=67.1;y=5.77
    w.box(GASKET,(x+.12,y,z-1.42),(x+.85,y+.24,z+1.42))
    w.box(FRAME,(x+.72,y-.06,z-1.42),(x+.88,y+.18,z+1.42))
    w.box("andromeda-trim/rust",(x+.87,y+.11,z-1.28),(x+.92,y+.19,z+1.28))
    w.lamp((x+.38,y-.065,z-1.17),(x+.67,y+.045,z+1.17),OBSERVATION_WARM)
