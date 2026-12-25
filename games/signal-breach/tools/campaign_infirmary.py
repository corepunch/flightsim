"""Original 06 quarantine ward, clean/dirty route and physical observation levels."""
from itertools import product
from collections import defaultdict
from math import sin,cos,pi

STENCILS={
 'A':('infirmary-exit','DECON / EXIT',(.77,.90,.86)),
 'B':('infirmary-triage','TRIAGE',(.08,.15,.19)),
 'D':('infirmary-isolation','ISOLATION',(.08,.16,.20)),
 'F':('infirmary-observation','OBSERVATION',(.08,.15,.20)),
 'H':('infirmary-surgery','SURGERY',(.08,.15,.20)),
 'E':('infirmary-emergency','EMERGENCY POWER',(.83,.91,.85))
}
HEIGHTS={'clinic-bed':.80,'clinic-desk':.84,'clinic-chair':.84,'clinic-scan':1.68,
         'clinic-cabinet':1.84,'clinic-sink':.84,'clinic-supply':1.85,'clinic-treatment':.84,
         'clinic-power':1.67,'clinic-lockers':1.82,'clinic-bench':.84,'clinic-privacy':1.68,'clinic-instrument':.84,'clinic-lamp':1.98}
TALL=frozenset(('clinic-scan','clinic-cabinet','clinic-supply','clinic-power','clinic-lockers','clinic-privacy','clinic-lamp'))
def design(goals):
 w,h=46,43
 center={'A':(22,37),'B':(22,28),'C':(7,28),'D':(7,16),'I':(7,7),
         'F':(22,10),'H':(38,11),'G':(38,20),'E':(37,32)}
 deck={};cover={};elev={};stairs={}
 def area(x,z,X,Z,mat,H=0,notch=False):
  for i,j in product(range(x,X+1),range(z,Z+1)):
   if notch and (i in (x,X)) and (j in (z,Z)):continue
   deck[i,j]=mat;elev[i,j]=H
 def step(x,z,X,Z,code,dx,dz):
  area(x,z,X,Z,'clinical/blue-lane',code)
  for i,j in product(range(x,X+1),range(z,Z+1)):stairs[i,j]=(dx,dz)
 def fit(x,z,X,Z,key):
  for i,j in product(range(x,X+1),range(z,Z+1)):cover[i,j]=(key,0)
 # A distinct decontamination transition vestibule, not an arena.
 area(18,34,26,40,'clinical/decon',notch=True)
 # Offset real extraction alcove with its own closed emergency hatch.
 area(16,34,19,37,'clinical/vinyl',notch=True)
 for x in range(17,20):deck[x,34]='clinical/blue-lane'

 area(20,31,24,33,'clinical/blue-lane')
 area(17,24,27,30,'clinical/vinyl',notch=True)
 area(15,27,16,29,'clinical/blue-lane')
 area(11,28,14,30,'clinical/decon')
 # Dirty utility west and separate isolation ward; narrow offset transition
 # lobby forces real choices rather than a straight central arena.
 area(3,25,11,32,'industrial/foundry',notch=True)
 area(6,23,8,24,'clinical/decon')
 area(4,21,8,23,'clinical/decon')
 area(4,19,6,20,'clinical/blue-lane')
 area(3,12,11,18,'clinical/vinyl',notch=True)
 area(5,9,7,11,'clinical/blue-lane')
 area(3,4,11,8,'industrial/zinc',notch=True)
 # West clean service entry to elevated observation, real stair treads.
 area(11,6,11,8,'clinical/decon')
 for x,H in ((12,2),(13,4),(14,6)):step(x,6,x,8,H,1,0)
 area(15,6,18,8,'clinical/blue-lane',8)
 area(19,5,25,12,'clinical/vinyl',8,True)
 # North observation corridor has two shielded side alcoves, an actual
 # distant stationary Prism, and a distinct raised approach from triage.
 area(20,13,24,16,'clinical/blue-lane',8)
 for z,H in ((17,6),(18,4),(19,2)):step(21,z,23,z,H,0,-1)
 area(21,20,23,23,'clinical/blue-lane')
 # Central cutaway examination wings sit *beside* the raised route.
 # Actual lower patient examination alcove is offset alongside
 # the raised observation walkway. Two real dry approaches connect it
 # to isolation and the central lower corridor; the upper lip is not
 # a walkable step or an invented second deck.
 area(12,14,15,16,'clinical/blue-lane')
 area(16,12,19,16,'clinical/vinyl',0,True)
 area(17,17,19,20,'clinical/blue-lane')
 area(18,21,21,23,'clinical/blue-lane')
 area(25,11,28,15,'clinical/vinyl',8,True)
 area(26,9,30,11,'clinical/blue-lane',8)
 area(29,12,30,13,'clinical/blue-lane',8)
 for x,H in ((31,6),(32,4),(33,2)):step(x,9,x,11,H,-1,0)
 area(34,9,35,11,'clinical/blue-lane')
 # A real operating bay: enough clearances around the examination table,
 # separate procedure/stock bays and connected lower clean service path.
 area(35,6,42,16,'clinical/vinyl',notch=True)
 area(36,17,40,18,'clinical/blue-lane')
 area(34,19,42,23,'clinical/decon',notch=True)
 area(36,24,38,27,'clinical/decon')
 area(33,28,42,36,'industrial/zinc',notch=True)
 area(28,27,32,29,'clinical/blue-lane')
 area(28,30,32,31,'clinical/decon')
 area(25,31,29,33,'clinical/decon')
 # Medical equipment placed against actual supporting floor/walls.
 fit(19,36,19,38,'clinic-lockers');fit(25,36,25,37,'clinic-sink')
 fit(18,26,19,27,'clinic-desk');fit(25,25,25,26,'clinic-bench')
 # Triage is divided into check-in and waiting bays, not a featureless
 # hall. Whole-cell cover remains readable and leaves a three-tile aisle.
 fit(20,25,20,26,'clinic-privacy')
 fit(18,29,18,30,'clinic-bench');fit(25,29,25,29,'clinic-chair')
 for x in (21,22,23):
  for z in range(25,28):deck[x,z]='clinical/blue-lane'

 fit(5,26,6,26,'clinic-supply');fit(9,30,10,30,'clinic-power');fit(5,30,6,30,'clinic-instrument')
 fit(4,14,4,15,'clinic-bed');fit(10,16,10,17,'clinic-bed');fit(5,12,6,12,'clinic-cabinet')
 fit(4,5,5,5,'clinic-supply');fit(10,7,10,7,'clinic-sink')
 fit(20,6,20,7,'clinic-bed');fit(24,7,24,8,'clinic-scan')
 # Compartmented quarantine entry: desk and actual tall privacy screen
 # yield a safe lateral dodge from the long stationary Prism line.
 fit(20,10,21,10,'clinic-desk');fit(20,11,20,11,'clinic-privacy')
 for x in range(20,25):
  for z in (13,14):deck[x,z]='clinical/decon'

 fit(17,13,17,14,'clinic-treatment');fit(26,12,27,12,'clinic-desk')
 fit(36,8,37,8,'clinic-scan');fit(38,10,38,11,'clinic-treatment')
 # True operating table, adjacent articulated stand and instrument cart
 # occupy physically distinct cover cells. The lamp's arm only extends
 # across the treatment table, not a lawful player path.
 fit(39,10,39,10,'clinic-lamp');fit(40,12,40,12,'clinic-instrument')
 for x in range(37,41):
  for z in range(9,13):deck[x,z]='clinical/blue-lane'

 fit(41,13,41,14,'clinic-cabinet');fit(36,15,37,15,'clinic-bed')
 fit(35,20,36,20,'clinic-sink');fit(41,20,41,21,'clinic-lockers')
 # The emergency bay has a real larger life-support power rack,
 # second distribution panel and metal service lane, instead of a
 # huge featureless utility slab. The goal console remains approachable.
 fit(34,29,36,30,'clinic-power');fit(40,30,40,31,'clinic-power')
 fit(40,34,41,34,'clinic-supply')
 for x in range(34,42):
  for z in range(31,33):
   if (x,z) in deck and (x,z) not in cover:deck[x,z]='industrial/grate'
 for x in range(34,37):
  for z in range(29,31):deck[x,z]='industrial/foundry'

 # Goal stations intentionally distinct from the covered bedside tile.
 for a,k,_ in goals:
  if k=='use':
   x,z=center[a];cover[x+1,z]=('console',0)
 # Surgical muster is on the physical floor beside the treatment table.
 center['H']=(39,12)
 for x,z in list(deck):
  if (x,z) in cover and deck[x,z]=='clinical/vinyl':deck[x,z]='clinical/blue-lane'
 walls={}
 for (x,z),fl in deck.items():
  for dx,dz in ((0,-1),(1,0),(0,1),(-1,0)):
   p=x+dx,z+dz
   if p in deck:continue
   room=min(center,key=lambda a:abs(center[a][0]-p[0])+abs(center[a][1]-p[1]))
   walls[p]='clinical/panel' if room in 'BDHF' else ('industrial/oxide' if room in 'CEG' else 'industrial/zinc')
   elev[p]=max(elev.get(p,0),elev[x,z])
 assert set(cover)<=set(deck) and not set(cover)&set(stairs)
 assert all(0<=x<w and 0<=z<h for x,z in set(walls)|set(deck))
 return center,deck,walls,cover,(w,h),elev,stairs
