"""Conservative full-triangle vs physical bench boxes, using true mesh samples."""
import numpy as np
# Seat top .455; intended contact may compress garment by ~1mm.
# Full seat slab/back and supports are conservative boxes containing actual
# solid HPR5 geometry, not estimated occupancy points or just vertex overlap.
boxes=[('board',[-.92,.395,-.193],[.92,.452,.304]),('back',[-.92,.474,-.308],[.92,.882,-.158]),('supportL',[.62,0,-.31],[.92,.393,.305]),('supportR',[-.92,0,-.31],[-.62,.393,.305]),('armL',[.62,.455,-.215],[.77,.655,.244]),('armR',[-.77,.455,-.215],[-.62,.655,.244])]
def tri_box(v,f,lo,hi):
 c=(np.array(lo)+hi)*.5;h=(np.array(hi)-lo)*.5;q=v[f]-c
 active=np.all(q.min(1)<=h,axis=1)&np.all(q.max(1)>=-h,axis=1);q=q[active];count=len(q)
 if not count:return 0
 e=np.roll(q,-1,axis=1)-q;axes=[np.cross(e[:,0],e[:,1])];axes.extend(np.cross(e[:,i],b) for i in range(3) for b in np.eye(3));mask=np.ones(count,bool)
 for a in axes:
  x=np.einsum('nva,na->nv',q,a);r=np.abs(a)@h;mask&=(x.min(1)<=r)&(x.max(1)>=-r)
 return int(mask.sum())
def run(arr):
 v=arr['v'];f=arr['face'];hits={}
 for i,p in enumerate(v):
  for n,a,b in boxes:
   h=tri_box(p,f,a,b)
   if h:hits.setdefault(n,[]).append((int(i),h))
  if i:
   p=(p+v[i-1])*.5
   for n,a,b in boxes:
    h=tri_box(p,f,a,b)
    if h:hits.setdefault(n+':half',[]).append((int(i),h))
 return hits
