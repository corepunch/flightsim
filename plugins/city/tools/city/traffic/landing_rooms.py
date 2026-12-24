"""Small physically certified local recovery rooms at actual signed curbs.

A landing is often an L-shaped elbow: its graph anchor is deliberately
near the inside corner, not the center of the usable sidewalk. Pack a
bounded connected cover of true inscribed circles, never a fake enlarged
anchor circle. These permissions add no pedestrian node, graph edge,
landing reservation, signal phase, or preferred route.
"""
import math
import shapely as geo
from city.traffic.routes import continuous

RADIUS=2.35  # existing native retreat radius
WIDE=1.34    # two body separations with planning margin
STEP=.68     # original directional passing lane offset
MIN_CONNECTOR=.34
MARGIN=.38
MAX_ROOMS=4

def certify(graph,walk,road,solids,controls):
    signed={int(w) for row in controls for w in row.get('walks',())}
    reserved=set(graph.get('reservedWalks',()))
    # Both original directional lanes and a lawful centerline lead to the
    # same physical landing. A passing room never authorizes a road crossing.
    nodes=sorted({int(i) for a,b,w,*_ in graph['edges']
                  if w in signed-reserved for i in (a,b)})
    if not nodes:return []
    safe=continuous(walk).buffer(-MARGIN,quad_segs=2).difference(continuous(road).buffer(MARGIN,quad_segs=2))
    if safe.is_empty:return []
    geo.prepare(safe);blockers=geo.STRtree(solids);rows=[]
    for i in nodes:
        x,z=map(float,graph['nodes'][i]);origin=geo.Point(x,z)
        if not safe.covers(origin):continue
        extent=2*RADIUS+.5
        local=safe.intersection(geo.box(x-extent,z-extent,x+extent,z+extent))
        parts=[p for p in geo.get_parts(local) if p.geom_type=='Polygon' and p.covers(origin)]
        if len(parts)!=1:continue
        patch=parts[0];boundary=patch.boundary;geo.prepare(patch)
        candidates={}
        for dx in range(-3,4):
            for dz in range(-3,4):
                if math.hypot(dx*STEP,dz*STEP)>RADIUS:continue
                center=(round(x+dx*STEP,3),round(z+dz*STEP,3));point=geo.Point(center)
                if not patch.covers(point):continue
                obstacle=blockers.nearest(point)
                distance=math.inf if obstacle is None else blockers.geometries[obstacle].distance(point)-MARGIN
                # Boundary distance certifies the full circle. The polygon
                # approximation below is only a deterministic cover score.
                radius=math.floor(100*min(RADIUS,boundary.distance(point)-.02,distance-.02))/100
                if radius<MIN_CONNECTOR:continue
                disk=point.buffer(radius,quad_segs=12)
                if not patch.covers(disk) or blockers.query(point,predicate='dwithin',distance=radius+MARGIN).size:continue
                candidates[dx,dz]=(center,radius,disk)
        if (0,0) not in candidates or not any(r>=WIDE for _,r,_ in candidates.values()):continue
        anchor=candidates.pop((0,0));chosen=[anchor];cover=anchor[2]
        while candidates and len(chosen)<MAX_ROOMS:
            choices=[]
            for key,(c,r,disk) in candidates.items():
                # Real overlap at least the existing .12m connector sample
                # spacing. Never fit a disconnected shoulder across an obstacle.
                if not any(math.dist(c,q)<=r+s-.12 for q,s,_ in chosen):continue
                gain=disk.difference(cover).area
                choices.append((-gain,-r,math.hypot(*key),key))
            if not choices:break
            score,_,_,key=min(choices)
            if -score<STEP*STEP:break
            item=candidates.pop(key);chosen.append(item);cover=cover.union(item[2])
        if not any(r>=WIDE for _,r,_ in chosen):continue
        rows.append([i,[[*c,round(r,2)] for c,r,_ in chosen]])
    return rows
