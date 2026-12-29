"""Thermal Debt: a cold-feed gallery, central hot machinery island and return spillway.
All dimensions are authored in the existing 1.5 m tactical cell frame.

Machine footprint cells, open floor, void and recessed heat channels are the
single geometry/collision source for the shared compiler.  The Titan is
already present behind the furnace (a held regional encounter, not a bug
physically fitting through a small vent).  Its anchor leaves one whole cell
of physical clearance along each face before it advances.
"""
from itertools import product

THERMAL_STENCILS = {
 'E': ('thermal-airlock', 'INTAKE', (.61,.85,.88)),
 'B': ('thermal-cold', 'COLD FEED', (.64,.93,1)),
 'I': ('thermal-hot', 'FURNACE', (1,.75,.48)),
 'C': ('thermal-inspection', 'INSPECT', (1,.82,.59)),
 'J': ('thermal-pumps', 'PUMPS', (.76,.91,.92)),
 'F': ('thermal-return', 'RETURN', (.91,.81,.62)),
 'D': ('thermal-exit', 'SPILLWAY', (.63,.93,.73)),
}

def design(goals):
    # Compact compartments connected by actual raised terraces and stairs.
    # No giant interchangeable ten-room soccer fields. Quantised heights use
    # 15 cm increments; each stair cell has three physical 15 cm treads.
    center={'A':(6,7),'B':(18,6),'C':(31,6),'D':(40,8),'E':(6,18),
            'F':(39,20),'G':(8,28),'H':(19,28),'I':(28,24),'J':(39,30)}
    w,h=46,36
    cells={};cover={};elev={};stairs={}
    def area(x,z,X,Z,fl,height=0):
        for i,j in product(range(x,X+1),range(z,Z+1)):
            cells[i,j]=fl;elev[i,j]=height
    def room(a,rx,rz,floor,height=0,notches=False):
        x,z=center[a]
        for dx,dz in product(range(-rx,rx+1),range(-rz,rz+1)):
            if notches and abs(dx)+abs(dz)>rx+rz-1:continue
            cells[x+dx,z+dz]=floor;elev[x+dx,z+dz]=height
    def step(x,z,X,Z,height,dx,dz):
        area(x,z,X,Z,'bridge',height)
        for i,j in product(range(x,X+1),range(z,Z+1)):stairs[i,j]=(dx,dz)
    # First level: intake, compressor and furnace (lower work deck).
    room('A',3,3,'industrial/zinc',notches=True)
    room('E',3,3,'industrial/zinc',notches=True)
    area(4,16,5,17,'intake')
    room('G',3,3,'industrial/zinc',notches=True)
    room('H',3,2,'industrial/foundry',notches=True)
    room('I',4,4,'industrial/foundry',notches=True)
    room('J',3,2,'industrial/zinc',notches=True)
    # Control deck 1.20m above the work deck. Ceramic room with different
    # grated side passage; return/spillway is an intermediate 0.60m terrace.
    room('B',4,3,'industrial/ceramic',8,True)
    room('C',3,3,'industrial/foundry',8,True)
    room('F',3,3,'industrial/ceramic',4,True)
    area(38,19,40,21,'recovery',4)
    room('D',3,3,'recovery',4,True)
    area(5,10,7,15,'service-lane')
    area(7,21,9,25,'industrial/grate')
    area(11,27,15,29,'service-lane')
    area(22,26,24,28,'industrial/zinc')
    # Upper cold feed: genuine 0.30m centre-to-centre stair slopes, three
    # physical 0.15m treads per stair cell.
    for x,code in ((10,2),(11,4),(12,6)):step(x,5,x,7,code,1,0)
    area(10,8,12,9,'cold-trench')
    area(13,5,14,7,'bridge',8)
    area(22,6,28,7,'industrial/grate',8)
    step(35,6,35,7,6,-1,0)
    area(34,6,34,7,'industrial/grate',8)
    area(36,6,37,7,'bridge',4)
    area(39,11,41,17,'warm-bypass',4)
    # Twin recessed machinery wells and a raised service balcony frame an
    # actual staircase overlooking the lower furnace. The west compressor
    # path remains a separate tactical route through small chambers.
    area(20,9,25,11,'industrial/grate',8)
    # Real open upper control balcony looks down onto a separate lower
    # inspection lane, rather than a wall hiding the vertical difference.
    area(16,10,19,11,'industrial/zinc')
    area(16,12,17,14,'industrial/grate')
    area(23,12,25,12,'bridge',8)
    area(18,12,22,15,'heat-pit')
    area(26,12,30,15,'heat-pit')
    area(16,14,17,17,'industrial/zinc')
    area(10,17,16,18,'service-lane')
    area(16,18,22,18,'industrial/zinc')
    area(21,19,24,19,'industrial/grate')
    step(23,13,25,13,6,0,-1)
    step(23,14,25,14,4,0,-1)
    step(23,15,25,15,2,0,-1)
    area(23,16,25,17,'bridge')
    area(23,18,26,20,'industrial/zinc')
    area(23,20,27,24,'industrial/zinc')
    # Two distinct chambers in the furnace complex: a machinery aisle and
    # the main encounter. Thick permanent service core screens the platform
    # from the southern plant, with two real openings around it.
    area(29,20,33,23,'industrial/zinc')
    area(24,24,31,29,'industrial/foundry')
    area(30,25,33,28,'industrial/foundry')
    area(32,21,34,23,'service-lane')
    step(34,21,34,23,2,1,0)
    area(35,21,36,23,'bridge',4)
    area(33,26,36,28,'service-lane')
    step(39,24,41,24,2,0,-1)
    area(39,25,41,28,'bridge')
    # Permanent block and 3 wide floors around it. Small openings give real
    # corners, not a featureless wide hall.
    for pt in ((28,20),(28,21),(28,22)):
        cells.pop(pt,None);elev.pop(pt,None)
    # Relocate fittings into smaller rooms, with useful deliberate cover.
    for z in range(18,25):
        if (25,z) in cells:cells[25,z]='industrial/zinc'
        if (26,z) in cells:cells[26,z]='industrial/zinc'
    for k in ((29,22),(30,22),(31,22),(31,24),(32,24),(33,24)):
        if k in cells:cells[k]='work-pad'
    for a,items in {'A':[(-2,-2,'dewar'),(2,2,'case')],
                   'B':[(-2,-2,'valve'),(-2,2,'dewar')],
                   'C':[(2,-2,'dewar')],
                   'D':[(2,2,'winch')],
                   'E':[(-2,-2,'turbine'),(2,2,'case')],
                   'G':[(1,2,'case')],
                   'H':[(2,1,'case')],
                   'I':[(2,-1,'turbine'),(4,-2,'valve')],
                   'J':[(-2,1,'case')]}.items():
        x,z=center[a]
        for i,(dx,dz,key) in enumerate(items):cover[x+dx,z+dz]=(key,i)
    # A compressor bay and a proper maintenance bench give the west service
    # route a distinct purpose. Each real multi-cell occupied envelope agrees
    # with its visible geometry, and the approaches stay open.
    for x in range(6,9):cover[x,27]=('compressorbank',0)
    for x in range(17,19):cover[x,27]=('workbench',0)
    for x in range(6,10):
        for z in (27,28):cells[x,z]='industrial/foundry'
    for x in range(17,21):
        for z in (27,28):cells[x,z]='industrial/zinc'
    # Upper inspection instruments plus an auxiliary return pump situated
    # visibly inside their real rooms; neither overlaps a duct or approach.
    for x in range(29,31):cover[x,5]=('inspectionbank',0)
    for x in range(39,41):cover[x,30]=('pumpbank',0)
    for x in range(29,33):
        for z in (4,5):cells[x,z]='work-pad'
    for x in range(38,42):
        for z in (29,30):cells[x,z]='industrial/foundry'
    for x in (38,41):
        for z in (29,30):cells[x,z]='industrial/grate'
    # Outbound pressure-lock staging: a central finished pressure mat and
    # grated side inspection strips break the formerly featureless exit
    # rectangle while retaining the shared muster/escape aisle.
    for x in (38,42):
        cover[x,8]=('exitbank',0)
        for z in range(6,10):cells[x,z]='industrial/grate'
    for x in range(39,42):
        for z in range(6,10):cells[x,z]='pressure'
    for x in range(19,22):cover[x,3]=('feedbank',0)
    for x in range(38,41):cover[x,22]=('returnbank',0)
    for x in range(29,32):cover[x,21]=('heatbank',0)
    for x in range(31,34):cover[x,25]=('heatbank',1)
    for a,kind,_ in goals:
        if kind=='use':
            x,z=center[a];cover[x+1,z]=('console',0)
    # Purposeful control island, not another lone small terminal. Use cell
    # remains immediately beside the actual desk. Colored inset deck panel
    # and access stripe mark where the operators stand.
    for x in range(17,21):
        for z in range(5,7):
            if (x,z) in cells:cells[x,z]='work-pad'
    for z in (7,8,9):
        if (18,z) in cells:cells[18,z]='service-lane'
    cover[19,6]=('controlbank',0);cover[20,6]=('controlbank',0)

    # A solid partition occupies each void boundary. Its visible wall follows
    # the highest adjacent terrace so upper cover and lower sidewalls agree.
    walls={}
    for x,z in cells:
        for dx,dz in ((0,-1),(1,0),(0,1),(-1,0)):
            p=x+dx,z+dz
            if p not in cells and cells[x,z]!='cold-trench':
                r=min(center,key=lambda a:abs(center[a][0]-p[0])+abs(center[a][1]-p[1]))
                walls[p]='ceramic' if r in 'BDF' else 'zinc' if r in 'AEGJ' else 'foundry'
                elev[p]=max(elev.get(p,0),elev[x,z])
    assert all(0<=x<w and 0<=z<h for x,z in set(walls)|set(cells))
    assert set(cover)<=set(cells),sorted(set(cover)-set(cells))
    assert not set(stairs)&set(cover)
    return center,cells,walls,cover,(w,h),elev,stairs


