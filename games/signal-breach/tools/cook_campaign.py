"""Cook original mission decks with the shared Quake III BSP toolchain.

Author one room graph: its filled cells drive the visual architecture, solid collision,
sight/cover, objective cells and vent mouths. Nothing here is drawn by a second world renderer.
"""
import argparse,json,math,shutil,sys,tempfile
from collections import defaultdict,deque
from pathlib import Path
from campaign_decks import DECKS,ROLES
import campaign_thermal as thermal
import campaign_sump as sump
import campaign_infirmary as infirmary
import campaign_archive as archive
import campaign_vector as vector
import campaign_habitat as habitat
from campaign_landmarks import add_landmark,add_boarding_seal
from campaign_signs import FREIGHT_STENCILS,paint as paint_signs
from tactical_bsp_cook import ROOT,ase,box_polys,q3,write_cooked_level,compile_world,round_polys,role_key
from cold_return_props import PAINT,LENSES,finish_uv,placed_faces
from prop_salvage import crew_pod

ENV=ROOT/'games/signal-breach/environment'
MAT=ROOT/'resources/industrial-surfaces'
sys.path.insert(0,str(ROOT/'tools/art'))
from level_surface_palette import resolve,pins,PROFILE
import industrial_profile as profile_tools
from andromeda_campaign import bindings
STEP=1.5
DIR=((0,-1),(1,0),(0,1),(-1,0))
# Shared BSP packaging with standalone, terrain-specific deck designs.
def spans(field):
    """Cover unit cells with disjoint same-material rectangles, no per-cell boxes in the BSP."""
    rows=defaultdict(list)
    for (x,z),key in field.items():rows[z].append((x,key))
    previous={}
    for z in range(min(rows),max(rows)+2):
        run={}
        for x,key in sorted(rows[z]):
            if run and x==last+1 and key==prior:
                start=run.pop((first,last,prior));run[first,x,key]=start
            else:
                first=x;run[x,x,key]=z
            last=x;prior=key
        for k in sorted(previous.keys()-run.keys()):yield (*k,previous[k],z-1)
        previous={k:previous.get(k,z) for k in run}

def shortest(floor,start,end,elevation=None):
    seen={start:0};queue=deque([start])
    while queue:
        x,z=queue.popleft()
        if (x,z)==end:return seen[x,z]
        for dx,dz in ((1,0),(0,1),(-1,0),(0,-1),(-1,-1),(1,-1),(-1,1),(1,1)):
            at=x+dx,z+dz
            if at not in floor or at in seen or dx and dz and ((x+dx,z) not in floor or (x,z+dz) not in floor):continue
            if elevation:
                h=elevation.get((x,z),0);H=elevation.get(at,0)
                if abs(H-h)>3 or dx and dz and (h!=H or elevation.get((x+dx,z),0)!=h or elevation.get((x,z+dz),0)!=h):continue
            seen[at]=1+seen[x,z];queue.append(at)
    raise ValueError(f'No traversable route from {start} to {end}')

