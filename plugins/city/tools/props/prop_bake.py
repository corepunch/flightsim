"""Build shared repeating surfaces, packed print and per-vertex visibility for the kit."""
from collections import defaultdict
from math import ceil, cos, dist, sin, sqrt, tau
from pathlib import Path
import struct
import subprocess
from PIL import Image, ImageFont
from prop_geometry import LEATHER, VELVET, LABEL, cross, dot, sub


def check_chart(batch, *, sheet=False):
    """Catch detached panels, flipped folds and accidental single-face islands."""
    if len(batch)<=2 and not sheet:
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


def charts(tool, vertices, parts, level):
    # Negative IDs mark freeform surfaces. Keep each cushion independent
    # and flatten in metres before combining with exact developable nets.
    free = [v for v in vertices if v[12]<0]
    if free:
        _,scale,uvs = xatlas(tool,((*p[:3],-p[12]) for p in free),True)
    # Match physical edges separately for wear,
    # even when shading normals and UVs are discontinuous across the edge.
    edges = defaultdict(list)
    islands = defaultdict(list)
    projected = {}
    for i in range(0,len(vertices),3):
        triangle = vertices[i:i+3]
        if triangle[0][12]<0:
            part = parts[triangle[0][12]]
            triangle = [(*v[:12],-chart-1,u/scale,vv/scale)
                        for v,(u,vv,chart) in zip(triangle,uvs)]
            projected[triangle[0][12]] = part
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
    for chart,batch in islands.items():
        part=parts[chart] if chart>0 else projected[chart]
        sheet=part[0].partition('_')[2].startswith(('sheet','faceted'))
        check_chart(batch,sheet=sheet)
        if part[0].endswith('_turnedStaves'):
            # Only the outward strips of the turned shell are boarded.
            # Leave the floor, lip and inside on the original smooth finish.
            wall,plain = [],[]
            for tri,wear in batch:
                x,_,z,nx,_,nz = tri[0][:6]
                (wall if x*nx+z*nz>0 else plain).append((tri,wear))
            if plain:
                yield level,part,plain
            if wall:
                yield level,(part[0].split('_')[0]+'Slats_wall',part[1]),wall
        else:
            yield level,part,batch


def type_labels(groups,titles,maps,size):
    """Rasterize directly at print size. Preserve FreeType spacing and coverage."""
    slots = {p[11] for _,_,batch in groups for tri,_ in batch for p in tri if p[11]>=LABEL}
    if not slots:
        return struct.pack('<I',0)
    assert slots == set(range(LABEL,LABEL+len(titles)))
    def pixel(uv):
        return tuple(x*n for x,n in zip(uv,size))
    extents = {}
    for (_,_,batch),coords in zip(groups,maps):
        for tri,_ in batch:
            if tri[0][11]<LABEL: continue
            for j,a in enumerate(tri):
                b = tri[j-1]
                for axis in (0,1):
                    if a[6+axis]!=b[6+axis] and a[7-axis]==b[7-axis]:
                        extents[a[11],axis] = dist(pixel(coords[a[13:]]),pixel(coords[b[13:]]))
    folder = Path('/System/Library/Fonts/Supplemental')
    fonts = [[ImageFont.truetype(str(folder/name),px) for px in range(11,4,-1)]
             for name in ('Georgia Bold.ttf','Arial Bold.ttf')]
    result = bytearray(struct.pack('<I',len(titles)))
    # Keep in sync with Label::Design in bake_props.cpp. Fractional
    # bounds reserve the surrounding illustration at the same texel scale.
    layouts = {'book':(0,.52,.75),'news':(1,.9,.22),'stop':(2,.52,.2),
               'phone':(3,.8,.82),'dial':(4,0,0)}
    for i,(design,title) in enumerate(titles):
        kind,w,h = layouts[design]
        result.extend(struct.pack('<I',kind))
        axis = int(design=='book')
        fontset = 0 if design=='news' or (design=='book' and i%4 in (1,2)) else 1
        for font in fonts[fontset]:
            mask = font.getmask(title,mode='L')
            if title and mask.size[0]<=w*extents[LABEL+i,axis] and mask.size[1]<=h*extents[LABEL+i,1-axis]:
                break
        else:
            if title and design!='book':
                raise ValueError(f'{title} no longer fits the printed panel')
            result.extend(struct.pack('<II',0,0))
            continue
        result.extend(struct.pack('<II',*mask.size))
        result.extend(bytes(mask))
    return result


