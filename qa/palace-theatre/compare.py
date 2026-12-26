import re,sys,json,hashlib
from pathlib import Path
from PIL import Image,ImageStat,ImageDraw
import numpy as np
root=Path(sys.argv[1]);records=[];board=[]
for light in ('day','night'):
 A=root/(light+'-old');B=root/(light+'-new')
 oldlog=(root/(light+'-old.log')).read_text();newlog=(root/(light+'-new.log')).read_text()
 def shots(s):return sorted(l for l in s.splitlines() if l.startswith('ACTUAL native eye '))
 assert shots(oldlog)==shots(newlog) and len(shots(oldlog))>=2
 assert sorted(p.name for p in A.glob('*.png'))==sorted(p.name for p in B.glob('*.png'))
 for p in sorted(A.glob('*.png')):
  a=Image.open(p).convert('RGB');b=Image.open(B/p.name).convert('RGB');assert a.size==b.size==(1280,768)
  ar=np.asarray(a).astype('int16');br=np.asarray(b).astype('int16');d=np.abs(br-ar).max(axis=-1)
  # Count differences in the photographed roof band. Lower traffic remains independently dynamic.
  yy,xx=np.where((d>16)&(np.indices(d.shape)[0]<530));n=len(xx)
  if light=='night' and p.name=='10-palace-theatre-house-3.png':
   # The tall PALACE sign in V1 is obscured from this real western pavement.
   # This fixed box is on the stage-house wall *below* that crown. Require
   # independent newly illuminated ink in all three horizontal sectors.
   roi=br[82:230,453:785];old=ar[82:230,453:785]
   ink=(roi.min(axis=2)>97)&((roi.max(axis=2)-roi.min(axis=2))<35)&((roi-old).min(axis=2)>50)
   counts=[int(q.sum()) for q in np.array_split(ink,3,axis=1)]
   print('actual western sidewalk, lower fly-wall ink pixels:',counts)
   assert min(counts)>=7 and sum(counts)>=45,counts
  records.append(dict(hour=light,view=p.name,changedAboveStreet=n,bbox=None if not n else [int(xx.min()),int(yy.min()),int(xx.max()),int(yy.max())]))
  if p.stem.endswith('-0'):
   board.append((light,p.stem,a,b))
 assert sum(r['changedAboveStreet']>600 for r in records if r['hour']==light)>=2
w,h=600,360;canvas=Image.new('RGB',(w*2,(h+27)*len(board)),(21,27,34));draw=ImageDraw.Draw(canvas)
for i,(l,k,a,b) in enumerate(board):
 y=i*(h+27);canvas.paste(a.resize((w,h),Image.Resampling.LANCZOS),(0,y+27));canvas.paste(b.resize((w,h),Image.Resampling.LANCZOS),(w,y+27))
 draw.text((8,y+7),f'{l.upper()}    {k}    Original',fill='white');draw.text((w+8,y+7),'New fly loft and marquee  |  Same street camera',fill='white')
canvas.save(root/'paired-native.jpg',quality=90);(root/'differences.json').write_text(json.dumps(records,indent=2));print(json.dumps(records,indent=2))
