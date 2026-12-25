"""Public, QA-only; never alters actual geometry, UV or shipping material code."""
from pathlib import Path
from PIL import Image,ImageDraw
import sys,json,math,statistics
import numpy as np
def invent(root):
 d=json.loads((root/'density.json').read_text()); picks=[]
 for kind in ['facades','bays','panels','shared']:
  ordered=sorted([(n,v) for n,v in d.items() if v['class']==kind],key=lambda q:q[1]['projectedPixelsPerTexel'])
  if not ordered:continue
  # Different textures at low/median/high observed source demand, not selected by image result.
  indexes=sorted(set([0,len(ordered)//2,len(ordered)-1]))
  for i in indexes:
   n,v=ordered[i];picks.append([n[:-4],*v['eye'],*v['aim']])
 print('sites',[(r[0],round(d[r[0]+'.jpg']['projectedPixelsPerTexel'],2))for r in picks])
 assert len(picks)>=6;picks.extend([['boardwalk',862,1.8,-426,849,1.50,-405],['working-road',-566,2.42,-141.16,-585,.91,-143.80]])
 (root/'sites.json').write_text(json.dumps(picks,indent=2))
def make(assets,table,out):
 out.mkdir(parents=True,exist_ok=True)
 for n,(w,h,kind) in json.loads(table.read_text()).items():
  with Image.open(assets/n) as im:
   assert im.size==(w,h),n
   kw={'icc_profile':im.info['icc_profile']} if im.info.get('icc_profile')else{}
   im.resize((max(1,round(w/2)),max(1,round(h/2))),Image.Resampling.LANCZOS).save(out/n,quality=95,subsampling=0,optimize=False,**kw)
def verify(root):
 sites=json.loads((root/'sites.json').read_text());d=json.loads((root/'density.json').read_text()); report=[]
 canvas=Image.new('RGB',(960,len(sites)*258),(26,33,40)); pen=ImageDraw.Draw(canvas)
 stats=lambda diff:dict(psnr=round(10*math.log10(255**2/max(.000001,np.mean(diff*diff))),2),mae=round(abs(diff).mean(),3),p99=int(np.percentile(abs(diff),99)))
 def logs(which):
  rows={}
  for l in (root/which/'log.txt').read_text().splitlines():
   p=l.split()
   if p[:1]==['LEDGER']:rows[p[1]]={k:float(v)for k,v in (z.split('=') for z in p[2:])}
  return rows
 la,lb=logs('control'),logs('half')
 for i,row in enumerate(sites):
  n=row[0];a,b=(np.fromfile(root/p/(n+'.rgba'),dtype='uint8').reshape((720,1280,4))[:,:,:3]for p in ('control','half'))
  assert all(la[n][k]==lb[n][k]for k in ('npcs','cars','primitives','time')) and min(a.std(),b.std())>8,n
  diff=a.astype('float64')-b.astype('float64')
  # Right panel = actual central detail, not rescaled screenshot; consider it a witness only where pixels change.
  crop=(500,248,780,472);x,y,x2,y2=crop
  m=dict(name=n,full=stats(diff),crop=stats(diff[y:y2,x:x2]),changedCentralPixels=int(np.any(a[y:y2,x:x2]!=b[y:y2,x:x2],axis=2).sum()),geometry=d.get(n+'.jpg'),baseline=la[n],half=lb[n])
  for j,im in enumerate((a,b)):
   frame=Image.fromarray(im);fx=j*480;fy=i*258;canvas.paste(frame.resize((240,135)),(fx,fy+26));canvas.paste(frame.crop(crop).resize((224,179)),(fx+250,fy+26));pen.text((fx+3,fy+4),str(n)+' '+('original' if j==0 else 'half'),fill='white')
  report.append(m);print('DENSITYVIEW',n,m['full'],m['crop'],m['changedCentralPixels'])
 (root/'density-native.json').write_text(json.dumps(report,indent=2));canvas.save(root/'density-native-comparison.jpg',quality=94)
if __name__=='__main__': {'sites':invent,'cook':make,'verify':verify}[sys.argv[1]](*map(Path,sys.argv[2:]))
