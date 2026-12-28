"""Check the night clerk's exported geometry, pixel registration and skinning."""
import ast
import json
from pathlib import Path
import runpy
import struct
import subprocess
from zipfile import ZipFile

import numpy as np
from PIL import Image

GAME = Path(__file__).resolve().parents[1]
ART = GAME / 'art/characters/clerk'
PEOPLE = GAME / 'data/people'
wardrobe = runpy.run_path(str(GAME / 'tests/check-wardrobe.py'))
field, numbers = wardrobe['field'], wardrobe['numbers']


def scene(path):
    return subprocess.check_output(['usdcat', str(path)], text=True)


def check_motion(p, faces, joints, weights, body):
    inverse = np.linalg.inv(numbers(field(body, 'bindTransforms')).reshape(-1,4,4).transpose(0,2,1))
    paths = ast.literal_eval(field(body, 'joints'))
    assert len(paths) == 38 and joints.min() >= 0 and joints.max() < len(paths)
    edges = np.unique(np.sort(np.stack([faces, np.roll(faces,1,axis=1)],axis=-1)
                              .reshape(-1,2),axis=1),axis=0)
    a, b = edges.T
    rest = np.linalg.norm(p[a] - p[b], axis=1)
    assert np.min(rest) > 0
    _, first, remap = np.unique(p,axis=0,return_index=True,return_inverse=True)
    frames = 0
    for clip in ('idle','walk','run'):
        motion = scene(PEOPLE/(clip+'.usdz'))
        for key in ('joints','bindTransforms','restTransforms'):
            assert field(body,key) == field(motion,key), (clip,key)
        end = int(field(motion, 'endTimeCode'))
        transforms = wardrobe['world_matrices'](motion,paths,end) @ inverse
        frames += len(transforms)
        posed = np.zeros((len(transforms),len(p),3))
        for bone in np.unique(joints):
            idx, slot = np.where((joints == bone) & (weights > 0))
            mat = transforms[:,bone,:3]
            posed[:,idx] += ((p[idx] @ mat[:,:,:3].transpose(0,2,1) + mat[:,None,:,3])
                             * weights[idx,slot,None])
        assert np.isfinite(posed).all() and np.abs(posed - posed[0]).max() > .001
        # A coincident seam must follow the same joint pair in every pose.
        assert np.array_equal(posed,posed[:,first[remap]])
        for frame in posed:
            lengths = np.linalg.norm(frame[a]-frame[b],axis=1)
            assert np.min(lengths) > 1e-6
            assert np.max(lengths-rest) < .06, (clip,np.max(lengths-rest))
    return frames


