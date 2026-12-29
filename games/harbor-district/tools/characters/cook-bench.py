"""Retarget the licensed optical HOLD chair take onto the actual Harbor cast.

This authoring-only tool uses original captured body, pelvis and joint samples.
It preserves the performer’s foot and thigh contacts while fitting the actual
bench height and each existing body. No model geometry, UV or normal is modified.
"""
import argparse
import hashlib
import json
from pathlib import Path
import tempfile
import numpy as np
from scipy.spatial.transform import Rotation
from bench_capture import Bvh
from bench_contact import run as collision_check
from wardrobe_actions import aim,ry
import usd_format as usd
from pxr import Usd,UsdSkel,UsdGeom,UsdUtils

DONOR_SHA='1acd3e21201c577a182d2ac144d3f513ee5e6cb7e7510e3dfbce991a21817b63'
BENCH_SHA='8253e8d9e2f7c6b1d5559dd7a82feaa0555b678ab37f36457e5536aa4a405326'
MODEL=Path(__file__).resolve().parents[2]/'data/people'
CAST={}

class Mesh:
 def __init__(self,name):
  self.name=name;self.scale=CAST[name]/1.88
  st=Usd.Stage.Open(str((MODEL/(name+'.usdz')).resolve()));sk=UsdSkel.Skeleton.Get(st,'/Actor/Armature');m=UsdGeom.Mesh.Get(st,'/Actor/Body');bs=UsdSkel.BindingAPI(m.GetPrim())
  self.paths=list(sk.GetJointsAttr().Get());self.names=[x.split('/')[-1] for x in self.paths];self.id={x:i for i,x in enumerate(self.names)};self.parents=[-1 if '/' not in p else self.paths.index(p.rsplit('/',1)[0]) for p in self.paths];self.bind=np.array(sk.GetBindTransformsAttr().Get()).transpose(0,2,1);self.rest=np.array(sk.GetRestTransformsAttr().Get()).transpose(0,2,1);self.points=self.bind[:,:3,3]*self.scale;self.p=np.array(m.GetPointsAttr().Get())*self.scale;self.face=np.array(m.GetFaceVertexIndicesAttr().Get()).reshape(-1,3);self.w=np.array(bs.GetJointWeightsPrimvar().Get()).reshape(-1,4);self.j=np.array(bs.GetJointIndicesPrimvar().Get()).reshape(-1,4);self.local=self.p[:,None,:]-self.points[self.j];
  raw=self.p/self.scale;self.butt=(raw[:,1]>.8)&(raw[:,1]<1.05)&(raw[:,2]<-.04);self.sole={s:(raw[:,1]<.04)&((raw[:,0]>0) if s=='L_' else (raw[:,0]<0)) for s in ('L_','R_')}
  self.uv=np.array(m.GetPrim().GetAttribute('primvars:st').Get())
  legmask=(raw[:,1]>.48)&(raw[:,1]<1.2)&(abs(raw[:,0])<.34);self.lower=legmask;ff=self.face[(legmask[self.face]).any(1)];self.edges=np.unique(np.sort(np.vstack((ff[:,[0,1]],ff[:,[1,2]],ff[:,[2,0]])),axis=1),axis=0)
 def fk(self,world,hip):
  xyz=np.zeros_like(self.points);xyz[0]=hip
  for i,p in enumerate(self.parents[1:],1):xyz[i]=xyz[p]+world[p]@(self.points[i]-self.points[p])
  return xyz
 def skin(self,world,xyz,mask=None):
  j=self.j if mask is None else self.j[mask];w=self.w if mask is None else self.w[mask];p=self.local if mask is None else self.local[mask]
  return ((xyz[j]+np.einsum('nkab,nkb->nka',world[j],p))*w[...,None]).sum(1)
 def clip(self,wr,hip,anchors):
  # Remove actor anchor XZ so simulation and rendering share one authoritative world anchor.
  local=np.empty_like(wr);I=np.eye(3)
  for i,p in enumerate(self.parents):
   parent=wr[:,p] if i else np.broadcast_to(I,(len(wr),3,3));local[:,i]=parent.transpose(0,2,1)@wr[:,i]
  axes=self.bind[:,:3,:3]; pa=axes[self.parents].copy();pa[0]=I
  q=usd.quaternions(pa.transpose(0,2,1)@local@axes)
  t=np.broadcast_to(self.rest[:,:3,3],(*wr.shape[:2],3)).copy();shift=hip.copy();shift[:,[0,2]]-=anchors; t[:,0]+=shift/self.scale-self.bind[0,:3,3]
  return t,q

