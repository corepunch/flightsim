"""Resolve reference stations, fitted dimensions and attachments before tessellation."""
from dataclasses import dataclass, field, fields
from functools import cached_property
import math

from panel_car_lamps import FACES
from .vectors import add, clamp, lerp
from .circles import arc_step

WHEEL_Z = (-1.32, 1.24)
RADIUS = .34
ARCH_RADIUS = .385
ARCH_EDGES = tuple(z+s*ARCH_RADIUS for z in WHEEL_Z for s in (-1,1))
UPPER_SCALE = .90
DOOR_CUTS=(-.89,.11,1.19)
# Last beltline station under the rear glass in the reference chassis.
CABIN_END={"sedan":1.19,"fastback":1.72,"hatch":1.89,"wagon":2.09,"van":2.09,"jeep":2.09}


def metres(default,low,high):
    return field(default=default,metadata={"range":(low,high)})


@dataclass(frozen=True)
class BodyStyle:
    """Dimensions and cabin layout on the common indexed body shell."""
    body: str = "sedan"
    doors: int = 4
    front: str = "standard"
    wheelbase: float = metres(2.56,2.1,3.25)
    tire_radius: float = metres(.34,.31,.42)
    width: float = metres(1.868,1.82,2.02)
    overhang: float = metres(.98,.58,1.29)
    roof_height: float = metres(1.50,1.40,2.30)
    roof_width: float = metres(1.312,1.21,1.61)
    windshield_run: float = metres(.545,.13,.68)
    rear_pillar: float = metres(.22,.14,.29)
    backlight_run: float = metres(.44,.04,.90)
    headlamp_height: float = metres(.213,.14,.226)
    taillamp_height: float = metres(.196,.13,.225)
    bumper_depth: float = metres(.080,.05,.12)
    molding_height: float = metres(.519,.49,.535)
    molding_width: float = metres(.071,.045,.085)
    molding_depth: float = metres(.019,.008,.028)
    van_front_door: float = metres(1.22,1.00,1.35)
    van_rear_door: float = metres(1.24,1.00,1.35)
    door_gap: float = metres(.009,.004,.012)
    door_corner_run: float = metres(.135,.09,.17)

    def __post_init__(self):
        if self.body not in CABIN_END or type(self.doors)!=int or self.doors not in (2,4):
            raise ValueError("Expected a supported body and 2 or 4 side doors")
        if self.front!="standard" and self.front not in FACES:
            raise ValueError(f"Unknown front {self.front}")
        for dimension in fields(self):
            if "range" not in dimension.metadata:
                continue
            low,high=dimension.metadata["range"]
            value=getattr(self,dimension.name)
            if type(value) not in (float,int) or not low<=value<=high:
                raise ValueError(f"{dimension.name} must be between {low} and {high} metres")

        door_end=self.rear-self.backlight_run
        if self.body=="sedan" and self.doors==4:
            door_end=self.sedan_post_start()
        if door_end < self.cuts[1]+.28:
            raise ValueError("Rear glass must leave space for the centre pillar")
        if self.doors==4 and self.body!="sedan" and self.rear-self.backlight_run < self.cuts[-1]+.24:
            raise ValueError(f"{self.body}: backlight_run must be at most {self.rear-self.cuts[-1]-.24:.3f} m to clear the rear door")

    @cached_property
    def cuts(self):
        if self.body=="van":
            # The cab-over windshield meets the fixed nose above the grille.
            cowl=-2.055
            # Measure from the cab in finished metres. Invert the chassis
            # mapping at each pillar so wheelbase changes go into cargo space.
            def pillar(width):
                return self.station(self.longitudinal(cowl)+width)
            front=(cowl,pillar(self.van_front_door))
            return front if self.cargo else (*front,pillar(self.van_front_door+self.van_rear_door))
        return DOOR_CUTS if self.doors==4 else (DOOR_CUTS[0],.45)

    @cached_property
    def cab_shift(self):
        # Keep the driver just ahead of the centre pillar.
        return max(-1.16,self.cuts[1]-.11) if self.body=="van" else 0

    @cached_property
    def rear(self):
        # Extend the fixed roof behind the sedan door without moving
        # its latch, wheel cutout or shoulder seam.
        if self.body=="sedan" and self.doors==4:
            return self.station(self.longitudinal(self.cuts[-1])+self.rear_pillar)
        return CABIN_END[self.body]

    @cached_property
    def cargo(self):
        return self.body=="van" and self.doors==2

    @property
    def passenger(self):
        return self.body in ("sedan","fastback","hatch","wagon")

    @property
    def short_4x4(self):
        return self.body=="jeep" and self.doors==2 and self.front=="trail"

    def door(self,s,z):
        if self.cuts[0]<=z<self.cuts[-1]:
            return ("front" if z<self.cuts[1] else "rear")+("Left" if s<0 else "Right")

    def sign(self):
        """Longitudinal centre, height and width for a 2:1 side graphic."""
        if self.cargo:
            # Centre the sign on the solid quarter behind the cab. Allow
            # room for the D-pillar rake and keep the ink below the roof.
            front=self.longitudinal(self.cuts[-1])
            _,rail,rear=self.fit(self.roof_ends()[1])
            width=min(1.84,.78*(rear-front),rail-.12)
            return ((front+rear)/2,rail-.025-width/4,width)
        cuts=[self.longitudinal(z) for z in self.cuts]
        if self.body=="van":
            return ((cuts[1]+cuts[2])/2,.84,self.van_rear_door-.18)
        # Clear the molding below and the chromed door handle above.
        y=(self.molding_height+self.molding_width/2+.88)/2
        return ((cuts[0]+cuts[1])/2,self.fit((0,y,0))[1],min(.66,cuts[1]-cuts[0]-.10))

    def wheels(self):
        width=round(.215*self.tire_radius/RADIUS,5)
        track=.8*self.width/1.868
        if self.body=="van":
            # Set the outside face below the shoulder, leaving room
            # between the inboard sidewall and the wheel well liner.
            track=max(self.width/2-.06-width/2,.64*self.width/1.868+width/2+.015)
        return [[round(s*track,5),self.tire_radius,round(self.longitudinal(z),5)]
                for z in WHEEL_Z for s in (-1,1)],width

    def longitudinal(self,z):
        # Alter the passenger compartment between the wells and the two
        # overhangs beyond them. Keep each well concentric with its tire.
        span=self.wheelbase
        scale=self.tire_radius/RADIUS
        rear=z>-.04
        axle=WHEEL_Z[int(rear)]
        direction=1 if rear else -1
        d=(z-axle)*direction
        if span==2.56 and scale==1 and d<=.41:
            return z
        if d<-.41:
            return -.04+(z+.04)*(span-.82*scale)/(2.56-.82)
        run=d*scale
        if d>.41:
            # Stretch only the sheet metal between the arch and the
            # lamp plane. Each bumper projects by the same real depth.
            end=abs(SECTIONS[-1 if rear else 0][0]-axle)
            if d>=end:
                run=self.overhang+(d-end)
            else:
                run=.41*scale+(d-.41)*(self.overhang-.41*scale)/(end-.41)
        return -.04+direction*(span/2+run)

    def station(self,z):
        """Invert longitudinal() for dimensions measured on the finished body."""
        scale=self.tire_radius/RADIUS
        rear=z>-.04
        axle=WHEEL_Z[int(rear)]
        direction=1 if rear else -1
        d=(z-self.longitudinal(axle))*direction
        if d<-.41*scale:
            return -.04+(z+.04)*(2.56-.82)/(self.wheelbase-.82*scale)
        if d<=.41*scale:
            return axle+direction*d/scale
        end=abs(SECTIONS[-1 if rear else 0][0]-axle)
        if d>=self.overhang:
            return axle+direction*(end+d-self.overhang)
        outer=(d-.41*scale)*(end-.41)/(self.overhang-.41*scale)
        return axle+direction*(.41+outer)

    def lift(self,z):
        """Start height, blend length and rise of the lower body in metres."""
        if self.body=="van":
            # A level window sill runs from the windshield to the tail.
            belt=section(max(z,self.cuts[0]))[1]
            return .45,.47,(1.365-belt)*clamp((self.roof_height-1.45)/.45)
        if self.body=="jeep":
            # Fill out just the rolled lip of the hood.
            front=clamp((DOOR_CUTS[0]-z)/(DOOR_CUTS[0]-SECTIONS[1][0]))
            return .60,.23,.05*front**3
        return 0,1,0

    def fit(self,point):
        x,y,z=point
        if self.body in ("van","jeep"):
            x*=1+.066*clamp((-z-.89)/1.39)
            base,run,rise=self.lift(z)
            if self.body=="van":
                rise*=clamp((self.roof_height-y)/(self.roof_height-1.03))
            y+=rise*clamp((y-base)/run)
        # Scale the greenhouse, decks and cabin as one assembly above
        # the fitted arch crown. Hub height and radial clearance stay fixed.
        y+=2*(self.tire_radius-RADIUS)
        crown=self.tire_radius*(1+ARCH_RADIUS/RADIUS)
        y-=max(0,y-crown)*(1-UPPER_SCALE)
        return (x*self.width/1.868,y,self.longitudinal(z))

    def arch(self,z):
        d=wheel_distance(z)
        if d>=ARCH_RADIUS:
            return .262
        # The longitudinal map scales the well with the tire. Match that
        # scale vertically about the actual hub, then undo the body lift
        # so fit() places the lip on the circle even on a raised cab.
        height=self.tire_radius+math.sqrt(ARCH_RADIUS**2-d*d)*self.tire_radius/RADIUS
        y=height-2*(self.tire_radius-RADIUS)
        base,run,rise=self.lift(z)
        return y-rise*clamp((y-base)/(run+rise))

    def sill(self,z):
        """Keep 105 mm of fixed rocker beneath the moving door."""
        return max(.367,self.arch(z))

    def sedan_post_start(self):
        rear=self.rear-self.backlight_run
        return self.station(self.longitudinal(rear)-.78*self.rear_pillar)

    def roof_ends(self):
        w=self.roof_width*.5*1.868/self.width
        h=self.roof_height-.054
        return (w,h,self.cuts[0]+self.windshield_run),(w+.018,h-.003,self.rear-self.backlight_run)

    def trim_rows(self):
        # A rolled metal blade below a projecting black insert. The two
        # bevels return into the paint along the doors and wheel openings.
        lo=self.molding_height-self.molding_width*.5
        hi=self.molding_height+self.molding_width*.5
        return ((lo-.077,0),(lo,0),(lo+.009,self.molding_depth),
                (hi-.009,self.molding_depth),(hi,0),(hi+.019,0))


