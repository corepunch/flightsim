"""Determine which native interpretation, if any, renders AND picks the actual compact CPU source."""
import json, pathlib, sys, math
from collections import Counter
r=pathlib.Path(sys.argv[1]);base=r/'source';p0=json.loads((base/'picks.json').read_text());img=(base/'frame.bgra').read_bytes()
native0=json.loads((base/'mounted.json').read_text());print('source',native0['families'])
passed=[]
for typ in ('raw','normalized'):
 d=r/typ;p1=json.loads((d/'picks.json').read_text());pix=(d/'frame.bgra').read_bytes()
 assert len(img)==len(pix)==960*720*4
 root=sum((a-b)**2 for a,b in zip(img,pix))/len(img)
 n=match=missing=different=0;worst=0
 for name,rows in p0.items():
  for a,b in zip(rows,p1[name]):
   assert a is not None;n+=1
   if b is None:missing+=1;continue
   match+=1;different+=a[:2]!=b[:2];worst=max(worst,math.dist(a[2:5],b[2:5]))
 mounts=json.loads((d/'mounted.json').read_text())
 print(typ,'real picks',match,'of',n,'lost',missing,'identity changed',different,'worst authored m',worst,'frame RMS',root**.5,'tracked allocations',mounts['families'])
 assert n==455
 if not missing and not different and worst<=.0006 and root**.5<=1:passed.append(typ)
assert passed,'SceneKit did not preserve both real native positions and triangle hits under either native unsigned source interpretation; do not promote'
print('QUALIFIED actual CPU U16',passed)