def check_glb(p,n,faces,uv,weights,atlas):
    raw = (ART/'clerk.glb').read_bytes()
    magic, version, length, size, kind = struct.unpack_from('<4sIII4s',raw)
    assert (magic,version,length,kind) == (b'glTF',2,len(raw),b'JSON')
    doc = json.loads(raw[20:20+size])
    binary = memoryview(raw)[28+size:]
    assert struct.unpack_from('<I4s',raw,20+size) == (len(binary),b'BIN\0')

    def view(index):
        v = doc['bufferViews'][index]
        start = v.get('byteOffset',0)
        return binary[start:start+v['byteLength']]

    def read(index):
        a = doc['accessors'][index]
        data = np.frombuffer(view(a['bufferView']),{5121:'u1',5123:'<u2',5126:'<f4'}[a['componentType']])
        data = data.reshape(a['count'],-1)
        return data / np.iinfo(data.dtype).max if a.get('normalized') else data

    assert len(doc['meshes']) == len(doc['materials']) == len(doc['skins']) == 1
    primitive, = doc['meshes'][0]['primitives']
    assert primitive['material'] == 0 and primitive.get('mode',4) == 4
    material = doc['materials'][0]['pbrMetallicRoughness']
    texture = doc['textures'][material['baseColorTexture']['index']]
    sampler = doc['samplers'][texture['sampler']]
    assert sampler['magFilter'] == sampler['minFilter'] == 9728
    assert view(doc['images'][texture['source']]['bufferView']) == atlas
    attrs = {name:read(i) for name,i in primitive['attributes'].items()}
    np.testing.assert_array_equal(read(primitive['indices']).ravel(),faces.ravel())
    np.testing.assert_allclose(attrs['POSITION'],p,atol=1e-6)
    np.testing.assert_allclose(attrs['NORMAL'],n,atol=1e-6)
    np.testing.assert_allclose(attrs['TEXCOORD_0'],uv*[1,-1]+[0,1],atol=1e-6)
    np.testing.assert_allclose(attrs['WEIGHTS_0'],weights,atol=.5/255)
    np.testing.assert_allclose(attrs['WEIGHTS_0'].sum(axis=1),1)
    skin = doc['skins'][0]
    nodes = [doc['nodes'][i] for i in skin['joints']]
    assert attrs['JOINTS_0'].max() < len(nodes)
    assert np.max(np.count_nonzero(attrs['WEIGHTS_0'],axis=1)) <= 2
    assert nodes[0]['name'] == 'mixamorig:Hips'
    inverse = read(skin['inverseBindMatrices']).reshape(-1,4,4).transpose(0,2,1)
    basis = inverse[:,:3,:3]
    np.testing.assert_allclose(basis @ basis.transpose(0,2,1),np.tile(np.eye(3),(len(nodes),1,1)),atol=1e-6)
    for node in nodes:
        if node['name'].endswith(('ForeArm','Hand','HandMiddle1')):
            x,y,z = node['translation']
            assert abs(x) > .05 and abs(y)+abs(z) < 1e-6
    return len(nodes)


def main():
    with ZipFile(ART/'clerk.usdz') as z:
        assert set(z.namelist()) == {'Actor.usdc','Body.png'}
        atlas = z.read('Body.png')
    assert atlas == (ART/'clerk.png').read_bytes()
    with Image.open(ART/'clerk.png') as im:
        assert im.format == 'PNG' and im.size == (64,64)
        im.verify()
    body = scene(ART/'clerk.usdz')
    assert body.count('def Mesh ') == body.count('def Material ') == 1
    assert '@Body.png@' in body and 'def SkelAnimation ' not in body
    p = numbers(field(body,'points')).reshape(-1,3)
    n = numbers(field(body,'normals')).reshape(len(p),3)
    uv = numbers(field(body,'primvars:st')).reshape(len(p),2)
    assert uv.min() >= 0 and uv.max() <= 1
    np.testing.assert_allclose(uv*128,np.rint(uv*128))
    assert np.isfinite(p).all() and p[:,1].min() == 0
    np.testing.assert_allclose(np.linalg.norm(n,axis=1),1,atol=1e-5)
    assert (numbers(field(body,'faceVertexCounts')) == 3).all()
    faces = numbers(field(body,'faceVertexIndices')).astype(int).reshape(-1,3)
    assert np.array_equal(np.unique(faces),np.arange(len(p)))
    a,b,c = p[faces].transpose(1,0,2)
    normal = np.cross(b-a,c-a)
    assert ((normal*n[faces].mean(axis=1)).sum(axis=1)>1e-9).all()
    joints = numbers(field(body,'primvars:skel:jointIndices')).astype(int).reshape(len(p),4)
    weights = numbers(field(body,'primvars:skel:jointWeights')).reshape(len(p),4)
    assert weights.min() >= 0 and np.count_nonzero(weights,axis=1).max() <= 2
    np.testing.assert_allclose(weights.sum(axis=1),1,atol=1e-6)
    frames = check_motion(p,faces,joints,weights,body)
    count = check_glb(p,n,faces,uv,weights,atlas)
    print(f'Clerk passed: {len(p)} vertices, {len(faces)} triangles, {count} GLB joints, '
          f'{frames} wardrobe animation frames.')


if __name__ == '__main__':
    main()
