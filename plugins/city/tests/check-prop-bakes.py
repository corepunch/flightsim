"""Check the packed geometry and sample the shipped JPEG without running a bake."""
from collections import Counter, defaultdict
from pathlib import Path
from statistics import mean
from math import ceil, cos, sin, radians, dist, sqrt
import xml.etree.ElementTree as ET
import struct
import sys
from PIL import Image

root = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'tools/props'))
from prop_bake import compact_sheet, MATERIALS, DENSITY, SMALL
from prop_geometry import FURNITURE, LAMPS, STREET, PREFABS, cross, sub


def levels(path):
    data = path.read_bytes()
    if data[:4]!=b'HPR5':
        raise ValueError(f'Bad prop header in {path}')
    offset = 4
    while offset<len(data):
        nv,ns = struct.unpack_from('<II',data,offset)
        offset += 8
        sections = list(struct.iter_unpack('<II',data[offset:offset+ns*8]))
        offset += 8*ns
        if not ns or len(set(i for i,_ in sections))!=ns:
            raise ValueError(f'Bad material groups in {path}')
        vertices = list(struct.iter_unpack('<8f',data[offset:offset+32*nv]))
        offset += nv*32
        start = offset+sum(2*n for _,n in sections)
        ao = data[start:start+nv]
        if not nv or len(ao)!=nv or max(ao)<235 or max(ao)==min(ao):
            raise ValueError(f'Invalid vertex visibility in {path}')
        for v,value in zip(vertices,ao):
            if (v[4]<-.99999 and value) or (abs(v[4])<.0001 and value>131):
                raise ValueError(f'Light from below the floor in {path}: {v[:6]} receives {value}')
        triangles = []
        for slot,ni in sections:
            if slot>=len(MATERIALS) or not ni or ni%3:
                raise ValueError(f'Bad section in {path}')
            name = MATERIALS[slot]
            indices = struct.unpack_from(f'<{ni}H',data,offset)
            offset += ni*2
            triangles.extend(tuple((*vertices[j],ao[j],name) for j in indices[i:i+3]) for i in range(0,ni,3))
        offset = (start+nv+3)&~3
        yield triangles
    if offset!=len(data): raise ValueError(f'Invalid mesh length in {path}')


def check_islands(triangles):
    # Match UV edges even where the shading normals split the vertex.
    edges = defaultdict(list)
    for i,tri in enumerate(triangles):
        for j,v in enumerate(tri):
            edges[tuple(sorted((v[6:8],tri[j-1][6:8])))].append(i)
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


def check_shelf(triangles):
    # The upper centre bay is empty at both detail levels. Compare strips
    # across that same oak board so a darker wood stain cannot pass as AO.
    surfaces = defaultdict(list)
    for tri in triangles:
        if all(v[4]>.99 for v in tri):
            surfaces[round(tri[0][1],4)].append(tri)
        elif all(v[5]>.99 and abs(v[2]+.2265)<1e-5 for v in tri):
            # Present the rear panel in the same sampling frame as a shelf.
            surfaces[-.2265].append([(v[0],v[2],v[1],*v[3:]) for v in tri])
    def area(x,z,b,c):
        return (b[0]-x)*(c[2]-z)-(b[2]-z)*(c[0]-x)
    def sample(x,z,y=1.7995):
        for a,b,c in surfaces[y]:
            det = area(a[0],a[2],b,c)
            weights = (area(x,z,b,c)/det,area(x,z,c,a)/det,area(x,z,a,b)/det)
            if min(weights)>=-1e-6:
                return sum(f*v[8] for f,v in zip(weights,(a,b,c)))
        raise ValueError('Missing upper shelf surface')
    rear,front = [mean(sample(i*.03,z) for i in range(-12,13) for z in depths)
                  for depths in [(-.185,-.15),(.205,.24)]]
    print(f'Upper shelf visibility at back {rear:.1f}, front {front:.1f}')
    if rear>.20*front or not 72<front<100:
        raise ValueError('Shelf has lost its depth gradient')
    covered = sample(-1.34,1.035,-.2265)
    exposed = sample(-.8,1.035,-.2265)
    # Direct traces at these two sites give 4 and 17 visibility bytes.
    if abs(covered-4)>4 or abs(exposed-17)>4 or covered>.5*exposed:
        raise ValueError('Rear panel must be darker behind the books')
    # Compare coverage on the same board, including the recess behind the
    # lower row and the stack in the middle bay.
    for y,x,empty in [(.855,-1.425,-.70),(1.3145,-1.05,-.70),(1.7995,1.10,0)]:
        contact = sample(x,.10,y)
        behind = sample(x,-.09,y)
        clear = sample(empty,.10,y)
        lip = sample(x,.264,y)
        if max(contact,behind)>8 or not 37<clear<58 or not 85<lip<125:
            raise ValueError(f'Shelf at {y} has lost contact AO: {contact}, {behind}, {clear}, {lip}')


