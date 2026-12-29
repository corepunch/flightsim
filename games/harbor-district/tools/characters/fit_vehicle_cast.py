"""Measure native skinned heads and hands against the Harbor cabins in metres."""
import json
from math import cos, sin, pi
import numpy as np
from usd_format import quaternions

CUSHION = .48


def yaw(angle):
    c, s = cos(angle), sin(angle)
    return np.array([[c,0,s], [0,1,0], [-s,0,c]])


def track(path, door, reference, side):
    # Mirror HCarTracks.fittedTo, including the right-door cross-seat section.
    def grip(d, opening):
        hinge = np.array(d['hinge'])
        return (hinge + yaw(opening*d['angle']) @ (d['outer']-hinge))[[0,2]]
    rows = json.loads(path.read_text())
    seat = np.array(reference['seatXZ'])
    mirror = [-side, 1]
    delta = np.array(door['seatXZ'])-seat
    start = rows[0]['offset'][0]
    dest = -side*seat[0]
    result = []
    for frame, row in enumerate(rows):
        offset = np.array(row['offset'])
        if frame < 36:
            t = np.clip((offset[0]-start)/(dest-start), 0, 1)
            change = grip(door,row['opening'])-grip(reference,row['opening'])
            offset += mirror*(change*(1-t)+delta*t)
        else:
            cross = (offset[0]-dest)/(seat[0]-dest)
            offset += delta*(np.array(mirror)*(1-cross)+cross)
            t = 1.
        result.append([offset[0], t*(door['cushion']-CUSHION), offset[1]])
    samples = np.empty((len(rows)*2-1, 3))
    samples[::2] = result
    samples[1::2] = (samples[::2][:-1]+samples[::2][1:])*.5
    return samples


def sample(rig, clip):
    """Include halfway poses from the same local shortest-arc rotations as playback."""
    a = rig['clips'][clip]
    parents = rig['parents']
    transforms = a.copy()
    transforms[:,1:] = np.linalg.inv(a[:,parents[1:]]) @ a[:,1:]
    q = quaternions(transforms[:,:,:3,:3])
    q = q[:-1]+q[1:]
    q /= np.linalg.norm(q, axis=2, keepdims=True)
    w,x,y,z = np.moveaxis(q,-1,0)
    mid = (transforms[:-1]+transforms[1:])*.5
    mid[:,:,:3,:3] = np.stack([1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w),
                                2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w),
                                2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)],axis=-1).reshape(*q.shape[:2],3,3)
    for i, parent in enumerate(parents[1:], 1):
        mid[:,i] = mid[:,parent] @ mid[:,i]
    world = np.empty((len(a)*2-1,*a.shape[1:]))
    world[::2], world[1::2] = a, mid
    return world @ np.linalg.inv(rig['bind'])


def skin(transforms, mesh, mask):
    p,j,w = (a[mask] for a in mesh)
    v = np.column_stack((p, np.ones(len(p))))
    return sum(np.einsum('fnij,nj->fni', transforms[:,j[:,i],:3], v*w[:,i,None])
               for i in range(3))


