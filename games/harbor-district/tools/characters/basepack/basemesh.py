"""Read one BaseMesh build, retaining native bind, weights, clocks and joint order."""
import hashlib
import json
import plistlib
import re
import struct
import numpy as np

from stage_local_character_pack import compatible_model, digest, rig_signature

ENTRY_PROFILES = ('', '-low', '-raised', '-raised-short', '-short', '-van')
SEAT_PROFILES = ('', '-low', '-short', '-van')
ACTIONS = {'punch',
           *(name + profile for name in ('car-entry', 'car-entry-right') for profile in ENTRY_PROFILES),
           *(name + profile for name in ('seat-driver', 'seat-passenger') for profile in SEAT_PROFILES)}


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
    if set(index['actions']) != ACTIONS:
        raise ValueError(f'Incomplete or unexpected action set for {family}')
    action_hashes = {}
    for name, info in index['actions'].items():
        filename = info['file']
        if not re.fullmatch(r'(?:[a-z0-9-]+/)*[a-z0-9-]+[.]plist', filename):
            raise ValueError(f'Invalid action filename for {family}/{name}')
        data = (actions / filename).read_bytes()
        if digest(data) != info['sha256']:
            raise ValueError(f'Invalid action {family}/{name}')
        takes[name] = plistlib.loads(data)
        action_hashes[name] = info['sha256']
    document = {**rig, 'clips': takes}
    signature = rig_signature(document)
    clips, movement = {}, {}
    for name, take in takes.items():
        frames = matrices(b''.join(take['frames']), len(names))
        if take['fps'] != 30 or not np.isclose(take['duration'], max(1, len(frames)-1)/30):
            raise ValueError(f'Unsupported clock for {family}/{name}')
        clips[name] = frames
        if name in ('walk', 'run'):
            movement[name] = dict(strides=take['stridesPerClip'], leftStance=take['stancePhase'],
                                  metresPerSecond=take['distanceMetresPerCycle']/take['duration'])
    return dict(names=names, parents=rig['parents'], bind=bind, clips=clips, movement=movement,
                height=float(bind[names.index('HeadTop_End'), 1, 3]), models={},
                document=document, signature=signature, action_hashes=action_hashes)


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
        if info.get('buffer') != 0 or 'byteStride' in info:
            raise ValueError(f'Unexpected interleaved buffer in {path}')
        return data[start:start+info['byteLength']]

    def array(index):
        a = doc['accessors'][index]
        if a.get('byteOffset', 0) or 'sparse' in a or a.get('normalized', False):
            raise ValueError(f'Unexpected accessor encoding in {path}')
        dtype = {5121:'u1', 5125:'<u4', 5126:'<f4'}[a['componentType']]
        return np.frombuffer(view(a['bufferView']), dtype).reshape(a['count'], -1)

    inverse = array(skin['inverseBindMatrices']).reshape(-1, 4, 4).swapaxes(-1, -2)
    np.testing.assert_allclose(inverse, np.linalg.inv(rig['bind']), atol=1e-6)
    parts = doc['meshes'][0]['primitives']
    attributes = parts[0]['attributes']
    if not all(p['attributes'] == attributes for p in parts):
        raise ValueError(f'Unshared attribute streams in {path}')
    model = {k:array(i) for k,i in attributes.items()}
    model['elements'] = [(array(p['indices']).ravel(), doc['materials'][p['material']]) for p in parts]
    model['indices'] = np.concatenate([indices for indices, _ in model['elements']])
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
        if family not in cache:
            source = base / '.local/harbor-district/heads' / (family + '.plist')
            cache[family] = hashlib.sha256(source.read_bytes()).hexdigest()
        expected = cache[family]
    if not digest or digest != expected:
        raise ValueError(f'Missing or inconsistent source head for {family} in {path}')