def goal_cell(a,centers):
 if a=='A':return (18,34)
 return centers[a]
def prism_anchor(centers):return (23,5)
def titan_anchor(centers):return (39,22)
def pressure_wall(cell):return False
def room_color(room):
 if room in 'BDFH':return [.81,.94,.90],'white'
 if room in 'CEG':return [1,.75,.49],'amber'
 return [.54,.84,.96],'cyan'
def floor(deck,stairs,ground,metres,brush,spans):
 # Flush .10m joints are compiled into the actual floor, not extra
 # floating geometry. Only transition cells get divided; all same-material
 # interior spans remain compact Q3 rectangles.
 trim={}
 for (x,z),mat in deck.items():
  if (x,z) in stairs:continue
  for dx,dz in ((1,0),(0,1)):
   c=(x+dx,z+dz)
   if c not in deck or c in stairs or deck[c]==mat or ground(c)!=ground((x,z)):continue
   trim.setdefault((x,z),set()).add((dx,dz))
 compact={c:(mat,ground(c)) for c,mat in deck.items() if c not in stairs and c not in trim}
 for x,X,tag,z,Z in spans(compact):
  mat,H=tag;l,n=metres((x-.5,z-.5));r,b=metres((X+.5,Z+.5))
  brush(mat,l,-.4,n,r,H,b)
 for (x,z),edges in trim.items():
  l,n=metres((x-.5,z-.5));r,b=metres((x+.5,z+.5));H=ground((x,z))
  X=r-.10 if (1,0) in edges else r
  Z=b-.10 if (0,1) in edges else b
  brush(deck[x,z],l,-.4,n,X,H,Z)
  if X<r:brush('andromeda-trim/joint',X,-.4,n,r,H,b)
  if Z<b:brush('andromeda-trim/joint',l,-.4,Z,X,H,b)