def titan_anchor(centers):
    x,z=centers['I']
    return x+1,z+2

def lifted_art(box,drum,pipe,h):
    def b(key,x,y,z,X,Y,Z):box(key,x,y+h,z,X,Y+h,Z)
    def d(key,x,z,y,Y,r):drum(key,x,z,y+h,Y+h,r)
    def p(key,a,b,r):pipe(key,(a[0],a[1]+h,a[2]),(b[0],b[1]+h,b[2]),r)
    return b,d,p


def heat_channel(left,near,right,far,box,pipe,brush):
    """Baseline actual (not textured) sunk channel and return pipes."""
    brush('industrial/grate',left,-1.7,near,right,-1.45,far)
    box('iron',left+.035,-1.33,near+.035,right-.035,-1.10,far-.035)
    for z in (near+.32,far-.32):
        pipe('oxide',(left+.11,-.93,z),(right-.11,-.93,z),.22)
    for z in (near+.04,far-.04):
        box('ochre',left,-.23,z-.035,right,-.075,z+.035)

def cold_trench(left,near,right,far,box,pipe,brush):
    brush('industrial/grate',left,-1.45,near,right,-1.15,far)
    box('iron',left+.05,-1.10,near+.05,right-.05,-.89,far-.05)
    for dz,color in ((.35,'petrol'),(.85,'steel')):
        pipe(color,(left+.12,-.72,near+dz),(right-.12,-.72,near+dz),.18)
    box('steel',left,-.97,far-.09,right,-.04,far)
    # A low retaining edge on the recessed bed shows the actual stairwell.
    box('steel',left,-.97,near,right,-.04,near+.06)


