"""Compare the map to its geometric rectangular clipping contract, using native pixels.
Reference uses TWO independent SpriteKit renders: every chart/route/marker without
a crop, and the same map chrome without chart. No validation disabled at any point.
"""
from pathlib import Path
import numpy as np,json
from PIL import Image
root=Path('results')
def read(p):return np.array(Image.open(p).convert('RGB')).astype(np.int16)
def stats(a,b,m):
 d=np.abs(a[m]-b[m]);return dict(n=int(m.sum()),max=int(d.max()),p99=float(np.percentile(d,99)),MAE=float(np.mean(d)),over4=int(np.sum(d.max(1)>4)))
summary={}
frames=sorted((root/'stock-flat').glob('city-map*.png'))
assert len(frames)>=4
for f in frames:
 refAll=read(root/'reference-unclipped'/f.name);refChrome=read(root/'reference-chrome'/f.name);actual=read(f)
 x,y,w,h,vw,vh=json.loads(f.with_suffix('.pane.json').read_text());ph,pw=actual.shape[:2];s=pw/vw;t=ph/vh
 l,r,b,top=x*s,(x+w)*s,ph-y*t,ph-(y+h)*t
 YY,XX=np.indices((ph,pw));X,Y=XX+.5,YY+.5;inside=(X>=l)&(X<r)&(Y>=top)&(Y<b)
 edge=(((abs(X-l)<=1.05)|(abs(X-r)<=1.05))&(Y>=top-1)&(Y<=b+1))|(((abs(Y-top)<=1.05)|(abs(Y-b)<=1.05))&(X>=l-1)&(X<=r+1))
 predicted=np.where(inside[:,:,None],refAll,refChrome)
 body=inside&~edge;surround=~inside&~edge
 a=stats(predicted,actual,body);b0=stats(predicted,actual,surround);e=stats(predicted,actual,edge)
 visibleChart=int(((np.abs(refAll-refChrome).max(2)>10)&body).sum())
 actuallyClipped=int(((np.abs(refAll-refChrome).max(2)>10)&surround).sum())
 summary[f.stem]=dict(map=a,surround=b0,boundary=e,w=w,h=h,visibleChart=visibleChart,removedOutside=actuallyClipped)
 print('GEO',f.stem,summary[f.stem],flush=True)
 assert visibleChart>2000
 # Fractional-edge pixels are reported separately, not silently excluded.
 assert a['MAE']<.35 and b0['MAE']<.35 and a['p99']<=2 and b0['p99']<=2 and e['MAE']<8,(f.stem,a,b0,e)
assert any(x['removedOutside']>5000 for x in summary.values()),'no zoomed route exercises the clip'
(root/'evidence/map-rectangle-reference.json').write_text(json.dumps(summary,indent=2))
