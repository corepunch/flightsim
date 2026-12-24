"""Original, inhabited interiors. All dimensions in station-local metres (+Y up).
The luminous faces in these fixtures are real model surfaces with radiosity;
there is deliberately no substitute point-light in an individual fixture.
"""
from math import sin,cos,pi,hypot
from station_architecture import section,bulkhead
METAL='industrial/zinc'; STEEL='industrial/oxide'; TREAD='andromeda-floor/bridge'; CERAM='industrial/ceramic'; EDGE='andromeda-trim/edge'; AMBER='andromeda-lamp/guide-amber'; BLUE='andromeda-lamp/guide-blue'; WHITE='andromeda-lamp/work'; MAGENTA='lights/strip-magenta'

def fixture(w,role,lo,hi):
    strength={AMBER:9400,BLUE:12400,WHITE:8900,MAGENTA:10500,'andromeda-lamp/gate':8600}.get(role,740)
    w.mood['surface'].setdefault(role,strength);w.box(role,lo,hi)

def ceiling(w,x,y,z,length,role=WHITE):
    w.box(STEEL,(x-length/2-.16,y+.04,z-.27),(x+length/2+.16,y+.2,z+.27));fixture(w,role,(x-length/2,y-.035,z-.15),(x+length/2,y+.06,z+.15))

def rail_x(w,x0,x1,y,z):
    w.box(EDGE,(x0,y+.87,z-.061),(x1,y+1,z+.061)); w.box(METAL,(x0,y+.42,z-.045),(x1,y+.5,z+.045))
    n=max(1,int((x1-x0)/2.3));
    for i in range(n+1):
        x=x0+(x1-x0)*i/n; w.box(METAL,(x-.057,y,z-.065),(x+.057,y+.90,z+.065))

def rail_z(w,x,y,z0,z1):
    w.box(EDGE,(x-.059,y+.87,z0),(x+.059,y+1,z1));w.box(METAL,(x-.045,y+.42,z0),(x+.045,y+.5,z1));n=max(1,int((z1-z0)/2.3))
    for i in range(n+1):
        z=z0+(z1-z0)*i/n;w.box(METAL,(x-.06,y,z-.06),(x+.06,y+.90,z+.06))

def duct(w,x,y,z0,z1,r,m=METAL):
    section(w,[(x+r*cos(a*pi/4),y+r*sin(a*pi/4)) for a in range(8)],z0,z1,m)

def vessel(w,x,z,y0,y1,r,m):
    """Low-sided vertical pressure casing, with real bevel planes and planar UVs."""
    from build_interiors import scene_to_map
    ring=[(x+r*cos(pi*(i+.5)/4),z+r*sin(pi*(i+.5)/4)) for i in range(8)]
    def p(i,y,u,v): x,z=ring[i%8];return [*scene_to_map((x,y,z)),u,v]
    faces=[[p(i,y,ring[i][0]/3,ring[i][1]/3) for i in range(8)] for y in (y0,y1)]
    for i in range(8):
        width=2*r*sin(pi/8); faces.append([p(i,y0,0,y0/3),p(i+1,y0,width/3,y0/3),p(i+1,y1,width/3,y1/3),p(i,y1,0,y1/3)])
    w.solids.append({'material':m,'detail':True,'faces':faces})

def zone(w,id,lo,hi):w.zones.insert(0,{'name':'{#driftline.zone.'+id+'}','min':list(lo),'max':list(hi)})

