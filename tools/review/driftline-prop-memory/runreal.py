"""QA-only wrapper placed immediately in front of the normal make witness executable."""
from pathlib import Path
import hashlib,subprocess,sys
exe=Path(sys.argv[1]);side=sys.argv[2];assert side in ('control','bounded')
app=exe.parents[2];res=app/'Contents/Resources';out=Path('results')
assert (res/'legacy-no-color.scn').is_file() and not list((app/'Contents').rglob('*.o'))
subprocess.run(['codesign','-fs','-',str(app)],check=True);subprocess.run(['codesign','--verify','--deep','--strict',str(app)],check=True)
d=hashlib.sha256()
for p in sorted(res.rglob('*')):
 if p.is_file():d.update(str(p.relative_to(res)).encode()+b'\0'+hashlib.sha256(p.read_bytes()).digest())
sig=out/'staged-real-resource-digest.txt';hashed=d.hexdigest()
if sig.is_file():assert sig.read_text()==hashed,'production model/atlas/map contents changed'
else:sig.write_text(hashed)
import os
for i in range(6):
 name=f'f{i:02d}';p=out/name;q=out/(name+'-diagnosis');p.mkdir();q.mkdir()
 with (out/(name+'.log')).open('wb') as l:
  x=subprocess.run([str(exe),str(p)],stdout=l,stderr=subprocess.STDOUT,env={**os.environ,'DRIFT_PRISTINE_PROBE':str(q),**({'DRIFT_QUEUE_REVERSE':'1'}if i%2 else {})})
 assert x.returncode==0,(i,(out/(name+'.log')).read_text()[-1900:])
 print(name,len(list(p.glob('*.png'))),len(list(q.glob('*.png'))),flush=True)
