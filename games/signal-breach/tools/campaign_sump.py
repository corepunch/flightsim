"""Original 05 Sump prototype. One compact cell authoring plan drives real BSP,
terrain and collision. The two deep reservoir beds are gaps, not arena floor.
The lower dry bypass is a permanently open physical access throat, not a moving door.
"""
from itertools import product
from collections import defaultdict
from campaign_thermal import lifted_art

STENCILS={
 'A':('sump-lock','DRY LOCK',(.75,.90,.86)),
 'B':('sump-intake','INTAKE',(.86,.95,.79)),
 'D':('sump-relay','FILTER RELAY',(.72,.93,.87)),
 'E':('sump-gauge','EAST GAUGE',(.75,.90,.85)),
 'F':('sump-dewater','DEWATER',(.94,.80,.53)),
 'H':('sump-return','RETURN PUMP',(.74,.93,.82)),
}
def design(goals):
    # Distinct fixed geometry, not repeated box template.
    w,h=46,42
    center={'A':(7,35),'B':(7,20),'C':(7,8),'D':(24,9),'E':(38,8),'F':(39,25),'G':(38,35),'H':(23,34),'I':(14,35)}
    cells={};cover={};elev={};stairs={}
    def area(x,z,X,Z,fl,H=0,notches=False):
        for i,j in product(range(x,X+1),range(z,Z+1)):
            if notches and i in (x,X) and j in (z,Z):continue
            cells[i,j]=fl;elev[i,j]=H
    def step(x,z,X,Z,code,dx,dz):
        area(x,z,X,Z,'bridge',code)
        for i,j in product(range(x,X+1),range(z,Z+1)):stairs[i,j]=(dx,dz)
    def fit(x,z,X,Z,key):
        for i,j in product(range(x,X+1),range(z,Z+1)):cover[i,j]=(key,0)
    # Bent wet access and lower intake.
    area(4,32,10,38,'industrial/ceramic',notches=True)
    area(6,27,8,31,'service-lane')
    # Actual pressure wall bay, adjacent to the narrower inbound passage.
    cells.pop((8,31));elev.pop((8,31))
    area(4,24,8,27,'industrial/zinc')
    area(4,23,6,24,'service-lane')
    area(3,17,11,23,'industrial/foundry',notches=True)
    area(6,14,8,16,'service-lane')
    step(6,13,8,13,2,0,-1)
    area(6,12,8,12,'industrial/grate',4)
    area(3,5,11,11,'industrial/zinc',4,True)
    # Actual staggered catwalk with a widened, raised relay tower. The
    # gallery abuts and overlooks the real water surface directly.
    area(9,10,19,12,'industrial/grate',4)
    area(18,9,21,11,'work-pad',4)
    step(22,9,22,11,6,1,0)
    area(23,9,27,11,'industrial/grate',8)
    area(20,5,28,8,'industrial/ceramic',8,True)
    # The stair runs east/west; its high tower side cannot form a sideways
    # 30cm step onto a middle tread. A real recessed wall closes that seam.
    cells.pop((22,8));elev.pop((22,8))
    area(25,9,27,12,'industrial/zinc',8)
    area(23,12,24,12,'industrial/zinc',8)
    area(28,10,34,12,'industrial/grate',8)
    area(35,5,42,12,'industrial/ceramic',8,True)
    area(37,13,39,13,'industrial/grate',8)
    for z,H in ((14,6),(15,4),(16,2)):step(37,z,39,z,H,0,-1)
    area(36,17,40,18,'service-lane')
    # A true large inspection baffle breaks the previous uninteresting
    # straight sight lane from the stairs to the heavy guard. Two dry flank
    # routes have real 3+ tile width so the 2x2 opponent can pursue.
    area(35,19,43,22,'industrial/foundry')
    for z in range(19,23):
        cells[35,z]=cells[43,z]='industrial/grate'
    fit(38,20,39,21,'sump-baffle')
    # Lower dewatering machinery. A wide guard starts in a real regional
    # space, on one level, with a large enough actual collision sweep.
    area(35,22,42,30,'industrial/foundry',0,True)
    area(37,31,39,31,'service-lane')
    area(34,32,42,38,'industrial/zinc',0,True)
    area(28,33,33,35,'service-lane')
    area(19,31,27,38,'industrial/foundry',0,True)
    area(17,34,18,36,'service-lane')
    area(12,33,16,37,'industrial/ceramic',0,True)
    area(11,34,11,36,'service-lane')
    # Lower bypass and real deep water surfaces. The intervening narrow
    # inspection pier offers an alternate route (not a large floor arena).
    area(12,21,21,23,'industrial/grate')
    area(22,13,24,30,'industrial/grate')
    area(23,13,23,30,'industrial/zinc')
    area(25,21,34,23,'industrial/grate')
    area(22,21,24,23,'industrial/zinc')
    area(23,21,23,23,'service-lane')

    area(12,13,21,20,'water-pit',0,True)
    # A true dry valve bay and wet well are separated by a sealed physical
    # bulkhead, not a misleading open pool edge across the dry workroom.
    # Three dry-side valve mounts penetrate the actual boundary.
    for z in range(17,21):cells.pop((12,z),None);elev.pop((12,z),None)
    for x in (10,11):
        for z in range(17,20):
            if (x,z) in cells:cells[x,z]='industrial/zinc'
    area(25,13,34,20,'water-pit',0,True)
    # Two distinct inspection alcoves along the actual lower water edge.
    area(21,17,21,19,'work-pad')
    area(25,18,25,20,'industrial/zinc')
    fit(21,18,21,18,'valve')
    fit(25,19,25,19,'valve')
    # Distinct equipment envelopes and materials; all lie at true support.
    fit(4,19,6,19,'sump-pump')
    fit(9,20,10,20,'sump-control')
    fit(4,7,5,8,'sump-filter')
    fit(9,7,10,7,'sump-control')
    fit(24,7,25,7,'sump-relay')
    area(23,7,25,8,'industrial/grate',8)
    fit(36,6,37,6,'sump-gauge')
    fit(40,8,41,9,'sump-filter')
    fit(35,24,36,24,'sump-control')
    fit(38,28,40,28,'sump-pump')
    fit(35,29,36,29,'sump-bench')
    fit(35,35,36,35,'sump-bench')
    fit(40,35,41,35,'sump-bench')
    fit(20,33,21,33,'sump-control')
    # The return room looked like duplicate tiny desks instead of a
    # functioning pump control centre; give it its own true machine bank.
    fit(24,32,26,32,'sump-pump')
    area(24,33,26,33,'industrial/grate')
    # The visible rear workshop wall is a spare-parts store, not another
    # empty chamber with low boxes obscured by the cutaway foreground.
    fit(35,33,36,33,'sump-stock')
    area(35,34,36,34,'work-pad')
    fit(25,36,26,36,'sump-bench')
    fit(5,35,5,35,'case');fit(9,36,9,36,'sump-safety')
    # A dedicated dry-pressure landing: darker lane/warm guide trim
    # channels visitors to the real hatch; circular pressure plates occur
    # only at the actual seal instead of patterning the entire room.
    for x in (6,7,8):
        for z in range(34,38):cells[x,z]='service-lane'
    for x in (8,9):
        for z in (32,33):cells[x,z]='industrial/zinc'
    cells[9,32]='pressure'
    for z in (33,34):cells[5,z]='industrial/grate'
    # Explicit goal markers at actual console control positions.
    for a,kind,_ in goals:
        if kind!='use':continue
        x,z=center[a]
        cover[x+1,z]=('console',0)
    for (x,z),key in list(cells.items()):
        if key=='water-pit':continue
        # Work zones from actual plan, separate floor texture not decals.
        if (x,z) in cover and key not in ('bridge','industrial/grate'):cells[x,z]='work-pad'
        if x in (6,7,8) and z in (18,19,20,21):cells[x,z]='intake'
        if 21<=x<=24 and 33<=z<=35:cells[x,z]='work-pad'
    # Structural boundaries. Do not cut off sight into the reservoir by
    # placing a wall between its deep bed and the adjacent elevated walk.
    walls={}
    for (x,z),fl in cells.items():
        for dx,dz in ((0,-1),(1,0),(0,1),(-1,0)):
            p=x+dx,z+dz
            if p in cells:continue
            R=min(center,key=lambda a:abs(center[a][0]-p[0])+abs(center[a][1]-p[1]))
            walls[p]='ceramic' if R in 'ADEI' else 'oxide' if R in 'BF' else 'zinc'
            elev[p]=max(elev.get(p,0),elev[x,z])
    assert set(cover)<=set(cells) and not set(cover)&set(stairs)
    assert all(0<=x<w and 0<=z<h for x,z in set(walls)|set(cells))
    return center,cells,walls,cover,(w,h),elev,stairs

