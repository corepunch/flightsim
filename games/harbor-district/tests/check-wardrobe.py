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
    triangles = {'player':3380, 'street':3092, 'local':3380, 'woman':3092, 'hoodie':3380,
                 'cruz':3080, 'drew':3380, 'hank':3380, 'vera':3380, 'rico':3092}
    # The open shirts add 20 quads and 8 triangles to the body and clothing.
    expected = triangles[key] + (48 if key in ('player','local','cruz') else 0)
    if not merged_hands:
        expected += 316  # Four separate fingers per hand.
    if not joined_shoes and key != 'cruz':  # Cruz wears shorts.
        expected += 244  # Separate shoe uppers and enclosed legs.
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
    parser.add_argument('--basemesh',type=Path,help='Compare every pedestrian take against the wardrobe caches.')
    add_mesh_options(parser)
    args = parser.parse_args()
    data = args.data
    clips = {'idle':45,'walk':34,'run':22,'run-civi':22,'jump':27,'punch':12,
             'car-entry':35,'car-exit':35,'car-entry-right':47,'car-exit-right':47}
    assert {p.name for p in data.iterdir() if not p.name.startswith('.')} == {
        *(key+'.usdz' for key in (*CAST,*clips)), 'motions.json','car-entry.json','car-entry-right.json'}
    meta = json.loads((data/'motions.json').read_text())
    assert meta['idle']=='idle' and meta['jump']=='jump'
    for k in ('walk','run','run-civi'):
        assert meta[k]['take']==k and meta[k]['strides']==1 and 0<=meta[k]['leftStance']<1
    assert 5.19 < meta['run']['metresPerSecond'] < 5.20
    assert 4.40 < meta['run-civi']['metresPerSecond'] < 4.42
    assert meta['walk']['metresPerSecond']==1.548203 and meta['walk']['leftStance']==.062474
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
        import civilian_motion
        for key in civilian_motion.TAKES:
            expected = civilian_motion.poses(rig,key)
            samples = worlds[key] if key=='jump' else worlds[key][:-1]
            np.testing.assert_allclose(samples,expected,atol=5e-6)
            if key in ('walk','run','run-civi'):
                assert meta[key]==civilian_motion.movement(expected,rig,key)
        print('PASS: walk, idle, both runs and one-shot jump match every source frame on all 38 joints.')
    for key in ('idle','walk','run','run-civi'):
        np.testing.assert_allclose(worlds[key][0],worlds[key][-1],atol=1e-6)
    for side in ('','-right'):
        np.testing.assert_allclose(worlds['car-entry'+side],worlds['car-exit'+side][::-1],atol=1e-6)
    np.testing.assert_allclose(np.diag([-1,1,-1,1])@worlds['car-entry'][-1],worlds['car-entry-right'][-1],atol=3e-6)
    left,right = [json.loads((data/f'car-entry{s}.json').read_text()) for s in ('','-right')]
    assert len(left)==36 and len(right)==48 and right[-1]==left[-1]
    assert right[:36]==[dict(offset=[-s['offset'][0],s['offset'][1]],opening=s['opening']) for s in left]
    assert all(not s['opening'] for s in right[36:])
    assert all(a['offset'][0]>b['offset'][0] for a,b in zip(right[35:],right[36:]))
    for key in ('idle','walk','run','run-civi','jump'):
        skin = worlds[key]@np.linalg.inv(bind)
        for side in ('L_','R_'):
            wrist = worlds[key][:,names.index(side+'Hand'),:3,3]
            assert np.min(np.linalg.norm(wrist[:,[0,2]],axis=1))>.17,(key,side)
        for model,(p,j,w) in meshes.items():
            if key in ('jump','run') and model!='player' or key=='run-civi' and model=='player':
                continue
            ids = np.where(p[:,1]<.04)[0]
            posed = np.zeros((len(skin),len(ids),3))
            for bone in np.unique(j[ids]):
                weight = np.sum((j[ids]==bone)*w[ids],axis=1)
                tr = skin[:,bone]
                posed += (p[ids]@tr[:,:3,:3].transpose(0,2,1)+tr[:,None,:3,3])*weight[None,:,None]
            floor = posed[:,:,1].min(axis=1)
            assert -.04<floor.min()<.025,(key,model,floor.min())
            if key=='jump':
                # The world adds a 40 cm arc between takeoff and landing.
                # Here we measure only the leg tuck relative to the actor.
                np.testing.assert_allclose(np.r_[floor[:6],floor[20:]],0.,atol=.002)
                assert .55<floor.max()<.63 and 11<=floor.argmax()<=15
            elif key in ('run','run-civi'):
                low,high = (.16,.19) if key=='run' else (.05,.08)
                assert low<floor.max()<high and np.count_nonzero(floor<.005)>=8,(key,model,floor)
            else:
                assert floor.max()<.035,(key,model,floor.max())
    print('PASS: ten single-atlas meshes, ten native clips, ground contact and both vehicle doors.')


if __name__=='__main__':
    main()
