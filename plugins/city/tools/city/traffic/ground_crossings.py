"""Occupied real painted *existing* ordinary unsignalized ground crossings.

No created pedestrian edge, paint, signal, actor, speed limit or road.
Only an original geometrically certified crossing with same-grade low-speed
directed lane approaches receives an actual stop-plane contract. Keep legacy
crossings outside this conservative class unchanged, and report real reasons.
"""
from collections import Counter
import math
import numpy as np
import shapely as geo
from shapely.ops import substring

WALK_MARGIN=.38
MAX_SPEED=10.05
MAX_GROUND_SPAN=.45

def _point(x):return np.asarray(x.coords[0],float)
def _height(city,p):return float(city.elevation(np.asarray(p,float)))

def _fit_approaches(line,paint,first,along,normal,half,city,road_envelope,hidden,solids,flow_index,flows,body_half):
    accepted=[]
    for i in flow_index.query(paint,predicate='intersects'):
        flow=flows[i];route=flow_index.geometries[i];points=np.asarray(flow['points'],float)
        edge=points[1:]-points[:-1];length=np.linalg.norm(edge,axis=1)
        if np.any(length<=.001):return None,'degenerate lane'
        station=np.r_[0,np.cumsum(length)]
        hit=route.intersection(line)
        if hit.is_empty:return None,'partial real lane/paint intersection'
        if hit.geom_type!='Point':return None,'revisited or tangent crossing'
        p=_point(hit);center=route.project(hit);j=min(len(length)-1,int(np.searchsorted(station,center,side='right')-1))
        f=float(np.clip((center-station[j])/length[j],0,1))
        hs=flow.get('heights')
        y=float(hs[j]*(1-f)+hs[j+1]*f) if hs is not None else _height(city,p)
        # A true overhead passage is not an at-grade approach and must not
        # reserve the lower crossing. For drivable ground, require grade.
        if abs(y-_height(city,p))>.45:continue
        u=edge[j]/length[j];alignment=float(u@normal)
        if abs(alignment)<.5:return None,'oblique real lane'
        travel_normal=normal if alignment>0 else -normal
        # Exactly match the native HPatrol postedSpeed segment contract:
        # the lesser of both endpoint station values. A crossing at a
        # slower boundary cannot certify insufficient upstream braking
        # sight if a preceding segment is legally faster.
        values=np.full(len(points),float(flow['speed']))
        for row,posted in flow.get('speedZones',[]):values[int(row):]=float(posted)
        speeds=np.minimum(values[:-1],values[1:]);speed=float(speeds[j])
        if not 0<speed<=MAX_SPEED:return None,'not low-speed posted lane'
        parts=[x for x in geo.get_parts(route.intersection(paint)) if x.geom_type=='LineString' and x.length>.015]
        if len(parts)!=1 or parts[0].distance(hit)>.005:return None,'non-contiguous actual paint approach'
        enter,leave=sorted(route.project(geo.Point(x)) for x in (parts[0].coords[0],parts[0].coords[-1]))
        stop=_point(route.interpolate(enter))
        if not .6<center-enter<3.0 or not .6<leave-center<3.0:return None,'unsafe longitudinal paint extent'
        if abs(float((stop-first)@travel_normal)+half)>.035:return None,'not real upstream paint face'
        # Measure a genuine approach to the upstream physical paint plane.
        # The existing cautionary 2.25m/s² brake plus 3m reaction allowance
        # must fit the actual same-level directed lane and remain visible.
        while True:
            need=speed*speed/(2*2.25)+3.
            if enter<need or route.length-leave<3:return None,'inadequate braking sight'
            upstream=(station[1:]>enter-need+.001)&(station[:-1]<leave-.001)
            if not np.any(upstream):return None,'inadequate braking sight'
            maximum=float(np.max(speeds[upstream]))
            if maximum>MAX_SPEED:return None,'not low-speed upstream lane'
            if maximum<=speed:break
            speed=maximum
        q=_point(route.interpolate(enter-need))
        lane=substring(route,enter-need,leave)
        if lane.geom_type!='LineString' or not road_envelope.covers(lane) or lane.intersection(hidden).length>.015:
            return None,'approach is not actual ground roadway'
        # A vehicle must see the real conflict strip (physical vehicle
        # lateral support plus one walking body). Don't claim a line of
        # sight through a parked vehicle, building, tree or fixture.
        visible=geo.Polygon([q,p-along*(body_half+WALK_MARGIN),p+along*(body_half+WALK_MARGIN)])
        if not visible.is_valid or (visible.area>.01 and solids.query(visible,predicate='intersects').size):
            return None,'physical approach sight blocked'
        if hs is not None:
            xyz=np.array([_point(route.interpolate(s)) for s in np.linspace(enter-need,leave,9)])
            grade=np.interp(np.linspace(enter-need,leave,9),station,np.asarray(hs))
            if np.max(abs(grade-np.asarray(city.elevation(xyz))))>.45:return None,'grade mismatch on approach'
        accepted.append(dict(flow=int(i),speed=round(speed,3),brakingSight=round(need,3),approach=q.round(3).tolist(),
                             stopAt=round(float(enter),3),stopPoint=stop.round(3).tolist(),
                             centerAt=round(float(center),3),exitAt=round(float(leave),3)))
    if not accepted:return None,'no actual low-speed ground lane'
    return sorted(accepted,key=lambda q:q['flow']),None

