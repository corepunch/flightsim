"""Map survey, terrain samples and street outlines for the runtime city builder."""
from collections import defaultdict
import math
import struct
import zlib

import numpy as np
import shapely as geo
from shapely.geometry import LineString, box
from city.terrain.lighting import ground_visibility

TILE = 100
PLAN_UNIT = 1/256
GRID = 1/32
GROUND, ROAD, WALK, CURB, ROOF, GLASS, CANOPY, TRIM, CONCRETE, STRIPE, DECK, TRACK = range(12)
WALL = 12
GROUND_CONCRETE, YELLOW, DOME = range(53,56)
VERGE, LAWN, SAND, WATER = 70, 71, 72, 73
BIKE_LANE = 90
VOID = 250 # Hidden bed under layered cut road, still used for collision
# Driveways use slab concrete with priority over the raised sidewalk.
DRIVEWAY = 'driveway'
FLOOR = 0.13
RAMP_BACK, RAMP_LENGTH, RAMP_WING = -.6, 1.56, .75
TREE = 6
PALM = 10


def ramp_rise(p,slope):
    """Match TerrainPlan.CurbRamp.rise for fixtures and their attached signs."""
    x,z,vx,vz,half = slope
    dx,dz = p-[x,z]
    depth = dx*vx+dz*vz
    if not RAMP_BACK<=depth<RAMP_LENGTH:
        return 1
    across = abs(dz*vx-dx*vz)
    t = min(1,max(0,depth/RAMP_LENGTH,(across-half)/RAMP_WING))
    return t*t*(3-2*t) if half>1 else t


def ramp_index(slopes):
    """Conservative influence boxes, including flared wings of angled aprons."""
    bounds = []
    for x,z,_,_,w in slopes:
        if not 0<w<=8:
            raise ValueError(f'Unsupported curb opening {2*w} m at {(x,z)}')
        reach = np.hypot(w+RAMP_WING,RAMP_LENGTH)
        bounds.append(box(x-reach,z-reach,x+reach,z+reach))
    return geo.STRtree(bounds)


def ramp_contours(slope):
    """Split the surface at the sides and changes of grade of a curb ramp."""
    x,z,vx,vz,half = slope
    p,v,u = np.array([x,z]),np.array([vx,vz]),np.array([-vz,vx])
    if half<=1:
        for w in (half,half+RAMP_WING):
            yield LineString([p+u*a+v*b for a,b in box(-w,RAMP_BACK,w,RAMP_LENGTH).exterior.coords])
        return
    # Wide vehicle aprons ease into both flat surfaces. Contours of
    # equal rise turn the corners along the two diagonal flare edges.
    for t in (0,.25,.5,.75,1):
        across = u*(half+t*RAMP_WING)
        back,top = p+v*RAMP_BACK,p+v*(t*RAMP_LENGTH)
        yield LineString([back-across,top-across,top+across,back+across])
    for sign in (-1,1):
        yield LineString([p+sign*u*half,p+v*RAMP_LENGTH+sign*u*(half+RAMP_WING)])


def pack(data):
    return zlib.compress(data, 6)[2:-4]


def parts(g):
    if g.is_empty:
        return
    if g.geom_type == 'Polygon':
        yield g
    elif hasattr(g,'geoms'):
        for part in g.geoms:
            yield from parts(part)


def rings(p):
    for line in (p.exterior,*p.interiors):
        yield np.asarray(line.coords[:-1],dtype='<f4')


def surface_height(field,low,p):
    last = np.asarray(field.shape[::-1])-1
    q = np.clip((np.asarray(p)-low)/5,0,last)
    x,z = np.minimum(q.astype(int),last-1).T
    u,v = q.T-[x,z]
    return (field[z,x]*(1-u)*(1-v)+field[z,x+1]*u*(1-v)+
            field[z+1,x]*(1-u)*v+field[z+1,x+1]*u*v)*.01


def regular_face_height(field,low,p):
    """Height of an unraised full 5m native relief grid cell.

    TerrainPlan triangulates full squares as (a,b,c),(c,b,d), where
    b is +Z and c is +X. Unlike the bilinear survey used in planning,
    the physical mesh is piecewise planar on the b-c diagonal. Partial
    material contours need their own actual triangle, not this sampler.
    World fixtures are stored at float32 x/z, so sample the packed point.
    """
    last=np.asarray(field.shape[::-1])-1
    q=np.clip((np.asarray(p,dtype='<f4').astype(float)-low)/5,0,last)
    x,z=np.minimum(q.astype(int),last-1).T
    u,v=q.T-[x,z]
    a,b,c,d=(field[z,x].astype(float),field[z+1,x].astype(float),
             field[z,x+1].astype(float),field[z+1,x+1].astype(float))
    return np.where(u+v<=1,a+(c-a)*u+(b-a)*v,d+(b-d)*(1-u)+(c-d)*(1-v))*.01


