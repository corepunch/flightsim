"""Read one BaseMesh build, retaining native bind, weights, clocks and joint order."""
import hashlib
import json
import plistlib
import re
import struct
import numpy as np


def matrices(data, count):
    return np.frombuffer(data, '<f8').reshape(-1, count, 4, 4).swapaxes(-1, -2)


def family_data(base, build, family):
    rig = plistlib.loads((build / family / 'poses.plist').read_bytes())
    names = rig['names']
    bind = matrices(rig['bindWorld'], len(names))[0]
    actions = base / '.local/harbor-district/animations' / family / 'actions'
    index = json.loads((actions / 'index.json').read_text())
    if index['bindSHA256'] != hashlib.sha256(rig['bindWorld']).hexdigest():
        raise ValueError(f'Action bind mismatch for {family}')
    takes = {key: rig['clips'][key] for key in ('idle', 'walk', 'run')}
    if family == 'male':
        takes['jump'] = rig['clips']['jump']
    for name, info in index['actions'].items():
        data = (actions / info['file']).read_bytes()
        if hashlib.sha256(data).hexdigest() != info['sha256'] or name in takes:
            raise ValueError(f'Invalid action {family}/{name}')
        takes[name] = plistlib.loads(data)
    clips, movement = {}, {}
    for name, take in takes.items():
        frames = matrices(b''.join(take['frames']), len(names))
        if take['fps'] != 30 or not np.isclose(take['duration'], (len(frames)-1)/30):
            raise ValueError(f'Unsupported clock for {family}/{name}')
        clips[name] = frames
        if name in ('walk', 'run'):
            movement[name] = dict(strides=take['stridesPerClip'], leftStance=take['stancePhase'],
                                  metresPerSecond=take['distanceMetresPerCycle']/take['duration'])
    return dict(names=names, parents=rig['parents'], bind=bind, clips=clips, movement=movement,
                height=float(bind[names.index('HeadTop_End'), 1, 3]), models={})


def model_data(path, rig):
    """The BaseMesh GLB writer emits tightly packed, shared attribute streams."""
    data = path.read_bytes()
    magic, version, length, size, kind = struct.unpack_from('<4sIII4s', data)
    if (magic, version, length, kind) != (b'glTF', 2, len(data), b'JSON'):
        raise ValueError(path)
    doc = json.loads(data[20:20+size])
    skin = doc['skins'][0]
    if [doc['nodes'][j]['name'] for j in skin['joints']] != rig['names']:
        raise ValueError(f'Joint order mismatch in {path}')

    def view(index):
        info = doc['bufferViews'][index]
        start = 28 + size + info.get('byteOffset', 0)
        if 'byteStride' in info:
            raise ValueError(f'Unexpected interleaved buffer in {path}')
        return data[start:start+info['byteLength']]

    def array(index):
        a = doc['accessors'][index]
        dtype = {5121:'u1', 5125:'<u4', 5126:'<f4'}[a['componentType']]
        return np.frombuffer(view(a['bufferView']), dtype).reshape(a['count'], -1)

    inverse = array(skin['inverseBindMatrices']).reshape(-1, 4, 4).swapaxes(-1, -2)
    np.testing.assert_allclose(inverse, np.linalg.inv(rig['bind']), atol=1e-6)
    parts = doc['meshes'][0]['primitives']
    attributes = parts[0]['attributes']
    if not all(p['attributes'] == attributes for p in parts):
        raise ValueError(f'Unshared attribute streams in {path}')
    model = {k:array(i) for k,i in attributes.items()}
    model['indices'] = np.concatenate([array(p['indices']).ravel() for p in parts])
    model['atlas'] = view(doc['images'][0]['bufferView'])
    model['alpha'] = any(m['alphaMode'] == 'BLEND' for m in doc['materials'])
    weights = model['WEIGHTS_0']
    if (np.any(weights < 0) or np.any(np.count_nonzero(weights, axis=1) > 3)
            or len(model['indices']) > 1500*3 or not np.isfinite(weights).all()):
        raise ValueError(f'Invalid skin or triangle budget in {path}')
    np.testing.assert_allclose(weights.sum(axis=1), 1, atol=1e-6)
    return model


def check_head(base, group, receipt, default_scale, cache, path):
    family = group['family']
    if receipt['family'] != family or receipt.get('headScale') != group.get('headScale', default_scale):
        raise ValueError(f'Stale family or head scale in {path}. Rebuild the BaseMesh wardrobe.')
    digest = receipt.get('headSHA256')
    if 'heads' in group:
        name = group['heads'].get(receipt['model'])
        if not isinstance(name, str) or not re.fullmatch(r'[a-zA-Z0-9_-]+', name):
            raise ValueError(f'Missing or invalid head assignment in {path}')
        if name not in cache:
            source = base / '.local/harbor-district/heads' / (name + '.plist')
            cache[name] = hashlib.sha256(source.read_bytes()).hexdigest()
        expected = cache[name]
    else:
        expected = cache.setdefault((family, 'default'), digest)
    if not digest or digest != expected:
        raise ValueError(f'Missing or inconsistent source head for {family} in {path}')


def load(base, build):
    wardrobe = json.loads((base / 'config/wardrobe.json').read_text())
    # The editor's build directory can also contain workshop and portrait studies.
    groups = {g['id']:g for g in wardrobe['groups'] if not g.get('studies')}
    families = {f:family_data(base, build, f) for f in ('male', 'female')}
    cast, meshes, heads = [], {}, {}
    for path in sorted(p for group in groups for p in (build / group).glob('*/256/model.glb')):
        receipt = json.loads(path.with_name('receipt.json').read_text())
        group = groups[path.relative_to(build).parts[0]]
        check_head(base, group, receipt, wardrobe['headScale'], heads, path)
        family = receipt['family']
        rig = families[family]
        key = family + '-' + receipt['model']
        if key in meshes or path.parent.parent.name != receipt['model']:
            raise ValueError(f'Duplicate or mismatched profile {key}')
        model = model_data(path, rig)
        cast.append(dict(key=key, height=rig['height'], motion=family))
        rig['models'][key] = model
        meshes[key] = model['POSITION'], model['JOINTS_0'], model['WEIGHTS_0']
    return cast, families, meshes
