"""Normal real AppKit event loop. External process reads only the tested application's window."""
import hashlib,json,os,subprocess,time
from pathlib import Path
import numpy as np
from PIL import Image
from release_profile import profile,verify
out=Path('release-events').resolve();out.mkdir(exist_ok=True)
exe='build/HarborDistrict.app/Contents/MacOS/KestrelFrontier'
stages=['street-normal','real-keyboard-map','real-pointer-waypoint','native-map-zoom','native-map-drag','native-odd-map','native-map-restored','real-resume-street','native-odd-street','native-compact-reopen','native-compact-resume']
modes={k:[] for k in ('stock','direct','missing','unsupported','preflight','encoder')}
summary={}
def take(path,req):
 t=path.with_suffix('.tmp.png');q=subprocess.run(['/usr/sbin/screencapture','-x','-o','-l'+str(req['id']),str(t)],capture_output=True,timeout=5)
 if q.returncode or not t.is_file():return None
 with Image.open(t) as im: a=np.asarray(im.convert('RGB')).copy()
 h,w=a.shape[:2];sw,sh=round(req['outerW']*req['scale']),round(req['outerH']*req['scale'])
 if (w,h)!=(sw,sh):return None
 if len(np.unique(a[45:-20:8,20:-20:8].reshape(-1,3),axis=0))<85:return None
 return a
def delta(a,b):
 if a is None or a.shape!=b.shape:return 1.
 return (np.max(np.abs(a.astype('int16')-b.astype('int16')),axis=2)>12).mean()
for mode,flags in modes.items():
 dest=out/mode;dest.mkdir(exist_ok=True);summary[mode]={};last=None
 env={**profile(mode),'HARBOR_WINDOW_INTERACTION':str(dest),'MTL_DEBUG_LAYER':'1'}
 with (dest/'console.txt').open('w') as stream:
  proc=subprocess.Popen([exe,'+set','cl_harborAudio','0',*flags],env=env,stdout=stream,stderr=subprocess.STDOUT)
  try:
   for i,stage in enumerate(stages):
    p=dest/stage;t0=time.monotonic();count=0;good=None
    while time.monotonic()-t0<90 and proc.poll() is None:
     if not p.with_suffix('.want').exists():time.sleep(.02);continue
     req=json.loads(p.with_suffix('.want').read_text());meta=json.loads(p.with_suffix('.json').read_text())
     if req['id']<=0:raise ValueError('invalid owned window')
     a=take(p,req)
     if a is None:continue
     # Don't accidentally save a previous phase's still-visible WindowServer drawable.
     changed=delta(last,a)
     minimum={'real-keyboard-map':.1,'real-pointer-waypoint':.00015,'native-map-zoom':.025,'native-map-drag':.001,'native-compact-reopen':.1,'native-compact-resume':.1,'real-resume-street':.1}.get(stage,0)
     if changed<minimum:continue
     if stage in ('native-odd-map','native-odd-street') and (req['contentW'],req['contentH'])!=(837,547):continue
     count+=1
     if count<3:continue
     good=a;summary[mode][stage]={**meta,'actualWindowPixels':[a.shape[1],a.shape[0]],'actualContentPoints':[req['contentW'],req['contentH']],'realPixelChangeFraction':float(changed),'decodedSha':hashlib.sha256(a.tobytes()).hexdigest()}
     Image.fromarray(a).save(p.with_suffix('.png'));p.with_suffix('.tmp.png').unlink(missing_ok=True)
     p.with_suffix('.seen').write_text('external owned-window pixels verified\n');last=a;break
    if good is None:raise AssertionError((mode,stage,'real AppKit pointer/resize or WindowServer output not verified',proc.poll(),(dest/'console.txt').read_text()[-2100:]))
   assert proc.wait(timeout=15)==0 and 'PASS actual Cocoa keyboard' in (dest/'console.txt').read_text()
   verify(mode,dest)
  finally:
   if proc.poll() is None:proc.kill();proc.wait()
for stage in stages:
 for mode in ('direct','missing','unsupported','preflight','encoder'):
  x=summary['stock'][stage];y=summary[mode][stage]
  for k in ('mapOpen','hasPin','actualContentPoints','actualWindowPixels','renderWidth','renderHeight','hudWidth','hudHeight'):assert x[k]==y[k],(stage,mode,k,x[k],y[k])
  if x['hasPin']:assert abs(x['pinX']-y['pinX'])<3 and abs(x['pinY']-y['pinY'])<3
  if x['mapOpen']:
   with Image.open(out/'stock'/(stage+'.png')) as im:a=np.asarray(im.convert('RGB'))[-x['renderHeight']:,:,:].astype('int16')
   with Image.open(out/mode/(stage+'.png')) as im:b=np.asarray(im.convert('RGB'))[-x['renderHeight']:,:,:].astype('int16')
   d=np.abs(a-b);mean=float(d.mean());strong=float((d.max(2)>8).mean())
   y['vStockMean']=mean;y['vStockFractionOver8']=strong
   # Deliberately normal unfrozen games; HUD pixel fidelity also has a separately controlled exact fixed-tick capture.
   assert mean<2 and strong<.035,(stage,mode,mean,strong)
(out/'actual-normal-interaction.json').write_text(json.dumps(summary,indent=2))
print('PASS 6 real native backend conditions, 66 owned full-window captures, keyboard/pointer, route/zoom, odd-resize/resume')
