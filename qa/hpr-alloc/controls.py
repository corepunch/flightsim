"""Controlled fixed decoder and genuine source-geometry hit-test evidence."""
import json,sys,math,pathlib
from collections import Counter
r=pathlib.Path(sys.argv[1])
for k in ('source0','packed0','source-translate','packed-common'):
 d=r/k; mount=json.loads((d/'mounted.json').read_text());before=json.loads((d/'before.json').read_text());print(k,'actual Metal delta',mount['deviceAllocated']-before['deviceAllocated'])
 for s,v in mount['creationSites'].items():
  if 'renderResourceForMaterial:' in s: print(' MATERIAL',s.split(' | ')[0],v)
def pixels(a,b):
 x=(r/a/'frame.bgra').read_bytes();y=(r/b/'frame.bgra').read_bytes();assert len(x)==len(y)==960*720*4
 h=Counter(abs(i-j) for i,j in zip(x,y));print(' CHANNEL DELTAS',a,b,sorted(h.items()),'RMSE',sum(i*i*j for i,j in h.items())**.5/len(x)**.5);return h
a=pixels('source0','source-translate');b=pixels('packed0','packed-common')
a=json.loads((r/'source0/picks.json').read_text());b=json.loads((r/'packed0/picks.json').read_text())
assert len(a)==len(b)==72 and a.keys()==b.keys()
total=source=paired=lost=gained=identity=0;worst=0;examples=[]
for name,rows in a.items():
 assert len(rows)==len(b[name])
 for j,(s,p) in enumerate(zip(rows,b[name])):
  total+=1;source+=s is not None
  if s is None: gained+=p is not None;continue
  if p is None: lost+=1;examples.append((name,j,'lost'));continue
  paired+=1;identity+=s[:2]!=p[:2];worst=max(worst,math.dist(s[2:5],p[2:5]))
print('NATIVE HITS: total,source,paired,lost,gained,changed identities,max metres',total,source,paired,lost,gained,identity,worst,'first examples',examples[:8])
assert total==455 and source>=400, 'baseline rays must hit real original triangles'
assert lost==0 and gained==0 and identity==0 and worst<=.0006,'packed source changed genuine SceneKit triangle queries'
