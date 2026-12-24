"""Independently authored Harbor car entry, exit and seated clips.

Uses the fitted Harbor vehicle cookbook attachments and original wardrobe
rig only. No source-game motion or geometry, no Blender.
"""
from pathlib import Path
from dataclasses import dataclass
from math import pi
import argparse,functools,json
import numpy as np
from pose_math import *
import usd_format as usd

REFERENCE_CUSHION=.48
REFERENCE_HEIGHT=1.79
SEAT=np.array([-.405,.06])
# Canonical root path and contact events, shared by every shape profile.
ROOT_KEYS=[(0,[-1.42,.25]),(5,[-1.36,.25]),(6,[-1.47,.31]),(8,[-1.82,.20]),
           (11,[-2.03,-.06]),(13,[-1.78,.16]),(14,[-1.58,.10]),(15,[-1.37,-.105]),(16,[-1.14,-.12]),(19,[-.80,-.08]),
           (21,[-.62,-.015]),(25,[-.405,.06]),(35,[-.405,.06])]
OPEN_KEYS=[(0,0),(5,0),(11,1),(19.5,1),(23,.5),(28,.18),(33,0),(35,0)]
YAW_KEYS=[(0,0),(5,.03),(8,.18),(11,.28),(13,.35),(16,.67),(19,1.22),(21,pi/2),(35,pi/2)]
TORSO_YAW=[(0,0),(5,.03),(8,.18),(11,.28),(13,.27),(16,.34),(18,.45),(19,.60),(20,1.02),(22,pi/2),(35,pi/2)]
ENTRY_REPRESENTATIVES={'normal':('normal','harbor-panel-sedan'),'low':('low','marlin'),'short':('short','pico'),
       'van':('van','muelle'),'raised':('normal','sierra'),'raised-short':('short','cayo')}

def smooth(t):return np.clip(t,0.,1.)**2*(3-2*np.clip(t,0.,1.))
def lerp(a,b,t):return np.asarray(a)*(1-t)+np.asarray(b)*t
@functools.lru_cache(maxsize=256)
def keyed(payload):
    times=np.array([row[0] for row in payload],float);values=np.array([row[1] for row in payload],float)
    # Shape-preserving Hermite tangents: ordinary motion continues through
    # monotone authored knots; planted/held intervals remain exactly still.
    h=np.diff(times);d=np.diff(values,axis=0)/h.reshape((-1,)+(1,)*(values.ndim-1));m=np.zeros_like(values)
    for i in range(1,len(times)-1):
        a,b=d[i-1],d[i];sign=(a*b)>0;w1=2*h[i]+h[i-1];w2=h[i]+2*h[i-1]
        m[i]=np.where(sign,(w1+w2)/(w1/np.where(sign,a,1.)+w2/np.where(sign,b,1.)),0.)
    return times,values,m
def curve(keys,frame):
    payload=tuple((a,tuple(b) if hasattr(b,'__len__') else b) for a,b in keys)
    times,values,m=keyed(payload)
    if frame<=times[0]:return values[0].copy()
    if frame>=times[-1]:return values[-1].copy()
    i=np.searchsorted(times,frame,side='right')-1
    h=times[i+1]-times[i];t=(frame-times[i])/h
    return (2*t**3-3*t**2+1)*values[i]+(t**3-2*t**2+t)*h*m[i]+(-2*t**3+3*t**2)*values[i+1]+(t**3-t**2)*h*m[i+1]
def blend(x):
    return float(np.clip((x-ROOT_KEYS[0][1][0])/(SEAT[0]-ROOT_KEYS[0][1][0]),0,1))

@dataclass
class Door:
    name:str
    pivot:np.ndarray
    angle:float
    outer:np.ndarray
    inner:np.ndarray
    inner_closed:np.ndarray
    seat:np.ndarray
    lift:float
    floor:float
    wheel:np.ndarray
    seat_profile:str
    entry_profile:str
    geometry:dict
    reference:object=None

    @classmethod
    def load(cls,path):
        asset=json.loads(path.read_text())
        o=asset["occupant"]
        return cls(path.stem,np.array(o["hinge"]),float(o["angle"]),np.array(o["outer"]),
                   np.array(o["innerOpen"]),np.array(o["innerClosed"]),np.array(o["seatXZ"]),
                   float(o["cushion"])-REFERENCE_CUSHION,float(o["floor"]),np.array(o["wheel"]),
                   o["seatProfile"],o["entryProfile"],asset)

    def at(self,point,opening):
        return self.pivot+ry(self.angle*opening)@(point-self.pivot)

    def delta(self,opening):
        ref=self.reference
        return (self.at(self.outer,opening)-ref.at(ref.outer,opening))[[0,2]]

    def fitted(self,root,opening):
        t=blend(root[0]);rd=self.delta(opening);sd=self.seat-SEAT
        return root+lerp(rd,sd,t),self.lift*t

    def local(self,p,root,opening):
        fit,y=self.fitted(root,opening)
        return local_from_car(np.asarray(p)-[0,y,0],fit)

    def outside_foot(self,p,opening):
        p=np.asarray(p);t=blend(p[0]);xz=p[[0,2]]+lerp(self.delta(opening),self.seat-SEAT,t)
        return np.array([xz[0],p[1],xz[1]])


