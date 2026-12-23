"""Export cached wardrobe civilian poses without retargeting the game skeleton."""
import json
import numpy as np
import usd_format as usd

TAKES = {'walk':('walk-cycles.json','WALK_civi'), 'idle':('idle-stance.json','IDLE_stance'),
         'run':('run-jump.json','run_player'), 'run-civi':('run-jump.json','run_civi'),
         'jump':('run-jump.json','jump')}


def poses(rig,slot):
    filename,name = TAKES[slot]
    data = json.loads((rig.source/'models/wardrobe/body-comparison'/filename).read_text())
    if data['joints'] != rig.ids:
        raise ValueError(f'{filename} does not match the wardrobe joint order')
    skin = np.array(data['clips'][name]).reshape(-1,len(rig.ids),4,4).transpose(0,1,3,2)
    if not np.isclose((len(skin)-(slot=='jump'))/data['seconds'][name],30):
        raise ValueError(f'{name} must be sampled at 30 Hz')
    return skin @ rig.bind


def clip(rig,world,slot):
    local = world.copy() if slot=='jump' else np.concatenate((world,world[:1]))
    local[:,1:] = np.linalg.inv(local[:,rig.parents[1:]]) @ local[:,1:]
    return local[:,:,:3,3],usd.quaternions(local[:,:,:3,:3])


def movement(world,rig,slot):
    """Use the source clip’s actual planted toe velocity and left mid-stance phase."""
    speeds = []
    count = len(world)
    for side in ('L_','R_'):
        foot = world[:,rig.names.index(side+'Foot'),:3,3]
        toe = world[:,rig.names.index(side+'Toe0'),:3,3]
        i, = np.flatnonzero((foot[:-1,2]>=0)&(foot[1:,2]<0)&(foot[:-1,1]<.14))
        if side=='L_':
            stance = (i+foot[i,2]/(foot[i,2]-foot[i+1,2]))/count
        reach = .2 if slot=='walk' else .25
        contact = np.flatnonzero((np.abs(foot[:,2]) < reach)&(foot[:,1] < .14))
        if slot=='walk':
            contact = contact[toe[contact,1]<.038]
        if len(contact)<2:
            raise ValueError(f'No planted stride in {slot} on {side}')
        ticks = (contact-i+count//2)%count-count//2
        speeds.append(-np.polyfit(ticks/30,toe[contact,2],1)[0])
    return dict(take=slot,strides=1,leftStance=round(float(stance),6),
                metresPerSecond=round(float(np.mean(speeds)),6))
