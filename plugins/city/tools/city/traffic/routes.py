"""Directed through routes and sidewalk patrols for playable surveys. Coordinates are east, south."""
from collections import Counter, defaultdict
from dataclasses import dataclass
import heapq

import numpy as np
import shapely as geo
from shapely.ops import substring

from city.survey import FRAME
from city.streets.network import axis


@dataclass
class Lane:
    line: geo.LineString
    name: str
    offset: float
    speed: float
    hourly: float
    divided: bool


def directions(direction,lanes,width):
    """Use the innermost through lane in each permitted direction."""
    spacing = width/lanes
    if direction:
        yield direction,0. if lanes%2 else spacing/2
    else:
        yield 1,spacing/2
        yield -1,spacing/2


def street_edges(streets):
    ways = [(line,t) for g,t in streets for line in geo.get_parts(g) if line.geom_type=='LineString']
    nodes = Counter(p for g,_ in ways for p in g.coords)
    for way,t in ways:
        points = list(way.coords)
        splits = [i for i,p in enumerate(points) if i in (0,len(points)-1) or nodes[p]>1]
        for a,b in zip(splits,splits[1:]):
            line = geo.LineString(points[a:b+1])
            if line.length>=.05:
                yield line,t


def through_routes(edges,frame):
    """Find continuous trips between map edges. Shared vertices are the only turns."""
    links = defaultdict(list)
    for i,edge in enumerate(edges):
        links[edge.line.coords[0]].append(i)
    for start in sorted(links):
        if frame.boundary.distance(geo.Point(start))>.01:
            continue
        seen = set()
        queue = [(0,[i]) for i in links[start]]
        while queue:
            cost,path = heapq.heappop(queue)
            i = path[-1]
            if i in seen:
                continue
            seen.add(i)
            current = edges[i]
            end = current.line.coords[-1]
            if frame.boundary.distance(geo.Point(end))<.01:
                if geo.Point(start).distance(geo.Point(end))>230:
                    yield path
                continue
            u = axis(current.line,current.line.length)
            for j in links.get(end,()):
                if j in seen:
                    continue
                dest = edges[j]
                cosine = u @ axis(dest.line,0)
                if cosine<-.55:
                    continue
                penalty = 50*(1-cosine)+60*(dest.name!=current.name)
                heapq.heappush(queue,(cost+dest.line.length+penalty,path+[j]))


def lane_samples(path,clear,preferred):
    # At islands and junctions the street axis can cross a curb. Sample legal
    # positions on the same side of the axis for open or closed itineraries.
    rows = []
    for edge in path:
        g = edge.line
        points = geo.get_coordinates(geo.line_interpolate_point(g,np.linspace(0,g.length,max(2,int(g.length/2)+1))))
        u = np.gradient(points,axis=0)
        right = u[:,::-1]*[-1,1]/np.maximum(.001,np.linalg.norm(u,axis=1)[:,None])
        shifts = edge.offset+np.array([0,.35,-.35,.7,-.7,1.05,-1.05,1.4,-1.4,1.75,-1.75,2.1,-2.1,2.45,-2.45,2.8,-2.8])
        if edge.divided:
            shifts = shifts[shifts>=1.12]
        options = points[:,None,:]+right[:,None,:]*shifts[None,:,None]
        valid = geo.contains_xy(preferred,options[:,:,0],options[:,:,1])
        missing = ~valid.any(axis=1)
        valid[missing] = geo.contains_xy(clear,options[missing,:,0],options[missing,:,1])
        chosen = options[np.arange(len(points)),valid.argmax(axis=1)]
        rows.extend(chosen[valid.any(axis=1)])
    return rows