# Body half-width and beltline read as broad planar facets with a modest
# tuck, not a chamfered cuboid. z<0 is the front.
SECTIONS = [
    (-2.28,.779,.867),(-2.16,.850,.899),(-1.89,.883,.931),(-1.61,.91,.948),
    (-1.08,.928,.959),(-.86,.932,.965),(-.64,.934,.968),(.03,.931,.967),
    (.63,.929,.962),(1.04,.924,.959),(1.5,.922,.955),
    (1.89,.885,.944),(2.09,.842,.926),(2.24,.777,.901),
]
# The same fractions join both end panels, decks, windows and roof.
CROWN=((0,1),(.5,.83),(.89,.46),(1,0))


def crown(width,y,z,rise):
    half=[(width*f,y+rise*h,z) for f,h in CROWN]
    return [(-x,y,z) for x,y,z in reversed(half[1:])]+half



def section(z):
    for (a,w,y),(b,v,h) in zip(SECTIONS,SECTIONS[1:]):
        if z <= b:
            f=clamp((z-a)/(b-a))
            return w+(v-w)*f,y+(h-y)*f
    return SECTIONS[-1][1:]


def wheel_distance(z):
    return min(abs(z-a) for a in WHEEL_Z)


def flank_x(z,y):
    width,belt=section(z)
    shoulder=belt-.136
    return width-.003-.094*((shoulder-y)/(shoulder-.262))**2


