"""Fresh real game sessions: no on-screen QA symbols, no continuous screencapture.
One independent screenshot per phase, frozen only after the actual matched input ticks.
Ledger-free mode has no weak records/resource swizzles, so its physical footprint
measures the ordinary host rather than the observer's tables. Platform metrics overlap.
"""
import json,os,subprocess,time
from pathlib import Path
import numpy as np
from PIL import Image
from release_profile import profile,verify
out=Path('release-results').resolve();out.mkdir(exist_ok=True)
exe='build/HarborDistrict.app/Contents/MacOS/KestrelFrontier'
stages=('A0','B1','A1','B2','A2','B3','A3','settled')
modes={'stock':[],'direct':[]}
rows={};failed=[]
for repeat in range(2):
 observed=0
 for hour in (12,23):
  for mode,flags in modes.items():
   dest=out/(mode+'-'+str(hour)+'-'+str(repeat));dest.mkdir()
   env={**profile(mode),'HARBOR_UNMARKED_PHASES':'1','HARBOR_HOST_OUTPUT':str(dest),'HARBOR_FIXED_HOUR':str(hour)}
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
       with Image.open(temp) as im: raw=np.asarray(im.convert('RGB'))
       assert raw.shape==(668,1024,3),(i,raw.shape)
       a=raw[-640:].copy();assert a.shape==(640,1024,3)
       if len(np.unique(a[15:-15:9,10:-10:9,:].reshape(-1,3),axis=0))<85:continue
       if previous is not None and i in (1,2,3,4,5,6) and np.mean(np.max(np.abs(a.astype('int16')-previous.astype('int16')),axis=2)>12)<.19:continue
       last=a;previous=a;break
      if last is None:raise AssertionError((i,stage,'owned visible native phase not acknowledged'))
      Image.fromarray(last).save(dest/f'{stage}-full.png')
      if hour==23 and stage=='B1':
       # Retain ALL independently acquired real frames at the same fixed tick. Never
       # select a prettier frame or replace the original first frame in the strict gate.
       extras=[];prev=last
       for j in range(6):
        time.sleep(.12)
        shot=subprocess.run(['/usr/sbin/screencapture','-x','-o','-l'+str(window),str(temp)],capture_output=True,timeout=8)
        assert not shot.returncode and temp.exists()
        with Image.open(temp) as im: a=np.asarray(im.convert('RGB'))[-640:,:,:].copy()
        assert a.shape==(640,1024,3)
        v=np.abs(a.astype(np.int16)-prev.astype(np.int16)).max(2)
        extras.append({'frame':j+1,'pixel590x271':a[271,590].tolist(),'fullMax':int(v.max()),'fullOver8':int((v>8).sum()),'changed':int((v>0).sum()),'whereOver8':np.argwhere(v>8)[:30].tolist()})
        Image.fromarray(a).save(dest/f'B1-hold-{j+1}.png');prev=a
       (dest/'B1-hold-series.json').write_text(json.dumps({'initialPixel':last[271,590].tolist(),'sixMoreVisibleFrames':extras},indent=1))
      temp.unlink(missing_ok=True);seen.write_text('owned-window phase observed\n')
     assert proc.wait(timeout=20)==0
     verify(mode,dest)
     first=json.loads((dest/'first-completion-process.json').read_text())
     assert first['drawnFrames']>=1 and first['physical']>0 and first['device']>0
     rows[f'{repeat}/{hour}/{mode}/first-completion']=first
     for i,stage in enumerate(stages):
      x=json.loads((dest/(stage+'-process.json')).read_text());key=f'{repeat}/{hour}/{mode}/{stage}'
      assert not x['windowServerDistinctIDs'] and x['stageTicks']==(180 if i==7 else 90)
      assert (x['width'],x['height'],x['drawableWidth'],x['drawableHeight'])==(1024,640,1024,640)
      assert x['activeNPCs'] and x['drawnFrames']>=88*(i+1) and x['lastFrameIntervals']['n']>=80
      assert (dest/(stage+'.json')).exists()==bool(observed)
      if mode=='direct':assert x['submissions']>=88*(i+1) and x['displayCallbacks']>=88*(i+1)
      if mode!='stock':
       b=rows[f'{repeat}/{hour}/stock/{stage}']
       for k in ('width','height','drawableWidth','drawableHeight','cameraX','cameraZ','activeCars','activeNPCs','simulation'):
        assert x[k]==b[k],(k,x[k],b[k])
      rows[key]=x
     print('CLEAN',observed,hour,mode,'A1',*[rows[f'{repeat}/{hour}/{mode}/A1'][k] for k in ('physical','device','mallocLive')],flush=True)
    except Exception as e:
     failed.append([observed,hour,mode,repr(e),(dest/'console.txt').read_text()[-500:]]);print('REJECT',failed[-1],flush=True)
    finally:
     if proc.poll() is None:proc.kill();proc.wait()
(out/'normal-host.json').write_text(json.dumps({'labels':'frozen input + one window screenshot/phase, no added HUD symbols or continuous capture','phases':rows,'failed':failed},indent=2))
assert not failed,failed

# No video format, JPEG, resizing, color threshold mask, mouse crop, or image registration.
# Compare the entire 1024x640 actual WindowServer content after the same 90/180 real ticks.
import itertools
frames={};rejections=[]
for hour in (12,23):
 for stage in stages:
  images={f'{m}{r}':np.array(Image.open(out/f'{m}-{hour}-{r}'/f'{stage}-full.png').convert('RGB')).astype('int16') for m in modes for r in range(2)}
  per={}
  for n,m in itertools.combinations(images,2):
   a,b=images[n],images[m];d=np.abs(a-b);mx=d.max(2);where=np.argwhere(mx>8)
   stats={'mean':float(d.mean()),'p99':float(np.percentile(mx,99)),'max':int(mx.max()),'over8':int(len(where)),'first_outliers_yx':where[:12].tolist()}
   per[n+'/'+m]=stats
   if stats['mean']>.20 or stats['p99']>1 or stats['max']>8:rejections.append([hour,stage,n,m,stats])
  frames[f'{hour}/{stage}']=per
(out/'full-window-pixel-comparison.json').write_text(json.dumps({'dimensions':[1024,640],'pixels_per_comparison':655360,'frames':frames,'rejections':rejections},indent=1))
if rejections:raise AssertionError(('true full-res OS window drift',rejections[:2]))
print('PASS 8 independent release-form day/night routes; 96 complete native full-window comparisons incl A/A, B/B and A/B')
