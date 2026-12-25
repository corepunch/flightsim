import json,re,sys,pathlib,math,statistics
P=pathlib.Path
def cams(f,d):
 rows=[['boardwalk',862,1.8,-426,849,1.50,-405],['working-road',-566,2.42,-141.16,-585,.91,-143.80]]
 a=re.findall(r'^authored-(\d+) ([-+\d. eE]+)\s+# width',f.read_text(),re.M); assert len(a)==4,a
 for i,v in a:rows.append(['wall-'+i,*map(float,v.split())])
 rows.append(['return',*rows[0][1:]])
 d.write_text(json.dumps(rows,indent=2))
def verify(root):
 from PIL import Image,ImageDraw
 import numpy as np
 data=[]
 views=json.loads((root/'cameras.json').read_text())
 page=Image.new('RGB',(800,len(views)*262*2),(24,30,36));ctx=ImageDraw.Draw(page)
 for hi,h in enumerate(['12','23']):
  d={}
  for mode in ('control','candidate'):
   f=root/(mode+'-'+h)/'log.txt'; d[mode]={}
   for line in f.read_text().splitlines():
    p=line.split()
    if p[:1]==['LEDGER']: d[mode][p[1]]={k:float(v) for k,v in (x.split('=') for x in p[2:])}
  for vi,rec in enumerate(views):
   name=rec[0];a=d['control'][name];b=d['candidate'][name];assert all(a[k]==b[k] for k in ('primitives','cars','npcs','time')),(name,a,b)
   raw=[np.fromfile(root/(mode+'-'+h)/(name+'.rgba'),dtype='uint8').reshape((480,800,4))[:,:,:3] for mode in ('control','candidate')]
   dx=raw[0].astype('float64')-raw[1].astype('float64');assert min(x.std()for x in raw)>8 and min(np.unique(x[:,:,0]).size for x in raw)>30
   stats={'psnr':round(10*math.log10(255**2/max(.000001,(dx*dx).mean())),2),'p99':int(np.percentile(abs(dx),99)),'p999':int(np.percentile(abs(dx),99.9)),'mae':round(abs(dx).mean(),4)}
   y=(vi+len(views)*hi)*262
   for side,im in enumerate(raw):
    page.paste(Image.fromarray(im).resize((400,240)),(side*400,y+18)); ctx.text((side*400+5,y+2),f'{name} {h}h {"current" if side==0 else "sized"}',fill='white')
   data.append(dict(view=name,hour=h,control=a,candidate=b,**stats))
   print('PAIR',h,name,a['gpu'],b['gpu'],a['phys'],b['phys'],stats)
 page.save(root/'matched-source-sizes.jpg',quality=95)
 (root/'matched-source-sizes.json').write_text(json.dumps(data,indent=2))
 # thresholds catch major regressions; no blanket claim of visual equality
 assert all(r['psnr']>=32 and r['p99']<=15 for r in data), 'inspect failed view'
if __name__=='__main__':
 if sys.argv[1]=='cams':cams(P(sys.argv[2]),P(sys.argv[3]))
 else:verify(P(sys.argv[2]))
