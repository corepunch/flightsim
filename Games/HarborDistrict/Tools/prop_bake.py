"""Pack unique chart UVs and pass the two static meshes to the offline texel baker."""
from collections import defaultdict
from math import sqrt
from pathlib import Path
import struct
import subprocess
from PIL import Image, ImageFont
from prop_geometry import SPINE, titles


def sub(a,b):
    return tuple(x-y for x,y in zip(a,b))


def cross(a,b):
    return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])


def dot(a,b):
    return sum(x*y for x,y in zip(a,b))


def check_chart(batch):
    """Catch detached panels, flipped folds and accidental single-face islands."""
    if len(batch)<=2:
        raise ValueError('A single triangle or quad was detached from its surface')
    links = defaultdict(list)
    winding = None
    for i,(triangle,_) in enumerate(batch):
        coords = [tuple(round(x,8) for x in p[13:15]) for p in triangle]
        (x,y),(a,b),(c,d) = coords
        area = (a-x)*(d-y)-(b-y)*(c-x)
        if not area or (winding is not None and winding != (area>0)):
            raise ValueError('Collapsed or folded UV triangle')
        winding = area>0
        for j,point in enumerate(coords):
            links[tuple(sorted((point,coords[j-1])))].append(i)
    neighbors = defaultdict(list)
    for edge in links.values():
        if len(edge)==2:
            i,j = edge
            neighbors[i].append(j)
            neighbors[j].append(i)
    seen,stack = set(),[0]
    while stack:
        i = stack.pop()
        if i not in seen:
            seen.add(i)
            stack.extend(neighbors[i])
    if len(seen)!=len(batch):
        raise ValueError('Disconnected UV chart')


def xatlas(tool, corners, project):
    payload = b''.join(struct.pack('<3fI',*corner) for corner in corners)
    data = struct.pack('<2I',len(payload)//16,project)+payload
    raw = subprocess.check_output([tool.with_name('unwrap-props')],input=data)
    if len(raw)!=8+len(payload)//16*12:
        raise ValueError('Missing atlas corners')
    return (*struct.unpack_from('<2I',raw),struct.iter_unpack('<ffi',raw[8:]))


def charts(tool, vertices, indices, level):
    # Negative IDs mark freeform surfaces. Keep each cushion independent
    # and flatten in metres before combining with exact developable nets.
    free = [vertices[j] for j in indices if vertices[j][12]<0]
    if free:
        _,scale,uvs = xatlas(tool,((*p[:3],-p[12]) for p in free),True)
    # Match physical edges separately for wear,
    # even when shading normals and UVs are discontinuous across the edge.
    edges = defaultdict(list)
    islands = defaultdict(list)
    for i in range(0,len(indices),3):
        triangle = [vertices[j] for j in indices[i:i+3]]
        if triangle[0][12]<0:
            triangle = [(*v[:12],-chart-1,u/scale,vv/scale)
                        for v,(u,vv,chart) in zip(triangle,uvs)]
        p = [v[:3] for v in triangle]
        n = cross(sub(p[1],p[0]),sub(p[2],p[0]))
        length = sqrt(dot(n,n))
        assert length > 1e-10
        n = tuple(k/length for k in n)
        assert dot(n,tuple(sum(col) for col in zip(*(v[3:6] for v in triangle)))) > 0
        chart = triangle[0][12]
        assert all(v[12]==chart for v in triangle)
        wear = [0.]*3
        islands[chart].append((triangle,wear))
        for j in range(3):
            edge = tuple(sorted(tuple(round(c,5) for c in p[k]) for k in ((j+1)%3,(j+2)%3)))
            edges[edge].append((n,p[j],wear,j))
    for edge,link in edges.items():
        if len(link)!=2: continue
        (a,_,wa,i),(b,opposite,wb,j) = link
        angle = 1-dot(a,b)
        if angle>.22 and dot(a,sub(opposite,edge[0])) < -1e-5:
            wa[i] = wb[j] = min(1.,angle*1.6)
    for batch in islands.values():
        check_chart(batch)
        yield level,batch


def type_labels(groups):
    """Rasterize directly at print size. Preserve FreeType spacing and coverage."""
    slots = {p[11] for _,batch in groups for tri,_ in batch for p in tri if p[11]>=SPINE}
    if not slots:
        return struct.pack('<I',0)
    assert slots == set(range(SPINE,SPINE+len(titles)))
    folder = Path('/System/Library/Fonts/Supplemental')
    fonts = [ImageFont.truetype(str(folder/name),size)
             for name in ('Georgia Bold.ttf','Arial Bold.ttf') for size in (11,10,9)]
    result = bytearray(struct.pack('<I',len(titles)))
    for i,title in enumerate(titles):
        offset = 3 if i%4 in (0,3) else 0
        for font in fonts[offset:offset+3]:
            mask = font.getmask(title,mode='L')
            if mask.size[0]<=37 and mask.size[1]<=10:
                break
        else:
            raise ValueError(f'Title too large for the spine: {title}')
        result.extend(struct.pack('<II',*mask.size))
        result.extend(bytes(mask))
    return result


def bake(tool, meshes, name, out):
    groups = [chart for i,mesh in enumerate(meshes) for chart in charts(tool,*mesh,i)]
    def corners():
        for group,(level,batch) in enumerate(groups):
            scale = .32 if level else 1.
            for tri,_ in batch:
                for p in tri:
                    yield round(p[13]*scale,7),round(p[14]*scale,7),0,group
    edge,density,packed = xatlas(tool,corners(),False)
    payloads = [bytearray() for _ in meshes]
    results = [([],[]) for _ in meshes]
    maps = [{} for _ in meshes]
    used = set()
    for level,batch in groups:
        vertices,indices = results[level]
        ids = set()
        for tri,wear in batch:
            for p in tri:
                u,v,chart = next(packed)
                ids.add(chart)
                a,b = u+3,v+3
                if not (3<=a<=edge-3 and 3<=b<=edge-3):
                    raise ValueError('UV outside sheet margin')
                payloads[level].extend(struct.pack('<14f',*p[:12],a,b))
                vertex = (*p[:6],a/edge,b/edge)
                if vertex not in maps[level]:
                    maps[level][vertex] = len(vertices)
                    vertices.append(vertex)
                indices.append(maps[level][vertex])
            payloads[level].extend(struct.pack('<3f',*wear))
        if len(ids)!=1 or ids & used:
            raise ValueError(f'{name}: packing split or merged a chart')
        used.update(ids)
    counts = [len(buf)//struct.calcsize('<45f') for buf in payloads]
    request = struct.pack('<3I',edge,counts[0],counts[1] if len(counts)>1 else 0)
    rgb = subprocess.check_output([tool],input=request+type_labels(groups)+b''.join(payloads))
    atlas = Image.frombytes('RGB',(edge,edge),rgb)
    atlas.save(out/(name+'.jpg'),quality=94,subsampling=0)
    print(f'{name:9} {edge}² {density:3} px/m {len(groups):3} charts',end=' ')
    return results


def compile_baker(folder):
    exe = Path(folder)/'bake-props'
    src = Path(__file__).parent
    flags = ['clang++','-std=c++17','-O3']
    subprocess.run(flags+[src/'bake_props.cpp','-o',exe],check=True)
    subprocess.run(flags+['-DXA_MULTITHREADED=0',src/'unwrap_props.cpp',
                          src/'ThirdParty/xatlas/xatlas.cpp','-o',exe.with_name('unwrap-props')],check=True)
    return exe