def galley(w):
    # Two opposing entrances turn the exchange into a loop: public bench aisle
    # on the west, counter queue on the east. Beyond is not another hallway.
    w.room((-9,0,24),(9,5.25,36),'andromeda-floor/recovery',STEEL,STEEL,doors={'south':((-5.7,3.3,3.2),(5.7,3.3,3.2))},dress=False)
    for x in (-5.7,5.7):bulkhead(w,x,24.38,1.66,3.22)
    for x,z in [(-5.65,29),(-5.65,32.8),(-1.5,29),(-1.5,32.8)]:
        w.box(METAL,(x-.12,0,z-.53),(x+.12,.73,z+.53));w.box('industrial/foundry',(x-.78,.73,z-.9),(x+.78,.82,z+.9))
        for side in (-1,1):
            sx=x+side*1.14; w.box(STEEL,(sx-.21,.19,z-.75),(sx+.21,.47,z+.75));w.box('industrial/ochre',(sx-.18,.43,z-.74),(sx+.18,.53,z+.74));w.box(METAL,(sx-.1,0,z-.13),(sx+.1,.21,z+.13))
    # Three distinct 1.7 m stations. The shallow front panels face the queue,
    # not the floor: their visible luminous aperture is shielded by the hood.
    # Everything is counter-mounted or behind x=5.28, outside both aisle hulls.
    for i,z in enumerate((28,31.25,34.4)):
        w.box(STEEL,(5.5,0,z-.85),(8.64,.85,z+.85));w.box('industrial/foundry',(5.28,.85,z-.94),(8.68,.99,z+.94))
        w.box(STEEL,(5.94,2.18,z-.98),(8.65,2.62,z+.98));w.box('industrial/grate',(5.95,2.10,z-.88),(6.56,2.18,z+.88))
        # Slightly proud, warm front-glass section in deep matte oxide bezel.
        w.box('masonry/basalt',(5.83,2.13,z-.96),(5.97,2.61,z+.96))
        fixture(w,'andromeda-lamp/amber',(5.81,2.21,z-.79),(5.87,2.51,z+.79))
        # The task lens below remains separate: only it illuminates preparation.
        fixture(w,WHITE,(6.12,2.10,z-.64),(6.30,2.20,z+.64))
        w.box('industrial/zinc',(7.92,2.62,z-.30),(8.39,4.68,z+.30))
        if i==0:  # Wash station with actual dark basin and raised faucet.
            w.box('masonry/basalt',(5.54,.99,z-.49),(6.29,1.04,z+.49))
            for k in (-1,1):w.box(METAL,(5.48,1.0,z+k*.53-.045),(6.34,1.1,z+k*.53+.045))
            w.box(METAL,(6.39,.99,z+.2),(6.48,1.53,z+.29));w.box(METAL,(6.13,1.45,z+.2),(6.48,1.54,z+.29))
        elif i==1:  # Lidded octagonal soup kettles, handles silhouette above lids.
            for q in (-.43,.43):
                vessel(w,6.20,z+q,1.0,1.42,.34,METAL);vessel(w,6.20,z+q,1.42,1.48,.37,'industrial/foundry')
                w.box('masonry/basalt',(6.16,1.48,z+q-.10),(6.24,1.55,z+q+.10))
        else:  # Open serving shelf with two tray levels and an overhanging rail.
            for q in (-.70,.70):w.box(METAL,(6.1,.99,z+q-.04),(6.18,1.79,z+q+.04))
            w.box(METAL,(5.75,1.37,z-.75),(6.47,1.44,z+.75));w.box(METAL,(5.75,1.70,z-.75),(6.47,1.77,z+.75))
    w.box('industrial/foundry',(6.85,.99,32.12),(8.62,2.25,32.39)); w.box(METAL,(-8.66,.08,34.9),(1.6,.57,35.65))
    # Dining booths are dark; a single shaded pool marks the middle table.
    # The three counter task lamps across the aisle remain independently bright.
    ceiling(w,-2.05,4.35,30.1,1.76,WHITE)
    for x in (-6,0,6):fixture(w,AMBER,(x-1.6,2.8,35.7),(x+1.6,2.95,35.83))
    for z in (26.1,34.6):w.rib_x(z,-8.7,8.7,5.10,drop=.42)
    w.place('Sign',(-5.65,1.1,25.9),yaw=3.1416,sign='CREW MESS');w.place('Sign',(5.6,1.1,25.9),yaw=3.1416,sign='GALLEY');zone(w,'mess',(-9,0,24),(9,5.25,36))

def filtration(w):
    # Walk over the tanks, not over a painted dark rectangle. The two maintenance
    # landings and transverse grated deck form a real return path to the exchange.
    w.room((-11,-2.8,26),(11,6.6,40),'industrial/oxide',CERAM,STEEL,doors={'south':((-6,3.4,6.10),(6,3.4,6.10))},dress=False)
    for x in (-6,6):
        w.box('andromeda-floor/service-lane',(x-1.72,-.3,25.8),(x+1.72,0,37.4));bulkhead(w,x,27,1.7,3.35)
        for s in (-1,1):rail_z(w,x+1.72*s,0,27.2,33.3)
    w.box(TREAD,(-4.3,-.24,33.3),(4.3,0,36.4));rail_x(w,-4.25,4.25,0,33.3);rail_x(w,-4.25,4.25,0,36.4)
    for x in (-2.35,2.35):
        vessel(w,x,29.8,-2.8,-.25,1.42,'industrial/oxide');vessel(w,x,29.8,-.27,-.06,1.52,METAL);vessel(w,x,29.8,-.06,.08,1.17,'industrial/grate')
    for x in (-9.25,9.25):
        for y in (1.45,2.33):
            duct(w,x,y,27,38.5,.30,CERAM)
            for z in (28.8,34.7,37.35):duct(w,x,y,z,z+.23,.39,METAL)
        for z in (28.2,32,36.8):fixture(w,BLUE,(x-.3,-1.4,z-.67),(x+.3,-1.17,z+.67))
    for x in (-6,6):ceiling(w,x,5.54,34.75,2.78,WHITE)
    fixture(w,AMBER,(-2.2,1.78,39.70),(2.2,2.02,39.84));w.place('Sign',(-6,1.25,26.8),yaw=3.1416,sign='FILTER DECK');zone(w,'filter',(-11,-2.8,26),(11,6.6,40))

