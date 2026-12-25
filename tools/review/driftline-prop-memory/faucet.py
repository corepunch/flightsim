from pathlib import Path
import numpy as np,itertools,json,shutil,hashlib,statistics
from PIL import Image
T=Path('results');trials=sorted(T.glob('f*-diagnosis'));assert len(trials)==6
frames=sorted(x.name for x in trials[0].iterdir()if x.is_dir());assert len(frames)==18
for t in trials:
 assert sorted(x.name for x in t.iterdir()if x.is_dir())==frames
 p=T/t.name.removesuffix('-diagnosis');assert len(list(p.glob('*.png')))==29
 assert sum(l.startswith('PASS ')for l in (T/(p.name+'.log')).read_text().splitlines())==52
def read(p):
 with Image.open(p)as i:return np.asarray(i.convert('RGBA')).copy()
def pm(a,b):
 v=np.max(np.abs(a.astype(np.int16)-b.astype(np.int16)),axis=-1)
 return {'different':int(np.count_nonzero(v)),'over8':int((v>8).sum()),'max':int(v.max()),'meanPerPixel':float(v.mean())}
def hi(rows):return {k:max(v[k]for v in rows)for k in rows[0]}
out={};tbudget={};files=T/'proof';files.mkdir(exist_ok=True)
for f in frames:
 a=np.stack([read(t/f/'stock.png')for t in trials]);b=np.stack([read(t/f/'canonical.png')for t in trials]);c=np.stack([read(t/f/'restored.png')for t in trials])
 assert np.all(np.ptp(a[:,:,:,:,:3],axis=(1,2,3))>=10)
 reports=[json.loads((t/f/'order.json').read_text())for t in trials];assert all(x['matchedBeforeAfterRestore']and x['positiveRays']and x['eligible'] for x in reports)
 inAA=hi([pm(x,y)for x,y in itertools.combinations(a,2)]);inBB=hi([pm(x,y)for x,y in itertools.combinations(b,2)])
 paired=[pm(x,y)for x,y in zip(a,b)];pairedRestore=[pm(x,y)for x,y in zip(a,c)]
 # Test *entire RGBA tuples* against every observed stock realization at the exact
 # same coordinate. Also quantify, not hide, points whose nearest stock is distant.
 nearest=np.zeros(a.shape[1:3],np.int16)
 for cand in b:
  minerr=np.full(nearest.shape,255,np.int16)
  for stock in a:np.minimum(minerr,np.abs(stock.astype(np.int16)-cand.astype(np.int16)).max(2),out=minerr)
  np.maximum(nearest,minerr,out=nearest)
 worst=int(np.argmax([v['max']for v in paired]));e=nearest.max();where=np.argwhere(nearest>8)[:12,::-1].tolist()
 z={'stockAA':inAA,'canonicalBB':inBB,'pairedStockCanonical':hi(paired),'pairedStockRestored':hi(pairedRestore),'canonicalVsNearestObservedStock':{'different':int((nearest>0).sum()),'over8':int((nearest>8).sum()),'max':int(e),'firstXYover8':where},'picks':{'rays':reports[0]['positiveRays'],'allHits':reports[0]['allHits'],'countsByRun':[[x['positiveRays'],x['allHits']]for x in reports]},'eligible':len(reports[0]['eligible']),'preserved':reports[0]['unmodifiedNodes']}
 if 'isolated4xRenderTimingsMs'in reports[0]:
  rows=[{k:[float(np.median(np.asarray(v)[:,i])) for i in range(2)]for k,v in x['isolated4xRenderTimingsMs'].items()}for x in reports];z['timingMS']={'perRun':rows,'median':{k:[float(np.median([r[k][i]for r in rows]))for i in range(2)]for k in ('stock','canonical')}}
 if inBB['max'] or e>8 or f in ('freeport-wall-wayfinding','receiving-game','clinical-entry'):
  for n in ('stock','canonical','restored'):shutil.copy2(trials[worst]/f/(n+'.png'),files/(f+'-'+n+'.png'))
 out[f]=z;print(f,json.dumps(z,separators=(',',':')),flush=True)
(T/'broad-order.json').write_text(json.dumps(out,indent=1))
# This experiment must preserve original states. Cross-mode differences are reported
# explicitly and never converted to an automatic production approval.
assert all(z['pairedStockRestored']['max']==0 for z in out.values()),'native original did not restore exactly'
