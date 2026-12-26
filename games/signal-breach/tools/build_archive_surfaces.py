#!/usr/bin/env python3
"""Original periodic anti-static archive materials; no donor imagery."""
from PIL import Image
from pathlib import Path
from math import sin,cos,tau
import argparse,hashlib,json
GEN='games/signal-breach/tools/build_archive_surfaces.py'
OUT=Path(__file__).resolve().parents[1]/'environment/memory-archive/surfaces'
PALETTE={
 'archive/slate':('archive-slate.png',(112,120,121),'panel'),
 'archive/vault':('archive-vault.png',(142,128,95),'panel'),
 'archive/cold':('archive-cold.png',(83,111,125),'panel'),
 'archive/lane':('archive-lane.png',(87,95,96),'lane'),
 'archive/bronze':('archive-bronze.png',(135,109,66),'lane'),
}
def generate(out=OUT):
 out=Path(out);out.mkdir(parents=True,exist_ok=True)
 registry={'schema':1,'baseProfile':'cc0','samplers':{}};provenance={'version':1,'generator':GEN,'sources':{},'outputs':{}}
 for role,(name,tone,style) in PALETTE.items():
  im=Image.new('RGB',(128,128))
  for y in range(128):
   for x in range(128):
    p,q=x*tau/128,y*tau/128
    v=1.5*sin(37*p+19*q)+.9*cos(61*p-43*q)+1.4*cos(2*p+q)
    if style=='panel':
     # Large antistatic tiles: quiet seams, no giant access rings.
     v-=21 if x<2 or y<2 else 0
     v+=5 if x==2 or y==2 else 0
     v+=1.3*sin(16*p)*cos(16*q)
    else:
     # Long tactile guide panel, muted parallel ribs at appropriate scale.
     v+=4*cos(16*p);v-=18*(x<2 or y<2)
     v+=3*(x in (2,125))
    im.putpixel((x,y),tuple(max(0,min(255,round(a+v))) for a in tone))
  im.save(out/name,optimize=True);registry[role]=name;registry['samplers'][role]=['repeat','repeat']
  provenance['outputs'][name]={'role':role,'size':[128,128],'alphaTest':False,'sha256':hashlib.sha256((out/name).read_bytes()).hexdigest(),'sources':[],'generator':GEN,'authorship':'Original FlightSim periodic diffuse; no donor bitmap'}
 # Tiny actual fitted static-rack faces. Most micro buttons, louvers
 # and card slots are diffuse pixels, not thousands of triangle boxes.
 from PIL import ImageDraw
 for role,name,size in (('archive/rack-face','archive-rack-face.png',(64,128)),('archive/rack-top','archive-rack-top.png',(64,64))):
  im=Image.new('RGB',size,(119,132,137));draw=ImageDraw.Draw(im);w,h=size
  draw.rectangle((2,2,w-3,h-3),fill=(43,55,61),outline=(180,192,190),width=1)
  if role.endswith('face'):
   for y in range(8,116,28):
    draw.rectangle((6,y,57,y+23),fill=(91,110,118),outline=(27,38,47),width=1)
    draw.rectangle((9,y+4,53,y+14),fill=(36,66,79))
    draw.rectangle((11,y+7,35,y+9),fill=(163,187,190))
    draw.rectangle((42,y+7,50,y+9),fill=(98,231,233))
    for x in range(12,40,9):draw.rectangle((x,y+17,x+5,y+20),fill=(181,192,194))
   draw.rectangle((4,4,6,123),fill=(186,195,193));draw.rectangle((57,4,59,123),fill=(186,195,193))
  else:
   for x in range(8,58,8):draw.rectangle((x,8,x+4,55),fill=(12,28,37));draw.line((x+5,8,x+5,55),fill=(158,173,175))
   for x,y in ((5,5),(58,5),(5,58),(58,58)):draw.rectangle((x-1,y-1,x+1,y+1),fill=(184,195,197))
  im.save(out/name,optimize=True);registry[role]=name;registry['samplers'][role]=['clamp','clamp']
  provenance['outputs'][name]={'role':role,'size':list(size),'alphaTest':False,'sha256':hashlib.sha256((out/name).read_bytes()).hexdigest(),'sources':[],'generator':GEN,'authorship':'Original FlightSim fitted static-rack diffuse; no donor bitmap'}
 for name,data in (('materials.json',registry),('provenance.json',provenance)):(out/name).write_text(json.dumps(data,sort_keys=True,indent=2)+'\n')
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('--out',type=Path,default=OUT);generate(p.parse_args().out)
