"""Convert unmerged Scener parts into Harbor finish and UV charts, in metres."""
from collections import defaultdict
from math import dist, sqrt
from pathlib import Path
import subprocess

WOOD, LEATHER, METAL, SATIN, VELVET, CLOTH, PAPER, LABEL = range(8)


PREFABS = Path(__file__).resolve().parents[1] / 'scener' / 'prefabs'
FURNITURE = ('sofa','armchair','loungeSofa','loungeChair','clubSofa','clubChair',
             'bench','pierBench','transitBench','lounger','loungerRaised','picnicTable','table','ovalTable','tulipTable','sledTable',
             'cabinet','desk','counter','booth')
LAMPS = ('lamp','lampEnclosed','lampFlat','lampCobra','lampBox','lampColonial',
         'lampAcorn','lampVertical','lampModern','lampFlood')
STREET = ('bin','pierBin','lifeRing','hydrant','phone','utility','crate','meter','news','stop') + LAMPS
SLOTS = {
    WOOD: 'oak walnut ebony',
    LEATHER: 'oxblood',
    METAL: 'steel iron enamel red blue glass coating post teal dark gold',
    SATIN: 'cream brass black slat print ink silver ivory',
    VELVET: 'velvet jacquard',
}
MATERIAL = {name:slot for slot,names in SLOTS.items() for name in names.split()}


def unit(v):
    scale = sqrt(sum(t*t for t in v))
    return tuple(t/scale for t in v)


def cumulative(points):
    lengths = [0.]
    for a,b in zip(points,points[1:]):
        lengths.append(lengths[-1]+dist(a,b))
    return lengths


def dot(a,b):
    return sum(x*y for x,y in zip(a,b))


def sub(a,b):
    return tuple(x-y for x,y in zip(a,b))


def cross(a,b):
    return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])


