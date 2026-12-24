"""Strictly source-only uniform 60Hz/180s HSession census. No actor, camera, garment or movement changes; no release acceptance claim."""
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
layouts=[];partition={};siteNotes={}
def survey_hash(x):
 x ^= x>>16;x=(x*0x7feb352d)&0xffffffff;x^=x>>15;x=(x*0x846ca68b)&0xffffffff;return x^(x>>16)
for src in logs:
 layout=re.search(r'COHORT_LAYOUT (\d+) occupied source cells (\d+) original logical origins stamp=([0-9a-f]{8}) native60 duration180 radius60 cadence0\.5 holdout-cell-hash-v1\.',src);assert layout;layouts.append(layout.groups())
 for line in src.splitlines():
  if not re.match('^COHORT [0-9]',line):continue
  q=re.fullmatch(r'COHORT (\d+) (-?[0-9.]+) (-?[0-9.]+) (\d+) original admissions (\d+) joint neighbors samples=(\d+) peak=(\d+) cellKey=(\d+) train=([01]) motion=([0-9a-f]{16})',line);assert q,line
  i,x,z,admit,pairs,samples,peak,cellKey,fit,digest=q.groups();i=int(i);cellKey=int(cellKey);fit=int(fit);assert int(samples)==361 and fit==int(survey_hash(cellKey^0x61c88647)%5!=0) and i not in sites
  sites[i]=line;partition[i]=fit;siteNotes[i]=dict(cellKey=cellKey,train=bool(fit),motionDigest=digest,admissions=int(admit),pairs=int(pairs),samples=int(samples),peak=int(peak))
assert all(q==layouts[0]for q in layouts);n=int(layouts[0][0]);logical=int(layouts[0][1]);stamp=layouts[0][2];assert sorted(sites)==[i for i in range(n)if (i%(runs*batches))//runs==shard] and len(set(v['cellKey']for v in siteNotes.values()))==len(sites);print('All',n,'nonempty original-city lattice cells; 60Hz/180s; same source layout',stamp,'logical',logical,flush=True)
scenes=gzip.open(dest/'physical-neighborhoods-and-exposures.bin.gz','wb',compresslevel=7)
partialVoting=[]
for i in sorted(sites):
 stem=tmp/f'{i:04d}';d=stem.with_suffix('.votes').read_bytes();assert len(d)%V.size==0 and len(d)//V.size==siteNotes[i]['admissions']
 for seed,look,cold,pad in V.iter_unpack(d):
  assert look<11 and cold in (0,1) and pad==0;votes[seed][look]+=1;rosters[seed]+=1;partialVoting.append((i,seed,look))
 d=stem.with_suffix('.pairs').read_bytes();assert len(d)%P.size==0 and len(d)//P.size==siteNotes[i]['pairs']
 for a,b,n6,n9,n14,n18,old6,old9 in P.iter_unpack(d):
  assert a<b and 0<=n6<=n9<=n14<=n18<=361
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
report=dict(nonemptyCells=n,shard=shard,batches=batches,logicalOriginsObserved=len(votes),admissions=sum(rosters.values()),jointNeighbors=len(results),q6=sum(bool(q[0])for q in results.values()),q9=sum(bool(q[1])for q in results.values()),consensus=sum(max(v.values())for v in votes.values()),notes='Native packaged HSession at exact release 60Hz/180s, radius60 and 0.5s cadence, 97.2s sample: simultaneous original agents, signals, civic services and vehicles. Fresh geometric 125m lattice at 18 degrees, 61/-17m stagger. No test camera/actor choice. Source authoring not release evidence.',sites=sites,siteNotes=siteNotes,logicalOriginsTotal=logical,logicalOriginLayout=stamp,sourceCommit=os.environ.get('GITHUB_SHA'),sourceMetaVersion=2,sourceHz=60,duration=180,nearRadius=60,extraSample=97.2,holdoutRule='survey_hash(cellKey ^ 0x61c88647) % 5 == 0');(dest/'coverage.json').write_text(json.dumps(report,indent=2));print({k:v for k,v in report.items()if k not in ('sites','siteNotes')},flush=True);assert report['admissions']==sum(x['admissions']for x in siteNotes.values()) and len(sites)>0 and re.fullmatch('[0-9a-f]{40}',report['sourceCommit'] or '')
