"""One machine, one input, exact real engine binaries, no graphics or city recook."""
import hashlib,json,os,re,statistics,subprocess,sys
from pathlib import Path
q=Path(__file__).resolve().parent
repo=q.parents[1]; scratch=Path(os.environ['RUNNER_TEMP']); reports=scratch/'owner-report';reports.mkdir()
fixture=next((scratch/'owner-fixtures').rglob('terrain.plan')).parent
def run(argv,root,**kwargs):return subprocess.check_output(argv,cwd=root,text=True,**kwargs)
def digest(path):return hashlib.sha256(path.read_bytes()).hexdigest()
expected={'terrain.plan':'eabbea85ba2af8dc726a019100b6a75f5072fefc6cc17bd2f16519d6cbdc3cb3','routes.json':'d7212c6a9fa386382ec15492f9d62a65846827475d49a21bcd9a7bc7d83ea810','activity.json':'c56ffc876fc90b88d5017a2cbf7724cacad416240490c496f8029aa6f3333e17'}
actual={k:digest(fixture/k) for k in expected};print('cooked-fixture SHA256:',actual,flush=True)
if actual!=expected:raise SystemExit('Not the previously measured same city input')
paths={};native={}
for tag in ('base','candidate'):
    tree=scratch/('world-'+tag);paths[tag]=tree
    subprocess.run(['git','worktree','add','--detach',tree,'2f59fd838e3963b3a35308b07fa5f8620e2a7efc'],cwd=repo,check=True)
    if tag=='candidate':
        for name in ('route','edges','ground'):subprocess.run(['git','apply',q/(name+'.patch')],cwd=tree,check=True)
        run(['clang','-std=c11','-O2','-Wall','-Werror','plugins/city/tests/GroundCellStorageTest.c','-o','ground-test'],tree)
        print(run(['./ground-test'],tree),flush=True)
    # Same ownership harness for both sides; do not interleave instrumentation and footprint.
    f=tree/'plugins/city/tests/TerrainStorageReview.m'; txt=f.read_text().replace('int main(', (q/'ownership.inc').read_text()+'\nint main(').replace('argc==2','(argc==2||argc==3)').replace('Memory("warm-caches");','Memory("warm-caches");if(argc==3){CheckGroundOwners(plan);return 0;}');f.write_text(txt)
    f=scratch/(tag+'-routes');subprocess.run(['make','-f','plugins/city/tests/RouteStorageReview.mk','out='+str(f),str(f)],cwd=tree,check=True)
    d='build/HarborChecks/Reviews/TerrainStorageReview/review'
    subprocess.run(['make','-j4','-f','games/harbor-district/tests/Checks.mk','review=TerrainStorageReview',d],cwd=tree,check=True)
    native[tag]=(f,tree/d)
raw={};metrics={};semantics={}
for n,(tag) in enumerate(('base','candidate','candidate','base','base','candidate')):
    r,t=native[tag];tree=paths[tag]
    for name,args in [('route',[r,fixture]),('terrain',[t,fixture]),('ownership',[t,fixture,'ownership'])]:
        raw[tag,name,n]=out=run(args,tree);(reports/f'{n}-{tag}-{name}.txt').write_text(out);print(f'{n}-{tag}-{name}\n{out}',flush=True)
        if name=='ownership':continue
        fingerprint=[re.sub(r' seconds=.*','',line) for line in out.splitlines() if 'digest=' in line or 'digests=' in line or line.startswith('routes=')]
        if len(fingerprint)<(2 if name=='route' else 5):raise SystemExit('Missing native semantic checks')
        if name in semantics and fingerprint!=semantics[name]:raise SystemExit('Behavior changed: '+name)
        semantics[name]=fingerprint
        for line in out.splitlines():
            if line.startswith(('resident-route-decode ','warm-caches ','decode-start ','hot bed ')):
                key=line.split(' ')[0];d=metrics.setdefault(tag+'-'+key,{})
                for k,v in re.findall(r'([A-Za-z-]+)=([\d.]+)(?=\s|$)',line):
                    if k not in ('contacts','digest'):d.setdefault(k,[]).append(float(v))
m={k:{x:statistics.median(v) for x,v in rows.items()} for k,rows in metrics.items()}
(reports/'summary.json').write_text(json.dumps({'medians':m,'semanticDigests':semantics,'fixtureSHA256':actual},indent=2));print(json.dumps(m,indent=2))
