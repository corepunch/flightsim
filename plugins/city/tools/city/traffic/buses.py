"""Finite public bus circuits on actual signed streets and fitted curb stops."""
from collections import Counter, defaultdict
from dataclasses import replace
import heapq
import math

import numpy as np
import shapely as geo
from shapely.ops import substring
from city.streets.network import axis, right, rectangle
from city.traffic.routes import Lane, directions, continuous
from city.traffic.outer import approved_lanes, candidate_runs, fit_candidate, MERGE_RUN, JUNCTION_MARGIN
from city.traffic.transport import resample, stations

MAX_SERVICES, MAX_BUSES = 3, 6
BUS_SPEED = 9.


def bus_edges(sections):
    edges=[];counts=[];starts=defaultdict(list)
    for w in sections.driving:
        if w.width<10:continue
        line=w.line
        lane_width=float(np.clip(w.width/w.lanes,2.5,3.8))*w.lanes
        for sign,offset in directions(w.direction,w.lanes,lane_width):
            edge=Lane(line if sign>0 else geo.reverse(line),w.tags['name'],offset+sign*w.pavement_center,
                      min(BUS_SPEED,w.speed/3.6) if w.speed else BUS_SPEED,0,w.direction==0 and offset>0)
            starts[edge.line.coords[0]].append(len(edges));edges.append(edge);counts.append(w.lanes)
    return edges,counts,starts


def itinerary(recipe,edges,starts):
    """An authored loop identifies real shared junctions and allowed streets."""
    corners=recipe['loop']
    if len(corners)<3 or len(corners)>12:raise ValueError('Bus loop needs 3–12 real junctions')
    nodes=list(starts);points=[]
    for row in corners:
        p=np.asarray(row['at'],dtype=float)
        q=min(nodes,key=lambda q:float(np.linalg.norm(q-p)))
        if np.linalg.norm(q-p)>.05:raise ValueError(f'Bus junction is not a street node: {p}')
        points.append(q)
    if len(set(points))!=len(points):raise ValueError('Bus route repeats junction')
    result=[]
    for a,b,row in zip(points,points[1:]+points[:1],corners):
        names=set(row['via']);queue=[(0,a,())];seen=set();leg=None
        while queue:
            cost,node,path=heapq.heappop(queue)
            if node==b:leg=path;break
            if node in seen:continue
            seen.add(node)
            for i in starts[node]:
                e=edges[i]
                if e.name in names:heapq.heappush(queue,(cost+e.line.length,e.line.coords[-1],path+(i,)))
        if leg is None:raise ValueError(f'No directed bus street connection {a} to {b} via {sorted(names)}')
        result.extend(leg)
    if len(set(result))!=len(result):raise ValueError('Bus loop reuses lane section')
    for i,j in zip(result,result[1:]+result[:1]):
        a,b=edges[i],edges[j]
        if axis(a.line,a.line.length)@axis(b.line,0)<-.55:raise ValueError('Bus loop contains a reversal')
    return result


def periodic_track(path,clear,preferred,boundary):
    """Closed version of the native-car lane fitter; seam has no corner."""
    # Reuse the production track() lane sampler. The periodic smoothing is
    # the only different part: not a second bus-specific road generator.
    from city.traffic.routes import lane_samples
    p=np.asarray(lane_samples(path,clear,preferred))
    if len(p)<12:return None
    if np.linalg.norm(p[-1]-p[0])>.01:p=np.vstack([p,p[0]])
    if np.linalg.norm(np.diff(p,axis=0),axis=1).max()>10:return None
    def loop_points(p,step):
        line=geo.LineString(p)
        return geo.get_coordinates(geo.line_interpolate_point(line,np.linspace(0,line.length,max(8,int(line.length/step)),endpoint=False)))
    def smooth(p):return (np.roll(p,1,axis=0)+2*p+np.roll(p,-1,axis=0))*.25
    p=loop_points(p,1.6)
    for _ in range(32):p=smooth(p)
    p=loop_points(np.vstack([p,p[0]]),.65)
    for _ in range(5):
        p=smooth(p);outside=~geo.contains_xy(preferred,p[:,0],p[:,1])
        if outside.any():
            q=geo.points(p[outside]);target=boundary.geometries[boundary.nearest(q)]
            p[outside]+=(geo.get_coordinates(geo.shortest_line(q,target))[1::2]-p[outside])*.72
    line=geo.LineString(np.vstack([p,p[0]])).simplify(.05)
    if line.is_simple and clear.covers(line):return line


