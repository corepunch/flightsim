"""Read captured BVH joint offsets, ordered local channels and actual world poses."""
from pathlib import Path
import re
import numpy as np
from scipy.spatial.transform import Rotation
class Bvh:
 def __init__(self,path):
  raw=Path(path).read_text(); hierarchy,motion=raw.split('\nMOTION\n',1)
  tok=iter(re.findall(r'[^\s{}]+|[{}]',hierarchy)); assert next(tok)=='HIERARCHY'
  self.names=[];self.parents=[];self.offsets=[];self.channels=[];self.ends={};self.width=0
  def tree(p):
   what=next(tok)
   if what=='End':
    assert next(tok)=='Site';assert next(tok)=='{';assert next(tok)=='OFFSET';self.ends.setdefault(p,[]).append([float(next(tok)) for _ in range(3)]);assert next(tok)=='}';return
   assert what in ('ROOT','JOINT');name=next(tok);assert next(tok)=='{';assert next(tok)=='OFFSET';i=len(self.names);self.names.append(name);self.parents.append(p);self.offsets.append([float(next(tok)) for _ in range(3)]);assert next(tok)=='CHANNELS';cs=[next(tok) for _ in range(int(next(tok)))];self.channels.append((self.width,cs));self.width+=len(cs)
   while True:
    q=next(tok)
    if q=='}':break
    nonlocal replay;replay.push(q);tree(i)
  class Peek:
   def __init__(self,it):self.iter=it;self.prev=[]
   def __next__(self):return self.prev.pop() if self.prev else next(self.iter)
   def push(self,v):self.prev.append(v)
  replay=Peek(tok);tok=replay;tree(-1)
  n,t,body=motion.split('\n',2);self.frames=int(n.split(':')[1]);self.dt=float(t.split(':')[1]);self.data=np.fromstring(body,sep=' ').reshape(self.frames,self.width)
  self.offsets=np.array(self.offsets);self.parents=np.array(self.parents);self.index={name:i for i,name in enumerate(self.names)}
  self.motion()
 def motion(self):
  n=len(self.names);self.bind=np.zeros((n,3));self.pos=np.zeros((self.frames,n,3));self.rot=np.tile(np.eye(3),(self.frames,n,1,1))
  for i,(p,(offset,cs)) in enumerate(zip(self.parents,self.channels)):
   tr=np.tile(self.offsets[i],(self.frames,1));axis=[(j,'XYZ'.index(c[0])) for j,c in enumerate(cs) if c.endswith('position')]
   for j,k in axis:tr[:,k]+=self.data[:,offset+j]
   rs=[(j,c[0]) for j,c in enumerate(cs) if c.endswith('rotation')]; rr=Rotation.from_euler(''.join(k for _,k in rs),self.data[:,offset+np.array([j for j,_ in rs])],degrees=True).as_matrix() if rs else np.tile(np.eye(3),(self.frames,1,1))
   self.bind[i]=self.offsets[i]+(self.bind[p] if p>=0 else 0)
   self.pos[:,i]=self.pos[:,p]+np.einsum('nab,nb->na',self.rot[:,p],tr) if p>=0 else tr
   self.rot[:,i]=self.rot[:,p]@rr if p>=0 else rr
 def get(self,name):return self.pos[:,self.index[name]]
 def orient(self,name):return self.rot[:,self.index[name]]