def compile_visibility(folder):
    exe = Path(folder)/'bake-props'
    src = Path(__file__).parent
    flags = ['clang++','-std=c++17','-O3']
    subprocess.run(flags+[src/'bake_props.cpp','-o',exe],check=True)
    return exe


def compile_baker(folder):
    exe = compile_visibility(folder)
    src = Path(__file__).parent
    flags = ['clang++','-std=c++17','-O3']
    subprocess.run(flags+['-DXA_MULTITHREADED=0',src/'unwrap_props.cpp',
                          src.parent/'third-party/xatlas/xatlas.cpp','-o',exe.with_name('unwrap-props')],check=True)
    return exe


# Stable HPR5 material slots, in the same order as StreetPropRenderer.
MATERIALS = ('wood1','wood2','wood_dark','fabric','leather','iron','steel','black',
             'brass','post','cream','enamel','gold','red','blue','coating','glass','books','signs','jacquard',
             'enamelSlats','walnutSlats')
DENSITY = 160
SMALL = {'black','brass','cream','glass','post','enamelSlats','walnutSlats'}


def tile_size(material):
    if material=='fabric': return 256
    return 64 if material in SMALL else 128


def surface(part,batch):
    if part[0].startswith('book_'): return 'books'
    if any(tri[0][11]>=LABEL for tri,_ in batch): return 'signs'
    slot = batch[0][0][0][11]
    if slot==VELVET: return 'jacquard' if part[0].startswith('jacquard_') else 'fabric'
    if slot==LEATHER: return 'leather'
    finish = part[0].split('_')[0]
    return {'oak':'wood2','walnut':'wood1','ebony':'wood_dark','slat':'enamel',
            'dark':'black','silver':'steel'}.get(finish,finish)


def tile_vertices(batch,material,part):
    # Rotate the whole net so the longest board direction follows U.
    # Preserve hinges across hard edges and mirror neither text nor grain.
    turn = False
    du,dv = 0.,0.
    if material in ('enamelSlats','walnutSlats'):
        # Four boards per repeat. Lock the seam at each corner across the
        # taper and both LODs, even when the lathe measures a different arc.
        perimeter = max(p[13] for tri,_ in batch for p in tri)
        scale = DENSITY/tile_size(material)
        return [tuple((*p[:6],4*p[13]/perimeter,p[1]*scale) for p in tri) for tri,_ in batch]
    if material.startswith('wood'):
        a,b = max(((v,tri[i-1]) for tri,_ in batch for i,v in enumerate(tri)),
                  key=lambda pair:abs(pair[0][6]-pair[1][6])/max(dist(pair[0][:3],pair[1][:3]),1e-8))
        # Shift the entire net by its physical course and depth. Stacked
        # boards vary, while doors in one row keep identical UVs.
        def center(axis):
            values = [p[axis] for tri,_ in batch for p in tri]
            return (min(values)+max(values))*.5
        y,z = center(1),center(2)
        du,dv = (y*2.7+z*1.6)%1, (z*3.1-y*1.9)%1
        turn = abs(a[14]-b[14])>abs(a[13]-b[13])
    scale = DENSITY/tile_size(material)
    def vertex(p):
        u,v = p[13:]
        if turn: u,v = v,-u
        return (*p[:6],u*scale+du,v*scale+dv)
    return [tuple(map(vertex,tri)) for tri,_ in batch]


