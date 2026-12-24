#!/usr/bin/env python3
"""Survey cameras for the three real villa families, not a model showcase.
Street eyes are on the cooked public navigation geometry, with an unobstructed
sightline to an actual entrance facade. The raised eye is explicitly a survey.
"""
from pathlib import Path
from runpy import run_path
import json,sys,math
import numpy as np
import shapely as geo

map_dir,recipe,out=map(Path,sys.argv[1:]);root=Path(__file__).resolve().parents[3]
reader=run_path(str(root/'plugins/city/tests/check-district-art.py'))
definition=json.loads(recipe.read_text());ids=reader['district_styles'](definition)
by_id={v:k for k,v in ids.items()};styles=json.loads((root/'plugins/buildings/textures/district-art.json').read_text())['profiles']
weights={p['id']:p.get('villaFamilies') for p in styles}
def family(seed,art):
 c=(seed^0x7d62a1)&0xffffffff;c=((c^(c>>16))*0x7feb352d)&0xffffffff;c=((c^(c>>15))*0x846ca68b)&0xffffffff;c^=c>>16
 w=weights.get(art)
 if not w:return c%3
 n=(c*100)>>32;return 0 if n<w['mediterranean'] else 1 if n<w['mediterranean']+w['traditional'] else 2
_,_,rows=reader['read_plan'](map_dir/'buildings.plan')
nav=json.loads((map_dir/'routes.json').read_text())['navigation']['edges'];names={q['name'] for q in definition['roads']}
roads=[r for r in nav if r['name'] in names];lines=geo.STRtree([geo.LineString([p[:2] for p in r['points']]) for r in roads])
shapes=geo.STRtree([geo.union_all([geo.Polygon(r) for r in row[4]['rings']]) for row in rows]);choices={}
# Four seeds match the earlier city atlas. Add actual Mediterranean and brick
# homes on each floor count; this makes family claims visually falsifiable.
prior={184250322:'Beverley Ridge',2119747868:'Ocean Heights',1175192885:'North Vista',1717814025:'Ridge Mews'}
for idx,(seed,use,floors,art,meta,_) in enumerate(rows):
 if use!=9 or not meta['fronts']:continue
 fam=family(seed,art);height=meta['top']-meta['street'];centroid=shapes.geometries[idx].centroid
 best=None
 for a,b,_,_ in meta['fronts']:
  a,b=np.asarray(a),np.asarray(b);width=np.linalg.norm(b-a)
  if width<4.:continue
  direction=(b-a)/width;normal=np.array([direction[1],-direction[0]]);mid=(a+b)*.5
  desired=max(10.,min(24.,width*.85))
  for k in lines.query(geo.Point(mid),predicate='dwithin',distance=53.):
   r=roads[k];line=lines.geometries[k];d0=line.project(geo.Point(mid))
   for shift in (-14.,-10.,-6.,0.,6.,10.,14.):
    distance=max(0.,min(line.length,d0+shift));eye=np.asarray(line.interpolate(distance).coords[0]);v=eye-mid;dist=np.linalg.norm(v)
    if not 8.<=dist<=53. or v@normal<.64*dist:continue
    if shapes.query(geo.Point(eye),predicate='dwithin',distance=.65).size:continue
    if shapes.query(geo.LineString([eye,mid+normal*.4]),predicate='intersects').size:continue
    points=np.asarray(r['points']);cum=np.r_[0,np.cumsum(np.linalg.norm(np.diff(points[:,:2],axis=0),axis=1))]
    ground=float(np.interp(distance,cum,points[:,2]));eye_y=ground+2.0
    if abs(ground-meta['street'])>4.5:continue
    angle=math.acos(min(1.,max(-1.,float(v@normal/dist))))
    center_y=meta['street']+max(1.6,height*.40)
    score=min(width,25)*.35-abs(dist-desired)*.5-abs(angle-.37)*10
    data=dict(seed=seed,family=('Mediterranean','Traditional','Modern')[fam],floors=floors,name=by_id.get(art,'ridge'),road=r['name'],width=round(float(width),3),street=[*map(float,(eye[0],eye_y,eye[1],mid[0],center_y,mid[1]))],survey=[*map(float,(eye[0],max(eye_y+3.1,meta['street']+height*.8+2.2),eye[1],centroid.x,meta['street']+height*.55,centroid.y))])
    if best is None or score>best[0]:best=score,data
 if best:
  for key in [(fam,floors),seed] if seed in prior else [(fam,floors)]:
   if key not in choices or best[0]>choices[key][0]:choices[key]=best
selected=[];seen=set()
for key in list(prior)+[(family,floors) for family in range(3) for floors in (1,2)]:
 if key not in choices:raise ValueError(f'No clear camera for {key}')
 row=choices[key][1]
 if row['seed'] in seen:continue
 # Existing matched Modern/Traditional seeds supersede redundant same-group picks.
 if isinstance(key,tuple) and any((('Mediterranean','Traditional','Modern').index(r['family']),r['floors'])==key for r in selected):continue
 selected.append(row);seen.add(row['seed'])
result=[]
for row in selected:
 for view in ('street','survey'):
  result.append({k:v for k,v in row.items() if k not in ('street','survey')}|{'view':view,'camera':[round(x,4) for x in row[view]]})
# Previously native-reviewed actual four carport approach positions. Reuse
# these locked physical street/driveway cameras, each attached to the adjacent
# real authored villa, for a close roof-support and soffit comparison.
carport_views=[
 (971959282,626557749,'Beverly Ridge',[-459.138,13.297,-622.252,-452.302,12.780,-612.296]),
 (1574116427,104631831,'Willow Gardens',[31.661,11.821,-514.226,34.718,10.973,-502.543]),
 (1088029955,139806631,'Ocean Heights',[657.076,1.800,-285.469,667.976,1.550,-280.269]),
 (380900143,1717814025,'Ridge Mews',[-571.631,14.455,-686.803,-559.688,14.352,-688.597]),
]
by_seed={q[0]:q for q in rows}
for shelter,seed,label,camera in carport_views:
    _,use,floors,art,_,_=by_seed[seed];assert use==9 and by_seed[shelter][1]==2
    result.append(dict(name=label,seed=seed,carportSeed=shelter,family=('Mediterranean','Traditional','Modern')[family(seed,art)],floors=floors,view='carport',camera=camera))
out.write_text(json.dumps(result,indent=2)+'\n')
for r in result:print(r['name'],r['seed'],r['family'],r['floors'],r['view'],r['camera'])