def check_books(triangles,atlas):
    scene = ET.parse(PREFABS/'furniture/books.blk').getroot()
    library = ET.parse(PREFABS.parent/'bindings.xml')
    styles = {d.get('name'):d.find('box') for d in library.findall('define')}
    if len(styles)!=8 or len({b.get('color') for b in styles.values()})!=8:
        raise ValueError('Expected eight binding colours')
    used = {}
    unique = []
    copies = Counter()
    for item in scene:
        if item.tag=='include': continue
        box = styles[item.tag]
        copies[item.tag] += 1
        title = box.get('name').removeprefix('book_')
        x,y,z = [float(t)/100 for t in item.get('pos').split()]
        y += .855
        w,h,d = [float(t)/200 for t in box.get('size').split()]
        r = radians(float(item.get('rot','0 0 0').split()[2]))
        c,s = cos(r),sin(r)
        def corner(p):
            a,b = p[0]-x,p[1]-y
            return (abs(abs(p[2]-z)-d)<1e-5 and abs(abs(c*a+s*b)-w)<1e-5 and
                    abs(abs(c*b-s*a)-h)<1e-5)
        book = [tri for tri in triangles if all(corner(v) for v in tri)]
        vertices = [v for tri in book for v in tri]
        edges = Counter(tuple(sorted((v[:3],tri[j-1][:3]))) for tri in book for j,v in enumerate(tri))
        if (len(book)!=12 or len({v[:3] for v in vertices})!=8 or
                set(edges.values())!={2} or check_islands(book)!=1):
            raise ValueError(f'{title} must be a closed box with one connected UV net')
        boards = {v[:3]:v[6:8] for v in vertices if abs(c*v[3]+s*v[4])>.99}
        binding = {v[:3]:v[6:8] for v in vertices if v[5]>.99}
        if len(binding)!=4 or any(boards.get(p)!=uv for p,uv in binding.items()):
            raise ValueError('UV seam between spine and cover')
        x,y = [int((min(a)+max(a))*n/2) for a,n in zip(zip(*binding.values()),atlas.size)]
        # Compare the complete six-face net across upright, leaning and
        # stacked copies. Matching spine centres alone can hide duplicate pages.
        net = frozenset(tuple(sorted(p[6:8] for p in tri)) for tri in book)
        if item.tag not in used:
            unique.append(book)
        if used.setdefault(item.tag,net)!=net:
            raise ValueError(f'Duplicate atlas allocation for {item.tag}')
        # Narrow bindings are decorative. Check print inside the spines
        # that have room for a label without sampling adjacent covers.
        if title in ('OCEAN','RED','PINES','DUSK','TIDE','PORT'):
            ink = [atlas.getpixel((x+dx,y+dy)) for dx in range(-2,3) for dy in range(-2,3)]
            if max(ink)-min(ink)<45:
                raise ValueError(f'Missing spine print on {title}')
    if len(set(used.values()))!=8 or min(copies.values())<2 or sum(copies.values())!=46:
        raise ValueError('Expected 46 books sharing exactly eight UV nets')
    # A distinct set of UV coordinates can still collide with another cover.
    union = coverage(unique,*atlas.size)
    separate = sum(coverage([book],*atlas.size) for book in unique)
    if abs(union-separate)>1:
        raise ValueError('Two different bindings overlap')
    return used


def check_density(triangles,atlases):
    # Measure every edge, including the thin lips, end pages and both LODs.
    # xatlas rounds chart extents to whole pixels.
    for tri in triangles:
        for i,v in enumerate(tri):
            w = tri[i-1]
            length = dist(v[:3],w[:3])
            pixels = atlases[v[9]].width*dist(v[6:8],w[6:8])
            if not length or abs(pixels/length-DENSITY)>7:
                raise ValueError(f'Inconsistent cabinet texel density at {v[:3]}')