class Cabins:
    def __init__(self,vehicles):
        vehicles=Path(vehicles)
        paths=[vehicles/"harbor-panel-sedan.json"]+[
            vehicles/"lineup"/(row["id"]+".json")
            for row in json.loads((vehicles/"lineup/fleet.json").read_text())]
        self.doors={p.stem:Door.load(p) for p in paths}
        ref=self.doors["harbor-panel-sedan"]
        np.testing.assert_allclose(ref.seat,SEAT,atol=.00005)
        for door in self.doors.values():door.reference=ref
        for key,(profile,name) in ENTRY_REPRESENTATIVES.items():
            item=self.doors[name]
            assert item.entry_profile==key and item.seat_profile==profile
        self.targets={}
        for profile in POSTURES:
            points=[]
            for door in self.doors.values():
                if door.seat_profile==profile:
                    points.extend([[door.floor-door.lift,door.seat[0]-door.wheel[0],
                                    door.wheel[1]-door.lift,door.seat[1]-door.wheel[2]]]*
                                  (2 if door.name=="harbor-panel-sedan" else 1))
            self.targets[profile]=np.mean(points,axis=0)

    def limbs(self,profile,driver):
        floor,x,y,z=self.targets[profile];feet={};hands={}
        for side,sign in (("L_",1),("R_",-1)):
            depth=.44 if profile=="van" else .56 if profile=="short" else .642
            feet[side]=([sign*.145,floor+.083*SCALE,depth+(.045 if driver and sign<0 else 0)],0,0)
            if driver:
                wrist=np.array([x+sign*.151,y-.021,z-.088]);grip=np.array([x+sign*.158,y+.005,z])
            else:
                wrist=np.array([sign*.143,.80,.24]);grip=np.array([sign*.134,.755,.314])
            hands[side]=(wrist,grip,1 if driver else 0,None)
        return feet,hands

# Authored profile knots from iterative actual-mesh fit. Hip height/forward,
# lower/upper spine pitch, neck/head pitch. Cabin wheel and foot landmarks are
# calculated afresh from the cooked vehicles, not copied from another motion.
POSTURES={'normal': (0.576631, 0.079729, -0.480116, -0.480242, 0.129994, 0.090483), 'low': (0.562357, 0.079992, -0.619221, -0.619961, 0.397481, 0.092427), 'short': (0.550474, 0.068515, -0.389997, -0.48, 0.13005, 0.056201), 'van': (0.607587, -0.026, -0.120013, -0.19999, 0.130203, 0.054043)}


def final_pose(rig,cabins,profile,driver):
    y,z,a,b,nk,hd=POSTURES[profile]
    feet,hands=cabins.limbs(profile,driver)
    return solve(rig,[0,y,z],0,(-.13,a,b,nk,hd,b*.44),0,1,feet,hands)


