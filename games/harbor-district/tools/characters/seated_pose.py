"""Original civilian seat poses against Harbor's authored panel-car interior.

No archived source-game motion or mesh is read. The driver/passenger targets
are measurements of tools/vehicles/panelcar/interior.py. In the bind frame the
character faces +Z; HPeople rotates it to the car's -Z. Values below are metres
at the reference 1.79m actor size, before scaling to the 1.88m common rig.
"""
import numpy as np
from wardrobe_actions import aim,rx,unit

SCALE=1.79/1.88
PELVIS=np.array([0.,.64,.015])
FLOOR=.426
WHEEL=np.array([0.,.981,.441])


def limb(a,b,target,pole):
    """Two-link analytic reach, retaining exact FK lengths and bend plane."""
    dist=np.linalg.norm(target); d=np.clip(dist,abs(a-b)+1e-6,a+b-1e-6)
    axis=unit(target)
    side=unit(pole-axis*(axis@pole))
    along=(a*a-b*b+d*d)/(2*d)
    upper=axis*along+side*np.sqrt(max(0,a*a-along*along))
    return upper,axis*d-upper


def pose(rig,driver):
    p=rig.points
    shift=PELVIS/SCALE-p['Pelvis']
    # Natural slight rearward slouch; the head stays nearly upright.
    rot={'world':np.eye(3),'Normal':np.eye(3),'Pelvis':rx(-.10),
         'Spine_1':rx(-.32),'Spine_2':rx(-.42),'Neck':rx(.10),'Head':rx(.035),
         'Bip01_L_Clavicle':rx(-.17),'Bip01_R_Clavicle':rx(-.17)}
    positions={}
    for i,name in enumerate(rig.names):
        parent=rig.names[rig.parents[i]] if i else None
        positions[name]=p[name]+shift if not parent else positions[parent]+rot[parent]@(p[name]-p[parent])
        if name.endswith('Thigh'):
            side=name[:2]; sign=1 if side=='L_' else -1
            knee,foot=side+'Calf',side+'Foot'
            # Foot rests flat on the measured cabin floor; the right foot is
            # slightly forward as if resting on the accelerator.
            target=np.array([sign*.145,FLOOR+.083*SCALE,.642+(.045 if driver and sign<0 else 0)])/SCALE
            u,v=limb(np.linalg.norm(p[knee]-p[name]),np.linalg.norm(p[foot]-p[knee]),
                     target-positions[name],np.array([sign*.16,1.,.05]))
            rot[name]=aim(p[knee]-p[name],u);rot[knee]=aim(p[foot]-p[knee],v);rot[foot]=np.eye(3)
        elif name.endswith('UpperArm'):
            side=name[:2];sign=1 if side=='L_' else -1
            elbow,hand,finger=(side+n for n in ('ForeArm','Hand','Finger'))
            if driver:
                # Hands approach the outer steering rim from just behind it.
                wrist=np.array([sign*.152,WHEEL[1]-.023,WHEEL[2]-.086])
                knuckle=np.array([sign*.159,WHEEL[1]+.015,WHEEL[2]])
            else:
                # Passenger's relaxed hands rest on each upper thigh.
                wrist=np.array([sign*.145,.81,.235])
                knuckle=np.array([sign*.135,.763,.303])
            target=wrist/SCALE
            u,v=limb(np.linalg.norm(p[elbow]-p[name]),np.linalg.norm(p[hand]-p[elbow]),
                     target-positions[name],np.array([sign*.75,-.85,-.16]))
            rot[name]=aim(p[elbow]-p[name],u);rot[elbow]=aim(p[hand]-p[elbow],v)
            rot[hand]=aim(p[finger]-p[hand],knuckle-wrist)
            # Slight finger curl around the wheel. The shared rigid finger
            # pad deforms only at the hand seam, not arbitrary fingertip IK.
            if driver:
                rot[finger]=rot[hand]@rx(.18)
                rot[side+'Finger01']=rot[finger]@rx(.12)
        if name not in rot:rot[name]=rot[parent]
    local=[]
    for i,name in enumerate(rig.names):
        parent=rot[rig.names[rig.parents[i]]] if i else np.eye(3)
        local.append(parent.T@rot[name])
    return rig.clip(np.tile(np.asarray(local),(2,1,1,1)),np.tile(shift,(2,1))),{k:v*SCALE for k,v in positions.items()}


def seated_clip(rig,driver):return pose(rig,driver)[0]
