"""Cook ONE upper horizon tile. Input: Harbor's 4:1 upper hemisphere, zenith at row zero.
Side texture coordinates are cubeface-plane coordinates (panorama distortion corrected).
Opposite horizontal edge colors need NOT be identical: alternate faces reverse U.
"""
from pathlib import Path
from PIL import Image
from math import atan,atan2,pi,sqrt
import hashlib,json,sys,io
CLEAR='cee6c0e362860bec31e2d35a1b5104b3aa4fded8350d9a93c70ecfbbc0832c57'
MASTER='2bdd7abe32f1d2f7a626e0a6e45bb808313f29bd41d758eacbdba91560e93f04'
def cook(inp,out):
 raw=Path(inp).read_bytes()
 digest=hashlib.sha256(raw).hexdigest()
 if digest==MASTER:
  # Offline only: reproduce the exact legacy authored upper crop before
  # transforming it into the one small shipping tile. Do not fetch a master.
  with Image.open(io.BytesIO(raw)) as master:
   assert master.size==(8192,4096)
   upper=master.crop((0,0,master.width,master.height//2))
   stage=io.BytesIO()
   upper.resize((2048,512),Image.Resampling.LANCZOS).save(stage,format='JPEG',quality=90,optimize=True)
   raw=stage.getvalue()
 if hashlib.sha256(raw).hexdigest()!=CLEAR:
  raise ValueError('Expected the verified archived master or a byte-identical legacy upper crop; JPEG encoder variation must not silently change the approved source')
 with Image.open(io.BytesIO(raw)) as rr: photo=rr.convert('RGB')
 w,h=photo.size;assert w==4*h
 def fetch(x,y):
  ix=int(x);iy=int(y);fx=x-ix;fy=y-iy
  p=[photo.getpixel(((ix+i)%w,min(h-1,max(0,iy+j)))) for j in (0,1) for i in (0,1)]
  return [round((p[0][c]*(1-fx)+p[1][c]*fx)*(1-fy)+(p[2][c]*(1-fx)+p[3][c]*fx)*fy)for c in range(3)]
 # Match the existing clear-sky art direction rather than shipping an ungraded photo.
 def style(rgb):
  lift=.52+.42*(1-sum(rgb)/(3*255));return [round(a*(1-lift)+b*lift) for a,b in zip(rgb,(154,183,207))]
 width,height=512,256;im=Image.new('RGB',(width,height));target=(150,184,212);center=.56*w
 for yy in range(height):
  v=1-yy/(height-1);t=max(0,min(1,(v-.70)/.30));t=t*t*(3-2*t)
  for xx in range(width):
   u=2*xx/(width-1)-1
   lon=center+w*atan(u)/(2*pi)
   elev=atan2(v,sqrt(1+u*u));yc=(1-elev/(pi/2))*(h-1)
   rgb=style(fetch(lon,yc));im.putpixel((xx,yy),tuple(round(a*(1-t)+b*t) for a,b in zip(rgb,target)))
 im.save(out,format='PNG',optimize=True)
 assert len(set(im.crop((0,0,width,1)).getdata()))==1
 print(json.dumps({'asset':'ts_urban_sky/horizon','width':width,'height':height,'clearUpperSHA256':CLEAR,'outputSHA256':hashlib.sha256(Path(out).read_bytes()).hexdigest(),'topColor':target,'authoredTextures':1,'runtimeLowerHemisphereStored':False,'fourFaceU':['forward','mirror','forward','mirror']},indent=2))
if __name__=='__main__':cook(*sys.argv[1:3])
