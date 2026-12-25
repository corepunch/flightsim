import re,sys,json,statistics as st
from pathlib import Path
p=Path(sys.argv[1]);q={}
def fields(line):return dict(re.findall(r'([\w-]+)=([^\s]+)',line))
def match(t,start):return [fields(l) for l in t.splitlines() if l.startswith(start)]
for arm in ('old','new'):
 m=(p/(arm+'-audit.log')).read_text();q[arm]={}
 q[arm]['meshes']=[*match(m,'all real terrain'),*match(m,'dense actual owner')]
 assert len(q[arm]['meshes'])==2
 q[arm]['picks']=match(m,'native_picks')[0]
 assert int(q[arm]['picks']['positive'])>20
 q[arm]['roads']={}
 for mode in ('drive','teleport'):
  for i in range(3):
   text=(p/f'{arm}-{i}-{mode}.log').read_text();assert 'PASS all real demand windows/collision' in text
   q[arm]['roads'][f'{mode}{i}']={'collision':match(text,'PASS all')[0]['digest'],'ready':match(text,'index_ready'),'scene':match(text,'state='),'memory':[fields(l) | {'phase':l.split()[0]} for l in text.splitlines() if 'live-malloc=' in l],'cross':match(text,'cell-crossing'),'road':match(text,'normal-road')}
for old,new in zip(q['old']['meshes'],q['new']['meshes']):
 for k in ('meshes','groups','vertices','triangles','semantic-digest'):assert old[k]==new[k],(k,old,new)
 assert int(new['raw-index'])==int(new['SCN-index']) and int(new['raw-index'])<int(old['raw-index'])
assert q['old']['picks']==q['new']['picks']
for mode in ('drive','teleport'):
 a=[q['old']['roads'][f'{mode}{i}'] for i in range(3)];b=[q['new']['roads'][f'{mode}{i}'] for i in range(3)]
 assert len({x['collision'] for x in a+b})==1
 for step in range(len(a[0]['ready'])):
  ready=[x['ready'][step] for x in a+b];scenes=[x['scene'][step] for x in a+b]
  for k in ('phase','jobs','done','meshes','groups','indices'):assert len({r[k]for r in ready})==1,(mode,step,k,ready)
  for k in ('state','base','detail','nodes','distinctGeometry'):assert len({s[k]for s in scenes})==1,(mode,k,scenes)
  if len({s['digest'] for s in scenes[:3]})==1:assert len({s['digest']for s in scenes})==1,(mode,'native tree digest')
  if int(ready[0]['indices']):assert int(ready[-1]['stored'])<int(ready[0]['stored']),(mode,ready)
  print(mode,ready[0]['phase'],'ready-owned index bytes',ready[0]['stored'],'->',ready[-1]['stored'])
 for metric in ('live-malloc','footprint','live-blocks'):
  v=[st.median(int(x['memory'][-1][metric])for x in arm) for arm in (a,b)]
  print(mode,metric,*v)
 if mode=='drive':
  for k in ('cross','road'):
   v=[st.median(float(x[k][0]['p95_ms']) for x in arm) for arm in (a,b)]
   print(mode,k,'p95',*v);assert v[1]<=v[0]*1.12+.05,(k,v)
print('strict native picks',q['new']['picks'],'semantic ledgers',q['new']['meshes']);(p/'indices.json').write_text(json.dumps(q,indent=2))