# These exact clip heights are the fixture's visible maxima. Every low
# fixture remains <= .84m and every tall fixture contributes structural LOS.
HEIGHTS={'sump-pump':1.68,'sump-filter':2.13,'sump-control':.84,'sump-gauge':1.68,'sump-bench':.84,'sump-baffle':1.94,'sump-stock':1.85,'sump-relay':2.08,'sump-safety':1.68}
TALL=frozenset(('sump-pump','sump-filter','sump-gauge','sump-baffle','sump-stock','sump-relay','sump-safety'))
def goal_cell(a,centers):
    if a=='A':return (9,32) # actual pressure hatch, across the starting chamber
    return centers[a]
def titan_anchor(centers):return (39,25)
def pressure_wall(cell):return cell in ((8,31),(9,31),(16,33),(17,33),(17,37))
def room_color(room):
    if room in 'ADEI':return [.65,.89,.82],'white'
    if room in 'BF':return [.95,.82,.59],'amber'
    return [.45,.78,.70],'cyan'

def shell(deck,walls,mouth,metres,brush,box,ground):
    # The first actual render showed enormous 1.5m-thick black tile caps.
    # Room boundaries are slender real bulkhead brushes, not entire blocks;
    # all walkable tile extents and actual boundary planes stay unchanged.
    # Local vent backboxes remain physically thick where a duct actually fits.
    faces=defaultdict(list)
    for (x,z),fl in deck.items():
        for dx,dz in ((0,-1),(1,0),(0,1),(-1,0)):
            p=x+dx,z+dz
            if p not in walls or p in mouth:continue
            base=ground((x,z));top=ground(p)+2.52
            fixed=x if dx else z;vary=z if dx else x
            faces[dx,dz,fixed,walls[p],base,top,fl=='water-pit'].append(vary)
    for (dx,dz,fixed,mat,base,top,wet),seq in sorted(faces.items()):
        runs=[]
        for a in sorted(set(seq)):
            if runs and a==runs[-1][1]+1:runs[-1][1]=a
            else:runs.append([a,a])
        for a,b in runs:
            x,z=metres((fixed+.5*dx,(a+b)*.5)) if dx else metres(((a+b)*.5,fixed+.5*dz))
            length=(b-a+1)*.75
            # Wall exterior occupies a true .28m thickness, never the floor.
            hx=.14 if dx else length;hz=length if dx else .14
            X,Z=x+.14*dx,z+.14*dz
            brush('industrial/skirting',X-hx,-1.47 if wet else -.20,Z-hz,X+hx,base+.20,Z+hz)
            brush('industrial/'+mat,X-hx,base+.20,Z-hz,X+hx,top,Z+hz)
            brush('industrial/zinc',X-hx,top,Z-hz,X+hx,top+.18,Z+hz)
            # Attached trim rail on the actual room face. Low/elevated
            # vestibules use cool turquoise; wet pump work uses bronze.
            def band(color,y,Y,p=.036):
                hx2=.035 if dx else length-.020;hz2=length-.020 if dx else .035
                X2,Z2=x-dx*p,z-dz*p
                box(color,X2-hx2,base+y,Z2-hz2,X2+hx2,base+Y,Z2+hz2)
            band('steel',.194,.254)
            band('teal' if mat!='oxide' else 'brass',.68,.78)
            if b-a>=2:band('silver',2.30,2.38)
    # Quarter-square external corner fillets outside both physical boundary
    # planes avoid visible cracks at convex room corners. No tile interior is
    # ever occupied by a corner fill.
    for (x,z),fl in deck.items():
        for dx,dz in ((-1,-1),(-1,1),(1,-1),(1,1)):
            u,v=(x+dx,z),(x,z+dz);diag=(x+dx,z+dz)
            if u not in walls or v not in walls or diag in deck or u in mouth or v in mouth:continue
            X,Z=metres((x+.5*dx,z+.5*dz));top=max(ground(u),ground(v))+2.52
            x0,x1=sorted((X,X+.28*dx));z0,z1=sorted((Z,Z+.28*dz))
            brush('industrial/zinc',x0,-.20,z0,x1,top+.18,z1)

