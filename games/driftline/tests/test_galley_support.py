"""Actual compiled Freeport wash cavity, open tray return, fitted supports and lights."""
from pathlib import Path
import math,json,struct
import numpy as np
from check_compiled_stations import Bsp
G=Path(__file__).resolve().parents[1]


def pantry_face_owners(path):
    """Check actual outward draw triangles, not just authored box dimensions."""
    data=path.read_bytes()
    assert data[:8]==b'IBSP'+struct.pack('<i',46)
    def lump(number):
        off,size=struct.unpack_from('<ii',data,8+8*number)
        assert 0<=off<=len(data)-size
        return memoryview(data)[off:off+size]
    materials=[bytes(r[0]).rstrip(b'\0').decode() for r in struct.iter_unpack('<64sii',lump(1))]
    verts=np.frombuffer(lump(10),'<f4').reshape(-1,11)
    indices=np.frombuffer(lump(11),'<i4')
    faces=np.frombuffer(lump(13),'<i4').reshape(-1,26)
    roles={'textures/industrial/zinc':'board','textures/industrial/oxide':'upright'}
    # Coordinates are Quake units. Source Y-up metres become (X,-Z,Y)*32.
    # BSP snaps these architectural grid edges; normals identify the outward face.
    planes={-1:7.05,1:8.61}
    result=[]
    for direction,x_plane in planes.items():
        surface=[]
        for f in faces:
            role=roles.get(materials[f[0]])
            if not role or f[2] not in (1,3):continue
            local=indices[f[5]:f[5]+f[6]].reshape(-1,3)+f[3]
            for t in local:
                tri=verts[t]
                if not(np.all(np.abs(tri[:,0]/32-x_plane)<.002) and np.all(direction*tri[:,7]>.999)):continue
                yz=np.column_stack((tri[:,2]/32,-tri[:,1]/32))
                if np.all(yz[:,1]>=32.39) and np.all(yz[:,1]<=33.31):
                    surface.append((role,yz))
        def at(y,z):
            found=set();point=np.array([y,z])
            for role,tri in surface:
                a,b,c=tri
                def cross(p,q):return p[0]*q[1]-p[1]*q[0]
                if abs(cross(b-a,c-a))<1e-8:continue
                v=(cross(b-a,point-a),cross(c-b,point-b),cross(a-c,point-c))
                if min(v)>=-1e-8 or max(v)<=1e-8:found.add(role)
            return found
        # Probe both sides of each material join, both end posts, every physical
        # board, and the empty rack openings. No draw ordering or depth bias.
        for y in (.22+.048,.84+.048,1.52+.048,.48,1.11,1.8):
            on_board=any(lo<y<lo+.09 for lo in (.22,.84,1.52))
            for z in (32.425,32.50,32.57,32.83,33.13,33.20,33.265):
                upright=z<32.535 or z>33.165
                want={'upright'} if upright else ({'board'} if on_board else set())
                got=at(y,z)
                if got!=want:
                    result.append((direction,y,z,sorted(want),sorted(got)))
    return result


def check():
 errors=pantry_face_owners(G/'maps/freeport.bsp')
 assert not errors,('overlapping or missing outward pantry materials',errors)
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