def foundry(w):
    # Lateral reveal to a two-storey crucible service bay. The crossing passes
    # in front of three tapered hearth throats; the solid deck stays to one side.
    w.room((-24,-2.0,26),(-8,8.0,39.5),'industrial/oxide','masonry/basalt','industrial/oxide',doors={'south':((-18.0,3.2,5.35),)},dress=False)
    w.box(TREAD,(-20,-.26,25.8),(-16,0,37));w.box('andromeda-floor/work-pad',(-23.6,-.26,35.2),(-10,0,38.9));rail_z(w,-16,0,26.7,35.1);rail_x(w,-16,-10,0,35.2)
    for z in (28.4,32.0,35.6):
        x=-11.72;vessel(w,x,z,-2,2.12,1.63,'industrial/oxide');vessel(w,x,z,2.12,2.52,1.37,METAL);vessel(w,x,z,2.52,5.48,1.12,'industrial/ochre');vessel(w,x,z,5.48,5.85,1.33,METAL);vessel(w,x,z,5.85,7.42,.79,'industrial/oxide')
        for y in (.70,1.3,1.90):fixture(w,AMBER,(-13.23,y,z-.43),(-13.10,y+.16,z+.43))
    for z in (27.9,33.7,38.4): w.rib_x(z,-23.7,-8.3,7.88,drop=.38);ceiling(w,-19.3,6.9,z,2.7,BLUE)
    w.place('Sign',(-18.2,1.08,26.65),yaw=3.1416,sign='FURNACE FLOOR');zone(w,'furnace',(-24,-2.0,26),(-8,8,39.5))

def customs(w):
    # Overscale portal behind the actual docked craft, with heavy asymmetrical
    # counterweights and lateral clerestories outside its flight clearance.
    for z in (24.0,37.6):
        for s in (-1,1):
            section(w,[(s*22.2,0),(s*23.4,0),(s*23.4,12.25),(s*22.2,11.22)],z-.43,z+.43,'industrial/oxide')
            section(w,[(s*22.2,11.22),(s*23.4,12.25),(s*15.0,15.10),(s*13.9,14.55)],z-.43,z+.43,METAL)
            fixture(w,AMBER,(s*22.80-.13,2.1,z-.53),(s*22.80+.13,8.2,z-.43))
    # Passenger/cargo paths diverge at the customs hall; the light spill is
    # strongest at the occupied desks, not uniformly down the entire hangar.
    for s in (-1,1):
        x=s*8.15;w.box(STEEL,(x-.76,0,73.45),(x+.76,.91,75.2));w.box(CERAM,(x-.92,.91,73.34),(x+.92,1.03,75.3));fixture(w,WHITE,(x-.66,1.07,75.06),(x+.66,1.26,75.17));ceiling(w,x,5.16,74.5,2.25,WHITE)
    w.place('Sign',(-7.3,1.02,72.4),yaw=3.1416,sign='CUSTOMS');zone(w,'customs',(-12,0,71),(12,4.5,76.8))