def frame_pose(rig,cabins,door,profile,frame,driver):
    root=curve(ROOT_KEYS,frame);opening=float(curve(OPEN_KEYS,frame));yaw=float(curve(YAW_KEYS,frame));torsoYaw=float(curve(TORSO_YAW if profile!='low' else [(0,0),(5,.03),(8,.18),(11,.28),(13,.27),(16,.34),(18,.45),(19,.60),(20,.75),(22,1.12),(24,pi/2),(35,pi/2)],frame))
    c=POSTURES[profile];sy,sz,a,b,nk,hd=c;seat_pitch=(-.13,a,b,nk,hd,b*.44);seat_feet,seat_hands=cabins.limbs(profile,driver)
    if frame==35:return rotate_pose(rig,final_pose(rig,cabins,profile,driver),ry(pi/2)),root,opening,{}
    reachBend=float(np.clip((1.0-door.outer[1])*.80,0,.16));extraDuck=.045 if profile=='low' else 0
    y=float(curve([(0,.935),(5,.925-.8*reachBend),(11,.93-reachBend),(14,.79),(16,.71),(17,.67),(18,.63),(20,sy-.06-extraDuck*.4),(24,sy-.04-extraDuck),(28,sy-.035-extraDuck*.5),(32,sy),(35,sy)],frame))
    if profile=='van':y+=float(curve([(0,0),(14,0),(17,.10),(19,.18),(21,.15),(23,.08),(26,0),(35,0)],frame))
    if profile=='low':y+=float(curve([(0,0),(17,0),(19,.03),(20,.035),(22,0),(35,0)],frame))
    forward=float(curve([(0,0),(16,0),(22,sz*.65),(28,sz),(35,sz)],frame))
    back=float(curve([(0,0),(13,0),(16,-.075),(18,-.045),(21,0),(35,0)],frame))
    pelvis=np.array([0,y,back])+ry(yaw)@np.array([0,0,forward])
    if door.name=='cayo':pelvis[0]+=float(curve([(0,0),(13,0),(15,.038),(17,0),(35,0)],frame))
    if door.name in ('muelle','cayo'):
        lean=float(curve([(0,0),(7,0),(10,.075),(11,.075),(13,0),(35,0)],frame))
        pelvis+=local_from_car((ry(door.angle*opening)@np.array([-1.,0,0]))*lean,[0,0])
    pitch=curve([(0,(0,.02,.02,0,0,0)),(6,(.04,.20,.27,.12,.06,.14)),
      (11,(.02,.18,.25,.10,.06,.18)),(14,(.18,.82,1.05,.60,.60,.65)),
      (17,(.25,1.05,1.23,.85,.85,.75)),(19,(.16,.85,1.02,.66,.66,.58)),
      (21,(.07,.42,.62,.40,.48,.30)),(24,(-.03,.22,.38,.28,.32,.16)),
      (28,seat_pitch),(32,seat_pitch),(35,seat_pitch)],frame)
    # Keep the head down through the narrow front roof/pillar while hips
    # settle and torso turns. Especially important for taller NPC scalings.
    nod=float(curve([(0,0),(18,0),(20,.14),(21,.19),(23,.10),(25,0),(35,0)],frame))
    pitch[3]+=nod*.60;pitch[4]+=nod
    if profile=='low':pitch+=float(curve([(0,0),(17,0),(19,.09),(20,.09),(22,0),(35,0)],frame))*np.array([0,.5,1.,1.,.7,.5])
    roll=float(curve([(0,0),(15,0),(19,-.10),(23,-.18),(29,-.08),(33,0),(35,0)],frame))
    sit=float(curve([(0,0),(13,0),(16,.4),(20,1),(35,1)],frame))
    feet={}
    for side,sign in [('L_',1),('R_',-1)]:
        # Fixed actual outside ground contacts; carry the ankle up over the
        # actual rocker, then lower to the measured fitted cabin floor.
        sf=seat_feet[side][0]
        dest=np.array([door.seat[0]-sf[0],sf[1]+door.lift,door.seat[1]-sf[2]])
        if side=='L_':
            keys=[(0,[-1.42,.078,.12]),(5,[-1.42,.078,.12]),(6.5,[-1.70,.18,.07]),
             (8,[-1.95,.078,-.05]),(12,[-1.95,.078,-.05]),(14,[-1.66,.19,.02]),
             (16,[-1.47,.078,.08]),(17,[-1.47,.078,.08]),(18.5,[-1.30,.20,.11]),(19.8,[-1.24,.078,.06]),(20.8,[-1.24,.32,.03]),(22,[-1.22,.58,-.02])]
            actual=[(f,door.outside_foot(p,0 if f<=5 else .65 if f<=6.5 else 1 if f<=17 else .56)) for f,p in keys]
            if profile in ('low','van'):
                # Leading foot carries weight before trailing shoe lifts.
                actual=actual[:-3]+[(19,door.outside_foot([-1.24,.078,.06],.56)),(20.3,door.outside_foot([-1.24,.49 if profile=='van' else .34,.03],.56)),(22,door.outside_foot([-1.22,.80 if profile=='van' else .58,-.02],.56))]
            actual.extend([(23,door.outside_foot([-.91,.66+max(0,door.lift)*.7+(.09 if profile=='van' else 0),-.13],.5)),(26,dest),(35,dest)])
            fyaw=float(curve([(0,0),(20,0),(26,pi/2),(35,pi/2)],frame))
        else:
            keys=[(0,[-1.42,.078,.38]),(6,[-1.42,.078,.38]),(8,[-1.81,.20,.30]),
             (10,[-2.11,.078,.14]),(11,[-2.11,.078,.14]),(12.5,[-1.85,.17,.24]),
             (14,[-1.55,.078,.28]),(15,[-1.40,.40+max(0,door.lift)*.4,.13]),
             (17,[-.93,.625+max(0,door.lift)*.7+(.10 if profile=='van' else 0),-.36])]
            actual=[(f,door.outside_foot(p,0 if f<=6 else .5 if f==8 else 1)) for f,p in keys]
            actual.extend([(19 if profile in ('low','van') else 20,dest),(35,dest)])
            fyaw=float(curve([(0,0),(13,0),(20,pi/2),(35,pi/2)],frame))
        world=curve(actual,frame);feet[side]=(door.local(world,root,opening),fyaw,0)
    hands={};targets_out={}
    for side,sign in [('L_',1),('R_',-1)]:
        wrist=pelvis+ry(torsoYaw)@np.array([sign*.235,-.14,.055]);grip=wrist+ry(torsoYaw)@np.array([0.,-.09,.020])
        if side=='L_':
            weight=float(curve([(0,0),(5,1),(10,1),(11,.30),(13,.12),(17,.35),(20,1),(30,1),(34,0),(35,0)],frame));inner=smooth((frame-10.5)/9.5)
            liner=lerp(door.inner_closed,door.inner,opening)
            grab=lerp(door.at(door.outer-np.array([.025,0,0]),opening),door.at(liner+np.array([.022,0,0]),opening),inner);grab[1]+=.085*np.sin(pi*inner)
            axis=local_from_car(ry(door.angle*opening)@np.array([0.,-.82,-.57]),[0,0])
            contact=door.local(grab,root,opening)
            if weight>.95:targets_out['L_Finger']=contact
        else:
            weight=0.;contact=None;axis=None
            support=pelvis+ry(torsoYaw)@np.array([-.12,.15,.20])
            w=smooth((frame-12)/4)*(1-smooth((frame-22)/6))
            wrist=lerp(wrist,support,w);grip=lerp(grip,support+ry(torsoYaw)@np.array([.02,-.06,.04]),w)
        sw,sg,_,_=seat_hands[side]
        destw=door.local([door.seat[0]-sw[0],sw[1]+door.lift,door.seat[1]-sw[2]],root,opening)
        destg=door.local([door.seat[0]-sg[0],sg[1]+door.lift,door.seat[1]-sg[2]],root,opening)
        settle=smooth((frame-(27 if side=='L_' else 20))/(8 if side=='L_' else 9))
        wrist=lerp(wrist,destw,settle);grip=lerp(grip,destg,settle)
        hands[side]=(wrist,grip,weight,contact,axis,max(weight,settle if driver else 0))
    tuck=float(curve([(0,0),(12,0),(15,1),(24,1),(30,0),(35,0)],frame))
    poles={'R_':lerp([-.74,-.83,-.17],[-.25,-.9,-.35],tuck)}
    headYaw=torsoYaw-float(curve([(0,0),(18,0),(20,.14),(21,.20),(23,.10),(25,0),(35,0)],frame))
    p=solve(rig,pelvis,torsoYaw,pitch,roll,sit,feet,hands,hip_yaw=yaw,head_yaw=headYaw,arm_poles=poles)
    return p,root,opening,targets_out
