"""Independent preflight: intersect the real compiled Q3 brush planes with the game's player hull.
This checks the route corridor, not the native camera, input or gameplay. The latter is mandatory.
"""
import json, math, re, struct, sys
from pathlib import Path
import numpy as np
review=Path("games/harbor-district/tests/GrandMeridianReview.m").read_text()
section=review.split("const simd_float2 cathedralGoals[]=",1)[1].split(";",1)[0].replace("f","")
goals=[(float(x),-float(y)) for x,y in re.findall(r"\{(-?[.0-9]+),(-?[.0-9]+)\}",section)]
assert len(goals)==12
for src in sys.argv[1:]:
 d=Path(src).read_bytes();assert d[:4]==b"IBSP"
 lumps=[d[o:o+n] for o,n in struct.iter_unpack("<ii",d[8:8+17*8])]
 planes=np.frombuffer(lumps[2],"<f4").reshape(-1,4).astype(float);planes[:,3]/=32
 tex=list(struct.iter_unpack("<64sii",lumps[1])); brushes=np.frombuffer(lumps[8],"<i4").reshape(-1,3)
 sides=np.frombuffer(lumps[9],"<i4").reshape(-1,2)
 relevant=[(f,n,tx) for f,n,tx in brushes if tex[tx][2]&(1|0x10000)]
 hull=np.zeros((len(relevant),max(n for f,n,tx in relevant),4));hull[:,:,3]=1.e9
 for i,(f,n,tx) in enumerate(relevant):hull[i,:n]=planes[sides[f:f+n,0]]
 n=hull[:,:,:3];z=n[:,:,2]; side=abs(z)<1.e-8; den=np.where(side,1.,z)
 expand=hull[:,:,3]+.38*(abs(n[:,:,0])+abs(n[:,:,1])) + np.where(z<0,-1.77*z,0.)
 current=.0005;count=0;high=0.;tol=.00002;path=[(0.,1.15),*goals]
 for a,b in zip(path+path[-2::-1],(path+path[-2::-1])[1:]):
  steps=math.ceil(math.dist(a,b)/.09)
  for t in range(steps+1):
   x=a[0]+(b[0]-a[0])*t/steps;y=a[1]+(b[1]-a[1])*t/steps
   val=expand-n[:,:,0]*x-n[:,:,1]*y; good=np.all(~side|(val>=-tol),axis=1)
   hi=np.min(np.where(z>1.e-8,val/den,np.inf),axis=1);lo=np.max(np.where(z< -1.e-8,val/den,-np.inf),axis=1);good&=(hi>=lo+tol)
   floors=hi[good & (hi<=current+.25)&(hi>=current-.51)]
   assert len(floors),(src,a,b,x,y,"missing floor")
   current=float(max(floors))+.0005;bad=np.flatnonzero(good&(lo+tol<current)&(hi-tol>current))
   assert not len(bad),(src,a,b,x,y,"solid overlap",[(tex[relevant[i][2]][0],lo[i],hi[i])for i in bad[:2]])
   count+=1;high=max(high,current)
 assert .25<high<.28 and abs(current)<.002
 print(src,"PASS",count,"actual brush hull stations on forward/return route, stairs/ground",round(high,5),round(current,5))
