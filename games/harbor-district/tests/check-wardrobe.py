"""Verify the shipped native BaseMesh wardrobe models and all joint samples."""
import argparse
import ast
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
sys.path.insert(0, str(GAME/'tools/characters'))
from catalog import CLOCKS, EXTRAS, FAMILIES, assets, filename


def field(scene, name):
    return scene.split(' '+name+' = ', 1)[1].splitlines()[0]


def numbers(row):
    values = np.fromstring(row.translate(str.maketrans('', '', '()[]')), sep=',')
    assert np.isfinite(values).all()
    return values


def paths_for(rig, active):
    paths = {}
    for i in active:
        parent = rig['parents'][i]
        paths[i] = paths[parent]+'/'+rig['names'][i] if parent >= 0 else rig['names'][i]
    return list(paths.values())


def package(path, model):
    with ZipFile(path) as archive:
        assert archive.namelist() == (['Actor.usdc', 'Body.png'] if model else ['Actor.usdc'])
        atlas = archive.read('Body.png') if model else None
    scene = subprocess.check_output(['usdcat', str(path)], text=True)
    assert field(scene, 'defaultPrim') == '"Actor"'
    assert field(scene, 'metersPerUnit') == '1' and field(scene, 'upAxis') == '"Y"'
    assert field(scene, 'timeCodesPerSecond') == '30' and field(scene, 'startTimeCode') == '0'
    return scene, atlas


def check_mesh(scene, atlas, count):
    with Image.open(BytesIO(atlas)) as image:
        assert image.format == 'PNG' and image.size == (256, 256)
        image.verify()
    assert scene.count('def Mesh ') == 1 and scene.count('def Material ') == 1
    assert 'asset inputs:file = @Body.png@' in scene and 'def SkelAnimation ' not in scene
    assert field(scene, 'skel:skeleton') == '</Actor/Armature>'
    assert field(scene, 'material:binding') == '</Actor/Clothing>'
    assert field(scene, 'subdivisionScheme') == '"none"'
    np.testing.assert_array_equal(numbers(field(scene, 'primvars:skel:geomBindTransform')), np.eye(4).ravel())
    for kind in ('Indices', 'Weights'):
        metadata = re.search(r'primvars:skel:joint'+kind+r' = .+ \(([^)]+)\)', scene)
        assert metadata and 'elementSize = 4' in metadata[1] and 'interpolation = "vertex"' in metadata[1]
    assert field(scene, 'endTimeCode') == '0'
    p = numbers(field(scene, 'points')).reshape(-1, 3)
    uv = numbers(field(scene, 'primvars:st')).reshape(len(p), 2)
    assert (uv >= 0).all() and (uv <= 1).all()
    n = numbers(field(scene, 'normals')).reshape(len(p), 3)
    colors = numbers(field(scene, 'primvars:displayColor')).reshape(len(p), 3)
    np.testing.assert_allclose(np.linalg.norm(n, axis=1), 1, atol=1e-6)

    sizes = numbers(field(scene, 'faceVertexCounts'))
    assert 0 < len(sizes) <= 1500 and (sizes == 3).all()
    indices = numbers(field(scene, 'faceVertexIndices')).astype(int)
    faces = indices.reshape(len(sizes), 3)
    np.testing.assert_array_equal(np.unique(faces), np.arange(len(p)))
    a, b, c = p[faces].transpose(1, 0, 2)
    assert (np.linalg.norm(np.cross(b-a, c-a), axis=1) > 0).all()

    j = numbers(field(scene, 'primvars:skel:jointIndices')).astype(int).reshape(len(p), 4)
    w = numbers(field(scene, 'primvars:skel:jointWeights')).reshape(len(p), 4)
    assert (j >= 0).all() and (j < count).all()
    np.testing.assert_array_equal(np.unique(j[w > 0]), np.arange(count))
    assert (np.diff(w, axis=1) <= 0).all() and (w >= 0).all() and (w[:, 3] == 0).all()
    np.testing.assert_allclose(w.sum(axis=1), 1, atol=1e-6)

    # Coincident UV seam vertices must stay coincident under linear skinning.
    _, first, groups = np.unique(p, axis=0, return_index=True, return_inverse=True)
    order = np.argsort(np.where(w > 0, j, count), axis=1)
    joints = np.take_along_axis(np.where(w > 0, j, count), order, axis=1)
    weights = np.take_along_axis(w, order, axis=1)
    assert not ((joints[:, 1:] == joints[:, :-1]) & (weights[:, 1:] > 0)).any()
    np.testing.assert_array_equal(joints, joints[first[groups]])
    np.testing.assert_allclose(weights, weights[first[groups]], atol=1e-6)
    return dict(POSITION=p, NORMAL=n, TEXCOORD_0=uv, JOINTS_0=j, WEIGHTS_0=w, COLOR_0=colors, indices=indices)


