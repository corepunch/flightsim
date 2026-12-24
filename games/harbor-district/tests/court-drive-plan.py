#!/usr/bin/env python3
"""Fit and check compact-car rear-axle turns in actual authored courts."""
import argparse,json,math,struct,sys
from pathlib import Path
import numpy as np
import shapely as geo
from shapely.geometry import LineString,Polygon
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'plugins/city/tools'))
from city.district import streets
from city.survey import Survey
from city.streets.network import axis,right

p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--map',type=Path,default=ROOT/'games/harbor-district/data/maps/smena')
p.add_argument('--plan',type=Path,default=ROOT/'games/harbor-district/maps/Smena.json')
p.add_argument('--paths',type=Path,required=True)
p.add_argument('--poses',type=Path,help='check actual native car body poses instead of generating only the route')
a=p.parse_args();plan=json.loads(a.plan.read_text());survey=Survey(plan['sizeMeters']);_,road,_,*_=streets(plan,survey);geo.prepare(road)
models={v['id']:v for v in json.loads((ROOT/'games/harbor-district/data/vehicles/lineup/fleet.json').read_text())}
pico=models['pico'];rear=float(pico['centers'][2][2]);wheelbase=rear-float(pico['centers'][0][2])

def rectangle(center,tangent,half):
    n=right(tangent);w,l=half
    return Polygon([center-n*w-tangent*l,center+n*w-tangent*l,center+n*w+tangent*l,center-n*w+tangent*l])
raw=(a.map/'buildings.bin').read_bytes();magic,count=struct.unpack_from('<4sI',raw);assert magic==b'BLD2';o=8;obstacles=[]
for _ in range(count):
    _,_,rings=struct.unpack_from('<ffH',raw,o);o+=10;rows=[]
    for _ in range(rings):
        n,=struct.unpack_from('<H',raw,o);o+=2
        rows.append(np.frombuffer(raw,dtype='<f4',count=2*n,offset=o).reshape(-1,2).copy());o+=8*n
    obstacles.append(Polygon(rows[0],rows[1:]))
assert o==len(raw)
activity=json.loads((a.map/'activity.json').read_text())
for (x,z,yaw),model in zip(activity['parked'],activity['parkedModels']):
    obstacles.append(rectangle(np.array([x,z]),np.array([math.sin(yaw),-math.cos(yaw)]),models[model]['halfSize']))
solids=geo.STRtree(obstacles)

def audit(name,points,directions,half,offset):
    minroad=math.inf;minsolid=math.inf;bad=[];maxsteer=0
    for i,(q,t) in enumerate(zip(points,directions)):
        body=rectangle(q+t*offset,t,half)
        if not road.covers(body) or solids.query(body,predicate='intersects').size:bad.append(i)
        minroad=min(minroad,road.boundary.distance(body));j=solids.nearest(body);minsolid=min(minsolid,body.distance(solids.geometries[j]))
        if i and offset:
            delta=math.acos(float(np.clip(t@directions[i-1],-1,1)));distance=np.linalg.norm(points[i]-points[i-1]);maxsteer=max(maxsteer,math.atan2(wheelbase*delta,distance))
    print(name,len(points),'samples; off-road or solid/parked overlap',len(bad),'road/solid minimum gap',round(minroad,3),round(minsolid,3),'fitted steer',round(maxsteer,3),flush=True)
    assert not bad,(name,bad[:12],points[bad[0]].tolist() if bad else None)
    if offset:assert maxsteer<.55

paths={}
for name in ['Ash Extension','Briar Extension']:
    row=next(r for r in plan['roads'] if r['name']==name);center=LineString(row['points']);end=np.array(center.coords[-1]);u=axis(center,center.length-.01);n=right(u)
    def lane(d,sign):
        q=np.array(center.interpolate(d).coords[0]);lo=np.array(center.interpolate(max(0,d-3)).coords[0]);hi=np.array(center.interpolate(min(center.length,d+3)).coords[0]);t=hi-lo;t=t/np.linalg.norm(t);f=np.clip((d-(center.length-9))/9,0,1);offset=1.75+(4.2-1.75)*f*f*(3-2*f);return q+right(t)*offset*sign
    ds=np.linspace(16,center.length,math.ceil((center.length-16)/.2)+1)
    points=[lane(d,1) for d in ds]
    points += [end+(n*math.cos(v)+u*math.sin(v))*4.2 for v in np.linspace(0,math.pi,73)[1:]]
    points += [lane(d,-1) for d in ds[-2::-1]]
    points=np.asarray(points)
    for _ in range(10):points[1:-1]=.25*points[:-2]+.5*points[1:-1]+.25*points[2:]
    path=LineString(points);samples=np.array([path.interpolate(d).coords[0] for d in np.arange(0,path.length,.2)]+[path.coords[-1]]);t=np.gradient(samples,axis=0);t/=np.linalg.norm(t,axis=1)[:,None]
    # Conservative compact family width and length, not only the Pico body.
    audit(name,samples,t,np.array([.99+.12,2.18+.12]),rear)
    paths[name]=samples.round(4).tolist()
if a.poses:
    actual=json.loads(a.poses.read_text());assert set(actual)==set(paths)
    for name,rows in actual.items():
        values=np.array(rows);assert len(values)>1000 and np.isfinite(values).all();t=np.c_[np.sin(values[:,2]),-np.cos(values[:,2])]
        # Actual center poses emitted directly by native HWorld, not planned
        # positions. Verify all real body samples against cooked surfaces.
        audit(name+' native',values[:,:2],t,np.array(pico['halfSize'])+.02,0)
else:a.paths.write_text(json.dumps(paths,separators=(',',':')))