def side(z,s,low=.262):
    w,b=section(z)
    # Cut the opening out of a continuous curved flank. Every row below
    # the shoulder samples the same cross-section, even at the arch crown.
    shoulder=b-.136
    flank=[]
    for f in (0,.33,.67,1):
        y=low+(shoulder-low)*f
        flank.append((s*flank_x(z,y),y,z))
    return flank+[(s*(w-.014),b-.032,z),(s*(w-.052),b,z)]


def bowed(row,reach):
    """Sweep the centre of a transverse section out towards the bumper."""
    width=abs(row[0][0])
    return [(x,y,z+reach*(1-(x/width)**2)) for x,y,z in row]


def deck(z,sculpt=False):
    x,y,_=side(z,1)[-1]
    distance=min(z-SECTIONS[0][0],SECTIONS[-1][0]-z)
    row=crown(x,y,z,.041*clamp(distance/.26))
    if sculpt and distance>0:
        # Draw the bonnet pressing wider as it runs back to the cowl.
        f=clamp(distance/1.39)
        for i,s in ((2,-1),(4,1)):
            row[i]=(s*x*(.51+.20*f),row[3][1]-.014,z)
        for i in (1,5):
            row[i]=(row[i][0],y+.003,z)
    elif distance>0:
        row[2]=row[3]
        row[4]=row[3]
    return bowed(row,math.copysign(.035*clamp(distance/.32),z))