def water_basin(left,near,right,far,box,pipe,brush):
    # An original static opaque material at a genuinely lower height, not
    # reflections, a second renderer, simulated liquid or a walkable decal.
    brush('industrial/sump-water',left,-1.47,near,right,-.77,far)
    # Submerged dark retaining plinth; no protruding model above walk plane.
    box('iron',left+.035,-1.40,near+.035,right-.035,-1.20,far-.035)

def basin_landmarks(metres,box,drum,pipe):
    for c,col in (((17,17),'teal'),):
        x,z=metres(c)
        # Flanged vertical hydraulic separators in the actual pool, anchored
        # below the water line. Their huge circular silhouette is distinct
        # from narrow linear pump banks on dry land.
        drum('iron',x,z,-1.43,-.75,1.58)
        drum('steel',x,z,-.75,-.53,1.48)
        drum(col,x,z,-.53,2.24,1.32)
        drum('silver',x,z,2.24,2.40,1.39)
        drum('steel',x,z,2.40,2.58,1.22)
        drum('black',x,z,2.58,2.70,1.05)
        for a in range(8):
            off=-.84+a*.24;half=(.96*.96-off*off)**.5
            box('silver',x-half,2.70,z+off-.023,x+half,2.75,z+off+.023)
        drum('teal',x,z,2.75,2.91,.37)
        for y in (.25,1.05,1.80):drum('steel',x,z,y,y+.075,1.365)
        for k in (-1,1):
            # Real bent feed pipe and flanges, confined inside water footprint.
            pts=[(x+k*1.22,.65,z),(x+k*2.50,.65,z),(x+k*2.78,.40,z),
                 (x+k*2.78,-.60,z),(x+k*3.12,-.93,z)]
            for a,b in zip(pts,pts[1:]):pipe('steel',a,b,.18)
            pipe('iron',(x+k*2.40,.65,z),(x+k*2.57,.65,z),.24)
    # Asymmetric second basin: a horizontal screw-pump barrel, visible
    # motor/clutch and bent discharge pipes, rather than a duplicated tower.
    x,z=metres((29.5,17))
    box('iron',x-3.18,-1.46,z-1.42,x+3.18,-.71,z+1.42)
    for k in (-1.71,1.71):
        box('steel',x+k-.23,-.76,z-1.23,x+k+.23,-.38,z+1.23)
    pipe('petrol',(x-2.42,.51,z),(x+2.10,.51,z),1.04)
    for k in (-2.32,-1.00,1.88):
        pipe('steel',(x+k-.085,.51,z),(x+k+.085,.51,z),1.12)
    pipe('iron',(x+2.10,.51,z),(x+2.40,.51,z),.75)
    pipe('silver',(x+2.40,.51,z),(x+2.79,.51,z),.43)
    pipe('teal',(x+2.79,.51,z),(x+3.26,.51,z),.56)
    for y in (.16,.54,.91):
        pipe('iron',(x+2.84,y,z-.43),(x+3.22,y,z-.43),.055)
    # Large inspection lid and yellow handwheel/readable service bracing.
    drum('iron',x-.75,z,1.35,1.57,.60)
    drum('steel',x-.75,z,1.57,1.66,.53)
    drum('ochre',x-.75,z,1.66,1.71,.30)
    for k in (-1,1):
        pts=[(x+k*.83,.52,z+1.0),(x+k*.83,.52,z+2.10),
             (x+k*.83,.29,z+2.36),(x+k*.83,-.64,z+2.36)]
        for a,b in zip(pts,pts[1:]):pipe('steel',a,b,.18)
        pipe('iron',(x+k*.83,.52,z+1.60),(x+k*.83,.52,z+1.78),.24)
    box('black',x-1.72,.17,z-1.03,x-.60,.78,z-.99)
    box('cyan',x-1.61,.27,z-1.08,x-.71,.62,z-1.04)
    # Twin submerged return lines follow the actual physical water bed.
    for x0,x1,z in ((14,20,19),(26,32,19)):
        x,Z=metres((x0,z));X,_=metres((x1,z))
        pipe('petrol',(x,-.55,Z),(X,-.55,Z),.16)
        for j in range(x0,x1,2):
            A,_=metres((j,z));pipe('silver',(A-.07,-.55,Z),(A+.07,-.55,Z),.20)

