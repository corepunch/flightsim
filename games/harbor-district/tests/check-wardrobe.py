"""Verify the shipped native wardrobe models and all joint samples."""
import argparse
import ast
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import sys
from zipfile import ZipFile

import numpy as np
from PIL import Image

GAME = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(GAME/'tools/characters'))
from bind_wardrobe import CAST, add_mesh_options, sleeve_section
from wardrobe_rig import Rig
import arm_clearance
from cast_design import manifest as cast_manifest
import original_doors as door_motion
from pose_math import clip as pose_clip,ry


def numbers(row):
    return np.fromstring(row.translate(str.maketrans('','','()[]')),sep=',')


def field(scene,name):
    return scene.split(' '+name+' = ',1)[1].splitlines()[0]


def check_mesh(key,scene,texture,names,*,joined_shoes=True,merged_hands=True):
    size = 1024 if key=='player' else 512
    with Image.open(BytesIO(texture)) as image:
        assert image.format=='JPEG' and image.size==(size,size)
        image.verify()
    assert scene.count('def Mesh ')==1 and scene.count('def Material ')==1
    assert 'asset inputs:file = @Body.jpg@' in scene and 'def SkelAnimation ' not in scene
    p = numbers(field(scene,'points')).reshape(-1,3)
    uv = numbers(field(scene,'primvars:st')).reshape(len(p),2)
    assert np.isfinite(p).all() and (uv>=0).all() and (uv<=1).all()
    assert p[:,1].min()==0 and 1.84 < p[:,1].max() < 1.94
    normals = numbers(field(scene,'normals')).reshape(len(p),3)
    np.testing.assert_allclose(np.linalg.norm(normals,axis=1),1,atol=1e-5)
    counts = numbers(field(scene,'faceVertexCounts'))
    faces = numbers(field(scene,'faceVertexIndices')).astype(int).reshape(len(counts),3)
    triangles={'player':3414,'street':3078,'local':3414,'woman':3078,'hoodie':3366,
               'cruz':3114,'drew':3366,'hank':3366,'vera':3570,'rico':3078,'mara':3174,'ruth':3366,
               'otis':3764,'inez':3648}
    expected=triangles[key]
    if not merged_hands: expected+=316
    if not joined_shoes and key not in ('cruz','mara'): expected+=244
    assert (counts==3).all() and len(counts)==expected,(key,len(counts),expected)
    assert np.array_equal(np.unique(faces),np.arange(len(p)))
    a,b,c = p[faces].transpose(1,0,2)
    assert np.all(np.linalg.norm(np.cross(b-a,c-a),axis=1)>1e-9)
    j = numbers(field(scene,'primvars:skel:jointIndices')).astype(int).reshape(len(p),4)
    w = numbers(field(scene,'primvars:skel:jointWeights')).reshape(len(p),4)
    assert (w>=0).all() and j.min()>=0 and j.max()<len(names)
    np.testing.assert_allclose(w.sum(axis=1),1,atol=1e-5)
    assert np.all(np.count_nonzero(w,axis=1)<=3),key
    seen = {}
    for point,row,blend in zip(p,j,w):
        skin = tuple((i,round(v,5)) for i,v in zip(row,blend) if v)
        assert seen.setdefault(tuple(point),skin)==skin,(key,point)
    for side,sign in [('L_',1),('R_',-1)]:
        for limb in ('UpperArm','ForeArm','Hand','Thigh','Calf','Foot','Toe0'):
            ids = ((j==names.index(side+limb))*w).sum(axis=1)>.5
            assert ids.any() and (p[ids,0]*sign>0).all(),(key,side,limb)
    return p,j,w,faces