def clear_outer_runs(base,runs,surface,rear,half,junctions):
    """Split a curb lane around real full-coach obstructions.

    A single bridge pier or pinched lane must not discard unrelated clear
    stretches of the circuit. Only continuous swept-clear fragments with
    the ordinary 40m junction-free merges survive. The final periodic
    route still undergoes the original full body/grade/steering checks.
    """
    d=stations(base);near=np.zeros(len(base),dtype=bool)
    near[junctions.query(geo.points(base),predicate='dwithin',distance=JUNCTION_MARGIN)[0]]=True
    result=[]
    for r in runs:
        idx=r['indices'];path=base.copy();path[idx]=r['offset'];v=np.gradient(path,axis=0);u=v/np.linalg.norm(v,axis=1)[:,None]
        centered=[rectangle(path[i],u[i],half) for i in idx]
        body=[rectangle(path[i]+u[i]*rear,u[i],half) for i in idx]
        valid=geo.covers(surface,centered)&geo.covers(surface,body)
        if valid.all():result.append(r);continue
        bad=d[idx[~valid]]
        # Avoid starting a shift within the full vehicle envelope of each lost
        # station. Do not rely on just a clear path center.
        valid&=np.min(abs(d[idx,None]-bad[None,:]),axis=1)>=8
        safe=idx[valid];ranges=np.split(safe,np.flatnonzero(np.diff(safe)>1)+1)
        count=0
        for run in ranges:
            if not len(run):continue
            lo,hi=int(run[0]),int(run[-1]);begin,end=d[lo],d[hi]
            entry=begin;leave=end;w=np.ones(len(run));add_entry=lo>idx[0];add_leave=hi<idx[-1]
            if add_entry:
                entry=next((d[k] for k in run if d[k]+MERGE_RUN<=end and not near[k:np.searchsorted(d,d[k]+MERGE_RUN,side='right')].any()),None)
                if entry is None:continue
                w=np.minimum(w,(d[run]-entry)/MERGE_RUN)
            if add_leave:
                leave=next((d[k] for k in run[::-1] if d[k]-MERGE_RUN>=begin and not near[np.searchsorted(d,d[k]-MERGE_RUN):k+1].any()),None)
                if leave is None:continue
                w=np.minimum(w,(leave-d[run])/MERGE_RUN)
            if entry+(MERGE_RUN if add_entry else 0)+40>leave-(MERGE_RUN if add_leave else 0):continue
            w=np.clip(w,0,1);w=w*w*(3-2*w)
            full=run[(w>.95)&np.isin(run,r['full'])]
            if len(full)<20:continue
            offset=base[run]+(path[run]-base[run])*w[:,None]
            result.append(dict(r,indices=run,offset=offset,full=full));count+=1
        print('Bus outer lane',r['roadNames'],'blocked samples',len(bad),'clear fragments',count,flush=True)
    return result