def design(d):
    if d.scheme=='thermal':return thermal.design(d.goals)
    if d.scheme=='sump':return sump.design(d.goals)
    if d.scheme=='infirmary':return infirmary.design(d.goals)
    if d.scheme=='archive':return archive.design(d.goals)
    if d.scheme=='vector':return vector.design(d.goals)
    if d.scheme=='habitat':return habitat.design(d.goals)
    cells={a:(col,row) for row,line in enumerate(d.rooms) for col,a in enumerate(line) if a!='.'}
    dims=(len(d.rooms[0])*d.pitch+1,len(d.rooms)*d.pitch+1);w,h=dims
    assert max(dims)<=64 and all(len(line)==len(d.rooms[0]) for line in d.rooms)
    center={a:(col*d.pitch+6,row*d.pitch+6) for a,(col,row) in cells.items()}
    if d.scheme != 'freight':raise ValueError(d.scheme)
    fp={};cover={};wall='oxide'
    for a,(x,z) in center.items():
        rx,rz={'A':(4,3),'B':(3,3),'C':(5,4),'D':(3,4),'E':(4,4),
               'F':(5,4),'G':(5,4),'H':(5,4),'I':(4,3),'J':(4,4)}[a]
        for dz in range(-rz,rz+1):
            for dx in range(-rx,rx+1):
                if a in 'ADJ' and abs(dx)+abs(dz)>rx+rz-2:continue
                if a=='C' and dz>2 and dx<-2:continue
                fl={'A':'industrial/zinc','B':'industrial/zinc','C':'industrial/ceramic','D':'intake',
                    'E':'industrial/foundry','F':'industrial/zinc','G':'work-pad','H':'industrial/foundry','I':'bridge','J':'recovery'}[a]
                # Four service hatches inboard of real equipment. Previously
                # three entire rooms were covered in identical access rings.
                if (a,dx,dz) in (('A',-2,-2),('E',2,1),('H',-2,-3),('H',2,3)):fl='pressure'
                if a in 'AEH' and abs(dz)==rz:fl='work-pad'
                if a in 'BF' and dx==-rx+1:fl='service-lane'
                if a in 'FH' and dz==0:fl='loading-lane'
                if a=='C' and dx in (0,1) and dz in (-1,0,1):fl='work-pad'
                fp[x+dx,z+dz]=fl
    # These are actual service positions: mooring winches near the lock,
    # stack pockets to the side of the transfer line, kit at the crane.
    freight={'A':[(-2,-1,'winch')],'B':[(2,1,'freight'),(1,2,'case')],
        'C':[(3,-2,'freight'),(-1,2,'stack')],'D':[(-1,2,'dewar'),(1,2,'case')],
        'E':[(-2,-2,'stack'),(2,2,'winch')], 'F':[(-3,-2,'stack'),(-2,-2,'case'),(2,2,'freight')],
        'G':[(1,-2,'freight'),(2,-2,'stack')], 'H':[(-2,-2,'winch'),(2,2,'dewar'),(1,-2,'case')],
        'I':[(-2,1,'case'),(2,-1,'freight'),(-3,-1,'stack')], 'J':[(2,-2,'winch')]}
    for room,items in freight.items():
        x,z=center[room]
        for i,(dx,dz,asset) in enumerate(items):cover[x+dx,z+dz]=(asset,i)
    # Reserved footprint of the actual tractor and its boardable crew coach,
    # including low-body collision; the legal extraction cell is at its steps.
    x,z=center['J']
    for k in (-1,0,1):
        for j in (-2,-1):cover[x+k,z+j]=('crew-pod',0)
    for k in (-3,-2):cover[x+k,z-1]=('tractor',0)
    for room,kind,_ in d.goals:
        if kind=='use':
            x,z=center[room];cover[x+1,z]=('console',0)
    seen=set()
    for seq in d.links.split():
        for a,b in zip(seq,seq[1:]):
            edge=tuple(sorted((a,b)))
            if edge in seen:continue
            seen.add(edge);x,z=center[a];X,Z=center[b]
            if abs(x-X)+abs(z-Z)!=d.pitch:raise ValueError((d.key,'bad link',a,b))
            vertical=x==X
            for p in range(min(z,Z) if vertical else min(x,X),(max(z,Z) if vertical else max(x,X))+1):
                for k in range(-1,2):
                    cell=(x+k,p) if vertical else (p,z+k)
                    fp.setdefault(cell,'service-lane')
    # The transfer shed is one double-height, double-bay room, not two
    # arena boxes with a doorway. An open north/south aisle joins the rails.
    x,z=center['F'];X,_=center['G']
    for k in range(x+4,X-3):
        for j in range(z-4,z+5):fp[k,j]='bridge' if abs(j-z)<2 else 'work-pad'
    # Receiving vestibule opens across a wide loading apron to the mid-deck;
    # sill paint follows the opening, not an imaginary wall.
    x,z=center['E'];_,Z=center['H']
    for j in range(z+3,Z-2):
        for k in range(x-2,x+3):fp[k,j]='service-lane'
    # Recessed cargo conveyors traverse the double shed and the hoist apron.
    # The same pit tag controls the Q3 floor elevation and tactical gap.
    # Solid intervening deck tiles form real walkable crossings, not decals.
    x,z=center['H']
    for k in (-4,-3,-2,2,3,4):
        for j in (-1,0):fp[x+k,z+j]='conveyor-pit'
    x,z=center['F'];X,_=center['G']
    for k in range(x+2,X):
        if k in (x+5,x+6):continue
        for j in (-1,0):fp[k,z+j]='conveyor-pit'
    # The manifest office opens directly into the freight shed. Flanking
    # through receiving remains an option; don't force a second lap of B.
    u,v=center['C'];_,V=center['F']
    for j in range(v+4,V-4):
        for k in (-1,0,1):fp[u+k,j]='service-lane' if k else 'bridge'
    walls={(x+dx,z+dz):wall for x,z in fp for dx,dz in DIR if (x+dx,z+dz) not in fp}
    assert all(0<=x<w and 0<=z<h for x,z in set(walls)|set(fp))
    return center,fp,walls,cover,dims

