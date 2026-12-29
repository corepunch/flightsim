"""Verify the shipped native wardrobe models and all joint samples."""
import argparse
import ast
from hashlib import sha256, sha1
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
import original_doors as door_motion
from pose_math import clip as pose_clip,ry


def numbers(row):
    return np.fromstring(row.translate(str.maketrans('','','()[]')),sep=',')


def field(scene,name):
    return scene.split(' '+name+' = ',1)[1].splitlines()[0]


def check_mesh(key,scene,texture,names,*,joined_shoes=True,merged_hands=True):
    size = 512 if key == 'player' else 256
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
    expected={*(key+'.usdz' for key in (*CAST,*clips)), 'motions.json','car-entry.json','car-entry-right.json','vehicle-motion.json'}
    bench_path=data/'bench-motion.json';bench=None
    if bench_path.exists():
        bench=json.loads(bench_path.read_text());assert bench['version']==1 and bench['fps']==30 and bench['frames']==154
        assert sha256((data.parent/'street-props/bench.hprop').read_bytes()).hexdigest()==bench['benchMeshSha256']
        assert bench['source']['license']=='CC BY 4.0' and bench['source']['sha256']=='1acd3e21201c577a182d2ac144d3f513ee5e6cb7e7510e3dfbce991a21817b63'
        assert set(bench['cast'])==set(CAST)-{'player'}
        expected|={'bench-motion.json'}|{row['take']+'.usdz' for row in bench['cast'].values()}
    # The optional cloth-only palette is an explicitly bound asset, not a
    # relaxation of the complete original wardrobe/rig/seat inventory.
    color_dir=data/'wardrobe-colors'
    colors=color_dir/'wardrobe-colors.json'
    if color_dir.exists():
        palette=json.loads(colors.read_text())
        assert palette['version']==2 and palette['atlasSize']==256
        assert palette['maskSize']==256 and palette['variantCount']==4
        assert set(palette['looks'])==set(CAST)-{'player'}
        expected.add(color_dir.name)
        masks=set()
        for key,row in palette['looks'].items():
            mask=key+'-cloth-mask.png';assert row['mask']==mask
            masks.add(mask)
            archive=(data/(key+'.usdz')).read_bytes()
            assert sha1(f'blob {len(archive)}\0'.encode()+archive).hexdigest()==row['sourceArchiveBlob']
            with ZipFile(BytesIO(archive)) as z:
                assert sha256(z.read('Body.jpg')).hexdigest()==row['sourceBodySHA256']
            with Image.open(color_dir/mask) as image:
                assert image.format=='PNG' and image.mode=='RGBA' and image.size==(256,256)
                pixels=np.asarray(image)
                assert np.all(pixels[:,:,:3]==255) and np.all(pixels[166:,:,3]==0)
                assert np.any(pixels[:84,:,3]>128) and np.any(pixels[92:166,:,3]>128)
            y=np.asarray(row['baseLuma'])
            assert y.shape==(2,) and np.isfinite(y).all() and (y>0).all() and (y<=1).all()
            variants=row['variants'];assert len(variants)==4 and variants[0]=={'name':'original'}
            assert len({v['name'] for v in variants})==4
            for v in variants[1:]:
                assert set(v)=={'name','top','pants'}
                c=np.asarray([v['top'],v['pants']])
                assert c.shape==(2,3) and np.isfinite(c).all() and (c>=0).all() and (c<=1).all()
        assert {p.name for p in color_dir.iterdir() if not p.name.startswith('.')}==masks|{colors.name}
    assert {p.name for p in data.iterdir() if not p.name.startswith('.')}==expected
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
    if bench:
        for key,row in bench['cast'].items():
            file=data/(row['take']+'.usdz');assert row['take']=='bench-'+key and sha256(file.read_bytes()).hexdigest()==row['sha256']
            assert sha256((data/(key+'.usdz')).read_bytes()).hexdigest()==row['bodySha256']
            assert row['height']==next(actor['height'] for actor in meta['cast'] if actor['key']==key)
            roots=np.array(row['rootMM']);assert roots.shape==(bench['frames'],2) and np.max(np.linalg.norm(np.diff(roots,axis=0),axis=1))<70
            with ZipFile(file) as z:assert z.namelist()==['Actor.usdc']
            scene=subprocess.check_output(['usdcat',str(file)],text=True)
            assert 'def Mesh ' not in scene and 'timeCodesPerSecond = 30' in scene and int(field(scene,'endTimeCode'))==bench['frames']-1
            assert ast.literal_eval(field(scene,'joints'))==paths
            np.testing.assert_allclose(numbers(field(scene,'bindTransforms')),numbers(signature[1]),atol=2e-6)
            np.testing.assert_allclose(numbers(field(scene,'restTransforms')),numbers(signature[2]),atol=2e-6)
            actual=world_matrices(scene,paths,bench['frames']-1);assert np.isfinite(actual).all()
    if args.basemesh:
        rig = Rig(args.basemesh)
        assert paths==rig.paths
        np.testing.assert_allclose(bind,rig.bind,atol=1e-6)
        np.testing.assert_allclose(numbers(signature[2]).reshape(-1,4,4).transpose(0,2,1),rig.rest,atol=1e-6)
        import mixamo_motion
        cabins=door_motion.Cabins(args.vehicles)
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
        print('PASS: all seven approved Mixamo takes and all independently authored door/seat families match every rig key.')
    # The geometry varies independently of each unique atlas. Original male
    # mission keys are retained; all twelve skins preserve the same rig.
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
    print('PASS: twelve single-atlas meshes, 28 original native clips, ground contact, original fitted seats and no duplicate reverse asset.')
    if bench:print(f'PASS: {len(bench["cast"])} authenticated HOLD bench clips on the actual frozen wardrobe/bench geometry.')


if __name__ == '__main__':
    main()
