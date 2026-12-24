"""Independent Driftline cabin rig. Inputs are author-owned geometry, UV and rectified final texture plus six hash-verified authorized original Mixamo takes. Never read old joint transforms, indices, weights, pose data or any GTA file. Cooked products stay local.
Coordinate space metres +Y up, +Z forward; +X is actor left. Midsagittal mirror applies to joint authoring; skin is computed in rest space for each actual garment.
"""
from pathlib import Path
from zipfile import ZipFile,ZipInfo,ZIP_STORED
from hashlib import sha256
import json,sys,struct,os,tempfile
import numpy as np
from pxr import Sdf,Usd,UsdGeom,UsdSkel
from scipy.spatial.transform import Rotation
R=Path(__file__).resolve().parent; SOURCE=Path(os.environ.get('CREW_SOURCE_ROOT',R.parent/'h47-package-audit-main')); MODELS=SOURCE/'games/harbor-district/data/people'; TOOLS=SOURCE/'games/harbor-district/tools/characters';sys.path.insert(0,str(TOOLS));import usd_format
from wardrobe_rig import Rig as SimpleUsdWriter
from scipy.special import expit
# Original placement chosen from the artist's section silhouette and material boundaries, not sampled skeletons.
AUTHOR=[('Hips',None,(0,.985,-.017)),('Spine','Hips',(0,1.105,-.019)),('Spine1','Spine',(0,1.258,-.022)),('Spine2','Spine1',(0,1.393,-.025)),('Neck','Spine2',(0,1.526,-.025)),('Head','Neck',(0,1.624,-.012))]
for side,sign in [('Left',1),('Right',-1)]:
 for name,pa,(x,y,z) in [('Shoulder','Spine2',(.088,1.465,-.021)),('Arm','Shoulder',(.201,1.501,-.018)),('ForeArm','Arm',(.319,1.263,-.010)),('Hand','ForeArm',(.394,1.020,.046)),('UpLeg','Hips',(.104,.955,-.028)),('Leg','UpLeg',(.142,.506,.004)),('Foot','Leg',(.155,.087,.003)),('ToeBase','Foot',(.157,.036,.142))]:AUTHOR.append((side+name,pa if pa in ('Spine2','Hips') else side+pa,(sign*x,y,z)))
NAMES=[a[0] for a in AUTHOR];PARENTS=[NAMES.index(p) if p else -1 for _,p,_ in AUTHOR];POINT=np.array([p for _,_,p in AUTHOR]); J=len(POINT); PATHS=[]
for n,i in zip(NAMES,PARENTS):PATHS.append((PATHS[i]+'/' if i>=0 else '')+n)
REST=POINT.copy();REST[1:]-=POINT[PARENTS[1:]];BIND=np.tile(np.eye(4),(J,1,1));BIND[:,:3,3]=POINT;LOCAL=BIND.copy();LOCAL[:,:3,3]=REST
ACTORS=['player','street','woman','hoodie','local']; TAKES={'idle':'idle-male','walk':'walk-male','run':'run-male','idle-female':'idle-female','walk-female':'walk','run-female':'run-female'}
def S(x,a,b):t=np.clip((x-a)/(b-a),0,1);return t*t*(3-2*t)
def transitions(v,knot,span):
 c=[S(v,x-r,x+r) for x,r in zip(knot,span)];return np.column_stack([1-c[0]]+[c[i-1]-c[i] for i in range(1,len(c))]+[c[-1]])
def cloth(k):
 s=Usd.Stage.Open(str(MODELS/(k+'.usdz')));m=UsdGeom.Mesh.Get(s,'/Actor/Body'); p=np.array(m.GetPointsAttr().Get());n=np.array(m.GetNormalsAttr().Get());f=np.array(m.GetFaceVertexIndicesAttr().Get()).reshape(-1,3);u=np.array(UsdGeom.PrimvarsAPI(m).GetPrimvar('st').Get());return p,n,f,u