def landmark(centers,deck,metres,box,drum,pipe):
    # The first render showed two depressions and a lonely barrel. Each bay is
    # now a paired, flanged heat exchanger with an actual feed/return system.
    for cell,key in (((20,13),'petrol'),((28,13),'oxide')):
        x,z=metres(cell)
        box('iron',x-1.42,-1.37,z-1.42,x+1.42,-1.10,z+1.42)
        drum('iron',x,z,-1.10,-.69,1.30)
        drum('steel',x,z,-.69,-.47,1.39)
        drum(key,x,z,-.47,1.66,1.25)
        drum('iron',x,z,1.66,1.81,1.34)
        drum('steel',x,z,1.81,2.13,1.19)
        drum('ochre',x,z,2.13,2.29,.88)
        drum('black',x,z,2.29,2.47,.60)
        # The previous top was a black hole. Add visible structural fan guard
        # and motor boss so these read as machinery from the tactical camera.
        for off in (-.38,-.19,0,.19,.38):
            half=(.56*.56-off*off)**.5
            box('silver',x-half,2.465,z+off-.028,x+half,2.50,z+off+.028)
        drum('steel',x,z,2.49,2.535,.15)
        drum('ochre',x,z,2.535,2.58,.08)
        # Recessed orange/cool energy band; shape and colored light apart.
        for k in (-1,1):
            box('iron',x+.94*k-.12,-.36,z-1.08,x+.94*k+.12,1.64,z-.93)
            pipe('brass',(x+.92*k,-.50,z-.93),(x+.92*k,1.81,z-.93),.115)
        for y in (.16,.94,1.52):
            drum('silver',x,z,y,y+.12,1.31)
        for dx in (-.68,0,.68):
            pipe('black',(x+dx,.51,z+1.04),(x+dx,.52,z+1.30),.14)
            pipe('amber' if key=='oxide' else 'cyan',(x+dx,.52,z+1.30),(x+dx,.52,z+1.32),.095)
        # Large bent 180-degree insulated coolant branches, all within pit.
        points=[(x+1.17,1.38,z),(x+1.66,1.38,z),(x+1.87,1.18,z),(x+1.87,-.25,z),
                (x+1.66,-.47,z),(x+1.16,-.47,z)]
        for p,q in zip(points,points[1:]):pipe(key,p,q,.18)
        for p in (points[1],points[-2]):drum('steel',p[0],p[2],p[1]-.06,p[1]+.06,.22)
    # Continuous under-deck hot-return lines bridge the two exchangers below
    # the walk plane, never across a marine at their eye height.
    x,z=metres((18,13));X,_=metres((30,13))
    for k,color in ((-.62,'petrol'),(.62,'oxide')):
        pipe(color,(x,-.74,z+k),(X,-.74,z+k),.22)
        for u in range(19,31,2):
            a,_=metres((u,13));pipe('silver',(a-.06,-.74,z+k),(a+.06,-.74,z+k),.255)

def room_color(room):
    if room in 'ABE':return [.46,.79,1.0], 'cyan'
    if room in 'CIJH':return [1,.59,.31], 'amber'
    return [.82,.96,.96], 'white'

