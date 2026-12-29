"""Expand Perihelion Relay's original orbital ring into one real tactical deck.

The union of region rectangles owns physical floor support. Boundary rails
follow that union, including the four deep reactor apertures; no hidden
walkable slabs, separate gameplay sketch or imaginary upper-level cells.
Curved orbital hull and machinery are separate lower Scener detail assemblies
that are baked into the same BSP during the shared cook.
"""
from collections import defaultdict
import json,math
from pathlib import Path
from cold_return_tactics import supported
from cold_return_floor import Strip,tile_rect,TRIMS

PLAN=Path(__file__).with_name('perihelion-relay.json')


def require(condition,reason):
    if not condition:raise ValueError(reason)


def rect_ok(r):return len(r)==4 and all(math.isfinite(x)for x in r) and r[0]<r[2] and r[1]<r[3]


def partition(regions):
    """Disjoint exact rectangular partition of an authored region union.

    Later named regions give their actual floor material priority in overlaps;
    their geometry is never stacked. Merge adjacent equal-role atomic slabs.
    """
    require(regions and all(rect_ok(r)for _,r,_ in regions),'Invalid orbital deck region')
    xs=sorted({a for _,r,_ in regions for a in (r[0],r[2])});zs=sorted({a for _,r,_ in regions for a in (r[1],r[3])})
    cells={}
    for i,(l,r) in enumerate(zip(xs,xs[1:])):
        for j,(f,n) in enumerate(zip(zs,zs[1:])):
            x,z=(l+r)/2,(f+n)/2
            owner=next((role for _,a,role in reversed(regions)if a[0]<=x<=a[2] and a[1]<=z<=a[3]),None)
            if owner:cells[i,j]=owner
    rows=[]
    for j in range(len(zs)-1):
        start=0
        while start<len(xs)-1:
            role=cells.get((start,j));end=start+1
            while end<len(xs)-1 and cells.get((end,j))==role:end+=1
            if role:rows.append(([xs[start],zs[j],xs[end],zs[j+1]],role))
            start=end
    slabs=[];last={}
    for rect,role in rows:
        key=(rect[0],rect[2],role)
        if key in last and slabs[last[key]][0][3]==rect[1]:slabs[last[key]][0][3]=rect[3]
        else:last[key]=len(slabs);slabs.append((rect,role))
    # True boundary edges: side is exterior normal, axis 0 is fixed X,
    # axis 1 fixed Z. Merge collinear neighboring intervals.
    edges=defaultdict(list)
    for i,j in cells:
        for dx,dz,axis,value,a,b in ((-1,0,0,xs[i],zs[j],zs[j+1]),(1,0,0,xs[i+1],zs[j],zs[j+1]),
                                       (0,-1,1,zs[j],xs[i],xs[i+1]),(0,1,1,zs[j+1],xs[i],xs[i+1])):
            if (i+dx,j+dz) not in cells:edges[axis,value,dx or dz].append((a,b))
    boundary=[]
    for (axis,value,sign),ranges in sorted(edges.items()):
        a,b=sorted(ranges)[0]
        for lo,hi in sorted(ranges)[1:]:
            if lo==b:b=hi
            else:boundary.append((axis,value,sign,a,b));a,b=lo,hi
        boundary.append((axis,value,sign,a,b))
    return slabs,boundary


