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

def vessel(w,x,z,y0,y1,r,m,*,collision_only=False):
    """Low-sided vertical pressure casing, with real bevel planes and planar UVs."""
    from build_interiors import scene_to_map
    ring=[(x+r*cos(pi*(i+.5)/4),z+r*sin(pi*(i+.5)/4)) for i in range(8)]
    def p(i,y,u,v): x,z=ring[i%8];return [*scene_to_map((x,y,z)),u,v]
    faces=[[p(i,y,ring[i][0]/3,ring[i][1]/3) for i in range(8)] for y in (y0,y1)]
    for i in range(8):
        width=2*r*sin(pi/8); faces.append([p(i,y0,0,y0/3),p(i+1,y0,width/3,y0/3),p(i+1,y1,width/3,y1/3),p(i,y1,0,y1/3)])
    w.solids.append({'material':m,'detail':True,'faces':faces,**({'collisionOnly':True} if collision_only else {})})

def zone(w,id,lo,hi):w.zones.insert(0,{'name':'{#driftline.zone.'+id+'}','min':list(lo),'max':list(hi)})

def galley(w):
    # Two opposing entrances turn the exchange into a loop: public bench aisle
    # on the west, counter queue on the east. Beyond is not another hallway.
    # Same exact shell, door cuts and deck as the original mess. The dining
    # side alone has a washable lower liner and dark skirting; the galley
    # retains the industrial finish. No extra wall inset into the walkway.
    w.box('andromeda-floor/recovery',(-9,-.4,24),(9,0,36),detail=False)
    w.box(STEEL,(-9,5.25,24),(9,5.65,36))
    for lo,hi,material in ((0,.22,STEEL),(.22,2.0,'industrial/skirting'),
                            (2.0,2.16,STEEL),(2.16,5.25,STEEL)):
        w.wall_x(-9,24,36,lo,hi,material)
        w.wall_z(36,-9,.60,lo,hi,material)
    w.wall_z(36,.60,9,0,5.25,STEEL)
    w.wall_x(9,24,36,0,5.25,STEEL)
    w.wall_z(24,-9,9,0,5.25,STEEL,((-5.7,3.3,3.2),(5.7,3.3,3.2)))
    for x in (-5.7,5.7):bulkhead(w,x,24.38,1.66,3.22)
    from station_mess import fit_out,dining_furniture
    dining_furniture(w)
    fit_out(w)
    # Dining booths are dark; a single shaded pool marks the middle table.
    # The three counter task lamps across the aisle remain independently bright.
    ceiling(w,-2.05,4.35,30.1,1.76,WHITE)
    for x in (-6,0,6):fixture(w,AMBER,(x-1.6,2.8,35.7),(x+1.6,2.95,35.83))
    for z in (26.1,34.6):w.rib_x(z,-8.7,8.7,5.10,drop=.42)
    w.place('Sign',(-5.65,1.1,25.9),yaw=3.1416,sign='CREW MESS');w.place('Sign',(5.6,1.1,25.9),yaw=3.1416,sign='GALLEY');zone(w,'mess',(-9,0,24),(9,5.25,36))

