"""Matched settled AppKit city, one executable and cooked fixture, independent launches."""
import json,os,subprocess,time,re,threading
from PIL import Image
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
    def witness_visible():
      # QA only: capture the native application's window ID, never the desktop.
      # This independent WindowServer path is diagnostic, not equivalent to the
      # accepted per-drawable callback and never counted as a presented frame.
      for attempt in range(120):
        time.sleep(.5)
        try: lines=(dest/'console.txt').read_text()
        except OSError: continue
        found=re.findall(r'PRESENT_REQUEST (\d+) window=(\d+) visible=1 occluded=0',lines)
        if not found or int(found[-1][0])<2:continue
        row=found[-1];wid=int(row[1]);p=dest/'window-server.png'
        try:
          r=subprocess.run(['/usr/sbin/screencapture','-x','-o','-l'+str(wid),str(p)],timeout=6,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
          dims=None
          if p.exists():
            with Image.open(p) as im:dims=list(im.size)
          (dest/'window-server.json').write_text(json.dumps({'window':wid,'receipt':row[0],'size':dims,'exit':r.returncode,'message':r.stdout.decode(errors='replace')[-350:]}))
        except (OSError,subprocess.TimeoutExpired) as e:
          (dest/'window-server.json').write_text(json.dumps({'window':wid,'error':str(e)}))
        break
    observer=None
    if flags:
      observer=threading.Thread(target=witness_visible,daemon=True);observer.start()
    with (dest/'console.txt').open('w') as stream:
      try:r=subprocess.run([exe,'+set','cl_harborAudio','0',*flags],env=env,stdout=stream,stderr=subprocess.STDOUT,timeout=240)
      except subprocess.TimeoutExpired:r=None
    if observer:observer.join(timeout=1)
    if not r or r.returncode:
      print('REJECT',name,hour,(dest/'console.txt').read_text()[-2000:],flush=True);failed.append((name,hour));continue
    for i,stage in enumerate(stages):
      x=json.loads((dest/(stage+'-process.json')).read_text());gpu=json.loads((dest/(stage+'.json')).read_text())
      assert x['drawnFrames']>=88*(i+1) and x['activeNPCs'] and x['stageTicks']==(180 if i==7 else 90)
      if flags: assert x['directPresented']>=88*(i+1),(name,stage,'not genuinely presented',x)
      else: assert not x['directPresented']
      assert x['lastFrameIntervals']['n']>=80 and x['lastFrameIntervals']['p95Us']>0
      assert abs(x['cameraX']-(862 if i in (0,2,4,6,7) else -566))<1
      if name!='current':
        b=allrows['current'][str(hour)+'/'+stage]
        for k in ('width','height','cameraX','cameraZ','activeCars','activeNPCs'):assert x[k]==b[k],(name,stage,k,x[k],b[k])
      rows[str(hour)+'/'+stage]=x
      print('HOST',name,hour,stage,*[round(x[k]/1e6,3) for k in ('physical','device','mallocLive')],x['directPresented'],flush=True)
  allrows[name]=rows
(out/'host-comparison.json').write_text(json.dumps(allrows,indent=2))
assert not failed,failed