def attest_model(path, model, rig, receipt):
    raw = path.read_bytes()
    doc = plistlib.loads(raw)
    compatible_model(doc, rig['signature'])
    if (digest(raw) != receipt['modelSHA256'] or digest(model['atlas']) != receipt['atlasSHA256']
            or doc['localHeadSHA256'] != receipt['headSHA256']
            or digest(rig['document']['bindWorld']) != receipt['bindSHA256']
            or doc['vertexCount'] != receipt['vertexCount'] or doc['triangleCount'] != receipt['triangleCount']):
        raise ValueError(f'Native model or atlas differs from its export receipt: {path}')
    atlas = model['atlas']
    if (receipt['size'] != 256 or atlas[:16] != b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR'
            or struct.unpack_from('>2I', atlas, 16) != (256, 256)
            or len(doc['elements']) != len(model['elements'])):
        raise ValueError(f'Unexpected native atlas or material count: {path}')
    for element, (indices, material) in zip(doc['elements'], model['elements']):
        if (element['imageBytes'] != atlas or element['triangles'] != indices.astype('<u4').tobytes()
                or element['name'] != material['name'] or element['alpha'].upper() != material['alphaMode']
                or element['doubleSided'] != material['doubleSided']):
            raise ValueError(f'Native material differs from GLB: {path}')
    for field, attr in (('uv', 'TEXCOORD_0'), ('colors', 'COLOR_0')):
        if doc[field] != model[attr].tobytes():
            raise ValueError(f'Native {field} differs from GLB: {path}')

    np.testing.assert_array_equal(np.frombuffer(doc['rawToScene'], '<f8').reshape(4, 4), np.eye(4))
    offsets = np.frombuffer(doc['starts'], '<u4')
    records = np.frombuffer(doc['records'], dtype=[('bone', '<u4'), ('weight', '<f4'),
                                                   ('pos', '<f4', 3), ('normal', '<f4', 3)])
    if np.any(np.add.reduceat(records['weight'] > 0, offsets[:-1]) > 3):
        raise ValueError(f'Native skin exceeds three influences: {path}')
    for index, (first, last) in enumerate(zip(offsets, offsets[1:])):
        rows = records[first:last]
        active = rows[rows['weight'] > 0]
        active = active[np.argsort(-active['weight'], kind='stable')]
        joints, weights = model['JOINTS_0'][index], model['WEIGHTS_0'][index]
        keep = weights > 0
        np.testing.assert_array_equal(active['bone'], joints[keep])
        np.testing.assert_array_equal(active['weight'], weights[keep])
    transforms = rig['bind'][records['bone'], :3]
    rotations = transforms[:, :, :3]
    points = np.einsum('nij,nj->ni', rotations, records['pos']) + transforms[:, :, 3]
    normals = np.einsum('nij,nj->ni', rotations, records['normal'])
    normal = np.add.reduceat(normals * records['weight'][:, None], offsets[:-1])
    normal /= np.linalg.norm(normal, axis=1, keepdims=True)
    np.testing.assert_allclose(np.add.reduceat(points * records['weight'][:, None], offsets[:-1]),
                               model['POSITION'], rtol=0, atol=1e-6)
    np.testing.assert_allclose(normal, model['NORMAL'], rtol=0, atol=1e-6)
    return digest(raw)


def load(base, build):
    wardrobe = json.loads((base / 'config/wardrobe.json').read_text())
    # Check the declared game profiles and ignore separate editor studies.
    groups = {g['id']:g for g in wardrobe['groups'] if not g.get('studies')}
    families = {f:family_data(base, build, f) for f in ('male', 'female')}
    cast, meshes, heads = [], {}, {}
    sources = []
    for group in groups.values():
        recipes = json.loads((base / 'config' / (group['id'] + '.json')).read_text())
        if 'heads' in group and group['heads'].keys() != recipes.keys():
            raise ValueError(f"Expected a head assignment for each profile in {group['id']}")
        sources.extend((build / group['id'] / tag / '256' / 'model.glb', group, recipe)
                       for tag, recipe in recipes.items())
    for path, group, recipe in sorted(sources):
        receipt_path = path.with_name('receipt.json')
        receipt_bytes = receipt_path.read_bytes()
        receipt = json.loads(receipt_bytes)
        check_head(base, group, receipt, wardrobe['headScale'], heads, path)
        family = receipt['family']
        rig = families[family]
        key = family + '-' + receipt['model']
        if key in meshes or path.parent.parent.name != receipt['model'] or receipt['recipe'] != recipe:
            raise ValueError(f'Duplicate or mismatched profile {key}')
        model = model_data(path, rig)
        packet = path.with_suffix('.plist')
        sha = attest_model(packet, model, rig, receipt)
        cast.append(dict(key=key, height=rig['height'], motion=family))
        rig['models'][key] = dict(path=str(packet), sha256=sha, sourceReceiptSHA256=digest(receipt_bytes))
        meshes[key] = model['POSITION'], model['JOINTS_0'], model['WEIGHTS_0']
    return cast, families, meshes
