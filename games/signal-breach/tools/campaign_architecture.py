"""Shared flush floor joints and thin physical cutaway wall geometry."""
from collections import defaultdict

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