def fit_loop(path,edges,counts,surface,city,sections,models):
    half=np.max([m['halfSize'] for m in models],axis=0)+[.08,.12]
    rear=max(m['centers'][2][2] for m in models)
    radius=max(4.5,max((m['centers'][2][2]-m['centers'][0][2])/math.tan(.76) for m in models))+.05
    clear=surface.buffer(-half[0],quad_segs=3);preferred=surface.buffer(-half[0]-.2,quad_segs=3)
    geo.prepare(clear);geo.prepare(preferred)
    boundary=geo.STRtree([geo.LineString([a,b]) for ring in geo.get_rings(geo.get_parts(preferred)) for a,b in zip(ring.coords,ring.coords[1:])])
    # Avoid a lane-change taper across the loop closure. A straight ordinary
    # two-lane segment fixes an unambiguous approach and departure station.
    start=max(range(len(path)),key=lambda i:(counts[path[i]]<4,edges[path[i]].line.length))
    path=path[start:]+path[:start]
    first=edges[path[0]];d=first.line.length*.5
    parts=[replace(first,line=substring(first.line,d,first.line.length)),*[edges[i] for i in path[1:]],replace(first,line=substring(first.line,0,d))]
    line=periodic_track(parts,clear,preferred,boundary)
    if line is None:raise ValueError('No verified closed bus lane')
    p=np.asarray(line.coords)
    ways=approved_lanes(sections,half);index=geo.STRtree([w.line for w in ways])
    nodes=Counter(tuple(x) for w in sections.driving for x in (w.line.coords[0],w.line.coords[-1]))
    junctions=geo.STRtree([geo.Point(q) for q,n in nodes.items() if n>=3])
    base,runs=candidate_runs(dict(points=p),ways,index,junctions)
    runs=clear_outer_runs(base,runs,surface,rear,half,junctions)
    fitted=fit_candidate(base,runs,surface,city,half) if runs else None
    if fitted is not None:p=fitted[0]
    if np.linalg.norm(p[-1]-p[0])>.1:raise ValueError('Bus lane changed across circuit closure')
    p[-1]=p[0]
    rows=resample(np.column_stack([p,city.elevation(p)]),1.5)
    p=rows[:,:2];v=np.gradient(p,axis=0);u=v/np.linalg.norm(v,axis=1)[:,None]
    dist=np.linalg.norm(np.diff(p,axis=0),axis=1)
    turns=np.arccos(np.clip(np.sum(u[:-1]*u[1:],axis=1),-1,1))
    curvature=np.divide(turns,dist,out=np.zeros_like(dist),where=dist>.001)
    grade=abs(np.diff(rows[:,2]))/dist
    if max(curvature)>1/radius or max(grade)>.14:raise ValueError('Bus steering radius or grade exceeds vehicle model')
    # Controller follows rear axle, not the center of the passenger cabin.
    if any(not surface.covers(rectangle(at+heading*rear,heading,half)) for at,heading in zip(p,u)):
        raise ValueError('Swept bus cabin touches non-drivable surface')
    return p,half


def stops_on(line,fixtures,walk,road,obstacles,half,anchors):
    """Serve existing poles or put one correctly beside a real shelter."""
    proposals=[];new=[];reserve=[]
    # Authored mission patrols are physical paths, not disposable population
    # slots. New boarding poles must never clip an arrival connector.
    mission_walks=[geo.LineString(points).buffer(.85) for points in anchors.get('walks',{}).values()]
    blocked=geo.STRtree([*obstacles,*mission_walks])
    parked=[geo.Point(row['position']).buffer(6) for row in anchors.get('parked',{}).values()]
    # Existing stop poles win over a shelter whose route coverage overlaps.
    for item in sorted(fixtures,key=lambda item:item['kind']!='stop'):
        kind=item['kind']
        if kind not in ('stop','shelter'):continue
        q=np.asarray(item['point'],dtype=float);point=geo.Point(q);d=line.project(point)
        at=np.asarray(line.interpolate(d).coords[0]);u=axis(line,d);delta=q-at
        if point.distance(line)>=5.9 or delta@right(u)<=half[0]+.15 or min(d,line.length-d)<12:continue
        if any(abs(d-x[0])<35 for x in proposals) or axis(line,d-12)@axis(line,d+12)<.98:continue
        if kind=='shelter':
            # The shelter's recorded point is the back panel. Place a pole
            # toward the curb and just beyond the canopy, not in the seat.
            found=None
            for along in (2.1,-2.1,2.6,-2.6,3,-3):
                for across in (.85,1.1,.55):
                    p=q+along*u-across*right(u);pt=geo.Point(p);hull=pt.buffer(.18)
                    if not walk.covers(hull) or road.distance(pt)<.2 or blocked.query(hull,predicate='intersects').size or any(hull.intersects(r) for r in new):continue
                    station=line.project(pt);v=axis(line,station);relative=p-np.asarray(line.interpolate(station).coords[0])
                    if not half[0]+.15<relative@right(v)<5.5 or np.linalg.norm(relative)>=5.9:continue
                    found=p,station,v,hull;break
                if found:break
            if not found:continue
            q,d,u,hull=found;new.append(hull)
            direction=np.asarray(line.interpolate(d).coords[0])-q
            added=dict(kind='stop',point=q.round(3).tolist(),yaw=float(math.atan2(*direction)),variant=0)
        else:added=None
        area=rectangle(q,u,[3.5,16])
        if any(area.intersects(p) for p in parked):
            if added:new.pop()
            continue
        # Preserve which physical canopy actually produced this pole. Never infer
        # service from the nearest shelter across a road or around the corner.
        canopy=[round(float(v),3) for v in item['point']] if added else None
        proposals.append((d,q.round(3).tolist(),added,canopy));reserve.append(area)
    proposals.sort(key=lambda r:r[0])
    if len(proposals)<3:raise ValueError('Bus circuit has fewer than three physically compatible stops')
    return proposals,reserve