def weights(p,uv,f):
 x=p[:,0];ax=abs(x);y=p[:,1];z=p[:,2];v=1-uv[:,1];boots=(v>=336/512)&(uv[:,0]>=368/512);head=(v>=336/512)&(uv[:,0]<216/512)
 # In this A-pose sleeve and torso regions physically separate below the armpit; keep the junction continuous. Shared xyz seams have identical weights regardless of UV except dedicated head and boots.
 boundary=np.interp(y,[.80,1.,1.20,1.32,1.43,1.53,1.64],[.25,.25,.25,.23,.197,.167,.155]);out=S(ax,boundary-.028,boundary+.028)*S(y,.772,.828)*(1-S(y,1.562,1.64));out[head|boots]=0
 # Flood a welded garment surface from confident cuff and torso anchors. A sleeve can overlap the body in X without being connected there. Distances travel along cloth edges, not through the air; the upper arm remains a broad falloff at its shoulder seam.
 from scipy.sparse import coo_matrix
 from scipy.sparse.csgraph import dijkstra
 weld,ix=np.unique(np.round(p,5),axis=0,return_inverse=True);edge=np.unique(np.sort(ix[f][:,[[0,1],[1,2],[2,0]]].reshape(-1,2),1),axis=0);length=np.linalg.norm(weld[edge[:,0]]-weld[edge[:,1]],axis=1);g=coo_matrix((length,edge.T),shape=(len(weld),)*2).tocsr();g=g+g.T
 a=abs(weld[:,0]);h=weld[:,1];asrc=((a>.305)&(h<1.235)&(h>.78))|((a>.263)&(h>1.315)&(h<1.455));tsrc=((a<.125)&(h>.80))|((a<.212)&(h<1.18))|((h<.6));da=dijkstra(g,indices=np.flatnonzero(asrc),min_only=True);dt=dijkstra(g,indices=np.flatnonzero(tsrc),min_only=True);ga=np.zeros(len(weld));valid=np.isfinite(da)&np.isfinite(dt);ga[valid]=S(dt[valid]-da[valid],-.102,.095);ga[np.isfinite(da)&~np.isfinite(dt)]=1;out=ga[ix]*(1-S(y,1.56,1.64));out[head|boots]=0
 leg=(1-S(y,.888,1.040))*(1-out);leg[head]=0;leg[boots]=1;trunk=1-out-leg
 w=np.zeros((len(p),J));
 def add(names,V,fac):w[:,[NAMES.index(n) for n in names]]+=V*fac[:,None]
 add(NAMES[:6],transitions(y,[1.088,1.23,1.365,1.517,1.603],[.094,.076,.070,.050,.037]),trunk)
 for side,positive in [('Left',1),('Right',-1)]:
  sideArm=(x*positive>=0);sideLeg=S(x*positive,-(.012+.048*S(y,.73,.92)),.012+.048*S(y,.73,.92));
  # Plane normal is aligned with the actual descending A-pose limb, so a bent elbow is biased by axial distance rather than camera height.
  armAxis=np.array([.395,-.906,.153]);along=(np.column_stack([ax,y,z])-POINT[NAMES.index('LeftArm')])@armAxis
  add([side+a for a in ('Shoulder','Arm','ForeArm','Hand')],transitions(along,[.005,.265,.527],[.054,.066,.044]),out*sideArm)
  toe=S(z,.09,.179)*(1-S(y,.052,.095));ankle=S(y,.046,.128);knee=S(y,.43,.58)
  lv=np.column_stack([knee,(1-knee)*ankle,(1-knee)*(1-ankle)*(1-toe),(1-knee)*(1-ankle)*toe]);add([side+a for a in ('UpLeg','Leg','Foot','ToeBase')],lv,leg*sideLeg)
 w=np.maximum(w,0);idx=np.argsort(-w,axis=1,kind='stable')[:,:4];ww=np.take_along_axis(w,idx,axis=1);ww/=ww.sum(1,keepdims=True);assert np.isfinite(ww).all();return idx,ww
class Writer:
 names=NAMES;paths=PATHS;bind=BIND;rest=LOCAL;usd=SimpleUsdWriter.usd

def align(a,b):
 a=a/np.linalg.norm(a);b=b/np.linalg.norm(b);v=np.cross(a,b);c=a@b;h=np.linalg.norm(v);assert c>-.999;return np.eye(3) if h<1e-10 else Rotation.from_rotvec(v/h*np.arctan2(h,c)).as_matrix()
def package(out,name,text,photo=None):
 with tempfile.TemporaryDirectory() as t:
  root=Path(t);raw=root/'Actor.usda';raw.write_text(text);layer=Sdf.Layer.FindOrOpen(str(raw));assert layer and layer.Export(str(root/'Actor.usdc'))
  with (out/(name+'.usdz')).open('wb') as stream, ZipFile(stream,'w',compression=ZIP_STORED) as z:
   for file,data in [('Actor.usdc',(root/'Actor.usdc').read_bytes())]+([('Body.jpg',photo)] if photo else []):
    info=ZipInfo(file);pad=(-(stream.tell()+30+len(file)))%64
    if 0<pad<4:pad+=64
    if pad:info.extra=struct.pack('<HH',0xcafe,pad-4)+bytes(pad-4)
    z.writestr(info,data)
