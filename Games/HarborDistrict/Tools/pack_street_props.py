"""Cook the known static CC0 glTF subset; no DCC, no bitmap synthesis."""
import argparse, json, struct, subprocess
from hashlib import md5
from pathlib import Path
from PIL import Image

OUT = Path(__file__).resolve().parents[1] / 'Data/StreetProps'
MODELS = {'bench':'painted_wooden_bench','bin':'metal_trash_can',
          'utility':'utility_box_01','crate':'wooden_crate_01'}


# Original Poly Haven glTF/1k diffuse bytes. Explicitly review changes.
DIFFUSE_MD5 = {
    'bench':'60c7d0f34f52b1003345d318e35f468d',
    'bin':'55d375d8d51b268b6ed8a4308155959c',
    'utility':'3e76f9da5032c98ed48e1b3e4cad2511',
    'crate':'266e0462d06e77c5745f66e89820544f'
}


def read_mesh(folder, name):
    doc = json.loads((folder / f'{name}.gltf').read_text())
    blob = (folder / f'{name}.bin').read_bytes()

    def read(i):
        acc = doc['accessors'][i]
        buf = doc['bufferViews'][acc['bufferView']]
        fmt = '<' + {'VEC3':'3','VEC2':'2','SCALAR':''}[acc['type']] + {5126:'f',5123:'H',5125:'I'}[acc['componentType']]
        start = buf.get('byteOffset',0) + acc.get('byteOffset',0)
        assert 'byteStride' not in buf and buf['buffer'] == 0
        return list(struct.iter_unpack(fmt, blob[start:start+acc['count']*struct.calcsize(fmt)]))

    ao = Image.open(folder / f'textures/{name}_arm_1k.jpg').getchannel(0)
    vertices, indices = [], []
    for node in doc['nodes']:
        if 'rust' in node['name'] or node['name'].endswith('_lid') and name == 'metal_trash_can':
            continue  # open litter bin, no loose lid on the walking path
        assert not {'scale','matrix','children'}.intersection(node)
        x,y,z = node.get('translation',[0]*3)
        qx,qy,qz,qw = node.get('rotation',[0,0,0,1])
        assert qx == qy == 0
        c,s = 1-2*qz*qz, 2*qz*qw
        for p in doc['meshes'][node['mesh']]['primitives']:
            base = len(vertices)
            a = p['attributes']
            for (i,j,k),(l,m,n),(u,v) in zip(*(read(a[key]) for key in ('POSITION','NORMAL','TEXCOORD_0'))):
                shadow = ao.getpixel((int(u*ao.width)%ao.width,int(v*ao.height)%ao.height))/255
                shade = .38+.62*shadow
                vertices.append((x+c*i-s*j,y+s*i+c*j,z+k,c*l-s*m,s*l+c*m,n,u,v,shade,shade,shade,1))
            indices.extend(base + idx for idx, in read(p['indices']))
    mins = [min(col) for col in zip(*vertices)]
    maxs = [max(col) for col in zip(*vertices)]
    return [((x-(mins[0]+maxs[0])/2),y-mins[1],z-(mins[2]+maxs[2])/2,*rest)
            for x,y,z,*rest in vertices], indices


def stop():
    """Freestanding enamel bus flag. Inlaid, two-sided pictogram; UVs in metres."""
    vertices, indices = [], []
    steel, teal, ivory = (.55,.56,.58),(.07,.95,1.25),(4.4,4.27,3.8)

    def box(x,y,z,w,h,d,color):
        for axis in range(3):
            u,v = (axis+1)%3,(axis+2)%3
            lengths = [w,h,d]
            for sign in (-1,1):
                base = len(vertices)
                normal = [0]*3
                normal[axis] = sign
                for a,b in ((-1,-1),(1,-1),(1,1),(-1,1)):
                    pos = [x,y,z]
                    pos[axis] += sign*lengths[axis]/2
                    pos[u] += sign*a*lengths[u]/2
                    pos[v] += b*lengths[v]/2
                    vertices.append((*pos,*normal,0.37+pos[u]/2,0.22+pos[v]/2,*color,1))
                indices.extend(base+i for i in [0,1,2,0,2,3])

    box(0,.02,0,.19,.04,.19,steel)
    box(0,.11,0,.103,.15,.103,steel)
    box(0,1.00,0,.061,1.97,.061,steel)
    box(0,2.24,0,.46,.54,.046,steel)
    box(0,2.24,0,.433,.513,.05,teal)
    box(0,2.26,0,.279,.283,.054,ivory)
    box(0,2.306,0,.231,.107,.058,teal)
    for x in [-.09,.09]:
        box(x,2.104,0,.043,.05,.058,ivory)
        box(x,2.176,0,.038,.033,.058,teal)
    box(0,2.376,0,.124,.015,.058,teal)
    return vertices,indices


# One offline quadric simplification per LOD. Vertex attributes are kept
# coupled to positions; penalize UV discontinuities and changes to normals.
SIMPLIFY = """
const fs = require("node:fs");
const m = require("meshoptimizer").MeshoptSimplifier;
const {vertices,indices,limit} = JSON.parse(fs.readFileSync(0, "utf8"));
m.ready.then(() => {
    const [triangles] = m.simplifyWithAttributes(
        new Uint32Array(indices), new Float32Array(vertices.flat()),12,
        new Float32Array(vertices.flatMap(v => v.slice(3,8))),5,
        [0.025,0.025,0.025,0.5,0.5], null, limit*3, 0.12, ["Permissive","Prune"]);
    process.stdout.write(JSON.stringify([...triangles]));
});
"""


def cook(vertices,indices,limit):
    if limit:
        source = json.dumps(dict(vertices=vertices,indices=indices,limit=limit))
        indices = json.loads(subprocess.check_output(['node','-e',SIMPLIFY],input=source.encode()))
    remap, unique, faces = {}, [], []
    for i in indices:
        if i not in remap:
            remap[i] = len(unique)
            unique.append(vertices[i])
        faces.append(remap[i])
    assert faces and max(faces)<65536
    return (struct.pack('<II',len(unique),len(faces)) +
            b''.join(struct.pack('<12f',*v) for v in unique) +
            struct.pack(f'<{len(faces)}H',*faces)),len(faces)//3


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('models',type=Path, help='Tessera models directory')
    args = parser.parse_args()
    OUT.mkdir(exist_ok=True)
    for kind,name in [*MODELS.items(),('stop',None)]:
        if name:
            folder = args.models/name
            jpg = (folder / f'textures/{name}_diff_1k.jpg').read_bytes()
            if md5(jpg).hexdigest() != DIFFUSE_MD5[kind]:
                raise ValueError(f'Unexpected CC0 diffuse bytes: {name}')
            (OUT/f'{kind}.jpg').write_bytes(jpg)
            print(name,md5(jpg).hexdigest())
            vertices,indices = read_mesh(folder,name)
        else:
            vertices,indices = stop()
        budget = {'bin':(1560,440),'crate':(1240,340),'utility':(1100,270)}
        close,far = budget.get(kind,(None,None))
        near,n = cook(vertices,indices,close)
        distant,d = cook(vertices,indices,far)
        print(kind,n,d, [round(max(x)-min(x),3) for x in list(zip(*vertices))[:3]])
        (OUT/f'{kind}.hprop').write_bytes(b'HPR1'+near+(distant if d<n else b''))


if __name__ == '__main__':
    main()
