"""Cook the Scener foliage prefabs into shared near and far HPR5 meshes."""
import argparse
import os
from math import ceil, cos, hypot, isfinite, sin, sqrt
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET

from PIL import Image

from prop_geometry import cross, dot, objects, PREFABS, sub
from pack_street_props import cook

OUT = Path(__file__).resolve().parents[1] / 'Data/Foliage'
BUDGET = {'tree':(120,48),'palm':(130,82),'bush':(24,10)}
# Same alpha test as the fragment modifier in BlockPlantRenderer.
LEAF_ALPHA = ceil(.435*255)


def check_normals(source, species, faces):
    corners = [corner for face in faces for corner in face]
    center = tuple((min(axis)+max(axis))/2 for axis in zip(*(p for p,_,_ in corners)))
    for p,n,_ in corners:
        if abs(hypot(*n)-1) > 0.0001:
            raise ValueError(f'{source}: expected unit leaf normals')
        if species != 'palm' and dot(sub(p,center),n) <= 0:
            raise ValueError(f'{source}: leaf normal points into the crown')


def sky_samples(count):
    # Equal solid angle across the upper hemisphere.
    for i in range(count):
        y = (i+.5)/count
        r = sqrt(1-y*y)
        yield (r*cos(i*2.39996323), y, r*sin(i*2.39996323))


class Crown:
    """Bake skylight through the near mesh's leaf cutouts for both levels."""
    rays = tuple(sky_samples(64))

    def __init__(self, faces, tile, atlas):
        self.tile = tile
        self.alpha = atlas.load()
        self.width, self.height = atlas.size
        self.planes = []
        for _, corners in self.cards(faces):
            origin = corners[0,0]
            x,y = sub(corners[1,0],origin),sub(corners[0,1],origin)
            normal = cross(x,y)
            area2 = dot(normal,normal)
            if area2 < 1e-12:
                raise ValueError('Degenerate leaf card')
            u = tuple(a/area2 for a in cross(y,normal))
            v = tuple(a/area2 for a in cross(normal,x))
            # Project every sky direction into this card's UV basis once.
            slopes = []
            for i,ray in enumerate(self.rays):
                d = dot(ray,normal)
                if abs(d)>1e-8:
                    slopes.append((i,d,dot(ray,u)/d,dot(ray,v)/d))
            self.planes.append((origin,normal,u,v,slopes))

    @staticmethod
    def cards(faces):
        for i in range(0,len(faces),2):
            corners = {uv:p for face in faces[i:i+2] for p,_,uv in face}
            if set(corners) != {(0,0),(1,0),(1,1),(0,1)}:
                raise ValueError('Expected paired triangles with a full card UV')
            yield tuple(sum(axis)/4 for axis in zip(*corners.values())), corners

    def uv(self, u, v):
        return (self.tile%2)*.5 + .014 + u*.472, (self.tile//2)*.5 + .014 + (1-v)*.472

    def visibility(self, point):
        blocked = set()
        for origin,normal,u,v,slopes in self.planes:
            offset = sub(point,origin)
            h = -dot(offset,normal)
            if abs(h)<1e-5:
                continue
            x,y = dot(offset,u),dot(offset,v)
            for i,d,dx,dy in slopes:
                if h*d<=0 or i in blocked:
                    continue
                a,b = x+h*dx,y+h*dy
                if 0<=a<=1 and 0<=b<=1:
                    s,t = self.uv(a,b)
                    if self.alpha[int(s*self.width),int(t*self.height)] >= LEAF_ALPHA:
                        blocked.add(i)
        sky = 1-len(blocked)/len(self.rays)
        return .14+.86*sky**2

    def shades(self, faces):
        # The corners themselves are transparent. Sample inside the spray
        # and extend its lighting gradient over the unused border.
        result = {}
        for center,corners in self.cards(faces):
            for uv,p in corners.items():
                sample = tuple(.52*a+.48*b for a,b in zip(p,center))
                result[p,uv] = self.visibility(sample)
        return result


def export(scener, work, species, variant, detail):
    source = PREFABS / 'foliage' / f'{species}{variant}.blk'
    prefab = ET.parse(source)
    for include in prefab.iter('include'):
        include.set('src', os.path.relpath(source.parent/include.attrib['src'], work.resolve()))
    for element in prefab.getroot():
        if 'detail' in element.attrib:
            element.set('detail', detail)
    path = work / source.name
    prefab.write(path)
    obj = path.with_suffix('.obj')
    subprocess.run([scener, '--check', path, '--strict'], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([scener, '--export', obj, path], check=True)
    sections = {name: faces for name, _, faces in objects(obj)}
    if set(sections) != ({'leaves'} if species == 'bush' else {'wood','leaves'}):
        raise ValueError(f'{source}: unexpected sections {list(sections)}')
    check_normals(source,species,sections['leaves'])
    return sections


def pack(sections, species, detail, crown):
    shades = crown.shades(sections['leaves']) if crown else {}
    vertices, indices = {}, []
    for name, faces in sections.items():
        slot = int(name == 'leaves')
        for face in faces:
            for p,n,(u,v) in face:
                if not all(map(isfinite, (*p,*n,u,v))):
                    raise ValueError(f'{species}: nonfinite vertex')
                if slot:
                    if not (0 <= u <= 1 and 0 <= v <= 1):
                        raise ValueError(f'{species}: leaf UV outside the card')
                    if crown:
                        visibility = shades[p,(u,v)]
                        u,v = crown.uv(u,v)
                    else:
                        visibility = .65 + .35*v
                        v = 1-v
                else:
                    visibility = .52 + .48*min(1,max(0,p[1])/.85)
                    if crown:
                        visibility *= crown.visibility(p)
                key = ((*p,*n,u,v,slot),round(255*visibility))
                indices.append(vertices.setdefault(key,len(vertices)))
    count = len(indices)//3
    if not 0 < count <= BUDGET[species][detail == 'far']:
        raise ValueError(f'{species}: {detail} has {count} triangles')
    if crown:
        # Exposed and buried leaves at equal height must light differently.
        levels = {}
        for vertex,shade in vertices:
            if vertex[8] == 1:
                levels.setdefault(round(vertex[1],4),[]).append(shade)
        if max(max(row)-min(row) for row in levels.values()) < 32:
            raise ValueError(f'{species}: {detail} missing interior occlusion')
    return count, cook(list(vertices),indices)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--scener',default='scener')
    parser.add_argument('--check',action='store_true',help='compare without updating cooked data')
    args = parser.parse_args()
    outputs = {}
    atlas = Image.open(OUT/'street-foliage.png').getchannel('A')
    with TemporaryDirectory() as work:
        for species in BUDGET:
            for variant in range(3):
                meshes = {tier:export(args.scener,Path(work),species,variant,tier) for tier in ('near','far')}
                tile = 3 if species == 'bush' else variant
                crown = None if species == 'palm' else Crown(meshes['near']['leaves'],tile,atlas)
                tiers = [pack(mesh,species,tier,crown) for tier,mesh in meshes.items()]
                path = OUT / f'{species}{variant}.hprop'
                if tiers[1][0] >= tiers[0][0]:
                    raise ValueError(f'{path}: distant mesh is not cheaper')
                outputs[path] = b'HPR5'+b''.join(data for _,data in tiers)
                print(path.name,*(count for count,_ in tiers))
    for path,data in outputs.items():
        if args.check:
            if path.read_bytes() != data:
                raise ValueError(f'{path}: stale cooked mesh')
        else:
            path.write_bytes(data)


if __name__ == '__main__':
    main()