def check_doors(triangles):
    # Mirrored copies retain the same UVs but can shade differently.
    for depth in (.3415,.349,.3605):
        points = {p for tri in triangles for p in tri if abs(p[2]-depth)<1e-5 and p[5]>.99}
        counts = Counter(p[6:8] for p in points)
        if not counts or set(counts.values())!={6}:
            raise ValueError('Expected six doors sharing frame, panel and handle UVs')
    ao = defaultdict(set)
    for tri in triangles:
        for p in tri:
            if abs(p[2]-.3415)<1e-5 and abs(p[3])>.99:
                ao[p[6:8]].add(p[8])
    if not any(max(t)-min(t)>40 for t in ao.values()):
        raise ValueError('Door copies have lost independent side occlusion')


def check_slats(wood,sections,rake=0,under_top=False):
    # Work in the cross-section of each slat. On the raked back the gaps
    # run along the stay, not along the world Y axis.
    for back,boards,gap in sections:
        walls = defaultdict(list)
        for tri in wood:
            x,y,z,nx,ny,nz = tri[0][:6]
            if (y>.47)!=back or abs(ny*cos(rake)-nz*sin(rake) if back else nz)<.99: continue
            along = y*cos(rake)-z*sin(rake) if back else z
            walls[round(along,4)].append(tri)
        planes = sorted(walls)
        if len(planes)!=2*boards:
            raise ValueError(f'Expected {boards} slats, found {len(planes)} slot faces')

        def visibility(plane):
            # Sample actual interpolated visibility at mid-thickness along
            # the span. Bright open ends alone cannot represent this recess.
            faces = walls[plane]
            def depth(p):
                return p[1]*sin(rake)+p[2]*cos(rake) if back else p[1]
            depths = [depth(v) for tri in faces for v in tri]
            mid = (min(depths)+max(depths))*.5
            def sample(x):
                def area(a,b):
                    return (a[0]-x)*(depth(b)-mid)-(b[0]-x)*(depth(a)-mid)
                for a,b,c in faces:
                    w = area(b,c),area(c,a),area(a,b)
                    if min(w)>=-1e-8 or max(w)<=1e-8:
                        return sum(f*p[8] for f,p in zip(w,(a,b,c)))/sum(w)
                raise ValueError('Hole in bench slot wall')
            return [sample(x) for x in (-.55,0,.55)]
        exposed = visibility(planes[-1])
        inside = []
        for lo,hi in zip(planes[1::2],planes[2::2]):
            if abs(hi-lo-gap)>.0002:
                raise ValueError(f'Unexpected slat spacing {hi-lo}')
            inside.extend(visibility(lo))
            inside.extend(visibility(hi))
        # A vertical seat edge sees half the sky. The back's upper edge
        # faces up and the tabletop partly shades the rack's outer edge.
        lo,hi = (78,105) if under_top else (235,255) if back else (115,131)
        if min(exposed)<lo or max(exposed)>hi+1e-5 or max(inside)>.50*min(exposed):
            raise ValueError(f'Slat gap lost its AO gradient {inside} vs {exposed}')
        if audit:
            print('Rack' if under_top else 'Back' if back else 'Seat', f'{gap*1000:.0f} mm, slot {mean(inside)/255:.1%}, exterior {mean(exposed)/255:.1%}')


def check_street_poles():
    # Inspect the authored section before AO and UV splits add vertices.
    # A shared tube can take its side count from a prefab or another assembly.
    street = PREFABS/'street'
    sources = [ET.parse(p) for p in street.glob('*.blk')]
    libraries = {street/ref.get('src') for src in sources for ref in src.findall('include')}
    sources.extend(ET.parse(p) for p in libraries)
    calls = defaultdict(set)
    for source in sources:
        for node in source.iter():
            if node.get('sides','').isdigit():
                calls[node.tag].add(int(node.get('sides')))
    attributes = {'lathe':'segments','cylinder':'sides','torus':'minorSegments'}
    for source in sources:
        for part in source.findall('define') or [source.getroot()]:
            for node in part.iter():
                if node.tag not in attributes:
                    continue
                role = node.get('name','').partition('_')[2].lower()
                if not (role.endswith(('post','pole','pipe','arm','spigot','tie','column','rail','tap','shaft'))
                        or 'mast' in role or role.startswith(('turnedhydrant','turnedmeter1'))):
                    continue
                value = node.get(attributes[node.tag],'')
                sides = calls[part.get('name')] if value=='${sides}' else {int(value)} if value.isdigit() else set()
                if not sides or max(sides)>6:
                    raise ValueError(f'{node.get("name")} needs a section of at most six sides, got {sides}')