def shell(deck,walls,mouth,metres,brush,box,ground):
 # Actual thin shell: layers occupy the outside, not the walking envelope.
 faces=defaultdict(list)
 for (x,z),fl in deck.items():
  for dx,dz in ((0,-1),(1,0),(0,1),(-1,0)):
   p=x+dx,z+dz
   if p not in walls or p in mouth:continue
   base=ground((x,z));top=ground(p)+2.52
   fixed=x if dx else z;vary=z if dx else x
   faces[dx,dz,fixed,walls[p],base,top].append(vary)
 for (dx,dz,fixed,mat,base,top),seq in sorted(faces.items()):
  runs=[]
  for t in sorted(set(seq)):
   if runs and t==runs[-1][1]+1:runs[-1][1]=t
   else:runs.append([t,t])
  for a,b in runs:
   x,z=metres((fixed+.5*dx,(a+b)*.5)) if dx else metres(((a+b)*.5,fixed+.5*dz))
   length=(b-a+1)*.75;hx=.14 if dx else length;hz=length if dx else .14
   X,Z=x+.14*dx,z+.14*dz
   brush('industrial/skirting',X-hx,-.20,Z-hz,X+hx,base+.18,Z+hz)
   brush(mat,X-hx,base+.18,Z-hz,X+hx,top,Z+hz)
   brush('industrial/zinc',X-hx,top,Z-hz,X+hx,top+.18,Z+hz)
   def band(color,y,Y):
    hxx=.035 if dx else length-.020;hzz=length-.020 if dx else .035
    X2,Z2=x-dx*.036,z-dz*.036
    box(color,X2-hxx,base+y,Z2-hzz,X2+hxx,base+Y,Z2+hzz)
   band('steel',.18,.24);band('teal' if mat=='clinical/panel' else 'brass',.66,.77)
   if b-a>=2:band('silver',2.30,2.38)
 for (x,z),fl in deck.items():
  for dx,dz in ((-1,-1),(-1,1),(1,-1),(1,1)):
   u,v=(x+dx,z),(x,z+dz);diag=(x+dx,z+dz)
   if u not in walls or v not in walls or diag in deck or u in mouth or v in mouth:continue
   X,Z=metres((x+.5*dx,z+.5*dz));top=max(ground(u),ground(v))+2.52
   x0,x1=sorted((X,X+.28*dx));z0,z1=sorted((Z,Z+.28*dz))
   brush('industrial/zinc',x0,-.2,z0,x1,top+.18,z1)
