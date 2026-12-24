"""Fit optional municipal callout bays against ordinary, immutable traffic lanes.

Only existing vacant surveyed curb stalls, untouched ground flows, and actual
Regent geometry qualify. No event, witness, player start or actor position enters
this offline calculation. Named bus stops and commuter destinations stay free.
"""
from collections import defaultdict
import math
import numpy as np
import shapely as geo
from city.streets.network import rectangle, right

def _shift(a,b,u,v):
    # Quintic lateral blend reaches zero curvature at both tangencies.
    # Unlike a short cubic bend, this does not swing a long sedan's nose
    # across the outer kerb as it runs parallel with the final bay.
    span=float((b-a)@u);t=np.linspace(0,1,max(15,math.ceil(span/.85)+1))[:,None]
    smooth=t**3*(10+t*(-15+6*t));end_tangent=t**3*(-4+t*(7-3*t))
    return a+t*span*u+smooth*(b-a-span*u)+end_tangent*span*(v-u)



def _tangents(points):
    ds=np.linalg.norm(np.diff(points,axis=0),axis=1)
    tangent=np.gradient(points,axis=0);lens=np.linalg.norm(tangent,axis=1)
    if np.min(ds)<.005 or np.min(lens)<.005:return None,None
    return tangent/lens[:,None],ds


def _fits(points,road,blocked,model):
    # The game's controller steers the rear axle, not the geometric centre.
    # Reconstruct the physical model centre at each <=20 cm sweep sample.
    p=geo.get_coordinates(geo.segmentize(geo.LineString(points),.19));u,ds=_tangents(p)
    if u is None:return False
    rear=float(model['centers'][2][2]);wheelbase=rear-float(model['centers'][0][2]);half=np.array(model['halfSize'])+.15
    # Evaluate curvature on the source spline before densifying its line segments.
    v,pitch=_tangents(points)
    if v is None or np.any(np.arccos(np.clip(np.einsum('ij,ij->i',v[1:],v[:-1]),-1,1))>pitch*math.tan(.50)/wheelbase+.005):return False
    c=p+rear*u;s=np.c_[u[:,1],-u[:,0]]
    rings=np.stack([c+u*half[1]+s*half[0],c+u*half[1]-s*half[0],c-u*half[1]-s*half[0],c-u*half[1]+s*half[0]],axis=1)
    bodies=geo.polygons(rings)
    return bool(geo.covers(road,bodies).all() and not blocked.query(bodies,predicate='intersects').size)


def fit(flows,spaces,occupied,road,obstacles,signals,bus_stops,trip_stops,model,parking):
    """Return existing flow indices and independently swept pull-in / rejoin geometry.

    Preserve normal signal and position indices upstream/downstream: select exact
    source stations, never a nearest unrelated street or the navigation centreline.
    No cross-elevation (including ramps), intersections, doors, commuter or bus bays.
    """
    blocked=geo.STRtree(obstacles);geo.prepare(road);zones=geo.STRtree(parking)
    exclude=geo.STRtree([geo.Point(p) for p in list(bus_stops)+list(trip_stops)])
    stop_at=defaultdict(list)
    for junction in signals:
        for row in junction['stops']:stop_at[row['flow']].append(row['at'])
    actual=[];owners=[];ground_lines=[]
    for i,flow in enumerate(flows):
        if 'heights' in flow:continue
        p=np.array(flow['points'],dtype=float);ds=np.linalg.norm(np.diff(p,axis=0),axis=1)
        if len(p)<24 or np.min(ds)<.005:continue
        actual.append((p,np.r_[0,np.cumsum(ds)]));ground_lines.append(geo.LineString(p));owners.append(i)
    lanes=geo.STRtree(ground_lines);rear=float(model['centers'][2][2]);half=np.array(model['halfSize']);rows=[];cells=set();per=defaultdict(int)
    # Spatially stratified in deterministic order; capped per real original flow.
    remaining=sorted((r for r in spaces if tuple(r[:2]) not in occupied),key=lambda q:(round(q[0]*100)*73856093^round(q[1]*100)*19349663)&0xffffffff)
    for x0,z0,yaw in remaining:
        v=np.array([math.sin(yaw),-math.cos(yaw)])
        for inset in (0.,.20,.35,.50):
            q=np.array([x0,z0])-right(v)*inset;x,z=q;cell=(math.floor(x/160),math.floor(z/160));point=geo.Point(q)
            tires=q+np.asarray([[x,-z] for x,y,z in model['centers']])@np.stack([right(v),v]);wheelSet=geo.MultiPoint(tires)
            if not any(poly.covers(wheelSet) for poly in zones.geometries[zones.query(geo.Point(x0,z0),predicate='intersects')]):continue
            if cell in cells or exclude.query(point,predicate='dwithin',distance=18).size:continue
            hull=rectangle(q,v,half+.15)
            if not road.covers(hull) or blocked.query(hull,predicate='intersects').size:continue
            # A stopped Regent must clear all existing ground through centrelines,
            # including the opposite carriageway. Directions/layers are never inferred.
            if lanes.query(hull,predicate='dwithin',distance=1.30).size:continue
            for k in sorted(lanes.query(point,predicate='dwithin',distance=5.8),key=lambda k:(per[owners[k]],owners[k])):
                i=owners[k];line=ground_lines[k];p,stations=actual[k];station=line.project(point);n=int(np.searchsorted(stations,station))
                if per[i]>=4 or n<2 or n>=len(p)-1:continue
                direction=p[n]-p[n-1];direction/=np.linalg.norm(direction);bp=np.array(line.interpolate(station).coords[0]);lateral=(q-bp)@right(direction)
                if not (2.35<lateral<5.8 and direction@v>.995):continue
                if any(abs(s-station)<41 for s in stop_at[i]):continue
                a=int(np.searchsorted(stations,station-20));b=int(np.searchsorted(stations,station+20));
                if a<2 or b>=len(p)-2 or not a<n<b or np.max(np.abs((p[a-1:b+2]-bp)@right(direction)))>.28:continue
                u=p[a]-p[a-1];u/=np.linalg.norm(u);w=p[b+1]-p[b];w/=np.linalg.norm(w)
                if min(u@v,w@v)<.995:continue
                target=q-v*rear
                arrive=_shift(p[a],target,u,v);depart=_shift(target,p[b],v,w)
                if not _fits(arrive,road,blocked,model) or not _fits(depart,road,blocked,model):continue
                rows.append(dict(flow=i,enter=a,rejoin=b,stop=[round(x,3),round(z,3)],yaw=round(yaw,6),
                                 arrive=np.round(arrive,3).tolist(),depart=np.round(depart,3).tolist()))
                cells.add(cell);per[i]+=1;break
            if cell in cells:break
        if len(rows)>=32:break
    return sorted(rows,key=lambda r:(r['flow'],r['enter']))