def art(deck,walls,mouth,metres,box,drum,pipe,ground,stairs):
    basin_landmarks(metres,box,drum,pipe)
    # Low, open guard rails and retaining trim on real wet boundaries.
    for (x,z),fl in deck.items():
        if fl=='water-pit':continue
        h=ground((x,z))
        for dx,dz in ((0,-1),(1,0),(0,1),(-1,0)):
            at=x+dx,z+dz
            if deck.get(at)!='water-pit' and (at not in deck or h-ground(at)<.6):continue
            if at in stairs or (x,z) in stairs:continue
            X,Z=metres((x+.48*dx,z+.48*dz));tx,tz=-dz,dx
            low=-.77 if deck.get(at)=='water-pit' else ground(at)
            hx,hz=(.025,.72) if dx else (.72,.025)
            box('iron',X-hx,low+.02,Z-hz,X+hx,h-.04,Z+hz)
            for k in (-.68,.68):
                a,b=X+tx*k,Z+tz*k
                box('iron',a-.07,h+.01,b-.07,a+.07,h+.12,b+.07)
                pipe('steel',(a,h+.08,b),(a,h+.92,b),.046)
            for y,col,r in ((h+.46,'steel',.038),(h+.90,'ochre',.050)):
                pipe(col,(X-tx*.71,y,Z-tz*.71),(X+tx*.71,y,Z+tz*.71),r)
    # The actual lower-spine camera was nearly black, visually hiding
    # the safer inspection-route alternative between the two reservoirs.
    # Place small flush colored station thresholds and distinct white
    # inspection lenses on the existing wet-edge posts, not floating above
    # the playable path. Blue-green edge paint distinguishes this return
    # route from the amber heavy-guard bay.
    for z in (14,16,19,24,27):
        for x in (22,24):
            if deck.get((x,z))=='water-pit' or (x,z) not in deck:continue
            X,Z=metres((x,z))
            for k in (-1,1):
                box('teal',X+k*.58-.045,.003,Z-.33,X+k*.58+.045,.012,Z+.33)
    for x,z,dx in ((22,15,-1),(24,15,1),(24,17,1),(22,20,-1)):
        if deck.get((x+dx,z))!='water-pit':continue
        X,Z=metres((x+.48*dx,z))
        box('black',X+min(dx*.04,dx*.14),.80,Z-.22,X+max(dx*.04,dx*.14),1.01,Z+.22)
        box('silver',X+min(dx*.03,dx*.15),1.01,Z-.24,X+max(dx*.03,dx*.15),1.07,Z+.24)
        box('white',X+min(dx*.016,dx*.035),.86,Z-.16,X+max(dx*.016,dx*.035),.98,Z+.16)
    # Dry-side valve manifold mounted on the true dividing bulkhead.
    # Visible pipes on the wet side run to the reservoir, but all dry-side
    # fittings stay outside the original .48m body-envelope approaches.
    X,Z=metres((11.5,18.5))
    for k,y,col in ((-1.10,.66,'petrol'),(.0,1.08,'oxide'),(1.10,1.47,'steel')):
        p=Z+k
        pipe(col,(X-.10,y,p),(X+1.94,y,p),.115)
        pipe('silver',(X-.13,y,p),(X-.035,y,p),.15)
        pipe('iron',(X-.15,y,p),(X-.13,y,p),.17)
        pipe('ochre',(X-.18,y,p),(X-.15,y,p),.135)
        pipe('steel',(X+1.62,y,p),(X+1.78,y,p),.17)
        pipe(col,(X+1.94,y,p),(X+2.42,y-.36,p),.115)
    # A sealed dry inspection panel with two visible illuminated readouts,
    # physically attached to the wall face, never a floating signboard.
    # Panel is shallow enough to keep real guard-body clearance.
    box('iron',X-.09,.88,Z-.58,X-.025,1.56,Z+.58)
    box('glass',X-.105,1.15,Z-.48,X-.091,1.48,Z+.48)
    for k in range(3):box('scope',X-.112,1.20+k*.08,Z-.40,X-.106,1.235+k*.08,Z+.32)
    # Real narrow silver floor joints between different deck roles, not
    # identical grate over the whole approach. All trim tops are flush to
    # within 13mm, below the independent body envelope.
    for (x,z),fl in deck.items():
        if fl=='water-pit' or (x,z) in stairs:continue
        h=ground((x,z))
        for dx,dz in ((1,0),(0,1)):
            at=x+dx,z+dz;other=deck.get(at)
            if other in (None,'water-pit',fl) or at in stairs or ground(at)!=h:continue
            X,Z=metres((x+.5*dx,z+.5*dz))
            hx=.047 if dx else .725;hz=.047 if dz else .725
            box('silver',X-hx,h+.003,Z-hz,X+hx,h+.013,Z+hz)
    # Real permanently open dry bypass pressure-frame jambs and guide strip.
    # No moving slab or unqualified height-enabled door is admitted.
    X,Z=metres((16.5,35))
    for k in (-1,1):
        p=Z+k*2.31
        box('iron',X-.14,.03,p-.06,X+.14,2.52,p+.06)
        box('silver',X-.17,.13,p-.079,X+.17,2.43,p+.079)
        box('ochre',X-.18,.93,p-.083,X+.18,1.10,p+.083)
        box('black',X-.20,2.04,p-.09,X+.20,2.34,p+.09)
        box('amber',X-.21,2.10,p-.095,X+.21,2.28,p+.095)
    box('steel',X-.12,.004,Z-2.22,X+.12,.013,Z+2.22)
    for k in (-1,1):
        box('ochre',X-.45,.004,Z+k*2.04-.044,X+.45,.013,Z+k*2.04+.044)
    # Retain exact low and tall fitting bounds, get visible machinery at each
    # actual service bay, not decorative boxes crossing paths.
    raw=box,drum,pipe
    def lifted(x,z):return lifted_art(*raw,ground((x,z)))
    # Real dry pressure hatch on the structural north wall. Its wall-written
    # stencil is physically above the seal, never floating in the corridor.
    box,drum,pipe=lifted(8,32);x,z=metres((8.5,31.5))
    box('iron',x-1.42,.015,z+.005,x+1.42,2.14,z+.055)
    for k in (-1,1):
        a=x+k*.62
        box('teal',a-.55,.09,z+.055,a+.55,2.03,z+.10)
        box('glass',a-.40,1.24,z+.10,a+.40,1.60,z+.13)
        box('silver',a-.43,1.19,z+.13,a+.43,1.25,z+.15)
        box('steel',a-.47,.21,z+.12,a+.47,.42,z+.15)
        box('black',a-.09,.78,z+.14,a+.09,1.02,z+.17)
    for k in (-1.30,1.30):
        box('silver',x+k-.085,.07,z+.075,x+k+.085,2.08,z+.17)
        box('ochre',x+k-.085,.9,z+.17,x+k+.085,1.08,z+.19)
    box('steel',x-1.40,2.04,z+.05,x+1.40,2.16,z+.17)
    box('cyan',x-.76,2.075,z+.17,x+.76,2.12,z+.19)
    for k in (-1,1):
        # Approach marking is flush on the real pressure material.
        X=x+k*1.14
        box('teal',X-.038,.004,z+.22,X+.038,.013,z+1.89)
    box('steel',x-1.18,.004,z+.25,x+1.18,.012,z+.37)
    # The arrival screenshot had nothing but two cargo cases. Replace one
    # existing occupied cover square with a genuine safety cabinet for a
    # sealed industrial pressure lock; readable emergency equipment, not
    # new floor-clipping decoration.
    box,drum,pipe=lifted(9,36);x,z=metres((9,36))
    box('iron',x-.67,.03,z-.65,x+.67,.13,z+.65)
    box('oxide',x-.64,.13,z-.60,x+.64,1.56,z+.60)
    box('silver',x-.69,1.56,z-.65,x+.69,1.68,z+.65)
    # The actual front of the cabinet faces the main entrance aisle.
    box('black',x-.665,.34,z-.49,x-.640,1.41,z+.49)
    for k in (-.26,.26):
        box('steel',x-.689,.39,z+k-.19,x-.667,1.36,z+k+.19)
        box('glass',x-.704,.92,z+k-.15,x-.690,1.28,z+k+.15)
        box('ochre',x-.712,.97,z+k-.103,x-.704,1.20,z+k+.103)
        box('iron',x-.703,.55,z+k-.11,x-.690,.63,z+k+.11)
    box('teal',x-.706,1.44,z-.45,x-.667,1.51,z+.45)
    # Inlaid pressure-route guide marks have genuine flush tops and turn
    # towards the hatch only; distinct colour from coolant and water trim.
    x,z=metres((7,35))
    for k in (-1,1):
        X=x+k*2.15
        box('ochre',X-.04,.003,z-2.22,X+.04,.012,z+3.45)
    x,z=metres((8,33))
    box('ochre',x-.66,.003,z-.14,x+.71,.012,z-.055)
    box('ochre',x+.61,.003,z-.72,x+.70,.012,z-.055)
    for cx,cz in ((5,19),(39,28),(25,32)):
        box,drum,pipe=lifted(cx,cz);x,z=metres((cx,cz))
        box('iron',x-2.14,.02,z-.68,x+2.14,.14,z+.68)
        pipe('teal',(x-1.97,.70,z),(x+1.93,.70,z),.53)
        for off in (-1.75,-.48,.61,1.74):pipe('steel',(x+off-.06,.70,z),(x+off+.06,.70,z),.58)
        box('steel',x-.77,1.19,z-.58,x+.77,1.35,z+.58)
        for j in (-.53,.53):
            pipe('iron',(x+j,1.35,z),(x+j,1.55,z),.08)
            drum('ochre',x+j,z,1.53,1.60,.19)
            drum('teal',x+j,z,1.60,1.68,.09)
    # Fully occupied central hydraulic inspection baffle. Distinct finned
    # upper profiles and actual valve plumbing create a real tactical occluder
    # rather than making an enormous free floor to accommodate the Titan.
    box,drum,pipe=lifted(38,20);x,z=metres((38.5,20.5))
    box('iron',x-1.42,.02,z-1.42,x+1.42,.18,z+1.42)
    box('oxide',x-1.30,.18,z-1.28,x+1.30,1.52,z+1.28)
    box('steel',x-1.40,1.52,z-1.38,x+1.40,1.69,z+1.38)
    for k in (-1,1):
        for i in range(7):
            a=z-1.01+i*.32
            box('iron',x+k*1.35-.04,.25,a-.08,x+k*1.35+.04,1.49,a+.08)
            box('silver',x+k*1.39-.022,.28,a-.047,x+k*1.39+.022,1.50,a+.047)
        pipe('teal',(x+k*.81,1.78,z-1.27),(x+k*.81,1.78,z+1.27),.11)
        pipe('iron',(x+k*.81,1.78,z-.64),(x+k*.81,1.78,z-.47),.16)
    # Two distinct top fan grilles and a visible clutch, not a featureless
    # top box. The maximum stays within the 1.94m authored clip envelope.
    for c in (-.67,.67):
        drum('iron',x+c,z,1.69,1.75,.51)
        drum('silver',x+c,z,1.75,1.81,.49)
        drum('black',x+c,z,1.81,1.83,.43)
        for k in range(5):
            off=-.32+.16*k;half=(.40*.40-off*off)**.5
            box('silver',x+c-half,1.83,z+off-.024,x+c+half,1.87,z+off+.024)
        drum('ochre',x+c,z,1.86,1.94,.13)
    for k in (-1,1):
        pipe('steel',(x-1.20,1.78,z+k*.84),(x+1.20,1.78,z+k*.84),.095)
    box('black',x-.75,.45,z-1.35,x+.75,1.38,z-1.28)
    for i in range(4):box('scope',x-.58+i*.32,.83,z-1.36,x-.39+i*.32,1.26,z-1.34)
    # twin filter housings, within each real 2x2 square of occupied cells.
    for cx,cz in ((4.5,7.5),(40.5,8.5)):
        box,drum,pipe=lifted(int(cx),int(cz));x,z=metres((cx,cz))
        box('iron',x-1.42,.02,z-1.42,x+1.42,.13,z+1.42)
        for k in (-.65,.65):
            a=x+k
            drum('iron',a,z,.13,.25,.57)
            drum('petrol',a,z,.25,1.78,.53)
            for y in (.48,1.40):drum('silver',a,z,y,y+.075,.56)
            drum('steel',a,z,1.78,1.93,.56)
            pipe('teal',(a,1.93,z),(a,2.08,z),.105)
        pipe('steel',(x-.65,2.08,z),(x+.65,2.08,z),.055)
    # Compact island controls, low cover. 2-cell shared bench assets.
    for cx,cz in ((9.5,20),(9.5,7),(35.5,24),(20.5,33)):
        box,drum,pipe=lifted(int(cx),int(cz));x,z=metres((cx,cz))
        box('iron',x-1.40,.02,z-.62,x+1.40,.13,z+.62)
        box('petrol',x-1.30,.13,z-.48,x+1.30,.54,z+.48)
        box('silver',x-1.39,.54,z-.60,x+1.39,.64,z+.60)
        for d in (-.65,.65):
            box('black',x+d-.47,.64,z-.30,x+d+.47,.80,z+.22)
            box('scope',x+d-.44,.805,z-.25,x+d+.44,.818,z+.15)
            for i in range(3):box('cyan',x+d-.38,.819,z-.19+i*.09,x+d+.18,.825,z-.168+i*.09)
    # The previous actual relay shot looked like another generic two-screen
    # desk. Make the upper filtering switchyard a distinct purpose-built
    # twin cabinet, with three racks, a copper transfer manifold and
    # high-mounted status lamps. Every piece fits its existing cover tiles.
    box,drum,pipe=lifted(24,7);x,z=metres((24.5,7))
    box('iron',x-1.42,.02,z-.68,x+1.42,.16,z+.68)
    box('steel',x-1.35,.16,z-.62,x+1.35,1.77,z+.59)
    for k in (-.88,0,.88):
        a=x+k
        box('black',a-.36,.33,z+.59,a+.36,1.54,z+.62)
        box('petrol',a-.31,.39,z+.62,a+.31,.91,z+.65)
        for j in range(5):
            box('silver',a-.29,.46+j*.08,z+.65,a+.29,.485+j*.08,z+.68)
        box('glass',a-.31,1.00,z+.62,a+.31,1.41,z+.65)
        for j in range(3):
            box('scope',a-.26,1.06+j*.105,z+.65,a+.26-j*.08,1.085+j*.105,z+.68)
        box('ochre',a-.23,1.49,z+.62,a+.23,1.58,z+.65)
        for off in (-.36,.36):
            box('iron',a+off-.025,.22,z+.60,a+off+.025,1.69,z+.64)
    box('iron',x-1.40,1.77,z-.68,x+1.40,1.89,z+.68)
    pipe('brass',(x-1.16,1.965,z),(x+1.16,1.965,z),.084)
    for k in (-.78,0,.78):
        pipe('steel',(x+k-.048,1.965,z),(x+k+.048,1.965,z),.105)
    for k,col in ((-1,'amber'),(1,'cyan')):
        a=x+k*1.07
        box('black',a-.19,1.90,z-.39,a+.19,2.025,z-.07)
        box(col,a-.145,1.96,z-.405,a+.145,2.02,z-.39)
    box('teal',x-.75,1.67,z+.59,x+.75,1.72,z+.64)
    box,drum,pipe=lifted(36,6);x,z=metres((36.5,6))
    box('iron',x-1.42,.02,z-.65,x+1.42,.16,z+.65)
    box('teal',x-1.33,.16,z-.52,x+1.33,1.51,z+.52)
    box('steel',x-1.42,1.51,z-.61,x+1.42,1.64,z+.61)
    for k in (-.66,.66):
        box('black',x+k-.51,.47,z+.52,x+k+.51,1.36,z+.57)
        box('glass',x+k-.45,.85,z+.573,x+k+.45,1.29,z+.60)
        for i in range(4):box('scope',x+k-.38,.90+i*.085,z+.603,x+k+.21,.932+i*.085,z+.615)
    # Genuine shelf frame and machinery spares: clear top silhouette of
    # fixed upper storage, not a row of identical simple cargo cases.
    box,drum,pipe=lifted(35,33);x,z=metres((35.5,33))
    box('iron',x-1.42,.02,z-.62,x+1.42,.13,z+.62)
    for X in (x-1.34,x,x+1.34):
        box('steel',X-.06,.13,z-.57,X+.06,1.82,z+.57)
    for Y in (.55,1.19,1.72):
        box('steel',x-1.40,Y,z-.62,x+1.40,Y+.10,z+.62)
    for a,col in ((x-.66,'ochre'),(x+.66,'teal')):
        drum('iron',a,z,.15,.25,.42)
        drum(col,a,z,.25,.52,.38)
        box('black',a-.50,.65,z-.48,a+.50,1.13,z+.48)
        box('silver',a-.45,.72,z+.48,a+.45,.82,z+.51)
        pipe('petrol',(a-.31,1.46,z),(a+.32,1.46,z),.19)
        pipe('steel',(a-.26,1.46,z),(a-.13,1.46,z),.23)
    for X in (x-1.34,x+1.34):
        box('ochre',X-.08,.77,z+.57,X+.08,.99,z+.61)
    for cx,cz in ((35.5,29),(35.5,35),(40.5,35),(25.5,36)):
        box,drum,pipe=lifted(int(cx),int(cz));x,z=metres((cx,cz))
        box('iron',x-1.40,.04,z-.59,x+1.40,.13,z+.59)
        box('oxide',x-1.25,.13,z-.49,x+1.25,.58,z+.49)
        box('steel',x-1.39,.58,z-.62,x+1.39,.73,z+.62)
        for j in (-.85,0,.85):
            box('black',x+j-.33,.26,z+.49,x+j+.33,.52,z+.54)
            box('silver',x+j-.13,.35,z+.55,x+j+.13,.40,z+.57)