def align(a,b):
 # stable shortest-arc for nearly aligned and antiparallel cases
 a=a/np.linalg.norm(a);b=b/np.linalg.norm(b);c=np.dot(a,b)
 if c<-0.99999:
  axis=np.eye(3)[np.argmin(np.abs(a))];axis=np.cross(a,axis);return Rotation.from_rotvec(np.pi*axis/np.linalg.norm(axis)).as_matrix()
 return aim(a,b)

class Motion:
 def __init__(self,source):
  self.b=Bvh(source);self.C=np.array([[-1,0,0],[0,0,1],[0,1,0]])
  forward=self.b.orient('Hips')[960:1200,:,1].mean(0); f=self.C@forward; self.S=ry(-np.arctan2(f[0],f[2]))@self.C
  self.indices=np.arange(792,1405,4); self.raw=self.b.get('Hips')[self.indices];sc=self.b.get('Chair').mean(0);sc[2]=0.; self.pos={n:(self.b.get(n)[self.indices]-sc)@self.S.T for n in self.b.names};self.rot={n:self.S@self.b.orient(n)[self.indices]@self.C.T for n in self.b.names};self.frames=len(self.indices)
  # Contact interval is actual donor phase, defined by measured hip rise and fall.
  self.contact=np.clip((.78-self.raw[:,2])/(.78-.49),0,1)
  self.contact=self.contact*self.contact*(3-2*self.contact)
  self.src_length=.89921; self.sitting=(self.indices>=932)&(self.indices<=1240)
 def transfer(self,m):
  n=len(m.names);w=np.tile(np.eye(3),(self.frames,n,1,1));mapping={'world':None,'Normal':None,'Pelvis':'Hips','Spine_1':'Spine1','Spine_2':'Spine3','Neck':'Neck1','Head':'Head'};aligns={}
  for side,prefix in [('L_','Left'),('R_','Right')]:
   mapping['Bip01_'+side+'Clavicle']=prefix+'Shoulder'
   for target,child,joint,end in [('UpperArm','ForeArm','Arm','ForeArm'),('ForeArm','Hand','ForeArm','Hand'),('Thigh','Calf','UpLeg','Leg'),('Calf','Foot','Leg','Foot'),('Foot','Toe0','Foot','ToeBase')]:
    tn=side+target;sn=prefix+joint; mapping[tn]=sn;bind_delta=self.C@(self.b.bind[self.b.index[prefix+end]]-self.b.bind[self.b.index[sn]])
    aligns[tn]=align(m.points[m.id[side+child]]-m.points[m.id[tn]],bind_delta)
   tn=side+'Hand';sn=prefix+'Hand';mapping[tn]=sn; v=self.b.ends[self.b.index[sn]][0];aligns[tn]=align(m.points[m.id[side+'Finger']]-m.points[m.id[tn]],self.C@v)
   mapping[side+'Toe0']=prefix+'ToeBase'
  for i,name in enumerate(m.names):
   src=mapping.get(name)
   if src is not None:w[:,i]=self.rot[src]@aligns.get(name,np.eye(3))
   elif i:w[:,i]=w[:,m.parents[i]]
  return w
 def fit(self,m):
  srcW=self.transfer(m);h=m.points[m.id['Pelvis'],1]; leg=m.points[m.id['L_Thigh']]-m.points[m.id['L_Calf']];leg2=m.points[m.id['L_Calf']]-m.points[m.id['L_Foot']];lam=(np.linalg.norm(leg)+np.linalg.norm(leg2))/self.src_length
  # Maintain the measured floor feet and knee plane; longer support height needs adjusted knee flexion.
  root=self.pos['Hips']*lam; srcStand=root[0].copy(); srcSeat=np.median(root[self.sitting],0); stand=.68; seat=.265
  root[:,0]-=np.mean(root[self.sitting,0]);root[:,2]+=((1-self.contact)*(stand-srcStand[2])+self.contact*(seat-srcSeat[2]))
  root[:,1]+=(h-root[0,1]) # actual wardrobe scale on standing ground
  w=srcW.copy();phy=[];soles=[];mesh=[]
  stable=np.array([np.median(self.pos[s+'Foot'][self.sitting],0) for s in ('Left','Right')])*lam
  # Set stance to the filmed stationary feet with their measured width and fore/aft offsets.
  groundOffset=stand-stable[:,2].mean(); footWorld={}
  for side,prefix in [('L_','Left'),('R_','Right')]:
   fp=self.pos[prefix+'Foot']*lam; fp[:,0]-=stable[:,0].mean();fp[:,2]+=groundOffset;footWorld[side]=fp
  for f in range(self.frames):
   r=srcW[f].copy();hip=root[f].copy()
   # Initial higher seat fit, then a constrained physical seat-contact solve.
   hip[1]+=self.contact[f]*.12
   def evaluate(hh):
    rr=r.copy();p=m.fk(rr,hh)
    for side in ('L_','R_'):
     a,b,c=[m.id[side+k] for k in ('Thigh','Calf','Foot')];foot=footWorld[side][f].copy()
     # Actual shoe geometry, including the toe joint, determines an ankle
     # translation keeping the lowest sole specimen on the real floor.
     temp=p.copy();temp[c]=foot
     descendants=[k for k in range(c+1,len(m.parents)) if m.parents[k]==c or m.parents[k]==m.id[side+'Toe0']]
     for k in descendants:temp[k]=temp[m.parents[k]]+rr[m.parents[k]]@(m.points[k]-m.points[m.parents[k]])
     floor=np.min(m.skin(rr,temp,m.sole[side])[:,1]);foot[1]-=floor
     origin=p[a];d=foot-origin;L=np.linalg.norm(d);u=d/L;len1=np.linalg.norm(m.points[b]-m.points[a]);len2=np.linalg.norm(m.points[c]-m.points[b]);length=min(max(L,abs(len1-len2)+.0001),len1+len2-.0001)
     pole=p[b]-origin;pole-=u*np.dot(u,pole);pole=pole/np.linalg.norm(pole);reach=(len1**2-len2**2+length**2)/(2*length);knee=origin+u*reach+pole*np.sqrt(max(0,len1**2-reach**2));end=origin+u*length
     rr[a]=align(p[b]-origin,knee-origin)@rr[a];rr[b]=align(p[c]-p[b],end-knee)@rr[b]
     maxerr=np.linalg.norm(end-foot)
     if maxerr>.025 and self.contact[f]>.5: raise ValueError(f'Unreachable captured foot contact: {m.name}, frame {f}, {side}: {maxerr:.3f}m')
     p=m.fk(rr,hh)
    # The performer rests wrists on thighs. Preserve that observed contact,
    # not the unsupported floating arm caused by different pelvis/leg lengths.
    for side,prefix in [('L_','Left'),('R_','Right')]:
     sourceHip=self.pos[prefix+'UpLeg'][f]; sourceKnee=self.pos[prefix+'Leg'][f];sourceWrist=self.pos[prefix+'Hand'][f];axis=sourceKnee-sourceHip
     fraction=np.dot(sourceWrist-sourceHip,axis)/np.dot(axis,axis);normal=sourceWrist-(sourceHip+fraction*axis);distance=np.linalg.norm(normal)
     contact=self.contact[f]*np.clip((.19-distance)/.045,0,1)*np.clip(fraction/.28,0,1)*np.clip((1-fraction)/.22,0,1)
     if contact<1.e-5:continue
     H=p[m.id[side+'Thigh']]; K=p[m.id[side+'Calf']];v=K-H; u=v/np.linalg.norm(v)
     # Carry the actual captured wrist's radial direction into the retargeted
     # thigh frame. Its contact clearance scales with limb length.
     nd=align(axis,v)@normal*lam; target=H+np.clip(fraction,0,1)*v+nd
     a,b,c=[m.id[side+k] for k in ('UpperArm','ForeArm','Hand')]; target=p[c]+contact*(target-p[c]);origin=p[a];d=target-origin;L=np.linalg.norm(d);u=d/L;len1=np.linalg.norm(m.points[b]-m.points[a]);len2=np.linalg.norm(m.points[c]-m.points[b]);length=min(max(L,abs(len1-len2)+.0001),len1+len2-.0001)
     pole=p[b]-origin;pole-=u*np.dot(u,pole);pole=pole/np.linalg.norm(pole);reach=(len1**2-len2**2+length**2)/(2*length);elbow=origin+u*reach+pole*np.sqrt(max(0,len1**2-reach**2));end=origin+u*length
     rr[a]=align(p[b]-origin,elbow-origin)@rr[a];rr[b]=align(p[c]-p[b],end-elbow)@rr[b];p=m.fk(rr,hh)
    v=m.skin(rr,p);return rr,p,v
   for attempt in range(7):
    rr,p,v=evaluate(hip)
    if self.contact[f]<.05:break
    # Lowest point of all skin triangles over the seat top, including
    # projected edges crossing the front/back board plane. Checking only
    # posterior vertices misses narrow trousers at the seat's front lip.
    lower=v[m.lower];board=(abs(lower[:,0])<.63)&(lower[:,2]>=-.193)&(lower[:,2]<=.304);samples=list(lower[board,1])
    a,b=v[m.edges[:,0]],v[m.edges[:,1]]
    for boundary in (-.193,.304):
     cuts=(a[:,2]-boundary)*(b[:,2]-boundary)<0
     if cuts.any():
      x,y=a[cuts],b[cuts]; t=(boundary-x[:,2])/(y[:,2]-x[:,2]);samples.extend(x[:,1]+t*(y[:,1]-x[:,1]))
    if not samples:break
    measured=min(samples);want=.4565;error=want-measured
    # Raise any actual overlap; only settle onto board when donor is in contact.
    adjust=error if error>0 else error*min(1,self.contact[f]**5)
    if abs(adjust)<.001:break
    hip[1]+=np.clip(adjust,-.05,.075)
   # Stand phase must never float from unreachable fully extended legs.
   for _ in range(4):
    floors=[v[m.sole[s],1].min() for s in ('L_','R_')]
    if max(floors)<.011 or self.contact[f]>.3:break
    hip[1]-=max(floors)*.9;rr,p,v=evaluate(hip)
   root[f]=hip;w[f]=rr;phy.append(p);mesh.append(v);soles.append([v[m.sole[s],1].min() for s in ('L_','R_')])
  mesh=np.array(mesh);phy=np.array(phy);soles=np.array(soles)
  anchor=root[:,[0,2]].copy();v=mesh[self.sitting];back=(v[:,:,1]>.478)&(v[:,:,1]<.882)&(v[:,:,2]<-.158)&(v[:,:,2]>-.31)&(abs(v[:,:,0])<.9)
  s=v[:,m.butt];board=(s[:,:,2]>-.19)&(s[:,:,2]<.304);bb=np.where(board,s[:,:,1],np.inf).min(1)
  print('FIT',m.name,'stand',root[0].round(3),'seat',np.mean(root[self.sitting],0).round(3),'end',root[-1].round(3),'feet',soles.min(0).round(3),soles.max(0).round(3),'board',bb.min().round(3),bb.max().round(3),'backs',back.sum(), 'bbox seated z',v[:,:,2].min().round(3),v[:,:,2].max().round(3))
  return w,root,anchor,phy,mesh,soles


