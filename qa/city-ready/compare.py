from pathlib import Path
import re,json,sys,statistics
root=Path(sys.argv[1])
def parse(r):
 d={}
 for k,v in re.findall(r'([\w.-]+)=([-\w./]+)',r):
  try:d[k]=int(v)
  except: 
   try:d[k]=float(v)
   except:d[k]=v
 return d
def p(x,q):return sorted(x)[int((len(x)-1)*q+.5)]
all={}
for arm in ('old','new'):
 all[arm]={}
 for i in range(3):
  for mode in ('drive','teleport'):
   s=(root/f'{arm}-{i}-{mode}.log').read_text();assert 'PASS all real demand windows/collision digest=' in s
   out={'phases':{},'collide':s.split('PASS all real demand windows/collision digest=')[-1].strip(),'adopt':[],'scene':{}}
   for line in s.splitlines():
    d=parse(line)
    if line.startswith('ready_payload '):out['phases'][d['phase']]=d
    elif line.startswith('adopt_ready '):out['adopt'].append(d['ns']/1e6)
    elif line.startswith('state='):out['scene'][d['state']]=d
    elif line.startswith('cell-crossing '):out['cross']=d
    elif line.startswith('road cell-changes='):out['prefetch']=d
    elif 'malloc-in-use' in line:out.setdefault('memory',{})[line.split()[0]]=d
   for d in out['phases'].values():
    assert d['jobs']==d['finished'] and d['nonempty']>0,(arm,mode,d)
    if arm=='new':assert d['encoded']>d['nonempty']/2 and d['held']<d['raw']*.80,(arm,mode,d)
    else:assert d['held']==d['raw'] and d['encoded']==0
   all[arm][i,mode]=out
base=all['old'];cand=all['new'];sig={v['collide'] for a in all.values() for v in a.values()};assert len(sig)==1
res={'all_cells':next(parse(l) for l in (root/'all-cells.log').read_text().splitlines() if l.startswith('all_cells ')),'phases':{},'perf':{}}
for mode in ('drive','teleport'):
 for phase in base[0,mode]['phases']:
  a=[base[i,mode]['phases'][phase] for i in range(3)];b=[cand[i,mode]['phases'][phase] for i in range(3)]
  for k in ('jobs','finished','nonempty','raw'):assert len({r[k] for r in a+b})==1,(mode,phase,k,a,b)
  for k in ('base','detail','nodes','distinctGeometry'):
   assert len({x[i,mode]['scene'][phase][k] for x in (base,cand) for i in range(3)})==1,(mode,phase,k)
  # Metal rendering is not part of this CPU SceneKit-native review. If
  # the stock scene's full subtree hash is deterministic, require it unchanged.
  ref={base[i,mode]['scene'][phase]['digest'] for i in range(3)};trial={cand[i,mode]['scene'][phase]['digest'] for i in range(3)}
  if len(ref)==1: assert trial==ref,(mode,phase,'changed native scene content',ref,trial)
  res['phases'][mode+'/'+phase]={'raw':a[0]['raw'],'readyBytes':b[0]['held'],'packedJobs':b[0]['encoded'],'jobs':a[0]['jobs']}
# Independent full-load owner proof and update/demand measurements. A true
# no-geometry-change result cannot be claimed from a lone smaller data length.
for arm,rows in all.items():
 v=[row for (i,mode),row in rows.items() if mode=='drive'];lat=[ms for row in v for ms in row['adopt']];assert len(lat)>60
 res['perf'][arm]={'adopt_p50_ms':p(lat,.50),'adopt_p95_ms':p(lat,.95),'adopt_max_ms':max(lat),'adoptions':len(lat),'cross_p95_ms':[row['cross']['p95_ms'] for row in v],'prefetched':[row['prefetch']['prefetched'] for row in v],'road_end':[row['memory']['road-end'] for row in v]}
out=root/'result.json';out.write_text(json.dumps(res,indent=2));print(json.dumps(res,indent=2))
assert res['perf']['new']['adopt_p95_ms']<=.5 and res['perf']['new']['adopt_max_ms']<=2.0,(res['perf']['new'],'measured take-ready latency')
a,b=[statistics.median(res['perf'][arm]['cross_p95_ms']) for arm in ('old','new')]
assert b<=max(a*1.10,a+1.0),('real cell-crossing p95 regression',a,b)