def check_bin(name,triangles,far):
    # Keep a hollow mouth, including at the LOD switch. The rain hood
    # should shade the bottom of its liner more than the open pier model.
    hood = name=='bin'
    vertices = {v for tri in triangles for v in tri}
    budget = (192,160) if hood else (128,112)
    if len(triangles)>budget[far]:
        raise ValueError(f'{name} exceeds its triangle budget')
    if any(v[0]**2+v[2]**2>.28**2 for v in vertices):
        raise ValueError(f'{name} extends beyond the reference footprint')
    if abs(max(v[1] for v in vertices)-(1.03 if hood else .74))>.001:
        raise ValueError(f'{name} lost its silhouette')
    if any(.201<v[1]<.929 and v[0]**2+v[2]**2<.17**2 for v in vertices):
        raise ValueError(f'{name} has a blocked opening')
    floor = [v[8] for v in vertices if abs(v[1]-.20)<.001 and v[4]>.999]
    if not floor or max(floor)>(8 if hood else 50) or (not hood and min(floor)<20):
        raise ValueError(f'{name} has incorrect liner depth or visibility')
    # The outer wall and the liner must meet both edges of the metal ring.
    # Ignore UV/normal splits and the tiny rounding error at the lathe seam.
    metal,liner,body = ('steel','enamel','enamelSlats') if hood else ('iron','wood1','walnutSlats')
    def ring(material,y):
        return {(round(v[0],4),round(v[2],4)) for v in vertices
                if v[9]==material and abs(v[1]-y)<.001}
    rim = ring(metal,.74)
    outer = ring(body,.68)
    if len(rim)!=16 or len(outer)!=8 or rim!=ring(metal,.68) or rim!=outer|ring(liner,.68):
        raise ValueError(f'{name} lost its octagonal rim or has an open seam')
    # Each flat spans two boards. Keep the four tile repeats vertical
    # across both the base taper and the LOD transition.
    for tri in triangles:
        if tri[0][9]!=body:
            continue
        u = [v[6] for v in tri]
        if (abs(max(u)-min(u)-.5)>.001 or
                any(abs(v[6]*2-round(v[6]*2))>.001 or abs(v[7]-2.5*v[1])>.001 for v in tri)):
            raise ValueError(f'{name} lost its vertical board alignment')
    wall = [v[8] for v in vertices if v[9]==body and abs(v[1]-.68)<.001
            and v[0]*v[3]+v[2]*v[5]>.22]
    if not wall or min(wall)<100:
        raise ValueError(f'{name} has a missing or over-occluded exterior wall')


def check_container(name,triangles,far):
    budget = {'dumpster':(184,114),'recycleDumpster':(193,114),'wheelieBin':(116,86)}
    if len(triangles)>budget[name][far]:
        raise ValueError(f'{name} exceeds its triangle budget')
    household = name=='wheelieBin'
    points = {p for tri in triangles for p in tri}
    contacts = {(p[0]>0,p[2]>0) for p in points if p[9]=='black' and abs(p[1])<.001}
    if len(contacts)!=(2 if household else 4) or min(p[1] for p in points)<-.001:
        raise ValueError(f'{name} lost wheel contact with the ground')
    if name=='recycleDumpster' and not far:
        arrows = [p for p in points if p[9]=='cream']
        if not arrows or min(p[2] for p in arrows)<.43:
            raise ValueError('Missing recycling emblem on the front panel')


def check_pedestal(vertices,far):
    # Compare different parts of the same brass material in both meshes.
    brass = [v for v in vertices if v[9]=='brass']
    # The turned surface can have UV cuts, but each point must retain
    # one shading normal and visibility. Exclude the flat end caps.
    shading = {}
    rings = defaultdict(set)
    for v in brass:
        if v[1]>.4271 or abs(v[4])>.999 or v[0]**2+v[2]**2>.321**2:
            continue
        point = v[:3]
        sample = v[3:6],v[8]
        if shading.setdefault(point,sample)!=sample:
            raise ValueError(f'Split shading on pedestal at {point}')
        rings[v[1]].add(point)
    if len(rings)<(8 if far else 12) or min(map(len,rings.values()))<(12 if far else 24):
        raise ValueError('Pedestal lost curved profile or circular silhouette')
    underside = [v[8] for v in brass if .42<v[1]<.43 and v[4]<-.999]
    neck = [v[8] for v in brass if .31<v[1]<.34 and abs(v[4])<.2]
    base = [v[8] for v in brass if .035<v[1]<.11 and v[4]>.85]
    top = [v[8] for v in vertices if v[1]>.48 and v[4]>.999]
    if not all((underside,neck,base,top)):
        raise ValueError('Missing pedestal visibility probes')
    if any(underside) or not 0<max(neck)<30 or not max(neck)<min(base)<=max(base)<100 or min(top)<250:
        raise ValueError('Expected black underside, shaded stem, partially exposed foot and clear top')
    if audit:
        print(f'Pedestal underside {max(underside)}, neck {max(neck)}, foot {min(base)}–{max(base)}, top {min(top)}')


