"""Check the packed geometry and sample the shipped JPEG without running a bake."""
from collections import Counter, defaultdict
from pathlib import Path
from statistics import mean
import struct
import sys
from PIL import Image

root = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'Tools'))
from prop_geometry import Mesh, sofa


def levels(path):
    data = path.read_bytes()
    if data[:4]!=b'HPR3':
        raise ValueError(f'Bad prop header in {path}')
    offset = 4
    while offset<len(data):
        nv,ni = struct.unpack_from('<II',data,offset)
        offset += 8
        vertices = list(struct.iter_unpack('<8f',data[offset:offset+32*nv]))
        offset += nv*32
        indices = struct.unpack_from(f'<{ni}H',data,offset)
        offset += ni*2
        yield [tuple(vertices[j] for j in indices[i:i+3]) for i in range(0,ni,3)]


def check_islands(triangles):
    # Match UV edges even where the shading normals split the vertex.
    edges = defaultdict(list)
    for i,tri in enumerate(triangles):
        for j,v in enumerate(tri):
            edges[tuple(sorted((v[6:],tri[j-1][6:])))].append(i)
    neighbors = [set() for _ in triangles]
    for faces in edges.values():
        for i in faces:
            neighbors[i].update(faces)
    seen = set()
    count = 0
    for i in range(len(triangles)):
        if i in seen: continue
        pending = [i]
        start = len(seen)
        while pending:
            face = pending.pop()
            if face in seen: continue
            seen.add(face)
            pending.extend(neighbors[face])
        if len(seen)-start<=2:
            raise ValueError('One triangle or quad occupies a UV island')
        count += 1
    return count


def check_shelf(triangles,atlas):
    # The upper centre bay is empty at both detail levels. Compare strips
    # across that same oak board so a darker wood stain cannot pass as AO.
    top = [tri for tri in triangles if all(abs(v[1]-1.7995)<.0001 and v[4]>.99 for v in tri)]
    def area(x,z,b,c):
        return (b[0]-x)*(c[2]-z)-(b[2]-z)*(c[0]-x)
    def sample(x,z):
        for a,b,c in top:
            det = area(a[0],a[2],b,c)
            weights = (area(x,z,b,c)/det,area(x,z,c,a)/det,area(x,z,a,b)/det)
            if min(weights)>=-1e-6:
                uv = tuple(int(sum(f*v[k] for f,v in zip(weights,(a,b,c)))*atlas.width) for k in (6,7))
                return atlas.getpixel(uv)
        raise ValueError('Missing upper shelf surface')
    rear,front = [mean(sample(i*.03,z) for i in range(-12,13) for z in depths)
                  for depths in [(-.185,-.15),(.205,.24)]]
    print(f'Upper shelf luma at back {rear:.1f}, front {front:.1f}')
    if rear>.85*front or front==0:
        raise ValueError('Shelf has lost its depth gradient')


def check_sofa(triangles,far):
    source = Mesh(far)
    sofa(source)
    def corners(items):
        return Counter(struct.pack('<6f',*p[:6]) for p in items)
    if corners(p for tri in triangles for p in tri)!=corners(source.vertices[j] for j in source.faces):
        raise ValueError('Sofa does not match the procedural model')


props = root/'Data/StreetProps'
count = 0
paths = sorted(props.glob('*.hprop'))
if not {'sofa','cabinet'} <= {p.stem for p in paths}:
    raise ValueError('Missing cooked furniture')
for path in paths:
    meshes = list(levels(path))
    if path.stem in ('cabinet','sofa') and len(meshes)!=2:
        raise ValueError(f'Missing detail level for {path}')
    for i,triangles in enumerate(meshes):
        count += check_islands(triangles)
        if path.stem=='sofa':
            check_sofa(triangles,bool(i))
        if path.stem=='cabinet':
            check_shelf(triangles,Image.open(path.with_suffix('.jpg')).convert('L'))
print(f'Checked {count} connected UV islands.')