def filtration(w):
    # Walk over the tanks, not over a painted dark rectangle. The two maintenance
    # landings and transverse grated deck form a real return path to the exchange.
    from station_filtration import fit_out,shared_wall_openings
    w.room((-11,-2.8,26),(11,6.6,40),'industrial/oxide',CERAM,STEEL,doors={'south':shared_wall_openings(-2.8)},dress=False)
    for x in (-6,6):
        w.box('andromeda-floor/service-lane',(x-1.72,-.3,25.8),(x+1.72,0,37.4));bulkhead(w,x,27,1.7,3.35)
        for s in (-1,1):rail_z(w,x+1.72*s,0,27.2,33.3)
    w.box(TREAD,(-4.3,-.24,33.3),(4.3,0,36.4));rail_x(w,-4.25,4.25,0,33.3);rail_x(w,-4.25,4.25,0,36.4)
    for x in (-2.35,2.35):
        vessel(w,x,29.8,-2.8,-.25,1.42,'industrial/oxide');vessel(w,x,29.8,-.27,-.06,1.52,METAL);vessel(w,x,29.8,-.06,.08,1.17,'industrial/grate')
    fit_out(w)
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
    # Same exact original room volume and doorway, with a washable steel
    # service band around the actual controls. It occupies the original wall
    # thickness, not a second fake bright panel or altered walking clearance.
    w.box('industrial/oxide',(-24,-2.4,26),(-8,-2,39.5),detail=False)
    w.box('industrial/oxide',(-24,8,26),(-8,8.4,39.5))
    for lo,hi,mat in ((-2,.12,'masonry/basalt'),(.12,2.65,'industrial/skirting'),(2.65,8,'masonry/basalt')):
        w.wall_x(-24,26,39.5,lo,hi,mat)
    w.wall_x(-8,26,39.5,-2,8,'masonry/basalt')
    w.wall_z(26,-24,-8,-2,8,'masonry/basalt',((-18.0,3.2,5.35),))
    w.wall_z(39.5,-24,-8,-2,8,'masonry/basalt')
    w.box(TREAD,(-20,-.26,25.8),(-16,0,37));w.box('andromeda-floor/work-pad',(-23.6,-.26,35.2),(-10,0,38.9));rail_z(w,-16,0,26.7,35.1);rail_x(w,-16,-10,0,35.2)
    for z in (28.4,32.0,35.6):
        x=-11.72
        # Keep the original five physical convex bands. Their actual render
        # shell is the independently editable normal-preserving Scener model.
        for y0,y1,r,mat in ((-2,2.12,1.63,'industrial/oxide'),(2.12,2.52,1.37,METAL),(2.52,5.48,1.12,'industrial/ochre'),(5.48,5.85,1.33,METAL),(5.85,7.42,.79,'industrial/oxide')):
            vessel(w,x,z,y0,y1,r,mat,collision_only=True)
        w.place('FurnaceCrucible',(x,-2,z),yaw=-pi/2)
        for y in (.70,1.3,1.90):fixture(w,AMBER,(-13.23,y,z-.43),(-13.10,y+.16,z+.43))
    for z in (27.9,33.7,38.4): w.rib_x(z,-23.7,-8.3,7.88,drop=.38);ceiling(w,-19.3,6.9,z,2.7,BLUE)
    # Real close task sources, physically mounted above the human service
    # route. The previous high distant blue guide lights alone left the
    # actual enamel and panel faces almost unreadably dark. The broad room
    # ambient and furnace emissive strengths are unchanged; these shaded
    # lenses create local readable pools and genuine baked cast shadows.
    for z in (29.8,36.55):
        x,y=-18.25,3.42
        for off in (-.43,.43):w.box(METAL,(x+off-.06,y+.18,z-.065),(x+off+.06,7.50,z+.065))
        ceiling(w,x,y,z,1.32,WHITE)
        for side in (-1,1):w.box(STEEL,(x-.83,y-.01,z+side*.19-.05),(x+.83,y+.13,z+side*.19+.05))
    for z in (37.30,35.00):  # actual service deck panel / tool board
        # Short overhanging real wall-lamp hood covers the backside, a narrow
        # lens below lights the owner-facing work panel rather than the roof.
        w.box(STEEL,(-23.795,2.89,z-.67),(-23.07,3.08,z+.67))
        fixture(w,WHITE,(-23.55,2.84,z-.54),(-23.19,2.94,z+.54))
        w.box(METAL,(-23.22,2.84,z-.66),(-23.10,3.04,z+.66))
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

SIGN_LABELS=('CUSTOMS','CREW MESS','GALLEY','FILTER DECK','WATER RECLAIM','FURNACE FLOOR','FLIGHT DECK')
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