def check_seating(name,meshes):
    # A misplaced Scener instance can reset the inner offset of a roll
    # or back panel. Check the actual geometry before the renderer fits it.
    if name.startswith('club'):
        finishes = {'wood_dark','leather'}
        seats = [-.435,.435] if name=='clubSofa' else [0]
        depth,height = .12,.91
    elif name.startswith('lounge'):
        finishes = {'wood1','jacquard'}
        seats = [-.74,0,.74] if name=='loungeSofa' else [0]
        depth,height = .08,.98
    else:
        finishes = {'wood_dark','fabric'}
        seats = []
        height = 1.03
    if len(meshes[1])>=len(meshes[0]):
        raise ValueError(f'{name} has no cheaper distant mesh')
    for triangles in meshes:
        points = {p for tri in triangles for p in tri}
        if {v[9] for v in points}!=finishes:
            raise ValueError(f'{name} lost a shared fabric or frame')
        if abs(min(v[1] for v in points))>.003 or abs(max(v[1] for v in points)-height)>.02:
            raise ValueError(f'{name} extends outside the seating frame')
        for x in seats:
            if not any(abs(v[0]-x)<.002 and abs(v[2]-depth)<.002 and .46<v[1]<.48
                       and v[4]>.99 and v[8]>160 for v in points):
                raise ValueError(f'{name} missing exposed seat probe at {x}')


def check_sofa(triangles,far):
    source = ET.parse(PREFABS/'furniture'/('sofa-far.blk' if far else 'sofa.blk'))
    macro = 'velvet-seat-far' if far else 'velvet-seat'
    if source.find(macro) is None:
        raise ValueError('Missing shared seat')
    shared = ET.parse(PREFABS.parent/'velvet.xml')
    shells = source.findall('mesh') + shared.findall(f"define[@name='{macro}']/group/mesh")
    if len(shells)!=8 or len(triangles)!=(440 if far else 920):
        raise ValueError('Missing sofa parts')
    # The exposed centre of a convex back cushion must not occlude itself.
    centres = {v[:3]:v[8] for tri in triangles for v in tri
               if .68<v[1]<.84 and -.25<v[2]<0 and v[5]>.8}
    if len(centres)<3 or min(centres.values())<140:
        raise ValueError('Back cushion probe is inside its own surface')
    positions = {v[:3] for tri in triangles for v in tri}
    topology = Counter(tuple(sorted(p[:3] for p in tri)) for tri in triangles)
    for shell in shells:
        a,b,d = map(float,shell.get('pos').split())
        angle = radians(float(shell.get('rot').split()[0]))
        c,s = cos(angle),sin(angle)
        coords = iter(map(float,shell.get('v').split()))
        verts = []
        for x,y,z in zip(coords,coords,coords):
            target = ((x+a)/100,(c*y-s*z+b)/100,(s*y+c*z+d)/100)
            match = min(positions,key=lambda p:dist(target,p))
            if dist(target,match)>1e-5:
                raise ValueError('Cushion does not match the Scener mesh')
            verts.append(match)
        for tri in shell.get('f').split(','):
            face = tuple(sorted(verts[int(i)] for i in tri.split()))
            if topology[face]!=1:
                raise ValueError('Missing sofa triangle')


def coverage(meshes,width,height):
    """Integrate the UV union at two scanlines per texel, excluding gutters."""
    rows = defaultdict(list)
    def x(p,q,y):
        return p[0]+(q[0]-p[0])*(y-p[1])/(q[1]-p[1])
    for triangles in meshes:
        for tri in triangles:
            pts = [(p[6]*width,p[7]*height) for p in tri]
            a,b,c = sorted(pts,key=lambda p:p[1])
            for i in range(ceil(a[1]*2-.5),ceil(c[1]*2-.5)):
                y = (i+.5)*.5
                rows[i].append(sorted((x(a,c,y),x(a,b,y) if y<b[1] else x(b,c,y))))
    used = 0
    for intervals in rows.values():
        end = 0
        for left,right in sorted(intervals):
            used += max(0,right-max(end,left))
            end = max(end,right)
    return used*.5


