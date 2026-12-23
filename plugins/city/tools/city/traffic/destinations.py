"""Verified street-to-street trips between real vacant curb bays.

The routing graph is directed street sections joined only at mapped junctions.
Every retained bay has both incoming and outgoing trips. Connectors are
forward Bezier curves swept with the actual compact car footprint; no car
stops in the travel lane or gets teleported across town.
"""
from collections import defaultdict, Counter
from dataclasses import dataclass, replace
import heapq
import math

import numpy as np
import shapely as geo
from shapely.ops import substring
from city.streets.network import axis, right, rectangle
from city.traffic.routes import track, continuous

MAX_SITES = 48
MAX_TRIPS = 144
LOCAL_BUDGET = 24
MODEL_IDS = ('pico','cayo')

@dataclass(frozen=True)
class Stop:
    point: object
    forward: object
    edge: int
    station: float
    district: str
    purpose: str


def links(edges):
    start=defaultdict(list)
    for i,e in enumerate(edges):start[e.line.coords[0]].append(i)
    graph=[]
    for e in edges:
        u=axis(e.line,e.line.length);row=[]
        for j in start[e.line.coords[-1]]:
            turn=float(u@axis(edges[j].line,0))
            if turn<-.55:continue
            row.append((j,edges[j].line.length+35*(1-turn)+(25 if e.name!=edges[j].name else 0)))
        graph.append(row)
    return graph


def shortest(graph,a,b):
    """Dijkstra on complete directed lane sections; an edge may not be reused."""
    queue=[(0,(a,))];visited=set()
    while queue:
        weight,path=heapq.heappop(queue);i=path[-1]
        if i in visited:continue
        visited.add(i)
        if i==b:return path
        for j,cost in graph[i]:
            if j not in visited:heapq.heappush(queue,(weight+cost,path+(j,)))


def connector(start,end,u,v):
    span=float(np.linalg.norm(end-start));reach=max(1.,span*.38)
    a,b=start+reach*u,end-reach*v
    t=np.linspace(0,1,max(12,math.ceil(span/.48)+1))[:,None];s=1-t
    return s**3*start+3*s*s*t*a+3*s*t*t*b+t**3*end


def swept(points,surface,blocked,half):
    """Swept oriented car rectangle at sub-metre stations along connector."""
    if len(points)<2:return False
    tangent=np.gradient(points,axis=0);length=np.linalg.norm(tangent,axis=1)
    if min(length)<.001:return False
    u=tangent/length[:,None]
    for i in range(len(points)-1):
        step=np.linalg.norm(points[i+1]-points[i]);angle=math.acos(float(np.clip(u[i]@u[i+1],-1,1)))
        if angle>step/3.2:return False
    for p,d in zip(points,u):
        body=rectangle(p,d,half)
        if not surface.covers(body) or blocked.query(body,predicate='intersects').size:return False
    return True


def find_stops(edges,spaces,parked,road,blocked,half,zones,footprints,tags):
    occupied={tuple(row[0][:2]) for row in parked};lines=geo.STRtree([e.line for e in edges]);stops=[]
    occupancy=Counter();buckets=defaultdict(list)
    for row in spaces:
        if tuple(row[0][:2]) not in occupied:
            cell=tuple(np.floor(np.asarray(row[0][:2])/220).astype(int));buckets[cell].append(row)
    def priority(cell):
        center=(np.asarray(cell)+.5)*220
        nearby=footprints.query(geo.Point(center),predicate='dwithin',distance=170)
        floor_sum=sum(int(tags[i].get('building:levels',1)) for i in nearby)
        return (-int(floor_sum>=35), (cell[0]*73856093 ^ cell[1]*19349663)&0x7fffffff)
    cells=sorted(buckets,key=priority)
    for rows in buckets.values():rows.sort(key=lambda r:(round(r[0][0]*31)^round(r[0][1]*17))&0x7fffffff)
    # One verified candidate per populated cell before densifying busy cells.
    candidates=[]
    for quota in (1,2):
        for cell in cells:
            if quota==2 and priority(cell)[0]==0:continue
            candidates.extend((row,cell,quota) for row in buckets[cell])
    for row,cell,quota in candidates:
        if occupancy[cell]>=quota:continue
        x,z,yaw=row[0];p=np.array([x,z]);q=geo.Point(p);forward=np.array([math.sin(yaw),-math.cos(yaw)])
        if any(np.linalg.norm(p-s.point)<75 for s in stops):continue
        candidates=[]
        for i in lines.query(q,predicate='dwithin',distance=13):
            line=edges[i].line;d=line.project(q);u=axis(line,d)
            if d<25 or line.length-d<25 or u@forward<.965 or abs(axis(line,d-16)@axis(line,d+16))<.98:continue
            center=np.asarray(line.interpolate(d).coords[0]);lateral=float((p-center)@right(u))
            if not 2.4<lateral<12 or lateral-edges[i].offset<1.6:continue
            # Both merge and diverge must fit without invading another bay.
            on=lambda at: np.asarray(line.interpolate(at).coords[0])+right(axis(line,at))*edges[i].offset
            incoming=connector(on(d-17),p,axis(line,d-17),forward)
            outgoing=connector(p,on(d+17),forward,axis(line,d+17))
            if not swept(incoming,road,blocked,half) or not swept(outgoing,road,blocked,half):continue
            candidates.append((lateral,i,d))
        if not candidates:continue
        _,edge,station=min(candidates)
        district=next((k for k,g in zones if g.covers(q)),'Original core')
        nearest=footprints.nearest(q);use=tags[nearest].get('building','') if nearest is not None else ''
        purpose='delivery' if use=='industrial' or 'Port' in district else 'shopping' if use in ('retail','hotel','office') else 'home'
        stops.append(Stop(p,forward,edge,station,district,purpose));occupancy[cell]+=1
        if len(stops)>=MAX_SITES:break
    return stops


