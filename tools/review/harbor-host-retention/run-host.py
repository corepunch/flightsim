from pathlib import Path
import os,json,subprocess
root=Path('results').absolute();show='build/HarborDistrict.app/Contents/MacOS/KestrelFrontier'
for name,hour,weak,stationary in [('day-travel',12,False,False),('day-travel-weak',12,True,False),('day-stationary',12,False,True),('night-travel',23,False,False)]:
 d=root/('host-'+name);d.mkdir();env=os.environ.copy();env['HARBOR_HOST_OUTPUT']=str(d);env['HARBOR_FIXED_HOUR']=str(hour)
 if weak:env['HARBOR_METAL_WEAK_LEDGER']='1'
 if stationary:env['HARBOR_STATIONARY']='1'
 with open(d/'console.txt','w') as f:
  try:r=subprocess.run([show,'+set','cl_harborAudio','0'],env=env,stdout=f,stderr=subprocess.STDOUT,timeout=240)
  except subprocess.TimeoutExpired:
   print((d/'console.txt').read_text()[-8000:],flush=True);raise
 print('PRODUCT',name,r.returncode,(d/'console.txt').read_text()[-1800:],flush=True)
 g=[json.loads((d/(p+'-process.json')).read_text()) for p in ['A0','B1','A1','B2','A2','B3','A3','settled']]
 assert r.returncode==0
 for i,x in enumerate(g):
  assert x['drawnFrames']>=88*(i+1) and x['activeNPCs'] and x['stageTicks']>=90
  expect=862 if stationary or i in (0,2,4,6,7) else -566
  assert abs(x['cameraX']-expect)<1,(name,i,x)
  print('HOST_MEM',name,i,*[round(x[k]/1e6,2)for k in ('device','mallocLive','physical')],x['urlCache'],flush=True)