def compact_sheet(packed,edge):
    """Try narrower sheets without changing xatlas density or cutting a chart."""
    width,height = [256 if max(axis)+6<=256 else edge for axis in zip(*(p[:2] for p in packed))]
    points = defaultdict(list)
    for x,y,i in packed:
        points[i].append((x,y))
    bounds = {}
    for i,coords in points.items():
        xs,ys = zip(*coords)
        bounds[i] = min(xs),min(ys),ceil(max(xs)-min(xs))+6,ceil(max(ys)-min(ys))+6

    def layout(w,h):
        # Keep maximal empty rectangles. Reserving the entire bounding
        # box is conservative for irregular charts, including elbows.
        free = [(0,0,w,h)]
        placed = {}
        for i in sorted(bounds,key=lambda i:max(bounds[i][2:]),reverse=True):
            left,top,a,b = bounds[i]
            options = []
            for x,y,r,s in free:
                for u,v,turn in ((a,b,False),(b,a,True)):
                    if x+u<=r and y+v<=s:
                        dx,dy = r-x-u,s-y-v
                        options.append((min(dx,dy),max(dx,dy),x,y,x+u,y+v,turn))
            if not options: return None
            _,_,x,y,r,s,turn = min(options)
            placed[i] = x,y,turn
            next_free = set()
            for l,t,m,n in free:
                if x>=m or y>=n or r<=l or s<=t:
                    next_free.add((l,t,m,n))
                    continue
                if l<x: next_free.add((l,t,x,n))
                if r<m: next_free.add((r,t,m,n))
                if t<y: next_free.add((l,t,m,y))
                if s<n: next_free.add((l,s,m,n))
            def contains(outer,inner):
                a,b,c,d = outer
                l,t,m,n = inner
                return a<=l and b<=t and c>=m and d>=n
            free = [rect for rect in next_free
                    if not any(other!=rect and contains(other,rect) for other in next_free)]
        def move(u,v,i):
            left,top,a,b = bounds[i]
            x,y,turn = placed[i]
            u,v = u-left,v-top
            if turn: u,v = b-6-v,u
            return x+u,y+v,i
        return [move(*p) for p in packed]

    area = sum(a*b for _,_,a,b in bounds.values())
    for w,h in ((128,128),(256,128),(256,256),(512,256)):
        if area<=w*h<width*height:
            result = layout(w,h)
            if result: return w,h,result
    return width,height,packed


def pack(tool,groups):
    owners,unique,aliases = {},[],[]
    for level,part,batch in groups:
        key = (part,tuple(sorted(tuple(sorted(v[6:12]+v[13:] for v in tri))
                                 for tri,_ in batch)))
        if key not in owners:
            owners[key] = len(unique)
            unique.append((level,part,batch))
        aliases.append(owners[key])
    def corners():
        for group,(_,_,batch) in enumerate(unique):
            for tri,_ in batch:
                for p in tri:
                    yield *p[13:],0,group
    extent,density,packed = xatlas(tool,corners(),False)
    if density!=DENSITY:
        raise ValueError('Packed lettering and tiled surfaces must use the same density')
    width,height,packed = compact_sheet(list(packed),256 if extent<=256 else 512)
    if max(width,height)>256:
        raise ValueError(f'Print exceeds its 256 sheet budget ({extent})')
    packed = iter(packed)
    payload = bytearray()
    maps = []
    used = set()
    for _,part,batch in unique:
        ids = set()
        coords = {}
        for tri,wear in batch:
            for p in tri:
                u,v,chart = next(packed)
                ids.add(chart)
                a,b = u+3,v+3
                if not (3<=a<=width-3 and 3<=b<=height-3):
                    raise ValueError('UV outside sheet margin')
                payload.extend(struct.pack('<14f',*p[:12],a,b))
                coords[p[13:]] = (a/width,b/height)
            payload.extend(struct.pack('<3f',*wear))
        if len(ids)!=1 or ids & used:
            raise ValueError(f'{part}: packing split or merged a chart')
        used.update(ids)
        maps.append(coords)
    return (width,height),density,payload,[maps[i] for i in aliases],len(unique)


def boundary(faces):
    """Preserve the winding and UVs of the outer edges of a planar cap."""
    rim = {}
    for tri in faces:
        for j,b in enumerate(tri):
            a = tri[j-1]
            if (b,a) in rim: del rim[b,a]
            else: rim[a,b] = None
    return rim


def slat_samples(triangles,axis):
    """Trace the middle of long slot walls without splitting their rim edges."""
    sides = defaultdict(list)
    for tri in triangles:
        n = tri[0][3:6]
        # Both dimensions of the slat section rotate around X. Choose the
        # closest section axis, excluding rounded ends with a spanwise normal.
        if abs(n[0])<1e-5 and abs(n[axis])>abs(n[3-axis]):
            sides[n].append(tri)
        else:
            yield tri
    for faces in sides.values():
        # A long convex face can have chamfered ends. Keep the original
        # oriented boundary and join it to two probes on the centre line.
        rim = boundary(faces)
        # These boards run along X. Interpolate both UVs and position
        # along each rail before averaging across the thickness.
        rails = [sorted((a,b),key=lambda p:p[0]) for a,b in rim if a[0]*b[0]<0]
        if len(rails)!=2:
            raise ValueError('Expected two long edges on a bench slat')
        (a,b),(c,d) = rails
        inset = dist(a[:3],c[:3])/dist(a[:3],b[:3])
        def probe(t):
            # Keep the exported planar normal exact for the adaptive pass.
            p = tuple(.5*((i+k)*(1-t)+(j+l)*t) for i,j,k,l in zip(a,b,c,d))
            return (*p[:3],*a[3:6],*p[6:])
        probes = (probe(inset),probe(1-inset))
        for a,b in rim:
            left,right = probes[a[0]>0],probes[b[0]>0]
            yield a,b,right
            if left!=right: yield a,right,left


