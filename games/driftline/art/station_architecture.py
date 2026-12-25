"""Station-local industrial spaces. SceneKit metres, +Y up, +Z into the dock.

Real floors are partitioned by function; openings are absent brushes, never
painted holes. The same convex shells are rendered, lightmapped and collided.
"""
from math import hypot
FRAME='industrial/zinc'
TREAD='andromeda-floor/bridge'
EDGE='andromeda-trim/edge'

def section(w,outline,z0,z1,material):
    """Sweep a convex cross section in XY along scene +Z, with real bevel planes."""
    from build_interiors import scene_to_map
    front=[scene_to_map((x,y,z0)) for x,y in outline]
    back=[scene_to_map((x,y,z1)) for x,y in outline]
    faces=[front,back]+[[front[i],front[(i+1)%len(front)],back[(i+1)%len(front)],back[i]] for i in range(len(front))]
    def uv(p,i):
        if i<2:return (p[0]/4,p[2]/4)
        a,b=outline[i-2],outline[(i-1)%len(outline)]
        dx,dy=b[0]-a[0],b[1]-a[1]
        return ((p[0]*dx+p[2]*dy)/hypot(dx,dy)/4,-p[1]/4)
    w.solids.append({'material':material,'detail':True,'faces':[[[*p,*uv(p,i)] for p in face] for i,face in enumerate(faces)]})

def bulkhead(w,cx,z,half,height,y=0):
    """Open octagonal portal with structural shoulders; counters cannot block the centre."""
    for side in (-1,1):
        a,b=sorted((cx+side*half,cx+side*(half+.3)))
        w.box(FRAME,(a,y,z-.19),(b,y+height,z+.19))
        q=[(cx+side*half,y+height-.84),(cx+side*half,y+height),(cx+side*(half-.84),y+height)]
        section(w,q,z-.19,z+.19,FRAME)
    w.box(FRAME,(cx-half,y+height,z-.2),(cx+half,y+height+.18,z+.2))
    w.lamp((cx-half+.24,y+height-.18,z-.24),(cx+half-.24,y+height-.07,z-.18),w.mood['strip'],intensity=350)

def dock(w,gate,width,inside):
    h=width/2
    # Compact mooring arms extend the sealed compiler sky hull beyond the
    # approach, without placing an invisible wall across the actual aperture.
    for sign in (-1,1):
        x=sign*(h+2.8)
        w.box(FRAME,(x-.33,1.3,gate-30),(x+.33,1.82,gate+.1))
        for dz in (3.4,11.4,19.4,27.4):
            w.lamp((x-.27,1.83,gate-dz-.36),(x+.27,2.0,gate-dz+.36),w.mood['strip'],intensity=370)
    return dict(space='stationLocalMetresYUp',center=[0,6,gate],outward=[0,0,-1],
                min=[-h,0,gate],max=[h,12,gate],exterior=[0,6,gate-16],interior=[0,6,inside])

def berth_workbank(w,side,z,wall,length=2.8):
    """Shielded downward/inward service luminaire outside the actual hull lane.

    Bright lens is real convex geometry, with its own chart on the exposed
    angled face. Housing, lip and wall shield backward/upward spill; no extra
    unmounted point or spot and no change to global station ambient.
    """
    WORK='andromeda-lamp/work';SHELL='industrial/oxide'
    w.mood['surface'].setdefault(WORK,8900)
    def xy(outline):return [(side*(wall-u),y)for u,y in outline]
    # Authored outer limit 1.35m from side wall, y4.35..5.82. All
    # actual parked pads end farther inward; transfer is above this hood.
    a,b=.37,1.28;bottom,top=4.35,5.72
    section(w,xy(((-.08,bottom),(-.08,top),(b,top),(a,bottom))),z-length/2-.20,z+length/2+.20,SHELL)
    rise=top-bottom;run=b-a;norm=hypot(rise,run);nu,ny=rise/norm,-run/norm
    def on(y):return (a+(y-bottom)*run/rise,y)
    low,high=on(4.57),on(5.45)
    def offset(p,d):return (p[0]+nu*d,p[1]+ny*d)
    # Front side is the real tilted luminous rectangle. Its rear only
    # overlaps the shell by 15mm, front extends 85mm into clear space.
    lens=[offset(low,.085),offset(high,.085),offset(high,-.015),offset(low,-.015)]
    section(w,xy(lens),z-length/2,z+length/2,WORK)
    # Exact lens UV, unlike stretching a room's repeating wall chart across
    # a luminaire. Other little edges retain the usual physical face UV.
    front=w.solids[-1]['faces'][2]
    for p in front:
        p[3]=(-p[1]-(z-length/2))/length
        p[4]=(p[2]-lens[0][1])/(lens[1][1]-lens[0][1])
    lo,hi=sorted((side*(wall-1.35),side*(wall-.16)))
    w.box(FRAME,(lo,5.68,z-length/2-.24),(hi,5.82,z+length/2+.24))

