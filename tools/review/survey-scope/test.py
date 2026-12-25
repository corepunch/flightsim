"""Same public CLI, timing, rendered extents and gameplay; compare individual true PNGs."""
import csv,json,os,pathlib,subprocess
import numpy as np
from PIL import Image,ImageDraw
P=pathlib.Path
A=[862,1.8,-426,849,1.5,-405]; B=[-566,2.42,-141.16,-585,.91,-143.80]
def run(name, hour,route,mode):
 out=P('results')/(name+'-'+str(hour)+'-'+mode)
 out.mkdir(); exe=str(P('build/HarborChecks/Reviews/SurveyReview/review-'+name))
 argv=([v for i,(tag,coords) in enumerate(route) for v in [tag,*map(str,coords)]] if mode=='view' else [])
 cmd=[exe,'games/harbor-district/data/maps/smena','--'+mode,str(out),*argv]
 s=subprocess.run(cmd,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,env={**os.environ,'HARBOR_FIXED_HOUR':str(hour)})
 (out/'console.txt').write_text(s.stdout)
 if s.returncode: print(s.stdout[-4000:]);s.check_returncode()
 outdata={}
 for line in s.stdout.splitlines():
  if line.startswith('MEASURE '):
   _,k,g,m,b,p,c,n,t=line.split()
   outdata[k]={'metal':int(g),'malloc':int(m),'blocks':int(b),'physical':int(p),'cars':int(c),'npcs':int(n),'time':float(t)}
 (out/'samples.json').write_text(json.dumps(outdata,indent=2))
 return out,outdata
route=[('A0',A),('B1',B),('A1',A),('B2',B),('A2',A),('B3',B),('A3',A)]
summary={}
for hour,mode in [(12,'view'),(23,'view'),(12,'marquees'),(12,'murals')]:
 old,x=run('before',hour,route,mode);new,y=run('after',hour,route,mode)
 expected=7 if mode=='view' else (5 if mode=='marquees' else None)
 files=[p.name for p in sorted(old.glob('*.png'))]; assert files==[p.name for p in sorted(new.glob('*.png'))] and files
 assert expected is None or len(files)==expected
 stats={}
 thumbs=[]
 for f in files:
  a,b=[Image.open(d/f).convert('RGB') for d in (old,new)]
  assert a.size==b.size
  m,q=[np.array(im,dtype=np.int16) for im in (a,b)];diff=np.abs(m-q)
  assert m.std()>10 and q.std()>10
  stats[f]={'width':a.width,'height':a.height,'changedPixels':int(np.any(diff,axis=2).sum()),'MAE':round(float(diff.mean()),5),'p999':float(np.quantile(diff,.999)),'PSNR':round(float(-10*np.log10(max((diff.astype('float64')**2).mean(),1e-12)/255**2)),2)}
  a.thumbnail((320,192));b.thumbnail((320,192));thumbs+= [(f,a.copy(),b.copy())]
 board=Image.new('RGB',(640,max(1,len(files))*212))
 draw=ImageDraw.Draw(board)
 for i,(f,a,b) in enumerate(thumbs):board.paste(a,(0,i*212+18));board.paste(b,(320,i*212+18));draw.text((3,i*212+1),f+'  CURRENT   |   BOUNDED',fill='white')
 board.save('results/'+str(hour)+'-'+mode+'-pair.jpg',quality=90)
 assert set(x)==set(y) and 'closed' in x
 for k in x:
  for field in ('cars','npcs','time'): assert x[k][field]==y[k][field], (hour,k,field,x[k],y[k])
 summary[str(hour)+'-'+mode]={'before':x,'after':y,'frames':stats}
 print('RESULT',hour,mode,[(k,round(x[k]['metal']/1e6,1),round(y[k]['metal']/1e6,1)) for k in x],max(z['MAE'] for z in stats.values()),flush=True)
(P('results')/'matched.json').write_text(json.dumps(summary,indent=2))
# Guard against ineffective changes and image regressions; no asset substitution or hidden geometry.
for name,d in summary.items():
 assert all(s['MAE']<1 and s['p999']<=32 for s in d['frames'].values()),name
 if name.endswith('-view'):
  assert d['after']['A3']['physical']<d['before']['A3']['physical']-20_000_000,name
