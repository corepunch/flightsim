from pathlib import Path
import numpy as np,subprocess,struct,json,sys
from PIL import Image,ImageDraw
p=Path(sys.argv[1]);out=p.parent/'evidence';out.mkdir(exist_ok=True)
def bmp(p):
 t=p.with_suffix('.bmp')
 subprocess.run(['sips','-s','format','bmp',str(p),'--out',str(t)],check=True,stdout=subprocess.DEVNULL)
 b=t.read_bytes();t.unlink();off=struct.unpack_from('<I',b,10)[0];_,w,h,planes,bits,_=struct.unpack_from('<IiiHHI',b,14);assert planes==1 and bits==32
 a=np.frombuffer(b,dtype=np.uint8,count=w*abs(h)*4,offset=off).reshape(abs(h),w,4)
 return (a[::-1] if h>0 else a).copy()
def rgb(bgra):return Image.fromarray(bgra[:,:,[2,1,0]])
names=sorted(x.name.removesuffix('.native-overlay.bgra') for x in p.glob('*.native-overlay.bgra'))
expected={'street-before-map','city-map','city-map-zoom','city-map-compact','street-with-waypoint','street-odd-resize','city-map-hidden-search'}
print('captures present:',names,flush=True)
r={}
for name in names:
 if not (p/f'{name}.png').is_file() or not (p/f'{name}.legacy-world.png').is_file(): continue
 ref=bmp(p/f'{name}.png');bare=bmp(p/f'{name}.legacy-world.png')
 def raw(t):return np.frombuffer((p/f'{name}.{t}.bgra').read_bytes(),dtype=np.uint8).reshape(ref.shape)
 world,actual=raw('world'),raw('native-overlay')
 dist=lambda a,b:abs(a[:,:,:3].astype(np.int16)-b[:,:,:3].astype(np.int16))
 a=dist(ref,bare).max(2)>4;b=dist(actual,world).max(2)>4;union=a|b
 dif=dist(ref,actual);wd=dist(world,bare).max(2)
 assert a.sum()>=100 and b.sum()>=100
 entry={'beforeVisible':int(a.sum()),'afterVisible':int(b.sum()),'IoU':float((a&b).sum()/union.sum()),'mae':float(dif[union].mean()),'p99':float(np.percentile(dif[union],99)),'outsideWorldMismatch':float(np.mean(wd[~union]>3)),'fullWorldMismatch':float(np.mean(wd>3)),'w':ref.shape[1],'h':ref.shape[0]}
 r[name]=entry;print(name,entry,flush=True)
 a0=rgb(ref);a1=rgb(actual);a0.thumbnail((560,320));a1.thumbnail((560,320));sheet=Image.new('RGB',(1120,350),(30,30,30));sheet.paste(a0,(0,24));sheet.paste(a1,(560,24))
 dd=ImageDraw.Draw(sheet);dd.text((8,5),name+' | original',fill='white');dd.text((568,5),'same tick | final HUD',fill='white');sheet.save(out/f'{name}-pair.jpg',quality=92)
(out/'navigation-pixels.json').write_text(json.dumps(r,indent=2))
assert expected.issubset(r),(expected,sorted(r))
assert all(e['IoU']>=.97 and e['mae']<=4 and e['outsideWorldMismatch']<=.001 and e['fullWorldMismatch']<=.001 for e in r.values()),r
