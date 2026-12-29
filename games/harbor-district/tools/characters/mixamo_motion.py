"""Bake the project's 30 Hz Mixamo takes into wardrobe bind space offline."""
import ast
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess

import numpy as np

from wardrobe_actions import aim
from arm_clearance import fit_walk
from walk_posture import standing_walk

SOURCE = Path(__file__).with_name('mixamo')
TAKES = {'idle':'idle-male','walk':'walk-male','run':'run-male','jump':'jump',
         'idle-female':'idle-female','walk-female':'walk','run-female':'run-female'}
MOVEMENT={'walk':('male','walk'),'run':('male','run'),
          'walk-female':('female','walk'),'run-female':('female','run')}


def read_take(slot):
    """Read the animation-only USDZ exports, with world-aligned bind axes."""
    source=json.loads((SOURCE/'sources.json').read_text())['takes'][TAKES[slot]]
    path=SOURCE/'cache'/source['file']
    if not path.is_file() or sha256(path.read_bytes()).hexdigest()!=source['sha256']:
        raise ValueError(f'Missing or changed local approved Mixamo input {path.name}; see mixamo/README.md')
    scene=subprocess.check_output(['usdcat',str(path)],text=True)
    def field(name):
        return scene.split(' '+name+' = ',1)[1].splitlines()[0]
    def numbers(line):
        return np.fromstring(line.translate(str.maketrans('','','()[]')),sep=',')
    paths = ast.literal_eval(field('joints'))
    frames = int(field('endTimeCode'))+1
    assert int(field('timeCodesPerSecond'))==30 and paths[0]=='Hips'
    bind = numbers(field('bindTransforms')).reshape(len(paths),4,4).transpose(0,2,1)
    np.testing.assert_allclose(bind[:,:3,:3],np.tile(np.eye(3),(len(paths),1,1)),atol=1e-6)
    def channel(key,n):
        rows = scene.split(key+'.timeSamples = {',1)[1].split('}',1)[0]
        samples = re.findall(r'^\s*(\d+): (\[.*\]),',rows,re.M)
        assert [int(t) for t,_ in samples]==list(range(frames))
        return np.stack([numbers(s) for _,s in samples]).reshape(frames,len(paths),n)
    q = channel('rotations',4)
    q /= np.linalg.norm(q,axis=2,keepdims=True)
    w,x,y,z = np.moveaxis(q,-1,0)
    rotations = np.stack([1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w),
                          2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w),
                          2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)],axis=-1).reshape(frames,len(paths),3,3)
    for i,full in enumerate(paths[1:],1):
        parent = paths.index(full.rsplit('/',1)[0])
        rotations[:,i] = rotations[:,parent] @ rotations[:,i]
    names = [name.split('/')[-1] for name in paths]
    offset = channel('translations',3)[:,0]-bind[0,:3,3]
    return dict(zip(names,bind[:,:3,3])),dict(zip(names,rotations.swapaxes(0,1))),offset


def align_soles(rig, world, positions, offset, slot, model):
    """Align the feet using the shipped reference mesh and its skin weights."""
    p,j,weights,_=model
    sole={}
    for side,sign in [('L_',1),('R_',-1)]:
        heights=[]
        for i in np.flatnonzero((p[:,1]==0)&(sign*p[:,0]>0)):
            height=np.zeros(len(offset))
            for joint,w in zip(j[i],weights[i]):
                if w:
                    name=rig.names[joint]
                    height+=w*(positions[name][:,1]+world[name][:,1]@(p[i]-rig.points[name]))
            heights.append(height)
        sole[side]=np.min(heights,axis=0)
    floor=np.minimum(sole['L_'],sole['R_'])
    if slot.startswith('run') or slot=='jump':
        floor=np.minimum(floor,0.) # Preserve source airborne frames.
    offset[:,1] -= floor
    for name in positions:
        positions[name][:,1]-=floor
    return {side:h-floor for side,h in sole.items()}


def retarget(rig,slot):
    """Keep the original global segment directions through the T to A pose change."""
    bind, source, offset = read_take(slot)
    points = rig.points
    world = {'Pelvis':source['Hips'],'Spine_1':source['Spine1'],
             'Spine_2':source['Spine2'],'Neck':source['Neck'],'Head':source['Head']}
    for side, prefix in [('L_','Left'),('R_','Right')]:
        world['Bip01_'+side+'Clavicle'] = source[prefix+'Shoulder']
        for target,child,joint,end in (
                ('UpperArm','ForeArm','Arm','ForeArm'),
                ('ForeArm','Hand','ForeArm','Hand'),
                ('Hand','Finger','Hand','HandMiddle1'),
                ('Thigh','Calf','UpLeg','Leg'),
                ('Calf','Foot','Leg','Foot')):
            correction = aim(points[side+child]-points[side+target],bind[prefix+end]-bind[prefix+joint])
            world[side+target] = source[prefix+joint] @ correction
        world[side+'Foot'] = source[prefix+'Foot']
        world[side+'Toe0'] = source[prefix+'ToeBase']

    return world,offset