def objects(path):
    """Read Scener's unmerged, Y-up OBJ. Indices are global across objects."""
    colors = {}
    for line in path.with_suffix('.mtl').read_text().splitlines():
        if line.startswith('newmtl '): material = line.split()[1]
        if line.startswith('Kd '): colors[material] = tuple(float(x)**2.2 for x in line.split()[1:])
    positions, normals, coords = [], [], []
    data = {'v':positions, 'vn':normals, 'vt':coords}
    faces = []
    for line in path.read_text().splitlines():
        if not line.strip(): continue
        tag, *args = line.split()
        if tag in data:
            data[tag].append(tuple(map(float,args)))
        elif tag == 'o':
            if faces:
                yield name, color, faces
            name, faces = args[0], []
            base = len(positions)
        elif tag == 'usemtl':
            color = colors[args[0]]
        elif tag == 'f':
            tri = []
            for item in args:
                p,t,n = (int(k)-1 for k in item.split('/'))
                # Freeform cushions store their cloth seam in the ordered
                # rings of the editable mesh, independent of atlas UVs.
                uv = coords[t]
                if name.startswith('velvet_cushion'):
                    rings = {49:(12,(-.16,-.077,0,.055,.29)),25:(8,(-.16,-.045,.04,.29))}
                    width,offsets = rings[len(positions)-base]
                    uv = (int(name.removeprefix('velvet_cushion')),offsets[(p-base)//width])
                tri.append((positions[p],normals[n],uv))
            if len(tri)!=3:
                raise ValueError('Expected triangulated Scener export')
            faces.append(tri)
    if faces:
        yield name, color, faces


def islands(faces):
    # Hard normals split vertices. A fold survives only if both endpoints
    # match in position AND texture space, including across duplicated normals.
    links = defaultdict(list)
    for i,tri in enumerate(faces):
        corners = [(p,uv) for p,_,uv in tri]
        for j,c in enumerate(corners):
            links[tuple(sorted((corners[j-1],c)))].append(i)
    adjacent = defaultdict(list)
    for pair in links.values():
        if len(pair)==2:
            a,b = pair
            adjacent[a].append(b)
            adjacent[b].append(a)
    seen = set()
    for start in range(len(faces)):
        if start in seen:
            continue
        stack, group = [start], []
        while stack:
            i = stack.pop()
            if i not in seen:
                seen.add(i)
                group.append(faces[i])
                stack.extend(adjacent[i])
        yield group


def planar_sheet(faces):
    """Explicit open sheet: project each oriented planar side in metres.

    This is not permission for accidental isolated solid faces. These
    parts are intentionally two-sided ribbons (net cords, canvas, signs).
    Keep the opposite sides as distinct charts, with coherent winding.
    """
    origin=faces[0][0][0]
    normal=unit(cross(sub(faces[0][1][0],origin),sub(faces[0][2][0],origin)))
    points=[p for tri in faces for p,_,_ in tri]
    if max(abs(dot(sub(p,origin),normal)) for p in points)>.0001:
        raise ValueError('Sheet role must be planar')
    # Align a long narrow ribbon to its physical long world direction.
    axes=[(1,0,0),(0,1,0),(0,0,1)]
    axis=max(axes,key=lambda a:(max(dot(p,a) for p in points)-min(dot(p,a) for p in points))*(1-abs(dot(normal,a))))
    u=unit(sub(axis,tuple(dot(normal,axis)*v for v in normal)))
    sides=defaultdict(list)
    for tri in faces:
        n=unit(cross(sub(tri[1][0],tri[0][0]),sub(tri[2][0],tri[0][0])))
        sign=1 if dot(normal,n)>0 else -1
        if abs(dot(normal,n))<.999:
            raise ValueError('Sheet cannot have folded faces')
        sides[sign].append(tri)
    for sign,triangles in sides.items():
        v=cross(tuple(sign*n for n in normal),u)
        projected=[[(p,n,(dot(sub(p,origin),u),dot(sub(p,origin),v))) for p,n,_ in tri] for tri in triangles]
        # Scener may export an array of disconnected ribbons as one object.
        # Their physical seams do not become false connectivity in UV space.
        yield from islands(projected)


def faceted_panels(faces):
    """Explicit faceted solids such as a tapered wood gable: planar metric
    UVs per connected face, rather than a collapsed arbitrary mesh UV."""
    planes=defaultdict(list)
    for tri in faces:
        a,b,c=(v[0] for v in tri)
        n=unit(cross(sub(b,a),sub(c,a)))
        plane=tuple(round(v,5) for v in (*n,dot(a,n)))
        planes[plane].append(tri)
    for plane in planes.values():
        for side in planar_sheet(plane):
            yield from islands(side)


def turned(faces, *, smooth_profile=False, metric_bands=False):
    """Measure Scener lathe rings. Keep sloped strips continuous and poles planar."""
    rings = defaultdict(dict)
    seam = {}
    for tri in faces:
        if len({uv[1] for _,_,uv in tri})==1:
            continue  # Lathe cap centres also use the seam's (0,v).
        for p,n,(u,v) in tri:
            rings[v][u] = p
            if u==0: seam[v] = p,n
    rows = sorted(rings)
    lengths = dict(zip(rows,cumulative([rings[v][0.] for v in rows])))
    arcs = {}
    for v,row in rings.items():
        arc = cumulative([row[u] for u in sorted(row)])
        arcs[v] = dict(zip(sorted(row),arc))
    bands = defaultdict(list)
    for tri in faces:
        p = [c[0] for c in tri]
        normal = cross(sub(p[1],p[0]),sub(p[2],p[0]))
        if dot(normal,normal)<1e-18:
            continue  # Scener repeats the apex for every meridian.
        lo,hi = min(uv[1] for _,_,uv in tri),max(uv[1] for _,_,uv in tri)
        bands[lo,hi].append((tri,unit(normal)))
    strip = []
    for (lo,hi),band in sorted(bands.items()):
        r,s = arcs[lo][1.],arcs[hi][1.]
        if lo==hi or min(r,s)<1e-6:
            # Cap or pole. Project onto its ring plane, including elliptical rims.
            rim = rings[lo if r>=s else hi]
            a,b,c = [rim[u] for u in sorted(rim)[:3]]
            x = unit(sub(b,a))
            y = unit(cross(cross(x,sub(c,a)),x))
            yield [[(p,n,(dot(sub(p,a),x),dot(sub(p,a),y))) for p,_,_ in tri] for tri,n in band]
            continue
        if metric_bands:
            # Tapered flexible surfaces use their measured ring widths,
            # not the constant width of the first band in a strip. Keep
            # the meridian seam centred and successive ring edges shared.
            if strip:
                yield strip
                strip = []
            yield [[(*(seam[v] if u==1 else (p,n)),(arcs[v][u]-.5*arcs[v][1.],lengths[v]))
                    for p,n,(u,v) in tri] for tri,_ in band]
            continue
        if not strip or min(r,s)<span*.62 or max(r,s)>span*1.6:
            if strip: yield strip
            span = (r+s)/2
            arc = {u:(arcs[lo][u]+arcs[hi][u])/2 for u in arcs[lo]}
            strip = []
        if smooth_profile:
            # Scener's lathe already averages the adjacent profile tangents.
            # Keep those normals across UV charts. Weld the 2π column to
            # the first for AO, while retaining separate texture coordinates.
            for tri,_ in band:
                strip.append([(*(seam[v] if u==1 else (p,n)),(arc[u],lengths[v]))
                              for p,n,(u,v) in tri])
            continue
        # Machined profiles retain their hard shoulders.
        normals = defaultdict(set)
        for tri,n in band:
            for _,_,(u,v) in tri:
                normals[u%1].add(tuple(round(t,4) for t in n))
        smooth = {k:unit(tuple(map(sum,zip(*values)))) for k,values in normals.items()}
        for tri,_ in band:
            strip.append([(p,smooth[u%1],(arc[u],lengths[v])) for p,_,(u,v) in tri])
    if strip: yield strip


def jacket(faces, title, tint):
    """Use the box's long U axis to orient print, also on stacked books."""
    spine = [(p,uv) for tri in faces for p,n,uv in tri if n[2]>.99]
    low,high = [f(uv[0] for p,uv in spine) for f in (min,max)]
    def mid(u):
        ends = {p for p,uv in spine if uv[0]==u}
        return tuple(sum(axis)/len(ends) for axis in zip(*ends))
    up = unit(sub(mid(high),mid(low)))
    across = (up[1],-up[0],0)
    points = {p for tri in faces for p,_,_ in tri}
    center = tuple(sum(axis)/len(points) for axis in zip(*points))
    # Exported positions are rounded after rotation. The original metric
    # box UVs retain the same dimensions for every copy of a binding.
    def height(uvs):
        return max(uvs)-min(uvs)
    length = high-low
    width = height([uv[1] for _,uv in spine])
    board = height([uv[1] for tri in faces for _,n,uv in tri if dot(n,across)>.99])
    edge = 2*board+width
    for tri in faces:
        for p,n,_ in tri:
            d = sub(p,center)
            x,y,z = int(dot(d,across)>0),int(dot(d,up)>0),int(d[2]<0)
            if n[2]>.99:
                slot,uv,ink = LABEL+title,(board+x*width,y*length),(x,y)
            elif n[2]<-.99:
                slot,uv,ink = PAPER,(edge+(1-x)*width,y*length),(x,y)
            elif abs(dot(n,up))>.99:
                slot,uv,ink = PAPER,(board+width+z*board,y*length+(2*y-1)*(1-x)*width),(x,1-z)
            else:
                slot,uv,ink = CLOTH,(board+x*width+(2*x-1)*z*board,y*length),(z,y)
            yield p,n,ink,tint,slot,uv


def wood_grain(name,faces):
    pts = [p for tri in faces for p,_,_ in tri]
    center = tuple((min(a)+max(a))/2 for a in zip(*pts))
    if name=='oak_back':
        _,s,c = max((n for tri in faces for _,n,_ in tri),key=lambda n:n[2])
        return lambda p: (p[0],dot(sub(p,center),(0,c+.4*s,-s+.4*c)))
    a,b,c = sorted(range(3),key=lambda k:max(p[k] for p in pts)-center[k],reverse=True)
    return lambda p: (p[a]-center[a],p[b]-center[b]+.4*(p[c]-center[c]))


def build(scener,work,kind,far):
    source = PREFABS/('furniture' if kind in FURNITURE else 'street')/(kind+('-far' if far else '')+'.blk')
    obj = work/(source.stem+'.obj')
    subprocess.run([scener,'--export',obj,source],check=True)
    vertices,parts,labels = [],{},{}
    for name,color,faces in objects(obj):
        material,role = name.split('_',1)
        if material=='book':
            chart = len(parts)+1
            parts[chart] = (name,0)
            label = labels.setdefault(('book',role),len(labels))
            for p,n,ink,tint,slot,uv in jacket(faces,label,color):
                vertices.append((*p,*n,*ink,*tint,slot,chart,*uv))
            continue
        slot = MATERIAL[material]
        design,_,text = role.partition('_')
        if design in ('news','stop','phone','dial'):
            # Printed panels are upright boxes in prefab space. Keep the
            # artwork frame independent of the atlas packing orientation.
            label = labels.setdefault((design,text),len(labels))
            xs,ys,_ = zip(*(p for tri in faces for p,_,_ in tri))
            left,bottom = min(xs),min(ys)
            width,height = max(xs)-left,max(ys)-bottom
        else:
            label = None
        free = role.startswith('cushion') or role=='elbow'
        sheet = role.startswith('sheet') or role.startswith('faceted')
        if role.startswith('faceted'):
            groups = faceted_panels(faces)
        elif sheet:
            groups = planar_sheet(faces)
        elif free:
            groups = [faces]
        elif role.startswith('turned'):
            groups = turned(faces,smooth_profile=role.startswith('turnedSmooth'),
                            metric_bands=role.startswith('turnedSmoothMetric'))
        else:
            groups = islands(faces)
        grain = wood_grain(name,faces) if slot==WOOD else None
        for index,group in enumerate(groups):
            chart = (len(parts)+1)*(-1 if free else 1)
            parts[chart] = (name,index)
            if not free and not sheet and len(group)<3:
                raise ValueError(f'{name}: detached UV face. Use Scener with primitive UV support.')
            for tri in group:
                for p,n,uv in tri:
                    ink = grain(p) if grain else (-1,0)
                    finish = slot
                    if label is not None and (n[2]>.99 or (design=='stop' and n[2]<-.99)):
                        x,y = (p[0]-left)/width,(p[1]-bottom)/height
                        ink = (x if n[2]>0 else 1-x,y)
                        finish = LABEL+label
                    if role.startswith('cushion'):
                        ink,uv = uv,(0,0)
                    if role.startswith('turned'):
                        # OBJ rounds world positions. Snap measured ring lengths
                        # to a tenth of a millimetre before matching copies.
                        uv = tuple(round(t,4) for t in uv)
                    vertices.append((*p,*n,*ink,*color,finish,chart,*uv))
    if not vertices:
        raise ValueError(f'No renderable objects in {source}')
    return vertices,parts,list(labels)