def main():
 global MODEL,CAST
 parser=argparse.ArgumentParser(description=__doc__)
 parser.add_argument('--source',required=True,type=Path,help='Exact local HOLD E1.bvh, SHA pinned. No automatic download.')
 parser.add_argument('--people',type=Path,default=MODEL,help='Existing Harbor USDZ body assets')
 parser.add_argument('--output',required=True,type=Path,help='New or empty destination; never overwrites the game')
 args=parser.parse_args();MODEL=args.people.resolve();CAST={a['key']:a['height'] for a in json.loads((MODEL/'motions.json').read_text())['cast']}
 assert hashlib.sha256(args.source.read_bytes()).hexdigest()==DONOR_SHA,'Incorrect licensed capture'
 bench=MODEL.parent/'street-props/bench.hprop';assert hashlib.sha256(bench.read_bytes()).hexdigest()==BENCH_SHA,'Physical HPR5 changed. Refit and review contacts first.'
 out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
 assert not any(out.iterdir()),'Output must be empty; preserve existing game and other authoring work.'
 mo=Motion(args.source)
 meta={'version':1,'fps':30,'frames':mo.frames,'idleStart':61,'idleEnd':92,'seatTop':.455,'source':{'title':'HOLD: Humanoid Omniskill Loco-manipulation Dataset','authors':'RAI Institute and Boston Dynamics; performer Jonathan Foster','url':'https://github.com/rai-opensource/hold','commit':'f80b04d384d4ec8922c88deada878c88597a3cf9','path':'data/bvh/100_percent_scale/E1.bvh','sha256':'1acd3e21201c577a182d2ac144d3f513ee5e6cb7e7510e3dfbce991a21817b63','license':'CC BY 4.0','licenseURL':'https://creativecommons.org/licenses/by/4.0/','changes':'Trimmed actual E1 frames 792..1404, sampled near 30 Hz, retargeted to each actual Harbor bind skeleton; contacts corrected to physical HPR5 bench and original captured feet/thigh support. No added/synthesized pose or reversed clip.'},'cast':{},'benchMeshSha256':BENCH_SHA}
 for name in sorted(CAST):
  if name=='player':continue
  m=Mesh(name);w,hip,anchors,xyz,v,soles=mo.fit(m);hits=collision_check({'v':v,'face':m.face});assert not hits,(name,hits);assert np.max(abs(soles))<.018,(name,soles.min(),soles.max())
  seam=np.linalg.norm(v[61]-v[92],axis=1).max();assert seam<.016,(name,seam)
  local=m.clip(w,hip,anchors);text='\n'.join(usd.skeleton(m.paths,m.bind,m.rest,local)+['}','']);file=out/('bench-'+name+'.usdz')
  with tempfile.TemporaryDirectory() as td:
   a=Path(td)/'Actor.usda';u=Path(td)/'Actor.usdc';a.write_text(text);st=Usd.Stage.Open(str(a));assert st.Export(str(u),args={'format':'usdc'})
   assert UsdUtils.CreateNewUsdzPackage(str(u),str(file))
  stage=Usd.Stage.Open(str(file));a=UsdSkel.Animation.Get(stage,'/Actor/Motion');assert a.GetTranslationsAttr().GetTimeSamples()==list(map(float,range(mo.frames)))
  # Independently re-evaluate the exact native asset skinned world matrices.
  top=UsdSkel.Topology(m.paths); inv=np.linalg.inv(m.bind.transpose(0,2,1));sample=0
  actual=[];rootmm=np.around(anchors*1000)/1000
  for i in np.arange(0,mo.frames-.7,.5):
   bone=np.array(UsdSkel.ConcatJointTransforms(top,a.GetTransforms(Usd.TimeCode(float(i)))));skin=inv@bone;blend=(skin[m.j]*m.w[:,:,None,None]).sum(axis=1);raw=m.p/m.scale
   pp=np.einsum('ni,nij->nj',np.c_[raw,np.ones(len(raw))],blend)[:,:3]*m.scale
   lo=int(i);hi=min(lo+1,mo.frames-1);frac=i-lo;pp[:,[0,2]]+=rootmm[lo]*(1-frac)+rootmm[hi]*frac
   actual.append(pp);sample=max(sample,np.max(np.linalg.norm(pp-(v[lo]*(1-frac)+v[hi]*frac),axis=1)))
  actual=np.array(actual);assert sample<.012,(name,sample)
  assert not collision_check({'v':actual,'face':m.face}),(name,'packaged collision');assert min(actual[:,m.sole['L_'],1].min(),actual[:,m.sole['R_'],1].min())>-.008,(name,'packaged sole')
  meta['cast'][name]={'take':file.stem,'sha256':hashlib.sha256(file.read_bytes()).hexdigest(),'rootMM':np.around(anchors*1000).astype(int).tolist(),'height':CAST[name],'bodySha256':hashlib.sha256((MODEL/(name+'.usdz')).read_bytes()).hexdigest()}
  print('PASS',name,'asset',file.stat().st_size,'seam',round(float(seam),6),'max direct-vs-packaged error',round(float(sample),8),flush=True)
 (out/'bench-motion.json').write_text(json.dumps(meta,sort_keys=True,separators=(',',':'))+'\n')
 print('Total',sum(x.stat().st_size for x in out.iterdir()),flush=True)
if __name__=='__main__':main()
