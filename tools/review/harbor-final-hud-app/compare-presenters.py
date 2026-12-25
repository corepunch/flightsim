"""Matched settled AppKit city, one executable and cooked fixture, independent launches."""
import json,os,subprocess,time
from pathlib import Path
out=Path('results').resolve();exe='build/HarborDistrict.app/Contents/MacOS/KestrelFrontier'
stages=('A0','B1','A1','B2','A2','B3','A3','settled')
configs=[('current',[]),('explicit-stock',['--qualify-explicit-stock']),('color-only',['--qualify-final-hud-layer']),('single-target',['--qualify-final-hud-local'])]
allrows={};failed=[]
for name,flags in configs:
  rows={}
  for hour in (12,23):
    dest=out/(name+'-'+str(hour));dest.mkdir()
    env={**os.environ,'HARBOR_METAL_WEAK_LEDGER':'1','HARBOR_FIXED_HOUR':str(hour),'HARBOR_HOST_OUTPUT':str(dest)}
    with (dest/'console.txt').open('w') as stream:
      try:r=subprocess.run([exe,'+set','cl_harborAudio','0',*flags],env=env,stdout=stream,stderr=subprocess.STDOUT,timeout=240)
      except subprocess.TimeoutExpired:r=None
    if not r or r.returncode:
      print('REJECT',name,hour,(dest/'console.txt').read_text()[-2000:],flush=True);failed.append((name,hour));continue
    for i,stage in enumerate(stages):
      x=json.loads((dest/(stage+'-process.json')).read_text());gpu=json.loads((dest/(stage+'.json')).read_text())
      assert x['drawnFrames']>=88*(i+1) and x['activeNPCs'] and x['stageTicks']>=90
      if flags: assert x['directPresented']>=88*(i+1),(name,stage,'not genuinely presented',x)
      assert x['lastFrameIntervals']['n']>=80 and x['lastFrameIntervals']['p95Us']>0
      else: assert not x['directPresented']
      assert abs(x['cameraX']-(862 if i in (0,2,4,6,7) else -566))<1
      if name!='current':
        b=allrows['current'][str(hour)+'/'+stage]
        for k in ('width','height','cameraX','cameraZ','activeCars','activeNPCs'):assert x[k]==b[k],(name,stage,k,x[k],b[k])
      rows[str(hour)+'/'+stage]=x
      print('HOST',name,hour,stage,*[round(x[k]/1e6,3) for k in ('physical','device','mallocLive')],x['directPresented'],flush=True)
  allrows[name]=rows
(out/'host-comparison.json').write_text(json.dumps(allrows,indent=2))
assert not failed,failed
