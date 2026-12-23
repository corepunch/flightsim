"""Partition district building footprints into disjoint lots."""
import numpy as np
import shapely as geo
from shapely.geometry.polygon import orient

from city.survey import FRAME
from city.streets.network import right
from city.terrain.mesh import GRID, parts


# Allow the far end of a skewed wall to recede beyond the normal setback.
SETBACK = 8.
TAPER = 14.


def street_edges(start,basis,length,depth,road,walk):
    """Find the sides of a continuous row backed by a street sidewalk."""
    def reach(a,b,out):
        # Sample both ends and the middle. Count only the walk adjoining
        # the curb, so a separate footpath cannot shorten the setback.
        distances = []
        for point in (a,(a+b)/2,b):
            ray = geo.LineString([point,point+out*(TAPER+15)])  # maximum profile walk is 15 m
            curb = ray.intersection(road)
            if curb.is_empty:
                return False
            edge = geo.Point(point).distance(curb)
            approach = geo.LineString([point,point+out*edge]).intersection(walk)
            strip = next((p for p in geo.get_parts(approach) if p.length>=.5 and p.dwithin(curb,.01)),None)
            if strip is None:
                return False
            distances.append(edge-strip.length)
        return min(distances)<=SETBACK and max(distances)<=TAPER

    along,into = basis
    end = start+along*length
    return (reach(start,end,-into),reach(start,start+into*depth,-along),
            reach(end,end+into*depth,along))


def fit_lot(coords,start,basis,public,reserved,*,front,left,right,frame=FRAME):
    """Sweep the street sides of a lot to the block boundary, retaining its rear wings."""
    original = geo.Polygon(start+coords@basis)
    if not (front or left or right):
        return original
    # Leave invalid authored footprints intact for the district validator.
    if not frame.covers(original) or public.intersection(original).area>.001:
        return original

    def sweep(lot,axis,limit):
        # Project each edge straight out. The union fills recessed bays on
        # this side only, leaving the neighbouring lot and service slots alone.
        ring = np.asarray(lot.exterior.coords)
        projected = ring.copy()
        projected[:,axis] = limit
        pieces = [geo.Polygon([a,b,d,c]) for a,b,c,d in zip(ring,ring[1:],projected,projected[1:])
                  if a[1-axis]!=b[1-axis]]
        return geo.union_all([lot,*pieces]).simplify(1e-8)

    lot = geo.Polygon(coords)
    if front:
        lot = sweep(lot,1,-TAPER)
    if left:
        lot = sweep(lot,0,coords[:,0].min()-TAPER)
    if right:
        lot = sweep(lot,0,coords[:,0].max()+TAPER)
    envelope = geo.Polygon(start+np.asarray(lot.exterior.coords)@basis)
    # Keep only the part on this block, even across a narrow lane.
    for part in geo.get_parts(envelope.difference(public).intersection(frame)):
        if part.geom_type!='Polygon' or not part.contains(original.representative_point()):
            continue
        if part.interiors or (reserved is not None and part.intersection(reserved).area>.001):
            return original
        outline = np.asarray(orient(part.simplify(1e-7),sign=1).exterior.coords)[:-1]
        # The longest forward-facing segment owns the entrance at a bend.
        delta = np.roll(outline,-1,axis=0)-outline
        first = np.argmax(delta@basis[0])
        return geo.Polygon(np.roll(outline,-first,axis=0))
    return original


def parcels(source):
    """Node surveyed outlines together without trimming buildings to road buffers."""
    polygons,levels = [],[]
    for footprint,heights in source:
        for piece in parts(geo.set_precision(footprint,GRID)):
            polygons.append(piece)
            levels.append(heights)
    shapes = np.array(polygons)
    tree = geo.STRtree(shapes)
    linework = geo.union_all(geo.boundary(shapes),grid_size=GRID)
    faces = geo.get_parts(geo.polygonize(geo.get_parts(linework)))
    owner = {}
    a,b = tree.query(geo.point_on_surface(faces),predicate='within')
    for i,j in zip(a,b):
        if i not in owner or levels[j] > levels[owner[i]]:
            owner[i] = j
    result = []
    for i,j in sorted(owner.items()):
        if faces[i].area >= .5:
            result.append((orient(faces[i],sign=1),*levels[j]))
    return result


def verify_footprints(polys):
    geoms = np.asarray(polys)
    a,b = geo.STRtree(geoms).query(geoms,predicate='intersects')
    use = a < b
    # Covers exact duplicates, containment and partial overlaps.
    conflicts = geo.relate_pattern(geoms[a[use]],geoms[b[use]],'T********')
    if conflicts.any():
        raise ValueError(f'{conflicts.sum()} intersecting building interiors')
    print(f'{len(geoms)} disjoint building parts, {use.sum()} touching pairs',flush=True)


def street_corner(shape,road,walk,seed,*,radius=4.):
    """Trim only exterior convex corners adjoining two genuine street faces.

    Stable coordinate-based randomness leaves many square, bevels others,
    and rounds the remainder with a handful of broad facade segments.
    Rear wings, party walls and single-sided street frontage are untouched.
    Return the removed area so it can become the pedestrian plaza.
    """
    if shape.interiors:
        return shape,geo.Polygon(),[]
    shape=orient(shape,sign=1)
    ring=np.asarray(shape.exterior.coords)[:-1]
    result=[]
    treatments=[]
    # The frontage must meet a pedestrian walk; do not make chamfers at a
    # private garden or inside the block.
    def faces(p,out):
        if walk.distance(geo.Point(p))>.15:
            return False
        ray=geo.LineString([p+out*.05,p+out*14])
        hit=ray.intersection(road)
        if hit.is_empty:
            return False
        gap=geo.Point(p).distance(hit)
        return ray.intersection(walk).length>=gap-.15
    for i,p in enumerate(ring):
        a,b=ring[i-1]-p,ring[(i+1)%len(ring)]-p
        la,lb=np.linalg.norm(a),np.linalg.norm(b)
        if min(la,lb)<8:
            result.append(p); continue
        u,v=a/la,b/lb
        cosine=u@v
        if (-u[0]*v[1]+u[1]*v[0])<=0 or abs(cosine)>.25 or not (faces(p+u*3,right(u)) and faces(p+v*3,-right(v))):
            result.append(p); continue
        code=(round(p[0]*32)*73856093 ^ round(p[1]*32)*19349663 ^ seed*83492791)&0xffffffff
        choice=code%5
        if choice>=3:
            result.append(p); continue
        reach=min(radius*(.82+(code>>8)%30/100),la*.25,lb*.25)
        if reach<2.2:
            result.append(p); continue
        ends=p+np.array([u,v])*reach
        if choice==0:
            result.extend(ends); treatments.append('bevel')
        else:
            center=p+(u+v)*reach/(1+cosine)
            r=reach*np.sqrt((1-cosine)/(1+cosine))
            rays=np.linspace(*ends,4)-center
            arc=center+r*rays/np.linalg.norm(rays,axis=1)[:,None]
            arc[[0,-1]]=ends
            result.extend(arc); treatments.append('round')
    if not treatments:
        return shape,geo.Polygon(),[]
    new=geo.Polygon(result)
    if not new.is_valid or not shape.buffer(1e-7).covers(new) or new.area<shape.area*.8:
        return shape,geo.Polygon(),[]
    return new,shape.difference(new),treatments