def package(d):
    layout=design(d)
    theme={'thermal':thermal,'sump':sump,'infirmary':infirmary,'archive':archive,'vector':vector,'habitat':habitat}.get(d.scheme)
    if theme:centers,deck,walls,cover,(w,h),elevation,stairs=layout
    else:centers,deck,walls,cover,(w,h)=layout;elevation={};stairs={}
    def ground(cell):return elevation.get(cell,0)*.15 if elevation else 0
    trim='cargo' if d.scheme=='freight' else 'edge'
    gaps=('heat-pit','conveyor-pit','cold-trench','water-pit')
    ox,oz=-(w-1)*STEP/2,-(h-1)*STEP/2
    def metres(c):return ox+c[0]*STEP,oz+c[1]*STEP
    palette=PAINT|habitat.PAINT if theme==habitat else PAINT
    solids=[];faces=defaultdict(list);aliases={};paints={}
    def brush(role,x,y,z,X,Y,Z):
        key=role_key(role,'breach');aliases[key]=role
        faces3=[ [(*q3(p),*st) for p,st in zip(ps,uv)] for ps,uv in box_polys([role,'box',x,y,z,X,Y,Z])]
        solids.append(dict(material=key,detail=False,faces=faces3))
    def detail(key,shape,*v):
        alias='breach/prop_'+key;aliases[alias]='industrial/prop-detail';paints[alias]=[palette[key],key in LENSES]
        row=['industrial/prop-detail',shape,*v]
        for points,uv in (round_polys(row) if shape in ('drum','pipe') else box_polys(row)):
            uv=finish_uv(key,uv)
            group=(alias,math.floor(points[0][0]/12),math.floor(points[0][2]/12))
            for j in range(1,len(points)-1):faces[group].append([(points[p],uv[p]) for p in (0,j,j+1)])
    def box(c,*v):detail(c,'box',*v)
    def textured_box(role,selected,*v):
        # Shared vertex-lit static model face, fitted UVs instead of tiny geometry
        # for printed detail. No runtime nodes/material recipe per fixture.
        alias='breach/prop_texture_'+role.replace('/','_').replace('-','_')
        aliases[alias]=role;paints[alias]=[0xffffff,False]
        for i,(points,uv) in enumerate(box_polys([role,'fit',*v])):
            if i not in selected:continue
            group=(alias,math.floor(points[0][0]/12),math.floor(points[0][2]/12))
            for j in range(1,len(points)-1):faces[group].append([(points[p],uv[p]) for p in (0,j,j+1)])
    def drum(c,x,z,y,Y,r):detail(c,'drum',x,y,z,Y,r)
    def pipe(c,a,b,r):detail(c,'pipe',*a,*b,r)
    def fitted(model,x,z,w,d,height,turn=0,base=0):
        hull=[x-w/2,base,z-d/2,x+w/2,base+height,z+d/2]
        for key,points,normal,uv in placed_faces({'solids':[hull]},dict(model=model,solid=0,base=base+.01,top=base+height,turns=turn),crew_pod if model=='crew_pod' else None):
            alias='breach/prop_'+key;aliases[alias]='industrial/prop-detail';paints[alias]=[palette[key],key in LENSES]
            group=(alias,math.floor(points[0][0]/12),math.floor(points[0][2]/12))
            for j in range(1,len(points)-1):faces[group].append([(points[p],uv[p]) for p in (0,j,j+1)])
    vents={};mouth={};used=set(cover)
    for spec in d.foes.split():
        room,role,_=spec.split('/');cx,cz=centers[room]
        if theme and role=='titan':
            x,z=theme.titan_anchor(centers);vents[room]=(x,z);used.update((x+i,z+j) for i in range(2) for j in range(2));continue
        if theme in (infirmary,archive) and role=='prism':
            x,z=theme.prism_anchor(centers);assert (x,z) in deck and (x,z) not in used;vents[room]=(x,z);used.add((x,z));continue
        if role not in ROLES:raise ValueError(('unknown enemy',role))
        candidates=[]
        for (x,z) in deck:
            if deck[x,z] in gaps or (x,z) in stairs or (x,z) in used or max(abs(x-cx),abs(z-cz))>5:continue
            for dx,dz in DIR:
                if (x+dx,z+dz) in walls:
                    candidates.append((abs(x-cx)+abs(z-cz),z,x,dx,dz))
        if not candidates:raise ValueError(('no fitted vent',room))
        explicit=theme.vent_mount(room) if theme and hasattr(theme,'vent_mount') else None
        if explicit:
            x,z,dx,dz=explicit;assert (x,z) in deck and (x,z) not in used and (x,z) not in stairs and (x+dx,z+dz) in walls
        else:_,z,x,dx,dz=min(candidates)
        used.add((x,z));vents[room]=(x,z);mouth[(x+dx,z+dz)]=(x,z,dx,dz)
    if theme in (infirmary,archive,vector,habitat):
        theme.floor(deck,stairs,ground,metres,brush,spans)
    else:
        for x,X,tag,z,Z in spans({c:(fl,elevation.get(c,0)) for c,fl in deck.items() if c not in stairs} if elevation else deck):
            fl,code=tag if elevation else (tag,0)
            y=code*.15 if elevation else 0
            left,near=metres((x-.5,z-.5));right,far=metres((X+.5,Z+.5))
            if fl=='water-pit':sump.water_basin(left,near,right,far,box,pipe,brush)
            elif fl=='heat-pit':thermal.heat_channel(left,near,right,far,box,pipe,brush)
            elif fl=='cold-trench':thermal.cold_trench(left,near,right,far,box,pipe,brush)
            elif fl=='conveyor-pit':
                brush('industrial/grate',left,-1.23,near,right,-1.02,far)
                for x0 in (left+.15,right-.15):box('iron',x0-.12,-.93,near+.08,x0+.12,-.39,far-.08)
                for j in range(round((right-left)/.58)):
                    k=left+.37+j*.58
                    pipe('steel',(k,-.62,near+.17),(k,-.62,far-.17),.16)
                for z0 in (near+.045,far-.045):box('ochre',left,-.29,z0-.04,right,-.08,z0+.04)
            else:brush(fl if '/' in fl else 'andromeda-floor/'+fl,left,-.40,near,right,y,far)
    for (x,z),(dx,dz) in stairs.items():
        # Three genuine 15cm-high treads per stair cell. The middle tread
        # top agrees exactly with its authoritative centre height.
        cx,cz=metres((x,z));h0=ground((x,z))
        for k in (-1,0,1):
            X,Z=cx+dx*k*.5,cz+dz*k*.5
            hx=.25 if dx else .75;hz=.25 if dz else .75
            top=h0+k*.15
            # Real flush textured nosing. A ten-centimetre axial band is
            # part of the actual tread brush rather than a second raised prop.
            # The vertical riser shares the same trim material and clearance.
            nose= 'andromeda-trim/sill' if d.scheme in ('sump','infirmary','archive','vector','habitat') or x<16 or z<9 else 'andromeda-trim/cargo'
            if dx>0:
                brush(nose,X-hx,-.4,Z-hz,X-hx+.10,top,Z+hz)
                brush('industrial/zinc',X-hx+.10,-.4,Z-hz,X+hx,top,Z+hz)
            elif dx<0:
                brush(nose,X+hx-.10,-.4,Z-hz,X+hx,top,Z+hz)
                brush('industrial/zinc',X-hx,-.4,Z-hz,X+hx-.10,top,Z+hz)
            elif dz>0:
                brush(nose,X-hx,-.4,Z-hz,X+hx,top,Z-hz+.10)
                brush('industrial/zinc',X-hx,-.4,Z-hz+.10,X+hx,top,Z+hz)
            else:
                brush(nose,X-hx,-.4,Z+hz-.10,X+hx,top,Z+hz)
                brush('industrial/zinc',X-hx,-.4,Z-hz,X+hx,top,Z+hz-.10)
    if d.scheme=='sump':
        sump.shell(deck,walls,mouth,metres,brush,box,ground)
    elif theme in (infirmary,archive,vector,habitat):
        theme.shell(deck,walls,mouth,metres,brush,box,ground)
    else:
        wall_fields={c:(k,elevation.get(c,0)) if elevation else k for c,k in walls.items() if c not in mouth}
        for x,X,tag,z,Z in spans(wall_fields):
            wl,code=tag if elevation else (tag,0)
            y=code*.15 if elevation else 0
            l,n=metres((x-.5,z-.5));r,b=metres((X+.5,Z+.5))
            brush('industrial/'+wl,l,-.20,n,r,y+2.52,b)
            brush('andromeda-trim/'+trim if d.scheme=='freight' else 'industrial/'+wl,l,y+2.52,n,r,y+2.70,b)
    # Cut a shallow duct out of the actual structural wall. Its backstop still
    # blocks a standing soldier and LOS, independently tested from the BSP.
    for x,z,dx,dz in mouth.values():
        X,Z=metres((x+.5*dx,z+.5*dz));tx,tz=-dz,dx
        base=ground((x,z));top=ground((x+dx,z+dz))+2.52
        def duct(role,u,depth,y,U,far,Y):
            a=(X+tx*u+dx*depth,y,Z+tz*u+dz*depth);b=(X+tx*U+dx*far,Y,Z+tz*U+dz*far)
            brush(role,*map(min,zip(a,b)),*map(max,zip(a,b)))
        wallRole=walls[(x+dx,z+dz)] if '/' in walls[(x+dx,z+dz)] else 'industrial/'+walls[(x+dx,z+dz)]
        duct(wallRole,-.75,.71,-.2 if elevation else 0,.75,1.5,top)
        duct(wallRole,-.75,0,-.2 if elevation else 0,-.66,.72,top);duct(wallRole,.66,0,-.2 if elevation else 0,.75,.72,top)
        duct(wallRole,-.66,0,base+1.64,.66,.72,top)
        if elevation and base>0:duct(wallRole,-.66,0,-.2,.66,.72,base)
        duct('andromeda-trim/'+trim if d.scheme=='freight' else wallRole,-.75,0,top,.75,1.5,top+.18)
    # Model furniture is baked, vertex lit; collision boxes below DON'T draw a second copy.
    clips=[]
    for (cx,cz),(style,i) in cover.items():
        x,z=metres((cx,cz));base=ground((cx,cz));a,b=.72,.72;tall=style in ('stack','crew-pod','tractor','feedbank','heatbank','compressorbank','inspectionbank','exitbank')
        H={'stack':1.61,'crew-pod':2.17,'tractor':1.42,'feedbank':1.95,'heatbank':1.72,'controlbank':.88,'compressorbank':2.13,'workbench':.84,'inspectionbank':1.96,'pumpbank':.84,'exitbank':1.94}.get(style,.84)
        if d.scheme=='sump' and style in sump.HEIGHTS:H=sump.HEIGHTS[style]
        if theme in (infirmary,archive,vector,habitat) and style in theme.HEIGHTS:H=theme.HEIGHTS[style]
        clips.append(dict(kind='solidclip',min=q3((x-a,base,z+b)),max=q3((x+a,base+H,z-b))))
        if style in sump.HEIGHTS or style in infirmary.HEIGHTS or style in archive.HEIGHTS or style in vector.HEIGHTS or style in habitat.HEIGHTS or style in ('crew-pod','tractor','feedbank','returnbank','heatbank','controlbank','compressorbank','workbench','inspectionbank','pumpbank','exitbank'):continue # one shared mesh across the contiguous occupied area
        if style in ('winch','dewar','freight','stack','console','turbine','valve'):
            fitted('freight' if style=='stack' else style,x,z,1.44,1.44,H,(cx+cz)%4,base)
        elif style=='case':
            box('iron',x-.67,base+.03,z-.68,x+.67,base+.18,z+.68)
            box('petrol',x-.65,base+.18,z-.65,x+.65,base+H-.08,z+.65)
            for k in (-.44,.44):box('silver',x+k-.044,base+H-.09,z-.66,x+k+.044,base+H,z+.66)
        else:raise ValueError(('unknown fixture',style))
    if d.scheme=='freight':
        x,z=metres(centers['J'])
        fitted('crew_pod',x,z-2.25,4.40,2.91,2.17)
        fitted('tug',x-3.75,z-1.50,2.95,1.47,1.42,2)
        pipe('steel',(x-2.16,.65,z-2.10),(x-2.60,.65,z-1.52),.12)
        add_landmark(d,centers,deck,metres,box,drum,pipe)
        add_boarding_seal(centers,metres,box,pipe)
    elif d.scheme=='sump':
        sump.art(deck,walls,mouth,metres,box,drum,pipe,ground,stairs)
    elif theme==habitat:
        habitat.art(deck,walls,mouth,metres,box,drum,pipe,ground,stairs,cover)
    elif theme==vector:
        vector.art(deck,walls,mouth,metres,box,drum,pipe,ground,stairs,cover)
    elif theme==archive:
        archive.art(deck,walls,mouth,metres,box,drum,pipe,ground,stairs,cover,textured_box)
    elif theme==infirmary:
        infirmary.art(deck,walls,mouth,metres,box,drum,pipe,ground,stairs,cover)
    else:
        thermal.landmark(centers,deck,metres,box,drum,pipe)
        thermal.wall_features(deck,walls,mouth,metres,box,ground)
        thermal.throat_frames(deck,walls,metres,box,ground,stairs)
        thermal.plant_banks(metres,box,drum,pipe,ground)
        thermal.furnace_baffles(metres,box,pipe)
        thermal.pressure_seals(deck,walls,metres,box,pipe,ground)
        thermal.hazard_edges(deck,metres,box,ground,stairs)
        thermal.floor_junctions(deck,metres,box,ground,stairs)
        thermal.stair_rails(stairs,deck,metres,box,pipe,ground)
        thermal.terrace_guards(deck,stairs,metres,box,pipe,ground)
        thermal.cold_control_island(metres,box,drum,pipe,ground)
        thermal.service_equipment(metres,box,drum,pipe,ground)
        thermal.plant_monitoring(metres,box,drum,pipe,ground)
        thermal.exit_inspection(metres,box,drum,pipe,ground)
    # Every vent gets a real inset-grate silhouette in the wall and a visible amber brow.
    for x,z,dx,dz in mouth.values():
        X,Z=metres((x+.48*dx,z+.48*dz));t=(dz,-dx);base=ground((x,z))
        def panel(key,along,depth,y,Y,offset=0):
            midX=X+offset*t[0];midZ=Z+offset*t[1]
            hx=abs(t[0])*along+abs(dx)*depth;hz=abs(t[1])*along+abs(dz)*depth
            box(key,midX-hx,y,midZ-hz,midX+hx,Y,midZ+hz)
        # Set the opaque back behind the rim, not a grille painted onto a wall.
        def local(key,u,dep,y,U,D,Y):
            a=(X+t[0]*u+dx*dep,y+base,Z+t[1]*u+dz*dep);b=(X+t[0]*U+dx*D,Y+base,Z+t[1]*U+dz*D)
            box(key,*map(min,zip(a,b)),*map(max,zip(a,b)))
        local('black',-.65,.65,.025,.65,.675,1.61)
        local('steel',-.65,.05,.025,.65,.66,.105)
        for k in (-1,1):
            u=.67*k;local('ochre',u-.068,-.07,.03,u+.068,.23,1.70)
            local('amber',u-.055,-.095,1.28,u+.055,-.074,1.53)
        local('iron',-.79,-.08,1.63,.79,.24,1.80)
        local('stripe',-.65,-.10,.09,.65,.14,.20)
        # Upper louvers remain in the open position; the silhouette below reads as a mouth.
        for j in range(3):local('silver',-.63,.10+j*.05,1.12+j*.16,.63,.24+j*.05,1.18+j*.16)
        for k in (-1,1):
            u=.55*k
            for j in range(2):
                local('orange',u-.10,-.3-.34*j,.001,u+.10,-.17-.34*j,.015)
    gates=[];doors=[]
    units=[];roles=[];groups=[];targets=[];volumes=[];waves=[];secured={};trigs=defaultdict(list)
    cx,cz=centers[d.start]
    for dx,dz in ((0,0),(-1,0),(0,1),(1,0)):
        units.append([cx+dx,cz+dz,0,0]);roles.append(None)
    for ent in d.foes.split():
        room,kind,activation=ent.split('/');x,z=vents[room];cell=[x,z,0]
        if cell in [u[:3] for u in units]:raise ValueError(('occupied',room,cell))
        secured[room]=len(units);units.append([*cell,1]);roles.append(kind)
        if activation!='-':
            wave=('region-' if theme and kind=='titan' else 'duct-')+room.lower();waves.append(dict(name=wave,encounter=len(groups)))
            groups.append([cell]);trigs[activation].append(dict(spawn=wave))
            # A different valid route can miss the approach tripwire. The
            # named sentinel also answers its own room; replaying the wave
            # is idempotent and can never revive an already fallen actor.
            if activation!=room and any(g[0]==room and g[1]=='secure' for g in d.goals):
                trigs[room].append(dict(spawn=wave))
    if theme==habitat:
        gate,door=theme.shelter_gate(metres,brush)
        gates.append(gate);doors.append(door)
        trigs['J'].append(dict(open=door['name']))
    def goal_cell(a):return centers[a] if not theme else theme.goal_cell(a,centers)
    def coord(a):return [*goal_cell(a),0]
    for idx,(key,actions) in enumerate(trigs.items(),1):
        x,z=metres(centers[key]);radius=4650;base=ground(centers[key])
        targets.append(dict(id=idx,actions=actions))
        volumes.append(dict(id=idx,target=idx,once=True,teamBits=1,minMM=[round(x*1000)-radius,round(base*1000),round(z*1000)-radius],maxMM=[round(x*1000)+radius,round((base+2)*1000),round(z*1000)+radius]))
    goals=[dict(kind=k,label=t,**({'target':secured[a]} if k=='secure' else {})) for a,k,t in d.goals]
    dest=[coord(a) for a,_,_ in d.goals];exit=dest[-1]
    # Four different inlaid fittings: split assembly pads, consoles, danger grids
    # and the extraction threshold are recognizable without the HUD. All are flush.
    for a,kind,_ in sorted(d.goals):
        x,z=metres(goal_cell(a));base=ground(goal_cell(a));ink={'use':'cyan','rally':'ochre','secure':'orange','extract':'teal'}[kind]
        for sx in (-1,1):
            for sz in (-1,1):
                X=x+.58*sx;Z=z+.58*sz
                box(ink,min(X,X-.24*sx),base+.003,Z-.025,max(X,X-.24*sx),base+.012,Z+.025)
                box(ink,X-.025,base+.003,min(Z,Z-.24*sz),X+.025,base+.012,max(Z,Z-.24*sz))
        if kind=='rally':
            for dx in (-.90,.90):box('brass',x+dx-.09,base+.003,z-.31,x+dx+.09,base+.012,z+.31)
        elif kind=='extract':
            for dz in (-.46,-.20,.06):box('teal',x-.51,base+.003,z+dz,x+.51,base+.012,z+dz+.065)
    # Sconces follow an actual inside wall. Geometry and baked lights share the same
    # physical mounting position; don't float signs or lights in the middle of rooms.
    furnishings=[]
    for a,(cx,cz) in centers.items():
        neighbors=[(x,z,dx,dz) for (x,z) in deck if (x==cx or z==cz) and abs(x-cx)+abs(z-cz)<=5 for dx,dz in DIR if (x+dx,z+dz) in walls and (d.scheme=='freight' or not theme.pressure_wall((x+dx,z+dz)))]
        if not neighbors:continue
        for x,z,dx,dz in (min(neighbors),max(neighbors)) if len(neighbors)>1 else neighbors:
            X,Z=metres((x+.48*dx,z+.48*dz));tx,tz=-dz,dx;base=ground((x,z))
            def slab(key,half,depth,y,Y,offset=0):
                u,v=X+dx*offset,Z+dz*offset
                hx=abs(tx)*half+abs(dx)*depth;hz=abs(tz)*half+abs(dz)*depth
                box(key,u-hx,y+base,v-hz,u+hx,Y+base,v+hz)
            slab('black',.85,.075,1.98,2.38);slab('steel',.94,.09,2.32,2.40)
            slab('amber',.70,.037,2.07,2.26,-.097)
            furnishings.append(q3((X-.35*dx,base+2.22,Z-.35*dz)))
    lights=[];spots=[];brackets=set()
    for a,(cx,cz) in centers.items():
        x,z=metres((cx,cz));cool=a in 'ABDI';warm=a in 'FGH'
        rgb=[.53,.81,1] if cool else ([1,.72,.44] if warm else [.87,.94,1])
        lens='cyan' if cool else ('amber' if warm else 'white')
        if theme:rgb,lens=theme.room_color(a)
        # A visible hood supported by the real north/south bulkhead. Its
        # lower face and point-source position agree to within 12 cm.
        options=[]
        for (u,v) in deck:
            if abs(u-cx)+abs(v-cz)>9:continue
            for dx,dz in DIR:
                if (u+dx,v+dz) in walls and (d.scheme=='freight' or not theme.pressure_wall((u+dx,v+dz))) and all(abs(u+dx-mx)+abs(v+dz-mz)>2 for mx,mz in mouth):
                    options.append((abs(u-cx)+abs(v-cz),v,u,dx,dz))
        _,v,u,dx,dz=min(options);brackets.add((u+dx,v+dz))
        X,Z=metres((u+.49*dx,v+.49*dz));tx,tz=-dz,dx;base=ground((u,v))
        def rail(key,u,dep,y,U,D,Y):
            a=(X+tx*u+dx*dep,base+y,Z+tz*u+dz*dep);b=(X+tx*U+dx*D,base+Y,Z+tz*U+dz*D)
            box(key,*map(min,zip(a,b)),*map(max,zip(a,b)))
        if theme in (infirmary,archive,vector,habitat):
            # Real wall-mounted strip, not a long opaque arm
            # crossing the isometric tactical lens.
            rail('steel',-.96,-.24,2.06,.96,.04,2.45)
            rail('black',-.87,-.27,2.11,.87,-.23,2.40)
            rail(lens,-.81,-.29,2.15,.81,-.27,2.35)
            lx,lz=X-.58*dx,Z-.58*dz
            lights.append(dict(origin=q3((lx,base+2.18,lz)),radius=14,intensity=700,color=rgb))
        else:
            rail('iron',-.42,-.19,2.1,.42,.04,2.63)
            for k in (-.26,.26):rail('steel',k-.06,-1.7,2.53,k+.06,.02,2.66)
            rail('iron',-1.08,-1.86,2.38,1.08,-1.48,2.60)
            rail(lens,-.91,-1.84,2.34,.91,-1.51,2.38)
            lx,lz=X-1.76*dx,Z-1.76*dz
            lights.append(dict(origin=q3((lx,base+2.23,lz)),radius=14,intensity=860,color=rgb))
        color=sum(int(c*255)<<shift for c,shift in zip(rgb,(16,8,0)))
        spots.append([lx,base+2.23,lz,x,ground((cx,cz)),z,color,790,12])
        if d.scheme=='freight' and a=='H':
            # Fixture attached to the nose of the western jib, not a floating
            # light or a crossbar hidden from the camera by engine trickery.
            bx,bz=x-5.50,z-.75
            box('black',bx-.48,4.30,bz-.25,bx+.48,4.46,bz+.19)
            box('white',bx-.35,4.26,bz-.21,bx+.35,4.30,bz+.13)
            lights.append(dict(origin=q3((bx,4.16,bz)),radius=13,intensity=850,color=[.91,.96,1]))
    if d.scheme=='freight':
        x,z=metres(centers['J']);lights.append(dict(origin=q3((x,1.80,z-.40)),radius=8,intensity=380,color=[.61,.91,1]))
    if d.scheme=='sump':lights.extend(sump.local_lights(metres,box,q3,ground,deck,stairs))
    if theme in (infirmary,archive,vector,habitat):lights.extend(theme.local_lights(metres,box,q3,ground,deck,stairs))
    if d.scheme=='thermal':
        lights.extend(thermal.flood_lights(centers,deck,walls,mouth,metres,box,q3,ground))
        lights.extend(thermal.stair_lighting(stairs,deck,metres,box,q3,ground))
    lights.extend(dict(origin=pos,radius=6,intensity=215,color=[.68,.78,1]) for pos in furnishings)
    signs=[]
    stencils=FREIGHT_STENCILS if not theme else thermal.THERMAL_STENCILS if theme==thermal else theme.STENCILS
    for room,(name,label,color) in stencils.items():
        if theme:
            placement=theme.stencil(room,metres)
            if placement:
                X,Y,Z,width,height,yaw=placement
                nx,nz=math.sin(yaw),math.cos(yaw);tx,tz=math.cos(yaw),-math.sin(yaw)
                # The full decal must be backed by the real wall and have a
                # valid front cell. Checking only its centre allowed a
                # letter to hang over a room after authored layout changes.
                for k in range(17):
                    u=width*(k/16-.5)
                    a=(math.floor((X+tx*u-.06*nx-ox)/STEP+.5),
                       math.floor((Z+tz*u-.06*nz-oz)/STEP+.5))
                    front=(a[0]+round(nx),a[1]+round(nz))
                    if a not in walls or a in mouth or front not in deck or deck[front] in gaps or \
                       Y-height*.5<ground(front) or Y+height*.5>ground(a)+2.52:
                        raise ValueError(('Unbacked wall text',d.key,name,a,front))
                signs.append([name,*placement]);continue
        cx,cz=centers[room];choices=[]
        for (u,v) in deck:
            if abs(u-cx)+abs(v-cz)>9:continue
            for dx,dz in DIR:
                tx,tz=-dz,dx
                span=[(u+dx+k*tx,v+dz+k*tz) for k in (-1,0,1)]
                if any(c not in walls or c in mouth for c in span):continue
                if any((u+k*tx,v+k*tz) not in deck for k in (-1,0,1)):continue
                crowded=any(abs(u+dx-bx)+abs(v+dz-bz)<=2 for bx,bz in brackets)
                choices.append((crowded*12+(dz!=-1)*(5 if d.scheme=='freight' else 24)+abs(u-cx)+abs(v-cz),v,u,dx,dz))
        _,v,u,dx,dz=min(choices)
        X,Z=metres((u+.483*dx,v+.483*dz))
        base=ground((u,v));signs.append([name,X,base+1.34,Z,4.0,.75,math.atan2(-dx,-dz)])
        # Two thin reinforced ribs belong to the wall, not the lettering. The
        # transparent letters themselves are direct material decals and never cast.
        tx,tz=-dz,dx
        for off in (-2.28,2.28):
            x,z=X+tx*off,Z+tz*off
            box('iron',x-.10,base+.1,z-.10,x+.10,base+2.45,z+.10)
            box('silver',x-.12,base+.13,z-.12,x+.12,base+.30,z+.12)
    clear={k for k,fl in deck.items() if fl not in gaps}-set(cover)
    walk=[shortest(clear,(cx,cz),tuple(p[:2]),elevation)for (cx,cz),p in zip([centers[d.start]]+[tuple(k[:2]) for k in dest],dest)]
    chars=[' ']*(w*h)
    for (x,z),fl in deck.items():chars[z*w+x]='~' if fl in gaps else '.'
    for x,z in walls:chars[z*w+x]='#'
    for (x,z),(what,_) in cover.items():chars[z*w+x]='#' if (what in sump.TALL or what in infirmary.TALL or what in archive.TALL or what in vector.TALL or what in habitat.TALL or what in ('stack','crew-pod','tractor','feedbank','heatbank','compressorbank','inspectionbank','exitbank')) else 'C'
    chars[exit[1]*w+exit[0]]='E'
    # Unknown geometry outside this cutaway deck is void to movement and vision.
    # Border walls and cover are actual solids, so no additional edge mask is needed.
    grid=dict(width=w,height=h,levels=1,origin=[ox,oz],tiles=''.join(chars),edges=[0]*(w*h),units=units,
              roles=roles,objectives=goals,corporal=0,escortArmor=['Bulwark','Riptide','Relay'],exit=exit,
              destinations=dest,encounters=groups,requireExtraction=True)
    if elevation:grid['elevation']=[elevation.get((x,z),0) for z in range(h) for x in range(w)]
    route=dict(arrival=[*metres(centers[d.start]),0],extraction=list(metres(exit[:2])),gates=gates)
    side=dict(schema=3,levelID=d.key,unitsPerMeter=32,location=d.title,briefing=d.brief,sectorNames=[g['label'] for g in goals],route=route,
              shaders=aliases,propPaint=paints,signs=signs,spots=spots,shadowSpots=[0],tactics=grid)
    world=dict(solids=solids,clip_boxes=clips,start=q3((*metres(centers[d.start])[:1],1.3,metres(centers[d.start])[1])),lights=lights,ambient=.14 if d.scheme=='freight' else .20 if d.scheme=='sump' else .22 if d.scheme in ('infirmary','archive','vector','habitat') else .23,minlight=.070 if d.scheme=='freight' else .10 if d.scheme=='sump' else .13 if d.scheme in ('infirmary','archive','vector','habitat') else .12,
               modelNames=sorted(aliases),vertexModelNames=sorted(paints),modelEntity='models/deck.ase',singleSky=True,
               sun=(.30,-.30,.905,60,1,.92,.82))
    ext=[q3(vertex) for triangles in faces.values() for tri in triangles for vertex,_ in tri]
    world['extraBounds']=[list(map(min,zip(*ext))),list(map(max,zip(*ext)))]
    stats=dict(id=d.key,rooms=len(centers),walkable=len(clear),routeCells=walk,soloRouteSteps=sum(walk),enemies=len(units)-4,ventWaves=sum(w['name'].startswith('duct-') for w in waves),designMinutes=d.minutes)
    if theme:stats['regionalWaves']=sum(w['name'].startswith('region-') for w in waves)
    return world,side,ase(faces),dict(schema=1,doors=doors,waves=waves,targets=targets,volumes=volumes),stats

