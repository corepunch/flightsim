"""Helix's pressure architecture and field-research observation gallery.

SceneKit metres, +Y up, +Z into the station. The arrival bay, exchange,
laboratories and public observation gallery share a real convex hull with
the lightmapper; no decorative meshes hide nonexistent stairs or pits.
Every texture role comes from the common industrial-surface registry.
"""
from math import cos, sin, tau
from station_architecture import section
from station_observation import HELIX_DECK

ZINC = "industrial/zinc"
OXIDE = "industrial/oxide"
WHITE = "industrial/ceramic"
GRATE = "industrial/grate"
EDGE = "andromeda-trim/edge"
PRESSURE = "andromeda-floor/pressure"
SERVICE = "andromeda-floor/service-lane"
BRIDGE = "andromeda-floor/bridge"
REACTOR = "andromeda-floor/reactor"
GUIDE = "andromeda-lamp/guide-blue"
GUIDE_AMBER = "andromeda-lamp/guide-amber"
BLUE = "andromeda-lamp/blue"
WORK = "andromeda-lamp/work"
PANEL = "lights/panel-cyan"
AMBER = "andromeda-lamp/amber"
STRIP = "lights/strip-cyan"
WARM = "lights/strip-amber"
GATE = "andromeda-lamp/gate"
COOL = (.65, .86, 1)
WARM_LIGHT = (1, .72, .42)


def shell(w, lo, hi, bands, doors, wall=WHITE, ceiling=OXIDE):
    """One pressure hull, flush deck bands rather than superimposed floors."""
    x0,y0,z0=lo; x1,y1,z1=hi
    start=x0
    for end, material in bands:
        w.box(material,(start,y0-.4,z0),(end,y0,z1),detail=False)
        start=end
    assert start == x1
    w.box(ceiling,(x0,y1,z0),(x1,y1+.4,z1))
    w.wall_x(x0,z0,z1,y0,y1,wall,doors.get("west",()))
    w.wall_x(x1,z0,z1,y0,y1,wall,doors.get("east",()))
    w.wall_z(z0,x0,x1,y0,y1,wall,doors.get("south",()))
    w.wall_z(z1,x0,x1,y0,y1,wall,doors.get("north",()))


def build_helix_shells(w, floor, wall):
    """The original five interaction anchors and all three existing portals
    remain in the same room and at the same elevation. Only the two extra
    apertures lead north beyond the old market.
    """
    assert w.name == "helix"
    shell(w,(-9,0,-8),(9,5,10),[(-4.2,SERVICE),(4.2,"industrial/foundry"),(9,SERVICE)],
          {"south":((0,4.2,3.2),),"north":((0,4.2,3.2),)},OXIDE)
    shell(w,(-8,0,10),(8,8.2,24),[(-3,GRATE),(3,"industrial/foundry"),(8,GRATE)],
          {"south":((0,4.2,3.2),),"east":((17,3.2,3),),"west":((17,3.2,3),),
           "north":((-4.6,3.2,3.2),(4.6,3.2,3.2))},OXIDE)
    shell(w,(-18,0,12),(-8,4.6,24),[(-15.8,SERVICE),(-10.2,PRESSURE),(-8,SERVICE)],
          {"east":((17,3.2,3),),"west":((19,3.2,3.0),)},wall)
    shell(w,(-26,0,13),(-18,3.9,24),[(-24.6,SERVICE),(-19.1,PRESSURE),(-18,SERVICE)],
          {"east":((19,3.2,3.0),)},wall)
    HELIX_DECK.build(w,wall,OXIDE,doors={"west":((17,3.2,3.),)})
    # Part of the pressure hull continues below the public floor: south
    # portals have real sills at y=0 and matching jambs on both faces.
    shell(w,(-11,-3.2,24),(11,8.4,42),[(11,REACTOR)],
          {"south":((-4.6,3.2,6.4),(4.6,3.2,6.4))},OXIDE,OXIDE)
    for x in (-4.6,4.6):
        w.box(OXIDE,(x-1.6,-3.2,23.8),(x+1.6,-.25,24.2))


