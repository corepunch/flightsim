"""The fitted separate receiving desk must never occlude its BSP practical."""
from pathlib import Path
import argparse,json,unittest
import numpy as np
from check_compiled_stations import Bsp
G=Path(__file__).resolve().parents[1]
def check(bsp_path):
 b=Bsp(bsp_path)
 sidecar=json.loads((G/'maps/drift.json').read_text())
 rows=[r for r in sidecar['props'] if r.get('mount')=='receiving-console-skin']
 assert len(rows)==1 and rows[0]['mesh']=='ReceivingDeskControls'
 p=np.asarray(rows[0]['pos'])
 assert np.allclose(p,(-14.855,0,52.94)) and rows[0]['yaw']==0
 # Actual solid base and actual sloped top as they ship, not editable brushes.
 samples=[((-14.855,.6,52.87),(-14.855,.6,52.77)),((-14.10,.6,52.56),(-14.25,.6,52.56)),((-15.61,.6,52.56),(-15.46,.6,52.56))]
 for x in (-15.10,-14.5):
  q=np.array([x,1.13,52.94])+np.array([0,.829,-.559])*.18;n=np.array([0,.559,.829])
  samples.append((q+n*.06,q-n*.05))
 for a,c in samples:
  assert .32<b.sweep(a,c,(.001,.001,.001))<.64,(a,c,'missing physical support')
 # The existing amber practical is real brush/lightmap, and the newly fitted
 # mesh's entire triangle bounds must stay out of its luminous aperture.
 vertices=[];faces=[]
 for line in (G/'models/props/ReceivingDeskControls.obj').read_text().splitlines():
  a=line.split()
  if not a:continue
  if a[0]=='v':vertices.append(tuple(map(float,a[1:4])))
  elif a[0]=='f':faces.append([int(n.split('/')[0])-1 for n in a[1:]])
 v=np.asarray(vertices)+p;f=v[np.asarray(faces)]
 lo=np.array([-15.30,1.415,52.74]);hi=np.array([-14.42,1.515,52.80])
 overlap=np.all(f.max(axis=1)>=lo,axis=1)&np.all(f.min(axis=1)<=hi,axis=1)
 assert not overlap.any(),('covered original practical',int(overlap.sum()))
 # The fitted skins add at most 5.5cm at the side of the solid host; only
 # instrument controls on the top may project beyond the existing desk face.
 assert v[:,0].min()>-15.65 and v[:,0].max()<-14.06
 assert v[:,1].min()>=-.003
 print('PASS 5 actual compiled support sweeps; no mesh triangle intersects the existing amber emitter envelope')
if __name__=='__main__':
 parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--bsp',type=Path,default=G/'maps/drift.bsp');check(parser.parse_args().bsp)