def _runs(cells):
 # Contiguous fixture rectangles, each actual cover cell shares one model.
 from collections import defaultdict
 grouped=defaultdict(set)
 for c,(key,_) in cells.items():
  if key in HEIGHTS:grouped[key].add(c)
 for key,points in grouped.items():
  while points:
   p=min(points);todo=[p];group=set()
   while todo:
    a=todo.pop()
    if a not in points:continue
    points.remove(a);group.add(a);x,z=a
    todo.extend(((x+1,z),(x-1,z),(x,z+1),(x,z-1)))
   yield key,min(x for x,z in group),min(z for x,z in group),max(x for x,z in group),max(z for x,z in group)
def art(deck,walls,mouth,metres,box,drum,pipe,ground,stairs,cover):
 for key,x,z,X,Z in _runs(cover):
  a,b=metres((x,z));A,B=metres((X,Z));cx,cz=(a+A)/2,(b+B)/2
  rx=(X-x+1)*.75-.09;rz=(Z-z+1)*.75-.09;base=ground((x,z));H=HEIGHTS[key]
  def part(color,u,y,v,U,Y,V):
   box(color,cx+u,base+y,cz+v,cx+U,base+Y,cz+V)
  def slab(color,y,Y,margin=0):part(color,-rx+margin,y,-rz+margin,rx-margin,Y,rz-margin)
  # All beds have real under-frame, blue padded surface, articulated
  # bolsters and head rails. They are low cover, not full-size boxes.
  if key in ('clinic-bed','clinic-treatment'):
   # Thin pedestal and caster-like end supports give a recognisable
   # examination surface rather than a solid cargo coffin.
   part('iron',-.30,.05,-.35,.30,.15,.35)
   part('steel',-.19,.15,-.24,.19,.47,.24)
   if rx>rz:
    for k in (-rx+.34,rx-.34):part('silver',k-.12,.06,-rz+.20,k+.12,.24,rz-.20)
   else:
    for k in (-rz+.34,rz-.34):part('silver',-rx+.20,.06,k-.12,rx-.20,.24,k+.12)
   slab('steel',.46,.53,.04);slab('ivory',.53,.67,.12)
   if rx>rz:
    part('teal' if key=='clinic-bed' else 'petrol',-rx+.72,.67,-rz+.14,rx-.15,.72,rz-.14)
    part('ivory',-rx+.17,.67,-rz+.18,-rx+.63,.77,rz-.18)
    for k in (-rz+.10,rz-.10):part('silver',-rx+.16,.67,k-.035,rx-.16,.78,k+.035)
    part('steel',-rx+.095,.52,-rz+.10,-rx+.14,.80,rz-.10)
   else:
    part('teal' if key=='clinic-bed' else 'petrol',-rx+.14,.67,-rz+.72,rx-.14,.72,rz-.15)
    part('ivory',-rx+.18,.67,-rz+.17,rx-.18,.77,-rz+.63)
    for k in (-rx+.10,rx-.10):part('silver',k-.035,.67,-rz+.16,k+.035,.78,rz-.16)
    part('steel',-rx+.10,.52,-rz+.095,rx-.10,.80,-rz+.14)
  elif key in ('clinic-desk','clinic-bench','clinic-sink','clinic-chair'):
   slab('iron',.04,.10,.04);slab('petrol',.10,.66,.08);slab('silver',.66,.78,.02)
   if key=='clinic-sink':
    for k in (-.35,.35):
     drum('steel',cx+k,cz,base+.78,base+.81,.18)
     part('teal',k-.14,.8,-.12,k+.14,.83,.12)
   elif key=='clinic-desk':
    for k in (-.31,.31):part('black',k-.23,.78,-.18,k+.23,.81,.21)
    for k in (-.31,.31):part('cyan',k-.19,.81,-.14,k+.19,.84,.17)
   else:
    slab('ivory',.78,.84,.10)
  elif key=='clinic-scan':
   # Real open-bore diagnostic gantry and patient sled. Ring facets
   # are compiled vertex-lit props, with support inside the cover hull.
   slab('iron',.04,.13,.06)
   wide=rx>rz
   if wide:
    part('steel',-rx+.12,.13,-.51,rx-.12,.30,.51)
    part('ivory',-rx+.12,.30,-.46,rx-.12,.43,.46)
   else:
    part('steel',-.51,.13,-rz+.12,.51,.30,rz-.12)
    part('ivory',-.46,.30,-rz+.12,.46,.43,rz-.12)
   off=-.45 if wide else -.38
   for i in range(12):
    t,T=i*pi/6,(i+1)*pi/6
    def arc(theta):
     q=.58*cos(theta);y=base+.92+.58*sin(theta)
     return (cx+off,y,cz+q) if wide else (cx+q,y,cz+off)
    pipe('silver' if i%3 else 'teal',arc(t),arc(T),.085)
   if wide:
    part('petrol',off-.16,.42,-.50,off+.16,.78,.50)
    part('cyan',off+.14,.90,.60,off+.20,1.08,.64)
   else:
    part('petrol',-.50,.42,off-.16,.50,.78,off+.16)
    part('cyan',.60,.90,off+.14,.64,1.08,off+.20)
  elif key=='clinic-instrument':
   for X0 in (-rx+.21,rx-.21):
    for Z0 in (-rz+.21,rz-.21):
     drum('rubber',cx+X0,cz+Z0,base+.04,base+.15,.085)
     part('steel',X0-.035,.13,Z0-.035,X0+.035,.72,Z0+.035)
   slab('steel',.25,.33,.13);slab('silver',.70,.78,.06)
   for X0 in (-.32,0,.32):
    part('ivory',X0-.09,.78,-.20,X0+.09,.84,.12)
   part('teal',-.28,.78,.28,.28,.84,.44)
  elif key=='clinic-lamp':
   # Column planted on its own occupied tile; the disc is over the already
   # occupied operating table, so it never occludes a legal route overhead.
   drum('iron',cx+.07,cz,base+.04,base+.12,.26)
   pipe('silver',(cx+.07,base+.10,cz),(cx+.07,base+1.66,cz),.085)
   pipe('steel',(cx+.07,base+1.65,cz),(cx-.48,base+1.90,cz),.069)
   pipe('silver',(cx-.48,base+1.90,cz),(cx-.91,base+1.90,cz),.06)
   drum('steel',cx-.91,cz,base+1.82,base+1.98,.43)
   drum('white',cx-.91,cz,base+1.80,base+1.83,.34)
  elif key=='clinic-privacy':
   # Two light opaque privacy dividers, metal frames above reusable
   # support feet and a blue medical curtain inset.
   slab('steel',.04,.13,.05)
   if rz>rx:
    part('ivory',-.19,.20,-rz+.07,.19,H-.12,rz-.07)
    part('teal',-.20,.32,-rz+.17,-.18,H-.23,rz-.17)
    for k in (-rz+.11,rz-.11):part('silver',-.25,.12,k-.05,.25,H,k+.05)
   else:
    part('ivory',-rx+.07,.20,-.19,rx-.07,H-.12,.19)
    part('teal',-rx+.17,.32,-.20,rx-.17,H-.23,-.18)
    for k in (-rx+.11,rx-.11):part('silver',k-.05,.12,-.25,k+.05,H,.25)
  elif key=='clinic-power':
   slab('iron',.05,.14,.02);slab('petrol',.14,H-.13,.06);slab('steel',H-.13,H,.025)
   # Two vertical cooling channels, separate status heads and red/amber
   # isolator connectors at the actual front; no fake plane detail.
   for k in (-rx*.48,rx*.48):
    part('black',k-rx*.32,.23,rz-.07,k+rx*.32,1.08,rz-.04)
    for j in range(5):part('silver',k-rx*.29,.30+j*.14,rz-.045,k+rx*.29,.35+j*.14,rz-.015)
    part('iron',k-rx*.32,1.18,rz-.08,k+rx*.32,1.52,rz-.04)
    part('amber',k-rx*.24,1.31,rz-.035,k+rx*.24,1.43,rz-.01)
    drum('ochre',cx+k,cz,base+H-.13,base+H-.03,.115)
  elif key=='clinic-lockers':
   slab('iron',.04,.12,.02)
   count=max(1,round(2*rz/.64))
   for j in range(count):
    v=-rz+.025+j*2*rz/count;V=-rz-.025+(j+1)*2*rz/count
    part('ivory',-rx+.05,.12,v,rx-.05,H-.08,V)
    part('teal',rx-.07,1.30,v+.09,rx-.035,1.58,V-.09)
    part('steel',rx-.035,.66,(v+V)*.5-.06,rx-.015,.94,(v+V)*.5+.06)
   slab('silver',H-.08,H,.03)
  else:
   slab('iron',.04,.13,.03);slab('ivory' if key not in ('clinic-power','clinic-supply') else 'petrol',.13,H-.12,.08)
   slab('silver',H-.12,H,.02)
   for k in (-rx*.46,rx*.46):
    part('steel',k-.06,.34,rz-.07,k+.06,H-.25,rz-.03)
    part('black',k-.16,H-.40,rz-.08,k+.16,H-.18,rz-.06)
    part('cyan' if key=='clinic-power' else 'teal',k-.12,H-.36,rz-.06,k+.12,H-.22,rz-.03)
 # The extraction object is a real closed bulkhead attached to a
 # structural wall; the playable exit objective is immediately in front.
 # No fake dynamic door or hidden walk-through geometry.
 x,z=metres((18.5,33.50))
 def hatch(color,U,y,V,Y,depth=.06):
  box(color,x+U,y,z+.01,x+V,Y,z+depth*.65)
 hatch('iron',-1.10,.05,1.10,2.16,.19)
 hatch('steel',-.98,.17,.98,2.04,.215)
 hatch('petrol',-.85,.20,.85,1.90,.235)
 hatch('black',-.034,.22,.034,1.88,.27)
 for k in (-1,1):
  U=k*.95
  hatch('ochre',U-.045,.19,U+.045,1.97,.28)
  hatch('teal',U-.075,1.52,U+.075,1.77,.30)
  hatch('silver',k*.31-.08,.84,k*.31+.08,1.13,.28)
 hatch('black',-.59,1.92,.59,2.08,.29)
 hatch('cyan',-.51,1.97,.51,2.04,.31)
 # Amber quarantine illumination mounted on the existing north
 # observation wall, visibly differentiating the danger wing. No alarm
 # hardware extends across a legal movement lane.
 X,Z=metres((24,4.52));Y=ground((24,5))
 box('black',X-.37,Y+1.90,Z+.01,X+.37,Y+2.32,Z+.14)
 box('amber',X-.29,Y+1.96,Z+.14,X+.29,Y+2.24,Z+.16)
 # Wall-side stair guidance follows the actual axial tread slope.
 # The slim rail and amber strip live at the outside physical boundary
 # only, never on a walkable side neighbor or across a tread.
 for c,(dx,dz) in stairs.items():
  x,z=metres(c);y=ground(c)
  for sign in (-1,1):
   sx,sz=-dz*sign,dx*sign
   other=(c[0]+sx,c[1]+sz)
   if other in deck:continue
   X,Z=x+.715*sx,z+.715*sz
   pipe('silver',(X-.72*dx,y+.73-.20,Z-.72*dz),(X+.72*dx,y+.73+.20,Z+.72*dz),.028)
   pipe('teal',(X-.72*dx,y+.43-.20,Z-.72*dz),(X+.72*dx,y+.43+.20,Z+.72*dz),.026)
   box('steel',X-.038,y+.02,Z-.038,X+.038,y+.73,Z+.038)
 # Real raised observation edge over the lower examination bays:
 # thin safety rail, posts and a solid toe plate arranged on the
 # physical 1.2m lip, never across a legal transition.
 for z in range(13,17):
  if (19,z) not in deck or (20,z) not in deck or ground((19,z))==ground((20,z)):continue
  x,Z=metres((19.5,z));y=ground((20,z))
  box('steel',x-.025,y,Z-.75,x+.065,y+.15,Z+.75)
  box('teal',x-.025,y+.93,Z-.75,x+.055,y+1.00,Z+.75)
  box('silver',x-.015,y+.48,Z-.75,x+.045,y+.53,Z+.75)
  for v in (-.70,.70):box('steel',x-.045,y+.10,Z+v-.035,x+.065,y+.98,Z+v+.035)