def fixture(w, lo, hi, role):
    """Physical housing/lens geometry. Actual emitted light is supplied by
    q3map2 surface_lights masks; no fake independent glow plane.
    """
    w.box(role,lo,hi)


def arch(w,z,half=3.65,top=4.5,depth=.68,shoulder=1.1,lens=AMBER,header=WARM):
    """Chamfered compression frame and face-integrated guide lights."""
    for side in (-1,1):
        a,b=sorted((side*half,side*(half+.48)))
        w.box(ZINC,(a,0,z-depth/2),(b,top-shoulder,z+depth/2))
        pts=[(side*half,top-shoulder),(side*(half+.48),top-shoulder),
             (side*(half-shoulder+.48),top+.26),(side*(half-shoulder),top)]
        section(w,pts,z-depth/2,z+depth/2,ZINC)
        x=side*(half+.23)
        fixture(w,(x-.12,.62,z-depth/2-.075),(x+.12,top-shoulder-.19,z-depth/2+.005),lens)
        fixture(w,(x-.12,.62,z+depth/2-.005),(x+.12,top-shoulder-.19,z+depth/2+.075),lens)
    w.box(ZINC,(-half+shoulder,top,z-depth/2),(half-shoulder,top+.26,z+depth/2))
    fixture(w,(-half+shoulder+.3,top-.13,z-.22),(half-shoulder-.3,top+.01,z+.22),header)


def prism(w, material, x,z,y0,y1,radius0,radius1=None,sides=12,fit=False):
    """A faceted cylindrical/tapered pressure vessel, real convex BSP faces.
    Continuous circumferential UV around the body, local fit for emit masks.
    """
    from build_interiors import scene_to_map
    radius1=radius0 if radius1 is None else radius1
    rings=[]
    for y,r in ((y0,radius0),(y1,radius1)):
        rings.append([scene_to_map((x+r*cos(tau*(i+.5)/sides),y,z+r*sin(tau*(i+.5)/sides))) for i in range(sides)])
    R=max(radius0,radius1)
    if fit:
        uv=lambda p: [(p[0]-x)/(2*R)+.5,(p[1]+z)/(2*R)+.5]
    else:
        uv=lambda p: [p[0]/4,p[1]/4]
    faces=[[[*p,*uv(p)] for p in ring] for ring in rings]
    for i in range(sides):
        j=(i+1)%sides
        raw=(rings[0][i],rings[0][j],rings[1][j],rings[1][i])
        # Every side receives one complete fitted lens; standard vessel
        # sides share a circumferential UV chart with an intentional seam.
        us=(0,1) if fit else (i*tau*R/sides/4,(i+1)*tau*R/sides/4)
        vs=(0,1) if fit else (y0/4,y1/4)
        faces.append([[*p,*uv] for p,uv in zip(raw,[(us[0],vs[0]),(us[1],vs[0]),(us[1],vs[1]),(us[0],vs[1])])])
    w.solids.append({"material":material,"detail":True,"faces":faces})


def manifold(w,x,z,y0,y1,r, material=ZINC):
    """Drum, insulating collars, steel top and coolant feed."""
    prism(w,OXIDE,x,z,y0,y0+.25,r*1.16,sides=12)
    prism(w,material,x,z,y0+.25,y0+.6,r*1.10,r,sides=12)
    prism(w,material,x,z,y0+.6,y1-.42,r,sides=12)
    prism(w,OXIDE,x,z,y1-.42,y1-.12,r,r*1.12,sides=12)
    prism(w,ZINC,x,z,y1-.12,y1,r*1.12,sides=12)
    for y in (y0+.68,y1-.69):
        prism(w,ZINC,x,z,y,y+.16,r*1.045,sides=12)


def rail(w,a,b,y=0):
    """Three collision-solid guard bands, top rail and stanchions.
    Stanchions terminate on the actual structural deck.
    """
    x0,z0=a;x1,z1=b
    assert x0==x1 or z0==z1
    for yy,mat in ((.1,ZINC),(.52,OXIDE),(.94,EDGE)):
        w.box(mat,(min(x0,x1)-.07,y+yy,min(z0,z1)-.07),
              (max(x0,x1)+.07,y+yy+.11,max(z0,z1)+.07))
    count=max(1,round(abs(x1-x0+z1-z0)/1.8))
    for k in range(count+1):
        t=k/count;x=x0+(x1-x0)*t;z=z0+(z1-z0)*t
        w.box(ZINC,(x-.07,y,z-.07),(x+.07,y+1.05,z+.07))