def world_matrices(scene, parents, end):
    def channel(name, width):
        block = scene.split(name+'.timeSamples = {', 1)[1].split('}', 1)[0]
        rows = re.findall(r'^\s*(\d+): (\[.*\]),?$', block, re.M)
        assert [int(t) for t, _ in rows] == list(range(end+1))
        return np.array([numbers(row) for _, row in rows]).reshape(end+1, len(parents), width)

    q = channel('rotations', 4)
    np.testing.assert_allclose(np.linalg.norm(q, axis=2), 1, atol=1e-6)
    assert ((q[1:]*q[:-1]).sum(axis=-1) >= 0).all()
    w, x, y, z = np.moveaxis(q, -1, 0)
    local = np.tile(np.eye(4), (end+1, len(parents), 1, 1))
    local[:, :, :3, :3] = np.stack([
        1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w),
        2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w),
        2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y)
    ], axis=-1).reshape(end+1, len(parents), 3, 3)
    local[:, :, :3, 3] = channel('translations', 3)
    np.testing.assert_array_equal(numbers(field(scene, 'scales')), np.ones(3*len(parents)))
    return to_world(local, parents)


def to_world(local, parents):
    world = local.copy()
    for i, parent in enumerate(parents[1:], 1):
        assert 0 <= parent < i
        world[..., i, :, :] = world[..., parent, :, :] @ local[..., i, :, :]
    return world


def check_skeleton(signature):
    paths = ast.literal_eval(signature[0])
    assert len(paths) == len(set(paths)) == 42 and paths[0] == 'Hips'
    assert len({path.rsplit('/', 1)[-1] for path in paths}) == len(paths)
    parents = [-1]+[paths.index(path.rsplit('/', 1)[0]) for path in paths[1:]]
    bind, rest = (numbers(value).reshape(len(paths), 4, 4).swapaxes(-1, -2)
                  for value in signature[1:])
    np.testing.assert_allclose(to_world(rest, parents), bind, rtol=0, atol=1e-6)
    return paths, parents, bind


def compare_mesh(actual, expected, atlas, active):
    assert atlas == expected['atlas']
    for name in ('POSITION', 'NORMAL', 'WEIGHTS_0'):
        np.testing.assert_allclose(actual[name], expected[name], rtol=0, atol=1e-7, err_msg=name)
    np.testing.assert_allclose(actual['COLOR_0'], expected['COLOR_0'][:, :3], rtol=0, atol=1e-7)
    np.testing.assert_array_equal(actual['indices'], expected['indices'])
    uv = expected['TEXCOORD_0'].copy()
    uv[:, 1] = 1-uv[:, 1]
    np.testing.assert_allclose(actual['TEXCOORD_0'], uv, rtol=0, atol=1e-7)
    used = expected['WEIGHTS_0'] > 0
    np.testing.assert_array_equal(np.unique(expected['JOINTS_0'][used]), active)
    np.testing.assert_array_equal(actual['JOINTS_0'][used], np.searchsorted(active, expected['JOINTS_0'][used]))


def read_json(data, name):
    return json.loads((data/(name+'.json')).read_text())


