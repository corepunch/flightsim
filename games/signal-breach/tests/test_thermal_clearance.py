"""Independently verify compiled structural and prop geometry for Thermal Debt.

This tests visible model triangles, not just authored clip boxes. The two
endpoints and swept horizontal body are checked from 0.045 to 1.81 metres.
"""
import json,math,collections
from pathlib import Path
import unittest
from test_cold_return_bsp import Compiled
from cold_return_tactics import UNIT_RADIUS,CELL
from elevation_geometry import Ground,legal_edges
DECK=Path(__file__).resolve().parents[1]/'environment/thermal-plant'
def clip(poly,h,sgn):
 if not poly:return []
 out=[]
 for p,q in zip(poly,poly[1:]+poly[:1]):
  if sgn*(p[1]-h)>=0:out.append(p)
  if (p[1]<h)!=(q[1]<h):
   t=(h-p[1])/(q[1]-p[1]);out.append(tuple(v+t*(V-v) for v,V in zip(p,q)))
 return out

def cross(a,b,p):return (b[0]-a[0])*(p[1]-a[1])-(b[1]-a[1])*(p[0]-a[0])
def ptseg(p,a,b):
 x,y=b[0]-a[0],b[1]-a[1];m=x*x+y*y
 t=min(1.,max(0.,((p[0]-a[0])*x+(p[1]-a[1])*y)/m)) if m>1e-12 else 0
 return (a[0]+t*x-p[0])**2+(a[1]+t*y-p[1])**2
def distance(a,b,p,q):
 if cross(a,b,p)*cross(a,b,q)<0 and cross(p,q,a)*cross(p,q,b)<0:return 0
 return min(ptseg(p,a,b),ptseg(q,a,b),ptseg(a,p,q),ptseg(b,p,q))

def check():
 d=DECK;b=Compiled(d/'thermal-plant.bsp');g=json.loads((d/'battlefield.json').read_text())['tactics']
 ox,oz=g['origin'];W=g['width'];radius=UNIT_RADIUS-1e-4;bins=collections.defaultdict(list);polys=[]
 indices=[p[0] for p in b.rows(11,'i')]
 for shader,_,kind,first,count,idx,icount,page in b.faces:
  name=b.shaders[shader][0]
  if '/prop_' not in name or kind not in (1,3):continue
  for i in range(idx,idx+icount,3):
   v=[b.verts[first+k] for k in indices[i:i+3]];poly=[(t[0]/32,t[2]/32,-t[1]/32) for t in v]
   j=len(polys);polys.append((name,poly));xs,zs=zip(*[(x,z) for x,y,z in poly])
   for X in range(math.floor((min(xs)-ox-radius)/CELL)-1,math.ceil((max(xs)-ox+radius)/CELL)+2):
    for Z in range(math.floor((min(zs)-oz-radius)/CELL)-1,math.ceil((max(zs)-oz+radius)/CELL)+2):bins[X,Z].append(j)
 tiles=g['tiles'];floor={(i%W,i//W) for i,t in enumerate(tiles) if t in '.E'}
 bad=collections.defaultdict(list);checks=0;worst=1.5
 ground=Ground(g,b) if 'elevation' in g else None
 pairs=legal_edges(g) if ground else (
     ((x,z),(x+dx,z+dz)) for x,z in floor for dx,dz in ((1,0),(0,1),(1,1),(1,-1))
     if (x+dx,z+dz) in floor and (not dx or not dz or ((x+dx,z) in floor and (x,z+dz) in floor)))
 for (x,z),(X,Z) in pairs:
  a=(ox+x*CELL,oz+z*CELL);q=(ox+X*CELL,oz+Z*CELL);checks+=1
  spans=list(ground.spans((x,z),(X,Z))) if ground else [(a,q,0.)]
  for i in bins[x,z]:
   name,poly=polys[i]
   if min(v[0] for v in poly)>max(a[0],q[0])+radius or max(v[0] for v in poly)<min(a[0],q[0])-radius or min(v[2] for v in poly)>max(a[1],q[1])+radius or max(v[2] for v in poly)<min(a[1],q[1])-radius:continue
   for a0,q0,base in spans:
    p=[(x,z) for x,y,z in clip(clip(poly,base+.045,1),base+1.81,-1)]
    if not p:continue
    edges=list(zip(p,p[1:]+p[:1]))
    def contains(point):
     signs=[cross(u,v,point) for u,v in edges]
     return len(signs)>=3 and (all(t>1e-7 for t in signs) or all(t<-1e-7 for t in signs))
    ds=0 if contains(a0) or contains(q0) else min(distance(a0,q0,u,v) for u,v in edges)
    worst=min(worst,math.sqrt(ds))
    if ds<radius*radius:bad[name].append((x,z,X-x,Z-z,round(math.sqrt(ds),3),tuple(round(v,3) for v in (min(t[0] for t in poly),min(t[1] for t in poly),min(t[2] for t in poly),max(t[0] for t in poly),max(t[1] for t in poly),max(t[2] for t in poly)))))
 return checks,len(polys),bad

class ThermalGeometry(unittest.TestCase):
 def test_traversals_are_clear_of_actual_rendered_props(self):
  checks,triangles,bad=check()
  g=json.loads((DECK/'battlefield.json').read_text())['tactics']
  if 'elevation' in g:
   self.assertEqual(checks,len(list(legal_edges(g))))
   self.assertGreater(checks,2*sum(t in '.E' for t in g['tiles']))
  else:self.assertGreater(checks,3000)
  self.assertGreater(triangles,10000)
  self.assertFalse(bool(bad), {k:v[:4] for k,v in bad.items()})
 def test_central_bridge_really_connects_both_sides(self):
  g=json.loads((DECK/'battlefield.json').read_text())['tactics'];w=g['width']
  for z in range(10,18):
   for x in range(23,26):self.assertIn(g['tiles'][z*w+x],'.E')
  self.assertEqual(g['tiles'][13*w+22],'~')
  self.assertEqual(g['tiles'][13*w+26],'~')
  if 'elevation' in g:
   for x in range(23,26):
    self.assertEqual([g['elevation'][z*w+x] for z in range(10,18)],[8,8,8,6,4,2,0,0])
  floor={(i%w,i//w) for i,t in enumerate(g['tiles']) if t in '.E'}
  adj=collections.defaultdict(list)
  if 'elevation' in g:
   for a,b in legal_edges(g):adj[a].append(b);adj[b].append(a)
  queue=collections.deque([tuple(g['units'][0][:2])]);seen=set(queue)
  while queue:
   x,z=queue.popleft()
   links=adj[x,z] if 'elevation' in g else [(x+dx,z+dz) for dx,dz in ((0,1),(0,-1),(1,0),(-1,0))]
   for q in links:
    if q in floor and q not in seen:seen.add(q);queue.append(q)
  self.assertEqual(seen,floor,'authored walkable area must not be orphaned')

if __name__=='__main__':unittest.main()
