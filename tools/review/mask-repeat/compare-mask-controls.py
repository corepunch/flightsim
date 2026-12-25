from pathlib import Path
import numpy as np,json
r=Path('results');rows=[]
def diff(a,b):
 x=np.fromfile(a,dtype='uint8').astype('int16').reshape(-1,4)[:,:3]
 y=np.fromfile(b,dtype='uint8').astype('int16').reshape(-1,4)[:,:3];d=abs(x-y);return [int(np.count_nonzero(d.max(1))),int(np.count_nonzero(d)),int(d.max()),int(np.square(d.astype('int64')).sum())]
for h in (12,23):
 for route in ['boardwalk','working-road','return']:
  ps=[r/f'{p}-{h}'/(route+'.rgba')for p in ['control','control-repeat','candidate','candidate-repeat']]
  entry={'view':route,'hour':h,'A-A':diff(ps[0],ps[1]),'B-B':diff(ps[2],ps[3]),'A-B':diff(ps[0],ps[2]),'A2-B2':diff(ps[1],ps[3])}
  rows.append(entry);print('REPEAT',entry)
for h in (12,23):
 folder=r/f'swap-{h}';positive=0;night_effect=0
 for a in sorted(folder.glob('*-swap0.rgba')):
  v=[diff(a,a.with_name(a.name.replace('swap0',f'swap{i}'))) for i in [1,2,3,5]]
  print('SAME_FROZEN_FRAME',h,a.stem,*v);rows.append({'frozen':a.stem,'hour':h,'unchanged,cloned,restored':v})
  assert not any(sum(x)for x in v), 'same scene must be byte-exact, including swapping back'
  blank=diff(a,a.with_name(a.name.replace('swap0','swap4'))); print('ZERO_MASK_CONTROL',h,a.stem,blank); night_effect+=blank[0];positive+=1
 assert positive>=3
 if h==23: assert night_effect>=10, 'no verified visible effect from any real nighttime mask'
(r/'mask-frozen-and-repeat.json').write_text(json.dumps(rows,indent=2))
