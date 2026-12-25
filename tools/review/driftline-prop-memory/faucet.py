from pathlib import Path
import numpy as np,json,itertools
from PIL import Image
T=Path('results');trials=sorted(T.glob('f*-diagnosis'));assert len(trials)==12
coords=[(238,305),(241,304),(221,308),(221,309),(240,304)]
out={};sets={}
def diff(a,b):
 v=np.max(np.abs(a.astype(np.int16)-b.astype(np.int16)),axis=-1);return [int(np.count_nonzero(v)),int(v.sum()),int(v.max())]
for category in ('real','unmodified-repeat','isolated-real-material','isolated-matte','original-1x-diagnostic','dynamic-shadows-off-diagnostic','dynamic-shadows-restored','opaque-wash-first-diagnostic','opaque-wash-last-diagnostic','without-wash','restored'):
 bits=[np.asarray(Image.open(p/(category+'.png')).convert('RGBA'))for p in trials]
 rows=[{str((x,y)):b[y,x].tolist() for x,y in coords}for b in bits];sets[category]=rows
 pairs=[diff(a,b) for a,b in itertools.combinations(bits,2)]
 out[category]={'pairHighWater':[max(v[i] for v in pairs)for i in range(3)],'xyPerTrial':rows}
 # All varying pixels, not just a few recalled positions, are preserved. No
 # acceptance threshold is changed and no diagnostic image substitutes for the real one.
 hi=np.max(np.stack(bits).astype(np.int16),axis=0);lo=np.min(np.stack(bits).astype(np.int16),axis=0)
 spread=(hi-lo).max(2);ys,xs=np.where(spread>0)
 out[category]['allDifferences']=[[int(x),int(y),int(spread[y,x]),sorted({tuple(map(int,b[y,x]))for b in bits})]for y,x in zip(ys,xs)]
 print(category,out[category]['pairHighWater'],flush=True)
 if category in('real','restored','without-wash'):
  assert all(np.ptp(x[:,:,:3])>=10 for x in bits),category
 else:assert all(np.count_nonzero(np.any(x[:,:,:3]>0,axis=2))>100 for x in bits),category
ori=[json.loads((x/'owner.json').read_text())for x in trials]
for key in('kit','allWorld','lights','camera','near','far','hdr','autoZ','effectiveShadowLights','jitters'):print(key,'unique',len({json.dumps(x[key])for x in ori}))
out['trials']=[p.name for p in trials];out['restorePairs']=[]
for p in trials:
 a=np.asarray(Image.open(p/'real.png').convert('RGBA'));b=np.asarray(Image.open(p/'restored.png').convert('RGBA'));out['restorePairs'].append(diff(a,b))
for p in trials:
 f=p.parent/p.name.removesuffix('-diagnosis');log=(p.parent/(f.name+'.log')).read_text();assert len(list(f.glob('*.png')))==29 and sum(l.startswith('PASS ')for l in log.splitlines())==52
(T/'faucet-trials.json').write_text(json.dumps(out,indent=2));print('restores',out['restorePairs'],flush=True)

# At the complete original's legitimately differing positions, record both geometry
# order counterfactuals and shadow state in that SAME independent trial.
v=out['real']['allDifferences'];selected=[(x,y)for x,y,s,colors in v if s>2]
attrs=['real','unmodified-repeat','isolated-real-material','original-1x-diagnostic','dynamic-shadows-off-diagnostic','dynamic-shadows-restored','opaque-wash-first-diagnostic','opaque-wash-last-diagnostic','without-wash','restored']
out['cohorts']={}
for p in trials:
 row={}
 for attr in attrs:
  pix=np.array(Image.open(p/(attr+'.png')).convert('RGB'))
  row[attr]=[pix[y,x].tolist() for x,y in selected]
 out['cohorts'][p.name]=row
out['cohortXY']=selected
(T/'faucet-trials.json').write_text(json.dumps(out,indent=2))