def samples(part,triangles,level,name):
    if part[0] in ('steel_hoodStay','enamel_trestle'):
        # The ends are embedded in their supports. Keep them as AO blockers.
        for tri in triangles:
            if abs(tri[0][4])<.99:
                yield tri
        return
    if part[0] in ('oak_seat','oak_back','walnut_seat','enamel_seat','enamel_back','oak_rack'):
        yield from slat_samples(triangles,1 if part[0].endswith('_back') else 2)
        return
    if part[0] in ('oxblood_seat','jacquard_seat') and not level:
        # The triangulator fans the flat cushion top from a corner hidden
        # inside the backrest. Sample the centre to avoid diagonal AO streaks.
        top = []
        for tri in triangles:
            if all(p[4]>.999 for p in tri): top.append(tri)
            else: yield tri
        if not top: return  # Side and underside charts have no upward face.
        rim = boundary(top)
        if len(rim)<3:
            raise ValueError(f'{part}: expected a flat cushion top')
        centre = tuple(sum(axis)/len(rim) for axis in zip(*(a for a,b in rim)))
        for a,b in rim: yield a,b,centre
        return
    # A long shelf needs samples behind the books, inside each bay and
    # towards the lip. Subdivide only the receiving panels, after packing.
    spacing = {'oak_trim_shelf':.22,'oak_trim_deck':.22,'walnut_trim_divider':.46,
               'ebony_trim_back':.26,'walnut_trim_panel':.22}
    step = spacing.get(part[0])
    # Even the distant model needs probes in each occupied and empty bay.
    if level and part[0] not in ('oak_trim_shelf','oak_trim_deck','ebony_trim_back'):
        step = None
    if name=='desk' and part[0]=='oak_trim_part1':
        step = .41
    if not step:
        yield from triangles
        return
    planes = defaultdict(list)
    for tri in triangles:
        planes[tri[0][3:6]].append(tri)
    for faces in planes.values():
        if len(faces)!=2:
            raise ValueError(f'{part}: expected a rectangular box face')
        a,b,c = faces[0]
        d, = set(faces[1])-set(faces[0])
        # Locate the right angle, so the two grid axes are the original edges.
        while b in faces[1]:
            a,b,c = b,c,a
        w,h = dist(c[:3],b[:3]),dist(a[:3],b[:3])
        # Apply the same edge partitions on BOTH faces of every fold,
        # including the thin lip. A T junction would break the continuous net.
        def cuts(span):
            return 1 if not step or span<.1 else max(2,round(span/step))
        def lerp(p,q,i,n):
            if i==0: return p
            if i==n: return q
            return tuple(((n-i)*x+i*y)/n for x,y in zip(p,q))
        cols,rows = cuts(w),cuts(h)
        grid = []
        for j in range(rows+1):
            left,right = lerp(b,a,j,rows),lerp(c,d,j,rows)
            grid.append([lerp(left,right,i,cols) for i in range(cols+1)])
        for lo,hi in zip(grid,grid[1:]):
            for p,q,r,s in zip(lo,lo[1:],hi[1:],hi):
                yield p,q,r,s