class City:
    def __init__(self,low,field):
        self.low = low
        self.field = field
        self.columns,self.rows = map(int,-2*np.asarray(low)//TILE)
        self.signs = defaultdict(list)
        self.collision = bytearray()
        self.props = []
        self.lamp_styles = {}
        self.wires = []
        self.bridges = []

    def cell(self,p):
        x,z = (np.asarray(p)-self.low)//TILE
        return int(max(0,min(self.rows-1,z)))*self.columns+int(max(0,min(self.columns-1,x)))

    def elevation(self,p):
        return surface_height(self.field,self.low,p)


def simple_rings(piece):
    if not piece.interiors:
        yield piece
        return
    # Open an island with two chords between existing boundary vertices.
    # Cutting across a segment and rounding the new point would leave a
    # gap against its neighbor, or collapse a narrow marking to a line.
    outer = np.asarray(piece.exterior.coords[:-1])
    for hole in piece.interiors:
        inner = np.asarray(hole.coords[:-1])
        lengths = np.linalg.norm(outer[:,None]-inner,axis=2)
        cuts = []
        for ij in np.argsort(lengths,axis=None):
            i,j = np.unravel_index(ij,lengths.shape)
            if lengths[i,j]==0:
                cuts.append((i,j,None))
                continue
            chord = LineString([outer[i],inner[j]])
            if not chord.relate_pattern(piece,'1FF******'):
                continue
            for u,v,previous in cuts:
                if v==j or u==i or (previous and chord.crosses(previous)):
                    continue
                lines = [piece.boundary,chord]
                if previous:
                    lines.append(previous)
                network = geo.union_all(lines)
                faces = geo.get_parts(geo.polygonize(geo.get_parts(network)))
                faces = faces[geo.contains(piece,geo.point_on_surface(faces))]
                if len(faces)>1 and sum(p.area for p in faces)==piece.area:
                    for part in faces:
                        yield from simple_rings(part)
                    return
            cuts.append((i,j,chord))
    raise ValueError(f'Cannot open pavement hole at {piece.bounds}')


def lot_axes(shape):
    corners = np.asarray(shape.minimum_rotated_rectangle.exterior.coords)
    edges = np.diff(corners,axis=0)
    lengths = np.linalg.norm(edges,axis=1)
    i = lengths.argmax()
    u = edges[i]/lengths[i]
    v = edges[(i+1)%4]/lengths[(i+1)%4]
    return corners[i],u,v,lengths[i],lengths[(i+1)%4]


def pavement(city,patches,covered,light,ramp_sites,wear,*,ground=GROUND):
    """Only boundary squares need outlines. Interior squares have one land-use byte."""
    from city.terrain.finishes import (WALK_PAVERS, WOOD, EXPOSED, JOINT, WALK_ASPHALT,
                               WALK_SLAB, LOT_ASPHALT, NATURAL, BRICK, COURT_TAPE)
    from city.streets.network import CYCLE, PAVERS, GRAVEL
    # A wide apron can reach a neighbouring tile even when its centre
    # is several metres away. Both tiles must sample the same profile.
    ramps = ramp_index(ramp_sites)
    # A finish can overlap one part of a walk and only touch another.
    # Only polygons have surface area. Discard coincident lines and points
    # before the fixed-precision overlay, which requires a single dimension.
    patches = [(p,k) for shape,k in patches for p in parts(shape)]
    tree = geo.STRtree([p for p,k in patches])
    for key in range(city.columns*city.rows):
        origin = city.low+np.array([key%city.columns,key//city.columns])*TILE
        x,z = origin
        boundary = box(x,z,x+TILE,z+TILE)
        step = 5
        groups = defaultdict(list)
        for i in sorted(tree.query(boundary)):
            shape,kind = patches[i]
            groups[kind].append(shape)
        # Node all shared boundaries and grid cuts together. Clipping each
        # material independently would round its intersections differently.
        grid = np.arange(0,TILE+1,step)
        lines = [LineString([(x+i,z),(x+i,z+TILE)]) for i in grid]
        lines += [LineString([(x,z+i),(x+TILE,z+i)]) for i in grid]
        # Node the ramp wings with the same grid as every walk contour.
        # Elevation and collision are evaluated together at runtime.
        slopes = [ramp_sites[i] for i in sorted(ramps.query(boundary))]
        for slope in slopes:
            lines.extend(g.intersection(boundary) for g in ramp_contours(slope))
        sections = []
        for kind in (VOID,COURT_TAPE,STRIPE,YELLOW,TRACK,BIKE_LANE,CYCLE,BRICK,PAVERS,ROAD,GRAVEL,DRIVEWAY,
                     DOME,EXPOSED,JOINT,WALK_PAVERS,WOOD,WALK_SLAB,WALK_ASPHALT,NATURAL,WALK,LOT_ASPHALT,GROUND_CONCRETE,DECK,SAND,WATER,VERGE,LAWN):
            if groups[kind]:
                # Exact overlay preserves islands that touch the tile edge.
                # Fast rectangle clipping can leave orphaned interior rings.
                clipped = geo.intersection(groups[kind],boundary,grid_size=PLAN_UNIT)
                section = geo.union_all(clipped,grid_size=PLAN_UNIT)
                sections.append((GROUND_CONCRETE if kind==DRIVEWAY else kind,section))
                lines.extend(p.boundary for p in parts(section))
        network_lines = geo.union_all(lines,grid_size=PLAN_UNIT)
        pieces = geo.get_parts(geo.polygonize(geo.get_parts(network_lines)))
        centers = geo.point_on_surface(pieces)
        kinds = np.full(len(pieces),ground,dtype='u1')
        for kind,section in reversed(sections):
            geo.prepare(section)
            kinds[geo.covers(section,centers)] = kind
        full = (geo.area(pieces)==step*step)&(geo.get_num_coordinates(pieces)==5)
        ij = ((geo.get_coordinates(centers[full])-origin)//step).astype(int)
        cover_grid = np.full((TILE//step,TILE//step),255,dtype='u1')
        cover_grid[ij[:,1],ij[:,0]] = kinds[full]
        contours = bytearray()
        count = 0
        if sum(geo.area(pieces)) != TILE*TILE:
            raise ValueError(f'Incomplete street cover in cell {key}')
        for piece,kind in zip(pieces[~full],kinds[~full]):
            for ring in simple_rings(piece):
                points = np.rint((np.asarray(ring.exterior.coords[:-1])-origin)/PLAN_UNIT).astype('<u2')
                if ring.exterior.is_ccw:
                    points = points[::-1]
                contours.extend(struct.pack('<BH',kind,len(points)))
                contours.extend(points.tobytes())
                count += 1
        axes = sorted(wear.streets.query(boundary,predicate='dwithin',distance=wear.reach)) if wear else []
        stamps = sorted(wear.index.query(boundary,predicate='intersects')) if wear else []
        signs = city.signs[key]
        nearby = sorted(covered.index.query(boundary))
        data = bytearray(struct.pack('<B6H',step,count,len(axes),len(stamps),len(signs),len(nearby),len(slopes)))
        for slope in slopes:
            data.extend(struct.pack('<5f',*slope))
        data.extend(cover_grid.tobytes())
        data.extend(contours)
        for i in axes:
            data.extend(struct.pack('<6fB2f',*wear.origin[i],*wear.end[i],*wear.across[i],
                                    int(wear.lanes[i]),*wear.sidewalks[i]))
        for i in stamps:
            _,kind,center,uv = wear.stamps[i]
            data.extend(struct.pack('<B6f',kind,*center,*uv.T.ravel()))
        for x,y,z,boards in signs:
            data.extend(struct.pack('<3fH',x,y,z,len(boards)))
            for tx,tz,dx,dz,code,text in boards:
                data.extend(struct.pack('<4fhH',tx,tz,dx,dz,code,len(text)))
                data.extend(text)
        for i in nearby:
            p = covered.lights[i].plan
            n,samples = covered.samples(i)
            data.extend(struct.pack('<5fH',*p.left,*p.along,p.width,n))
            data.extend(samples)
        u,v = origin-city.low
        data.extend(light[v:v+101,u:u+101].tobytes())
        yield pack(data)
        if key%600==599:
            print('survey cells',key+1,flush=True)


def write_terrain(output,city,buildings,patches,covered,ramps=(),wear=None,*,ground=GROUND):
    light = ground_visibility(city.low,buildings)
    packets = list(pavement(city,patches,covered,light,ramps,wear,ground=ground))
    relief = pack(city.field.astype('<i2').tobytes())
    with (output/'terrain.plan').open('wb') as f:
        f.write(struct.pack(f'<4siiI{len(packets)}I',b'VTP4',*city.low,len(relief),*map(len,packets)))
        f.write(relief)
        f.writelines(packets)
