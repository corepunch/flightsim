import hashlib, io, json, os, re, subprocess, sys, zipfile
from pathlib import Path
root=Path.cwd()
output=Path(sys.argv[1])
review=root/'build/HarborChecks/Reviews/BenchSeatingReview/review'
city=root/'games/harbor-district/data/maps/smena'
original=root/'games/harbor-district/data'
env=dict(os.environ,HARBOR_TEST_MAP=str(city))
def observe(mode,*args,cwd=root):
    run=subprocess.run([str(review),str(output),'180',mode,*args],cwd=cwd,env=env,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=180 if mode=='--gated-native' else None)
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
gated=observe('--gated-native',fixture,identity)
assert 'PASS: actual bench agenda ticked with the import queue gated for 6 standing ticks.' in gated
assert f'PASS: actual stock bench visitor {identity} ' in gated

blocked=observe('--block',fixture)
assert f'BLOCK PASS natural visitor {identity} ' in blocked
# Reuse this exact real resident. Change one byte of a valid ZIP header
# in a private runner copy, leaving both model payloads and size exact.
# The runtime must still refuse its pinned body hash.
bad=output/'bad-body-root'
data=bad/'games/harbor-district/data'
people=data/'people';people.mkdir(parents=True)
# Real regional building definitions now require the shared plugin
# catalogue even on the CPU-only city path. Keep the existing source
# resource intact in this isolated hash-refusal checkout. The sole
# changed file remains the one approved body archive below.
plugins=bad/'plugins';plugins.mkdir()
(plugins/'buildings').symlink_to(root/'plugins/buildings',target_is_directory=True)
assert (plugins/'buildings/textures/catalog.json').resolve()==(root/'plugins/buildings/textures/catalog.json').resolve()
assert (plugins/'buildings/textures/catalog.json').is_file()
for f in original.iterdir():
    if f.name!='people': (data/f.name).symlink_to(f)
for f in (original/'people').iterdir():
    if f.name!=appearance+'.usdz': (people/f.name).symlink_to(f)
source=(original/'people'/(appearance+'.usdz')).read_bytes()
pin=json.loads((original/'people/bench-motion.json').read_text())['cast'][appearance]['bodySha256']
assert hashlib.sha256(source).hexdigest()==pin and source[:4]==b'PK\x03\x04'
edited=bytearray(source);edited[10]^=1
assert len(edited)==len(source) and hashlib.sha256(edited).hexdigest()!=pin
with zipfile.ZipFile(io.BytesIO(source)) as a,zipfile.ZipFile(io.BytesIO(edited)) as b:
    assert {n:a.read(n) for n in a.namelist()}=={n:b.read(n) for n in b.namelist()}
(people/(appearance+'.usdz')).write_bytes(edited)
refused=observe('--hash-refusal',fixture,identity,cwd=bad)
assert f'HASH PASS natural visitor {identity} ({appearance}) ' in refused
