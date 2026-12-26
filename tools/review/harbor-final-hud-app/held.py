"""Independent, visible, matched game windows: original HUD, unchanged world alone, restored HUD."""
from release_profile import profile,verify
from pathlib import Path
import numpy as np
from PIL import Image
import hashlib,json,os,subprocess,time,itertools
exe='build/HarborDistrict.app/Contents/MacOS/KestrelFrontier'
out=Path('one-way-results').resolve();out.mkdir(exist_ok=True)
def wait(p,fn,sec=42):
 end=time.monotonic()+sec
 while time.monotonic()<end:
  assert p.poll() is None,('premature native exit',p.returncode)
  if fn():return
  time.sleep(.025)
 try:subprocess.run(['/usr/bin/sample',str(p.pid),'1','-file',str(out/f'timeout-{p.pid}.sample.txt')],timeout=8,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
 except (OSError,subprocess.TimeoutExpired):pass
 raise AssertionError('real held frame timed out; process sample saved if permitted')
def screen(p,w,folder,accept):
 name=folder/'now.tmp.png';result=[]
 def attempt():
  name.unlink(missing_ok=True)
  c=subprocess.run(['/usr/sbin/screencapture','-x','-o','-l'+str(w),str(name)],capture_output=True,timeout=8)
  if c.returncode or not name.exists():return False
  with Image.open(name) as im: a=np.asarray(im.convert('RGB'))
  if a.shape!=(668,1024,3):return False
  a=a[-640:].copy()
  if len(np.unique(a[40:-20:8,20:-20:8].reshape(-1,3),axis=0))<85 or not accept(a):return False
  result.append(a);return True
 wait(p,attempt);name.unlink(missing_ok=True);return result[0]
def diff(a,b):
 v=np.max(np.abs(a.astype(np.int16)-b.astype(np.int16)),axis=2)
 return {'max':int(v.max()),'p99':float(np.percentile(v,99)),'mean':float(np.abs(a.astype(np.int16)-b.astype(np.int16)).mean()),'over8':int((v>8).sum()),'xy':np.argwhere(v>8)[:10,::-1].tolist()}

results={}; failures={}
# Each app uses the authentic signed release presenter with the same packaged city,
# positive startup and independently visible window, never a detached render.
for mode,held in [('source',True),('control',True),('source',False),('control',False),('retry',True)]:
 tag=mode+'-'+('held'if held else 'moving');dest=out/tag;dest.mkdir()
 env={**profile('direct'),'HARBOR_ONEWAY':'1','HARBOR_HUD_WORLD_CONTROL':'1','HARBOR_UNMARKED_PHASES':'1','HARBOR_HOST_OUTPUT':str(dest),'HARBOR_FIXED_HOUR':'12','MTL_DEBUG_LAYER':'0'}
 if mode!='control':env['HUD_QA_ENCODER']='1'
 if mode=='retry':env['HUD_QA_FAIL_FALLBACK_ALLOCATION']='1'
 if held:env['HARBOR_HOLD_WORLD']='1'
 with (dest/'console.txt').open('w')as f:
  proc=subprocess.Popen([exe,'+set','cl_harborAudio','0'],env=env,stdout=f,stderr=subprocess.STDOUT)
  try:
   w=dest/'ordinary-0.want';wait(proc,w.exists,75);window=int(w.read_text());first=screen(proc,window,dest,lambda a:True);Image.fromarray(first).save(dest/'first.png')
   if held:
    (dest/'arm').write_text('trigger real one-way failure at the current held tick and original dimensions\n')
    wait(proc,(dest/'continued.ready').exists)
    transferred=screen(proc,window,dest,lambda a:True);Image.fromarray(transferred).save(dest/'continued.png')
    comparison=diff(first,transferred)
    assert comparison['max']<=8 and comparison['p99']<=1 and comparison['mean']<=.20,comparison
   (dest/'ordinary-0.seen').write_text('independently observed phase zero\n')
   if not held:wait(proc,(dest/'continued.ready').exists)
   w=dest/'ordinary-1.want';wait(proc,w.exists,60);window=int(w.read_text())
   def phaseB(a):return float((np.max(np.abs(a.astype(np.int16)-first),axis=2)>12).mean())>.19
   b=screen(proc,window,dest,phaseB);Image.fromarray(b).save(dest/'second.png');(dest/'ordinary-1.seen').write_text('independently observed phase one\n')
   assert proc.wait(timeout=45)==0
   log=(dest/'console.txt').read_text()
   assert log.count('RELEASE_BACKEND direct\n')==1
   assert log.count('ONEWAY trigger')==1
   assert ('QA_RECOVERED_INTACT updates=1 world=1' in log)==(mode=='source')
   assert ('QA_RECOVERED_GPU_OK' in log)==(mode=='source')
   assert log.count('QA_FALLBACK_COLOR_ALLOCATION_FAILED')==int(mode=='retry')
   assert ('ONEWAY public late encoder path' in log)==(mode!='control')
   states=[json.loads((dest/(n+'-process.json')).read_bytes())for n in ('A0','B1')]
   assert all(v['stageTicks']==90 and v['drawableWidth']==1024 and v['drawableHeight']==640 and v['activeCars'] and v['activeNPCs']for v in states)
   results[tag]={'presentedAfterTransfer':True,'sameTickWholeWindow':diff(first,transferred)if held else None,'stageTs':[v['simulation']for v in states],'cars':[v['activeCars']for v in states],'actors':[v['activeNPCs']for v in states]}
  except Exception as e:
   failures[tag]=str(e);results[tag]={'presentedAfterTransfer':False,'error':str(e)}
  finally:
   if proc.poll() is None:proc.kill();proc.wait()
 print('GENUINE NORMAL-SIZE ONE-WAY',tag,results[tag],flush=True)
(out/'one-way-native.json').write_text(json.dumps(results,indent=2))
assert not failures,failures