def flood_lights(centers,deck,walls,mouth,metres,box,q3,ground):
    lights=[]
    # Physical recessed heat sources, not hidden point lights in the walkway.
    for c in ((19,13),(25,13),(29,13),(19,18)):
        if deck.get(c)!='heat-pit':continue
        x,z=metres(c)
        box('black',x-.67,-.94,z-.28,x+.67,-.62,z+.28)
        box('amber',x-.59,-.60,z-.20,x+.59,-.56,z+.20)
        lights.append(dict(origin=q3((x,-.42,z)),radius=8,intensity=800,color=[1,.52,.24]))
    # No unexplained center-of-room flood: backlit work fixtures attach to the
    # actual north wall (or the next best exposed side) and light their work area.
    used=set()
    for room in 'BCIFHGJ':
        cx,cz=centers[room];rgb,lens=room_color(room)
        choices=[]
        for x,z in deck:
            if abs(x-cx)+abs(z-cz)>9:continue
            for dx,dz in ((0,-1),(1,0),(0,1),(-1,0)):
                cell=(x+dx,z+dz)
                if cell not in walls or cell in mouth or pressure_wall(cell):continue
                if any(abs(cell[0]-u)+abs(cell[1]-v)<3 for u,v in set(mouth)|used):continue
                choices.append(((dz!=-1)*5+abs(x-cx)+abs(z-cz),x,z,dx,dz))
        for _,x,z,dx,dz in sorted(choices):
            cell=(x+dx,z+dz)
            if any(abs(cell[0]-u)+abs(cell[1]-v)<3 for u,v in used):continue
            X,Z=metres((x+.48*dx,z+.48*dz));base=ground((x,z))
            tx,tz=-dz,dx
            def slab(name,u,dep,y,U,D,Y):
                p=(X+tx*u+dx*dep,y+base,Z+tz*u+dz*dep)
                q=(X+tx*U+dx*D,Y+base,Z+tz*U+dz*D)
                box(name,*map(min,zip(p,q)),*map(max,zip(p,q)))
            slab('iron',-.66,-.08,1.87,.66,.07,2.24)
            slab('steel',-.63,-.09,2.18,.63,.08,2.28)
            for k in (-1,1):
                u=k*.57;slab('black',u-.08,-.13,1.92,u+.08,-.05,2.17)
            slab(lens,-.48,-.115,1.94,.48,-.095,2.16)
            lights.append(dict(origin=q3((X-.31*dx,base+2.05,Z-.31*dz)),radius=12,intensity=650,color=rgb))
            used.add(cell)
            break
    for cx,cz in ((30,21),(32,25)):
        x,z=metres((cx,cz))
        for face in (-1,1):
            lights.append(dict(origin=q3((x,1.52,z+face*.91)),radius=8,intensity=635,color=[1,.74,.43]))
    return lights


def wall_features(deck,walls,mouth,metres,box,ground):
    """Continuous skirting/edge rails along real boundary runs; no repeated square panels."""
    from collections import defaultdict
    faces=defaultdict(list)
    for (x,z),fl in deck.items():
        for dx,dz in ((0,-1),(1,0),(0,1),(-1,0)):
            cell=(x+dx,z+dz)
            if cell not in walls or cell in mouth:continue
            k=walls[cell]
            fixed=x if dx else z
            across=z if dx else x
            faces[dx,dz,fixed,k,ground((x,z))].append(across)
    for (dx,dz,fixed,material,base),values in sorted(faces.items()):
        runs=[]
        for a in sorted(set(values)):
            if runs and a==runs[-1][1]+1:runs[-1][1]=a
            else:runs.append([a,a])
        for a,b in runs:
            x,z=metres((fixed+.5*dx,(a+b)*.5)) if dx else metres(((a+b)*.5,fixed+.5*dz))
            long=(b-a+1)*.75-.018
            def slab(color,dep,y,Y):
                hx=.065 if dx else long;hz=long if dx else .065
                u,v=x-dx*dep,z-dz*dep
                box(color,u-hx,y+base,v-hz,u+hx,Y+base,v+hz)
            slab('iron',.016,.03,.19)
            slab('silver',.012,.194,.23)
            # Pale cold feed vs darker hot-processing steel.
            slab('petrol' if material in ('ceramic','zinc') else 'brass',.011,.62,.72)
            if b-a>=3:slab('steel',.015,2.38,2.48)


def throat_frames(deck,walls,metres,box,ground,stairs):
    # At the actual narrowings between functions, pair recessed door posts and
    # floor sill strips. Avoid unsupported lintels across the tactical camera.
    for cx,cz,dx,dz,key in ((6,12,1,0,'petrol'),(12,6,0,1,'petrol'),
                           (39,12,1,0,'ochre'),(34,21,0,1,'ochre'),
                           (24,17,1,0,'steel'),(34,27,0,1,'teal')):
        frame=[];base=ground((cx,cz))
        for direction in (-1,1):
            k=1
            while (cx+k*dx*direction,cz+k*dz*direction) in deck and k<7:k+=1
            at=(cx+k*dx*direction,cz+k*dz*direction)
            if at not in walls:break
            x,z=metres((at[0]-.52*dx*direction,at[1]-.52*dz*direction))
            frame.append((x,z))
        if len(frame)!=2:continue
        for x,z in frame:
            hx=.075 if dx else .21;hz=.21 if dx else .075
            box('iron',x-hx,base+.05,z-hz,x+hx,base+2.38,z+hz)
            box(key,x-hx-.015,base+.12,z-hz+.035,x+hx+.015,base+2.31,z+hz-.035)
            box('silver',x-hx-.012,base+.15,z-hz-.012,x+hx+.012,base+.27,z+hz+.012)
        (x,z),(X,Z)=frame
        # A staircase already has physically integrated flush trim. A second
        # model threshold at the middle-tread elevation would float in the
        # approach of an actual lower tread.
        if (cx,cz) in stairs:continue
        if dx:box(key,x+.12,base+.003,z-.14,X-.12,base+.018,z+.14)
        else:box(key,x-.14,base+.003,z+.12,x+.14,base+.018,Z-.12)


