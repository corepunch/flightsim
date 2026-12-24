"""Original analytic body kinematics in nominal 1.79m actor metres.

No reference motion data and no geometry modification: rotations are solved
against the existing wardrobe's original 38-joint bind.
"""
from dataclasses import dataclass
from math import sin,cos,pi
import numpy as np

SCALE=1.79/1.88
I=np.eye(3)
UP=np.array([0.,1.,0.])

def rx(a):
 c,s=cos(a),sin(a);return np.array([[1,0,0],[0,c,-s],[0,s,c]])
def ry(a):
 c,s=cos(a),sin(a);return np.array([[c,0,s],[0,1,0],[-s,0,c]])
def rz(a):
 c,s=cos(a),sin(a);return np.array([[c,-s,0],[s,c,0],[0,0,1]])
def unit(a):
 d=np.linalg.norm(a)
 if d<1e-8:raise ValueError('zero direction')
 return a/d

def aim(a,b):
 a,b=unit(a),unit(b);c=float(a@b)
 if c<-1+1e-8:
  axis=unit(np.cross(a,I[np.argmin(abs(a))]));return 2*np.outer(axis,axis)-I
 x,y,z=np.cross(a,b);k=np.array([[0,-z,y],[z,0,-x],[-y,x,0]])
 return I+k+k@k/(1+c)

def limb(a,b,target,pole):
 d0=np.linalg.norm(target);d=np.clip(d0,abs(a-b)+1e-6,a+b-1e-6);axis=unit(target)
 bend=pole-axis*(axis@pole)
 if np.linalg.norm(bend)<1e-6:bend=np.cross(axis,I[np.argmin(abs(axis))])
 side=unit(bend);along=(a*a-b*b+d*d)/(2*d)
 u=axis*along+side*np.sqrt(max(0,a*a-along*along));return u,axis*d-u

@dataclass
class Pose:
 rot:dict
 points:dict
 shift:np.ndarray

def solve(rig,pelvis,yaw,pitch,roll,sit,feet,hands,*,head_yaw=None,hip_yaw=None,arm_poles=None):
 bind={name:p*SCALE for name,p in rig.points.items()}
 torso=ry(yaw);hip=ry(yaw if hip_yaw is None else hip_yaw);lower=ry(yaw if hip_yaw is None else (yaw+hip_yaw)*.5);head=ry(yaw if head_yaw is None else head_yaw);rollf=rz(roll)
 R=lambda a: torso@rollf@rx(a)
 rot={'world':I,'Normal':I,'Pelvis':hip@rollf@rx(pitch[0]),'Spine_1':lower@rollf@rx(pitch[1]),
      'Spine_2':R(pitch[2]),'Neck':R(pitch[3]),'Head':head@rx(pitch[4]),
      'Bip01_L_Clavicle':R(pitch[5]),'Bip01_R_Clavicle':R(pitch[5])}
 points={}; shift=np.asarray(pelvis)-bind['Pelvis']
 for i,name in enumerate(rig.names):
  parent=rig.names[rig.parents[i]] if i else None
  points[name]=bind[name]+shift if not parent else points[parent]+rot[parent]@(bind[name]-bind[parent])
  if name.endswith('Thigh'):
   side=name[:2];sign=1 if side=='L_' else -1;knee,foot=side+'Calf',side+'Foot';ankle,fyaw,fpitch=feet[side]
   pole=hip@np.array([sign*.14,sit,1.-.84*sit])
   v0=bind[knee]-bind[name];v1=bind[foot]-bind[knee]
   u,v=limb(np.linalg.norm(v0),np.linalg.norm(v1),np.asarray(ankle)-points[name],pole)
   rot[name]=aim(hip@v0,u)@hip;rot[knee]=aim(rot[name]@v1,v)@rot[name];rot[foot]=ry(fyaw)@rx(fpitch)
  elif name.endswith('UpperArm'):
   side=name[:2];sign=1 if side=='L_' else -1;elbow,hand,finger=(side+n for n in ('ForeArm','Hand','Finger'))
   wrist,grip,weight,contact,*extra=hands[side]
   grip_axis=extra[0] if extra else None;curl=extra[1] if len(extra)>1 else weight
   if contact is not None:
    g=np.asarray(contact);direction=unit(g-points[name]) if grip_axis is None else unit(grip_axis);w=g-direction*np.linalg.norm(bind[finger]-bind[hand])
    wrist=np.asarray(wrist)*(1-weight)+w*weight;grip=np.asarray(grip)*(1-weight)+g*weight
   v0=bind[elbow]-bind[name];v1=bind[hand]-bind[elbow]
   pole=torso@np.array(arm_poles[side] if arm_poles and side in arm_poles else [sign*.74,-.83,-.17])
   u,v=limb(np.linalg.norm(v0),np.linalg.norm(v1),np.asarray(wrist)-points[name],pole)
   rot[name]=aim(torso@v0,u)@torso;rot[elbow]=aim(rot[name]@v1,v)@rot[name]
   handpos=points[name]+u+v
   rot[hand]=aim(rot[elbow]@(bind[finger]-bind[hand]),np.asarray(grip)-handpos)@rot[elbow]
   if curl>0:
    rot[finger]=rot[hand]@rz(-sign*.36*curl);rot[side+'Finger01']=rot[finger]@rz(-sign*.22*curl)
  if name not in rot:rot[name]=rot[parent]
 return Pose(rot,points,shift)

def local_from_car(p,origin,side=-1):
 x,y,z=np.asarray(p)-np.array([origin[0],0.,origin[1]])
 return np.array([side*z,y,-side*x])

def car_from_local(p,origin,side=-1):
 x,y,z=p
 return np.array([origin[0]-side*z,y,origin[1]+side*x])

def rotate_pose(rig,pose,R):
 root=rig.points['world']*SCALE
 return Pose({k:R@v for k,v in pose.rot.items()},{k:R@v for k,v in pose.points.items()},R@(root+pose.shift)-root)

def reflect_pose(rig,pose):
 M=np.diag([-1.,1.,1.]);root=rig.points['world']*SCALE
 def swap(n):
  if 'L_' in n:return n.replace('L_','R_',1)
  if 'R_' in n:return n.replace('R_','L_',1)
  return n
 rot={name:M@pose.rot[swap(name)]@M for name in rig.names}
 points={};shift=M@(root+pose.shift)-root
 for i,name in enumerate(rig.names):
  parent=rig.names[rig.parents[i]] if i else None
  points[name]=rig.points[name]*SCALE+shift if not parent else points[parent]+rot[parent]@((rig.points[name]-rig.points[parent])*SCALE)
 return Pose(rot,points,shift)


def clip(rig,poses):
    """Emit the existing Rig's native local translation/quaternion channels."""
    local=[]
    for pose in poses:
        rotations=[]
        for i,name in enumerate(rig.names):
            parent=pose.rot[rig.names[rig.parents[i]]] if i else I
            rotations.append(parent.T@pose.rot[name])
        local.append(rotations)
    return rig.clip(np.asarray(local),np.asarray([p.shift/SCALE for p in poses]))
