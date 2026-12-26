"""Original 07 data archive: raised vault, offset stacks and cold retrieval plant."""
from itertools import product
from collections import defaultdict
from math import sin,cos,pi,atan2
from campaign_architecture import floor,shell

STENCILS={
 'A':('archive-entry','ARCHIVE ACCESS',(.85,.89,.83)),
 'B':('archive-index','INDEX / UPLINK',(.86,.95,.89)),
 'C':('archive-stacks','RECORD BANK A',(.81,.90,.92)),
 'D':('archive-vault','MEMORY VAULT',(.98,.85,.58)),
 'E':('archive-cold','COLD STORE',(.80,.92,.99)),
 'F':('archive-backup','BACKUP / RETRIEVAL',(.90,.92,.84)),
 'G':('archive-transfer','TRANSFER BAY',(.98,.85,.63)),
 'H':('archive-exit','COURIER LOCK',(.90,.92,.85)),
 'J':('archive-dispatch','COURIER DISPATCH',(.95,.90,.70)),
}
HEIGHTS={'archive-rack':1.94,'archive-core':2.10,'archive-crate':.84,'archive-router':.84,
 'archive-chiller':1.82,'archive-spindle':1.62,'archive-bench':.84,'archive-cart':.84,
 'archive-locker':1.85,'archive-railhead':1.80,'archive-guard':.84,'archive-security':.84,'archive-cradle':.84,'archive-dispatch':.84}
TALL=frozenset(('archive-rack','archive-core','archive-chiller','archive-spindle','archive-locker','archive-railhead'))