def expand(plan):
    m=plan['materials'];art=[];solid=[];nav=[];props=[];emit=[];spots=[];signs=[];gates=[];labels=[]
    def clip(rect,low,high,cover=True):
        x,z,X,Z=rect;require(rect_ok(rect) and low<high,'Degenerate orbital clip')
        if cover:nav.append(len(solid))
        solid.append([x,low,z,X,high,Z])
    def box(role,rect,low,high,collide=False,fit=False,cover=True):
        require(rect_ok(rect) and low<high,f'Degenerate {role}')
        x,z,X,Z=rect;art.append([m[role],'fit' if fit else 'box',x,low,z,X,high,Z])
        if collide:clip(rect,low,high,cover)
    def band(role,rect,low,high,axis,width,visible=63):
        """Fixed-aspect material strip on a real horizontal/vertical band."""
        require(rect_ok(rect) and low<high and axis in (0,1,2) and width>0 and 0<visible<=63,'Degenerate orbital trim band')
        x,z,X,Z=rect;w,h=TRIMS[role+'Trim'][1]
        art.append(['trim/orbital-'+role,'trimBand',x,low,z,X,high,Z,axis,width*w/h,width,visible])
    def pipe(role,a,b,r):
        require(math.dist(a,b)>1e-6 and r>0,'Degenerate orbital pipe');art.append([m[role],'pipe',*a,*b,r])
    def beam(role,x,y,z,w,h,d,yaw):art.append([m[role],'yawFit',x,y,z,w,h,d,yaw])
    def screen(x,y,z,w,h,side,cell):art.append(['industrial/service-panels','screen',x,y,z,w,h,side,cell])
    def emitter(role,at,normal,watts,reach,warm=False,actor=False):
        emit.append({'material':m[role],'at':list(at),'normal':list(normal),'watts':watts,'range':reach})
        if actor:
            x,y,z=at;spots.append([x,y,z,x+normal[0]*2.8,.03,z+normal[2]*2.8,0xffa564 if warm else 0x7dc7ff,850,8.5])
    slabs,boundary=partition(plan['regions']);deck=[r for r,_ in slabs]
    # Art directs the player: true flush threshold seams, deliberate cable
    # gutters along bridge/void edges, and industrial material bands in the
    # observation/loading bays. All are disjoint visible floor skins above
    # the exact original structural support/clip; no painted second deck.
    features=[]
    # Checkpoint thresholds own their complete functional opening first,
    # then the actual outer lip / inner aperture boundary, not a decorative
    # motif smeared through unrelated rooms.
    for gate in plan['checkpoints']:
        x,z=gate['at'];nx,nz=gate['normal'];half=gate['halfOpening'];at=z if nx else x
        for a,b,role in ((-.40,-.28,'jointTrim'),(-.28,.28,'rustTrim' if gate['warm'] else 'sillTrim'),(.28,.40,'jointTrim')):
            bounds=(x+a,at-half,x+b,at+half) if nx else (at-half,z+a,at+half,z+b)
            features.append(Strip(role,bounds,1 if nx else 0))
    for axis,value,sign,a,b in boundary:
        mid=(value,(a+b)/2) if axis==0 else ((a+b)/2,value)
        inner=math.hypot(*mid)<17;w=.50 if inner else .48
        def at_depth(start,end):
            lo,hi=sorted((value-sign*start,value-sign*end))
            return (lo,a,hi,b) if axis==0 else (a,lo,b,hi)
        role='edgeTrim' if inner else 'sillTrim' if mid[1]<-11 else 'rustTrim' if mid[0]>11 else 'edgeTrim'
        features.append(Strip(role,at_depth(0,w),1-axis))
        features.append(Strip('jointTrim',at_depth(w,w+.105),1-axis))
        # True service cable return on the exposed exterior wall rhythm.
        if not inner and b-a>=3.0:
            features.append(Strip('trenchTrim',at_depth(w+.105,w+.285),1-axis))
    # Every actual unlike-material adjacency gets a steel expansion joint.
    # Same-role partitions are invisible implementation details, not seams.
    transitions=set()
    for i,(r,role) in enumerate(slabs):
        for q,other in slabs[i+1:]:
            if role==other:continue
            for axis in (0,1):
                is_touch=r[axis+2]==q[axis] or q[axis+2]==r[axis]
                if not is_touch:continue
                value=max(r[axis],q[axis]);a=max(r[1-axis],q[1-axis]);b=min(r[3-axis],q[3-axis])
                if b-a>.25:transitions.add((axis,value,a,b))
    for axis,value,a,b in sorted(transitions):
        # One manufactured sill contains its own gasket/edge details. No
        # three coextensive strips that fragment the abutting two panels.
        bounds=(value-.27,a,value+.27,b) if axis==0 else (a,value-.27,b,value+.27)
        features.append(Strip('sillTrim',bounds,1-axis))
    # Pair functional longitudinal guide channels at the boarding approach,
    # cable/service channels in the equipment decks. Hazard paint appears
    # only along a real exposed bridge edge and the extraction lock.
    features.extend((Strip('edgeTrim',(-1.64,18.75,-1.34,27.75),1),
                     Strip('edgeTrim',(1.34,18.75,1.64,27.75),1),
                     Strip('trenchTrim',(-23.6,-7.2,-23.18,7.2),1),
                     Strip('sillTrim',(-14.9,-20.3,14.9,-19.94),0),
                     Strip('jointTrim',(-14.9,-14.5,14.9,-14.32),0),
                     Strip('rustTrim',(23.0,-7.2,23.42,7.2),1),
                     Strip('trenchTrim',(14.0,13.7,14.38,17.4),1),
                     Strip('cargoTrim',(-9.8,-1.73,-5.0,-1.53),0),
                     Strip('cargoTrim',(5.0,1.53,9.8,1.73),0)))
    # Real expansion collars around the feet of selected high machinery.
    # These are flush floor insertions, not projecting collision objects.
    for item in plan['cover']:
        if item['height']<1.4:continue
        x,z,X,Z=item['rect'];w=.20
        features.extend((Strip('jointTrim',(x-w,z-w,X+w,z),0),
                         Strip('jointTrim',(x-w,Z,X+w,Z+w),0),
                         Strip('sillTrim',(x-w,z,x,Z),1),
                         Strip('sillTrim',(X,z,X+w,Z),1)))
    # A single meaningful recovery pad perimeter, not yellow floor wallpaper.
    x,z=plan['extraction'];features.extend((Strip('cargoTrim',(x-1.42,z-1.36,x+1.42,z-1.16),0),
                                             Strip('cargoTrim',(x-1.42,z+1.16,x+1.42,z+1.36),0)))
    def floor_trim(role,rect,low,high,profile):
        x,z,X,Z=rect;art.append(['trim/orbital-'+role.removesuffix('Trim'),'deckTrimSurface',x,low,z,X,high,Z,*profile])
    def floor_panel(role,rect,low,high):
        x,z,X,Z=rect;art.append([m[role],'deckPanel',x,low,z,X,high,Z])
    for rect,role in slabs:
        clip(rect,-.30,0,False)
        tile_rect(rect,role,features,floor_panel,floor_trim)
    # The primary ring is visibly articulated by machinery, pressure plate
    # separation and tapered lower hull. Curved under-deck Scener details do
    # not turn these true, connected floor support rectangles into a second floor.
    for axis,value,sign,a,b in boundary:
        mid=(value,(a+b)/2) if axis==0 else ((a+b)/2,value)
        inner=math.hypot(*mid)<17.0
        def rect(p,q,depth,offset=0):
            lo,hi=sorted((value+sign*offset,value+sign*(offset+depth)))
            return (lo,p,hi,q) if axis==0 else (p,lo,q,hi)
        # Bridge and aperture rails stay outside the actual support slab;
        # nothing hangs over a legal cell/root camera lane.
        tangent=2 if axis==0 else 0
        if inner:
            box('rib',rect(a,b,.15),-.30,.13)
            band('edge',rect(a,b,.035,.15),-.28,.13,tangent,.41)
            band('sill',rect(a,b,.15),.13,.15,tangent,.15)
            clip(rect(a,b,.17),0,.98,False)
            for h,r in ((.51,.045),(.98,.061)):
                x=value+sign*.09
                p,q=((x,h,a),(x,h,b)) if axis==0 else ((a,h,x),(b,h,x))
                pipe('trim',p,q,r)
            steps=max(1,math.ceil((b-a)/2.0))
            for i in range(steps+1):
                t=a+(b-a)*i/steps;lo=max(a,t-.067);hi=min(b,t+.067)
                if hi-lo>1e-5:box('rib',rect(lo,hi,.16),.14,1.04)
            # Cyan guide strip denotes traversable bridge edge, actual tiny
            # lenses are mounted above the toe lip, with no new collision.
            for i in range(steps):
                t=a+(b-a)*(i+.5)/steps
                if b-a>.5:box('blueGuide',rect(t-.16,t+.16,.17),.16,.205,fit=True)
        else:
            # Distinct station districts: pale pressure panels on the north
            # observation crown, warm ochre engineering on the east, oxide
            # cargo/coolant sections elsewhere. Dark plinths, real recessed
            # inserts and rare warm/cyan practicals tie the architecture.
            shell='heatShield' if mid[1]<-11 else 'orange' if mid[0]>11 else 'bulkhead'
            box(shell,rect(a,b,.36),-.30,1.015)
            clip(rect(a,b,.36),-.30,1.04,False)
            band('edge',rect(a,b,.41),1.04,1.18,tangent,.41)
            band('joint',rect(a,b,.36),1.015,1.04,tangent,.025)
            band('edge',rect(a,b,.040,-.024),-.11,.07,tangent,.18)
            # Physical layered skirting below panel field, fit-only detail
            # avoids fracturing PVS or changing the movement wall.
            band('sill',rect(a,b,.045,-.025),.08,.29,tangent,.21)
            band('joint',rect(a,b,.046,-.032),.29,.34,tangent,.05)
            n=max(1,math.ceil((b-a)/3.2))
            for i in range(n):
                t=a+(b-a)*(i+.5)/n;lo,hi=max(a,t-.15),min(b,t+.15)
                if hi>lo:box('rib',rect(lo,hi,.45),.18,1.26)
                # Panel cartridge fits on this actual inside face; broad
                # frame and recess, not uniform rectangular floating signs.
                if b-a>2.5 and i%2==0:
                    l,r=max(a,t-.95),min(b,t+.95)
                    if r-l>1.3:
                        box('trim',rect(l,r,.045,-.025),.30,.91,fit=True)
                        box('rib',rect(l+.07,r-.07,.035,-.044),.39,.82,fit=True)
                        # Recessed detail tile uses existing CC0/original
                        # service-panel atlas and a real depth offset.
                        surface=value-sign*.051
                        side=(1 if sign<0 else 3) if axis==0 else (0 if sign<0 else 2)
                        if axis==0:screen(surface,.605,(l+r)/2,r-l-.16,.39,side,2 if mid[0]>11 else 0)
                        else:screen((l+r)/2,.605,surface,r-l-.16,.39,side,1 if mid[1]<-11 else 3)
    # Finite checkpoint openings with an authored cross-slab jamb. They
    # physically stand in this level, not just as objective markers in JSON.
    for gate in plan['checkpoints']:
        x,z=gate['at'];nx,nz=gate['normal'];half=gate['halfOpening'];a,b=gate['crossSpan'];warm=gate['warm']
        require((abs(nx)+abs(nz)==1) and half>1.5,'Invalid orbital checkpoint')
        at=z if nx else x
        require(a<at-half<at+half<b,'Invalid opening width')
        def gate_rect(l,r,thickness=.24):
            return (x-thickness,l,x+thickness,r) if nx else (l,z-thickness,r,z+thickness)
        for l,r in ((a,at-half),(at+half,b)):
            box('bulkhead',gate_rect(l,r),0,1.42,True)
            band('edge',gate_rect(l,r,.255),1.42,1.55,2 if nx else 0,.51)
            band('joint',gate_rect(l,r,.25),.04,.105,2 if nx else 0,.065)
        lamp='amberWallLamp' if warm else 'blueWallLamp'
        for t in (at-half-.17,at+half+.17):
            box('orange',gate_rect(t-.16,t+.16,.29),.35,2.64)
            for k in (-1,1):
                # Metal flanges run up the real jamb, inside the existing
                # visible frame's envelope and out of the gate opening.
                a=t+k*.132
                band('edge',gate_rect(a-.024,a+.024,.295),.35,2.64,1,.048)
            box(lamp,gate_rect(t-.115,t+.115,.305),1.33,1.83,fit=True)
            at3=(x-nx*.38,1.62,t) if nx else (t,1.62,z-nz*.38)
            emitter(lamp,at3,(-nx*.82,-.57,-nz*.82),24,5.5,warm,True)
        box('rib',gate_rect(at-half-.35,at+half+.35,.11),2.64,3.27)
        for y in (2.65,3.18):
            band('sill',gate_rect(at-half-.35,at+half+.35,.135),y,y+.08,2 if nx else 0,.27)
        yaw=math.atan2(-nx,-nz)
        signs.append([gate['sign'],x-nx*.145,2.99,z-nz*.145,3.776,.59,yaw])
        gates.append([x,z,nx,nz,half,*[v for p in gate['spawns']for v in p]])
    # Existing shared machinery catalogue, existing material charts and paint
    # atlas. Each actual selected prop fits a physically authored collision
    # footprint; only its genuine high portion obstructs sight.
    for item in plan['cover']:
        rect=item['rect'];h=item['height'];require(rect_ok(rect) and h>.3,'Invalid orbital cover')
        x,z,X,Z=rect
        require(all(supported((a,b),(a,b),deck)for a in (x,X)for b in (z,Z)),f"{item['name']}: off deck")
        box('rib',rect,0,.075)
        # The equipment is bolted onto an actual three-level steel plinth.
        # Perimeter bands meet at the corners, not as floating overlays.
        w=.09
        box('rib',(x+w,z+w,X-w,Z-w),.075,.105)
        band('edge',(x,z,X,z+w),.075,.105,0,w,(1<<2)|(1<<5))
        band('edge',(x,Z-w,X,Z),.075,.105,0,w,(1<<2)|(1<<4))
        band('edge',(x,z+w,x+w,Z-w),.075,.105,2,w,(1<<2)|(1<<1))
        band('edge',(X-w,z+w,X,Z-w),.075,.105,2,w,(1<<2)|(1<<0))
        box('trim',(x+.035,z+.035,X-.035,Z-.035),.105,.15)
        props.append({'model':item['prop'],'solid':len(solid),'base':.15,'top':h,'turns':item['turns']})
        clip(rect,0,h-.10)
        labels.append({'name':item['name'],'at':[(x+X)/2,h,(z+Z)/2]})
    # Original practical fixtures positioned at the actual hull, illuminating
    # the outer bays. Raised overhead readers hug the wall, not the camera.
    for x,z,dx,dz,warm in ((-4.9,24,1,0,False),(4.9,24,-1,0,True),(-25.3,-1.5,1,0,False),
                           (-25.3,4.5,1,0,False),(-14,-22.3,0,1,False),(-5,-22.3,0,1,False),
                           (5,-22.3,0,1,True),(14,-22.3,0,1,True),(25.3,-4.5,-1,0,True),
                           (25.3,4.5,-1,0,True),(18.5,21,-1,0,True),(11,22.95,0,-1,False)):
        # This support is a slim visual mast exactly outside/at existing
        # perimeter; existing low railing clip owns movement, not the light.
        role='amberWallLamp' if warm else 'blueWallLamp';px,pz=x+.25*dx,z+.25*dz
        box('rib',(x-.14,z-.14,x+.14,z+.14),.12,2.46)
        box('trim',(px-.27,pz-.26,px+.27,pz+.26),2.36,2.52)
        box(role,(px-.23,pz-.21,px+.23,pz+.21),2.29,2.36,fit=True)
        emitter(role,(px+.06*dx,2.26,pz+.06*dz),(dx*.78,-.63,dz*.78),112,11.8,warm,True)
    # White/cyan bridge practicals delineate the four truly walkable spokes.
    for x,z in ((-9,0),(9,0),(0,-9),(0,7.5)):
        alongX=abs(x)>abs(z)
        for s in (-1,1):
            nx,nz=(0,-s) if alongX else (-s,0)
            if s<0:
                # Preserve the short wash light on one side of each bridge.
                a,b=(x,z+s*1.95) if alongX else (x+s*1.95,z)
                box('rib',(a-.20,b-.20,a+.20,b+.20),.10,.54)
                box('coolLamp',(a-.14,b-.14,a+.14,b+.14),.54,.60,fit=True)
                emitter('coolLamp',(a+.17*nx,.59,b+.17*nz),(nx*.8,-.6,nz*.8),29,4.4,False,True)
                continue
            # The opposite bridge-edge fixture is an actual raised service
            # mast, bolted into the existing physical rail outside all legal
            # soldier sweep cells. Its hood makes a wider inward wash without
            # adding an extra runtime actor light or painting brightness.
            a,b=(x,z+s*2.345) if alongX else (x+s*2.345,z)
            foot=(a-.15,b-.15,a+.15,b+.15)
            box('rib',foot,-.24,2.24,collide=True,cover=False)
            box('trim',(a-.19,b-.19,a+.19,b+.19),-.30,.21,fit=True)
            box('orange',(a-.17,b-.17,a+.17,b+.17),1.02,1.24,fit=True)
            hx,hz=a+.23*nx,b+.23*nz
            hood=(hx-.31,hz-.28,hx+.31,hz+.28)
            box('trim',hood,2.09,2.36,fit=True)
            box('heatShield',(hx-.28,hz-.25,hx+.28,hz+.25),2.33,2.42,fit=True)
            box('blueWallLamp',(hx-.24,hz-.21,hx+.24,hz+.21),2.02,2.09,fit=True)
            tx,tz=(-math.copysign(1,x),0)if alongX else(0,-math.copysign(1,z))
            emitter('blueWallLamp',(hx+.07*nx,1.99,hz+.07*nz),(nx*.64+tx*.42,-.65,nz*.64+tz*.42),120,9.5,False,True)
            # A separate, real cyan underside lens at the same bolted fixture
            # faces toward the open reactor, lighting lower machinery rather
            # than pretending the player deck extends below. Baked only.
            box('trim',(a-.20,b-.20,a+.20,b+.20),-.29,-.16,fit=True)
            box('coolLamp',(a-.16,b-.16,a+.16,b+.16),-.36,-.29,fit=True)
            emitter('coolLamp',(a+.10*tx,-.38,b+.10*tz),(tx*.78-nx*.12,-.60,tz*.78-nz*.12),78,8.0,False,False)
    # An authored floor recovery marker, and warm back-lit lock, consistent
    # with the actual designated finite exit cell at this physical deck.
    x,z=plan['extraction'];box('liftFloor',(x-1.05,z-1.05,x+1.05,z+1.05),.005,.028,fit=True)
    for s in (-1,1):
        box('exitLamp',(x+s*1.10-.09,z-.75,x+s*1.10+.09,z+.75),.03,.08,fit=True)
        box('orange',(x+s*1.38-.12,z+1.2,x+s*1.38+.12,z+1.5),.05,2.3)
        box('exitLamp',(x+s*1.38-.09,z+1.15,x+s*1.38+.09,z+1.25),.25,2.1,fit=True)
        emitter('exitLamp',(x+s*1.38,1.2,z+1.1),(0,-.55,-.83),32,5.5,True,True)
    return {'schema':2,'levelID':plan['id'],'location':plan['location'],'briefing':plan['briefing'],
            'sectorNames':[x['name'] for x in plan['checkpoints']],'art':art,'deck':deck,'solids':solid,
            'navBoxes':nav,'props':props,'spots':spots,'emitters':emit,'liveOnly':list(range(len(spots))),
            'machines':labels,'shadowSpots':[],'signs':signs,
            'route':{'arrival':plan['arrival'],'gates':gates,'extraction':plan['extraction']},
            'orbitalBackdrop':plan['orbitalBackdrop'],'bakeRecipe':plan['bakeRecipe'],'surfacePalette':plan['surfacePalette'],'staticAssemblies':plan['staticAssemblies'],'propLights':plan['propLights'],
            'actorSlots':plan['actorSlots'],'enemySlotsPerGate':plan['enemySlotsPerGate']}


def load():return expand(json.loads(PLAN.read_text()))