def plant_banks(metres,box,drum,pipe,ground):
    raw=box,drum,pipe;box,drum,pipe=lifted_art(*raw,ground((20,3)))
    x,z=metres((20,3))
    box('iron',x-2.16,.025,z-.67,x+2.16,.22,z+.67)
    box('petrol',x-2.11,.22,z-.57,x+2.11,1.52,z+.57)
    for i in (-1,0,1):
        a=x+i*1.40
        box('steel',a-.64,1.52,z-.64,a+.64,1.70,z+.64)
        box('black',a-.48,.47,z+.565,a+.48,1.27,z+.605)
        box('slate',a-.43,.55,z+.60,a-.14,1.15,z+.625)
        for k in range(5):box('silver',a-.43,.59+.105*k,z+.625,a-.14,.622+.105*k,z+.642)
        box('glass',a+.02,.78,z+.61,a+.41,1.15,z+.63)
        for k in range(3):box('cyan',a+.065,.84+.091*k,z+.631,a+.355,.866+.091*k,z+.644)
        box('orange',a-.35,.34,z+.60,a+.36,.43,z+.625)
    for col,dz in (('teal',-.28),('steel',.28)):
        pipe(col,(x-2.08,1.79,z+dz),(x+2.08,1.79,z+dz),.105)
        for k in (-1.68,0,1.68):pipe('black',(x+k-.08,1.79,z+dz),(x+k+.08,1.79,z+dz),.13)
    # Low, navigable cover: six real valves on a return header.
    box,drum,pipe=lifted_art(*raw,ground((39,22)))
    x,z=metres((39,22))
    box('iron',x-2.15,.025,z-.66,x+2.15,.18,z+.66)
    for side in (-1,1):
        pipe('steel',(x-2.07,.42,z+side*.36),(x+2.07,.42,z+side*.36),.20)
        for i in (-1,0,1):
            a=x+i*1.4
            pipe('iron',(a,.20,z+side*.36),(a,.67,z+side*.36),.092)
            drum('ochre',a,z+side*.36,.67,.73,.208)
            drum('red' if side>0 else 'cyan',a,z+side*.36,.73,.80,.095)
    box('petrol',x-.28,.18,z-.24,x+.28,.62,z+.24)
    box('scope',x-.19,.63,z-.18,x+.19,.66,z+.18)


def furnace_baffles(metres,box,pipe):
    for cx,cz in ((30,21),(32,25)):
        x,z=metres((cx,cz))
        box('iron',x-2.15,.025,z-.69,x+2.15,.18,z+.69)
        box('oxide',x-2.06,.18,z-.57,x+2.06,1.30,z+.57)
        box('steel',x-2.14,1.30,z-.64,x+2.14,1.51,z+.64)
        for k in range(12):
            a=x-1.94+.34*k
            box('iron',a-.045,.24,z-.65,a+.045,1.28,z+.65)
            box('silver',a-.075,.26,z+.62,a+.075,1.27,z+.67)
        for a in (-1.9,1.9):
            box('ochre',x+a-.10,.19,z-.65,x+a+.10,1.51,z+.65)
        for k in (-.35,.35):
            pipe('petrol',(x-2.07,1.59,z+k),(x+2.07,1.59,z+k),.08)
        for face in (-1,1):
            # Real work illumination originates at these shielded top-edge
            # strips, showing fin depth instead of a dead black cabinet face.
            zz=z+face*.645
            box('black',x-1.42,1.34,zz-.025,x+1.42,1.48,zz+.025)
            box('amber',x-1.31,1.385,zz-.031,x+1.31,1.435,zz+.031)
        for k in (-1.4,0,1.4):
            box('black',x+k-.22,.20,z-.68,x+k+.22,.47,z-.64)
            box('amber',x+k-.17,.25,z-.69,x+k+.17,.42,z-.68)


def goal_cell(room,centers):
    if room=='D':return (40,6)
    return centers[room]

def pressure_seals(deck,walls,metres,box,pipe,ground):
    # Both entry and escape terminate at genuine pressure walls; not painted
    # portal pictures. The player exits at the spillway's physical threshold.
    assert all(c in walls for c in ((4,14),(39,4),(40,4),(41,4)))
    for cx,cz,accent in ((4,14.50,'petrol'),(40,4.50,'teal')):
        x,z=metres((cx,cz));base=ground((cx,round(cz+.5)));scale=.45 if cx==4 else 1.
        def slab(key,x0,y,X,Y,front,back):
            box(key,x+x0*scale,y+base,z+front,x+X*scale,Y+base,z+back)
        slab('black',-1.42,.02,1.42,2.4,.001,.04)
        for k in (-1,1):
            lo,hi=(-1.19,-.038) if k<0 else (.038,1.19)
            slab(accent,lo,.13,hi,2.19,.042,.085)
            slab('steel',lo+.14,.29,hi-.14,.51,.085,.12)
            slab('glass',lo+.18,1.43,hi-.18,1.75,.087,.13)
            slab('silver',lo+.15,1.40,hi-.15,1.44,.10,.138)
            cx2=k*1.27
            slab('silver',cx2-.095,.09,cx2+.095,2.30,.045,.147)
            slab('ochre',cx2-.095,.98,cx2+.095,1.18,.147,.165)
        slab('iron',-.46,.93,.46,1.21,.085,.16)
        slab('orange',-.11,1.01,.11,1.16,.16,.18)
        slab('steel',-1.40,2.19,1.40,2.37,.05,.15)
        slab('amber',-.78,2.24,.78,2.30,.15,.17)
        slab('black',1.43,.95,1.65,1.61,.01,.092)
        slab('cyan',1.47,1.43,1.61,1.50,.094,.108)
        for y in (1.13,1.23):slab('silver',1.48,y,1.60,y+.035,.093,.11)
        # Flush paint at the approach, not tactical moving geometry.
        for x0 in (-1.20,1.20): box('teal' if accent=='teal' else 'ochre',x+x0*scale-.045,base+.003,z+.19,x+x0*scale+.045,base+.014,z+2.10)
        box('steel',x-1.22*scale,base+.003,z+.21,x+1.22*scale,base+.014,z+.34)


