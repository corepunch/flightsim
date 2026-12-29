"""Audit actual SceneKit matched-frame cloth changes & protected UV image.
No recolored face labels or assumed appearance counts qualify a wardrobe class.
"""
import argparse,itertools,json,math,sys
from pathlib import Path
import numpy as np
from PIL import Image,ImageDraw
N=['street','local','woman','hoodie','cruz','drew','hank','vera','rico','mara','ruth']
def linear(x):x=x/255.;return np.where(x<=.04045,x/12.92,((x+.055)/1.055)**2.4)
def lab(rgb):
 c=linear(rgb.astype(float));q=(c@np.array([[.4124,.3576,.1805],[.2126,.7152,.0722],[.0193,.1192,.9505]]).T)/[.95047,1.,1.08883];f=np.where(q>.008856,np.cbrt(q),7.787*q+16/116)
 return np.stack((116*f[...,1]-16,500*(f[...,0]-f[...,1]),200*(f[...,1]-f[...,2])),axis=-1)
def main():
 a=argparse.ArgumentParser(description=__doc__);a.add_argument('frames',type=Path);a.add_argument('--out',type=Path,required=True);q=a.parse_args();q.out.mkdir(parents=True,exist_ok=True)
 data={};W,H=220,400;cw,ch=165,300;row=ch+20;contact=Image.new('RGB',(cw*8,row*len(N)),(18,24,30));draw=ImageDraw.Draw(contact)
 def read(name):return np.array(Image.open(q.frames/(name+'.png')).convert('RGB'))
 for i,base in enumerate(N):
  results={k:[]for k in itertools.combinations(range(4),2)};protected=0;worst_protect=0;worst_repeat=0
  for d in range(2):
   uv=read(f'{base}-uv-{d}');u=uv.astype(int)
   cloth=(u[:,:,0]>150)&(u[:,:,1]<50)&(u[:,:,2]<50)
   skin=(u[:,:,1]>150)&(u[:,:,0]<50)&(u[:,:,2]<50)
   # Diagnostic UV map must separate the actual high head region from torso.
   ys=np.flatnonzero((cloth|skin).any(1));assert len(ys)>H*.55,(base,d,'UV classification absent')
   top=(np.arange(H)<ys[0]+(ys[-1]-ys[0])*.13)[:,None]
   assert skin[top[:,0]].sum()>cloth[top[:,0]].sum()*2,(base,d,'head incorrectly dyable')
   assert skin.sum()>150 and cloth.sum()>600
   # Compare protected triangle-interior pixels away from any material edge
   # at sample resolution; AA disabled but neighboring texture edges safe.
   in_skin=skin.copy()
   for dy,dx in ((1,0),(-1,0),(0,1),(0,-1)):in_skin &= np.roll(skin,(dy,dx),(0,1))
   images=[read(f'{base}-{j}-{d}')for j in range(4)]
   assert all(im.shape==uv.shape for im in images)
   old=images[0].astype(int);again=read(f'{base}-stock-again-{d}').astype(int)
   repeat=np.abs(old-again);worst_repeat=max(worst_repeat,int(repeat.max()))
   assert repeat.mean()<.025 and np.percentile(repeat,99.99)<=2,(base,d,'stock material mutated',float(repeat.mean()),int(repeat.max()))
   for j,im in enumerate(images):
    err=np.abs(im.astype(int)-old)[in_skin];worst_protect=max(worst_protect,int(err.max()));protected+=int(in_skin.sum())
    assert err.mean()<.12 and np.percentile(err,99.9)<=2,(base,d,j,'protected native pixel difference',float(err.mean()),int(err.max()))
    x=(d*4+j)*cw;y=i*row;draw.text((x+4,y+3),f'{base}  {j}',fill='white');contact.paste(Image.fromarray(im).resize((cw,ch),Image.Resampling.LANCZOS),(x,y+20))
   # Native screenshot at ordinary on-screen actor scale. Compare only
   # physically visible clothing pixels of identical body/pose, not labels.
   sm=[np.array(Image.fromarray(im).resize((46,84),Image.Resampling.BOX))for im in images]
   m=np.array(Image.fromarray(cloth.astype('uint8')*255).resize((46,84),Image.Resampling.BOX))>150
   ls=[lab(x)for x in sm]
   for (x,y) in results:results[x,y].extend(np.linalg.norm(ls[x]-ls[y],axis=-1)[m].tolist())
  scores={f'{a}-{b}':[float(np.median(v)),float(np.mean(np.asarray(v)>10))]for(a,b),v in results.items()}
  # Distinct both in broad perceptual change and area. Reject subtle tint
  # variants that would merely change the label in the crowd metric.
  assert all(m>=10 and fraction>=.60 for m,fraction in scores.values()),(base,scores)
  data[base]={'protectedSamples':protected,'protectedMax':worst_protect,'stockRepeatMax':worst_repeat,'nativePairsMedianDEAndVisibleFraction':scores}
  print(base,'native min ΔE',min(v[0]for v in scores.values()),'native protected max',worst_protect,'repeat max',worst_repeat,flush=True)
 contact.save(q.out/'native-wardrobe-colorways.jpg',quality=92,optimize=True)
 (q.out/'native-wardrobe-proof.json').write_text(json.dumps(data,indent=2))
if __name__=='__main__':main()
