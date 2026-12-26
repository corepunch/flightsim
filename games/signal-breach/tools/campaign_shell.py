"""Straight hull runs with selected quarter turns and vaulted portals, baked as material-batched Q3 spans."""
from base64 import b64encode
from collections import defaultdict
from math import cos, pi, sin

from cold_return_props import VERTEX
from cold_return_tactics import CELL
from enemy_mesh import average, cross, sub, unit


def perimeter(rows):
    """Peel the outer wall tiles. Leave partitions, pits and solid islands intact."""
    cells = {(x,z) for z,row in enumerate(rows) for x,t in enumerate(row) if t != " "}
    shell = {(x,z) for x,z in cells if rows[z][x] == "#" and
             any((x+i,z+j) not in cells for i in (-1,0,1) for j in (-1,0,1))}
    interior = cells-shell
    edges = {}
    for x,z in interior:
        corners = [(x,z),(x+1,z),(x+1,z+1),(x,z+1)]
        for k,(i,j) in enumerate(((0,-1),(1,0),(0,1),(-1,0))):
            if (x+i,z+j) not in interior:
                if corners[k] in edges:
                    raise ValueError("Hull touches itself at a diagonal")
                edges[corners[k]] = corners[(k+1)%4]
    first = min(edges, key=lambda p:(p[1],p[0]))
    loop = [first]
    while edges[loop[-1]] != first:
        loop.append(edges.pop(loop[-1]))
    del edges[loop[-1]]
    if edges:
        raise ValueError("Use ~ for shafts inside the pressure hull")
    return shell, loop


def hull(mission,grid):
    """Miter straight panels. Only authored outside corners get a circular fillet."""
    ox,oz = grid["origin"]
    _,corners = perimeter(mission["rows"])
    theme = mission["theme"]
    rounded = set(map(tuple,mission.get("roundCorners",[])))
    if not rounded.issubset(corners):
        raise ValueError("Rounded corner must lie on the perimeter")
    directions = [(a-x,b-z) for (x,z),(a,b) in zip(corners,corners[1:]+corners[:1])]
    radius,width = .96,.60
    ring = []
    for i,(x,z) in enumerate(corners):
        u,v = directions[i-1]
        a,b = directions[i]
        px,pz = ox+CELL*(x-.5),oz+CELL*(z-.5)
        height = 2.24-1.54*max(0,min(1,(z-grid["height"]+4)/2))
        def section(ix,iz,nx,nz):
            ex,ez = ix+width*nx,iz+width*nz
            return ((ix,-.18,iz),(ix,height,iz),(ex,height,ez),(ex,-.18,ez))
        if (x,z) not in rounded:
            nx,nz = (v,-u) if (u,v)==(a,b) else (v+b,-u-a)
            ring.append([section(px,pz,nx,nz)])
            continue
        if ((a,b)!=(-v,u) or directions[i-2]!=(u,v) or
                directions[(i+1)%len(corners)]!=(a,b)):
            raise ValueError("Round only convex corners with two clear panels on each leg")
        # Concentric skins use the same two quadratic spans per quarter circle.
        cx,cz = px+radius*(a-u),pz+radius*(b-v)
        turn = []
        for k in range(5):
            angle = pi*k/8
            scale = 1/cos(pi/8) if k%2 else 1
            nx = scale*(v*cos(angle)+b*sin(angle))
            nz = scale*(-u*cos(angle)-a*sin(angle))
            turn.append(section(cx+radius*nx,cz+radius*nz,nx,nz))
        ring.append(turn)

    for i,turn in enumerate(ring):
        start,end = ring[i-1][-1],turn[0]
        controls = [start,list(map(average,zip(start,end))),*turn]
        for k in range(0,len(controls)-1,2):
            foot,top,rim,base = zip(*controls[k:k+3])
            yield f"hull/{theme}",top,foot
            yield f"trim/{theme}",rim,top
            yield "industrial/rib",base,rim


def portal(x,z,radius,apex,theme,lamp):
    """Sweep a deep channel and an inset lamp round two legs and a semicircle."""
    spring = apex-radius
    def rail(width,depth):
        r = radius+width
        points = [(x-r,y,z+depth) for y in (0,spring/2,spring)]
        for i in range(1,9):
            angle = i*pi/8
            tangent = 1/cos(pi/8) if i%2 else 1
            points.append((x-r*cos(angle)*tangent,spring+r*sin(angle)*tangent,z+depth))
        return points+[(x+r,y,z+depth) for y in (spring/2,0)]
    # Seat the pressure leaf status lenses against the front and rear faces.
    depth = .40
    outer,inner = rail(.38,depth),rail(0,depth)
    back,soffit = rail(.38,-depth),rail(0,-depth)
    strips = (("industrial/rib",outer,inner),(f"trim/{theme}",back,outer),
              ("industrial/rib",soffit,back),("industrial/rib",inner,soffit),
              (lamp,rail(.255,depth+.006),rail(.125,depth+.006)))
    for material,start,end in strips:
        for i in range(0,len(start)-1,2):
            yield material,start[i:i+3],end[i:i+3]