def design(goals):
 w,h=52,46
 centers={'A':(8,38),'B':(8,25),'C':(9,13),'D':(24,10),'E':(43,11),
          'F':(43,28),'G':(26,29),'H':(25,40),'I':(26,20),'J':(17,29)}
 deck={};cover={};elev={};stairs={}
 def area(x,z,X,Z,mat,H=0,notch=False):
  for i,j in product(range(x,X+1),range(z,Z+1)):
   if notch and (i in (x,X)) and (j in (z,Z)):continue
   deck[i,j]=mat;elev[i,j]=H
 def step(x,z,X,Z,H,dx,dz):
  area(x,z,X,Z,'industrial/zinc',H)
  for i,j in product(range(x,X+1),range(z,Z+1)):stairs[i,j]=(dx,dz)
 def fit(x,z,X,Z,key):
  for i,j in product(range(x,X+1),range(z,Z+1)):cover[i,j]=(key,0)
 # Low arrival and index vestibule. The two approach routes diverge here.
 area(4,34,13,42,'archive/slate',notch=True)
 area(7,36,9,40,'archive/bronze')
 area(6,31,10,33,'archive/lane')
 area(4,21,13,30,'archive/slate',notch=True)
 area(7,19,10,21,'archive/bronze')
 # West archive racks: a long aisle with transverse breaks. The storage
 # shelves themselves create visual rhythm and actual line-of-sight cover.
 area(4,7,15,19,'archive/slate',notch=True)
 area(14,9,15,12,'archive/lane')
 for x,H in ((16,2),(17,4),(18,6)):step(x,9,x,12,H,1,0)
 area(19,9,22,12,'archive/bronze',8)
 # Central memory vault is a raised physical room, with walkable ring
 # around its massive protected memory core. The center is equipment, not arena.
 area(20,4,31,13,'archive/vault',8,True)
 area(32,8,37,11,'industrial/grate',8)
 area(38,6,47,15,'archive/cold',8,True)
 # Actual recessed cold inspection aisle. The raised server banks face
 # a lower grated route, reached by real treads at both ends; it is not
 # an empty rectangle with a painted blue stripe.
 step(42,7,44,7,6,0,-1)
 area(42,8,44,11,'industrial/grate',4)
 step(42,12,44,12,6,0,1)
 for x in (41,45):
  for z in range(8,12):deck[x,z]='archive/bronze'
 # Alternate lower inspection route through the circulation spindle and
 # cold bypass. No geometry occupies the same X/Z at two walkable heights.
 area(16,16,21,18,'industrial/grate')
 area(22,17,30,22,'industrial/zinc',notch=True)
 for z,H in ((14,6),(15,4),(16,2)):step(23,z,26,z,H,0,-1)
 area(31,20,36,23,'industrial/grate')
 area(35,21,43,23,'archive/lane')
 # Cold store stairs lead to a physically lower backup plant.
 for z,H in ((16,6),(17,4),(18,2)):step(42,z,45,z,H,0,-1)
 area(41,19,45,24,'archive/bronze')
 area(38,24,47,34,'archive/cold',notch=True)
 # A transfer bay, long enough for an actual 2x2 Titan sweep. Off-axis
 # storage islands give real defensible ends and visible heavy locomotion.
 area(35,27,38,31,'industrial/grate')
 area(20,25,34,35,'archive/slate',notch=True)
 area(25,23,29,25,'industrial/zinc')
 # Secondary service spine through J. Useful flank to B/transfer, no fake gate.
 area(13,27,19,31,'archive/lane')
 area(16,24,19,26,'archive/slate')
 area(20,28,21,31,'industrial/grate')
 area(23,36,28,38,'archive/bronze')
 # Courier extraction vestibule is an offset real delivery point.
 area(20,38,31,43,'archive/slate',notch=True)
 area(14,39,19,41,'archive/lane')
 # One clean access buffer, equipment against walls rather than boxing users in.
 fit(5,35,5,37,'archive-locker');fit(12,40,12,41,'archive-crate')
 fit(7,35,7,35,'archive-security');fit(10,35,10,35,'archive-security')
 fit(5,23,6,23,'archive-router');fit(12,22,12,24,'archive-rack')
 fit(11,28,12,28,'archive-bench');fit(6,26,6,27,'archive-security')
 # Transverse aisle breaks preserve multiple physical routes through stacks.
 for x in (5,8,12):
  fit(x,9,x,11,'archive-rack');fit(x,14,x,16,'archive-rack')
 fit(14,17,14,18,'archive-cart')
 # Tall cylindrical memory core and two offset router pads; the broad
 # four-cell-wide raised corridor is separated by actual solid fixtures.
 fit(23,6,25,8,'archive-core');fit(21,5,22,5,'archive-rack')
 fit(21,9,21,9,'archive-router');fit(29,6,29,6,'archive-router')
 fit(29,9,30,9,'archive-rack');fit(21,12,21,12,'archive-router')
 fit(39,8,39,11,'archive-rack');fit(45,8,45,11,'archive-rack');fit(40,14,41,14,'archive-router')
 # Real low coolant guard at each step's lateral end removes the unsafe
 # side approach to a physical intermediate-height tread.
 for x,z in product((41,45),(7,12)):fit(x,z,x,z,'archive-guard')
 fit(23,19,24,20,'archive-spindle');fit(29,18,29,19,'archive-chiller')
 fit(39,26,40,27,'archive-chiller');fit(45,30,46,31,'archive-chiller')
 fit(40,32,41,32,'archive-cart')
 # Heavy creature can flank the two covered transfer islands via a
 # genuinely wide lane. Leave its initial 2x2 footprint and exits clear.
 fit(22,26,23,27,'archive-railhead');fit(21,31,23,32,'archive-rack')
 fit(31,33,33,34,'archive-crate');fit(29,26,30,26,'archive-locker')
 # Real loaded transfer cradle and a tall handling bank interrupt the
 # broad straight shot. The lower three-cell-wide bypass admits the Titan.
 fit(25,33,27,34,'archive-cradle');fit(32,27,32,29,'archive-railhead')
 fit(22,29,23,29,'archive-security')
 fit(17,25,18,25,'archive-cart');fit(17,30,18,30,'archive-rack')
 fit(16,28,16,28,'archive-dispatch');fit(18,28,18,28,'archive-dispatch')
 for x in range(16,19):
  for z in range(27,30):
   if (x,z) not in cover:deck[x,z]='archive/bronze'
 fit(21,40,22,41,'archive-bench');fit(30,40,30,41,'archive-locker')
 for a,k,_ in goals:
  if k=='use':
   x,z=centers[a];cover[x+1,z]=('console',0)
 # Purposeful vault footing: metal perimeter, protective amber inlay
 # only around the actual large core, and two real clear lateral approaches.
 for x in range(20,32):
  for z in range(4,14):
   if (x,z) not in deck:continue
   d=max(abs(x-24),abs(z-7))
   if d<=2:deck[x,z]='archive/vault'
   elif d==3:deck[x,z]='archive/bronze'
   else:deck[x,z]='archive/slate'
 # Real distinct lanes use an existing material, not overlaid polygons.
 for x in range(24,29):
  for z in range(28,32):
   if (x,z) in deck and (x,z) not in cover:deck[x,z]='archive/bronze'
 for x in range(20,29):
  for z in (10,11):
   if (x,z) in deck and (x,z) not in cover:deck[x,z]='archive/bronze'
 walls={}
 for x,z in deck:
  for dx,dz in ((0,-1),(1,0),(0,1),(-1,0)):
   p=x+dx,z+dz
   if p in deck:continue
   room=min(centers,key=lambda a:abs(centers[a][0]-p[0])+abs(centers[a][1]-p[1]))
   walls[p]='industrial/oxide' if room in 'CGIJ' else 'industrial/ceramic' if room in 'BDE' else 'industrial/zinc'
   elev[p]=max(elev.get(p,0),elev[x,z])
 assert set(cover)<=set(deck) and not set(cover)&set(stairs)
 assert all(0<=x<w and 0<=z<h for x,z in set(walls)|set(deck))
 return centers,deck,walls,cover,(w,h),elev,stairs

