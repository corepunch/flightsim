"""Original population planner assay; neither a rendered game nor a release gate."""
from pathlib import Path
import collections,concurrent.futures,contextlib,gzip,json,os,re,struct,subprocess,sys
exe,dest=map(lambda s:Path(s).resolve(),sys.argv[1:]);dest.mkdir(exist_ok=True,parents=True);tmp=dest.parent/'cohort-work';tmp.mkdir();env=dict(os.environ,HARBOR_FIXED_HOUR='12');runs=3; shard=int(os.environ["COHORT_PART"]); batches=int(os.environ["COHORT_PARTS"]); assert 0<=shard<batches<=6
P=struct.Struct('<II6H');V=struct.Struct('<IBBH');M=struct.Struct('<II4I3H');results={};votes=collections.defaultdict(collections.Counter);rosters=collections.Counter();sites={}
def run(local):
 worker=shard*runs+local
 log=tmp/f'native-{worker}.log'
 with log.open('w')as f:res=subprocess.run([exe,tmp,str(worker),str(runs*batches)],env=env,stdout=f,stderr=subprocess.STDOUT)
 if res.returncode:print(log.read_text()[-2100:],flush=True);raise ValueError((shard,res.returncode))
 return log.read_text()
with concurrent.futures.ThreadPoolExecutor(max_workers=runs)as pool:logs=list(pool.map(run,range(runs)))
for src in logs:
 for line in src.splitlines():
  if re.match('^COHORT [0-9]',line):sites[int(line.split()[1])]=line
n=int(re.search(r'COHORT_LAYOUT (\d+)',logs[0])[1]);assert sorted(sites)==[i for i in range(n)if (i%(runs*batches))//runs==shard];print('All',n,'nonempty original-city lattice cells in three independent native processes',flush=True)
scenes=gzip.open(dest/'physical-neighborhoods-and-exposures.bin.gz','wb',compresslevel=7)
partialVoting=[]
for i in sorted(sites):
 stem=tmp/f'{i:04d}';d=stem.with_suffix('.votes').read_bytes();assert len(d)%V.size==0
 for seed,look,cold,_ in V.iter_unpack(d):votes[seed][look]+=1;rosters[seed]+=1;partialVoting.append((i,seed,look))
 d=stem.with_suffix('.pairs').read_bytes();assert len(d)%P.size==0
 for a,b,n6,n9,n14,n18,old6,old9 in P.iter_unpack(d):
  assert a<b and 0<=n6<=n9<=n14<=n18<=61
  if not n14:continue
  assert old6<=n6 and old9<=n9
  scenes.write(struct.pack('<HII6H',i,a,b,n6,n9,n14,n18,old6,old9))
  q=results.setdefault((a,b),[0]*7);q[0]+=n6;q[1]+=n9;q[2]+=n14;q[3]+=n18;q[4]+=bool(n6);q[5]+=bool(n9);q[6]=max(n9,q[6]);
scenes.close()
with gzip.open(dest/'cohort-pairs.bin.gz','wb',compresslevel=7)as f:
 for ab,q in sorted(results.items()):f.write(M.pack(*ab,*q))
with gzip.open(dest/'admission-votes.bin.gz','wb',compresslevel=7)as f:
 for s,counts in sorted(votes.items()):
  for look,k in sorted(counts.items()):f.write(struct.pack('<IBH',s,look,k))
with gzip.open(dest/'individual-neighborhood-votes.bin.gz','wb',compresslevel=7)as f:
 for sector,key,k in partialVoting:f.write(struct.pack('<HIB',sector,key,k))
report=dict(nonemptyCells=n,shard=shard,batches=batches,logicalOriginsObserved=len(votes),admissions=sum(rosters.values()),jointNeighbors=len(results),q6=sum(bool(q[0])for q in results.values()),q9=sum(bool(q[1])for q in results.values()),consensus=sum(max(v.values())for v in votes.values()),notes='Native packaged HSession at 30Hz: simultaneous original agents, signals, civic services, parked and moving vehicles. independent 125m rotated/staggered full-city lattice, source observer only. Authoring not holdout evidence.',sites=sites);(dest/'coverage.json').write_text(json.dumps(report,indent=2));print({k:v for k,v in report.items()if k!='sites'},flush=True);assert report['admissions']>1100 and len(votes)>750 and report['q6']>1400
