"""Certified solid-free, dry-side landing disks at two-lane signed crossings.

A disk is only a local recovery envelope on the *existing* public sidewalk.
It creates no pedestrian node, graph edge, destination, gate or preferred
route. A tight or blocked curb remains unchanged.
"""
import math
import shapely as geo
from city.traffic.routes import continuous

MIN_RADIUS=1.34 # two 64cm body separations with planning margin
MAX_RADIUS=2.35 # the existing native retreat separation radius

def certify(graph,walk,road,solids,controls):
    signed={int(w) for row in controls for w in row.get('walks',())}
    reserved=set(graph.get('reservedWalks',()))
    nodes=sorted({int(i) for a,b,w,flags in graph['edges']
                  if w in signed-reserved and (flags&3)==3 for i in (a,b)})
    if not nodes:return []
    safe=continuous(walk).buffer(-.38,quad_segs=2).difference(continuous(road).buffer(.38,quad_segs=2))
    if safe.is_empty:return []
    geo.prepare(safe);blockers=geo.STRtree(solids);boundary=safe.boundary
    rows=[]
    for i in nodes:
        point=geo.Point(graph['nodes'][i])
        if not safe.covers(point):continue
        obstacle=blockers.nearest(point)
        distance=math.inf if obstacle is None else blockers.geometries[obstacle].distance(point)-.38
        # Boundary distance certifies the whole disk, not a few sampled
        # points or the inscribed polygon of a drawn circle.
        radius=math.floor(100*min(MAX_RADIUS,boundary.distance(point)-.02,distance-.02))/100
        if radius<MIN_RADIUS:continue
        if not safe.covers(point.buffer(radius,quad_segs=12)) or blockers.query(point,predicate='dwithin',distance=radius+.38).size:continue
        rows.append([i,round(radius,2)])
    return rows
