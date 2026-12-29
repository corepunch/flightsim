"""Export the wardrobe mesh with Mixamo-style joint names and T-pose axes."""
import json
import struct
import numpy as np

from pose_math import aim, rz
from usd_format import quaternions


def skeleton(rig):
    points = dict(rig.points)
    points['Spine'] = .5 * (points['Pelvis'] + points['Spine_1'])
    nodes, ids, axes, pose, inverse = [], {}, {}, {}, []

    def joint(native, name, parent=None, basis=np.eye(3), rotation=np.eye(3)):
        centre = points[native]
        offset = axes[parent].T @ (centre - points[parent]) if parent else centre
        node = {'name': 'mixamorig:' + name, 'translation': offset.round(7).tolist()}
        if parent:
            nodes[ids[parent]].setdefault('children', []).append(len(nodes))
            local = pose[parent].T @ rotation
            if not np.allclose(local, np.eye(3)):
                q = quaternions(local[None, None])[0, 0]
                node['rotation'] = q[[1, 2, 3, 0]].round(8).tolist()
        ids[native] = len(nodes)
        nodes.append(node)
        axes[native], pose[native] = basis, rotation
        matrix = np.eye(4)
        matrix[:3, :3] = basis.T
        matrix[:3, 3] = -basis.T @ centre
        inverse.append(matrix.T.ravel())

    joint('Pelvis', 'Hips')
    joint('Spine', 'Spine', 'Pelvis')
    joint('Spine_1', 'Spine1', 'Spine')
    joint('Spine_2', 'Spine2', 'Spine_1')
    joint('Neck', 'Neck', 'Spine_2')
    joint('Head', 'Head', 'Neck')
    joint('HeadNub', 'HeadTop_End', 'Head')
    for s, side, prefix in [(1, 'L_', 'Left'), (-1, 'R_', 'Right')]:
        parent = 'Pelvis'
        for part, label in [('Thigh','UpLeg'), ('Calf','Leg'), ('Foot','Foot'),
                            ('Toe0','ToeBase'), ('Toe0Nub','Toe_End')]:
            joint(side+part, prefix+label, parent)
            parent = side+part
        parent = 'Bip01_'+side+'Clavicle'
        joint(parent, prefix+'Shoulder', 'Spine_2')
        # Map the original sloped arms into straight T-pose joint coordinates.
        # The default local rotations lower them again for a relaxed stance.
        down = rz(-s * np.deg2rad(16))
        arm = ['UpperArm', 'ForeArm', 'Hand', 'Finger', 'Finger01', 'Finger0Nub']
        for part, child, label in zip(arm, arm[1:], ['Arm','ForeArm','Hand','HandMiddle1','HandMiddle2']):
            basis = aim(np.array([s,0.,0.]), points[side+child] - points[side+part])
            joint(side+part, prefix+label, parent, basis, down @ basis)
            parent = side+part
    return nodes, ids, np.asarray(inverse, dtype='<f4')


def write_glb(path, mesh, rig, atlas):
    p, n, tri, uv, bones, weights = mesh
    nodes, ids, inverse = skeleton(rig)
    joints = np.array([[ids[b] if b else 0 for b in row] for row in bones], dtype='u1')
    # Two weights have complementary bytes even at a 50/50 bend.
    weights8 = np.zeros_like(joints)
    weights8[:, 1] = np.rint(weights[:, 1] * 255)
    weights8[:, 0] = 255 - weights8[:, 1]
    assert np.allclose(weights8 / 255, weights, atol=.5/255)
    assert len(p) <= 65535
    data, views, accessors = bytearray(), [], []

    def view(raw, target=None):
        data.extend(bytes(-len(data) % 4))
        item = {'buffer':0, 'byteOffset':len(data), 'byteLength':len(raw)}
        if target:
            item['target'] = target
        views.append(item)
        data.extend(raw)
        return len(views)-1

    def add(a, kind, component, target=34962, normalized=False, bounds=False):
        item = {'bufferView':view(a.tobytes(),target), 'componentType':component,
                'count':len(a), 'type':kind}
        if normalized:
            item['normalized'] = True
        if bounds:
            item.update(min=a.min(axis=0).tolist(), max=a.max(axis=0).tolist())
        accessors.append(item)
        return len(accessors)-1

    attrs = {'POSITION':add(p.astype('<f4'),'VEC3',5126,bounds=True),
             'NORMAL':add(n.astype('<f4'),'VEC3',5126),
             'TEXCOORD_0':add((uv*[1,-1]+[0,1]).astype('<f4'),'VEC2',5126),
             'JOINTS_0':add(joints,'VEC4',5121),
             'WEIGHTS_0':add(weights8,'VEC4',5121,normalized=True)}
    indices = add(tri.astype('<u2').ravel(),'SCALAR',5123,34963)
    matrices = add(inverse,'MAT4',5126,target=None)
    image = view(atlas.read_bytes())
    nodes.append({'name':'Night clerk', 'mesh':0, 'skin':0})
    doc = {
        'asset':{'version':'2.0'}, 'scene':0, 'scenes':[{'nodes':[0,len(ids)]}], 'nodes':nodes,
        'meshes':[{'primitives':[{'attributes':attrs,'indices':indices,'material':0}]}],
        'skins':[{'joints':list(range(len(ids))), 'skeleton':0, 'inverseBindMatrices':matrices}],
        'materials':[{'name':'Clerk', 'pbrMetallicRoughness':{
            'baseColorTexture':{'index':0},'metallicFactor':0,'roughnessFactor':.95}}],
        'textures':[{'sampler':0,'source':0}],
        'samplers':[{'magFilter':9728,'minFilter':9728,'wrapS':33071,'wrapT':33071}],
        'images':[{'bufferView':image,'mimeType':'image/png'}],
        'buffers':[{'byteLength':len(data)}], 'bufferViews':views, 'accessors':accessors}
    raw = json.dumps(doc,separators=(',',':')).encode()
    raw += b' '*(-len(raw)%4)
    data.extend(bytes(-len(data)%4))
    with path.open('wb') as out:
        out.write(struct.pack('<4sIII4s',b'glTF',2,28+len(raw)+len(data),len(raw),b'JSON'))
        out.write(raw)
        out.write(struct.pack('<I4s',len(data),b'BIN\0'))
        out.write(data)