def get_motion(name,cache):
 row=json.loads((TOOLS/'mixamo/sources.json').read_text())['takes'][TAKES[name]];raw=cache/row['file'];assert sha256(raw.read_bytes()).hexdigest()==row['sha256'];s=Usd.Stage.Open(str(raw));sk=next(UsdSkel.Skeleton(q) for q in s.Traverse() if q.IsA(UsdSkel.Skeleton));an=next(UsdSkel.Animation(q) for q in s.Traverse() if q.IsA(UsdSkel.Animation));paths=list(map(str,sk.GetJointsAttr().Get()));names=[x.split('/')[-1] for x in paths];B=np.array(sk.GetBindTransformsAttr().Get()).transpose(0,2,1);times=an.GetRotationsAttr().GetTimeSamples();assert times==list(range(len(times))) and s.GetTimeCodesPerSecond()==30
 src=np.array([UsdSkel.ConcatJointTransforms(UsdSkel.Topology(paths),an.GetTransforms(Usd.TimeCode(t))) for t in times]).transpose(0,1,3,2);full=src[:,:,:3,:3]@B[None,:,:3,:3].transpose(0,1,3,2);sp=B[:,:3,3];W=full[:,[names.index(n) for n in NAMES]].copy()
 for side in ['Left','Right']:
  for a,b,targetEnd in [('Arm','ForeArm','ForeArm'),('ForeArm','Hand','Hand'),('UpLeg','Leg','Leg'),('Leg','Foot','Foot'),('Foot','ToeBase','ToeBase')]:
   i,j=NAMES.index(side+a),NAMES.index(side+b);si,sj=names.index(side+a),names.index(side+targetEnd);W[:,i]=W[:,i]@align(POINT[j]-POINT[i],sp[sj]-sp[si])
 # Wrist orientation must also respect the A-pose: hand middle knuckle lies distally/down instead of a horizontal T glove.
  i=NAMES.index(side+'Hand');si=names.index(side+'Hand');sj=names.index(side+'HandMiddle1');dir=POINT[i]-POINT[NAMES.index(side+'ForeArm')];W[:,i]=W[:,i]@align(dir,sp[sj]-sp[si])
 root=src[:,names.index('Hips'),:3,3]-sp[names.index('Hips')];local=W.copy();local[:,1:]=W[:,PARENTS[1:]].swapaxes(-2,-1)@W[:,1:];# Preserve the reference take's airborne timing, not a clamp that forces the
 # female jog to slide on the floor. Reference points are the authorized Mixamo toe/heel end markers, never the older Harbor rig.
 refs=[names.index(a+b) for a in ('Left','Right') for b in ('ToeBase','Toe_End')];source_floor=np.minimum.reduce(src[:,refs,1,3],axis=1);flight=np.maximum(source_floor-np.quantile(source_floor,.04)-.006,0) if name.startswith('run') else np.zeros(len(root));return W,local,root,flight

def fk(W,root):
 pos=np.empty((len(root),J,3));pos[:,0]=POINT[0]+root
 for i in range(1,J):pos[:,i]=pos[:,PARENTS[i]]+W[:,PARENTS[i]]@REST[i]
 return pos
def skin(p,idx,w,W,pos):
 d=p[:,None,:]-POINT[idx];out=0
 for j in range(4):out=out+(pos[:,idx[:,j]]+np.einsum('tvac,vc->tva',W[:,idx[:,j]],d[:,j]))*w[None,:,j,None]
 return out