# Wall face offsets: decals do not hide behind raised hatch skins or fixtures.
def pressure_wall(cell):
    x,z=cell
    return (z==14 and 3<=x<=5) or (z==4 and 39<=x<=41)

def stencil(room,metres):
    fixed={'B':(16.5,2.52,2.8,.58),'D':(38.2,4.52,1.60,.47),'E':(8,14.52,1.15,.42),'I':(30,19.52,2.50,.52),'F':(37.5,16.52,2.15,.50),'C':(29.5,2.52,1.9,.45),'J':(37.5,27.52,1.70,.45)}
    if room not in fixed:return None
    x,z,width,height=fixed[room];X,Z=metres((x,z))
    return X,1.38+(1.2 if room in ("B","C") else .6 if room in ("D","F") else 0),Z,width,height,0.

def hazard_edges(deck,metres,box,ground,stairs):
    from collections import defaultdict
    runs=defaultdict(list)
    for (x,z),fl in deck.items():
        if fl in ('heat-pit','cold-trench') or (x,z) in stairs:continue
        for dx,dz in ((0,-1),(1,0),(0,1),(-1,0)):
            if deck.get((x+dx,z+dz))!='heat-pit':continue
            fixed=x if dx else z;vary=z if dx else x
            runs[dx,dz,fixed,ground((x,z))].append(vary)
    for (dx,dz,fixed,base),values in sorted(runs.items()):
        spans=[]
        for a in sorted(set(values)):
            if spans and a==spans[-1][1]+1:spans[-1][1]=a
            else:spans.append([a,a])
        for a,b in spans:
            x,z=metres((fixed+.44*dx,(a+b)*.5)) if dx else metres(((a+b)*.5,fixed+.44*dz))
            long=(b-a+1)*.75-.014
            hx=.065 if dx else long;hz=long if dx else .065
            box('black',x-hx,base+.003,z-hz,x+hx,base+.014,z+hz)
            for i in range(round(2*long/.46)):
                off=-long+.18+i*.46
                if off+.1>long:break
                u,v=x+dz*off,z+dx*off
                hx=.055 if dx else .10;hz=.10 if dx else .055
                box('ochre',u-hx,base+.015,v-hz,u+hx,base+.019,v+hz)


def floor_junctions(deck,metres,box,ground,stairs):
    # At every genuine change of floor height or material, use a physical
    # edge trim. Strong vertical fascia explains the step in the silhouette.
    for (x,z),fl in deck.items():
        if fl in ('heat-pit','cold-trench') or (x,z) in stairs:continue
        h=ground((x,z))
        for dx,dz in ((1,0),(0,1)):
            at=(x+dx,z+dz);other=deck.get(at)
            if other is None or other in ('heat-pit','cold-trench') or at in stairs:continue
            H=ground(at)
            if H==h and fl==other:continue
            X,Z=metres((x+.5*dx,z+.5*dz))
            hx=.047 if dx else .725;hz=.047 if dz else .725
            if H==h:
                box('steel',X-hx,h+.003,Z-hz,X+hx,h+.013,Z+hz)
            elif abs(H-h)>.45:
                lo,hi=min(H,h),max(H,h)
                box('iron',X-hx,lo+.025,Z-hz,X+hx,hi-.04,Z+hz)
                box('ochre',X-hx,hi-.045,Z-hz,X+hx,hi+.013,Z+hz)


def stair_rails(stairs,deck,metres,box,pipe,ground):
    # At the actual exposed stair edges the platform is protected by robust
    # low guardrails. Put feet beyond the walkable boundary, not in the route.
    posts={}
    for c,(dx,dz) in stairs.items():
        x,z=c
        for sign in (-1,1):
            tx,tz=-dz*sign,dx*sign
            at=x+tx,z+tz
            if deck.get(at) not in ('heat-pit','cold-trench'):continue
            X,Z=metres((x+.54*tx,z+.54*tz));h=ground(c)
            box('iron',X-.11,h+.02,Z-.11,X+.11,h+.16,Z+.11)
            pipe('steel',(X,h+.06,Z),(X,h+.93,Z),.048)
            posts[(x,z,tx,tz)]=(X,h+.91,Z)
    for (x,z,tx,tz),p in posts.items():
        dx,dz=stairs[x,z]
        q=posts.get((x+dx,z+dz,tx,tz))
        if q:pipe('ochre',p,q,.056);pipe('steel',(p[0],p[1]-.42,p[2]),(q[0],q[1]-.42,q[2]),.04)


def stair_lighting(stairs,deck,metres,box,q3,ground):
    # The low-angle actual render showed the staircase risers disappearing
    # into darkness. Integrate small work lamps into existing stair guards,
    # with actual colored point sources at the visible lenses.
    fixtures=[]
    for c in ((10,7),(12,7),(23,13),(25,15),(34,21),(34,23),(39,24),(35,6)):
        if c not in stairs:continue
        x,z=c;dx,dz=stairs[c]
        tx,tz=-dz,dx
        if deck.get((x+tx,z+tz)) not in ('heat-pit','cold-trench',None):
            tx,tz=-tx,-tz
        X,Z=metres((x+.53*tx,z+.53*tz));h=ground(c)
        # Each narrow lens supports a guard upright and shines towards the
        # walking surface. Use cold blue at feed, warm at channel/return.
        k='cyan' if x<16 or z<9 else 'amber'
        color=[.47,.80,1.] if k=='cyan' else [1.,.67,.35]
        box('iron',X-.115,h+.025,Z-.115,X+.115,h+.62,Z+.115)
        box('steel',X-.13,h+.59,Z-.13,X+.13,h+.69,Z+.13)
        box(k,X-.088,h+.69,Z-.088,X+.088,h+.81,Z+.088)
        fixtures.append(dict(origin=q3((X-.14*tx,h+.90,Z-.14*tz)),radius=5,intensity=440,color=color))
    return fixtures