def flightdeck(w):
    # The small freighter gets narrow avionics shoulders and a warm working
    # bridge, deliberately distinct from the main station's blue 16-m canopy.
    for s in (-1,1):
        x=s*1.49
        for y,r in ((1.61,.12),(2.47,.16)):
            duct(w,x,y,16.0,21.54,r,STEEL)
            for z in (16.15,19.5,21.15):duct(w,x,y,z,z+.17,r+.055,METAL)
        for z in (16.62,20.23):
            xx=s*1.44;fixture(w,BLUE,(xx-.065,1.88,z-.34),(xx+.065,2.29,z+.34))
        for z in (7.4,11.8):
            x2=s*4.43;w.box(METAL,(x2-.30,.7,z-.85),(x2+.30,2.45,z+.85));fixture(w,AMBER,(x2-.30,1.32,z-.87),(x2+.30,1.46,z-.80))
    # Protected lamps over the cargo lashing rails. Opposed solid side cheeks
    # and lower returns catch the light; there is no 2 m² emitter facing the
    # centreline. The dark middle aisle leads toward the bright amber hatch.
    for side in (-1,1):
        for z in (7.55,11.50):
            x=side*4.74; front=x-side*.17
            w.box(STEEL,(x-.19,2.38,z-.66),(x+.19,2.78,z+.66))
            fixture(w,WHITE,(front-.035,2.49,z-.36),(front+.035,2.61,z+.36))
            cheek=x-side*.24
            w.box(STEEL,(cheek-.075,2.34,z-.67),(cheek+.075,2.46,z+.67))
            w.box(STEEL,(cheek-.075,2.64,z-.67),(cheek+.075,2.78,z+.67))
            for zz in (z-.62,z+.62):
                w.box(STEEL,(cheek-.10,2.38,zz-.056),(cheek+.10,2.76,zz+.056))
        x=side*2.40
        w.box(STEEL,(x-.75,2.35,28.98),(x+.75,2.94,29.13))
        fixture(w,AMBER,(x-.64,2.41,28.89),(x+.64,2.86,29.01))
    for x in (-2.15,2.15):ceiling(w,x,3.28,27.35,1.20,AMBER)
    zone(w,'ramp',(-2.4,0,-1),(2.4,3.8,5.2));zone(w,'hold',(-5,.7,5.2),(5,3.8,15.2));zone(w,'bridge',(-3.6,.7,22.2),(3.6,3.6,30.2))
    w.place('Sign',(0,1.00,21.75),yaw=3.1416,sign='FLIGHT DECK');zone(w,'avionics',(-1.8,.7,15.2),(1.8,3.4,22.2))

SIGN_LABELS=('CUSTOMS','CREW MESS','GALLEY','FILTER DECK','FURNACE FLOOR','FLIGHT DECK')
ZONE_NAMES={'customs':'Port Customs','mess':'Crew Mess & Galley','filter':'Water Reclamation','furnace':'Furnace Service Floor','avionics':'Avionics Trunk'}

def arrival(w):
    # All features are landward of the airlock and offset from the personnel
    # aisle: they never change a craft aperture or a station-local transform.
    if w.name == "sluice":
        # Paired octagonal water mains feed a tall, dominant valve stack along
        # the port wall. Crest of the far portal, not deep space, is the beacon.
        for x,y,r in ((-8.6,1.38,.49),(-8.6,2.64,.32)):
            duct(w,x,y,-4.8,8.05,r,CERAM)
            for z in (-3.6,.5,4.6,7.15):duct(w,x,y,z,z+.28,r+.10,METAL)
        for z in (-3.4,1.2,5.75):
            w.box(STEEL,(4.38,.26,z-.97),(4.79,1.42,z+.97))
            fixture(w,BLUE,(4.27,.39,z-.83),(4.40,1.29,z+.83))
        for x in (-3.6,3.6):fixture(w,WHITE,(x-.24,2.11,9.52),(x+.24,3.11,9.67))
    elif w.name == "cinder":
        # Offset forge exhaust stacks with glowing side-access inspection
        # hatches; asymmetrical mass on the inside of a freight turn.
        for x,z,r in ((-7.5,-3.3,1.17),(-7.3,1.8,.89),(-7.6,6.0,.62)):
            vessel(w,x,z,0,2.65,r,'industrial/oxide');vessel(w,x,z,2.65,2.99,r+.08,METAL)
            vessel(w,x,z,2.99,4.84,r*.64,'industrial/ochre')
            fixture(w,AMBER,(x+r-.16,.86,z-.50),(x+r+.02,2.02,z+.50))
        for x in (4.8,7.6):ceiling(w,x,4.28,-.85,2.13,AMBER)
    elif w.name == "freeport":
        # Public canopy with perforated fascia & counter lighting. The visitor
        # sees a bright angled silhouette spanning from one market stall,
        # not another symmetrical bunker hatch.
        for z in (-3.6,.92,5.5):
            section(w,[(-8.9,3.25),(-3.2,3.66),(-3.2,3.95),(-8.9,3.89)],z-1.42,z+1.42,STEEL)
            fixture(w,MAGENTA,(-6.40,3.26,z-.98),(-3.72,3.49,z+.98))
        w.box(CERAM,(-8.32,.19,2.8),(-7.41,.84,7.43))
        for z in (4.1,6.08):fixture(w,WHITE,(-7.48,.43,z-.53),(-7.32,.63,z+.53))