def bake(edges,spaces,parked,road,obstacles,frame,survey,plan):
    """Return destination table + safe itinerary arcs; old surveys stay unchanged."""
    if survey.size_m<=1000 or not plan.get('urbanDesign',{}).get('livingTraffic',False):return None
    # The compact commuter fleet has common swept envelope. Include margin for
    # steering/physics; the old occupied bays and mission slot remain untouched.
    half=np.array([.99,2.18]);parked_shapes=[row[3] for row in parked]
    blocked=geo.STRtree([*obstacles,*parked_shapes]);geo.prepare(road)
    zones=[(k,geo.box(*d['bounds'])) for k,d in plan.get('autoDistricts',{}).items()]
    stops=find_stops(edges,spaces,parked,road,blocked,half,zones,survey.footprints,survey.tags)
    if len(stops)<4:return None
    # Only actual vehicles and fixed solids are obstacles to the lane fitter.
    # Most street furnishings are outside the road; clip locally to avoid a
    # costly global union of thousands of irrelevant polygons.
    surface=continuous(road).difference(geo.union_all([g for g in blocked.geometries if road.intersects(g)]))
    clear=surface.buffer(-1.04,quad_segs=3);preferred=surface.buffer(-1.3,quad_segs=3)
    geo.prepare(clear);geo.prepare(preferred)
    boundary=geo.STRtree([geo.LineString([a,b]) for ring in geo.get_rings(geo.get_parts(preferred)) for a,b in zip(ring.coords,ring.coords[1:])])
    graph=links(edges);routes=[]
    # Trip fitting operates on actual directed geometry. Ends must be the dock
    # curves, not city portals; the old default fitter remains unchanged.
    def fit(i,j):
        a,b=stops[i],stops[j];path=shortest(graph,a.edge,b.edge)
        if path is None:return
        first,last=edges[path[0]],edges[path[-1]]
        if len(path)==1:
            if b.station-a.station<90:return
            lanes=[replace(first,line=substring(first.line,a.station+17,b.station-17))]
        else:
            lanes=[replace(first,line=substring(first.line,a.station+17,first.line.length)),
                   *[edges[k] for k in path[1:-1]],replace(last,line=substring(last.line,0,b.station-17))]
        line=track(lanes,clear,preferred,boundary,frame,portals=False)
        if line is None:return
        p=np.asarray(line.coords[0]);q=np.asarray(line.coords[-1]);u=axis(line,0);v=axis(line,line.length)
        leave=connector(a.point,p,a.forward,u);arrive=connector(q,b.point,v,b.forward)
        if not swept(leave,road,blocked,half) or not swept(arrive,road,blocked,half):return
        main=geo.get_coordinates(geo.segmentize(line,4.0));coords=np.vstack([leave[:-1],main,arrive[1:]])
        route=geo.LineString(coords)
        if (not route.is_simple or len(coords)<12 or not road.covers(route) or route.length>2800 or route.length<90 or
            np.max(np.linalg.norm(np.diff(coords,axis=0),axis=1))>5.1):return
        return dict(origin=i,destination=j,points=coords.round(2).tolist(),speed=min(8.5,min(e.speed for e in lanes)),spacing=500)
    # Visit destinations in both different districts and closer neighbours;
    # retain several choices rather than a single repetitive round-trip.
    print('Clear curb destinations before graph',len(stops),Counter(s.district for s in stops),flush=True)
    for i,a in enumerate(stops):
        others=[j for j in range(len(stops)) if j!=i]
        others.sort(key=lambda j:float(np.linalg.norm(stops[j].point-a.point)) + (130 if stops[j].district==a.district else 0))
        accepted=0
        for j in others[:18]:
            row=fit(i,j)
            if row:
                routes.append(row);accepted+=1
                if accepted>=3 or len(routes)>=MAX_TRIPS:break
        if len(routes)>=MAX_TRIPS:break
    # Prune dead ends and one-way chains. Keep the largest strongly connected
    # component of routes so a person can always leave a destination again.
    neighbors=defaultdict(set);reverse=defaultdict(set)
    for r in routes:neighbors[r['origin']].add(r['destination']);reverse[r['destination']].add(r['origin'])
    def reachable(root,edges):
        seen={root};queue=[root]
        while queue:
            for i in edges[queue.pop()]-seen:seen.add(i);queue.append(i)
        return seen
    components=[];remaining=set(range(len(stops)))
    while remaining:
        i=min(remaining); component=reachable(i,neighbors)&reachable(i,reverse)
        remaining.difference_update(component)
        if len(component)>=3:components.append(component)
    if not components:return None
    component=set.union(*components)
    if len(component)<4:return None
    print('Verified itinerary components',sorted([len(c) for c in components],reverse=True),flush=True)
    remap={old:new for new,old in enumerate(sorted(component))}
    chosen=[dict(r,origin=remap[r['origin']],destination=remap[r['destination']]) for r in routes if r['origin'] in component and r['destination'] in component]
    destinations=[dict(point=stops[i].point.round(2).tolist(),purpose=stops[i].purpose,district=stops[i].district) for i in sorted(component)]
    print('Local destinations',len(destinations),'journeys',len(chosen),'budget',min(LOCAL_BUDGET,len(destinations)//2),flush=True)
    return dict(models=list(MODEL_IDS),budget=min(LOCAL_BUDGET,len(destinations)//2),destinations=destinations,journeys=chosen)