def check_scale(name,triangles,atlases):
    # Compare surface-area weighted percentiles. Tiny bevels quantize to
    # whole texels and would dominate a count weighted by triangles.
    samples = []
    for a,b,c in triangles:
        width,height = atlases[a[9]].size
        area = dist(cross(sub(b[:3],a[:3]),sub(c[:3],a[:3])),(0,0,0))
        uv = abs((a[6]-b[6])*(a[7]-c[7])-(a[7]-b[7])*(a[6]-c[6]))*width*height
        if area>1e-10:
            samples.append((sqrt(uv/area),area))
    total = sum(area for _,area in samples)
    result = []
    accumulated = 0
    for d,area in sorted(samples):
        accumulated += area
        while len(result)<3 and accumulated>=total*(.05,.5,.95)[len(result)]:
            result.append(d)
    low,median,high = result
    floor = DENSITY*.96
    if median<floor or low<.8*median or high>1.2*median:
        raise ValueError(f'{name} has inconsistent texel density {result}')
    return '/'.join(str(round(d)) for d in result)


def check_panel(name,triangles,atlas):
    # Project actual exterior quads into the JPEG. Check the masthead,
    # route number, phone label or dial without counting the panel border.
    z,y,dy,band = {
        'news':(.24,.756,.31,(.04,.24)),
        'stop':(.023,2.24,.54,(.74,.90)),
        'phone':(.2465,1.773,.077,(.05,.95)),
        'meter':(.084,1.204,.097,(.17,.65))
    }[name]
    panel = [p for tri in triangles for p in tri if p[5]>.99 and abs(p[2]-z)<1e-5]
    if not panel:
        raise ValueError(f'Missing {name} panel')
    left,right = min(p[0] for p in panel),max(p[0] for p in panel)
    def corner(x,h):
        return next(v[6:8] for v in panel if v[0]==x and abs(v[1]-h)<1e-5)
    origin = corner(left,y+dy*.5)
    u = sub(corner(right,y+dy*.5),origin)
    v = sub(corner(left,y-dy*.5),origin)
    samples = [atlas.getpixel(tuple(int((a+b*i/32+c*t)*n)
                     for a,b,c,n in zip(origin,u,v,atlas.size)))
               for i in range(7,26) for t in (band[0]+(band[1]-band[0])*j/8 for j in range(9))]
    if max(samples)-min(samples)<75:
        raise ValueError(f'{name} lost its printed detail')
    return origin,u,v


def check_desk(triangles):
    top = {p for tri in triangles for p in tri if abs(p[1]-.789)<1e-5 and p[4]>.99}
    under = [v[8] for v in top if abs(v[0])<.18 and -.22<v[2]<.01]
    front = [v[8] for v in top if abs(v[0])<.6 and v[2]>.44]
    if not under or not front or max(under)>50 or min(front)<180:
        raise ValueError('Missing desk contact shadow or dark front edge')


def check_compaction():
    # The first island must turn through 90 degrees to fit the short side.
    # Duplicating the same two islands at another LOD must cost no coverage.
    source = [(1,1,0),(51,1,0),(1,201,0),(60,1,1),(260,1,1),(60,51,1)]
    w,h,packed = compact_sheet(source,512)
    if (w,h)!=(256,128):
        raise ValueError('Long narrow sheets no longer compact')
    mesh = []
    for i in [0,3]:
        a,b,c = packed[i:i+3]
        u,v = sub(b,a),sub(c,a)
        if (dist(a,b)!=dist(source[i],source[i+1]) or dist(a,c)!=dist(source[i],source[i+2])
                or u[0]*v[1]-u[1]*v[0]!=10000):
            raise ValueError('Compaction resized or mirrored a chart')
        mesh.append([(0,)*6+((x+3)/w,(y+3)/h) for x,y,_ in (a,b,c)])
    if coverage([mesh,mesh],w,h)!=10000:
        raise ValueError('Overlapping charts or duplicated UV coverage')
    y0,y1 = [sorted(y for _,y,_ in packed[i:i+3]) for i in (0,3)]
    if max(y0[0]-y1[-1],y1[0]-y0[-1])<6:
        raise ValueError('Missing inter-chart gutter')



def check_wood(image):
    # The fibre colour must vary independently of brightness.
    pixels = list(image.getdata())
    chroma = [b/max(1,r) for r,g,b in pixels]
    if max(chroma)-min(chroma)<.1:
        raise ValueError('Uniform wood tint')