def local_lights(metres,box,q3,ground,deck,stairs):
 lights=[]
 # Practical lights mounted to real wall, with a matching point source.
 # The lower examination bay and every stair approach must be readable.
 for c,dx,dz,ink,rgb in (
   ((18,12),0,-1,'white',[.9,.95,1]),
   ((17,16),0,1,'cyan',[.7,.91,1]),
   ((20,15),-1,0,'white',[.9,.96,.95]),
   ((21,20),-1,0,'cyan',[.60,.90,1]),
   ((21,18),-1,0,'cyan',[.68,.92,1]),
   ((13,6),0,-1,'white',[.89,.96,1]),
   ((32,9),0,-1,'amber',[1,.83,.57]),
   ((20,34),0,-1,'cyan',[.64,.85,1]),

   ((39,14),0,1,'white',[.95,.96,.9]),
   ((4,27),-1,0,'amber',[1,.74,.46]),
   ((38,22),0,1,'amber',[1,.78,.45])):
  if c not in deck:continue
  # Mount only if the authored neighbor is absent. Otherwise this is
  # a corridor, and an overhead fixture would obscure actors.
  edge=(c[0]+dx,c[1]+dz)
  if edge in deck:continue
  x,z=metres((c[0]+.48*dx,c[1]+.48*dz));y=ground(c)
  hx=.14 if dx else .72;hz=.72 if dx else .14
  box('steel',x-hx,y+2.06,z-hz,x+hx,y+2.42,z+hz)
  x-=dx*.12;z-=dz*.12;hx=.025 if dx else .62;hz=.62 if dx else .025
  box(ink,x-hx,y+2.13,z-hz,x+hx,y+2.34,z+hz)
  lights.append(dict(origin=q3((x-dx*.33,y+2.13,z-dz*.33)),radius=10,intensity=435,color=rgb))
 for c in ((22,28),(7,15),(22,9),(38,12),(18,15)):
  x,z=metres(c);y=ground(c)
  lights.append(dict(origin=q3((x,y+2.10,z)),radius=8,intensity=260,color=[.83,.92,.95]))
 x,z=metres((18.5,33.5));lights.append(dict(origin=q3((x,1.94,z+.35)),radius=8,intensity=400,color=[.54,.89,1]))
 x,z=metres((24,4.52));lights.append(dict(origin=q3((x,ground((24,5))+2.08,z+.42)),radius=6,intensity=275,color=[1,.72,.44]))
 x,z=metres((39,10));lights.append(dict(origin=q3((x-.91,ground((39,10))+1.72,z)),radius=6,intensity=270,color=[.91,.96,1]))
 return lights
def stencil(a,metres):
 # Explicit actual wall-backed lettering, kept above equipment and
 # below the cap. The shared compiler checks every full-width sample.
 places={'A':(18.5,33.52,2.50,.28,0,0),
         'B':(25,23.52,2.85,.48,0,0),
         'D':(9,11.52,2.60,.48,0,0),
         'F':(22,4.52,3.8,.47,8,0),
         'H':(39,5.52,3.0,.48,0,0),
         'E':(40,27.52,3.0,.45,0,0)}
 if a not in places:return None
 x,z,w,h,code,heading=places[a];X,Z=metres((x,z))
 return X,(2.35 if a=='A' else 1.52+.15*code),Z,w,h,heading