def terrace_guards(deck,stairs,metres,box,pipe,ground):
    # Directly along each real upper/lower edge. The high-depth vertical
    # fascia below is built by floor_junctions; these are physical open rails
    # to retain the visible view of the lower work deck, not opaque walls.
    for (x,z),key in deck.items():
        if key in ('heat-pit','cold-trench') or (x,z) in stairs:continue
        h=ground((x,z))
        for dx,dz in ((0,-1),(1,0),(0,1),(-1,0)):
            c=x+dx,z+dz
            if c in stairs or deck.get(c) in (None,'heat-pit','cold-trench'):continue
            if h-ground(c)<=.45:continue
            X,Z=metres((x+.48*dx,z+.48*dz));tx,tz=-dz,dx
            for k in (-.68,.68):
                a,b=X+tx*k,Z+tz*k
                box('iron',a-.075,h+.015,b-.075,a+.075,h+.12,b+.075)
                pipe('steel',(a,h+.06,b),(a,h+.88,b),.046)
            for y,col,r in ((h+.46,'steel',.038),(h+.86,'ochre',.052)):
                pipe(col,(X-tx*.71,y,Z-tz*.71),(X+tx*.71,y,Z+tz*.71),r)


def cold_control_island(metres,box,drum,pipe,ground):
    raw=box,drum,pipe;box,drum,pipe=lifted_art(*raw,ground((19,6)))
    x,z=metres((19.5,6))
    # Industrial operator desk with real angled-look screen blocks and
    # protected input strip. Its authored two-cell cover envelope is low.
    box('iron',x-1.42,.02,z-.64,x+1.42,.16,z+.64)
    box('petrol',x-1.36,.16,z-.51,x+1.36,.60,z+.51)
    box('silver',x-1.44,.60,z-.62,x+1.44,.70,z+.62)
    for k in (-1,1):
        a=x+k*.63
        box('black',a-.53,.70,z-.48,a+.53,.84,z+.10)
        box('scope',a-.46,.835,z-.39,a+.46,.852,z+.06)
        for j in range(4):box('cyan',a-.41,.853,z-.30+.08*j,a-.06,.861,z-.284+.08*j)
        box('steel',a-.37,.71,z+.20,a+.37,.758,z+.47)
        for i in range(5):box('ivory',a-.28+i*.135,.76,z+.25,a-.19+i*.135,.78,z+.35)
    for a in (-1.24,1.24):
        box('ochre',x+a-.09,.25,z+.50,x+a+.09,.49,z+.54)
    # Visible supply and return lines attached to the real balcony's fascia.
    box,drum,pipe=raw
    X,Z=metres((16,9.5));U,_=metres((19.5,9.5))
    for hh,col in ((.35,'petrol'),(.80,'teal')):
        pipe(col,(X-.2,hh,Z+.12),(U+.15,hh,Z+.12),.10)
        for i in range(16,20):
            xx,_=metres((i,9.5));pipe('silver',(xx-.06,hh,Z+.12),(xx+.06,hh,Z+.12),.13)
        pipe(col,(U+.15,hh,Z+.12),(U+.32,hh-.18,Z+.12),.10)

def service_equipment(metres,box,drum,pipe,ground):
    # Twin compressor vessels and the motor/return assembly. Their tubes and
    # plinth occupy exactly the same three authored cover cells. The side
    # opposite the operator approach faces the feed passage.
    raw=box,drum,pipe;box,drum,pipe=lifted_art(*raw,ground((7,27)))
    x,z=metres((7,27))
    box('iron',x-2.14,.02,z-.68,x+2.14,.19,z+.68)
    box('steel',x-2.06,.19,z-.58,x+2.06,.26,z+.58)
    for a,col in ((x-1.42,'petrol'),(x,'teal')):
        drum('steel',a,z,.26,.43,.58)
        drum(col,a,z,.43,1.58,.54)
        drum('iron',a,z,1.58,1.67,.59)
        drum('steel',a,z,1.67,1.85,.45)
        for k in (.56,1.37):drum('silver',a,z,k,k+.085,.57)
        pipe('iron',(a,.93,z-.49),(a,.93,z-.62),.135)
        pipe('ochre',(a,.93,z-.62),(a,.93,z-.65),.11)
        pipe('steel',(a-.18,1.82,z),(a-.18,1.99,z),.11)
    a=x+1.40
    box('petrol',a-.62,.26,z-.54,a+.62,1.36,z+.54)
    box('steel',a-.65,1.36,z-.59,a+.65,1.49,z+.59)
    for i in range(7):
        box('black',a-.44+i*.135,.48,z-.56,a-.37+i*.135,1.19,z-.54)
    box('glass',a-.40,.87,z-.61,a+.40,1.14,z-.565)
    for i in range(3):box('cyan',a-.32,.91+i*.065,z-.623,a+.21,.935+i*.065,z-.613)
    for hh,col in ((.33,'oxide'),(1.99,'petrol')):
        pipe(col,(x-1.60,hh,z+.35),(x+1.63,hh,z+.35),.10)
        for dx in (-1.68,-.25,1.30):pipe('silver',(x+dx-.06,hh,z+.35),(x+dx+.06,hh,z+.35),.135)
    pipe('teal',(a,1.49,z+.32),(a,1.99,z+.35),.13)
    # A low fixed workbench with vise and tool drawers, sized for actual
    # soldiers to duck behind it, not another repeated turbine/barrel.
    box,drum,pipe=lifted_art(*raw,ground((17,27)))
    x,z=metres((17.5,27))
    box('iron',x-1.42,.02,z-.60,x+1.42,.12,z+.60)
    box('oxide',x-1.32,.12,z-.48,x+1.32,.54,z+.48)
    box('steel',x-1.41,.54,z-.64,x+1.41,.66,z+.64)
    for a in (-.90,0,.90):
        for y in (.22,.40):
            box('black',x+a-.40,y,z-.51,x+a+.40,y+.14,z-.48)
            box('silver',x+a-.14,y+.05,z-.545,x+a+.14,y+.09,z-.51)
    box('iron',x-.90,.66,z-.23,x-.29,.71,z+.23)
    box('brass',x-.88,.71,z-.16,x-.34,.79,z+.16)
    box('silver',x-.72,.79,z-.16,x-.59,.84,z+.16)
    box('black',x+.40,.66,z-.25,x+1.16,.72,z+.32)
    for v in range(4):box('steel',x+.48+.16*v,.72,z-.18,x+.53+.16*v,.76,z+.22)

