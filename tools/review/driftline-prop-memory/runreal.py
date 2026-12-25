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
for rep in range(8 if side=='control' else 4):
 name=side+str(rep);p=out/name;p.mkdir();log=out/(name+'.log')
 with (out/(name+'.time')).open('wb') as tm:
  r=subprocess.run(['/usr/bin/time','-lp','sh','-c','exec "$1" "$2" >"$3" 2>&1','sh',str(exe),str(p),str(log)],stderr=tm)
 if r.returncode:raise AssertionError((name,r.returncode,log.read_text()[-2400:]))
 print('COMPLETE',name,len(list(p.glob('*.png'))),flush=True)

# Independent diagnostic processes: three extra draws of the exact same immutable scene
# at fixed time, never included in the memory profile or original PNG oracle.
import os
for rep in range(3):
 n=side+str(rep)+'-freeze';p=out/n;p.mkdir();debug=out/(n+'-same-scene');debug.mkdir()
 with (out/(n+'.log')).open('wb') as log:
  r=subprocess.run([str(exe),str(p)],stdout=log,stderr=subprocess.STDOUT,env={**os.environ,'DRIFT_PRISTINE_PROBE':str(debug)})
 assert r.returncode==0,n
 print('FROZEN',n,len(list(debug.glob('*.png'))),flush=True)