def side_x_at(z,y):
    profile=side(z,1)
    for a,b in zip(profile,profile[1:]):
        if y <= b[1]:
            return a[0]+(b[0]-a[0])*clamp((y-a[1])/max(.001,b[1]-a[1]))
    return profile[-1][0]


def trimmed_side(style,z,s,lod=False):
    low=style.arch(z)
    profile=side(z,s,low)
    if lod:
        profile[3]=profile[5]
    # Merge the extra rows into a single flank vertex above the wheels.
    # A full-height end on each side of the arch keeps the molding square.
    if low>.262:
        trim=[profile[3]]*len(style.trim_rows())
    else:
        taper=0 if style.body=="van" else clamp((wheel_distance(z)-ARCH_RADIUS)/.024)
        trim=[(s*(flank_x(z,y)+d*taper),y,z) for y,d in style.trim_rows()]
    # The bevel reads on the heavy 4x4 molding. Elsewhere two edges
    # suffice. Coincident rows share a vertex in the indexed skin.
    if style.body!="jeep" or abs(z)>.6:
        trim[1]=trim[2]
        trim[4]=trim[3]
    if style.body=="van":
        trim=[trim[0]]*6
    if style.body!="van":
        trim[0]=trim[1]
        trim[5]=trim[4]
    profile[2]=profile[3]
    profile[4]=profile[5]
    if style.cuts[0]<=z<=style.cuts[-1]:
        y=style.sill(z)
        trim[0]=(s*flank_x(z,y),y,z)
    if style.passenger and not lod:
        # Return the side sheet under a rolled shoulder between the wheels.
        # The two rows coincide at the ends of the car.
        shoulder=profile[3]
        profile[4]=shoulder
        if WHEEL_Z[0]<=z<=WHEEL_Z[1]:
            x,y,_=shoulder
            lower=(x-s*.014,y-.043,z)
            trim=[lower if p==shoulder else p for p in trim]
            profile[2]=profile[3]=lower
    return [profile[0],*trim,*profile[2:]]



@dataclass(frozen=True)
class Layout:
    style: BodyStyle
    roof: list
    corners: dict
    split: int
    hinges: list
    wheels: tuple
    graphic: tuple

    @property
    def extended(self):
        return self.split < len(self.roof)-1

    @property
    def solid_quarter(self):
        return self.style.cargo or (self.style.body=="sedan" and self.style.doors==4)


def resolve(style):
    rear=style.rear
    # Each opening shares its post and roof vertices with its neighbours.
    start,end=style.roof_ends()
    middle=style.cuts[1]
    # Reserve straight sections between the bends even on a short roof.
    span=end[2]-start[2]
    run=min(.17,style.door_corner_run/span)
    # The post sits on the latch line from sill to roof. Both doors
    # meet the same straight rail at right angles.
    joint=(middle-start[2])/span
    extended=rear>style.cuts[-1]
    sedan_post=style.body=="sedan" and style.doors==4
    profile=[(0,.022),(run,.034),(joint-run/2,.054),(joint,.054)]
    if style.doors==4:
        door_end=style.cuts[-1]
        if sedan_post:
            door_end=style.sedan_post_start()
        last=(door_end-start[2])/span
        profile.extend([(joint+run/2,.054),(last-run,.042 if extended else .034),
                        (last,.041 if extended else 0)])
    if style.doors==4:
        profile[2]=profile[4]=profile[3]
    split=len(profile)-1
    if extended:
        if not sedan_post:
            profile.append(((profile[-1][0]+1)/2,.035))
        profile.append((1,.022))
    roof=[crown(*lerp(start,end,t),rise) for t,rise in profile]
    if style.passenger:
        # The roof rails follow the same gentle arc as the centre line.
        for row,(t,_) in zip(roof,profile):
            for i in (0,-1):
                x,y,z=row[i]
                row[i]=(x,y+.016*4*t*(1-t),z)
    roof[0]=bowed(roof[0],-.032)
    roof[-1]=bowed(roof[-1],.032)
    # Roll the metal inward above each post. Keep the original intersection
    # as a tangent control point so the seal flows into the straight rail.
    corners={}
    for i in range(0,split+1,3):
        for s,j in ((-1,0),(1,-1)):
            corners[i,s]=roof[i][j]
            if i not in (0,split) or (style.passenger and i==split and extended):
                continue
            roof[i][j]=add(roof[i][j],(-s*.030,0,0))

    cowl=style.cuts[0]
    hinges=[]
    if style.body!="van":
        hinges.append(dict(name="hood",pivot=[0,*style.fit(deck(cowl)[3])[1:]],axis=[1,0,0],radians=1.04))
    for s in (-1,1):
        for z in style.cuts[:-1]:
            hinges.append(dict(name=style.door(s,z),pivot=style.fit((s*.898,.8,z)),axis=[0,1,0],radians=s*1.08))

    return Layout(style,roof,corners,split,hinges,style.wheels(),style.sign())


