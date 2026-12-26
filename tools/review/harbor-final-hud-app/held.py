"""Independent, visible, matched game windows: original HUD, unchanged world alone, restored HUD."""
from release_profile import profile,verify
from pathlib import Path
import numpy as np
from PIL import Image
import hashlib,json,os,subprocess,time,itertools
exe='build/HarborDistrict.app/Contents/MacOS/KestrelFrontier'
out=Path('same-world-results').resolve();out.mkdir(exist_ok=True)
def wait(p,fn,sec=70):
 end=time.monotonic()+sec
 while time.monotonic()<end:
  assert p.poll() is None,('premature native exit',p.returncode)
  if fn():return
  time.sleep(.025)
 raise AssertionError('real held frame timed out')
def sample_timeout(proc, dest):
 if proc.poll() is not None:return
 report=dest/'renderer-sample.txt'
 try:
  result=subprocess.run(['/usr/bin/sample',str(proc.pid),'5','10','-file',str(report)],capture_output=True,text=True,timeout=20)
  (dest/'renderer-sample-command.txt').write_text(f'pid={proc.pid} returncode={result.returncode}\n{result.stdout}{result.stderr}')
 except (OSError,subprocess.TimeoutExpired) as error:
  (dest/'renderer-sample-command.txt').write_text(f'pid={proc.pid} {error}\n')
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
results={};rejections=[];ledger={};profiles=[(h,first)for h in(12,23)for first in ('direct','stock')]
for rep in range(2):
 for hour,firstMode in (profiles if rep==0 else profiles[::-1]):
  tag=f'{hour}-{firstMode}-{rep}';dest=out/tag;dest.mkdir()
  env={**profile('direct'),'HARBOR_HUD_WORLD_CONTROL':'1','HARBOR_HUD_PAIRED_PATH':'1','HARBOR_UNMARKED_PHASES':'1','HARBOR_HOST_OUTPUT':str(dest),'HARBOR_FIXED_HOUR':str(hour),'MTL_DEBUG_LAYER':'0'}
  if firstMode=='stock':env['HARBOR_HUD_QA_STOCK_FIRST']='1'
  with (dest/'console.txt').open('w')as f:
   proc=subprocess.Popen([exe,'+set','cl_harborAudio','0'],env=env,stdout=f,stderr=subprocess.STDOUT)
   try:
    snapshots=[];perProc={}
    for phase in range(2):
     want=dest/f'ordinary-{phase}.want';wait(proc,want.exists);win=int(want.read_text());assert win>0
     def phaseSeen(a):
      if phase==0:return True
      return np.mean(np.max(np.abs(a.astype(np.int16)-snapshots[0].astype(np.int16)),axis=2)>12)>.19
     initial=screen(proc,win,dest,phaseSeen);snapshots.append(initial);Image.fromarray(initial).save(dest/f'{phase}-first.png')
     # Measure original image and all subsequent images exactly once; first accepted full,
     # nonblank, native game frame after six independently completed drawable callbacks.
     prefix=dest/f'pair-{phase}-switch.request';prefix.write_text('switch same native scene and game tick\n')
     wait(proc,(dest/f'pair-{phase}-changed.ready').exists);alt=screen(proc,win,dest,phaseSeen);Image.fromarray(alt).save(dest/f'{phase}-alternate.png')
     (dest/f'pair-{phase}-restore.request').write_text('restore same native scene and game tick\n')
     wait(proc,(dest/f'pair-{phase}-restored.ready').exists);restored=screen(proc,win,dest,phaseSeen);Image.fromarray(restored).save(dest/f'{phase}-restored.png')
     pairs={'original:alternate':diff(initial,alt),'alternate:restored':diff(alt,restored),'original:restored':diff(initial,restored)}
     perProc[str(phase)]={'strict':pairs,'vanPixel':[x[271,590].tolist()for x in(initial,alt,restored)],
       'hashes':[hashlib.sha256(x.tobytes()).hexdigest()for x in(initial,alt,restored)]}
     for label,v in pairs.items():
      if v['max']>8 or v['p99']>1 or v['mean']>.20:rejections.append([tag,phase,label,v])
     print('SAME PROCESS',tag,phase,pairs,perProc[str(phase)]['vanPixel'],flush=True)
     (dest/f'ordinary-{phase}.seen').write_text('three independently observed real displayed game frames\n')
    assert proc.wait(timeout=45)==0
    verify('direct',dest);log=(dest/'console.txt').read_text();assert 'FAILED' not in log and log.count('SAME_WORLD_SWITCH stock')>=2 and log.count('SAME_WORLD_SWITCH direct')>=2
    for phase,name in enumerate(('A0','B1')):
     state=json.loads((dest/(name+'-process.json')).read_bytes());k=f'{hour}/{name}'
     stats={k:state[k] for k in ('width','height','drawableWidth','drawableHeight','cameraX','cameraZ','activeCars','activeNPCs','simulation','stageTicks')}
     if k not in ledger:ledger[k]=stats
     else:assert stats==ledger[k],(tag,k,stats,ledger[k])
     assert stats['stageTicks']==90 and stats['activeCars'] and stats['activeNPCs']
    results[tag]=perProc
   except (AssertionError,subprocess.TimeoutExpired):
    sample_timeout(proc,dest)
    raise
   finally:
    if proc.poll() is None:proc.kill();proc.wait()
# Preserve the strict original independent-process receipts rather than accepting
# stock differences or a mask. No GPU footprint/timing claim from retained test owners.
(out/'same-world-composers.json').write_text(json.dumps({'qualifiedMeaning':'Equal native scene, camera, Metal queue, view/layer, HUD and game state; two alternative genuine release HUD algorithms; quantitative entire real presented window, no drawn QA markers. Independent-process original raw tests are separate.','pairs':results,'sameTick':ledger,'failures':rejections},indent=1))
print('Same-process actual 48 display pairs:',48-len(rejections),'passed;',len(rejections),'failed',flush=True)
assert not rejections,rejections