def route(rig,cabins,key):
    profile,name=ENTRY_REPRESENTATIVES[key];door=cabins.doors[name];left=[];passenger=[];samples=[];contacts=[]
    for i in range(36):
        p,root,opening,target=frame_pose(rig,cabins,door,profile,i,True);left.append(p);contacts.append(target)
        samples.append(dict(offset=np.round(root,4).tolist(),opening=round(opening,6)))
        q,_,_,_=frame_pose(rig,cabins,door,profile,i,False);passenger.append(reflect_pose(rig,q))
    right=[dict(offset=[-r['offset'][0],r['offset'][1]],opening=r['opening']) for r in samples]
    c=POSTURES[profile];y,z,a,b,nk,hd=c;pitch=(-.13,a,b,nk,hd,b*.44)
    driver_feet,driver_hands=cabins.limbs(profile,True);pass_feet,pass_hands=cabins.limbs(profile,False)
    for frame in range(1,13):
        t=frame/12;weight=smooth(t);root=lerp(SEAT*[-1,1],SEAT,weight)
        rise=.015*4*weight*(1-weight);feet={};hands={}
        for side in ('L_','R_'):
            f=lerp(pass_feet[side][0],driver_feet[side][0],weight);f[1]+=rise
            feet[side]=(ry(-pi/2)@f,-pi/2,0)
            a,b,_,_=pass_hands[side];u,v,_,_=driver_hands[side]
            # Hands stay on lap until wheel is reachable in the final seat.
            destw=local_from_car([SEAT[0]-u[0],u[1],SEAT[1]-u[2]],root,side=1)
            destg=local_from_car([SEAT[0]-v[0],v[1],SEAT[1]-v[2]],root,side=1)
            w=smooth((t-.58)/.42)
            hands[side]=(lerp(ry(-pi/2)@a,destw,w),lerp(ry(-pi/2)@b,destg,w),0,None)
        pelvis=ry(-pi/2)@np.array([0,y+rise,z]);roll=.055*4*weight*(1-weight)
        passenger.append(solve(rig,pelvis,-pi/2,pitch,roll,1,feet,hands));right.append(dict(offset=np.round(root,4).tolist(),opening=0.))
    passenger[-1]=rotate_pose(rig,left[-1],ry(pi))
    return left,passenger,samples,right,contacts,door