def landing(w,y,x0,x1,z0,z1,material=BRIDGE):
    w.box(material,(x0,y-.3,z0),(x1,y,z1))


def observation_gallery(w):
    # Four public platforms separated by open floor apertures. The transverse
    # bridge is a load-bearing brush over 3.2m of vertical depth.
    for side in (-1,1):
        x0,x1=sorted((side*11,side*6.8))
        landing(w,0,x0,x1,24,42,SERVICE)
    landing(w,0,-6.8,6.8,24,28.2,PRESSURE)
    landing(w,0,-6.8,6.8,31.9,34.9,BRIDGE)
    landing(w,0,-6.8,6.8,39,42,PRESSURE)
    # Accessible 1:3 convex ramps; the actual native step mover got stuck
    # at the contact between stacked 20cm risers. A smooth architectural
    # incline permits wheeled sample carriers as well as crew.
    landing(w,1.0,-3.8,3.8,39,42,BRIDGE)
    for side in (-1,1):
        outline=[(side*6.8,-.25),(side*3.8,-.25),(side*3.8,1.0),(side*6.8,0)]
        section(w,outline,39,42,PRESSURE)
    # Rails on every drop. Both cross-bridge ends are true open junctions.
    for side in (-1,1):
        for z0,z1 in ((28.2,31.9),(34.9,39)):
            rail(w,(side*6.8,z0),(side*6.8,z1))
    for z in (28.2,31.9,34.9):
        rail(w,(-6.8,z),(6.8,z))
    # Three true continuous inclined guard bands matching the ramp profile.
    for side in (-1,1):
        for yy,mat in ((.1,ZINC),(.52,OXIDE),(.94,ZINC)):
            outline=[(side*6.8,yy),(side*3.8,yy+1),(side*3.8,yy+1.11),(side*6.8,yy+.11)]
            section(w,outline,38.93,39.07,mat)
        for t in (0,.5,1.0):
            x=side*(6.8-3*t)
            w.box(ZINC,(x-.07,t,38.93),(x+.07,t+1.05,39.07))
    rail(w,(-3.8,39),(3.8,39),1.0)
    # Two low cryogenic manifolds below the walk deck, and a tall magnetic
    # separator that extends into the lit overhead gantry. Its sightline is
    # deliberately off-centre, so the two access doors frame different views.
    for x in (-3.7,3.7):
        manifold(w,x,29.9,-3.2,-.55,.97,WHITE)
        prism(w,BLUE,x,29.9,-2.36,-2.04,1.012,sides=8,fit=True)
        for side in (-1,1):
            w.box(GRATE,(x-.54,-3.18,29.9+side*.8-.16),(x+.54,-2.78,29.9+side*.8+.16))
    x,z=1.65,36.98
    manifold(w,x,z,-3.2,6.24,1.45,WHITE)
    for y in (-1.84,.85,3.20,5.25):
        prism(w,OXIDE,x,z,y-.14,y+.14,1.65)
        prism(w,STRIP if y==3.20 else WARM if y==5.25 else WORK,x,z,y-.09,y+.09,1.665,sides=12,fit=True)
    # Exterior load/thermal rods, visibly coupled to the pressure vessel.
    for sign in (-1,1):
        xx=x+sign*1.79
        prism(w,OXIDE,xx,z,-2.62,6.20,.20,sides=8)
        for yy in (-2.0,.4,2.7,5.4):
            a,b=sorted((x+sign*1.29,xx+sign*.25))
            w.box(ZINC,(a,yy-.20,z-.27),(b,yy+.20,z+.27))
        for yy in (-2.05,.5,2.76,5.45):
            prism(w,ZINC,xx,z,yy,yy+.21,.25,sides=8)
    # Crown and braces connect the specimen vessel to actual bulkheads.
    prism(w,ZINC,x,z,6.24,6.9,1.65,.91)
    prism(w,GRATE,x,z,6.9,8.38,.91,sides=12)
    for sign in (-1,1):
        a,b=sorted((x+sign*1.65,x+sign*4.05))
        w.box(ZINC,(a,6.05,z-.24),(b,6.38,z+.24))
    # Secondary equipment below the other pit bay and a pair of diagnostic
    # racks (visible textured relief, no impossible wall-mounted screens).
    manifold(w,-3.4,36.98,-3.2,1.9,1.04,ZINC)
    fixture(w,(-4.03,.22,35.86),(-2.77,.76,36.00),PANEL)
    for sign in (-1,1):
        x=sign*9.7
        a,b=sorted((x-.72,x+.72))
        for z in (29.2,35.6):
            w.box(OXIDE,(a,0,z-.9),(b,1.65,z+.9))
            w.box(WHITE,(a+.08,1.65,z-.92),(b-.08,1.88,z+.92))
            lens_x=x-sign*.74
            fixture(w,(lens_x-.06,.72,z-.70),(lens_x+.06,1.35,z+.70),PANEL)
        # Task luminaires and credible load-transfer ribs high over the
        # perimeter catwalk; all faces have the shared physical masks.
        for z in (26.5,34.2,40.5):
            w.box(ZINC,(x-.24,3.35,z-.55),(x+.24,8.36,z+.55))
            fixture(w,(x-.35,3.20,z-.45),(x+.35,3.36,z+.45),WORK)
            w.spot((x,3.08,z),(x,0.12,z),cone=48,strength=150,color=COOL)
    # Perimeter service pipe trunks, pressure plates, and load-bearing
    # angled braces. The broad pump well walls are now layered, not a bare box.
    for sign in (-1,1):
        for y,r in ((5.65,.25),(6.45,.34)):
            outline=[(sign*9.85+r*cos(tau*i/8),y+r*sin(tau*i/8)) for i in range(8)]
            section(w,outline,24.30,41.70,ZINC)
        for z in (26.15,31.0,36.1,40.5):
            a,b=sorted((sign*10.74,sign*10.05))
            w.box(ZINC,(a,-2.9,z-.29),(b,8.35,z+.29))
            yy=6.3
            support=[(sign*10.05,yy),(sign*10.74,yy),
                     (sign*8.15,8.36),(sign*7.52,8.36)]
            section(w,support,z-.29,z+.29,ZINC)
            x=sign*9.99
            fixture(w,(x-.075,1.25,z-.24),(x+.075,4.0,z+.24),WARM)
        # Recessed deck lights help locate the foot-level routes in the dark.
        x0,x1=sorted((sign*8.13,sign*8.30))
        for z0,z1 in ((24.25,28.0),(29.0,31.7),(32.1,34.65),(35.0,39.0),(39.2,41.78)):
            fixture(w,(x0,.0,z0),(x1,.045,z1),GUIDE)
    for z in (29.0,35.8):
        for x in (-5.85,5.85):
            w.box(OXIDE,(x-.95,7.72,z-.83),(x+.95,8.36,z+.83))
            fixture(w,(x-.87,7.60,z-.73),(x+.87,7.73,z+.73),WORK)
    for z in (27,39.6):
        w.rib_x(z,-10.65,10.65,8.34,ZINC,thick=.30,drop=.64)
    w.light((0,6.65,35.1),12,COOL,100)
    w.light((-3.9,-1.7,30.05),6,COOL,75)
    w.light((.3,1.6,38.5),6,WARM_LIGHT,90)
    w.place("Console",(-1.9,1.0,41.0),yaw=3.1416,clip=(.8,1.4,.45))
    w.place("Console",(1.9,1.0,41.0),yaw=3.1416,clip=(.8,1.4,.45))
    w.zones.append({"name":"{#driftline.zone.research_gallery}","min":[-11,-3.2,24],"max":[11,8.4,42]})