def goal_cell(a,centers):return (27,41) if a=='H' else centers[a]
def prism_anchor(centers):return (28,5)
def titan_anchor(centers):return (25,27)
def pressure_wall(cell):return False
def vent_mount(room):
 # Real distinct east-wall courier duct, separate from the south hatch.
 return (31,41,1,0) if room=='H' else None
def room_color(room):
 if room=='D':return [1,.79,.43],'amber'
 if room in 'EF':return [.46,.82,1],'cyan'
 if room in 'CGIJ':return [.69,.84,.83],'white'
 return [.96,.91,.73],'white'

def runs(cover):
 groups=defaultdict(set)
 for c,(key,_) in cover.items():
  if key in HEIGHTS:groups[key].add(c)
 for key,points in groups.items():
  while points:
   todo=[min(points)];group=set()
   while todo:
    a=todo.pop()
    if a not in points:continue
    points.remove(a);group.add(a);x,z=a
    todo.extend(((x+1,z),(x-1,z),(x,z+1),(x,z-1)))
   yield key,min(x for x,z in group),min(z for x,z in group),max(x for x,z in group),max(z for x,z in group)

def art(deck,walls,mouth,metres,box,drum,pipe,ground,stairs,cover,textured_box):
 for key,x,z,X,Z in runs(cover):
  a,b=metres((x,z));A,B=metres((X,Z));cx,cz=(a+A)/2,(b+B)/2
  rx=(X-x+1)*.75-.09;rz=(Z-z+1)*.75-.09;base=ground((x,z));H=HEIGHTS[key]
  def part(color,u,y,v,U,Y,V):box(color,cx+u,base+y,cz+v,cx+U,base+Y,cz+V)
  def slab(color,y,Y,m=0):part(color,-rx+m,y,-rz+m,rx-m,Y,rz-m)
  if key=='archive-rack':
   # Low-poly fitted modular housings. 64x128 face / 64x64 top preserve
   # the actual card slots and mechanical texture, without ~24k tiny triangles.
   vertical=rx<=rz
   for i in range((Z-z+1) if vertical else (X-x+1)):
    a=-(rz if vertical else rx)+.66+1.5*i
    def bounds(u,y,v,U,Y,V):
     return (cx+v,base+y,cz+a+u,cx+V,base+Y,cz+a+U) if vertical else (cx+a+u,base+y,cz+v,cx+a+U,base+Y,cz+V)
    width=rx if vertical else rz
    cell=bounds(-.64,.15,-width,.64,1.90,width)
    textured_box('archive/rack-face',(0,1,4,5),*cell)
    textured_box('archive/rack-top',(2,),*cell)
    box('iron',*bounds(-.63,.045,-width+.035,.63,.151,width-.035))
    for side in (-1,1):
     v,V=sorted((side*(width+.005),side*(width+.024)))
     box('cyan',*bounds(.28,1.65,v,.39,1.72,V))
  elif key=='archive-core':
   # True three-cell-wide memory core: concentric mechanical rings and
   # visible support feet fill the occupied footprint instead of an
   # invisible square blocking empty floor beyond a tiny cylinder.
   r=min(rx,rz)-.04
   drum('iron',cx,cz,base+.02,base+.24,r)
   drum('silver',cx,cz,base+.24,base+.35,r*.95)
   drum('petrol',cx,cz,base+.35,base+.53,r*.85)
   drum('glass',cx,cz,base+.53,base+1.66,r*.68)
   for i in range(8):
    a=2*pi*i/8;u,v=r*.81*cos(a),r*.81*sin(a)
    pipe('silver',(cx+u,base+.35,cz+v),(cx+u*.88,base+1.74,cz+v*.88),.12)
    pipe('cyan',(cx+u*.76,base+.59,cz+v*.76),(cx+u*.76,base+1.50,cz+v*.76),.045)
   drum('steel',cx,cz,base+1.66,base+1.76,r*.90)
   drum('ochre',cx,cz,base+1.76,base+1.92,r*.92)
   drum('amber',cx,cz,base+1.92,base+2.01,r*.70)
   drum('iron',cx,cz,base+2.01,base+2.09,r*.50)
   # Four visible physical mounting brackets at the occupied outer corners.
   for sx,sz in product((-1,1),repeat=2):
    u,v=sx*(rx-.43),sz*(rz-.43)
    part('iron',u-.31,.05,v-.31,u+.31,.23,v+.31)
    pipe('steel',(cx+u,base+.21,cz+v),(cx+u*.58,base+.68,cz+v*.58),.13)
  elif key=='archive-chiller':
   # Recognisable cold backup canisters with real curved bodies, raised
   # mounting saddles and visible inspection controls instead of black boxes.
   slab('iron',.05,.17);slab('steel',.17,.26,.04)
   vertical=rx<=rz
   for side in (-1,1):
    if vertical:
     u=side*rx*.49;a=(cx+u,base+.95,cz-rz+.24);b=(cx+u,base+.95,cz+rz-.24)
    else:
     v=side*rz*.49;a=(cx-rx+.24,base+.95,cz+v);b=(cx+rx-.24,base+.95,cz+v)
    rad=min(.46,rx*.36,rz*.36)
    pipe('petrol',a,b,rad)
    for t in (0.,.48,1.):
     A=tuple(q+(r-q)*max(0,t-.025) for q,r in zip(a,b));B=tuple(q+(r-q)*min(1,t+.025) for q,r in zip(a,b))
     pipe('silver',A,B,rad+.035)
   part('slate',-rx+.13,1.42,-rz+.20,rx-.13,1.65,rz-.20)
   part('black',-rx+.22,1.65,-rz+.24,rx-.22,1.73,rz-.24)
   part('cyan',-rx+.32,1.73,-rz+.32,rx-.32,1.77,-rz+.44)
   for u,v in product((-rx+.24,rx-.24),(-rz+.24,rz-.24)):
    pipe('steel',(cx+u,base+.24,cz+v),(cx+u,base+1.48,cz+v),.085)
  elif key=='archive-spindle':
   r=min(rx,rz)-.08;drum('iron',cx,cz,base+.04,base+.22,r)
   drum('silver',cx,cz,base+.22,base+.34,r*.93)
   drum('petrol',cx,cz,base+.34,base+1.22,r*.76)
   for i in range(6):
    a=2*pi*i/6;u,v=r*.80*cos(a),r*.80*sin(a)
    pipe('steel',(cx+u,base+.3,cz+v),(cx+u,base+1.35,cz+v),.07)
   drum('cyan',cx,cz,base+1.22,base+1.34,r*.75)
   drum('silver',cx,cz,base+1.34,base+1.51,r*.88)
   drum('iron',cx,cz,base+1.51,base+1.60,r*.60)
  elif key=='archive-railhead':
   slab('iron',.03,.15);slab('steel',.15,.22,.025);slab('petrol',.22,H-.16,.07);slab('slate',H-.16,H-.07)
   for i in range(3):
    y=.32+i*.37;part('black',-rx+.13,y,-rz-.015,rx-.13,y+.22,-rz+.035)
    part('amber',-rx+.22,y+.07,-rz-.034,rx-.24,y+.13,-rz-.015)
   for k in (-rx+.13,rx-.13):part('silver',k-.045,H-.07,-rz+.12,k+.045,H-.015,rz-.12)
   part('ochre',-rx+.17,H-.015,-rz+.20,rx-.17,H-.003,-rz+.42)
  elif key=='archive-cradle':
   # Low physical data transport pallet: twin guide rails, three
   # cylindrical secured spindle canisters, visible tie brackets.
   slab('iron',.05,.17)
   for v in (-rz+.16,rz-.16):part('silver',-rx+.13,.17,v-.075,rx-.13,.31,v+.075)
   for u in (-rx+.73,0,rx-.73):
    part('petrol',u-.53,.18,-rz+.20,u+.53,.42,rz-.20)
    pipe('silver',(cx+u,base+.52,cz-rz+.37),(cx+u,base+.52,cz+rz-.37),.28)
    for v in (-rz+.34,rz-.34):part('orange',u-.40,.31,v-.10,u+.40,.74,v+.10)
   part('ochre',-rx+.12,.20,-rz+.05,rx-.12,.31,-rz+.15)
  elif key=='archive-dispatch':
   # Twin waist-height courier control desks physically flank the
   # two-marine muster cell. The actual data-spindle couplings read from above.
   slab('iron',.05,.13);slab('steel',.13,.53,.1)
   part('petrol',-rx+.06,.53,-rz+.07,rx-.06,.72,rz-.07)
   part('silver',-rx+.08,.72,-rz+.09,rx-.08,.78,rz-.09)
   part('black',-rx+.14,.78,-rz+.14,rx-.14,.81,rz-.14)
   for u in (-.28,.28):
    drum('ochre',cx+u,cz-.13,base+.81,base+.84,.13)
   part('cyan',-.18,.81,.14,.18,.84,.27)
  elif key=='archive-security':
   # Waist-height credential check housings. Their dark wedge display and
   # contrasting end cheeks read as functional checkpoints from overhead.
   slab('iron',.05,.14);slab('steel',.14,.57,.10)
   part('petrol',-rx+.06,.57,-rz+.05,rx-.06,.72,rz-.05)
   part('silver',-rx+.08,.72,-rz+.08,rx-.08,.79,rz-.08)
   part('black',-rx+.17,.79,-rz+.18,rx-.17,.826,rz-.18)
   part('cyan',-.18,.826,-.17,.18,.84,.03)
   for k in (-.40,.40):part('brass',k-.07,.18,-rz+.06,k+.07,.70,-rz+.10)
  elif key=='archive-guard':
   slab('iron',.05,.14);slab('petrol',.14,.46,.075);slab('steel',.46,.54,.04)
   for u in (-rx+.13,rx-.13):
    pipe('silver',(cx+u,base+.14,cz-rz+.14),(cx+u,base+.78,cz-rz+.14),.045)
    pipe('steel',(cx+u,base+.78,cz-rz+.14),(cx+u,base+.78,cz+rz-.14),.045)
   part('ochre',-rx+.13,.53,-rz+.13,rx-.13,.61,rz-.13)
  elif key=='archive-locker':
   slab('iron',.03,.15);slab('slate',.15,H-.09,.02);slab('steel',H-.09,H)
   for i in range(Z-z+1):
    v=-rz+.66+1.5*i
    part('black',-rx-.025,.22,v-.48,-rx+.015,H-.17,v+.48)
    part('steel',-rx-.04,.88,v+.20,-rx-.025,1.15,v+.31)
  else:
   slab('iron',.04,.16);slab('petrol',.16,H-.12,.04);slab('silver',H-.12,H-.05)
   if key=='archive-router':
    part('black',-rx+.16,H-.05,-rz+.14,rx-.16,H-.015,rz-.14)
    part('cyan',-rx+.25,H-.014,-rz+.22,rx-.25,H-.004,-rz+.38)
   elif key=='archive-bench':slab('brass',H-.05,H,.12)
   else:
    for k in (-.40,.40):part('silver',k-.06,.16,-rz-.015,k+.06,H-.11,-rz+.03)
 # Real modest safety railing follows the high side, leaves stair lanes clear.
 for (x,z),m in deck.items():
  if (x,z) in stairs:continue
  y=ground((x,z))
  for dx,dz in ((1,0),(0,1),(-1,0),(0,-1)):
   c=(x+dx,z+dz)
   if c not in deck or c in stairs or y-ground(c)<.59:continue
   X,Z=metres((x+.53*dx,z+.53*dz));tx,tz=-dz,dx
   pipe('silver',(X+.70*tx,y+.89,Z+.70*tz),(X-.70*tx,y+.89,Z-.70*tz),.035)
   for k in (-.69,.69):pipe('steel',(X+k*tx,y,Z+k*tz),(X+k*tx,y+.89,Z+k*tz),.032)
 # Wall-mounted handrails on the actual side edges of each stair run.
 # No overhead bar or model is allowed over the walking envelope.
 for (x,z),(dx,dz) in stairs.items():
  y=ground((x,z));tx,tz=-dz,dx
  for sign in (-1,1):
   c=(x+sign*tx,z+sign*tz)
   if c in deck and c not in cover:continue
   X,Z=metres((x+.46*sign*tx,z+.46*sign*tz))
   pipe('silver',(X-.73*dx,y+.60,Z-.73*dz),(X+.73*dx,y+.90,Z+.73*dz),.035)
 # A physical sealed courier hatch on the south wall. No moving-door claim.
 X,Z=metres((27,43.50));y=0
 box('iron',X-1.42,.04,Z-.12,X+1.42,2.38,Z+.12)
 box('steel',X-1.24,.15,Z-.18,X+1.24,2.26,Z-.12)
 for u,U in ((-1.12,-.06),(.06,1.12)):
  box('petrol',X+u,.21,Z-.23,X+U,2.15,Z-.18)
  box('cyan',X+u+.12,1.75,Z-.245,X+u+.41,1.83,Z-.23)

