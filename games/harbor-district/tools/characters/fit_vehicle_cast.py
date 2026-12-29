"""Measure full cooked skins against the actual Harbor vehicle roofs and rims.

The small runtime cast table is a result of geometric tests, not a guessed
height range. Uses Apple's existing usdcat and NumPy, no new dependencies.
"""
from pathlib import Path
import json,subprocess
import numpy as np
from pose_math import *
import original_doors as motion
import usd_format
from cast_design import manifest as cast_manifest


def numbers(row):
    return np.fromstring(row.translate(str.maketrans('','','()[]')),sep=',')


def field(scene,name):
    return scene.split(' '+name+' = ',1)[1].splitlines()[0]


def wardrobe_directory(out):
    # Motion-only cooks in a scratch directory use the shipped skins.
    return out if (out/"player.usdz").exists() else Path(__file__).resolve().parents[2]/"data/people"


def mesh(path,rig,*,triangles=False):
    text=subprocess.check_output(["usdcat",str(path)],text=True)
    p=numbers(field(text,"points")).reshape(-1,3)
    j=numbers(field(text,"primvars:skel:jointIndices")).astype(int).reshape(-1,4)
    w=numbers(field(text,"primvars:skel:jointWeights")).reshape(-1,4)
    b=numbers(field(text,"bindTransforms")).reshape(-1,4,4).transpose(0,2,1)
    np.testing.assert_allclose(b,rig.bind,atol=1e-6)
    if triangles:
        return p,j,w,numbers(field(text,"faceVertexIndices")).astype(int).reshape(-1,3)
    return p,j,w


def skin(rig,pose,model):
    p,j,w=model
    bind=rig.bind[:,:3,3]*SCALE
    pos=np.array([pose.points[n] for n in rig.names]);rot=np.array([pose.rot[n] for n in rig.names])
    return np.sum(w[:,:,None]*(pos[j]+np.einsum("nkij,nkj->nki",rot[j],p[:,None,:]*SCALE-bind[j])),axis=1)


def head_mesh(model):
    p,j,w=model;k=p[:,1]>1.64
    return p[k],j[k],w[k]


def midpoint(rig,a,b):
    # A normalized shortest-arc quaternion sum is exactly spherical
    # interpolation at t=.5, using the local rotation channels.
    rows=[]
    for p in (a,b):
        rows.append([p.rot[rig.names[rig.parents[i]]].T@p.rot[n] if i else p.rot[n]
                     for i,n in enumerate(rig.names)])
    q=usd_format.quaternions(np.asarray(rows)).sum(0)
    q/=np.linalg.norm(q,axis=1,keepdims=True)
    w,x,y,z=q.T
    r=np.stack([1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w),
                2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w),
                2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)],axis=1).reshape(-1,3,3)
    bind={n:p*SCALE for n,p in rig.points.items()}
    rot={};pts={};shift=(a.shift+b.shift)/2
    for i,n in enumerate(rig.names):
        parent=rig.names[rig.parents[i]] if i else None
        rot[n]=rot[parent]@r[i] if parent else r[i]
        pts[n]=pts[parent]+rot[parent]@(bind[n]-bind[parent]) if parent else bind[n]+shift
    return Pose(rot,pts,shift)


def samples(rig,ps,ms):
    for i,(p,m) in enumerate(zip(ps,ms)):
        yield i,p,m
        if i+1<len(ps):
            n=ms[i+1]
            yield i+.5,midpoint(rig,p,ps[i+1]),dict(offset=(np.array(m["offset"])+n["offset"])/2,
                                                  opening=(m["opening"]+n["opening"])/2,_span=(m,n))


