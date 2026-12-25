"""Independent A/A, B/B and A/B of all ordinary signed native review frames.
A deterministic pixel shift cannot hide behind an average: per pixel/channel,
the observed value intervals from three baseline and three bounded runs must
intersect. Original native geometry, route, UV, baked lighting, occupancy,
cargo and black-matte/emissive positives remain unmodified. RGBA includes alpha.
"""
from pathlib import Path
import numpy as np,itertools,json,hashlib,re
from PIL import Image
T=Path('results');groups={k:[f'{k}{i}' for i in range(3)] for k in ('control','bounded')}
sides=sum(groups.values(),[])
def log(side):return (T/(side+'.log')).read_text().splitlines()
def receipt(side):
 rows={};flags=[]
 for l in log(side):
  if l.startswith('PASS '):flags.append(l)
  if l.startswith('PROP_MEMORY '):
   seg=l.split();assert len(seg)==12
   _,name,room,x,y,z,n,*nums=seg;assert name not in rows
   rows[name]={'room':room,'pos':[float(x),float(y),float(z)],'crew':int(n),**dict(zip(('physical','malloc_live','malloc_count','malloc_reserved','metal'),map(int,nums)))}
 assert len(rows)>=15 and any('physical Freeport steward:' in f for f in flags) and any('physical Helix medical duty:' in f for f in flags) and any('independent OBJ baker' in f for f in flags)
 return rows,flags
rows={};flags=None;names=None
for side in sides:
 rows[side],f=receipt(side)
 if flags is None:flags=f
 assert f==flags,('native contracts differ',side)
 p={x.name for x in (T/side).glob('*.png')}
 if names is None:names=p
 assert p==names and set(rows[side])<=p
 assert list(rows[side])==list(rows[sides[0]])
 for k in rows[side]:
  for key in ('room','pos','crew'):assert rows[side][k][key]==rows[sides[0]][k][key]
assert len(names)>=29
def read(side,n):
 with Image.open(T/side/n) as im:return np.asarray(im.convert('RGBA')).copy()
def pm(a,b):
 d=np.max(np.abs(a.astype(np.int16)-b.astype(np.int16)),axis=2)
 return [int(np.count_nonzero(d)),int(np.sum(d)),int(d.max())]
gates=[];per={};digest={}
for name in sorted(names):
 imgs={s:read(s,name)for s in sides};ref=imgs[sides[0]]
 assert all(i.shape==ref.shape for i in imgs.values()) and ref.shape[0]>=100 and ref.shape[1]>=100
 for side,img in imgs.items():
  if name=='static-prop-matte-black.png':
   assert np.all(img[:,:,:3]==0) and np.all(img[:,:,3]==255),(side,'authored nonemissive black control')
  else:assert np.ptp(img[:,:,:3])>=10,(side,name,'blank positive')
 # Independent archived inputs and published real runtime matched in all native tests.
 a=np.stack([imgs[s] for s in groups['control']]);b=np.stack([imgs[s] for s in groups['bounded']])
 outside=np.any((a.max(0)<b.min(0))|(b.max(0)<a.min(0)),axis=2);outside_count=int(outside.sum())
 withinA=[pm(imgs[x],imgs[y]) for x,y in itertools.combinations(groups['control'],2)]
 withinB=[pm(imgs[x],imgs[y]) for x,y in itertools.combinations(groups['bounded'],2)]
 across=[pm(imgs[x],imgs[y]) for x,y in itertools.product(groups['control'],groups['bounded'])]
 median=pm(np.median(a,axis=0).astype('uint8'),np.median(b,axis=0).astype('uint8'))
 consistentA=int(np.any(a.max(0)!=a.min(0),axis=2).sum());consistentB=int(np.any(b.max(0)!=b.min(0),axis=2).sum())
 per[name]={'size':list(ref.shape[:2]),'source_repeat_pairs_count_sum_max':withinA,'bounded_repeat_pairs_count_sum_max':withinB,'cross_pairs_count_sum_max':across,'cross_nonoverlap_positions':np.argwhere(outside).tolist()[:50],'cross_nonoverlap_count':outside_count,'median_count_sum_max':median,'varying_inside_source':consistentA,'varying_inside_bounded':consistentB}
 digest[name]={s:hashlib.sha256(img.tobytes()).hexdigest() for s,img in imgs.items()}
 if outside_count:gates.append([name,'persistent pixel discrepancy',outside_count])
 # Never accept a large outlier just because it's within run-to-run variance. This floor
 # is specified independently of A/A results, and relates to the 35 sparse first-pair values.
 if any(d[2]>8 or d[1]/(ref.shape[0]*ref.shape[1])>.0005 or d[0]/(ref.shape[0]*ref.shape[1])>.0001 for d in withinA+withinB+across):
  gates.append([name,'strict tiny native raster guard exceeded',max(withinA+withinB+across)])
def vm(side):
 m=re.search(r'^\s*([0-9]+)\s+peak memory footprint',(T/(side+'.time')).read_text(),re.M);assert m,side;return int(m[1])
peaks={side:{'whole_process_physical':vm(side),**{k:max(v[k]for v in rows[side].values())for k in ('physical','malloc_live','malloc_count','malloc_reserved','metal')}}for side in sides}
for k in ('whole_process_physical','physical','malloc_live','malloc_count','metal'):
 assert max(peaks[s][k]for s in groups['bounded'])<min(peaks[s][k]for s in groups['control']),('no repeatable reduction',k)
report={'scope':'real signed PropWitness only; six cold test processes, all genuine native captures, no production gameplay or asset changes','contracts_per_run':len(flags),'captures_per_run':len(names),'phase_receipts':rows,'peaks':peaks,'per_capture_repeat_statistics':per,'decoded_rgba_digests':digest,'gates':gates}
(T/'repeat-comparison.json').write_text(json.dumps(report,indent=2))
print('WHOLE PROCESS',[(s,peaks[s])for s in sides])
print('RANGES',len(names),'nonoverlap',sum(v['cross_nonoverlap_count'] for v in per.values()),'native tests',len(flags),'gates',gates)
assert not gates,gates