def local_lights(metres,box,q3,ground,deck,stairs):
    lights=[]
    # Baseline actual screenshot lost every stair in dark shadow. Fit each
    # narrow side lens to the real outer edge (never across the path) and
    # light actual metal riser texture. White/cyan intake, neutral east.
    for c in ((6,13),(8,13),(22,9),(22,11),(37,14),(39,16)):
        if c not in stairs:continue
        x,z=c;dx,dz=stairs[c]
        tx,tz=-dz,dx
        if deck.get((x+tx,z+tz)) not in (None,'water-pit'):
            tx,tz=-tx,-tz
        if deck.get((x+tx,z+tz)) not in (None,'water-pit'):continue
        X,Z=metres((x+.53*tx,z+.53*tz));h=ground(c)
        box('iron',X-.11,h+.02,Z-.11,X+.11,h+.64,Z+.11)
        box('steel',X-.13,h+.59,Z-.13,X+.13,h+.68,Z+.13)
        box('white' if x>30 else 'cyan',X-.09,h+.68,Z-.09,X+.09,h+.80,Z+.09)
        lights.append(dict(origin=q3((X-.14*tx,h+.90,Z-.14*tz)),radius=6,intensity=570,color=[.71,.89,.76]))
    # Small amber door status lenses mounted on the pressure hatch
    # jambs add readable warm separation from the cool dry passages.
    x,z=metres((8.5,31.5))
    for k in (-1,1):
        X=x+k*1.30
        box('black',X-.092,1.69,z+.171,X+.092,1.87,z+.205)
        box('amber',X-.078,1.725,z+.205,X+.078,1.834,z+.220)
        lights.append(dict(origin=q3((X,1.78,z+.35)),radius=6,intensity=470,color=[1,.72,.44]))
    for x,z,dx in ((22,15,-1),(24,15,1),(24,17,1),(22,20,-1)):
        if deck.get((x+dx,z))!='water-pit':continue
        X,Z=metres((x+.48*dx,z))
        lights.append(dict(origin=q3((X-.14*dx,.92,Z)),radius=8,intensity=700,color=[.72,.92,.84]))
    # Visible low reservoir lamps mounted on the actual separator plinth.
    for x0,z0 in ((17,17),):
        x,z=metres((x0,z0))
        for dx in (-1.39,1.39):
            box('iron',x+dx-.06,-.53,z-.27,x+dx+.06,-.21,z+.27)
            box('cyan',x+dx-.065,-.44,z-.19,x+dx+.065,-.26,z+.19)
            lights.append(dict(origin=q3((x+1.47*(1 if dx>0 else -1),-.29,z)),radius=8,intensity=650,color=[.28,.72,.68]))
    x,z=metres((29.5,17))
    for k in (-2.75,2.52):
        box('black',x+k-.12,.04,z-1.21,x+k+.12,.40,z-1.08)
        box('cyan',x+k-.08,.12,z-1.24,x+k+.08,.34,z-1.20)
        lights.append(dict(origin=q3((x+k,.30,z-1.40)),radius=8,intensity=700,color=[.34,.73,.60]))
    # One visible task fixture on the new barrel assembly's motor powers
    # its actual brushed surface; neutral work colors contrast wet cyan.
    for off in (-1.6,1.55):
        box('black',x+off-.30,1.61,z-.25,x+off+.30,1.80,z+.25)
        box('white',x+off-.22,1.64,z-.26,x+off+.22,1.76,z-.24)
        lights.append(dict(origin=q3((x+off,1.72,z-.44)),radius=8,intensity=780,color=[.91,.96,.81]))
    x,z=metres((38.5,20.5))
    for k in (-1,1):
        X=x+k*1.35
        box('black',X-.04,1.38,z-.83,X+.04,1.57,z+.83)
        box('amber',X-.05,1.43,z-.72,X+.05,1.52,z+.72)
        lights.append(dict(origin=q3((X+k*.15,1.49,z)),radius=8,intensity=700,color=[1,.72,.44]))
    # The elevated relay machinery now has visible local inspection
    # lighting, rather than relying on a dim distant room light.
    x,z=metres((24.5,7));h=ground((24,7))
    for k in (-1.05,1.05):
        box('black',x+k-.21,h+1.57,z+.60,x+k+.21,h+1.76,z+.67)
        box('white',x+k-.16,h+1.62,z+.672,x+k+.16,h+1.70,z+.686)
        lights.append(dict(origin=q3((x+k,h+1.66,z+.86)),radius=8,intensity=700,color=[.91,.96,.78]))
    x,z=metres((25,32))
    for k in (-1.12,1.12):
        box('black',x+k-.26,1.38,z-.58,x+k+.26,1.56,z-.48)
        box('white',x+k-.20,1.42,z-.59,x+k+.20,1.52,z-.58)
        lights.append(dict(origin=q3((x+k,1.48,z-.75)),radius=8,intensity=700,color=[.71,.96,.78]))
    x,z=metres((35.5,33))
    box('black',x-.75,1.80,z-.56,x+.75,1.85,z-.44)
    box('white',x-.65,1.80,z-.57,x+.65,1.835,z-.54)
    lights.append(dict(origin=q3((x,1.82,z-.73)),radius=8,intensity=700,color=[.91,.96,.80]))
    return lights

def stencil(a,metres):
    # provisional actual clean north walls; first compiled screenshot may
    # reveal better wall face choices before acceptance.
    places={'A':(8.5,31.52,2.15,.31,0,0.),
            'B':(9.5,16.52,1.8,.48,0,0.),
            'D':(24,4.52,3.0,.48,8,0.),'E':(40,4.52,2.1,.48,8,0.),
            'F':(34.52,25,2.3,.50,0,1.5707963267948966),
            'H':(20.5,30.52,2.5,.46,0,0.)}
    if a not in places:return None
    x,z,w,h,code,heading=places[a];X,Z=metres((x,z))
    return X,(2.34 if a=='A' else 1.40+.15*code),Z,w,h,heading