def fitted_meta(door,meta,side,frame):
    # Runtime first fits the authored integer metadata, then linearly
    # interpolates its two actual offsets/lifts. Match that exactly.
    if "_span" in meta:
        a,b=meta["_span"];x,u=fitted_meta(door,a,side,int(frame));y,v=fitted_meta(door,b,side,int(frame)+1)
        return (x+y)/2,(u+v)/2
    root=np.array(meta['offset'])
    if side<0:return door.fitted(root,meta["opening"])
    if frame<36:
        fit,y=door.fitted(root*[-1,1],meta["opening"]);return fit*[-1,1],y
    t=(root[0]+SEAT[0])/(2*SEAT[0]);sd=door.seat-SEAT
    return root+lerp(sd*[-1,1],sd,t),door.lift

def seat_blend(meta,side,frame):
    if "_span" in meta:
        a,b=meta["_span"]
        return (seat_blend(a,side,int(frame))+seat_blend(b,side,int(frame)+1))/2
    return blend(meta["offset"][0]*(-side)) if frame<36 else 1.0


def cook(rig,vehicles,out,*,write_fit=True):
    cabins=Cabins(vehicles);out=Path(out);out.mkdir(parents=True,exist_ok=True)
    metadata=None
    for key in ENTRY_REPRESENTATIVES:
        left,right,a,b,contacts,door=route(rig,cabins,key)
        assert len(left)==len(a)==36 and len(right)==len(b)==48
        assert a[-1]["offset"]==b[-1]["offset"] and a[0]["opening"]==a[-1]["opening"]==0
        # The timing path is common. The actual handle/hinge and seat
        # attachment fit are applied once by HCarTracks.fittedTo.
        if metadata is None:
            metadata=(a,b)
            for name,data in (("car-entry",a),("car-entry-right",b)):
                (out/(name+".json")).write_text(json.dumps(data,separators=(",",":"))+"\n")
        else:assert metadata==(a,b)
        suffix="" if key=="normal" else "-"+key
        for side,poses in (("",left),("-right",right)):
            t,q=clip(rig,poses)
            assert np.isfinite(t).all() and np.isfinite(q).all()
            # Exit is exactly this clip sampled backwards by HPeople.
            # Do not ship duplicate reversed joint channels.
            usd.cook(rig.usd(clip=(t,q)),"car-entry"+side+suffix+".usdz",out)
        profile=ENTRY_REPRESENTATIVES[key][0]
        expected=rotate_pose(rig,final_pose(rig,cabins,profile,True),ry(pi/2))
        for joint in rig.names:
            np.testing.assert_allclose(left[-1].points[joint],expected.points[joint],atol=1e-7)
            np.testing.assert_allclose(right[-1].points[joint],ry(pi)@expected.points[joint],atol=1e-7)
    for profile in POSTURES:
        suffix="" if profile=="normal" else "-"+profile
        for name,driver in (("seat-driver",True),("seat-passenger",False)):
            p=final_pose(rig,cabins,profile,driver)
            usd.cook(rig.usd(clip=clip(rig,[p,p])),name+suffix+".usdz",out)
    # The historical source-derived exits and redundant reversed profiles
    # are not part of the current shipping package.
    for obsolete in out.glob("car-exit*.usdz"):obsolete.unlink()
    if write_fit:
        from fit_vehicle_cast import write_catalog
        write_catalog(rig,cabins,out)


if __name__=="__main__":
    from wardrobe_rig import Rig
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--basemesh",required=True,type=Path)
    parser.add_argument("--vehicles",required=True,type=Path)
    parser.add_argument("output",type=Path)
    args=parser.parse_args()
    cook(Rig(args.basemesh),args.vehicles,args.output)
