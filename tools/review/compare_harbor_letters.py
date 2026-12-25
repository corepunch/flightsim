from pathlib import Path
import math,json
import numpy as np
from PIL import Image,ImageDraw
def view(p):return np.fromfile(p,dtype=np.uint8).reshape((360,640,4))[:,:,:3].astype(float)
def metrics(x,y):return {'psnr':round(10*math.log10(255**2/max(.000001,((x-y)**2).mean())),2),'mae':round(abs(x-y).mean(),2),'p99':int(np.percentile(abs(x-y),99))}
o=Path('results');src=[np.array(Image.open(o/m/'atlas.png').convert('RGBA'))[:,:,3]/255 for m in ['control','candidate']]
cells=[];borders=0
for y in range(7):
 for x in range(16):
  masks=[a[y*c:(y+1)*c,x*c:(x+1)*c] for a,c in zip(src,(48,32))]
  cov=np.array([v.mean() for v in masks]); assert (cov.min()>0)==(cov.max()>0),(x,y,cov)
  if cov.max()==0:continue
  centers=[]
  for a in masks:
   yy,xx=np.indices(a.shape);centers.append(np.array([np.sum(a*(.5+xx)),np.sum(a*(.5+yy))])/a.sum()/len(a))
  shift=np.linalg.norm(centers[0]-centers[1]);cells.append([x,y,*cov.tolist(),float(shift)])
rows=[];page=[]
for p in sorted((o/'control').glob('*-ink.rgba')):
 name=p.name.removesuffix('-ink.rgba');data=[view(o/m/(name+'-'+v+'.rgba')) for m in ('control','candidate') for v in ('ink','blank')];a,b,c,d=data
 assert np.array_equal(b,d),name+' unchanged sign shell'
 diff=[abs(x-y).max(2) for x,y in [(a,b),(c,d)]]; mask=np.maximum(*diff)>3
 assert all(np.count_nonzero(v>6)>6 for v in diff),name+' no visible ink'
 yy,xx=np.where(mask);bounds=(max(0,xx.min()-3),max(0,yy.min()-3),min(640,xx.max()+4),min(360,yy.max()+4))
 for v in (a,c):
  im=Image.fromarray(v.astype('uint8')).crop(bounds);im.thumbnail((340,110));page.append(im)
 counts=[int(np.count_nonzero(v>6)) for v in diff]; rows.append(dict(name=name,pixels=counts,visiblePixelsRatio=round(counts[1]/counts[0],3),wholeFrame=metrics(a,c),letterPixels=metrics(a[mask],c[mask])))
im=Image.new('RGB',(700,len(rows)*135),(22,26,32));draw=ImageDraw.Draw(im)
for i,r in enumerate(rows):
 print('LETTER',r)
 for j in (0,1):im.paste(page[2*i+j],(j*350+5,i*135+17));draw.text((j*350+5,i*135+2),r['name']+(' current' if j==0 else ' sized'),fill='white')
im.save(o/'native-wayfinding-letters.jpg',quality=97)
(o/'letter-size.json').write_text(json.dumps({'glyphs':cells,'rendered':rows},indent=1))
print('OCCUPIED',len(cells),'MAX CENTER SHIFT',max(v[-1] for v in cells));assert len(cells)>=109
assert len(rows)>=9 and all(.80<r['visiblePixelsRatio']<1.20 for r in rows) and max(v[-1] for v in cells)<.045