def infirmary(w):
    """Two recovery beds, sample transfer / preparation, and an isolatable
    pressure-room entry. The 2.4m central aisle remains clear; the door opens
    to receiving, not to the ship or across the reactor well.
    """
    from station_medical import furnish_bed,furnish_prep
    for z in (15.25,22.0):
        furnish_bed(w,z)
        # Exact existing luminous bedside monitor and exam lamp stay real
        # BSP radiosity sources; Scener cabinet encloses only opaque housing.
        fixture(w,(-25.46,1.24,z-.44),(-25.38,1.94,z+.44),PANEL)
        prism(w,ZINC,-24.25,z,2.88,3.9,.12,sides=8)
        prism(w,WHITE,-24.25,z,2.68,2.88,.63,sides=8)
        prism(w,WORK,-24.25,z,2.59,2.69,.55,sides=8,fit=True)
        w.spot((-24.25,2.52,z),(-24.25,.84,z),cone=72,strength=380,color=COOL)
    # Sample-preparation cupboards with a recessed actual worktop and a
    # status board; leave the x=−18 door and bed-access aisle unobstructed.
    furnish_prep(w)
    w.box(OXIDE,(-20.86,1.35,13.16),(-18.82,2.15,13.40))
    fixture(w,(-20.74,1.45,13.38),(-18.94,2.05,13.46),PANEL)
    for z in (15.8,21.8):
        w.box(ZINC,(-22.0,3.61,z-.42),(-19.4,3.9,z+.42))
        fixture(w,(-21.86,3.48,z-.32),(-19.54,3.62,z+.32),WORK)
    w.place("Console",(-19.45,0,22.28),yaw=1.57,clip=(.8,1.4,.45))
    for z in (17.23,20.77):
        w.box(ZINC,(-18.62,0,z-.16),(-18.18,3.17,z+.16))
        fixture(w,(-18.69,.50,z-.10),(-18.62,2.65,z+.10),AMBER)
    w.box(OXIDE,(-18.65,3.02,17.4),(-18.20,3.32,20.6))
    fixture(w,(-18.73,3.10,17.59),(-18.64,3.25,20.41),GATE)
    w.place("WallSign",(-17.71,3.40,19),yaw=1.5707963267948966,sign="INFIRMARY")
    w.zones.append({"name":"{#driftline.zone.infirmary}","min":[-26,0,13],"max":[-18,3.9,24]})


