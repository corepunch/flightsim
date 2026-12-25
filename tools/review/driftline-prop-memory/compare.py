"""Compare exact simulation witnesses, raster output and prober samples from separate processes."""
from pathlib import Path
import json,re,hashlib
import numpy as np
from PIL import Image
T=Path('results')
def records(side):
 result={};flags=[]
 for line in (T/(side+'.log')).read_text().splitlines():
  if line.startswith('PASS '):flags.append(line)
  if line.startswith('PROP_MEMORY '):
   seg=line.split();assert len(seg)==12,seg
   _,file,station,x,y,z,n,*nums=seg
   assert file not in result, file
   result[file]={'station':station,'position':[float(x),float(y),float(z)],'crew':int(n),**dict(zip(('physical','malloc_live','malloc_blocks','malloc_reserved','metal'),map(int,nums)))}
 assert len(result)>=15 and any('physical Freeport steward:' in f for f in flags) and any('physical Helix medical duty:' in f for f in flags), (result.keys(),flags[-12:])
 assert all(any(name in f for f in flags) for name in ('helix','freeport')), flags
 return result,flags
a,af=records('control');b,bf=records('bounded')
assert list(a)==list(b) and af==bf, (set(af)^set(bf),a.keys(),b.keys())
def decoded(p):
 with Image.open(p) as im:return np.asarray(im.convert('RGBA')).copy()
aa={p.name for p in (T/'control').glob('*.png')};bb={p.name for p in (T/'bounded').glob('*.png')}
assert aa==bb and set(a)<=aa,(aa^bb,set(a)-aa)
pairs={};rows=[]
for name in sorted(aa):
 u=decoded(T/'control'/name);v=decoded(T/'bounded'/name);assert u.shape==v.shape
 assert np.ptp(u[:,:,:3])>=10 and u.shape[0]>=100 and u.shape[1]>=100,name
 dark=np.max(np.abs(u.astype('int16')-v.astype('int16')),axis=2)
 pairs[name]={'size':list(u.shape[:2]),'exact':bool(np.array_equal(u,v)),'max':int(dark.max()),'mean':float(dark.mean()),'pixels_different':int(np.count_nonzero(dark)),'A':hashlib.sha256(u.tobytes()).hexdigest(),'B':hashlib.sha256(v.tobytes()).hexdigest()}
for n in a:
 x,y=a[n],b[n];assert (x['station'],x['position'],x['crew'])==(y['station'],y['position'],y['crew']),n
 rows.append({'capture':n,'control':x,'bounded':y})
def peak(k,d):return max(v[k] for v in d.values())
fmt=lambda side,rexp:re.search(rexp,(T/(side+'.time')).read_text(),re.M)
def nativepeak(side):
 m=fmt(side,r'^\s*([0-9]+)\s+peak memory footprint');return int(m[1]) if m else None
report={'phase_definition':'Sampled immediately after each original FramePitch on the real DWorld input route; task physical footprint, malloc actual in-use, MTLDevice allocated bytes, not additive. process_wall_peak is time -l independent process-wide peak if available.','review_only':True,'public_fixtures_only':True,'kept_all_pass_lines':len(af),'capture_pairs':pairs,'phase_rows':rows,'highest_matched_samples':{k:[peak(k,a),peak(k,b)] for k in ('physical','malloc_live','malloc_blocks','malloc_reserved','metal')},'process_wall_peak':[nativepeak('control'),nativepeak('bounded')]}
(T/'comparison.json').write_text(json.dumps(report,indent=2))
print('MATCHED SAMPLES',report['highest_matched_samples'],'PEAK',report['process_wall_peak'])
print('REAL DRAWN PAIRS',len(pairs),'exact',sum(p['exact'] for p in pairs.values()),'worst',max((p['mean'],k) for k,p in pairs.items()))
assert all(p['exact'] for p in pairs.values()),'Matched PNGs are not byte-identical after decode; separate render nondeterminism from resource lifecycle before shipping.'
assert peak('physical',b)<peak('physical',a) and peak('malloc_live',b)<peak('malloc_live',a), 'No measured reduction on the real matched review.'
