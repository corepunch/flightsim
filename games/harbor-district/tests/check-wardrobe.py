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
from bind_wardrobe import CAST, add_mesh_options
from wardrobe_rig import Rig
from cast_design import WOMEN,manifest as cast_manifest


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
    triangles={'player':3428,'street':3092,'local':3428,'woman':3092,'hoodie':3380,
               'cruz':3128,'drew':3380,'hank':3380,'vera':3584,'rico':3092,'mara':3188,'ruth':3380}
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
    seen = {}
    for point,row,blend in zip(p,j,w):
        skin = tuple((i,round(v,5)) for i,v in zip(row,blend) if v)
        assert seen.setdefault(tuple(point),skin)==skin,(key,point)
    for side,sign in [('L_',1),('R_',-1)]:
        for limb in ('UpperArm','ForeArm','Hand','Thigh','Calf','Foot','Toe0'):
            ids = ((j==names.index(side+limb))*w).sum(axis=1)>.5
            assert ids.any() and (p[ids,0]*sign>0).all(),(key,side,limb)
    return p,j,w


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
    parser.add_argument('--basemesh',type=Path,help='Compare all converted Mixamo source frames and the original seat/rig poses.')
    add_mesh_options(parser)
    args = parser.parse_args()
    data = args.data
    clips={'idle':133,'walk':37,'run':22,'idle-female':300,'walk-female':41,'run-female':77,
           'jump':27,'punch':12,'seat-driver':1,'seat-passenger':1,
           'car-entry':35,'car-exit':35,'car-entry-right':47,'car-exit-right':47}
    assert {p.name for p in data.iterdir() if not p.name.startswith('.')} == {
        *(key+'.usdz' for key in (*CAST,*clips)), 'motions.json','car-entry.json','car-entry-right.json'}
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
    signatures,textures,worlds,meshes = set(),set(),{},{}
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
                meshes[key] = check_mesh(key,scene,texture,names,joined_shoes=args.joined_shoes,
                                         merged_hands=args.merged_hands)
            else:
                assert 'timeCodesPerSecond = 30' in scene and 'def Mesh ' not in scene
                assert re.findall(r'uniform token\[\] joints = (.*)',scene)==[signature[0]]*2
                assert int(field(scene,'endTimeCode'))==clips[key]
                worlds[key] = world_matrices(scene,paths,clips[key])
    assert len(signatures)==1 and len(textures)==len(CAST)
    bind = numbers(signature[1]).reshape(-1,4,4).transpose(0,2,1)
    if args.basemesh:
        rig = Rig(args.basemesh)
        assert paths==rig.paths
        np.testing.assert_allclose(bind,rig.bind,atol=1e-6)
        np.testing.assert_allclose(numbers(signature[2]).reshape(-1,4,4).transpose(0,2,1),rig.rest,atol=1e-6)
        import mixamo_motion
        from seated_pose import seated_clip
        for key in mixamo_motion.TAKES:
            clip,positions,soles=mixamo_motion.transfer(rig,key,details=True)
            # Compare the exported joint transforms against all actual sampled
            # source-derived keys, not just a duration or file name.
            expected=world_matrices(rig.usd(clip=clip),rig.paths,clips[key])
            np.testing.assert_allclose(worlds[key],expected,atol=5e-6)
            if key in mixamo_motion.MOVEMENT:
                family,gait=mixamo_motion.MOVEMENT[key]
                source=meta if family=='male' else meta['female']
                assert source[gait]==mixamo_motion.movement(rig,key,positions,soles)
        for key,driver in [('seat-driver',True),('seat-passenger',False)]:
            expected=world_matrices(rig.usd(clip=seated_clip(rig,driver)),rig.paths,clips[key])
            np.testing.assert_allclose(worlds[key],expected,atol=5e-6)
        print('PASS: all seven approved Mixamo takes and both authored seat poses match every rig key.')
    # The geometry varies independently of each unique atlas. Original male
    # mission keys are retained; all twelve skins preserve the same rig.
    assert len({sha256(p.tobytes()).digest() for p,j,w in meshes.values()})==len(CAST)
    for key in ('idle','walk','run','idle-female','walk-female','run-female','seat-driver','seat-passenger'):
        np.testing.assert_allclose(worlds[key][0],worlds[key][-1],atol=1e-6)
    for side in ('','-right'):
        np.testing.assert_allclose(worlds['car-entry'+side],worlds['car-exit'+side][::-1],atol=1e-6)
    np.testing.assert_allclose(np.diag([-1,1,-1,1])@worlds['car-entry'][-1],worlds['car-entry-right'][-1],atol=3e-6)
    left,right = [json.loads((data/f'car-entry{s}.json').read_text()) for s in ('','-right')]
    assert len(left)==36 and len(right)==48 and right[-1]==left[-1]
    assert right[:36]==[dict(offset=[-s['offset'][0],s['offset'][1]],opening=s['opening']) for s in left]
    assert all(not s['opening'] for s in right[36:])
    assert all(a['offset'][0]>b['offset'][0] for a,b in zip(right[35:],right[36:]))
    for key in ('idle','walk','run','idle-female','walk-female','run-female','jump'):
        skin=worlds[key]@np.linalg.inv(bind)
        for side in ('L_','R_'):
            wrist=worlds[key][:,names.index(side+'Hand'),:3,3]
            shoulder=worlds[key][:,names.index(side+'UpperArm'),:3,3]
            assert np.min(np.linalg.norm(wrist[:,[0,2]],axis=1))>.12,(key,side)
            assert np.min(shoulder[:,1]-wrist[:,1])>.05,(key,side,'rest pose leaked')
        for model,(p,j,w) in meshes.items():
            if key=='jump' and model!='player' or key!='jump' and ((model in WOMEN)!=key.endswith('-female')): continue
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
    # Original static seat rig targets are independently measured from the
    # panel-car floor and steering wheel (1.79m nominal actor, +Z forward).
    scale=1.79/1.88
    for key in ('seat-driver','seat-passenger'):
        pose=worlds[key][0]
        def at(name):return scale*pose[names.index(name),:3,3]
        for side,sign in [('L_',1),('R_',-1)]:
            ankle=at(side+'Foot');hand=at(side+'Finger')
            assert abs(ankle[1]-.505)<.004 and .60<ankle[2]<.70,(key,side,ankle)
            if key=='seat-driver':
                np.testing.assert_allclose(hand,[sign*.159,.981,.441],atol=.025,rtol=0)
            else:
                np.testing.assert_allclose(hand,[sign*.134,.76,.307],atol=.025,rtol=0)
        p,j,w=meshes['player']; m=(pose@np.linalg.inv(bind))[j]
        positioned=scale*np.einsum('nk,nkij,nj->ni',w,m,np.c_[p,np.ones(len(p))])[:,:3]
        assert abs(positioned[:,1].min()-.426)<.010 and positioned[:,1].max()<1.48
    print('PASS: twelve single-atlas meshes, fourteen native clips, ground contact, original seats and preserved vehicle doors.')


if __name__ == '__main__':
    main()