def world_matrices(scene,paths,end):
    def channel(name,width):
        block = scene.split(name+'.timeSamples = {',1)[1].split('}',1)[0]
        rows = re.findall(r'^\s*(\d+): (\[.*\]),',block,re.M)
        assert [int(t) for t,_ in rows]==list(range(end+1))
        return np.array([numbers(row) for _,row in rows]).reshape(end+1,len(paths),width)
    q = channel('rotations',4)
    np.testing.assert_allclose(np.linalg.norm(q,axis=2),1,atol=1e-5)
    w,x,y,z = np.moveaxis(q,-1,0)
    world = np.tile(np.eye(4),(end+1,len(paths),1,1))
    world[:,:,:3,:3] = np.stack([1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w),
                                 2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w),
                                 2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)],axis=-1).reshape(end+1,len(paths),3,3)
    world[:,:,:3,3] = channel('translations',3)
    for i,path in enumerate(paths[1:],1):
        parent = paths.index(path.rsplit('/',1)[0])
        world[:,i] = world[:,parent] @ world[:,i]
    assert np.isfinite(world).all()
    return world


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('data',type=Path,nargs='?',default=GAME/'data/people')
    parser.add_argument('--basemesh',type=Path,help='Compare all converted Mixamo source frames and the original door/seat rig poses.')
    parser.add_argument('--vehicles',type=Path,default=GAME/'data/vehicles')
    add_mesh_options(parser)
    args = parser.parse_args()
    data = args.data
    clips={'idle':133,'walk':37,'run':22,'idle-female':300,'walk-female':41,'run-female':77,
           'jump':27,'punch':12}
    seat_clips=[];door_clips=[]
    for profile in door_motion.POSTURES:
        suffix='' if profile=='normal' else '-'+profile
        for base in ('seat-driver','seat-passenger'):
            key=base+suffix;clips[key]=1;seat_clips.append(key)
    for profile in door_motion.ENTRY_REPRESENTATIVES:
        suffix='' if profile=='normal' else '-'+profile
        for side,end in (('',35),('-right',47)):
            key='car-entry'+side+suffix;clips[key]=end;door_clips.append(key)
    assert {p.name for p in data.iterdir() if not p.name.startswith('.')} == {
        *(key+'.usdz' for key in (*CAST,*clips)), 'motions.json','car-entry.json','car-entry-right.json','vehicle-motion.json'}
    meta=json.loads((data/'motions.json').read_text())
    assert meta['idle']=='idle' and meta['jump']=='jump' and meta['female']['idle']=='idle-female'
    assert meta['cast']==cast_manifest()
    for key,gait,source,strides in [('walk','walk',meta,1),('run','run',meta,1),
                                    ('walk-female','walk',meta['female'],1),('run-female','run',meta['female'],3)]:
        movement=source[gait]
        assert movement['take']==key and movement['strides']==strides and 0<=movement['leftStance']<1
        assert movement['metresPerSecond']>0
    assert 1.03<meta['walk']['metresPerSecond']<1.10 and 4.30<meta['run']['metresPerSecond']<4.50
    assert .97<meta['female']['walk']['metresPerSecond']<1.04 and 1.90<meta['female']['run']['metresPerSecond']<2.08
    women={row['key'] for row in meta['cast'] if row['motion']=='female'}
    signatures,textures,worlds,models = set(),set(),{},{}
    for key in (*CAST,*clips):
        path = data/(key+'.usdz')
        scene = subprocess.check_output(['usdcat',str(path)],text=True)
        signature = tuple(field(scene,n) for n in ('joints','bindTransforms','restTransforms'))
        signatures.add(signature)
        paths = ast.literal_eval(signature[0])
        names = [p.split('/')[-1] for p in paths]
        assert len(paths)==38 and names[:3]==['world','Normal','Pelvis']
        with ZipFile(path) as z:
            assert z.namelist()==(['Actor.usdc','Body.jpg'] if key in CAST else ['Actor.usdc'])
            if key in CAST:
                texture = z.read('Body.jpg')
                textures.add(sha256(texture).digest())
                models[key] = check_mesh(key,scene,texture,names,joined_shoes=args.joined_shoes,
                                         merged_hands=args.merged_hands)
            else:
                assert 'timeCodesPerSecond = 30' in scene and 'def Mesh ' not in scene
                assert re.findall(r'uniform token\[\] joints = (.*)',scene)==[signature[0]]*2
                assert int(field(scene,'endTimeCode'))==clips[key]
                worlds[key] = world_matrices(scene,paths,clips[key])
    meshes = {key:model[:3] for key,model in models.items()}
    assert len(signatures)==1 and len(textures)==len(CAST)
    bind = numbers(signature[1]).reshape(-1,4,4).transpose(0,2,1)
    # Check each actual exported sleeve against its own arm axis.
    for model,(p,j,w,faces) in models.items():
        dominant=np.array(names)[j[np.arange(len(p)),w.argmax(1)]]
        for side in ('L_','R_'):
            shoulder,elbow=(bind[names.index(side+n),:3,3] for n in ('UpperArm','ForeArm'))
            inner,outer=sleeve_section(p,faces,dominant,side,shoulder,elbow)
            assert outer >= (outer-inner)/4, (model,side,'recessed upper arm',inner,outer)
    if args.basemesh:
        rig = Rig(args.basemesh)
        assert paths==rig.paths
        np.testing.assert_allclose(bind,rig.bind,atol=1e-6)
        np.testing.assert_allclose(numbers(signature[2]).reshape(-1,4,4).transpose(0,2,1),rig.rest,atol=1e-6)
        import mixamo_motion
        cabins=door_motion.Cabins(args.vehicles)
        for key in mixamo_motion.TAKES:
            clip,positions,soles=mixamo_motion.transfer(rig,key,details=True,wardrobe=models)
            # Compare the exported joint transforms against all actual sampled
            # source-derived keys, not just a duration or file name.
            expected=world_matrices(rig.usd(clip=clip),rig.paths,clips[key])
            np.testing.assert_allclose(worlds[key],expected,atol=5e-6)
            if key in mixamo_motion.MOVEMENT:
                family,gait=mixamo_motion.MOVEMENT[key]
                source=meta if family=='male' else meta['female']
                assert source[gait]==mixamo_motion.movement(rig,key,positions,soles)
        for profile in door_motion.POSTURES:
            suffix='' if profile=='normal' else '-'+profile
            for base,driver in (('seat-driver',True),('seat-passenger',False)):
                key=base+suffix
                pose=door_motion.final_pose(rig,cabins,profile,driver)
                expected=world_matrices(rig.usd(clip=pose_clip(rig,[pose,pose])),rig.paths,clips[key])
                np.testing.assert_allclose(worlds[key],expected,atol=5e-6)
        for profile in door_motion.ENTRY_REPRESENTATIVES:
            suffix='' if profile=='normal' else '-'+profile
            left,right,*_=door_motion.route(rig,cabins,profile)
            for side,poses in (('',left),('-right',right)):
                key='car-entry'+side+suffix
                expected=world_matrices(rig.usd(clip=pose_clip(rig,poses)),rig.paths,clips[key])
                np.testing.assert_allclose(worlds[key],expected,atol=5e-6)
        print('PASS: all seven active Mixamo takes and all independently authored door/seat families match every rig key.')
    # The geometry varies independently of each unique atlas. Original male
    # mission keys are retained; all skins preserve the same rig.
    assert len({sha256(p.tobytes()).digest() for p,j,w in meshes.values()})==len(CAST)
    for key in ('idle','walk','run','idle-female','walk-female','run-female',*seat_clips):
        np.testing.assert_allclose(worlds[key][0],worlds[key][-1],atol=1e-6)
    R=np.eye(4);R[:3,:3]=ry(np.pi/2)
    for entry,(profile,_) in door_motion.ENTRY_REPRESENTATIVES.items():
        suffix='' if entry=='normal' else '-'+entry
        seat_suffix='' if profile=='normal' else '-'+profile
        left_end=worlds['car-entry'+suffix][-1];right_end=worlds['car-entry-right'+suffix][-1]
        np.testing.assert_allclose(R@worlds['seat-driver'+seat_suffix][0],left_end,atol=4e-6)
        np.testing.assert_allclose(np.diag([-1,1,-1,1])@left_end,right_end,atol=4e-6)
    left,right = [json.loads((data/f'car-entry{s}.json').read_text()) for s in ('','-right')]
    assert len(left)==36 and len(right)==48 and right[-1]==left[-1]
    assert right[:36]==[dict(offset=[-s['offset'][0],s['offset'][1]],opening=s['opening']) for s in left]
    assert all(not s['opening'] for s in right[36:])
    assert all(a['offset'][0]>b['offset'][0] for a,b in zip(right[35:],right[36:]))
    for key in ('idle','walk','run','idle-female','walk-female','run-female','jump'):
        skin=worlds[key]@np.linalg.inv(bind)
        if key.startswith('walk'):
            # Both civilian walks stay upright through weight transfer.
            trunk=worlds[key][:,names.index('Neck'),:3,3]-worlds[key][:,names.index('Pelvis'),:3,3]
            assert np.max(abs(np.arctan2(trunk[:,2],trunk[:,1]))) < np.radians(8), (key,'crouch')
            # The stance stays inside the hip pivots. Elbows
            # hang closer to the body than in the spread bind pose.
            hips = [names.index(side+'Thigh') for side in ('L_','R_')]
            ankles = [names.index(side+'Foot') for side in ('L_','R_')]
            stance = np.diff(worlds[key][:,ankles,0,3],axis=1)
            assert np.max(abs(stance)) < np.ptp(bind[hips,0,3])
            for side in ('L_','R_'):
                joints = [names.index(side+part) for part in ('UpperArm','ForeArm')]
                spread = np.diff(worlds[key][:,joints,0,3],axis=1)
                assert np.max(abs(spread)) < np.ptp(bind[joints,0,3]), (key,side,'arm flare')
                if key=='walk-female':
                    # An inward-folded forearm can force the elbow out
                    # even when the wrist never touches the torso.
                    chain=joints+[names.index(side+'Hand')]
                    def bend(clip):
                        delta=np.diff(worlds[clip][:,chain][:,:,:3,3],axis=1)
                        return np.diff(np.arctan2(delta[:,:,0],-delta[:,:,1]),axis=1)
                    assert np.max(abs(bend(key))) < np.max(abs(bend('idle-female')))+np.radians(3), (key,side,'elbow plane')
            # No loose forearm or hand may enter an outfit at a sampled pose.
            outfits=(mesh for actor,mesh in models.items() if (actor in women)==key.endswith('-female'))
            overlap=arm_clearance.swing(names,bind,skin[:-1],outfits,margin=0.)
            # A hand entirely in front of or behind the body has no
            # intersecting surface (-inf). Both arms must pass the torso.
            worst=overlap.max(axis=1)
            assert np.isfinite(worst).all() and (worst<=0).all(), (key,'arm contact',worst)
        for side in ('L_','R_'):
            wrist=worlds[key][:,names.index(side+'Hand'),:3,3]
            shoulder=worlds[key][:,names.index(side+'UpperArm'),:3,3]
            assert np.min(np.linalg.norm(wrist[:,[0,2]],axis=1))>.12,(key,side)
            assert np.min(shoulder[:,1]-wrist[:,1])>.05,(key,side,'rest pose leaked')
        for model,(p,j,w) in meshes.items():
            if key=='jump' and model!='player': continue
            if key!='jump' and ((model in women)!=key.endswith('-female')): continue
            ids=np.where(p[:,1]<.04)[0]
            posed=np.zeros((len(skin),len(ids),3))
            for bone in np.unique(j[ids]):
                weight=np.sum((j[ids]==bone)*w[ids],axis=1)
                tr=skin[:,bone]
                posed+=(p[ids]@tr[:,:3,:3].transpose(0,2,1)+tr[:,None,:3,3])*weight[None,:,None]
            floor=posed[:,:,1].min(axis=1)
            assert -.04<floor.min()<.025,(key,model,floor.min())
            if key=='jump':
                # The actual Mixamo leg tuck is separate from the 40 cm
                # gameplay ballistic rise. The approved clip returns to ground.
                assert abs(floor[0])<.025 and abs(floor[-1])<.025
                assert .29<floor.max()<.37,(key,floor.max())
            elif key.startswith('run'):
                assert floor.max()<.09 and np.count_nonzero(floor<.015)>=8,(key,model,floor)
            else:
                assert floor.max()<.035,(key,model,floor.max())
    # Every physical seat profile reaches its measured rim/floor targets,
    # and the cast table is reproducible from the actual original meshes.
    cabins=door_motion.Cabins(args.vehicles)
    for profile in door_motion.POSTURES:
        suffix='' if profile=='normal' else '-'+profile
        for base,driver in (('seat-driver',True),('seat-passenger',False)):
            pose=worlds[base+suffix][0];feet,hands=cabins.limbs(profile,driver)
            def at(name):return door_motion.SCALE*pose[names.index(name),:3,3]
            for side in ('L_','R_'):
                np.testing.assert_allclose(at(side+'Foot'),feet[side][0],atol=.025,rtol=0)
                np.testing.assert_allclose(at(side+'Finger'),hands[side][1],atol=.025,rtol=0)
    catalog=json.loads((data/'vehicle-motion.json').read_text())
    assert catalog['version']==1 and catalog['referenceHeight']==door_motion.REFERENCE_HEIGHT
    assert catalog['referenceCushion']==door_motion.REFERENCE_CUSHION
    assert set(catalog['vehicles'])==set(cabins.doors)
    if args.basemesh:
        from fit_vehicle_cast import measurements
        fit=measurements(rig,cabins,meshes,meta['cast'])
        assert catalog['vehicles']=={k:{field:v[field] for field in ('driver','passenger')} for k,v in fit.items()}
    print(f'PASS: {len(meshes)} single-atlas meshes, {len(clips)} native clips, ground contact, original fitted seats and no duplicate reverse asset.')


if __name__ == '__main__':
    main()
