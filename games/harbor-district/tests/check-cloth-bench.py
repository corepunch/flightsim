import hashlib, json, os, re, subprocess, sys
from pathlib import Path
root=Path.cwd()
output=Path(sys.argv[1])
review=root/'build/HarborChecks/Reviews/BenchSeatingReview/review'
city=root/'games/harbor-district/data/maps/smena'
original=root/'games/harbor-district/data'
env=dict(os.environ,HARBOR_TEST_MAP=str(city))
def observe(mode,*args,cwd=root):
    run=subprocess.run([str(review),str(output),'180',mode,*args],cwd=cwd,env=env,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    print(run.stdout,flush=True) # Preserve native diagnostic even on a fail-closed abort.
    run.check_returncode()
    return run.stdout
# Let the actual city select the visitor. Capture only real lowering,
# seated and rising poses from the existing native game renderer.
positive=observe('--render')
rows=re.findall(r'^BENCH fixture=(\d+).* identity=(resident-\d+) .*return=([0-9.]+) ',positive,re.M)
assert rows, 'No natural completed public bench visit'
fixture,identity,_=rows[-1]
actors=re.findall(r'^CAP (lowering|seated|rising) fixture='+fixture+r' id='+identity+r' appearance=(\w+) ',positive,re.M)
assert len(actors)==3 and {p for p,a in actors}=={'lowering','seated','rising'} and len({a for p,a in actors})==1
appearance=actors[0][1]
blocked=observe('--block',fixture)
assert f'BLOCK PASS natural visitor {identity} ' in blocked
# Alter only the expected bench geometry hash in this private fixture.
bad=output/'bad-bench-root'
data=bad/'games/harbor-district/data'
characters=data/'characters'
characters.mkdir(parents=True)
plugins=bad/'plugins';plugins.mkdir()
(plugins/'buildings').symlink_to(root/'plugins/buildings',target_is_directory=True)
for f in original.iterdir():
    if f.name!='characters': (data/f.name).symlink_to(f)
for f in (original/'characters').iterdir():
    if f.name!='bench.json': (characters/f.name).symlink_to(f)
metadata=json.loads((original/'characters/bench.json').read_text())
assert hashlib.sha256((original/'street-props/bench.hprop').read_bytes()).hexdigest()==metadata['benchMeshSha256']
metadata['benchMeshSha256']='0'*64
(characters/'bench.json').write_text(json.dumps(metadata))
refused=observe('--hash-refusal',fixture,identity,cwd=bad)
assert f'HASH PASS natural visitor {identity} ({appearance}) ' in refused
