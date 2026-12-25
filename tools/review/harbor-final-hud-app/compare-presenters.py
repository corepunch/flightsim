"""Matched settled AppKit city, one executable and cooked fixture, independent launches."""
import json,os,subprocess,time,threading
from window_pixels import observe,selftest
selftest()
from pathlib import Path
out=Path('results').resolve();exe='build/HarborDistrict.app/Contents/MacOS/KestrelFrontier'
stages=('A0','B1','A1','B2','A2','B3','A3','settled')
configs=[('current',[]),('explicit-stock',['--qualify-explicit-stock']),('color-only',['--qualify-final-hud-layer']),('single-target',['--qualify-final-hud-local'])]
allrows={};failed=[]
for name,flags in configs:
  rows={}
  for hour in (12,23):
    dest=out/(name+'-'+str(hour));dest.mkdir()
    env={**os.environ,'HARBOR_METAL_WEAK_LEDGER':'1','HARBOR_WINDOW_WITNESS':'1','HARBOR_FIXED_HOUR':str(hour),'HARBOR_HOST_OUTPUT':str(dest)}
    stop=threading.Event();observer=threading.Thread(target=observe,args=(dest,stop),daemon=True);observer.start()
    with (dest/'console.txt').open('w') as stream:
      try:r=subprocess.run([exe,'+set','cl_harborAudio','0',*flags],env=env,stdout=stream,stderr=subprocess.STDOUT,timeout=530)
      except subprocess.TimeoutExpired:r=None
    stop.set();observer.join(timeout=10)
    if not r or r.returncode:
      print('REJECT',name,hour,'\n'.join(l for l in (dest/'console.txt').read_text().splitlines() if any(k in l for k in ('PRESENT_','reason:','failed assertion','Attachment','Errors Validation')))[-3100:],flush=True);failed.append((name,hour));continue
    for i,stage in enumerate(stages):
      x=json.loads((dest/(stage+'-process.json')).read_text());gpu=json.loads((dest/(stage+'.json')).read_text())
      assert x['drawnFrames']>=88*(i+1) and x['activeNPCs'] and x['stageTicks']==(180 if i==7 else 90)
      proof=json.loads((dest/'window-server.json').read_text())
      assert (x['width'],x['height'],x['drawableWidth'],x['drawableHeight'])==(1024,640,1024,640),(name,hour,stage,'actual window drifted',x)
      expected=178 if i==7 else 88
      assert x['windowServerDistinctIDs']>=expected and proof['actualDistinct'][i]>=x['windowServerDistinctIDs'],(name,stage,'independent visible WindowServer frames missing',x,proof['actualDistinct'])
      assert len(proof['frames'][i])==proof['actualDistinct'][i] and not proof['error']
      if flags:
        assert x['submissions']>=88*(i+1) and x['displayCallbacks']>=88*(i+1) and x['lastDrawableID']>0
        # A positive hardware display timestamp is separately reported; never
        # relabel a zero timestamp, a submission, or callback as physical display.
        assert 0<=x['directPresented']<=x['displayCallbacks']
      else: assert not x['directPresented']
      assert x['lastFrameIntervals']['n']>=80 and x['lastFrameIntervals']['p95Us']>0
      assert abs(x['cameraX']-(862 if i in (0,2,4,6,7) else -566))<1
      if name!='current' and str(hour)+'/'+stage in allrows['current']:
        b=allrows['current'][str(hour)+'/'+stage]
        for k in ('width','height','drawableWidth','drawableHeight','cameraX','cameraZ','activeCars','activeNPCs','simulation'):
          if x[k]!=b[k]:failed.append((name,hour,stage,k,x[k],b[k]));print('REJECT comparability',failed[-1],flush=True)
      rows[str(hour)+'/'+stage]=x
      print('HOST',name,hour,stage,*[round(x[k]/1e6,3) for k in ('physical','device','mallocLive')],'hw-timestamps',x['directPresented'],'window-IDs',x['windowServerDistinctIDs'],'attempts',x['renderAttempts'],flush=True)
  allrows[name]=rows
(out/'host-comparison.json').write_text(json.dumps(allrows,indent=2))
assert not failed,failed