def roof(door,moving=True):
    triangles=[]
    for part in door.geometry["parts"]:
        if part["material"] not in ("body","window"):continue
        t=np.asarray(part["positions"]).reshape(-1,3)[np.asarray(part["indices"]).reshape(-1,3)]
        ok=t[:,:,1].min(1)>.91;normal=np.cross(t[:,1]-t[:,0],t[:,2]-t[:,0]);ok&=abs(normal[:,1])>1e-8
        if not moving:
            for item in part.get("panels",()):
                if item["name"] in ("frontLeft","frontRight","rearLeft","rearRight"):
                    ok[item["start"]//3:item["end"]//3]=False
        triangles.extend(t[ok])
    t=np.asarray(triangles);u=t[:,1]-t[:,0];v=t[:,2]-t[:,0]
    inv=np.linalg.inv(np.stack([u[:,[0,2]],v[:,[0,2]]],axis=2))
    base=t[:,0,[0,2]];dy=np.stack([u[:,1],v[:,1]],axis=1);height=t[:,0,1]
    def margin(p):
        q=np.einsum("tij,tpj->tpi",inv,p[None,:,[0,2]]-base[:,None,:])
        hit=(q.min(-1)>=-1e-6)&(q.sum(-1)<=1+1e-6)
        level=height[:,None]+np.einsum("tpi,ti->tp",q,dy)
        above=np.max(np.where(hit,level,-np.inf),axis=0)
        valid=np.isfinite(above)
        return float(np.min(above[valid]-p[valid,1])) if valid.any() else np.inf
    return margin


def measurements(rig,cabins,actors,cast):
    library={k:motion.route(rig,cabins,k) for k in motion.ENTRY_REPRESENTATIVES}
    cache={}
    for key,(left,right,a,b,_,_) in library.items():
        for side,ps,ms in ((-1,left,a),(1,right,b)):
            frames=list(samples(rig,ps,ms))
            for row in cast:
                head=head_mesh(actors[row["key"]]);ratio=row["height"]/motion.REFERENCE_HEIGHT
                cache[key,side,row["key"]]=[(f,m,skin(rig,p,head)*ratio@ry(-side*pi/2).T) for f,p,m in frames]
    result={}
    for name,door in cabins.doors.items():
        key=door.entry_profile;profile=door.seat_profile
        fixed=roof(door,moving=False);closed=roof(door)
        seated=motion.final_pose(rig,cabins,profile,True)
        passenger=motion.final_pose(rig,cabins,profile,False)
        drivers=[];passengers=[];detail={}
        for row in cast:
            identity=row["key"];actor=actors[identity];ratio=row["height"]/motion.REFERENCE_HEIGHT
            clearance=np.inf;worst=None
            for side in (-1,1):
                for f,m,head in cache[key,side,identity]:
                    origin,lift=motion.fitted_meta(door,m,side,f)
                    t=motion.seat_blend(m,side,f)
                    lift+=motion.REFERENCE_CUSHION*(1-ratio)*t
                    mm=fixed(head+[origin[0],lift,origin[1]])
                    if mm<clearance:clearance=mm;worst=(side,f)
            lift=door.lift+motion.REFERENCE_CUSHION*(1-ratio)
            h=skin(rig,seated,head_mesh(actor))*ratio@ry(pi).T+[door.seat[0],lift,door.seat[1]]
            static=closed(h)
            h=skin(rig,passenger,head_mesh(actor))*ratio@ry(pi).T+[-door.seat[0],lift,door.seat[1]]
            pax=closed(h)
            wheelX=door.geometry["occupant"]["wheelRadiusX"];grip=[]
            for sign,side in ((1,"L_"),(-1,"R_")):
                p=seated.points[side+"Finger"]*ratio@ry(pi).T+[door.seat[0],lift,door.seat[1]]
                grip.append(float(np.linalg.norm(p-(door.wheel+[-sign*wheelX,0,0]))))
            reach=max(grip);fit=min(clearance,static)
            if identity!="player" and fit>=.018 and reach<=.075:drivers.append(identity)
            if identity!="player" and pax>=.025:passengers.append(identity)
            detail[identity]=dict(dynamicMM=round(clearance*1000),staticMM=round(static*1000),
                                  passengerMM=round(pax*1000),gripMM=round(reach*1000),worst=worst)
        assert detail["player"]["dynamicMM"]>=12 and detail["player"]["gripMM"]<=40,(name,detail["player"])
        assert drivers and passengers,name
        result[name]=dict(driver=drivers,passenger=passengers,detail=detail)
        print(name,"player",detail["player"],"fitted civilian drivers",len(drivers),flush=True)
    return result


def write_catalog(rig,cabins,out):
    out=Path(out)
    source=wardrobe_directory(out)
    cast=json.loads((out/"motions.json").read_text())["cast"] if (out/"motions.json").exists() else cast_manifest()
    actors={row["key"]:mesh(source/(row["key"]+".usdz"),rig) for row in cast}
    checks=measurements(rig,cabins,actors,cast)
    catalog=dict(version=1,referenceHeight=motion.REFERENCE_HEIGHT,referenceCushion=motion.REFERENCE_CUSHION,
                 vehicles={name:{k:row[k] for k in ("driver","passenger")} for name,row in checks.items()})
    (out/"vehicle-motion.json").write_text(json.dumps(catalog,separators=(",",":"))+"\n")
    return catalog