def check_vehicle_metadata(data, actors):
    left = read_json(data, 'car-entry')
    right = read_json(data, 'car-entry-right')
    assert len(left) == 36 and len(right) == 48 and right[-1] == left[-1]
    assert right[:len(left)] == [
        dict(offset=[-sample['offset'][0], sample['offset'][1]], opening=sample['opening'])
        for sample in left
    ]
    assert all(not sample['opening'] for sample in right[len(left):])
    assert all(a['offset'][0] > b['offset'][0] for a, b in zip(right[35:], right[36:]))

    catalog = read_json(data, 'vehicle-motion')
    assert catalog['version'] == 2 and catalog['vehicles']
    assert 0 < catalog['referenceCushion'] < 1
    for seating in catalog['vehicles'].values():
        assert set(seating) == {'driver', 'passenger'}
        for keys in seating.values():
            assert keys and len(keys) == len(set(keys)) and set(keys) <= actors.keys()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('data', type=Path, nargs='?', default=GAME/'data/people')
    parser.add_argument('--basemesh', type=Path, help='Compare all exports to the BaseMesh source.')
    parser.add_argument('--build', type=Path, help='BaseMesh build with the shipped 256-pixel GLBs.')
    args = parser.parse_args()
    if args.build and not args.basemesh:
        parser.error('--build requires --basemesh')
    data = args.data
    source = {}
    meta = read_json(data, 'motions')
    cast = meta['cast']
    if args.basemesh:
        from basemesh import load
        base = args.basemesh.expanduser()
        native_cast, source, _ = load(base, args.build.expanduser() if args.build else base/'build/harbor-district')
        native_cast = {row['key']: row for row in native_cast}
        assert set(native_cast) == {row['key'] for row in cast}
        for row in cast:
            native = native_cast[row['key']]
            assert row['motion'] == native['motion']
            np.testing.assert_allclose(row['height'], native['height'], rtol=0, atol=1e-6)

    actors = {row['key']: row['motion'] for row in cast}
    assert len(actors) == len(cast) and set(actors.values()) == set(FAMILIES)
    assert all(row['key'].startswith(row['motion']+'-') and 1 < row['height'] < 2 for row in cast)
    assert len({meta[role] for role in ('player','ward','pike')}) == 3 and actors[meta['player']] == 'male'
    assert all(meta[role] in actors for role in ('player', 'ward', 'pike'))
    assert meta['jump'] == 'jump'

    motions = assets(meta) - {key+'.usdz' for key in actors}
    assert {p.name for p in data.iterdir() if not p.name.startswith('.')} == (
        EXTRAS | assets(meta)
    )
    check_vehicle_metadata(data, {k:v for k,v in actors.items() if k != meta['player']})

    for family, clips in CLOCKS.items():
        rig = source.get(family)
        movement = meta if family == 'male' else meta['female']
        assert movement['idle'] == filename(family, 'idle')
        for gait in ('walk', 'run'):
            info = movement[gait]
            assert info['take'] == filename(family, gait)
            assert type(info['strides']) is int and info['strides'] > 0
            assert np.isfinite(info['metresPerSecond']) and info['metresPerSecond'] > 0
            assert 0 <= info['leftStance'] < 1
            if rig:
                for key, value in rig['movement'][gait].items():
                    np.testing.assert_allclose(info[key], value, rtol=0, atol=1e-6)

        signature = None
        if rig:
            assert {key: len(frames)-1 for key, frames in rig['clips'].items()} == clips
            model = next(iter(rig['models'].values()))
            active = np.unique(model['JOINTS_0'][model['WEIGHTS_0'] > 0])
        for key in (key for key, motion in actors.items() if motion == family):
            try:
                scene, atlas = package(data/(key+'.usdz'), model=True)
                properties = tuple(field(scene, name) for name in ('joints', 'bindTransforms', 'restTransforms'))
                if signature is None:
                    signature = properties
                    paths, parents, bind = check_skeleton(signature)
                    if rig:
                        assert paths == paths_for(rig, active)
                        np.testing.assert_allclose(bind, rig['bind'][active], rtol=0, atol=1e-7)
                assert properties == signature
                actual = check_mesh(scene, atlas, len(paths))
                if rig:
                    model = rig['models'][key]
                    assert ('inputs:opacity.connect' in scene) == model['alpha']
                    compare_mesh(actual, model, atlas, active)
            except (AssertionError, KeyError, ValueError, IndexError) as error:
                raise AssertionError(f'{key}: {error}') from error

        for key, end in clips.items():
            name = filename(family, key)
            try:
                scene, _ = package(data/(name+'.usdz'), model=False)
                assert 'def Mesh ' not in scene and scene.count('def SkelAnimation ') == 1
                assert re.findall(r'uniform token\[\] joints = (.*)', scene) == [signature[0]]*2
                assert (field(scene, 'bindTransforms'), field(scene, 'restTransforms')) == signature[1:]
                assert int(field(scene, 'endTimeCode')) == end
                frames = world_matrices(scene, parents, end)
                if key.startswith('seat-'):
                    np.testing.assert_array_equal(frames[0], frames[-1])
                else:
                    assert np.ptp(frames[..., :3, 3], axis=0).max() > .001
                if rig:
                    np.testing.assert_allclose(frames, rig['clips'][key][:, active], rtol=0, atol=3e-6)
            except (AssertionError, KeyError, ValueError, IndexError) as error:
                raise AssertionError(f'{name}: {error}') from error

    comparison = ' with exact source mesh and motion comparisons' if source else ''
    print(f'PASS: {len(actors)} native wardrobe meshes and {len(motions)} animation clips{comparison}.')


if __name__ == '__main__':
    main()
