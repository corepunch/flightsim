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
assert all(rows['packed'+str(k)]['families']['prop:explicit-source'][0]==72 for k in range(3))
sd=[rows['source'+str(k)]['deviceDeltaB'] for k in range(3)];pd=[rows['packed'+str(k)]['deviceDeltaB'] for k in range(3)]
print('Measured whole materialized fixture device deltas (all resident Metal resources, not just vertices):',sd,pd,'median difference',statistics.median(sd)-statistics.median(pd))
print('Attributed non-heap vertex allocations only; bytes not identified remain other, never inferred:',s,p)
(root/'summary.json').write_text(json.dumps(rows,sort_keys=True,indent=2))
if not all(s): print('HOLD exact before/after vertex-only: original vertex allocations not positively identified')