@dataclass(frozen=True)
class Stations:
    # Only the arch lip needs the full curve. The upper flank, glass and
    # decks share sparse columns at changes of shape and panel boundaries.
    belt: tuple
    lip: tuple
    lod: bool

    # At each end of a well, the two molding edges land on the lip.
    trim: tuple

    def rows(self,style,s):
        columns={z:trimmed_side(style,z,s,self.lod) for z in self.belt}
        if style.passenger and not self.lod:
            # Very short runs between a wheel station and a pillar add
            # no curvature. Stop them below the shoulder, at the liner.
            for z in WHEEL_Z+ARCH_EDGES:
                row=columns[z]
                cut=min(style.cuts,key=lambda q:abs(q-z))
                if 0<abs(cut-z)<.065:
                    old=row[8]
                    row[:9]=[columns[cut][8] if p==old else p for p in row[:9]]
                    row[9]=columns[cut][9]
        for z in self.lip:
            if z in columns:
                continue
            axle=min(WHEEL_Z,key=lambda a:abs(a-z))
            anchor=min((a for a in self.belt if abs(a-axle)<=ARCH_RADIUS+1e-6),key=lambda a:abs(a-z))
            foot=side(z,s,style.arch(z))[0]
            columns[z]=[foot]*8+columns[anchor][8:]
        for edge,lower,upper in self.trim:
            for z in self.lip:
                if not min(edge,upper)<z<max(edge,upper):
                    continue
                row=columns[z]
                if abs(z-edge)<abs(lower-edge):
                    row[2:4]=columns[edge][2:4]
                row[4:8]=[columns[edge][4]]*4
        return columns


def sample_stations(style,lod):
    belt={min(SECTIONS[2][0],style.cuts[0]),SECTIONS[-3][0],*style.cuts,style.rear}
    belt.update(WHEEL_Z+ARCH_EDGES)
    lip=set(belt)
    step=arc_step(style.tire_radius*ARCH_RADIUS/RADIUS,lod)
    trim=[]
    for axle in WHEEL_Z:
        for sign in (-1,1):
            edge=axle+sign*ARCH_RADIUS
            lip.add(axle+sign*ARCH_RADIUS*math.cos(math.radians(5)))
            if style.body=="van":
                continue
            # Intersect the actual strip with the scaled wheel circle.
            def crossing(y):
                rise=y+style.tire_radius-2*RADIUS
                sine=rise*RADIUS/(style.tire_radius*ARCH_RADIUS)
                return axle+sign*ARCH_RADIUS*math.sqrt(1-sine*sine)
            lower,upper=[crossing(style.trim_rows()[i][0]) for i in (2,3)]
            trim.append((edge,lower,upper))
            lip.update((lower,upper))
        angles=sorted(math.asin((z-axle)/ARCH_RADIUS) for z in lip if abs(z-axle)<ARCH_RADIUS)
        for a,b in zip(angles,angles[1:]):
            steps=math.ceil((b-a)/step)
            for i in range(1,steps):
                lip.add(axle+ARCH_RADIUS*math.sin(a+(b-a)*i/steps))
    return Stations(tuple(sorted(belt)),tuple(sorted(lip)),lod,tuple(trim))