def build(out,cache,photoRoot):
 out.mkdir(exist_ok=True,parents=True);models={};rep={'source':'author-generated Harbor body geometry and UVs only; new bind/weights; six canonical licensed owner Mixamo takes, matched SHA-256','joints':J,'bind_hash':sha256(POINT.astype('<f8').tobytes()).hexdigest(),'models':{},'clips':{}}
 for k in ACTORS:
  p,n,f,u=cloth(k);ids,w=weights(p,u,f);from flight_boots import foot_uv
  orig_uv=u.copy();u=foot_uv(p,u);was=(orig_uv[:,0]>=368/512)&(1-orig_uv[:,1]>480/512);assert np.array_equal(u[~was],orig_uv[~was]);assert np.count_nonzero(was)==np.any(u!=orig_uv,axis=1).sum();models[k]=(p,n,f,u,ids,w);d=out/k;d.mkdir(exist_ok=True);photo=(photoRoot/k/'Body.jpg').read_bytes();body=(p,n,f,u,[[NAMES[i] for i in row] for row in ids],w);package(d,k,Writer().usd(mesh=body,double_sided=True),photo);rep['models'][k]={'triangles':len(f),'vertices':len(p),'maxInfluences':int((w>0).sum(axis=1).max()),'geometry_and_all_nonsole_uv_unchanged':True,'sole_uv_vertices_remapped':int(was.sum()),'albedo_sha256':sha256(photo).hexdigest()}
 info={}
 for name in TAKES:
  W,local,root,flight=get_motion(name,cache);pos=fk(W,root);k='woman' if name.endswith('-female') else 'player';p,n,f,u,ids,w=models[k];boots=(1-u[:,1]>=336/512)&(u[:,0]>=368/512);soles=p[:,1]<.017;mask=boots&soles;pts=skin(p[mask],ids[mask],w[mask],W,pos);floor=pts[:,:,1].min(1);ground=floor-flight;root[:,1]-=ground;pos=fk(W,root);tr=np.broadcast_to(REST,(len(root),J,3)).copy();tr[:,0]+=root;local[-1]=local[0];tr[-1]=tr[0];package(out,name,'\n'.join(usd_format.skeleton(PATHS,BIND,LOCAL,(tr,usd_format.quaternions(local)))+['}','']));edge=np.unique(np.sort(f[:,[[0,1],[1,2],[2,0]]].reshape(-1,2),1),axis=0);length=np.linalg.norm(np.diff(p[edge],axis=1)[:,0],axis=1);edge=edge[length>.012];length=length[length>.012];sample=np.linspace(0,len(root)-1,min(19,len(root)),dtype=int);v=skin(p,ids,w,W[sample],pos[sample]);rat=np.linalg.norm(v[:,edge[:,0]]-v[:,edge[:,1]],axis=2)/length
  deform={}
  for zone,mid in [('shoulder','LeftArm'),('elbow','LeftForeArm')]:
   near=np.linalg.norm(p[edge].mean(1)-POINT[NAMES.index(mid)],axis=1)<.135;deform[zone]=np.percentile(rat[:,near],[2,50,98]).round(3).tolist()
  # Validate the full LBS sole footprint of every costume in its intended motion family, not only the pivots of one reference actor. Compute cadence in actual model units from the backward motion of the planted shoe.
  costs={};speeds=[]
  for actor,(ap,an,af,au,ai,aw) in models.items():
   if (actor=='woman')!=(name.endswith('-female')):continue
   aset=(1-au[:,1]>=336/512)&(au[:,0]>=368/512)&(ap[:,1]<.017);av=skin(ap[aset],ai[aset],aw[aset],W,pos);feet={};land={}
   for ss,sg in [('L',1),('R',-1)]:
    own=(sg*ap[aset,0]>0);sole=av[:,own];bottom=sole[:,:,1].min(1);m=ap[aset][own][:,2]>.105;toe=sole[:,m,2].mean(1);velocity=-np.gradient(toe)*30;valid=(bottom<.023)&(velocity>.18);mid=valid&(np.roll(valid,-1)|np.roll(valid,1));mid[0]=mid[-1]=False
    if actor==k and not name.startswith('idle'):speeds.extend(velocity[mid].tolist())
    feet[ss]=[round(float(bottom.min()),5),round(float(bottom.max()),4)];land[ss]=int((bottom<.018).sum());assert bottom.min()>-.004 and land[ss]>0
   costs[actor]={'left_right_sole_range_m':feet,'stance_frames':land}
  if speeds:assert .35<float(np.median(speeds))<7.5
  contact=np.round(floor-ground,4);side=[pos[:,NAMES.index('LeftArm'),1]-pos[:,NAMES.index('LeftHand'),1],pos[:,NAMES.index('RightArm'),1]-pos[:,NAMES.index('RightHand'),1]];info[name]={'frames':len(root),'stanceSpeed_m_s':round(float(np.median(speeds)),5) if speeds else None,'all_suits':costs,'soleRange_m':[float(contact.min()),float(contact.max())],'groundedFrames':int((contact<.006).sum()),'minWristBelowShoulder_m':round(float(np.min(side)),4),'edgeRatios_p02_p50_p98':deform};assert abs(contact.min())<.015 and np.min(side)>.055 and np.isfinite(rat).all();print(name,info[name],flush=True)
 rep['clips']=info;(out/'rig-audit.json').write_text(json.dumps(rep,indent=2)+'\n')
if __name__=='__main__':build(Path(os.getenv('CREW_RIG_OUT',R/'independent')),Path(os.getenv('CREW_MIXAMO_CACHE',R/'private-approved-takes')),Path(os.getenv('CREW_PHOTOS',R/'suits')))
