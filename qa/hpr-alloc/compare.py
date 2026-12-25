import json,pathlib,statistics,sys
root=pathlib.Path(sys.argv[1])
rows={}
def abc(x): return x.get('families',{})
def by(x,k):return abc(x).get(k,[0,0,0])
for mode in ('source','packed'):
 for run in range(3):
  d=root/(mode+str(run))
  before=json.loads((d/'before.json').read_text());mount=json.loads((d/'mounted.json').read_text())
  own={k:[a-b for a,b in zip(by(mount,k),by(before,k))] for k in ('prop:explicit-source','scenekit:vertex-source','scenekit:index','other')}
  rows[f'{mode}{run}']={'families':own,'vertexAllocB':sum(own[k][2] for k in ('prop:explicit-source','scenekit:vertex-source')),'deviceDeltaB':mount['deviceAllocated']-before['deviceAllocated']}
  print(mode,run,rows[f'{mode}{run}'])
s=[rows['source'+str(k)]['vertexAllocB'] for k in range(3)];p=[rows['packed'+str(k)]['vertexAllocB'] for k in range(3)]
assert all(x>0 for x in s+p) and all(rows['packed'+str(k)]['families']['prop:explicit-source'][0]==72 for k in range(3))
print('RESULT measured vertex Metal allocations, source',s,'packed',p,'median difference (bytes)',statistics.median(s)-statistics.median(p))
# An unfavorable real result must come back as evidence, not silently pass.
(root/'summary.json').write_text(json.dumps(rows,sort_keys=True,indent=2))
if statistics.median(p)>=statistics.median(s):sys.exit('held: no measured source-buffer allocation reduction')