def check_repeat(image):
    pixels = list(image.getdata())
    w = image.width
    for step in (1,w):
        def contrast(i,j):
            return sum(abs(a-b) for a,b in zip(pixels[i],pixels[j]))
        starts = range(0,w*w,w) if step==1 else range(w)
        seam = mean(contrast(i,i+step*(w-1)) for i in starts)
        interior = mean(contrast(i,i+step) for i in range(w*w) if i//step%w<w-1)
        if seam>2*interior:
            raise ValueError('Visible discontinuity in repeating texture')


check_compaction()
check_street_poles()
audit = '--audit' in sys.argv
from pack_street_props import FOCUSED, GAME, destination
files = [p for folder in ('data','art') for p in (GAME/folder/'street-props').iterdir()]
if any(p != destination(p.name) for p in files):
    raise ValueError('Street fixture in the wrong package')
paths = sorted(p for p in files if p.suffix=='.hprop')
if {p.stem for p in files if p.suffix=='.jpg'}!=set(MATERIALS):
    raise ValueError('Unexpected diffuse textures')
atlases = {}
for name in MATERIALS:
    image = Image.open(destination(name+'.jpg'))
    edge = 256 if name in ('books','signs','fabric') else 64 if name in SMALL else 128
    if image.size!=(edge,edge) or image.mode!='RGB':
        raise ValueError(f'Invalid map for {name}')
    if name.startswith('wood'):
        check_wood(image)
    if name.startswith('wood') or name in ('fabric','jacquard','enamelSlats','walnutSlats'):
        check_repeat(image)
    atlases[name] = image.convert('L')
    if name in ('enamelSlats','walnutSlats'):
        values = list(atlases[name].getdata())
        columns = [mean(values[x::edge]) for x in range(edge)]
        for start in range(0,edge,16):
            if max(columns[start],columns[start+15])>.5*mean(columns[start+3:start+13]):
                raise ValueError(f'{name} lost the board joint at {start}')
if {p.stem for p in paths}!=set(FURNITURE+STREET+FOCUSED):
    raise ValueError('Unexpected street kit contents')
printed = defaultdict(list)
seen = set()
count = 0
required_finishes = {
    'bin': {'enamel','enamelSlats','steel'}, 'pierBin': {'wood1','walnutSlats','iron'},
    'pierBench': {'wood1','cream'}, 'transitBench': {'enamel','steel'},
    'ovalTable': {'wood1','cream'}, 'tulipTable': {'wood_dark','brass'},
    'sledTable': {'wood2','iron'}, 'picnicTable': {'wood2','enamel'},
    'lifeRing': {'cream','red'}
}
for path in paths:
    meshes = list(levels(path))
    if len(meshes)!=(1 if path.stem=='stop' else 2):
        raise ValueError(f'Missing detail level for {path}')
    if path.stem in ('sofa','armchair','clubSofa','clubChair','loungeSofa','loungeChair'):
        check_seating(path.stem,meshes)
    panel = lens_center = None
    for i,triangles in enumerate(meshes):
        groups = defaultdict(list)
        for tri in triangles:
            groups[tri[0][9]].append(tri)
        if path.stem in LAMPS:
            vertices = [v for tri in triangles for v in tri]
            tall = path.stem in ('lampEnclosed','lampFlat','lampCobra','lampBox','lampFlood')
            height = max(v[1] for v in vertices)
            if (len(triangles) > (120 if i else 216) or abs(min(v[1] for v in vertices))>.001 or
                    not ((7.3 < height < 7.7) if tall else (3.8 < height < 4.9)) or
                    not groups['cream'] or min(v[1] for tri in groups['cream'] for v in tri)<height-.8):
                raise ValueError(f'{path} lost its lamp profile, ground contact, lens or triangle budget')
            lens = [v[:3] for tri in groups['cream'] for v in tri]
            center = tuple((min(axis)+max(axis))*.5 for axis in zip(*lens))
            if lens_center and dist(lens_center,center)>.001:
                raise ValueError(f'{path} moved its light at the detail switch')
            lens_center = center
        if path.stem in required_finishes:
            if set(groups)!=required_finishes[path.stem]:
                raise ValueError(f'{path} lost a shared finish')
            vertices = [v for tri in triangles for v in tri]
            if abs(min(v[1] for v in vertices))>.003:
                raise ValueError(f'{path} does not meet the floor')
            if path.stem.endswith('Bench') and any(abs(v[0])>.921 or abs(v[2])>.311 for v in vertices):
                raise ValueError(f'{path} exceeds its street footprint')
        seen.update(groups)
        density = check_scale(path.stem,triangles,atlases)
        if audit:
            print(path.stem,i,len(triangles),density,'px/m',','.join(groups))
        for name,group in groups.items():
            count += check_islands(group)
            if name in ('books','signs'):
                if not all(0<u<1 for tri in group for p in tri for u in p[6:8]):
                    raise ValueError('Print outside sheet')
                printed[name].append(group)
        if path.stem=='desk':
            check_desk(triangles)
        if path.stem in ('news','stop','phone','meter'):
            frame = check_panel(path.stem,groups['signs'],atlases['signs'])
            if panel and panel!=frame:
                raise ValueError('Printed face changed across LODs')
            panel = frame
        if path.stem=='bench':
            check_slats(groups['wood2'],[(False,5,.024),(True,3,.028)],.103)
        if path.stem in ('lounger','loungerRaised'):
            vertices = [v for tri in triangles for v in tri]
            low,high = (.56,.60) if path.stem=='lounger' else (.83,.88)
            if (set(groups)!={'wood2','fabric','cream'} or len(triangles)>(144 if i else 232)
                    or not low<max(v[1] for v in vertices)<high or abs(min(v[1] for v in vertices))>.003
                    or any(abs(max(abs(v[d]) for v in vertices)-span)>.001 for d,span in ((0,.33),(2,.98)))):
                raise ValueError(f'{path} lost its pose, budget, finishes or beach footprint')
        if path.stem=='picnicTable':
            boards = [v for tri in groups['wood2'] for v in tri if v[4]>.99]
            top = {round(v[2],4) for v in boards if abs(v[1]-.75)<.001}
            seats = {round(v[2],4) for v in boards if abs(v[1]-.45)<.001}
            if (len(triangles)>(128 if i else 192)
                    or not {-.83,-.55,.55,.83}.issubset(seats)
                    or not {-.365,.365}.issubset(top)
                    or (not i and (not {-.01,.01}.issubset(top) or min(map(abs,top))<.009))
                    or abs(max(abs(v[0]) for v in vertices)-.96)>.001):
                raise ValueError(f'{path} lost its seats, board spacing or beach footprint')
        if path.stem=='lifeRing':
            radii = [dist(v[:2],(0,1.16)) for tri in groups['red'] for v in tri]
            if (len(triangles)>(144 if i else 184) or abs(min(radii)-.235)>.001
                    or abs(max(radii)-.385)>.001 or abs(max(v[1] for v in vertices)-1.60)>.001):
                raise ValueError(f'{path} lost its ring opening, size or pole')
        if path.stem=='pierBench':
            check_slats([t for t in groups['wood1'] if min(v[1] for v in t)>.389],[(False,4,.024)])
        if path.stem=='transitBench':
            check_slats(groups['enamel'],[(False,4,.02),(True,3,.02)],radians(11))
        if path.stem=='sledTable':
            check_slats([t for t in groups['wood2'] if t[0][1]<.2],[(False,4,.02)],under_top=True)
        if path.stem=='tulipTable':
            check_pedestal(vertices,bool(i))
        if path.stem in ('bin','pierBin'):
            check_bin(path.stem,triangles,i)
        if path.stem in ('dumpster','recycleDumpster','wheelieBin'):
            check_container(path.stem,triangles,i)
        if path.stem=='sofa':
            cloth = groups['fabric']
            if not any(dist(a[6:8],b[6:8])>1 for tri in cloth for a,b in zip(tri,tri[1:]+tri[:1])):
                raise ValueError('Sofa fabric no longer repeats')
            check_sofa(triangles,bool(i))
        if path.stem in ('cabinet','bench'):
            grain = [p[6] for tri in groups['wood2'] for p in tri]
            if not grain or max(grain)-min(grain)<2:
                raise ValueError('Expected repeating oak along boards')
        if path.stem=='cabinet':
            check_density(triangles,atlases)
            spines = check_books(groups['books'],atlases['books'])
            check_shelf(triangles)
            if i==0:
                check_doors(triangles)
                near = spines
            elif near!=spines:
                raise ValueError('Distant books duplicated their bindings')
if seen!=set(MATERIALS):
    raise ValueError(f'Unused materials {set(MATERIALS)-seen}')
print(f'Checked {count} connected UV islands.')
if audit:
    for name,meshes in printed.items():
        w,h = atlases[name].size
        print(f'{name} UV coverage {coverage(meshes,w,h)/(w*h):.1%}')
