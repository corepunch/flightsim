#!/usr/bin/env python3
"""Real one-storey buildings, same street and raised physical survey cameras."""
from pathlib import Path
from runpy import run_path
import json,sys,struct
import numpy as np
from shapely import Polygon,union_all
map_dir,recipe,out=map(Path,sys.argv[1:])
root=Path(__file__).resolve().parents[3]
parse=run_path(str(root/'plugins/city/tests/check-district-art.py'))
views=run_path(str(Path(__file__).with_name('district-facade-views.py')))['cameras'](map_dir,recipe)
_,_,plans=parse['read_plan'](map_dir/'buildings.plan')
by={r[0]:r for r in plans}
names=['West Gardens','Mill Courts','Beachfront','Glen Gardens','Willow Gardens','North Vista','Ash Extension','Briar Extension']
result=[]
for name in names:
 row=next(item for item in views if item['name']==name)
 seed,use,floors,art,meta,raw=by[row['seed']]
 assert floors==1 and use>=9
 _,n,_=struct.unpack_from('<BHB',raw,24) if raw[19]&32 else (0,0,0)
 rise=float(np.frombuffer(raw,dtype='<f4',count=n*9,offset=28).reshape(-1,3)[:,1].max()) if n else 0
 focus=union_all([Polygon(r) for r in meta['rings']]).centroid
 street=row['camera'][:3]+[row['camera'][3],round(meta['top']-.2,4),row['camera'][5]]
 raised=[street[0],round(max(street[1]+3.0,meta['street']+5.8),4),street[2],
         round(focus.x,4),round(meta['top']+rise*.36,4),round(focus.y,4)]
 # Both views genuinely use normal game scene assets. Raised views are
 # explicit inspection cameras, not pretended player-controlled screenshots.
 for suffix,cam in [('street',street),('survey',raised)]:
  result.append(dict(name=name,view=suffix,seed=seed,roofRise=rise,camera=cam))
out.write_text(json.dumps(result,indent=2)+'\n')
print('Actual one-floor native review camera pairs:',len(result))