def track(path,clear,preferred,boundary,frame,*,portals=True):
    rows=lane_samples(path,clear,preferred)
    if len(rows)<10:
        return
    pts = np.array(rows)
    if np.linalg.norm(np.diff(pts,axis=0),axis=1).max()>10:
        return
    centerline = geo.LineString(pts)
    pts = geo.get_coordinates(geo.line_interpolate_point(centerline,np.linspace(0,centerline.length,int(centerline.length/1.6))))
    for _ in range(22):
        pts[1:-1] = (pts[:-2]+pts[1:-1]*2+pts[2:])/4
    # Smooth within the carriageway, projecting bends back inside the clearance envelope.
    pts = geo.get_coordinates(geo.segmentize(geo.LineString(pts),.65))
    for _ in range(5):
        pts[1:-1] = (pts[:-2]+pts[1:-1]*2+pts[2:])/4
        outside = ~geo.contains_xy(preferred,pts[:,0],pts[:,1])
        if outside.any():
            q = geo.points(pts[outside])
            target = boundary.geometries[boundary.nearest(q)]
            shift = geo.get_coordinates(geo.shortest_line(q,target))[1::2]-pts[outside]
            pts[outside] += shift*.72
    line = geo.LineString(pts)
    if not line.is_simple or (portals and max(frame.boundary.distance(geo.Point(q)) for q in (pts[0],pts[-1]))>10):
        return
    line = (substring(line,2,line.length-2) if portals else line).simplify(.05)
    if clear.covers(line):
        return line


def continuous(surface):
    # Reprojection leaves sub-millimetre seams between adjacent polygon edges.
    # Close those seams only in the routing mask, never alter the source mesh.
    return surface.buffer(.001,quad_segs=1).buffer(-.001,quad_segs=1)


def through_flows(edges,surface,dedicated,*,default_spacing=78,frame=FRAME,activity=None):
    clear = surface.buffer(-1.06,quad_segs=3)
    preferred = surface.buffer(-1.30,quad_segs=3)
    geo.prepare(preferred)
    boundary = geo.STRtree([geo.LineString([a,b]) for ring in geo.get_rings(geo.get_parts(preferred))
                            for a,b in zip(ring.coords,ring.coords[1:])])
    geo.prepare(clear)
    def fit(path):
        journey = [edges[i] for i in path]
        line = track(journey,clear,preferred,boundary,frame)
        if line is None: return
        # A cycle track may cross the carriageway, never follow it as a car lane.
        if any(g.length>5 for g in geo.get_parts(line.intersection(dedicated))): return
        speed = min(e.speed for e in journey)
        hourly = max(e.hourly for e in journey)
        spacing = max(54,3600*speed/hourly) if hourly else default_spacing
        print('Flow',round(line.length),list(dict.fromkeys(e.name for e in journey)))
        points = geo.get_coordinates(geo.segmentize(line,5)).round(3)
        return dict(points=points.tolist(),speed=speed,spacing=spacing)

    if frame.bounds[2]-frame.bounds[0]>1000:
        from itertools import chain
        from city.traffic.region import via_streets, coverage_routes
        return coverage_routes(edges,chain(through_routes(edges,frame),via_streets(edges,frame)),fit,activity)
    paths = sorted(through_routes(edges,frame),key=lambda path:
                   (len(set(edges[i].name for i in path)),-sum(edges[i].line.length for i in path)))
    used = set()
    routes = []
    for path in paths:
        if path[0] in used or sum(edges[i].line.length for i in path if i in used)>65:
            continue
        row=fit(path)
        if row is None: continue
        used.update(path)
        routes.append(row)
    return routes


def authored_patrols(lines,anchors):
    """Reserve exact authored endpoints on one already clear mapped footway.

    Remote scene clutter may change the length of a sidewalk's remaining
    segments, and therefore the procedural sample centres. Mission identities
    must not move with those centres. Never bridge a clipped-away obstruction
    or draw a straight shortcut between two merely nearby endpoints.
    """
    requests=defaultdict(list)
    if not anchors:return requests
    candidates=geo.STRtree(lines)
    for slot,ends in sorted(anchors.items(),key=lambda row:int(row[0])):
        a,b=map(geo.Point,ends);matches=[]
        near=set(candidates.query(a,predicate='dwithin',distance=.035)) & set(candidates.query(b,predicate='dwithin',distance=.035))
        for i in sorted(near):
            line=lines[i]
            start,end=line.project(a),line.project(b)
            if abs(end-start)<8:continue
            part=substring(line,start,end)
            if part.geom_type=='LineString':matches.append((part.length,i,(start+end)/2,part))
        if not matches:
            raise ValueError(f'No clear mapped sidewalk for authored patrol {slot}: {ends}')
        _,i,center,part=min(matches,key=lambda row:(row[0],row[1]))
        requests[i].append((center,part))
    return requests


