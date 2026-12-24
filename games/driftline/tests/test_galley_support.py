"""Actual compiled Freeport wash cavity, open tray return, fitted supports and lights."""
from pathlib import Path
import math,json
import numpy as np
from check_compiled_stations import Bsp
G=Path(__file__).resolve().parents[1]
def check():
 b=Bsp(G/'maps/freeport.bsp');side=json.loads((G/'maps/freeport.json').read_text())
 rows=[r for r in side['props'] if r.get('mount','').startswith('galley-')]
 assert len(rows)==20,len(rows)
 # A dark texture alone cannot pass this: actual 23cm recessed solid wash
 # basin with a clear opening and support at bottom.
 check_sweep=lambda p,q:b.sweep(p,q,(.001,.001,.001))
 t=check_sweep((5.96,1.15,28),(5.96,.68,28))
 assert .77<t<.87,t
 assert check_sweep((5.96,1.15,28),(5.96,.81,28))==1
 assert check_sweep((.88,1.18,34.75),(.88,1.18,35.39))==1
 assert .65<check_sweep((.88,1.18,34.75),(.88,1.18,35.65))<.88
 assert check_sweep((.88,1.18,34.75),(.88,1.18,35.39))==1
 masters=[
  ((5.43,.46,28),(5.58,.46,28)),
  ((5.43,.46,31.25),(5.58,.46,31.25)),
  ((6.99,1.2,29.61),(7.13,1.2,29.61)),
  ((.88,.8,34.83),(.88,.8,34.99))]
 for p,q in masters:assert .25<check_sweep(p,q)<.75,(p,q)
 cache={}
 def world_triangles(row):
  name=row['mesh']
  if name not in cache:
   v=[];f=[]
   for line in (G/'models/props'/(name+'.obj')).read_text().splitlines():
    a=line.split()
    if not a:continue
    if a[0]=='v':v.append(tuple(map(float,a[1:4])))
    elif a[0]=='f':f.append([int(i.split('/')[0])-1 for i in a[1:]])
   cache[name]=np.asarray(v)[np.asarray(f)]
  yaw=row['yaw'];c,s=math.cos(yaw),math.sin(yaw)
  return cache[name]@np.array([[c,0,-s],[0,1,0],[s,0,c]])+row['pos']
 # Preserve original physical worktop and shelf dimensions, no hovering
 # table accessories and no oversized modeled obstruction to walking lane.
 fitted={'galley-wash-fitted','galley-hot-fitted','galley-chiller-fitted','galley-tray-return'}
 lamps=[((5.42,.755,30.97),(5.48,.817,31.53)),((6.98,2.28,29.34),(7.04,2.36,29.88)),
        ((.63,1.435,34.84),(1.14,1.505,34.91))]
 all_triangles=[];tabletops=0
 for r in rows:
  p=np.asarray(r['pos']);t=world_triangles(r);all_triangles.append(t);lo=t.min(axis=(0,1));hi=t.max(axis=(0,1))
  assert np.isfinite(t).all()
  if r['mount'] not in fitted:
   assert lo[1]>=p[1]-.006,(r,lo)
   a=p+[0,.035,0];q=p-[0,.045,0];hit=check_sweep(a,q)
   assert .12<hit<.75,(r,hit)
   # Actual supporting floor under four inset points of the item footprint.
   for wx in (.34,.66):
    for wz in (.34,.66):
     pt=np.array([lo[0]+wx*(hi[0]-lo[0]),p[1],lo[2]+wz*(hi[2]-lo[2])])
     hit=check_sweep(pt+[0,.035,0],pt-[0,.045,0]);assert .12<hit<.75,(r,pt,hit)
   if r['mount']=='galley-table':
    # The original physical top is still a true solidclip. Also validate
    # the separately rendered actual tabletop faces at the meal's base.
    from test_station_prop_support import mesh_triangles,point_supported_by_host
    tables=[q for q in side['props'] if q['mesh']=='MessTable']
    host=min(tables,key=lambda q:np.linalg.norm(np.asarray(q['pos'])[[0,2]]-p[[0,2]]))
    qt=mesh_triangles(host)
    for wx,wz in ((.5,.5),(.34,.34),(.34,.66),(.66,.34),(.66,.66)):
     pt=(lo[0]+wx*(hi[0]-lo[0]),lo[2]+wz*(hi[2]-lo[2]))
     assert point_supported_by_host(qt,pt,p[1]),(r,'visible table does not support service ware',pt)
   tabletops+=1
  if r['mount'].startswith('galley-') and r['mount'] not in ('galley-table','galley-tray-return'):
   assert lo[0]>5.20,(r,lo)
 all_triangles=np.concatenate(all_triangles)
 for a,c in lamps:
  overlap=np.all(all_triangles.max(axis=1)>=a,axis=1)&np.all(all_triangles.min(axis=1)<=c,axis=1)
  assert not overlap.any(),('original practical covered',a,c,int(overlap.sum()))
 print(f'PASS Freeport actual 23cm basin + open return, 4 fitted structural supports, {tabletops} trays/utensil support footprints, 3 original practical bounds preserved')
if __name__=='__main__':check()
