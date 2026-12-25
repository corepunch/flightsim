from pathlib import Path
import numpy as np,json,itertools
from PIL import Image
T=Path('results');trials=sorted(T.glob('f*-diagnosis'));assert len(trials)==12
coords=[(238,305),(241,304),(221,308),(221,309),(240,304)]
out={};sets={}
def diff(a,b):
 v=np.max(np.abs(a.astype(np.int16)-b.astype(np.int16)),axis=-1);return [int(np.count_nonzero(v)),int(v.sum()),int(v.max())]
for category in ('real','isolated-real-material','isolated-matte','without-wash','restored'):
 bits=[np.asarray(Image.open(p/(category+'.png')).convert('RGBA'))for p in trials]
 rows=[{str((x,y)):b[y,x].tolist() for x,y in coords}for b in bits];sets[category]=rows
 pairs=[diff(a,b) for a,b in itertools.combinations(bits,2)]
 out[category]={'pairHighWater':[max(v[i] for v in pairs)for i in range(3)],'xyPerTrial':rows}
 print(category,out[category]['pairHighWater'],flush=True)
 if category in('real','restored','without-wash'):
  assert all(np.ptp(x[:,:,:3])>=10 for x in bits),category
 else:assert all(np.count_nonzero(np.any(x[:,:,:3]>0,axis=2))>100 for x in bits),category
ori=[json.loads((x/'owner.json').read_text())for x in trials]
for key in('kit','allWorld','lights','camera','near','far','hdr','autoZ'):print(key,'unique',len({json.dumps(x[key])for x in ori}))
out['trials']=[p.name for p in trials];out['restorePairs']=[]
for p in trials:
 a=np.asarray(Image.open(p/'real.png').convert('RGBA'));b=np.asarray(Image.open(p/'restored.png').convert('RGBA'));out['restorePairs'].append(diff(a,b))
for p in trials:
 f=p.parent/p.name.removesuffix('-diagnosis');log=(p.parent/(f.name+'.log')).read_text();assert len(list(f.glob('*.png')))==29 and sum(l.startswith('PASS ')for l in log.splitlines())==52
(T/'faucet-trials.json').write_text(json.dumps(out,indent=2));print('restores',out['restorePairs'],flush=True)