def plant_monitoring(metres,box,drum,pipe,ground):
    # The upper deck reads as an inspection gallery. A tall bank of
    # counters, analog gauges and actual face slats is not a flat wall image.
    raw=box,drum,pipe;box,drum,pipe=lifted_art(*raw,ground((29,5)))
    x,z=metres((29.5,5))
    box('iron',x-1.42,.02,z-.64,x+1.42,.15,z+.64)
    box('oxide',x-1.36,.15,z-.54,x+1.36,1.56,z+.54)
    box('steel',x-1.42,1.56,z-.62,x+1.42,1.75,z+.62)
    for a in (-.68,.68):
        box('black',x+a-.55,.42,z+.54,x+a+.55,1.42,z+.59)
        box('glass',x+a-.47,.92,z+.59,x+a+.47,1.33,z+.63)
        for k in range(3):box('amber',x+a-.40,.96+.11*k,z+.632,x+a+.29,1.0+.11*k,z+.648)
        for i in range(5):box('silver',x+a-.42+i*.18,.49,z+.60,x+a-.35+i*.18,.78,z+.624)
        for k in (-.19,.19):pipe('brass',(x+a+k,1.75,z-.20),(x+a+k,1.85,z-.20),.11)
    pipe('black',(x-1.34,1.85,z-.21),(x+1.34,1.85,z-.21),.09)
    # Low horizontal pump body (distinct from the upright compressor).
    # All parts remain under the fixed .84m low-cover top.
    box,drum,pipe=lifted_art(*raw,ground((39,30)))
    x,z=metres((39.5,30))
    box('iron',x-1.42,.015,z-.65,x+1.42,.12,z+.65)
    pipe('teal',(x-1.16,.45,z),(x+.87,.45,z),.29)
    for dx in (-1.01,-.53,.61):pipe('silver',(x+dx-.06,.45,z),(x+dx+.06,.45,z),.34)
    for dz in (-.39,.39):
        pipe('steel',(x+.44,.34,z),(x+.44,.34,z+dz),.12)
        pipe('iron',(x+.44,.34,z+dz),(x+.44,.68,z+dz),.10)
        drum('ochre',x+.44,z+dz,.68,.75,.19)
    pipe('iron',(x+.88,.45,z),(x+1.33,.45,z),.18)
    pipe('cyan',(x+1.33,.45,z),(x+1.40,.45,z),.13)
    for k in (-.82,.15):
        box('steel',x+k-.10,.12,z-.48,x+k+.10,.35,z+.48)

def exit_inspection(metres,box,drum,pipe,ground):
    # Two real inspection columns, not signs on a bare wall or imaginary
    # machines; their clip envelopes leave the central three-cell exit clear.
    raw=box,drum,pipe
    for cx in (38,42):
        box,drum,pipe=lifted_art(*raw,ground((cx,8)))
        x,z=metres((cx,8))
        box('iron',x-.61,.01,z-.6,x+.61,.17,z+.6)
        box('teal',x-.49,.17,z-.48,x+.49,1.52,z+.48)
        box('steel',x-.57,1.52,z-.55,x+.57,1.75,z+.55)
        box('black',x-.36,.52,z+.48,x+.36,1.38,z+.53)
        box('glass',x-.29,.86,z+.53,x+.29,1.29,z+.56)
        for k in range(4):box('cyan',x-.24,.91+.08*k,z+.562,x+.16,.94+.08*k,z+.58)
        for k in (-.35,.35):box('silver',x+k-.05,.24,z+.49,x+k+.05,.69,z+.53)
        box('ochre',x-.25,1.60,z+.55,x+.25,1.72,z+.57)
        pipe('steel',(x,1.75,z),(x,1.87,z),.14)
        drum('cyan',x,z,1.86,1.93,.11)
