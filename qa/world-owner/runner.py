"""One machine, one input, exact real engine binaries, no graphics or city recook."""
import hashlib,json,os,re,statistics,subprocess,sys
from pathlib import Path
q=Path(__file__).resolve().parent
repo=q.parents[1]; scratch=Path(os.environ['RUNNER_TEMP']); reports=scratch/'owner-report';reports.mkdir()
fixture=next((scratch/'owner-fixtures').rglob('terrain.plan')).parent
def run(argv,root,**kwargs):return subprocess.check_output(argv,cwd=root,text=True,**kwargs)
def digest(path):return hashlib.sha256(path.read_bytes()).hexdigest()
expected={'terrain.plan':'f19fae004d1c919d10f7ca8591a76441489669a38a26cd9b038dad6e1c4c18cc','routes.json':'ea1a31c472ab3c7355c96bccd969434bc3fead23ec0ba67f7106d76ac041b05c','activity.json':'4ca6aaf71f6f93ce1be674804fc3c2787dc2c3953253e5f44382f728fec8a292'}
actual={k:digest(fixture/k) for k in expected};print('cooked-fixture SHA256:',actual,flush=True)
if actual!=expected:raise SystemExit('Not the exact verified hosted post-hotel map')
paths={};native={};first_route={}
for tag in ('base','candidate'):
    tree=scratch/('world-'+tag);paths[tag]=tree
    subprocess.run(['git','worktree','add','--detach',tree,'2f59fd838e3963b3a35308b07fa5f8620e2a7efc'],cwd=repo,check=True)
    if tag=='candidate':
        for name in ('route','edges','ground','cold','typed'):subprocess.run(['git','apply',q/(name+'.patch')],cwd=tree,check=True)
        run(['clang','-std=c11','-O2','-Wall','-Werror','plugins/city/tests/GroundCellStorageTest.c','-o','ground-test'],tree)
        print(run(['./ground-test'],tree),flush=True)
        run(['clang','-std=c11','-O2','-Wall','-Wextra','-Werror','plugins/city/tests/GroundWordIndexTest.c','-o','words-test'],tree)
        print(run(['./words-test'],tree),flush=True)
    # Same ownership harness for both sides; do not interleave instrumentation and footprint.
    f=tree/'plugins/city/tests/TerrainStorageReview.m'; txt=f.read_text().replace('int main(', (q/'ownership.inc').read_text()+'\nint main(').replace('argc==2','(argc==2||argc==3)').replace('Memory("warm-caches");','Memory("warm-caches");if(argc==3){CheckGroundOwners(plan);return 0;}');f.write_text(txt)
    f=scratch/(tag+'-routes');subprocess.run(['make','-f','plugins/city/tests/RouteStorageReview.mk','out='+str(f),str(f)],cwd=tree,check=True)
    first_route[tag]=run([f,fixture],tree);(reports/(tag+'-first-route.txt')).write_text(first_route[tag]);print(first_route[tag],flush=True)
    # The ordinary functional checks intentionally compile core files without
    # optimisation. Use production's -O2 for this matched CPU timing only.
    checks=tree/'games/harbor-district/tests/Checks.mk'; m=checks.read_text()
    old='@clang -fobjc-arc -Wall -Isources/audio';assert old in m
    checks.write_text(m.replace(old,'@clang -fobjc-arc -O2 -Wall -Isources/audio').replace('build),clang,-fobjc-arc -O1,','build),clang,-fobjc-arc -O2,'))
    d='build/HarborChecks/Reviews/TerrainStorageReview/review'
    subprocess.run(['make','-j4','-f','games/harbor-district/tests/Checks.mk','review=TerrainStorageReview',d],cwd=tree,check=True)
    native[tag]=(f,tree/d)
raw={};metrics={};semantics={}
for n,(tag) in enumerate(('base','candidate','candidate','base','base','candidate')):
    r,t=native[tag];tree=paths[tag]
    for name,args in [('route',[r,fixture]),('terrain',[t,fixture]),('ownership',[t,fixture,'ownership'])]:
        raw[tag,name,n]=out=(first_route[tag] if name=='route' and n<2 else run(args,tree));(reports/f'{n}-{tag}-{name}.txt').write_text(out);print(f'{n}-{tag}-{name}\n{out}',flush=True)
        if name=='ownership':continue
        fingerprint=[re.sub(r' seconds=.*','',line) for line in out.splitlines() if 'digest=' in line or 'digests=' in line or line.startswith('routes=')]
        if len(fingerprint)<(2 if name=='route' else 5):raise SystemExit('Missing native semantic checks')
        if name in semantics and fingerprint!=semantics[name]:raise SystemExit('Behavior changed: '+name)
        semantics[name]=fingerprint
        for line in out.splitlines():
            if line.startswith(('resident-route-decode ','warm-caches ','decode-start ','hot bed ','contacts=','mesh tiles=','route contacts=')):
                key=('cold-contact' if line.startswith('contacts=') else 'all-map-mesh' if line.startswith('mesh tiles=') else 'road-contact-trace' if line.startswith('route contacts=') else line.split(' ')[0]);d=metrics.setdefault(tag+'-'+key,{})
                for k,v in re.findall(r'([A-Za-z-]+)=([\d.]+)(?=\s|$)',line):
                    if k not in ('contacts','digest'):d.setdefault(k,[]).append(float(v))
m={k:{x:statistics.median(v) for x,v in rows.items()} for k,rows in metrics.items()}
(reports/'summary.json').write_text(json.dumps({'medians':m,'semanticDigests':semantics,'fixtureSHA256':actual},indent=2));print(json.dumps(m,indent=2))
