"""Cook existing yield-zone semantics up to the commitment point of a real left turn.

A crossing is selected by surveyed directed coordinates, not actor/flow IDs.
No priority, collision, signal, or route-following code changes at runtime.
"""
import numpy as np
import shapely as geo
from .turn_fits import _match, _fleet, _tangent, _rectangle

def fit_left_yields(flows, recipes, fleet, controls):
    bodies = _fleet(fleet)
    opposing_half = max(body[1][0] for body in bodies)
    for recipe in recipes:
        if set(recipe) != {'approach','crossedLane','departure'}:
            raise ValueError('Invalid surveyed yield approach')
        approach, departure = recipe['approach'], recipe['departure']
        idx, p, (start, end) = _match(flows, np.array([approach, departure],float))
        other, q, (q0,q1) = _match(flows,np.array(recipe['crossedLane'],float))
        if idx == other or end-start < 4:
            raise ValueError('Yield requires distinct incoming and opposite directed lanes')
        opposite=geo.LineString(q[q0:q1+1]); approach_line=geo.LineString(p[start:end+1])
        cross=approach_line.intersection(opposite)
        u,v=_tangent(p[start],p[start+1]),_tangent(p[end-1],p[end])
        oq=_tangent(q[q0],q[q1])
        if cross.geom_type!='Point' or cross.is_empty or u@oq>-.8 or u[0]*v[1]-u[1]*v[0]>-.4:
            raise ValueError('Surveyed unprotected left must cross an opposing through lane')
        line=geo.LineString(p); s0=line.project(geo.Point(p[start])); s1=line.project(geo.Point(p[end]))
        if any(s['flow']==idx and s0-22<=s['at']<=s1+10 for c in controls for s in c['stops']):
            raise ValueError('Yield approach intersects an existing signal gate')
        # Last safe commit location is measured from the entire padded fleet,
        # not just the axle or a fixed distance from the turn's center.
        stop=None
        for i in range(start,end):
            d=_tangent(p[i-1],p[i+1])
            if any(_rectangle(p[i]+d*rear,d,half).distance(opposite)<opposing_half
                   for _,half,rear,_ in bodies):
                stop=i;break
        if stop is None or stop<=start or not 15<=geo.LineString(p[start:stop+1]).length<=45:
            raise ValueError('Cannot find safe left-turn yield approach')
        zones=sorted([*flows[idx].get('yieldZones',[]),[start,stop]])
        if any(a[1]>b[0] for a,b in zip(zones,zones[1:])):
            raise ValueError('Overlapping yield zones')
        flows[idx]['yieldZones']=zones
        print(f'Surveyed left-turn yield {idx}: [{start},{stop}) before opposing lane {other}',flush=True)
