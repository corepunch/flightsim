"""Resolve address entrances and their paved connections against the whole block."""
from dataclasses import dataclass
import numpy as np
import shapely as geo
from shapely.geometry.polygon import orient
from shapely.ops import nearest_points

from city.survey import FRAME
from city.streets.network import right


@dataclass(frozen=True)
class Entry:
    point: object
    inward: np.ndarray
    path: object
    score: float
    centerline: object | None = None


def candidates(shape,walk,obstacles,road,garages=(),*,preferred=None,frame=FRAME):
    """Find a real outward pedestrian connection, never through a party wall.

    Use a 1.8 m minimum clear route where space permits. A 15 cm strip at the
    wall is sampled outside the parcel to avoid floating-point party walls.
    Prefer a normal entry with a short, straight connection, then oblique links.
    """
    coords = np.array(orient(shape,sign=1).exterior.coords)
    for a,b in zip(coords,coords[1:]):
        width = np.linalg.norm(b-a)
        if width<2.4:
            continue
        u = (b-a)/width
        inward = right(u)
        for f in (.5,.25,.75):
            at = a+(b-a)*f
            if min(f,1-f)*width<1.0 or any(geo.Point(at).distance(geo.Point(g))<3.6 for g in garages):
                continue
            door = geo.Point(at)
            start = at-inward*.15
            sample = geo.Point(start)
            if not frame.covers(sample) or obstacles.intersects(sample) or road.intersects(sample):
                continue
            # The target should be away from the wall, not the opposite side
            # of the building. A normal ray is the common urban case.
            targets=[]
            if walk.covers(sample):
                targets.append(geo.Point(start))
            else:
                ray=geo.LineString([start,at-inward*100])
                hit=ray.intersection(walk)
                if not hit.is_empty:
                    targets.append(nearest_points(sample,hit)[1])
                hit=nearest_points(sample,walk)[1]
                delta=np.array(hit.coords[0])-at
                if delta@(-inward)>.3*np.linalg.norm(delta):
                    targets.append(hit)
            for target in targets:
                end=np.array(target.coords[0])
                centerline=geo.LineString([at,end])
                if np.linalg.norm(end-start)<.03:
                    path=geo.Polygon()
                else:
                    path=centerline.buffer(.9,cap_style='flat',join_style='mitre').difference(shape)
                    # Reject slivers of walk through the road or another lot.
                    if road.intersection(path).area>.005 or obstacles.intersection(path).area>.005 or not frame.buffer(1e-6).covers(path):
                        continue
                distance=door.distance(target)
                score=distance + (0 if preferred is None else 3*(1-max(0,float(u@preferred)))) + abs(f-.5)*2
                yield Entry(door,inward,path,score,centerline)


def choose_entry(shape,walk,obstacles,road,garages=(),*,preferred=None,frame=FRAME):
    return (min(candidates(shape,walk,obstacles,road,garages,preferred=preferred,frame=frame),key=lambda p:p.score,default=None)
            or routed_entry(shape,walk,obstacles,road,garages,preferred=preferred,frame=frame))


def routed_entry(shape,walk,obstacles,road,garages=(),*,preferred=None,frame=FRAME):
    """For a setback lot screened by its neighbours, route around their corners.

    Search only the local 110 m neighbourhood and use a visibility graph on
    1.05 m buffered obstacle vertices. The same 1.8 m strip is emitted as paving.
    """
    import heapq
    from itertools import count
    local = shape.buffer(110).intersection(frame)
    blocked = geo.union_all([obstacles.intersection(local),shape,road.intersection(local)])
    expanded = blocked.buffer(1.05,join_style='mitre')
    target = walk.intersection(local).difference(expanded)
    if target.is_empty:
        return None
    # Include the target boundary's nearest points to every visibility node.
    corners = [p for p in geo.get_coordinates(expanded.boundary) if local.covers(geo.Point(p))]
    coords=np.array(orient(shape,sign=1).exterior.coords)
    starts=[]
    for a,b in zip(coords,coords[1:]):
        width=np.linalg.norm(b-a)
        if width<2.4: continue
        u=(b-a)/width; inward=right(u)
        for f in (.5,.25,.75):
            at=a+f*(b-a)
            if min(f,1-f)*width<1.0 or any(geo.Point(at).distance(geo.Point(g))<3.6 for g in garages): continue
            start=at-inward*1.25
            lead=geo.LineString([at,start]).buffer(.9,cap_style='flat').difference(shape)
            if not local.covers(lead) or obstacles.intersection(lead).area>.005 or road.intersection(lead).area>.005 or expanded.contains(geo.Point(start)): continue
            starts.append((at,inward,start,lead))
    if not starts: return None
    # Only the nearest relevant corners; this is a fallback, not global routing.
    center=np.array(shape.centroid.coords[0])
    corners=sorted(corners,key=lambda q:np.linalg.norm(q-center))[:120]
    nodes=[s[2] for s in starts]+corners
    end=len(nodes)
    links=[[] for _ in nodes]+[[]]
    # Interior crossing is forbidden, edge tangency is allowed.
    geo.prepare(expanded)
    def clear(a,b):
        line=geo.LineString([a,b]); return local.covers(line) and line.relate_pattern(expanded,'F********')
    for i,a in enumerate(nodes):
        dest=np.array(nearest_points(geo.Point(a),target)[1].coords[0])
        if clear(a,dest): links[i].append((float(np.linalg.norm(dest-a)),end,dest))
        for j in range(i):
            b=nodes[j]; dist=float(np.linalg.norm(a-b))
            if .01<dist<=65 and clear(a,b):
                links[i].append((dist,j,None)); links[j].append((dist,i,None))
    serial=count()
    queue=[(0.,next(serial),i,(i,),None) for i in range(len(starts))]
    heapq.heapify(queue); seen=set()
    while queue:
        cost,_,i,indices,dest=heapq.heappop(queue)
        if i in seen: continue
        seen.add(i)
        if i==end:
            at,inward,_,lead=starts[indices[0]]
            centerline=geo.LineString([at,*[nodes[k] for k in indices[:-1]],dest])
            path=centerline.buffer(.9,cap_style='flat',join_style='mitre').difference(shape)
            if obstacles.intersection(path).area<=.005 and road.intersection(path).area<=.005 and frame.covers(path):
                return Entry(geo.Point(at),inward,path,cost,centerline)
            return None
        for distance,j,q in links[i]:
            if j not in seen: heapq.heappush(queue,(cost+distance,next(serial),j,indices+(j,),q))
    return None