def bake(recipes,sections,road,walk,obstacles,fixtures,city,models,anchors):
    """Return compact optional service rows, added stop poles, parking reservations."""
    if not recipes:return [],[],[]
    byid={m['id']:m for m in models}
    if len(recipes)>MAX_SERVICES or sum(len(r['models']) for r in recipes)>MAX_BUSES:raise ValueError('Bus service exceeds actor budget')
    edges,counts,starts=bus_edges(sections)
    surface=continuous(road).difference(geo.union_all([g for g in obstacles if road.intersects(g)])).buffer(.005)
    geo.prepare(surface);geo.prepare(road);geo.prepare(walk)
    output=[];added=[];reserved=[];ids=set();canopy_by_pole={}
    for recipe in recipes:
        key=recipe['id'];models=[byid[name] for name in recipe['models']]
        if not isinstance(key,str) or not key or key in ids or not models or len(models)>2:raise ValueError('Invalid bus line identity/model roster')
        ids.add(key)
        path=itinerary(recipe,edges,starts);p,half=fit_loop(path,edges,counts,surface,city,sections,models)
        line=geo.LineString(p);d=stations(p)
        if not 600<line.length<5000:raise ValueError('Bus service length outside metro circuit range')
        stops,areas=stops_on(line,fixtures+added,walk,road,obstacles+[geo.Point(r['point']).buffer(.18) for r in added],half,anchors)
        actual=[row[1] for row in stops];added.extend(r[2] for r in stops if r[2]);reserved.extend(areas)
        for _,pole,_,canopy in stops:
            if canopy is not None:canopy_by_pole[tuple(pole)]=canopy
        # A later service can share the original fitted pole and its canopy.
        canopy_rows=[[i,*canopy_by_pole[tuple(q)]] for i,q in enumerate(actual) if tuple(q) in canopy_by_pole]
        reserved.append(line.buffer(float(half[0]+.2)))
        seeds=[]
        for ordinal in range(len(models)):
            target=d[-1]*(ordinal+.25)/len(models)
            possible=sorted(range(1,len(p)-1),key=lambda i:abs(d[i]-target))
            valid=next((i for i in possible if min(abs(d[i]-r[0]) for r in stops)>25 and
                        axis(line,max(0,d[i]-8))@axis(line,min(line.length,d[i]+8))>.99),None)
            if valid is None:raise ValueError('No straight bus starting lane')
            seeds.append(int(valid))
        output.append(dict(id=key,name=recipe['name'],models=[m['id'] for m in models],points=p.round(3).tolist(),
                           speed=BUS_SPEED,spacing=80,stops=actual,starts=seeds,stopShelters=canopy_rows))
        print('Bus service',key,recipe['name'],round(line.length),'metres',len(actual),'stops',len(models),'vehicles',flush=True)
    return output,added,reserved
