"""Raised walks and the curb that follows them.

A street sidewalk and a path are ribbons. Each nearby wall adds one
rectangle, and two adjoining walls add the quad that closes their corner.
The union is one surface. Its outer edge is the curb, and cracks inside
it are filled.
"""
import numpy as np
import shapely as geo
from shapely.ops import nearest_points

from city.streets.network import axis, right
from city.survey import FRAME


APRON = 3.0
PATH_REACH = 14.0
HOLE = 4.0


def _outward(a,b,ccw):
    """Unit normal pointing out of the lot. `a` and `b` follow its ring."""
    edge = b-a
    length = float(np.linalg.norm(edge))
    normal = right(edge/length)
    return -normal if ccw else normal


def _rectangle(a,b,normal,depth):
    return geo.Polygon([a,b,b+normal*depth,a+normal*depth])


def _corner(point,left,right):
    quad = geo.Polygon([point,point+left,point+left+right,point+right])
    if not quad.is_valid or quad.area<0.02:
        return None
    return quad


def _key(point):
    return (round(float(point[0]),5),round(float(point[1]),5))


def _wall_rectangles(footprints,target,road,limit,depth_of):
    """One rectangle per wall whose whole length stands within `limit`."""
    extras,ends = [],{}
    for shape in footprints:
        for part in geo.get_parts(shape):
            if part.geom_type!='Polygon':
                continue
            ring = part.exterior
            ccw = ring.is_ccw
            coords = list(ring.coords)
            for a,b in zip(coords,coords[1:]):
                a,b = np.asarray(a,dtype=float),np.asarray(b,dtype=float)
                if np.linalg.norm(b-a)<0.5:
                    continue
                da,db = target.distance(geo.Point(a)),target.distance(geo.Point(b))
                if not (0.05<da<=limit and 0.05<db<=limit):
                    continue
                normal = _outward(a,b,ccw)
                mid = (a+b)/2
                # The apron belongs on the side that faces the walk. Stop at
                # the walk so the test does not run on into the roadway.
                probe = geo.LineString([mid+normal*0.05,mid+normal*(limit+0.5)])
                hit = probe.intersection(target)
                if hit.is_empty:
                    continue
                bridge = geo.LineString([mid,nearest_points(geo.Point(mid),hit)[1]])
                if bridge.intersection(road).length>0.05:
                    continue
                depth = depth_of(da,db)
                if depth<=0.05:
                    continue
                extras.append(_rectangle(a,b,normal,depth))
                offset = normal*depth
                for end in (a,b):
                    ends.setdefault(_key(end),[]).append(offset)
    for key,offsets in ends.items():
        if len(offsets)!=2:
            continue
        quad = _corner(np.asarray(key,dtype=float),offsets[0],offsets[1])
        if quad is not None:
            extras.append(quad)
    return extras


def _solid(surface,clip):
    """Merge the pieces, drop scraps and fill cracks smaller than a step."""
    surface = geo.make_valid(surface)
    kept = []
    for part in geo.get_parts(surface):
        if part.geom_type!='Polygon' or part.area<0.3:
            continue
        holes = [ring for ring in part.interiors if geo.Polygon(ring).area>=HOLE]
        kept.append(geo.Polygon(part.exterior,holes))
    if not kept:
        return geo.Polygon()
    return geo.union_all(kept).difference(clip).intersection(FRAME)


def extend_pavement(walk,road,parks,footprints,limit=8.0):
    """Continue the raised walk from the profile strip up to a nearby wall.

    The profile width is the minimum. A wall set back by at most `limit`
    metres gets one rectangle of the same pavement. The quad between two
    such walls closes the corner, so the curb stays on the outer edge.
    """
    footprints = [p for p in footprints if p is not None and not p.is_empty]
    if not footprints or walk.is_empty:
        return walk
    blocked = geo.union_all([road,*parks,*footprints])

    def depth(da,db):
        # Overlap the existing walk by 2 cm so the union has one boundary.
        return max(da,db)+0.02

    extras = _wall_rectangles(footprints,walk,road,limit,depth)
    if not extras:
        return walk
    added = geo.union_all(extras).difference(blocked)
    return _solid(walk.union(added),road)


def path_sidewalks(survey,road,trails,bays):
    """A straight apron along each path-facing wall, and a link back to the path."""
    walls = [p for p,t in zip(survey.footprints.geometries,survey.tags) if t['building']!='industrial']
    blocked = geo.union_all([road,*survey.footprints.geometries,*[p for p,_ in survey.cover],
                             *[bay.approach(road) for bay in bays]])
    aprons = _wall_rectangles(walls,trails,road,PATH_REACH,lambda da,db: min(APRON,max(da,db)))
    apron = geo.union_all(aprons).difference(blocked).intersection(FRAME) if aprons else geo.Polygon()
    links = []
    for line,width in survey.paths:
        # A link about every 30 m. It starts on the path and runs 0.5 m
        # into the apron so the two raised surfaces share an edge.
        spans = round(line.length/30)
        for i in range(1,spans):
            d = line.length*i/spans
            center = np.array(line.interpolate(d).coords[0])
            across = right(axis(line,d))
            for side in (-1,1):
                ray = geo.LineString([center,center+across*side*(PATH_REACH+width/2)])
                hit = ray.intersection(apron)
                if hit.is_empty:
                    continue
                depth = geo.Point(center).distance(hit)
                if depth<=width/2:
                    continue
                strip = geo.LineString([center,center+across*side*(depth+0.5)]).buffer(1.25,cap_style='flat')
                if strip.disjoint(blocked) and FRAME.covers(strip):
                    links.append(strip)
    if apron.is_empty and not links:
        return geo.Polygon()
    return _solid(geo.union_all([apron,*links]),road)
