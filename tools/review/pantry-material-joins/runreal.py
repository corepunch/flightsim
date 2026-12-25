"""Run the unchanged signed game witness on current and physically joined pantry.
Neither application render settings nor the cameras are instrumented in these runs."""
from pathlib import Path
import hashlib,sys,subprocess,shutil
exe=Path(sys.argv[1]); side=sys.argv[2]; assert side in ('stock','join')
app=exe.parents[2];res=app/'Contents/Resources';out=Path('art-results')
assert (res/'legacy-no-color.scn').is_file() and not list((app/'Contents').rglob('*.o'))
s=Path('games/driftline/maps')
for p in (s/'freeport.bsp',s/'freeport.direct.json',s/'freeport.json'):
 paths=[q for q in res.rglob(p.name) if q.parent.name=='maps'];assert len(paths)==1,(p,paths)
 assert hashlib.sha256(p.read_bytes()).digest()==hashlib.sha256(paths[0].read_bytes()).digest()
subprocess.run(['codesign','-fs','-',str(app)],check=True);subprocess.run(['codesign','--verify','--deep','--strict',str(app)],check=True)
d=hashlib.sha256()
for p in sorted(res.rglob('*')):
 if not p.is_file() or p.parent.name=='maps' and p.name in ('freeport.bsp','freeport.direct.json','freeport.world.json'):continue
 d.update(str(p.relative_to(res)).encode()+b'\0'+hashlib.sha256(p.read_bytes()).digest())
sig=out/'unmodified-staged-content.sha256'
if sig.is_file():assert sig.read_text()==d.hexdigest(),'other resources differ'
else:sig.write_text(d.hexdigest())
for index in range(4):
 n=side+str(index);dest=out/n;dest.mkdir();log=out/(n+'.txt')
 with log.open('wb') as f:r=subprocess.run([str(exe),str(dest)],stdout=f,stderr=subprocess.STDOUT)
 assert r.returncode==0,(n,log.read_text()[-2400:])
 print(n,'real poses',len(list(dest.glob('*.png'))),flush=True)