def roof(geometry, moving):
    triangles = []
    for part in geometry['parts']:
        if part['material'] not in ('body','window'):
            continue
        t = np.asarray(part['positions']).reshape(-1,3)[np.asarray(part['indices']).reshape(-1,3)]
        normal = np.cross(t[:,1]-t[:,0],t[:,2]-t[:,0])
        ok = (t[:,:,1].min(1)>.91) & (abs(normal[:,1])>1e-8)
        if moving:
            for panel in part.get('panels',()):
                if panel['name'] in ('frontLeft','frontRight','rearLeft','rearRight'):
                    ok[panel['start']//3:panel['end']//3] = False
        triangles.extend(t[ok])
    tri = np.array(triangles)
    base = tri[:,0]
    u,v = tri[:,1]-base,tri[:,2]-base
    inv = np.linalg.inv(np.stack([u[:,[0,2]],v[:,[0,2]]],axis=2))
    bounds = tri.min(1),tri.max(1)
    def margin(points):
        p = points.reshape(-1,3)
        clearance = np.inf
        for i in range(len(tri)):
            lo,hi = bounds[0][i],bounds[1][i]
            keep = (p[:,0]>=lo[0]) & (p[:,0]<=hi[0]) & (p[:,2]>=lo[2]) & (p[:,2]<=hi[2])
            if not keep.any():
                continue
            d = p[keep]-base[i]
            q = d[:,[0,2]] @ inv[i].T
            hit = (q.min(1)>=-1e-6) & (q.sum(1)<=1+1e-6)
            if hit.any():
                clearance = min(clearance, (q[hit] @ [u[i,1],v[i,1]]-d[hit,1]).min())
        return clearance
    return margin


def take(name, profile):
    return name if profile == 'normal' else name+'-'+profile


def write_catalog(vehicles, out, cast, player, families, meshes):
    fleet = json.loads((vehicles/'lineup/fleet.json').read_text())
    paths = [vehicles/'harbor-panel-sedan.json']+[vehicles/'lineup'/(r['id']+'.json') for r in fleet]
    reference = json.loads(paths[0].read_text())['occupant']
    results, poses, heads = {}, {}, {}
    # Reuse identical head geometry across outfits when evaluating roof clearance.
    head_ids = {}
    identities = {}
    for row in cast:
        key = row['key']
        mesh = meshes[key]
        rig = families[row['motion']]
        mask = mesh[0][:,1] >= rig['bind'][rig['names'].index('Neck'),1,3]
        identity = tuple(a[mask].tobytes() for a in mesh)
        head_ids[key] = identities.setdefault(identity, key)
    for path in paths:
        geometry = json.loads(path.read_text())
        d = geometry['occupant']
        entry = roof(geometry, True)
        seated = roof(geometry, False)
        sx,sz = d['seatXZ']
        lift = d['cushion']-CUSHION
        driver, passenger, clearance = [], [], {}
        tracks = [(side,take(name,d['entryProfile']),track(out/(name+'.json'),d,reference,side))
                  for side,name in ((-1,'car-entry'),(1,'car-entry-right'))]
        for row in cast:
            key, family = row['key'], row['motion']
            rig, mesh = families[family], meshes[key]
            def pose(name):
                if (family,name) not in poses:
                    poses[family,name] = sample(rig, name)
                return poses[family,name]
            def head(name):
                if (head_ids[key],name) not in heads:
                    neck = rig['bind'][rig['names'].index('Neck'),1,3]
                    heads[head_ids[key],name] = skin(pose(name), mesh, mesh[0][:,1] >= neck)
                return heads[head_ids[key],name]
            drive = take('seat-driver',d['seatProfile'])
            ride = take('seat-passenger',d['seatProfile'])
            clear = seated(head(drive)[0] @ yaw(pi).T+[sx,lift,sz])
            pax = seated(head(ride)[0] @ yaw(pi).T+[-sx,lift,sz])
            grip = []
            for side,sign in (('Left',-1),('Right',1)):
                joints = [i for i,n in enumerate(rig['names']) if n.startswith(side+'Hand')]
                mask = (np.isin(mesh[1],joints)*mesh[2]).sum(1)>.5
                hand = skin(pose(drive)[:1],mesh,mask)[0] @ yaw(pi).T+[sx,lift,sz]
                rim = np.array(d['wheel'])+[sign*d['wheelRadiusX'],0,0]
                grip.append(np.linalg.norm(hand-rim,axis=1).min())
            if head_ids[key] not in clearance:
                clearance[head_ids[key]] = min(entry(head(name) @ yaw(-side*pi/2).T+offset[:,None,:])
                                                for side,name,offset in tracks)
            dynamic = clearance[head_ids[key]]
            if key == player:
                if min(clear,dynamic) <= 0 or max(grip) > .040:
                    raise ValueError(f'Player contact failure in {path.stem}: {clear}, {dynamic}, {grip}')
                print(path.stem, 'player mm (roof, entry, grip)',np.round(np.array([clear,dynamic,max(grip)])*1000),flush=True)
                continue
            # A seated rider needs space above the head. During the duck
            # through the open door, check for collision with the fixed roof.
            if clear >= .018 and dynamic > 0 and max(grip) <= .075:
                driver.append(key)
            if pax>=.025:
                passenger.append(key)
        if not driver or not passenger:
            raise ValueError(f'No eligible occupants for {path.stem}')
        results[path.stem] = dict(driver=driver,passenger=passenger)
    catalog = dict(version=2,referenceCushion=CUSHION,vehicles=results)
    (out/'vehicle-motion.json').write_text(json.dumps(catalog,separators=(',',':'))+'\n')