def fit(crossings,people,patrols,controls,flows,walk,ground_road,hidden,solids,city,fleet,*,rejections=None):
    if not people:return [],{}
    source=geo.STRtree([g for g,_ in crossings]);flow_index=geo.STRtree([geo.LineString(f['points']) for f in flows])
    blockers=geo.STRtree(solids)
    road_envelope=ground_road.buffer(.012);walk_envelope=walk.buffer(.005)
    geo.prepare(road_envelope);geo.prepare(walk_envelope)
    signed={int(i) for row in controls for i in row['walks']}
    reserved=set(people.get('reservedWalks',()))
    candidates=sorted(set(int(row[2]) for row in people['edges'] if row[2]>=0)-signed-reserved)
    max_half=max(float(m['halfSize'][0]) for m in fleet)
    counts=Counter(candidates=len(candidates));accepted=[]
    def reject(w,reason):
        counts[reason]+=1
        if rejections is not None:rejections[int(w)]=reason

    for w in candidates:
        path=np.asarray(patrols[w][:len(patrols[w])//2+1],float)
        first,last=path[0],path[-1];axis=last-first;length=np.linalg.norm(axis)
        if len(path)<3 or not 3<length<=30:
            reject(w,'not simple local crossing length');continue
        along=axis/length;normal=np.array([-along[1],along[0]])
        line=geo.LineString(path)
        # Only the existing mapped crossing paint; no inferred stripe for
        # a random road-overlapping historical walk or a new deck crossing.
        if np.max(abs((path-first)@normal))>.045 or abs(line.length-length)>.08:
            reject(w,'curved existing walk');continue
        matches=[source.geometries[i] for i in source.query(line,predicate='intersects')
                 if source.geometries[i].intersection(line).length>3.]
        if not matches:
            reject(w,'not original mapped ground paint');continue
        paint=geo.union_all(matches)
        if paint.geom_type!='Polygon' or len(paint.interiors) or paint.area<5.:
            reject(w,'non-contiguous original paint');continue
        cut=line.intersection(paint)
        if cut.geom_type!='LineString' or cut.length<3.:
            reject(w,'non-contiguous original crossing axis');continue
        outline=np.asarray(paint.exterior.coords[:-1],float);projection=(outline-first)@normal
        lo,hi=float(min(projection)),float(max(projection));half=(hi-lo)*.5
        if not .5<=half<=2.0 or abs(lo+hi)>.055:
            reject(w,'not symmetric actual paint corridor');continue
        axial=(outline-first)@along;start,end=float(min(axial)),float(max(axial))
        if not .1<start<end<length-.1:
            reject(w,'paint does not terminate at real curb approaches');continue
        full=line.buffer(WALK_MARGIN,cap_style='flat')
        outside=full.difference(paint.buffer(.012))
        if (not road_envelope.covers(paint) or full.intersection(hidden).area>.005 or
            not walk_envelope.covers(outside) or ground_road.intersection(outside).area>.005 or blockers.query(full,predicate='intersects').size):
            reject(w,'actual ground/curb or physical body obstruction');continue
        grade=np.asarray(city.elevation(outline))
        if not np.isfinite(grade).all() or np.ptp(grade)>MAX_GROUND_SPAN:
            reject(w,'not one at-grade crossing');continue
        approaches,why=_fit_approaches(line,paint,first,along,normal,half,city,road_envelope,hidden,blockers,flow_index,flows,max_half)
        if approaches is None:
            reject(w,why);continue
        accepted.append(dict(walk=w,surface='ground',endpoints=[first.round(3).tolist(),last.round(3).tolist()],
            paintHalfWidth=round(half,3),paintOutline=outline.round(3).tolist(),actualApproaches=approaches))
        counts['certified']+=1;counts['actual lane approaches']+=len(approaches)
    return accepted,dict(counts)