class Level:
    def __init__(self,name):
        self.name = name
        self.recessed = name=='cabinet'
        self.lookup = {}
        self.indices = []
        self.receivers = defaultdict(set)
        self.blockers = bytearray()
        self.refine = set()

    def add(self,part,batch,coords,level):
        material = surface(part,batch)
        slot = MATERIALS.index(material)
        if coords is None:
            triangles = tile_vertices(batch,material,part)
        else:
            triangles = [tuple((*v[:6],*coords[v[13:]]) for v in tri) for tri,_ in batch]
        self.occluders(triangles)
        for face in samples(part,triangles,level,self.name):
            indices = self.add_face(slot,face)
            nx,ny,nz = face[0][3:6]
            # Broad flat faces can be bright at all four corners but
            # occluded behind hardware. Avoid thin strips and curved shells.
            broad = (not self.recessed and material!='fabric' and batch[0][0][0][12]>0
                     and all(p[3:6]==face[0][3:6] for p in face)
                     and dist(cross(sub(face[1][:3],face[0][:3]),sub(face[2][:3],face[0][:3])),(0,0,0))>.04)
            if (broad or
                    (part[0] in ('oak_trim_shelf','oak_trim_deck') and ny>.99) or
                    (part[0]=='ebony_trim_back' and nz>.99) or
                    (part[0]=='walnut_trim_divider' and abs(nx)>.99)):
                self.refine.update(indices)

    def occluders(self,triangles):
        """Keep the original occluders when a receiver needs finer tessellation."""
        for tri in triangles:
            self.blockers.extend(struct.pack('<9f',*(x for v in tri for x in v[:3])))

    def add_face(self,slot,face):
        indices = [self.lookup.setdefault((*v,slot),len(self.lookup)) for v in face]
        for i in range(2,len(face)):
            self.indices.extend((indices[0],indices[i-1],indices[i]))
        for v in face:
            self.receivers[v[:6]].update(p[:3] for p in face if p!=v)
        return indices

    def baked(self,tool,far):
        shade = subprocess.check_output([tool,'--visibility'],input=self.probes())
        if len(shade)!=len(self.lookup): raise ValueError('Incomplete occlusion bake')
        if self.refine:
            shade = self.refine_visibility(tool,shade,far)
        return list(zip(self.lookup,shade)),self.indices

    def probes(self,face_insets=None):
        data = bytearray(struct.pack('<II',len(self.lookup),len(self.blockers)//36))
        data.extend(self.blockers)
        for v in self.lookup:
            # Stay just inside the receiver at hard edges. UV splits with
            # the same position and normal must see exactly the same rays.
            neighbors = self.receivers[v[:6]]
            center = tuple(sum(axis)/len(neighbors) for axis in zip(*sorted(neighbors)))
            # Tangential bias only. Moving toward the centroid of a curved
            # patch can put the ray origin underneath the cushion surface.
            delta = sub(center,v)
            normal = v[3:6]
            depth = dot(delta,normal)
            d = sub(delta,tuple(depth*x for x in normal))
            scale = min(.1,.004/max(1e-8,sqrt(dot(d,d))))
            p = tuple(x+scale*t for x,t in zip(v,d))
            if face_insets and v in face_insets:
                p = face_insets[v]
            data.extend(struct.pack('<6f',*p,*v[3:6]))
        return data

    def refine_visibility(self,tool,shade,far):
        """Compare linear interpolation against fresh rays at edge midpoints."""
        vertices = list(self.lookup)
        values = bytearray(shade)
        known = {}
        def key(a,b):
            return (a,b) if a<b else (b,a)
        def midpoint(a,b):
            return tuple((x+y)*.5 for x,y in zip(vertices[a],vertices[b]))
        def segment(a,b):
            return key(vertices[a][:3],vertices[b][:3])

        # Limit the error in visibility bytes. Two rounds cap triangle
        # growth, and the distant mesh only needs to resolve wider gaps.
        if self.recessed:
            # Fewer probes in a recess can erase the entire contrast between
            # the book shadow and exposed timber. Retain the same tolerance.
            min_span,tolerance = (.13 if far else .10),14
        else:
            min_span,tolerance = (.36,40) if far else (.22,24)
        for _ in range(2 if self.recessed else 1):
            edges = {}
            triangles = list(zip(*[iter(self.indices)]*3))
            for tri in triangles:
                if not self.refine.issuperset(tri): continue
                for j,a in enumerate(tri):
                    b = tri[j-1]
                    if dist(vertices[a][:3],vertices[b][:3])>min_span:
                        edges[key(a,b)] = midpoint(a,b)
            pending = [pair for pair in edges if pair not in known]
            if not pending: break
            probes = b''.join(struct.pack('<6f',*edges[pair][:6]) for pair in pending)
            request = struct.pack('<II',len(pending),len(self.blockers)//36)+self.blockers+probes
            traced = subprocess.check_output([tool,'--visibility'],input=request)
            if len(traced)!=len(pending):
                raise ValueError('Missing occlusion samples')
            known.update(zip(pending,traced))
            splits = {segment(a,b) for a,b in pending
                      if abs(known[a,b]-(values[a]+values[b])*.5)>tolerance}
            if not splits: break
            # Split the corresponding edge on both sides, including hard
            # normal and UV seams. Never interpolate across texture islands.
            indices = []
            for tri in triangles:
                pieces = [tri]
                for j,a in enumerate(tri):
                    b = tri[j-1]
                    if segment(a,b) not in splits: continue
                    v = midpoint(a,b)
                    m = self.lookup.setdefault(v,len(vertices))
                    if m==len(vertices):
                        vertices.append(v)
                        values.append(known.get(key(a,b),round((values[a]+values[b])*.5)))
                        if a in self.refine and b in self.refine: self.refine.add(m)
                    for i,t in enumerate(pieces):
                        if a in t and b in t:
                            pieces[i] = tuple(m if k==a else k for k in t)
                            pieces.append(tuple(m if k==b else k for k in t))
                            break
                for t in pieces: indices.extend(t)
            self.indices = indices
        return values


def check_visibility(tool):
    """Check the compiled tracer against a disk with a known solid angle."""
    for radius in (.25,2.0):
        y = radius+.0012  # Distance from the biased origin equals the radius.
        rim = [(radius*cos(i*tau/64),y,radius*sin(i*tau/64)) for i in range(64)]
        probes = [(0,0,0,0,1,0),(0,3,0,0,1,0)]
        for height in (.01,3):
            probes.extend([(5,height,0,0,-1,0),(5,height,0,1,0,0)])
        request = bytearray(struct.pack('<II',len(probes),len(rim)))
        for a,b in zip(rim,rim[1:]+rim[:1]):
            request.extend(struct.pack('<9f',0,y,0,*a,*b))
        for probe in probes:
            request.extend(struct.pack('<6f',*probe))
        values = subprocess.check_output([tool,'--visibility'],input=request)
        # Under cosine sampling q = cos²(theta) is uniform. Integrating
        # .2 + .8q over the visible half [0,.5] gives 1/3 of the total.
        if (len(values)!=6 or abs(values[0]-85)>3 or values[1]!=255 or
                any(values[2::2]) or any(abs(v-128)>3 for v in values[3::2])):
            raise ValueError(f'Unexpected visibility under {radius} m disk or above floor: {list(values)}')


def bake(tool,kit,out):
    check_visibility(tool)
    groups,titles = [],defaultdict(list)
    levels = {}
    sheets = defaultdict(list)
    paints = {}
    for name,meshes in kit.items():
        labels = meshes[0][2]
        if any(m[2]!=labels for m in meshes):
            raise ValueError(f'{name} print list differs between detail levels')
        sheet = 'books' if labels and labels[0][0]=='book' else 'signs'
        if any((design=='book')!=(sheet=='books') for design,_ in labels):
            raise ValueError(f'{name} mixes two print sheets')
        for i,(vertices,parts,_) in enumerate(meshes):
            levels[name,i] = Level(name)
            vertices = [(*v[:11],v[11]+len(titles[sheet]),*v[12:]) if v[11]>=LABEL else v for v in vertices]
            for level,part,batch in charts(tool,vertices,parts,i):
                material = surface(part,batch)
                if material in ('books','signs'):
                    sheets[material].append(len(groups))
                else:
                    vertex = batch[0][0][0]
                    if paints.setdefault(material,vertex[8:11])!=vertex[8:11]:
                        raise ValueError(f'Conflicting Scener colours for {material} on {part}')
                groups.append(((name,level),part,batch))
        titles[sheet].extend(labels)
    for index,material in enumerate(MATERIALS):
        if material in ('books','signs'): continue
        size = tile_size(material)
        request = struct.pack('<II3f',index,size,*paints[material])
        raw = subprocess.check_output([tool,'--tile'],input=request)
        if len(raw)!=size*size*3: raise ValueError('Invalid tile')
        Image.frombytes('RGB',(size,size),raw).save(out/(material+'.jpg'),quality=96,subsampling=0)
    maps = {}
    for name,indices in sheets.items():
        selected = [groups[i] for i in indices]
        size,density,payload,coords,count = pack(tool,selected)
        print(f'{name} {size} {density} px/m {count}/{len(indices)} charts',flush=True)
        maps.update(zip(indices,coords))
        edge = max(size)
        header = struct.pack('<2I',edge,len(payload)//180)
        request = header+type_labels(selected,titles[name],coords,size)+payload
        raw = subprocess.check_output([tool],input=request)
        Image.frombytes('RGB',(edge,edge),raw).crop((0,0,*size)).save(out/(name+'.jpg'),quality=96,subsampling=0)
    for index,(key,part,batch) in enumerate(groups):
        levels[key].add(part,batch,maps.get(index),key[1])
    result = defaultdict(list)
    for (name,i),m in levels.items():
        result[name].append(m.baked(tool,i>0))
    return result