def rotate(x,z,turns):
    for _ in range(turns):
        x,z = -z,x
    return x,z


def interior_cells(mission):
    """Match the visible sweep to the actual high or low blockers in the grid."""
    feature = mission.get("interior")
    if not feature:
        return set()
    kind = feature["kind"]
    x,z,t = feature["x"],feature["z"],feature["turns"]
    offsets = {"wall":[(-1,0),(-1,-1),(0,-1)],
               "cover":[(-1,-1),(0,-1),(1,-1)],
               "arch":[(-1,0),(1,0)]}
    if kind not in offsets or t not in range(4):
        raise ValueError("Invalid interior shape or rotation")
    rows = mission["rows"]
    cells = {(x+u,z+v) for u,v in (rotate(i,j,t) for i,j in offsets[kind])}
    def tile(i,j):
        return rows[j][i] if 0<=j<len(rows) and 0<=i<len(rows[j]) else " "
    marker = "C" if kind=="cover" else "#"
    if tile(x,z) not in ".+=" or any(tile(i,j)!=marker for i,j in cells):
        raise ValueError(f"{mission['title']}: {kind} needs an open centre and {marker} footprint")
    if kind=="arch" and any(tile(x+i,z+j) not in ".+=" for i,j in (rotate(0,s,t) for s in (-1,1))):
        raise ValueError("Arch requires two clear approaches")
    return cells


def barrier(low,theme):
    """Use a quarter turn for a partition, a half turn for a firing position."""
    spans = 4 if low else 2
    height = .84 if low else 1.96
    # Keep both ends of the semicircle inside the three low-cover cells.
    def rail(radius,y):
        for i in range(2*spans+1):
            angle = pi*i/8
            handle = 1/cos(pi/8) if i%2 else 1
            yield -radius*handle*cos(angle),y,(-.79 if low else 0)-radius*handle*sin(angle)
    inner,outer = (1.01,1.46) if low else (1.10,2.13)
    high_in,high_out = list(rail(inner,height)),list(rail(outer,height))
    foot_in,foot_out = list(rail(inner,0)),list(rail(outer,0))
    rim = "industrial/hazard" if low else f"trim/{theme}"
    for i in range(0,2*spans,2):
        section = slice(i,i+3)
        yield f"hull/{theme}",high_in[section],foot_in[section]
        yield f"hull/{theme}",foot_out[section],high_out[section]
        yield rim,high_out[section],high_in[section]
    for i,direction in ((0,1),(-1,-1)):
        def cap(a,b):
            return [a[i],average((a[i],b[i])),b[i]][::direction]
        yield "industrial/rib",cap(high_out,high_in),cap(foot_out,foot_in)


def interior(mission,grid):
    feature = mission.get("interior")
    if not feature:
        return
    kind,theme = feature["kind"],mission["theme"]
    x,z = (o+CELL*feature[k] for o,k in zip(grid["origin"],("x","z")))
    def place(point):
        u,y,v = point
        u,v = rotate(u,v,feature["turns"])
        return x+u,y,z+v
    strips = (portal(0,0,.91,2.31,theme,"lights/strip") if kind=="arch"
              else barrier(kind=="cover",theme))
    for role,a,b in strips:
        yield role,list(map(place,a)),list(map(place,b))


def surfaces(mission,plan):
    grid = plan["tactics"]
    yield from hull(mission,grid)
    yield from interior(mission,grid)
    i,j,_ = grid["exit"]
    ox,oz = grid["origin"]
    yield from portal(ox+CELL*i,oz+CELL*j+.14,1.04,2.63,mission["theme"],"lights/strip")
    if "door" in plan:
        door = plan["door"]
        yield from portal((door["minX"]+door["maxX"])/2,door["z"],CELL,2.67,
                          mission["theme"],"lights/warm")


def bake_shell(mission,plan,light):
    streams = defaultdict(bytearray)
    for material,start,end in surfaces(mission,plan):
        rows = (start,[average(pair) for pair in zip(start,end)],end)
        for j,row in enumerate(rows):
            for i,p in enumerate(row):
                tangent = sub(row[min(i+1,2)],row[max(i-1,0)])
                n = unit(cross(sub(end[i],start[i]),tangent))
                rgb = light(p,n) if not material.startswith("lights/") else (1.,1.,1.)
                # Use two long lamps per cap to break the rhythm of the panels.
                du = .25 if material.startswith("trim/") else .496
                streams[material].extend(VERTEX.pack(*p,*n,.004+du*i,.004+.496*j,*rgb))
    plan["wallMeshes"] = {role:b64encode(data).decode() for role,data in streams.items()}
