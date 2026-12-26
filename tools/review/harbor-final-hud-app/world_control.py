"""Independent, visible, matched game windows: original HUD, unchanged world alone, restored HUD."""
from release_profile import profile,verify
from pathlib import Path
import numpy as np
from PIL import Image
import hashlib,json,os,subprocess,time,itertools
exe='build/HarborDistrict.app/Contents/MacOS/KestrelFrontier'
out=Path('held-world-results').resolve();out.mkdir(exist_ok=True)
def wait(p,fn,sec=70):
 end=time.monotonic()+sec
 while time.monotonic()<end:
  assert p.poll() is None,('premature native exit',p.returncode)
  if fn():return
  time.sleep(.025)
 raise AssertionError('real held frame timed out')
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
results={};rejections=[];stat={}
for rep in range(6):
 for mode in (('stock','direct') if rep%2==0 else ('direct','stock')):
  dest=out/(mode+str(rep));dest.mkdir()
  env={**profile(mode),'HARBOR_HUD_WORLD_CONTROL':'1','HARBOR_UNMARKED_PHASES':'1','HARBOR_HOST_OUTPUT':str(dest),'HARBOR_FIXED_HOUR':'23','MTL_DEBUG_LAYER':'0'}
  with (dest/'console.txt').open('w')as f:
   proc=subprocess.Popen([exe,'+set','cl_harborAudio','0'],env=env,stdout=f,stderr=subprocess.STDOUT)
   try:
    for stage in range(2):
     want=dest/f'ordinary-{stage}.want';wait(proc,want.exists);win=int(want.read_text());assert win>0
     if stage==0:
      start=screen(proc,win,dest,lambda a:True);(dest/'ordinary-0.seen').write_text('real initial A0 observed\n');continue
     first=screen(proc,win,dest,lambda a:np.mean(np.max(np.abs(a.astype('int16')-start.astype('int16')),2)>12)>.19)
    Image.fromarray(first).save(dest/'normal.png')
    (dest/'hide-hud.request').write_text('original already recorded\n')
    wait(proc,(dest/'world-only.ready').exists)
    # Require the actual radar to visibly disappear rather than trusting a CPU flag.
    roi=(slice(455,630),slice(10,185))
    bare=screen(proc,win,dest,lambda a:np.mean(np.max(np.abs(a[roi].astype('int16')-first[roi].astype('int16')),2)>12)>.15)
    Image.fromarray(bare).save(dest/'world-only.png')
    (dest/'restore-hud.request').write_text('same held tick\n')
    wait(proc,(dest/'restored-hud.ready').exists)
    restored=screen(proc,win,dest,lambda a:np.mean(np.max(np.abs(a[roi].astype('int16')-bare[roi].astype('int16')),2)>12)>.15)
    Image.fromarray(restored).save(dest/'restored.png');(dest/'ordinary-1.seen').write_text('all three original frames independently observed\n')
    assert proc.wait(timeout=45)==0
    verify(mode,dest)
    state=json.loads((dest/'B1-process.json').read_bytes());a0=json.loads((dest/'A0-process.json').read_bytes())
    for k in ('width','height','drawableWidth','drawableHeight','cameraX','cameraZ','activeCars','activeNPCs','simulation','stageTicks'):
     key='matched/'+k
     if key not in stat:stat[key]=state[k]
     else:assert state[k]==stat[key],(k,state[k],stat[key])
    assert state['stageTicks']==90 and state['simulation']>a0['simulation'] and state['activeCars'] and state['activeNPCs']
    named=[('normal',first),('world',bare),('restored',restored)]
    rays=json.loads((dest/'night-van-ray.json').read_bytes())
    q={'pixel':{k:a[271,590].tolist() for k,a in named},'radarVisibilityFraction':float(np.mean(np.max(np.abs(bare[roi].astype('int16')-first[roi].astype('int16')),2)>12)), 'wholeNormalRestored':diff(first,restored),'worldAddress':rays['rays'][0]['visibleVehicleRay'][:9],
       'fullHashes':{k:hashlib.sha256(a.tobytes()).hexdigest()for k,a in named}}
    results[mode+str(rep)]=q
    if q['wholeNormalRestored']['max']>8 or q['wholeNormalRestored']['p99']>1 or q['wholeNormalRestored']['mean']>.20:rejections.append([mode,rep,'same process restore',q['wholeNormalRestored']])
    print('HELD',mode,rep,q['pixel'],'restore',q['wholeNormalRestored'],'radar',q['radarVisibilityFraction'],'nearest',q['worldAddress'][:2],flush=True)
   finally:
    if proc.poll() is None:proc.kill();proc.wait()
# Report the original cross-process failures separately and without any pixel mask;
# this is an owner discrimination, not a way to turn that strict test green.
for phase in ('normal','world-only','restored'):
 frames={k:np.asarray(Image.open(out/k/(phase+'.png')).convert('RGB')) for k in results}
 pairs={f'{a}/{b}':diff(frames[a],frames[b])for a,b in itertools.combinations(frames,2)}
 (out/(phase+'-all66.json')).write_text(json.dumps(pairs,indent=1))
 print('STRICT',phase,'original pairs rejected',sum(v['max']>8 or v['p99']>1 or v['mean']>.20 for v in pairs.values()),'of',len(pairs),flush=True)
(out/'held-proof.json').write_text(json.dumps({'qualifiedMeaning':'Causal isolation of preexisting source variability; full original cross-process visual gating is separate and has NOT been waived.','results':results,'sameProcessFailures':rejections,'sameNativeGameMetadata':stat},indent=1))
assert not rejections,rejections
