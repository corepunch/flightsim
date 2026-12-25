"""Fresh real game sessions: no on-screen QA symbols, no continuous screencapture.
One independent screenshot per phase, frozen only after the actual matched input ticks.
Ledger-free mode has no weak records/resource swizzles, so its physical footprint
measures the ordinary host rather than the observer's tables. Platform metrics overlap.
"""
import json,os,subprocess,time
from pathlib import Path
import numpy as np
from PIL import Image
out=Path('clean-results').resolve();out.mkdir(exist_ok=True)
exe='build/HarborDistrict.app/Contents/MacOS/KestrelFrontier'
stages=('A0','B1','A1','B2','A2','B3','A3','settled')
modes={'current':[],'explicit-stock':['--qualify-explicit-stock'],'color-only':['--qualify-final-hud-layer'],'single-target':['--qualify-final-hud-local']}
rows={};failed=[]
for observed in (0,1):
 for hour in (12,23):
  for mode,flags in modes.items():
   dest=out/(mode+'-'+str(hour)+'-'+str(observed));dest.mkdir()
   env={**os.environ,'HARBOR_UNMARKED_PHASES':'1','HARBOR_HOST_OUTPUT':str(dest),'HARBOR_FIXED_HOUR':str(hour)}
   env.pop('HARBOR_WINDOW_WITNESS',None);env.pop('HARBOR_METAL_WEAK_LEDGER',None)
   if observed:env['HARBOR_METAL_WEAK_LEDGER']='1'
   # The marked/interaction proofs retain debug validation. Unmarked figures run the
   # shipping driver (no debug layer); both sides are compared only within this run.
   env['MTL_DEBUG_LAYER']='0'
   with (dest/'console.txt').open('w') as stream:
    proc=subprocess.Popen([exe,'+set','cl_harborAudio','0',*flags],env=env,stdout=stream,stderr=subprocess.STDOUT);previous=None
    try:
     for i,stage in enumerate(stages):
      req=dest/f'ordinary-{i}.want';seen=dest/f'ordinary-{i}.seen';t=time.monotonic();last=None
      while time.monotonic()-t<65 and proc.poll() is None:
       if not req.exists():time.sleep(.02);continue
       window=int(req.read_text());assert window>0
       temp=dest/'phase.tmp.png';temp.unlink(missing_ok=True)
       shot=subprocess.run(['/usr/sbin/screencapture','-x','-o','-l'+str(window),str(temp)],capture_output=True,timeout=8)
       if shot.returncode or not temp.exists():continue
       with Image.open(temp) as im: a=np.asarray(im.convert('RGB'))[36:,:].copy()
       assert a.shape[1]==1024 and 625<=a.shape[0]<=645,(i,a.shape)
       if len(np.unique(a[15:-15:9,10:-10:9,:].reshape(-1,3),axis=0))<85:continue
       if previous is not None and i in (1,2,3,4,5,6) and np.mean(np.max(np.abs(a.astype('int16')-previous.astype('int16')),axis=2)>12)<.19:continue
       last=a;previous=a;break
      if last is None:raise AssertionError((i,stage,'owned visible native phase not acknowledged'))
      if i in (0,1,7):im=Image.fromarray(last);im.thumbnail((512,320));im.save(dest/f'{stage}-public.jpg',quality=90)
      temp.unlink(missing_ok=True);seen.write_text('owned-window phase observed\n')
     assert proc.wait(timeout=20)==0
     for i,stage in enumerate(stages):
      x=json.loads((dest/(stage+'-process.json')).read_text());key=f'{observed}/{hour}/{mode}/{stage}'
      assert not x['windowServerDistinctIDs'] and x['stageTicks']==(180 if i==7 else 90)
      assert (x['width'],x['height'],x['drawableWidth'],x['drawableHeight'])==(1024,640,1024,640)
      assert x['activeNPCs'] and x['drawnFrames']>=88*(i+1) and x['lastFrameIntervals']['n']>=80
      assert (dest/(stage+'.json')).exists()==bool(observed)
      if flags:assert x['submissions']>=88*(i+1) and x['displayCallbacks']>=88*(i+1)
      if mode!='current':
       b=rows[f'{observed}/{hour}/current/{stage}']
       for k in ('width','height','drawableWidth','drawableHeight','cameraX','cameraZ','activeCars','activeNPCs','simulation'):
        assert x[k]==b[k],(k,x[k],b[k])
      rows[key]=x
     print('CLEAN',observed,hour,mode,'A1',*[rows[f'{observed}/{hour}/{mode}/A1'][k] for k in ('physical','device','mallocLive')],flush=True)
    except Exception as e:
     failed.append([observed,hour,mode,repr(e),(dest/'console.txt').read_text()[-500:]]);print('REJECT',failed[-1],flush=True)
    finally:
     if proc.poll() is None:proc.kill();proc.wait()
(out/'normal-host.json').write_text(json.dumps({'labels':'frozen input + one window screenshot/phase, no added HUD symbols or continuous capture','phases':rows,'failed':failed},indent=2))
assert not failed,failed