def stencils_for(scheme):
    return {'freight':FREIGHT_STENCILS,'sump':sump.STENCILS,'infirmary':infirmary.STENCILS,
            'archive':archive.STENCILS,'vector':vector.STENCILS,'habitat':habitat.STENCILS,
            'thermal':thermal.THERMAL_STENCILS}[scheme]

def cook(d,q3map2,out,bounce=2):
    private=profile_tools.profile()=='andromeda-wip'
    if private:
        profile_tools.assert_dev(out)
        if out.resolve()!=profile_tools.world_dir('signal-breach').parent or bounce!=2:
            raise ValueError('Andromeda requires a full bake in the private campaign cache')
    material_root=profile_tools.prepare() if private else MAT
    world,side,model,events,stats=package(d)
    # The catalog's existing optional palette declaration is authoritative
    # for any campaign deck: no special Sump material-loader branch.
    descriptor=next((row for row in json.loads((ENV/'levels.json').read_text())['levels'] if row['id']==d.key),{})
    profile=descriptor.get('surfacePalette')
    if profile is not None and profile!=PROFILE:raise ValueError('unknown campaign surface palette')
    overlay=ENV/d.key/'surfaces' if profile and not private else None
    scoped=resolve(side['shaders'].values(),MAT,overlay,MAT) if overlay else None
    if scoped is not None:
        side['surfacePalette']=PROFILE;side['surfacePins']=pins(scoped)
    with tempfile.TemporaryDirectory(prefix='breach-cook-') as tmp:
        tmp=Path(tmp);base=tmp/'world/baseq3'
        (base/'models').mkdir(parents=True);(base/'models/deck.ase').write_text(model)
        tex=tmp/'tex';registry=bindings(material_root) if private else json.loads((MAT/'materials.json').read_text())
        for key,role in side['shaders'].items():
            for suf in ('','-emit'):
                name=role+suf
                if scoped is not None:
                    if name not in scoped:continue
                    src=scoped[name][0]
                else:
                    file=registry.get(name)
                    if not file and suf:continue
                    if not file:raise ValueError('missing deck material '+name)
                    src=material_root/file
                p=(tex/(key+suf)).with_suffix(src.suffix);p.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(src,p)
        data=compile_world(world,q3map2,tex,tmp/'world',lightmap_density=.65 if d.scheme in ('infirmary','archive','vector','habitat') else .48,bounce=bounce)
    folder=out/d.key;write_cooked_level(folder,d.key,data,side,lambda p:paint_signs(p,stencils_for(d.scheme)))
    (folder/'world-events.json').write_text(json.dumps(events,separators=(',',':'))+'\n')
    if private:
        profile_tools.seal_campaign(d.key,material_root)
    if overlay and overlay.resolve()!=(folder/'surfaces').resolve():
        shutil.copytree(overlay,folder/'surfaces',dirs_exist_ok=True)
    print(json.dumps({**stats,'bspBytes':len(data)}),flush=True)

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--q3map2',type=Path);p.add_argument('--out',type=Path,default=ENV);p.add_argument('ids',nargs='*');p.add_argument('--review-direct',action='store_true',help='Direct-light-only BSP for rapid visual review; final production always uses two bounces.')
    args=p.parse_args()
    if args.q3map2 and profile_tools.profile()=='andromeda-wip' and args.out==ENV:
        args.out=profile_tools.world_dir('signal-breach').parent
    if set(args.ids)-{d.key for d in DECKS}:p.error('unknown mission')
    for d in DECKS:
        if not args.ids or d.key in args.ids:
            if args.q3map2:cook(d,args.q3map2,args.out,0 if args.review_direct else 2)
            else:print(json.dumps(package(d)[-1]))