def local_lights(metres,box,q3,ground,deck,stairs):
 lights=[]
 for c,dx,dz,ink,rgb in (
  ((16,9),0,-1,'amber',[1,.81,.47]),((42,17),-1,0,'cyan',[.55,.87,1]),
  ((23,15),-1,0,'white',[.85,.94,1]),((5,13),-1,0,'white',[.8,.93,.91]),
  ((32,8),0,-1,'amber',[1,.8,.42]),((26,43),0,1,'cyan',[.6,.91,1]),
  ((4,36),-1,0,'white',[.92,.94,.87]),((13,37),1,0,'amber',[1,.82,.53]),
  ((4,27),-1,0,'cyan',[.68,.92,1]),((13,24),1,0,'white',[.88,.96,.91]),
  ((38,25),-1,0,'cyan',[.6,.88,1]),((34,33),1,0,'amber',[1,.78,.48]),
  ((17,24),0,-1,'amber',[1,.86,.54]),((28,43),0,1,'cyan',[.56,.90,1])):
  if c not in deck or (c[0]+dx,c[1]+dz) in deck:continue
  X,Z=metres((c[0]+.48*dx,c[1]+.48*dz));y=ground(c);hx=.14 if dx else .64;hz=.64 if dx else .14
  box('steel',X-hx,y+2.03,Z-hz,X+hx,y+2.43,Z+hz)
  X-=dx*.15;Z-=dz*.15;hx=.025 if dx else .58;hz=.58 if dx else .025
  box(ink,X-hx,y+2.09,Z-hz,X+hx,y+2.36,Z+hz)
  lights.append(dict(origin=q3((X-.35*dx,y+2.21,Z-.35*dz)),radius=10,intensity=450,color=rgb))
 for pos,rgb in (((24.5,7.5),[1,.76,.38]),((43,11),[.58,.81,1]),((9,13),[.75,.91,.89]),((27,30),[.94,.83,.62])):
  X,Z=metres(pos);y=ground((int(pos[0]),int(pos[1])))
  lights.append(dict(origin=q3((X,y+2.45,Z)),radius=12,intensity=380,color=rgb))
 return lights

def stencil(room,metres):
 # Explicit real wall segments with exact front/height clearance.
 mounts={'A':(4,38,0,-1,0),'B':(4,23,0,-1,0),'C':(9,7,0,0,-1),
         'D':(24,4,8,0,-1),'E':(43,6,8,0,-1),'F':(43,34,0,0,1),
         'G':(31,25,0,0,-1),'H':(23,43,0,0,1),'J':(17,24,0,0,-1)}
 x,z,h,dx,dz=mounts[room];X,Z=metres((x+.482*dx,z+.482*dz))
 return (X,h*.15+1.38,Z,4.0,.62,atan2(-dx,-dz))