def dress_helix(w):
    """Called after the original outpost sidecar is populated. Adds the
    station-specific production geometry, leaving the docking flight contract
    entirely unchanged; all gameplay anchors from outpost() are retained.
    """
    assert w.name == "helix"
    # Per-world copy: changes to Helix must not mutate other mood instances.
    w.mood={**w.mood,"ambient":8,"minlight":5,"brightness":.82,"surface":{**w.mood["surface"],
        STRIP:380,WARM:600,BLUE:360,GUIDE:300,GUIDE_AMBER:190,WORK:1160,PANEL:300,AMBER:1450,GATE:380}}
    # Arrival: first pressure frame is immediately visible at the normal
    # third-person spawn. The flanking lab machinery reinforces the frame.
    # Low-output status guide behind the viewer lets the approach fade into
    # shadow; actual bright recessed forward frame remains the destination.
    arch(w,-2.85,lens=GUIDE_AMBER,header=GUIDE_AMBER)
    arch(w,5.6)
    for sign in (-1,1):
        a,b=sorted((sign*8.6,sign*7.7))
        for z in (-1.35,3.2,7.0):
            w.box(OXIDE,(a,.15,z-.88),(b,2.1,z+.88))
            w.box(WHITE,(a,.0,z-.95),(b, .32,z+.95))
            x=sign*7.63
            fixture(w,(x-.06,.85,z-.69),(x+.06,1.62,z+.69),PANEL)
        x0,x1=sorted((sign*6.1,sign*6.29))
        fixture(w,(x0,.0,-3.7),(x1,.045,7.4),GUIDE)
        w.box(ZINC,(a,3.9,-7.65),(b,4.21,9.65))
        for z in (-5.25,1.1,8.8):
            w.box(OXIDE,(a,3.55,z-.8),(b,3.94,z+.8))
    # The exchange hall ceiling rises by 3.2m. An actual four-sided frame
    # beyond the low pressure door makes the height change immediately read.
    for sign in (-1,1):
        a,b=sorted((sign*7.18,sign*7.7))
        for z in (11.8,20.8):
            w.box(ZINC,(a,0,z-.36),(b,6.3,z+.36))
            support=[(sign*7.18,6.3),(sign*7.70,6.3),(sign*4.4,8.2),(sign*3.4,8.2)]
            section(w,support,z-.36,z+.36,ZINC)
            x=sign*7.11
            fixture(w,(x-.085,.7,z-.26),(x+.085,5.98,z+.26),WORK)
        a,b=sorted((sign*2.35,sign*2.65))
        for z in (13.7,22):
            fixture(w,(a,7.92,z-1.1),(b,8.08,z+1.1),WORK)
            w.spot(((a+b)/2,7.84,z),((a+b)/2,.1,z),cone=48,strength=410,color=COOL)
    # Dark iron surrounds and small amber guidance mark the two distinct
    # destinations beyond the unchanged central trade terminal.
    for x in (-4.6,4.6):
        for sign in (-1,1):
            a,b=sorted((x+sign*1.62,x+sign*1.97))
            w.box(OXIDE,(a,0,23.48),(b,3.45,23.82))
            fixture(w,(a+.07,.38,23.40),(b-.07,2.86,23.5),AMBER)
        w.box(OXIDE,(x-1.97,3.22,23.48),(x+1.97,3.49,23.82))
        fixture(w,(x-1.42,3.12,23.44),(x+1.42,3.24,23.52),WARM)
        # Plaque back is flush against the pressure wall at z=23.8. No pole
        # or invisible player clip: above the actual 3.2m portal.
        w.place("WallSign",(x,3.85,23.71),yaw=3.141592653589793,sign="CONTAINMENT")
    # Cargo sample processing and lounge fittings remain usable; heavy
    # storage stays flush to outer walls and clear of all five terminal poses.
    for x,sign in ((-17.35,-1),(19.35,1)):
        if sign<0:
            for z in (13.8,22.0):
                w.box(OXIDE,(x-.45,.05,z-.82),(x+.45,2.65,z+.82))
                w.box(ZINC,(x-.50,.0,z-.90),(x+.50,.23,z+.90))
                lens=x-sign*.47
                fixture(w,(lens-.06,1.45,z-.67),(lens+.06,2.15,z+.67),PANEL)
        else:
            # Keep the new circular vista clear. Same two fitted service
            # cabinets, rotated against real opaque end walls, away from
            # personnel doors, seats, the shipyard and its painted label.
            for z,facing in ((12.65,1),(23.35,-1)):
                xCab=10.45
                w.box(OXIDE,(xCab-.82,.05,z-.45),(xCab+.82,2.65,z+.45))
                w.box(ZINC,(xCab-.90,.0,z-.50),(xCab+.90,.23,z+.50))
                lens=z+facing*.47
                fixture(w,(xCab-.67,1.45,lens-.06),(xCab+.67,2.15,lens+.06),AMBER)
        for z in (15,20):
            w.rib_x(z,x-0.8,x+.8,4.55,ZINC,thick=.52,drop=.33)
            fixture(w,(x-.64,4.07,z-.42),(x+.64,4.24,z+.42),WORK if sign<0 else AMBER)
        w.spot((x-sign*2,4.24,17.4),(x-sign*2,.15,18.1),cone=58,strength=390,color=COOL if sign<0 else WARM_LIGHT)
    w.light((0,3.8,5.1),10,COOL,30)
    # Update informational zone extents to the real walls/ceiling, not the
    # generic outpost's oversized boxes. Existing localized IDs preserved.
    for zone,(lo,hi) in zip(w.zones,[([-9,0,-8],[9,5,10]),([-8,0,10],[8,8.2,24]),
                                    ([-18,0,12],[-8,4.6,24]),([8,0,12],[HELIX_DECK.outer_edge,4.6,24])]):
        zone.update(min=lo,max=hi)
    w.zones[1]["name"]="{#driftline.zone.helix_exchange}"
    w.zones[2]["name"]="{#driftline.zone.sample_receiving}"
    infirmary(w)
    observation_gallery(w)