def pose(rig,tracks,offset):
    world=tracks.copy()
    # Unmatched helpers follow their parent. Convert world rotations to
    # parent-relative rotations once, then use the native wardrobe joint axes.
    local = np.tile(np.eye(3),(len(offset),len(rig.names),1,1))
    for i,name in enumerate(rig.names):
        parent = world[rig.names[rig.parents[i]]] if i else local[:,0]
        if name in world:
            local[:,i] = parent.transpose(0,2,1) @ world[name]
        else:
            world[name] = parent
    # Forward kinematics on the new limb lengths. The reference skeleton
    # has different ankle heights, toe pivots and heel depth.
    positions = {}
    for i,name in enumerate(rig.names):
        p = rig.points[name]
        if not i:
            positions[name] = offset+p
        else:
            parent = rig.names[rig.parents[i]]
            positions[name] = positions[parent]+world[parent]@(p-rig.points[parent])
    return local,world,positions


def transfer(rig,slot,*,wardrobe,details=False):
    from cast_design import manifest
    tracks,offset=retarget(rig,slot)
    local,world,positions=pose(rig,tracks,offset)
    soles=align_soles(rig,world,positions,offset,slot,wardrobe['player'])
    if slot=='walk-female':
        idle,shift=retarget(rig,'idle-female')
        _,idle,standing=pose(rig,idle,shift)
        p=wardrobe['player'][0]
        width=np.ptp(p[(p[:,1]==0)&(p[:,0]>0),0])
        standing_walk(rig,tracks,positions,offset,(idle,standing),soles,width)
        local,world,positions=pose(rig,tracks,offset)
    if slot in ('walk','walk-female'):
        family,_=MOVEMENT[slot]
        models=(wardrobe[row['key']] for row in manifest() if row['motion']==family)
        fit_walk(rig,local,world,positions,models)
    if slot!='jump':
        local[-1],offset[-1] = local[0],offset[0]
    result=rig.clip(local,offset)
    if details:
        return result,positions,soles
    return result


def movement(rig,slot,positions,soles):
    """Measure planted foot translation in the actual converted rig.

    Source metadata explicitly records the number of strides. Use the
    converted stance geometry, rather than blindly copying source speed.
    """
    family,gait=MOVEMENT[slot]
    expected=json.loads((SOURCE/'motions.json').read_text())[family][gait]
    n=len(positions['L_Foot'])-1
    count=expected['strides']
    speeds=[]; stances=[]
    for side in ('L_','R_'):
        toe=positions[side+'Toe0'][:n]
        foot=positions[side+'Foot'][:n,2]
        ground=soles[side][:n]
        crossings=[]
        for i in range(n):
            j=(i+1)%n
            if foot[i]>=0>foot[j] and min(ground[i],ground[j])<.045:
                crossings.append((i+foot[i]/(foot[i]-foot[j]))/n)
        # Mid-stance in the old source may lie at a slightly different
        # origin, but the repeated footfall count must remain intact.
        velocity=-(np.roll(toe[:,2],-1)-np.roll(toe[:,2],1))*15
        mask=(ground<.015)&(toe[:,1]<.05)&(velocity>.18)&(np.abs(foot)<.22)
        ticks=np.flatnonzero(mask)
        segments=np.split(ticks,np.where(np.diff(ticks)>1)[0]+1)
        side_speeds=[]
        for seg in segments:
            if len(seg)>1:
                # Fit only the actual flat mid-stance, never toe-off.
                slope=-np.polyfit(seg/30,toe[seg,2],1)[0]
                side_speeds.extend([slope]*(len(seg)-1))
        if len(side_speeds)<count:
            raise ValueError(f'No planted stride: {slot} {side}')
        speeds.extend(side_speeds)
        if side=='L_':
            stances=crossings
            if len(stances)!=count:
                raise ValueError(f'Converted {slot} has {len(stances)} left stances, expected {count}')
    result=dict(take=slot,strides=count,leftStance=round(float(stances[0]),6),
                metresPerSecond=round(float(np.median(speeds)),6))
    return result