def shielded_service_bank(w,x,z,bottom=11.94,roof=14.05):
    """Narrow suspended inspection lens with physical lateral glare skirts.

    Measured satellite hangars are much narrower than Drift. A broad source
    illuminated the central lane strongly, defeating the intended local pool.
    The lens is a physically smaller 1.2 x 3.1m practical. Its 28cm downward
    side skirts screen off-axis spill while leaving the real downward face.
    """
    work='andromeda-lamp/work'
    w.mood['surface'].setdefault(work,8900)
    y=lambda d:bottom+d
    w.box('industrial/oxide',(x-.84,y(.12),z-1.80),(x+.84,y(.44),z+1.80))
    w.box('industrial/zinc',(x-.84,y(-.28),z-1.80),(x-.60,y(.23),z+1.80))
    w.box('industrial/zinc',(x+.60,y(-.28),z-1.80),(x+.84,y(.23),z+1.80))
    for sign in (-1,1):
        zv=z+sign*1.675
        w.box('industrial/zinc',(x-.60,y(-.12),zv-.125),(x+.60,y(.23),zv+.125))
        for dx in (-.68,.68):
            w.box('industrial/zinc',(x+dx-.09,y(.43),zv-.09),(x+dx+.09,roof,zv+.09))
    w.box(work,(x-.60,bottom,z-1.55),(x+.60,y(.14),z+1.55))
    for p in w.solids[-1]['faces'][4]:
        p[3]=(p[0]-(x-.60))/1.2
        p[4]=(-p[1]-(z-1.55))/3.1

def outpost_berth(w,personnel):
    # The former personnel turnstile at -8 is not a ship portal.
    w.room((-16,0,-44),(16,14,-8),'andromeda-floor/loading-lane',w.mood['wall'],'industrial/oxide',
           doors={'south':((0,24,12),),'north':((0,personnel,3.2),)},dress=False)
    for z in (-37,-24,-12):
        # Suspended equipment never intrudes into the 24 x 12m clear gate.
        w.rib_x(z,-15.6,15.6,13.8,thick=.23,drop=.34)
        for side in (-1,1):
            x=side*14.9
            w.lamp((x-.4,4.0,z-.9),(x+.4,4.22,z+.9),intensity=740)
            w.light((side*12,5.2,z),12,w.mood['cool'],760)
    # Measured low-grid satellite bays use true wall and narrow suspended
    # work practicals. Helix has independent calibrated clinical lighting.
    if w.name in ('cinder','sluice','freeport'):
        for side in (-1,1):
            for z in (-19.5,-34.2):berth_workbank(w,side,z,16.0)
        for x in (-8.1,8.1):
            for z in (-19.5,-34.2):shielded_service_bank(w,x,z)
    for x in (-6.5,6.5):
        w.box('andromeda-trim/cargo',(x-.15,.0,-43.1),(x+.15,.05,-12))
    w.docking_portal=dock(w,-44,24,-25)
    w.docking_portal.update(berthBounds={"min":[-16.2,-.4,-44.2],"max":[16.2,14.4,-7.8]},mooringEndZ=-74)
    bulkhead(w,0,-8.6,personnel/2,3.28)
    w.zones.append({'name':'{#driftline.zone.hangar}','min':[-16,0,-44],'max':[16,14,-8]})

def exchange_loop(w):
    # Short, dark maintenance turning onto a broad, brightly edged suspended
    # bridge. The north gallery joins the exchange at two separated doors.
    for x in (-10,10):
        w.room((x-2.25,0,86),(x+2.25,3.9,93),'andromeda-floor/pressure','industrial/oxide','industrial/zinc',
               doors={'south':((x,3.4,3.1),),'north':((x,3.4,3.1),)},dress=False)
        bulkhead(w,x,90.4,1.74,3.1)
    w.room((-14,-2.8,93),(14,7.2,107),'industrial/oxide','industrial/oxide','industrial/oxide',
           doors={'south':((-10,3.4,6.0),(10,3.4,6.0))},dress=False)
    # A true 2.8m drop below the deck, with lowered equipment and observation
    # rails. The two landings turn 90 degrees onto the transverse bridge.
    for side in (-1,1):
        x=10*side
        w.box('andromeda-floor/recovery',(x-2.25,-.28,93),(x+2.25,0,102))
        for dx in (-2.25,2.25):
            for zu,zv in ((93.2,98.05),(101.95,101.99)):
                if zv-zu<.05:continue
                xx=x+dx;w.box(EDGE,(xx-.06,.82,zu),(xx+.06,1.0,zv))
                w.box(FRAME,(xx-.06,0,zu),(xx+.06,.84,zu+.1))
        for z in (95.3,104.1):
            px=side*4.4
            w.box('industrial/ochre',(px-1.6,-2.8,z-1.2),(px+1.6,-1.85,z+1.2))
            w.box('industrial/grate',(px-1.3,-1.85,z-.94),(px+1.3,-1.62,z+.94))
            w.lamp((px-1.1,-1.56,z-.65),(px+1.1,-1.42,z-.45),w.mood['lamp'],intensity=650)
    w.box(TREAD,(-7.75,-.29,98),(7.75,0,102))
    for z in (98,102):
        w.box(EDGE,(-7.75,.8,z-.08),(7.75,1,z+.08))
        for x in (-7.68,-3.65,0,3.65,7.68):
            w.box(FRAME,(x-.07,0,z-.07),(x+.07,.82,z+.07))
    for z in (96,104):
        w.rib_x(z,-13.6,13.6,7.0,thick=.20,drop=.45)
    w.light((0,3.1,100),14,w.mood['cool'],1200)
    w.zones.append({'name':'{#driftline.zone.exchange}','min':[-14,-2.8,86],'max':[14,7.2,107]})