def walks(square,obstacles,*,anchors=None):
    """Clip mapped footways and keep only crossings that reach a sidewalk at both ends."""
    sidewalk = continuous(square.walk)
    zebra = geo.union_all([g for g,_ in square.crossings])
    paths = defaultdict(list)
    for _,g,t in square.survey.ways:
        if t.get('highway')!='footway' or t.get('layer','0')!='0' or t.get('foot',t.get('access')) in ('no','private'):
            continue
        paths[t.get('footway')].append(g)
    # Keep patrols far enough from fixtures for a walking shoulder and a turn.
    index = geo.STRtree(obstacles)
    def clipped(lines,area):
        for line in geo.get_parts(geo.line_merge(geo.MultiLineString(lines))):
            route = line.intersection(area)
            near = index.query(route,predicate='dwithin',distance=.65)
            if len(near):
                route = route.difference(geo.union_all(geo.buffer(index.geometries[near],.65)))
            for path in geo.get_parts(route):
                if path.geom_type=='LineString' and path.length>=8:
                    yield path

    way = sidewalk.buffer(-.48,quad_segs=2)
    routes = []
    def add(segment):
        points = geo.get_coordinates(geo.segmentize(segment.simplify(.04),2.5)).round(3)
        routes.append(np.concatenate([points,points[-2:0:-1]]).tolist())

    clear=list(clipped(paths['sidewalk'],way))
    reserved=authored_patrols(clear,anchors)
    for line_id,line in enumerate(clear):
        n=max(1,round(line.length/38)) if line.length>=14 else 0
        centers=[line.length*(i+.5)/n for i in range(n)]
        segments=[substring(line,max(0,center-27),min(line.length,center+27)) for center in centers]
        # The nearest ordinary patrol is the reserved one, not a duplicate.
        # Keep all other procedural segments in their previous relative order.
        available=set(range(n))
        for center,part in reserved[line_id]:
            if available:
                i=min(available,key=lambda i:(abs(centers[i]-center),i));available.remove(i);segments[i]=part
            else:segments.append(part)
        for segment in segments:add(segment)
    if anchors:print('Reserved authored sidewalk patrols',sum(len(rows) for rows in reserved.values()),flush=True)

    count = len(routes)
    # Crossing ways can end at the kerb. Extend only the approach, within
    # mapped pedestrian area, so the turn-around is clear of moving traffic.
    allowed = continuous(sidewalk.union(zebra)).buffer(-.52,quad_segs=2)
    stripes = geo.STRtree([g for g,_ in square.crossings])
    served = set()
    def connect(line):
        for segment in clipped([line],allowed):
            if not all(way.covers(geo.Point(p)) for p in (segment.coords[0],segment.coords[-1])):
                continue
            crossed = {i for i in stripes.query(segment,predicate='intersects')
                       if segment.intersection(stripes.geometries[i]).length>3}
            if crossed-served:
                add(segment)
                served.update(crossed)

    for crossing in geo.get_parts(geo.line_merge(geo.MultiLineString(paths['crossing']))):
        if not crossing.intersects(zebra):
            continue
        pts = geo.get_coordinates(crossing)
        connect(geo.LineString(np.vstack([pts[0]-axis(crossing,0)*5,pts,pts[-1]+axis(crossing,crossing.length)*5])))

    # Some footway axes miss the paint. The crossing polygon
    # supplies a centreline when it connects two clear pedestrian areas.
    for i,g in enumerate(stripes.geometries):
        if i in served or g.area==0:
            continue
        edges = np.diff(geo.get_coordinates(g.minimum_rotated_rectangle),axis=0)
        lengths = np.linalg.norm(edges,axis=1)
        if max(lengths)<1.25*min(lengths):
            continue
        reach = edges[lengths.argmax()]*(.5+5/max(lengths))
        center = np.array(g.centroid.coords[0])
        connect(geo.LineString([center-reach,center+reach]))
    print('Sidewalk patrols',count,'crossing patrols',len(routes)-count)
    return routes
